"""读取 Addressables 资源目录，为独立 PC 渠道选择并校验当前版本的清单。"""
import base64
from dataclasses import dataclass
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import struct
import tempfile
from typing import NamedTuple
from urllib.request import Request, urlopen

MAINTENANCE = 'https://mt.bd2.pmang.cloud/MaintenanceInfo'
CDN = 'https://cdn.bd2.pmang.cloud/ServerData/StandaloneWindows64/'
FILES = {'catalog_alpha.json': 'catalog_alpha.json', 'file.json': 'catalog_alpha_file_hash.json'}
LOCAL = '{UnityEngine.AddressableAssets.Addressables.RuntimePath}'
ROW = struct.Struct('<7i')
HEX = re.compile(r'[a-f0-9]{32}')


def bundle_locations(catalog, *, validate_base64=False):
    ids = catalog['m_InternalIds']
    extra = base64.b64decode(catalog['m_ExtraDataString'], validate=validate_base64)
    rows = base64.b64decode(catalog['m_EntryDataString'], validate=validate_base64)
    if len(rows) < 4 or len(rows) != 4 + ROW.size * struct.unpack_from('<I', rows)[0]:
        raise ValueError('资源目录记录数与内容不符')
    for idx, _, _, _, start, _, _ in ROW.iter_unpack(memoryview(rows)[4:]):
        location = ids[idx]
        if start >= 0 and location.endswith('.bundle'):
            yield location, extra, start


def bundle_options(extra, start):
    """读取资源选项，并返回长度字段的偏移，供打包时保留原始类型头。"""
    if extra[start] != 7:
        raise ValueError('无法识别 Addressables 资源元数据类型')
    offset = start + 1
    for _ in range(2):
        offset += 1 + extra[offset]
    length, = struct.unpack_from('<I', extra, offset)
    options = json.loads(extra[offset + 4:offset + 4 + length].decode('utf-16-le'))
    return options, offset


class RemoteBundle(NamedTuple):
    location: str
    crc: int
    size: int | None


@dataclass
class BundleCatalog:
    path: Path
    sha256: str
    local_count: int
    remote: dict[tuple[str, str], RemoteBundle]


def read_bundle_catalog(path, *, for_download=False):
    raw = path.read_bytes()
    digest = hashlib.sha256(raw).hexdigest()
    entries = json.loads(raw)
    del raw
    local, remote = set(), {}
    for location, extra, start in bundle_locations(entries, validate_base64=for_download):
        if location.startswith(LOCAL):
            local.add(location)
            continue
        options, _ = bundle_options(extra, start)
        key = options['m_BundleName'], options['m_Hash']
        if not all(isinstance(v, str) and HEX.fullmatch(v) for v in key):
            raise ValueError(f'未识别的资源标识：{location}')
        bundle = RemoteBundle(location.replace('\\', '/'), options['m_Crc'], options.get('m_BundleSize'))
        previous = remote.get(key)
        if previous is not None:
            if previous.crc != bundle.crc:
                raise ValueError(f'同一资源版本出现冲突的 CRC：{location}')
            if for_download and previous != bundle:
                raise ValueError(f'同一版本有互相冲突的下载条目：{location}')
        remote[key] = bundle
    return BundleCatalog(path, digest, len(local), remote)


def market_info(game_version):
    from maintenance_pb2 import MaintenanceReply, MaintenanceRequest

    # 独立发行渠道的市场编号是 6。该查询在登录前可用，无需账号或设备标识。
    request = MaintenanceRequest(seq=1, market_type=6, version=game_version)
    query = Request(MAINTENANCE, method='PUT', data=base64.b64encode(request.SerializeToString()),
                    headers={'Content-Type': 'multipart/form-datas', 'market_type': '6',
                             'b2_app_version': game_version})
    with urlopen(query, timeout=15) as response:
        payload = json.load(response)
    if payload['errorType'] != 0:
        raise ValueError(f"官方资源版本查询失败（{payload['errorType']}）")
    info = MaintenanceReply.FromString(base64.b64decode(payload['data'], validate=True)).market_info
    if not re.fullmatch(r'[0-9]+(?:\.[0-9]+)*', info.version):
        raise ValueError('官方未提供有效的客户端版本')
    return info


def resource_version(game_version, resolution):
    from packaging.version import Version

    info = market_info(game_version)
    if Version(game_version) < Version(info.version):
        raise ValueError(f'当前客户端 {game_version} 需要更新至 {info.version}，请在启动器检查更新。')
    version = info.bundle_version_sd if resolution == 'SD' else info.bundle_version
    if not re.fullmatch(r'[0-9]{14}', version):
        raise ValueError(f'官方尚未提供此游戏版本的 {resolution} 资源目录')
    return version


def stamp(path):
    s = path.stat()
    return [s.st_dev, s.st_ino, s.st_size, s.st_mtime_ns, s.st_ctime_ns]


def matches_cdn(path, size, etag):
    if not path.is_file() or path.stat().st_size != size:
        return False
    with path.open('rb') as stream:
        if re.fullmatch(r'[0-9a-f]{32}', etag):
            return hashlib.file_digest(stream, 'md5').hexdigest() == etag
        # 当前 CDN 的分段上传每段 8 MiB。无法核验其他分段方式时从 HTTPS 源重新获取清单。
        if re.fullmatch(r'[0-9a-f]{32}-[0-9]+', etag):
            parts = [hashlib.md5(block).digest() for block in iter(lambda: stream.read(8 << 20), b'')]
            return f'{hashlib.md5(b"".join(parts)).hexdigest()}-{len(parts)}' == etag
    return False


def prepare_catalog(data, player_catalog, output):
    with (data.parents[1] / 'Info.plist').open('rb') as stream:
        game_version = plistlib.load(stream)['CFBundleShortVersionString']
    prefs = Path.home() / 'Library/Preferences/local.bd2.game.plist'
    resolution = 'HD'
    if prefs.is_file():
        with prefs.open('rb') as stream:
            if str(plistlib.load(stream).get('bundle_catalog_version', '')).startswith('SD/'):
                resolution = 'SD'
    version = resource_version(game_version, resolution)
    base = f'{CDN}{resolution}/{version}/'
    with urlopen(base + 'catalog_alpha.hash', timeout=15) as response:
        token = response.read(128).decode('ascii').strip()
    if not re.fullmatch(r'[a-f0-9]{32}', token):
        raise ValueError('官方目录版本标识无效')
    root = output / 'catalogs' / f'{resolution}-{version}-{token}'
    root.mkdir(parents=True, exist_ok=True)
    meta = root / 'resource-origin.json'
    unchanged = set()
    if meta.is_file():
        try:
            saved = json.loads(meta.read_bytes())
            if saved['base_url'] == base:
                unchanged = {n for n in FILES if (root / n).is_file() and saved['files'].get(n) == stamp(root / n)}
                if len(unchanged) == len(FILES):
                    return root / 'catalog_alpha.json'
        except (KeyError, OSError, ValueError, TypeError):
            pass

    with tempfile.TemporaryDirectory(dir=root) as directory:
        stage = Path(directory)
        for name, remote in FILES.items():
            if name in unchanged:
                continue
            url = base + remote
            with urlopen(Request(url, method='HEAD'), timeout=20) as response:
                size = int(response.headers['Content-Length'])
                etag = response.headers.get('ETag', '').strip('"').lower()
            target = stage / name
            local = player_catalog.with_name(name)
            if matches_cdn(local, size, etag):
                shutil.copyfile(local, target)
            else:
                with urlopen(url, timeout=45) as response, target.open('wb') as file:
                    shutil.copyfileobj(response, file)
            if target.stat().st_size != size:
                raise ValueError(f'官方目录文件下载不完整：{name}')
            if not matches_cdn(target, size, etag):
                raise ValueError(f'官方目录文件未通过 ETag 校验：{name}')
            doc = json.loads(target.read_bytes())
            if ('m_EntryDataString' if name == 'catalog_alpha.json' else 'bundles') not in doc:
                raise ValueError(f'未识别的官方目录文件：{name}')
        for name in FILES.keys() - unchanged:
            os.replace(stage / name, root / name)
        receipt = {'base_url': base, 'files': {name: stamp(root / name) for name in FILES}}
        (stage / meta.name).write_text(json.dumps(receipt), encoding='utf-8')
        os.replace(stage / meta.name, meta)
    return root / 'catalog_alpha.json'
