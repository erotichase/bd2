"""将当前 PC 资源目录的远程 UnityFS 包同步到 Unity 的按版本缓存。"""
from concurrent.futures import ThreadPoolExecutor, as_completed
from contextlib import closing
from dataclasses import dataclass
import hashlib
import http.client
import json
import os
from pathlib import Path
import plistlib
import re
import sqlite3
import struct
import base64
import tempfile
import time
import urllib.error
import urllib.request
from urllib.parse import quote, urlsplit

from preprocess_shaders import HEX, LOCAL, ROW, bundle_options

REMOTE = '{BDNetwork.CdnInfo.Info}/StandaloneWindows64/{BDNetwork.CdnInfo.Resolution}/{BDNetwork.CdnInfo.Version}/'
CDN = 'https://cdn.bd2.pmang.cloud/ServerData/StandaloneWindows64/'
ORIGINS = {'cdn.bd2.pmang.cloud', 'bd2-cdn.akamaized.net'}
CHUNK = 1024 * 1024


@dataclass(frozen=True)
class Resource:
    key: str
    version: str
    relative: str
    size: int
    md5: str


def origin(catalog):
    descriptor = catalog.with_name('resource-origin.json')
    if descriptor.is_file():
        url = json.loads(descriptor.read_bytes())['base_url']
    else:
        # 官方 Player 已经更新过目录时，目录版本存放在它自己的偏好文件中。
        prefs = Path.home() / 'Library/Preferences/local.bd2.game.plist'
        with prefs.open('rb') as file:
            generation = plistlib.load(file)['bundle_catalog_version']
        url = CDN + generation + '/'
    parts = urlsplit(url)
    if (parts.scheme != 'https' or parts.netloc not in ORIGINS or parts.query or parts.fragment
            or not re.fullmatch(r'/ServerData/StandaloneWindows64/(?:HD|SD)/[0-9]{14}/', parts.path)):
        raise ValueError('资源目录缺少有效的官方 PC 分发地址')
    return url


def resources(catalog):
    entries = json.loads(catalog.read_bytes())
    manifest = json.loads(catalog.with_name('file.json').read_bytes())
    files = {}
    for entry in manifest['bundles']:
        if entry['bundleType'] == 'Remote':
            pair = (entry['bundleName'], entry['hash'])
            digest = entry['fileHash'].lower()
            if not HEX.fullmatch(digest) or entry['size'] <= 0:
                raise ValueError('官方文件清单的大小或 MD5 无效')
            value = (digest, entry['size'])
            if files.setdefault(pair, value) != value:
                raise ValueError('官方文件清单包含冲突条目')

    index = base64.b64decode(entries['m_EntryDataString'], validate=True)
    extra = base64.b64decode(entries['m_ExtraDataString'], validate=True)
    if len(index) < 4 or len(index) != 4 + ROW.size * struct.unpack_from('<I', index)[0]:
        raise ValueError('资源目录记录数与内容不符')
    result = {}
    for idx, _, _, _, start, _, _ in ROW.iter_unpack(memoryview(index)[4:]):
        location = entries['m_InternalIds'][idx].replace('\\', '/')
        if start < 0 or not location.endswith('.bundle') or location.startswith(LOCAL):
            continue
        if not location.startswith(REMOTE):
            raise ValueError('资源目录含有无法解析的分发地址')
        relative = location[len(REMOTE):]
        if (any(not char.isprintable() or char in '?#:%' for char in relative)
                or any(s in ('', '.', '..') for s in relative.split('/'))):
            raise ValueError('官方资源相对路径无效')
        options = bundle_options(extra, start)
        key, version, size = options['m_BundleName'], options['m_Hash'], options['m_BundleSize']
        if not HEX.fullmatch(key) or not HEX.fullmatch(version) or size <= 0:
            raise ValueError('资源缓存标识或大小无效')
        digest, file_size = files.get((key, version), ('', size))
        if file_size != size:
            raise ValueError(f'资源目录与文件清单的大小不一致：{relative}')
        item = Resource(key, version, relative, size, digest)
        if result.setdefault((key, version), item) != item:
            raise ValueError(f'同一版本有互相冲突的下载条目：{relative}')
    if not result:
        raise ValueError('官方目录未提供可下载的远端资源')
    return list(result.values())


def stamp(path):
    st = path.stat()
    return f'{st.st_dev}:{st.st_ino}:{st.st_size}:{st.st_mtime_ns}:{st.st_ctime_ns}'


def write_info(directory):
    path = directory / '__info'
    try:
        if re.fullmatch(rb'-1\n[0-9]+\n1\n__data\n', path.read_bytes()):
            return
    except FileNotFoundError:
        pass
    with tempfile.NamedTemporaryFile(dir=directory, prefix='.info-', delete=False) as out:
        out.write(f'-1\n{int(time.time())}\n1\n__data\n'.encode('ascii'))
        tmp = Path(out.name)
    try:
        os.replace(tmp, path)
    finally:
        tmp.unlink(missing_ok=True)


def download(item, base, directory):
    url = base + quote(item.relative, safe='/')
    directory.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=directory, prefix='.download-', delete=False) as out:
        tmp = Path(out.name)
    try:
        for attempt in range(3):
            try:
                digest = hashlib.md5()
                count = 0
                with urllib.request.urlopen(url, timeout=40) as response, tmp.open('wb') as output:
                    if response.status != 200 or urlsplit(response.url).hostname not in ORIGINS:
                        raise ValueError(f'官方 CDN 返回异常地址或状态：{item.relative}')
                    # 少量空图集不在 file.json 中，使用 CDN 的单段对象 MD5。
                    expected = item.md5 or response.headers.get('ETag', '').strip('"').lower()
                    if not HEX.fullmatch(expected):
                        raise ValueError(f'官方服务器未提供完整性校验：{item.relative}')
                    while block := response.read(CHUNK):
                        count += len(block)
                        if count > item.size:
                            raise OSError(f'下载超过官方文件大小：{item.relative}')
                        digest.update(block)
                        output.write(block)
                if count != item.size or digest.hexdigest() != expected:
                    raise OSError(f'下载的大小或 MD5 校验失败：{item.relative}')
                with tmp.open('rb') as verified:
                    if verified.read(8) != b'UnityFS\0':
                        raise ValueError(f'下载内容不是 UnityFS 资源包：{item.relative}')
                os.replace(tmp, directory / '__data')
                write_info(directory)
                return expected
            except urllib.error.HTTPError as error:
                if error.code not in (408, 429, 500, 502, 503, 504) or attempt == 2:
                    raise
            except (urllib.error.URLError, TimeoutError, ConnectionError, http.client.IncompleteRead, OSError):
                if attempt == 2:
                    raise
            time.sleep(0.3 * 2 ** attempt)
    finally:
        tmp.unlink(missing_ok=True)


def sync_one(item, base, cache, previous):
    directory = cache / item.key / item.version
    data = directory / '__data'
    expected = item.md5 or (previous[1] if previous else '')
    if data.is_file() and data.stat().st_size == item.size:
        before = stamp(data)
        if previous == (before, expected):
            write_info(directory)
            return 'reused', before, expected
        if expected:
            with data.open('rb') as stream:
                digest = hashlib.file_digest(stream, 'md5').hexdigest()
            if digest == expected and stamp(data) == before:
                write_info(directory)
                return 'verified', before, expected
    digest = download(item, base, directory)
    return 'downloaded', stamp(data), digest


def sync_resources(catalog_path, download_cache, state_root, progress):
    """先核对官方目录，再补齐缓存。progress 只在调用线程上接收已完成数与总数。"""
    catalog, cache, state = map(Path, (catalog_path, download_cache, state_root))
    items, base = resources(catalog), origin(catalog)
    state.mkdir(parents=True, exist_ok=True)
    result = dict(total=len(items), downloaded=0, verified=0, reused=0, downloaded_bytes=0)
    progress(0, len(items))
    with closing(sqlite3.connect(state / 'resource-download.sqlite', timeout=60)) as db:
        db.execute('CREATE TABLE IF NOT EXISTS files (id TEXT PRIMARY KEY, stamp TEXT NOT NULL, md5 TEXT NOT NULL)')
        known = {k: (s, d) for k, s, d in db.execute('SELECT id,stamp,md5 FROM files')}
        with ThreadPoolExecutor(max_workers=6) as pool:
            futures = {pool.submit(sync_one, item, base, cache, known.get(item.key + item.version)): item for item in items}
            try:
                for done, future in enumerate(as_completed(futures), 1):
                    item = futures[future]
                    action, current, checksum = future.result()
                    result[action] += 1
                    if action == 'downloaded':
                        result['downloaded_bytes'] += item.size
                    if action != 'reused':
                        db.execute('INSERT OR REPLACE INTO files VALUES(?,?,?)',
                                   (item.key + item.version, current, checksum))
                    if done % 128 == 0:
                        db.commit()
                    progress(done, len(items))
            finally:
                for future in futures:
                    future.cancel()
                db.commit()
    return result
