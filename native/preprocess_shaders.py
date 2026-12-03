"""启动前或打包时，离线预处理当前 Addressables 目录的全部已下载图形资源。"""
import argparse
import base64
from collections import Counter
from contextlib import contextmanager
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import sqlite3
import struct
import subprocess
import sys
import tempfile
import time
import zlib

import UnityPy
from UnityPy.exceptions import TypeTreeError, UnityVersionFallbackError
from UnityPy.files import BundleFile
from UnityPy.streams import EndianBinaryReader
from metal_shaders import Compiler, DX11, METAL, convert_shader, entries, metal_envelope, program_offset, u32
from resource_catalog import market_info
from shader_inventory import GPU_CLASSES, shader_inventory

LOCAL = '{UnityEngine.AddressableAssets.Addressables.RuntimePath}'
ROW = struct.Struct('<7i')
HEX = re.compile(r'[a-f0-9]{32}')
CACHE_FORMAT = 1


class BundleChecksum(BundleFile):
    # Unity 的 CRC32 覆盖解压后的所有块，包含各文件之间的对齐字节。
    def read_files(self, reader, directory_info):
        self.crc = zlib.crc32(reader.bytes)


def bundle_options(extra, start):
    if extra[start] != 7:
        raise ValueError('无法识别 Addressables 资源元数据类型')
    offset = start + 1
    for _ in range(2):
        offset += 1 + extra[offset]
    length, = struct.unpack_from('<I', extra, offset)
    return json.loads(extra[offset + 4:offset + 4 + length].decode('utf-16-le'))


def catalog_bundles(catalog):
    ids = catalog['m_InternalIds']
    extra = base64.b64decode(catalog['m_ExtraDataString'])
    rows = base64.b64decode(catalog['m_EntryDataString'])
    if len(rows) != 4 + ROW.size * struct.unpack_from('<I', rows)[0]:
        raise ValueError('Addressables 位置表不完整')
    remote = {}
    local = set()
    for idx, _, _, _, start, _, _ in ROW.iter_unpack(memoryview(rows)[4:]):
        location = ids[idx]
        if start < 0 or not location.endswith('.bundle'):
            continue
        if location.startswith(LOCAL):
            local.add(location)
            continue
        opts = bundle_options(extra, start)
        key, version = opts['m_BundleName'], opts['m_Hash']
        if not all(isinstance(v, str) and HEX.fullmatch(v) for v in (key, version)):
            raise ValueError(f'未识别的资源标识：{location}')
        identity = key + '-' + version
        crc = opts['m_Crc']
        if identity in remote and remote[identity][1] != crc:
            raise ValueError(f'同一资源版本出现冲突的 CRC：{identity}')
        remote[identity] = (location.replace('\\', '/').rsplit('/', 1)[-1], crc)
    return remote, len(local)


def source_stamp(path, *, artifact=False):
    st = path.stat()
    stamp = f'{st.st_dev}:{st.st_ino}:{st.st_size}:{st.st_mtime_ns}'
    # 发布的代次与构建暂存通过硬链接共享产物，由此导致的 ctime 变化不影响内容。
    return stamp if artifact else f'{stamp}:{st.st_ctime_ns}'


def json_bytes(value):
    return json.dumps(value, ensure_ascii=False, separators=(',', ':')).encode('utf-8')


def atomic_bytes(path, data):
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as temp:
        temp.write(data)
    try:
        os.replace(temp.name, path)
    finally:
        Path(temp.name).unlink(missing_ok=True)


def link_or_copy(source, target):
    try:
        os.link(source, target)
    except OSError:
        shutil.copyfile(source, target)


@contextmanager
def exclusive(directory):
    directory.mkdir(parents=True, exist_ok=True)
    with (directory / '.lock').open('a+b') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        yield


def stage_problem(tree):
    for sub in tree['m_ParsedForm']['m_SubShaders']:
        for ps in sub['m_Passes']:
            for stage in ('progHull', 'progDomain', 'progGeometry'):
                if any(ps.get(stage, {}).get('m_PlayerSubPrograms', [])):
                    return f'原版包含未移植的着色阶段 {stage}'
    return '没有可转换的顶点或片元程序'


def process_bundle(source, original_crc, converted, compiler):
    info = {'state': 'no_shader', 'shader_count': 0}
    try:
        if shader_inventory(source) == 0:
            return info
    except NotImplementedError:
        pass  # 完整读取其他受 UnityPy 支持的布局，不把未知格式误记成无 Shader。
    raw = source.read_bytes()
    if original_crc and BundleChecksum(EndianBinaryReader(raw), None).crc != original_crc:
        raise ValueError('下载缓存与当前目录的 CRC32 不符')
    env = UnityPy.load(raw)
    if not isinstance(env.file, BundleFile):
        raise ValueError('当前资源不是 Unity 资源包')
    issues = []
    changed = 0
    for obj in env.objects:
        if obj.class_id not in GPU_CLASSES:
            continue
        info['shader_count'] += 1
        name = GPU_CLASSES[obj.class_id]
        try:
            tree = obj.read_typetree()
            if obj.type.name != 'Shader':
                name = tree.get('m_Name') or name
                reason = f'尚无 {obj.type.name} 转换器'
            else:
                name = tree['m_ParsedForm']['m_Name']
                if METAL in tree['platforms']:
                    continue
                if tree['platforms'] != [DX11]:
                    reason = f'未识别的原始平台 {tree["platforms"]}'
                elif convert_shader(tree, compiler):
                    obj.save_typetree(tree)
                    changed += 1
                    continue
                else:
                    reason = stage_problem(tree)
        except subprocess.CalledProcessError as exc:
            reason = f'{Path(exc.cmd[0]).name} 退出 {exc.returncode}：{exc.stderr.decode(errors="replace")[:1200]}'
        except (ValueError, KeyError, IndexError, NotImplementedError, TypeTreeError, struct.error) as exc:
            reason = f'{type(exc).__name__}：{exc}'
        issues.append({'file': obj.assets_file.name, 'path_id': obj.path_id, 'shader': name, 'reason': reason})
    if issues:
        info['issues'] = issues
    if not changed:
        if info['shader_count']:
            info['state'] = 'unsupported' if issues else 'native_metal'
        return info
    # 只对成功的 Shader 写回，其余对象（包括不支持的 Shader）保留原始字节。
    result = env.file.save(packer='original')
    digest = hashlib.sha256(result).hexdigest()[:32]
    crc = BundleChecksum(EndianBinaryReader(result), None).crc
    atomic_bytes(converted, result)
    info.update(state='partial' if issues else 'converted', converted=changed, hash=digest, crc=crc, size=len(result))
    return info


def staged_progress(stage):
    last = None
    last_time = 0.0

    def update(done, total):
        nonlocal last, last_time
        now = time.monotonic()
        if (done, total) != last and (last is None or total != last[1] or done == total or now - last_time >= 0.2):
            print(f'BD2PROGRESS\t{stage}\t{done}\t{total}', flush=True)
            last, last_time = (done, total), now
    return update


def shipped_index(data, *, required=False):
    directory = data / 'StreamingAssets/bd2-metal'
    index = directory / 'bundles.tsv'
    remote, local = {}, {}
    if not index.is_file():
        if required:
            raise FileNotFoundError(f'安装内缺少需要核验的 Metal 索引：{index}')
        return remote, local
    for line in index.read_text(encoding='utf-8').splitlines():
        category, key, version, digest, crc, size = line.split('\t')
        if category not in ('local', 'cached') or not HEX.fullmatch(digest) or not HEX.fullmatch(version):
            raise ValueError('随包 Metal 索引格式无效')
        spec = {'hash': digest, 'crc': int(crc), 'size': int(size)}
        if category == 'local':
            if Path(key).name != key or not key.endswith('.bundle'):
                raise ValueError('随包 Metal 资源路径无效')
            local[key] = (data / 'StreamingAssets/aa' / key, spec)
        else:
            if not HEX.fullmatch(key):
                raise ValueError('随包 Metal 资源标识无效')
            identity = key + '-' + version
            remote[identity] = (directory / (identity + '.bundle'), spec)
    inventory = directory / 'report.json'
    if remote and inventory.is_file():
        for row in json.loads(inventory.read_bytes())['bundles']:
            identity = row['key'] + '-' + row['version']
            if identity in remote and 'shader_count' in row:
                remote[identity][1]['shader_count'] = row['shader_count']
                if row.get('issues'):
                    remote[identity][1]['issues'] = row['issues']
    return remote, local


# 这些原厂已保留的本地水体/VR 阶段不在 macOS 的可执行渲染路径。
LOCAL_UNPORTED = {
    ('shared-game-shader_assets_all.bundle', 'URPWater/Tessellation'): 'progHull',
    ('shared-unitydefault-shader_assets_all.bundle', 'Universal Render Pipeline/VR/SpatialMapping/Wireframe'): 'progGeometry',
}


def verify_shader(tree):
    blobs = entries(tree, METAL)
    checked = set()
    for sub in tree['m_ParsedForm']['m_SubShaders']:
        for ps in sub['m_Passes']:
            for stage, expected in (('progVertex', 23), ('progFragment', 24)):
                for tier in ps[stage]['m_PlayerSubPrograms']:
                    for program in tier:
                        kind = program['m_GpuProgramType']
                        if kind not in (23, 24) and tree['platforms'] != [METAL]:
                            continue  # 发行方的多平台程序只检查 Metal 分支。
                        idx = program['m_BlobIndex']
                        if kind != expected or idx < 0 or idx >= len(blobs) or u32(blobs[idx], 4) != kind:
                            raise ValueError(f'{stage} 引用无效的 Metal 程序 {idx}')
                        if idx in checked:
                            continue
                        blob = blobs[idx]
                        off = program_offset(blob)
                        size = u32(blob, off)
                        code = blob[off + 4:off + 4 + size]
                        if len(code) != size or len(code) < 9 or u32(code, 0) != 0xF00DCAFE:
                            raise ValueError(f'{stage} 程序 {idx} 的 Metal 头或长度错误')
                        entry = u32(code, 4)
                        end = code.find(b'\0', entry)
                        if entry < 8 or end <= entry or end + 1 >= size:
                            raise ValueError(f'{stage} 程序 {idx} 缺少 Metal 入口或负载')
                        payload = code[end + 1:]
                        if b'MTLB' not in payload[:64] and not (
                            b'metal_stdlib' in payload and code[entry:end] in payload
                        ):
                            raise ValueError(f'{stage} 程序 {idx} 缺少可识别的 MSL 或 Metal 库')
                        checked.add(idx)
    if not checked:
        raise ValueError('Metal 平台缺少可用的顶点/片元程序')
    return len(checked)


def verify_artifact(db, identity, path, spec, *, local=False):
    # 完整性与渲染平台是不同的检查，只有两者均通过，才写入可复用的核验记录。
    stamp = source_stamp(path)
    expected = (spec['hash'], spec['crc'], spec['size'], spec.get('shader_count'), local)
    key = json.dumps(expected)
    previous = db.execute('SELECT proof FROM metal_proofs_v1 WHERE id=? AND stamp=? AND expected=?',
                          (identity, stamp, key)).fetchone()
    if previous:
        return json.loads(previous[0]), True
    raw = path.read_bytes()
    if len(raw) != spec['size'] or (spec['hash'] and hashlib.sha256(raw).hexdigest()[:32] != spec['hash']):
        raise ValueError('资源文件大小或 SHA-256 与索引不符')
    if spec['crc'] is not None and BundleChecksum(EndianBinaryReader(raw), None).crc != spec['crc']:
        raise ValueError('资源的 Unity 解压 CRC32 与索引不符')
    env = UnityPy.load(raw)
    if not isinstance(env.file, BundleFile):
        raise ValueError('着色器产物不是 Unity 资源包')
    inspected = verified = programs = 0
    retained = []
    for obj in env.objects:
        if obj.class_id not in GPU_CLASSES:
            continue
        inspected += 1
        if obj.type.name != 'Shader':
            raise ValueError(f'无法核验 {obj.type.name} 的 Metal 程序')
        tree = obj.read_typetree()
        name = tree['m_ParsedForm']['m_Name']
        if METAL not in tree['platforms']:
            passes = [ps for sub in tree['m_ParsedForm']['m_SubShaders'] for ps in sub['m_Passes']]
            stages = ('progVertex', 'progFragment', 'progHull', 'progDomain', 'progGeometry')
            stripped = not any(any(ps[stage]['m_PlayerSubPrograms']) for ps in passes for stage in stages)
            known = LOCAL_UNPORTED.get((path.name, name)) if local else None
            if local and (stripped or (known and any(any(ps[known]['m_PlayerSubPrograms']) for ps in passes))):
                retained.append({'shader': name, 'path_id': obj.path_id, 'reason': known or '原包已裁切程序'})
                continue
            raise ValueError(f'{name}（{obj.path_id}）缺少 Metal 平台，实际为 {tree["platforms"]}')
        try:
            programs += verify_shader(tree)
        except (ValueError, KeyError, IndexError, struct.error) as exc:
            raise ValueError(f'{name}（{obj.path_id}）的 Metal 程序验证失败：{exc}') from exc
        verified += 1
    if not verified or (expected[3] is not None and inspected != expected[3]):
        raise ValueError(f'着色器对象数量与预期不一致：实际 {inspected}，已验证 {verified}，预期 {expected[3]}')
    if source_stamp(path) != stamp:
        raise ValueError('核验过程中资源文件已发生变化')
    proof = {'shader_count': inspected, 'metal_shaders': verified, 'metal_programs': programs}
    if retained:
        proof['retained_local'] = retained
    db.execute('INSERT OR REPLACE INTO metal_proofs_v1 VALUES (?,?,?,?)', (identity, stamp, key, json.dumps(proof)))
    return proof, False


PROCESS_ERRORS = (OSError, ValueError, KeyError, IndexError, EOFError, NotImplementedError, TypeTreeError,
                  UnityVersionFallbackError, struct.error, RuntimeError)


def preprocess(catalog_path, download_cache, compiler, state_root, shipped=(), *, local_artifacts=None,
               verify=False, progress=None):
    started = time.monotonic()
    raw_catalog = catalog_path.read_bytes()
    catalog_hash = hashlib.sha256(raw_catalog).hexdigest()
    packages, local_count = catalog_bundles(json.loads(raw_catalog))
    state_dir = state_root / f'v{CACHE_FORMAT}-{compiler.cache.name}-{UnityPy.__version__}-{hashlib.sha256(compiler.envelope).hexdigest()[:16]}'
    state_dir.mkdir(parents=True, exist_ok=True)
    objects = state_dir / 'objects'
    objects.mkdir(exist_ok=True)
    counts = Counter()
    available = 0
    hits = 0
    verified_now = verified_hits = 0
    local_results = []
    local_artifacts = local_artifacts or {}
    total = len(packages) + len(local_artifacts)
    if progress:
        progress(0, total)
    report_rows = []
    records = []
    print(f'当前目录有 {len(packages)} 个远程资源、{local_count} 个随包资源，开始核对 Metal 缓存。', flush=True)
    with sqlite3.connect(state_dir / 'inventory.sqlite', timeout=60) as db:
        db.execute('CREATE TABLE IF NOT EXISTS inventory (id TEXT PRIMARY KEY, stamp TEXT, crc INTEGER, result TEXT, output_stamp TEXT)')
        db.execute('CREATE TABLE IF NOT EXISTS shipped (id TEXT PRIMARY KEY, stamp TEXT, object_count INTEGER)')
        db.execute('CREATE TABLE IF NOT EXISTS metal_proofs_v1 (id TEXT PRIMARY KEY, stamp TEXT, expected TEXT, proof TEXT)')
        for i, (name, (bundle, spec)) in enumerate(local_artifacts.items(), 1):
            try:
                proof, reused = verify_artifact(db, 'local:' + name, bundle, spec, local=True)
                verified_hits += reused
                verified_now += not reused
                local_results.append({'name': name, 'verified': True, **proof})
            except PROCESS_ERRORS as exc:
                local_results.append({'name': name, 'verified': False, 'error': str(exc)})
            if progress:
                progress(i, total)
        for i, (identity, (name, crc)) in enumerate(packages.items(), 1):
            key, version = identity.split('-')
            source = download_cache / key / version / '__data'
            cached_file = objects / (identity + '.bundle')
            present = source.is_file()
            available += present
            if identity in shipped and (verify or shipped[identity][0].is_file()):
                bundle, spec = shipped[identity]
                try:
                    if verify:
                        proof, reused = verify_artifact(db, 'shipped:' + identity, bundle, spec)
                        verified_hits += reused
                        verified_now += not reused
                    else:
                        proof = {k: spec[k] for k in ('shader_count', 'issues') if k in spec}
                        if 'shader_count' not in proof:
                            stamp = source_stamp(bundle, artifact=True)
                            found = db.execute('SELECT object_count FROM shipped WHERE id=? AND stamp=?', (identity, stamp)).fetchone()
                            object_count = found[0] if found else shader_inventory(bundle)
                            if not found:
                                db.execute('INSERT OR REPLACE INTO shipped VALUES (?,?,?)', (identity, stamp, object_count))
                            proof['shader_count'] = object_count
                    result = {'state': 'shipped', **proof}
                except PROCESS_ERRORS as exc:
                    result = {'state': 'failed', 'error': f'随包 Metal 资源核验失败：{exc}'}
            elif not present:
                result = {'state':'missing'}
            else:
                try:
                    stamp = source_stamp(source)
                    found = db.execute('SELECT result, output_stamp FROM inventory WHERE id=? AND stamp=? AND crc=?',
                                       (identity, stamp, crc)).fetchone()
                    result = json.loads(found[0]) if found else None
                    if result and found[1]:
                        if not cached_file.is_file() or source_stamp(cached_file, artifact=True) != found[1]:
                            result = None
                    if result is None:
                        result = process_bundle(source, crc, cached_file, compiler)
                        if source_stamp(source) != stamp:
                            raise ValueError('预处理期间原始缓存发生变化，稍后重试')
                        output_stamp = source_stamp(cached_file, artifact=True) if 'hash' in result else ''
                        db.execute('INSERT OR REPLACE INTO inventory VALUES (?,?,?,?,?)',
                                   (identity, stamp, crc, json.dumps(result, ensure_ascii=False), output_stamp))
                    else:
                        hits += 1
                    if verify and result['state'] in ('converted', 'native_metal'):
                        if result['state'] == 'converted':
                            proof, reused = verify_artifact(db, identity, cached_file, result)
                        else:
                            raw_spec = {'hash': None, 'crc': crc or None, 'size': source.stat().st_size,
                                        'shader_count': result['shader_count']}
                            proof, reused = verify_artifact(db, identity, source, raw_spec)
                        verified_hits += reused
                        verified_now += not reused
                        result.update(proof)
                except PROCESS_ERRORS as exc:
                    if verify:
                        # 下次以原始包再转换，不能把一次未通过的产物永久命中为成功。
                        db.execute('DELETE FROM inventory WHERE id=?', (identity,))
                        db.execute('DELETE FROM metal_proofs_v1 WHERE id=?', (identity,))
                    result = {'state': 'failed', 'error': f'{type(exc).__name__}：{exc}'}
                if 'hash' in result:
                    records.append(('cached', key, version, result['hash'], result['crc'], result['size']))
            counts[result['state']] += 1
            report_rows.append({'key':key, 'version':version, 'name':name, **result})
            if verify and result['state'] in ('partial', 'unsupported'):
                db.execute('DELETE FROM inventory WHERE id=?', (identity,))
            if progress:
                progress(i + len(local_artifacts), total)
            if i % 500 == 0 or i == len(packages):
                db.commit()
                print(f'已核对 {i}/{len(packages)} 个资源，转换结果 {len(records)} 个，缓存命中 {hits} 个。', flush=True)
    totals = {k:counts[k] for k in ('shipped','missing','no_shader','native_metal','converted','partial','unsupported','failed')}
    report = {'catalog_sha256':catalog_hash, 'local_count':local_count, 'remote_count':len(packages),
              'cached_sources':available, 'missing_sources':len(packages)-available, 'states':totals,
              'candidates':sum(1 for row in report_rows if row.get('shader_count', 0)),
              'shader_objects':sum(row.get('shader_count',0) for row in report_rows),
              'converted_shaders':sum(row.get('converted',0) for row in report_rows), 'cache_hits':hits,
              'seconds':round(time.monotonic()-started,3), 'bundles':report_rows}
    if verify:
        report.update(verified_now=verified_now, verified_reused=verified_hits, local_artifacts=local_results)
    print(f"已转换 {len(records)} 个包，随包已有 {counts['shipped']} 个，未下载 {counts['missing']} 个，"
          f"部分转换 {counts['partial']} 个、不支持 {counts['unsupported']} 个、读取失败 {counts['failed']} 个。", flush=True)
    return records, report, objects


def tsv(records):
    return ''.join('\t'.join(map(str, r)) + '\n' for r in records).encode('utf-8')


def publish(output, records, objects, report):
    index = tsv(records)
    generations = output / 'generations'
    generations.mkdir(exist_ok=True)
    pointer = output / 'current'
    names = [f'{key}-{version}.bundle' for _, key, version, *_ in records]
    ready = False
    if pointer.is_symlink():
        previous = pointer.resolve()
        if previous.parent == generations.resolve() and (previous / 'bundles.tsv').is_file():
            ready = (previous / 'bundles.tsv').read_bytes() == index and all(
                (previous / name).is_file() and (previous / name).samefile(objects / name) for name in names)
    if not ready:
        # 本地缓存与代次在同一卷。旧版本只链接旧 inode，重建或恢复时不会改变已发布内容。
        generation = Path(tempfile.mkdtemp(prefix='metal-', dir=generations))
        try:
            with sqlite3.connect(objects.parent / 'inventory.sqlite') as db:
                for name in names:
                    source = objects / name
                    before = source_stamp(source)
                    os.link(source, generation / name)
                    if 'verified_now' in report:
                        # 此次发布新建硬链接会更新同一 inode 的 ctime。只承接建链前仍匹配的核验凭据。
                        db.execute('UPDATE metal_proofs_v1 SET stamp=? WHERE id=? AND stamp=?',
                                   (source_stamp(source), name.removesuffix('.bundle'), before))
            (generation / 'bundles.tsv').write_bytes(index)
            temp_link = output / '.next-current'
            temp_link.unlink(missing_ok=True)
            temp_link.symlink_to(generation.relative_to(output), target_is_directory=True)
            os.replace(temp_link, pointer)
        except BaseException:
            shutil.rmtree(generation)
            raise
    atomic_bytes(output / 'report.json', json_bytes(report))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    if sys.argv[1:2] == ['--client-version']:
        parser.add_argument('--client-version', required=True, metavar='已安装版本', help='查询独立 PC 渠道的官方客户端版本')
        print(market_info(parser.parse_args().client_version).version)
        return
    for name in ('data','catalog','download-cache','output','vkd','cross'):
        parser.add_argument('--' + name, required=True, type=Path)
    parser.add_argument('--prepare-game', action='store_true', help='补全当版资源并核验 Metal 程序，通过后才发布可启动索引')
    args = parser.parse_args()
    with exclusive(args.output):
        work = args.output / '.work'
        catalog = args.catalog
        resources = None
        if args.prepare_game:
            from resource_catalog import prepare_catalog
            from resource_download import sync_resources
            resource_progress = staged_progress('resources')
            resource_progress(0, 0)
            catalog = prepare_catalog(args.data, args.catalog, args.output)
            resources = sync_resources(catalog, args.download_cache, work, resource_progress)
        compiler = Compiler(metal_envelope(args.data / 'Resources/unity default resources'), str(args.vkd), str(args.cross), work / 'msl')
        shipped, local = shipped_index(args.data, required=args.prepare_game)
        records, report, objects = preprocess(catalog, args.download_cache, compiler, work, shipped,
                                              local_artifacts=local if args.prepare_game else None,
                                              verify=args.prepare_game,
                                              progress=staged_progress('shaders') if args.prepare_game else None)
        if args.prepare_game:
            report['resources'] = resources
            bad = [r for r in report['bundles'] if r['state'] in ('missing', 'failed', 'unsupported', 'partial')]
            bad.extend(r for r in report['local_artifacts'] if not r['verified'])
            if bad or report['missing_sources']:
                atomic_bytes(args.output / 'report.json', json_bytes(report))
                detail = ', '.join(r['name'] + ('：' + r['error'] if r.get('error') else '') for r in bad[:3])
                raise RuntimeError(f"游戏资源未通过启动核验（{len(bad)} 项异常、{report['missing_sources']} 个源包缺失）。{detail}")
        publish(args.output, records, objects, report)
    print(f'预处理报告：{args.output / "report.json"}', flush=True)


if __name__ == '__main__':
    main()
