"""为原生 Player 设置 Metal、桌面窗口和本地 Addressables 资源位置。"""
import argparse
import base64
import hashlib
import json
import struct
from pathlib import Path

import UnityPy
from UnityPy.streams import EndianBinaryReader
from assembly_manifest import register_assembly
from metal_shaders import Compiler, metal_envelope
from preprocess_shaders import BundleChecksum, exclusive, json_bytes, link_or_copy, preprocess, tsv
from resource_catalog import LOCAL, ROW, bundle_options, read_bundle_catalog


def configure_player(source, destination):
    env = UnityPy.load(str(source / "globalgamemanagers"))
    for kind in ("BuildSettings", "PlayerSettings"):
        obj, = (o for o in env.objects if o.type.name == kind)
        tree = obj.read_typetree()
        if kind == "BuildSettings":
            if tree["m_GraphicsAPIs"] != [2] or not tree["scenes"][0].endswith("/Splash.unity"):
                raise ValueError("未识别当前版本的图形 API 或启动场景")
            tree["m_GraphicsAPIs"] = [16]
        else:
            tree.update(fullscreenMode=3, defaultIsNativeResolution=False,
                        defaultScreenWidth=960, defaultScreenHeight=540)
        obj.save_typetree(tree)
    (destination / "globalgamemanagers").write_bytes(env.file.save())


def local_catalog(source, destination):
    src, dst = (p / "StreamingAssets/aa" for p in (source, destination))
    catalog = json.loads((src / "catalog.json").read_text(encoding="utf-8-sig"))
    ids = catalog["m_InternalIds"]
    extra = base64.b64decode(catalog["m_ExtraDataString"])
    rows = bytearray(base64.b64decode(catalog["m_EntryDataString"]))
    appended = bytearray()
    changed = {}
    installed = []
    for i in range(struct.unpack_from("<i", rows)[0]):
        offset = 4 + i * ROW.size
        id_index, _, _, _, start, _, _ = ROW.unpack_from(rows, offset)
        location = ids[id_index]
        if not location.startswith(LOCAL) or start < 0:
            continue
        location = ids[id_index] = location.replace("\\", "/")
        name = location.removeprefix(LOCAL + "/")
        before, after = src / name, dst / name
        if not after.is_file():
            raise FileNotFoundError(after)
        if start in changed:
            struct.pack_into("<i", rows, offset + 16, changed[start])
            continue
        raw = after.read_bytes()
        if before.stat().st_size == len(raw) and before.read_bytes() == raw:
            continue
        options, length_offset = bundle_options(extra, start)
        if options["m_Crc"] and BundleChecksum(EndianBinaryReader(before.read_bytes()), None).crc != options["m_Crc"]:
            raise ValueError(f"原始 CRC 校验失败：{name}")
        source_hash = options["m_Hash"]
        options.update(m_BundleSize=len(raw), m_Crc=BundleChecksum(EndianBinaryReader(raw), None).crc,
                       m_Hash=hashlib.sha256(raw).hexdigest()[:32])
        installed.append(("local", name, source_hash, options["m_Hash"], options["m_Crc"], len(raw)))
        payload = json.dumps(options, separators=(",", ":")).encode("utf-16-le")
        # 位置表保存绝对偏移。追加改动条目，所有远程资源的序列化记录仍逐字节复用。
        changed[start] = len(extra) + len(appended)
        struct.pack_into("<i", rows, offset + 16, changed[start])
        appended.extend(extra[start:length_offset] + struct.pack("<I", len(payload)) + payload)
    catalog["m_EntryDataString"] = base64.b64encode(rows).decode()
    catalog["m_ExtraDataString"] = base64.b64encode(extra + appended).decode()
    (dst / "catalog.json").write_bytes(json_bytes(catalog))
    print(f"已为 {len(changed)} 个本地资源包更新大小、CRC32 和缓存标识。")
    return installed


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("destination", type=Path)
    parser.add_argument("--vkd", required=True)
    parser.add_argument("--cross", required=True)
    parser.add_argument("--shader-cache", required=True, type=Path)
    parser.add_argument("--download-cache", required=True, type=Path)
    parser.add_argument("--update-catalog", required=True, type=Path)
    args = parser.parse_args()
    if args.source.resolve() == args.destination.resolve():
        parser.error("输入与目标目录必须不同")
    configure_player(args.source, args.destination)
    records = local_catalog(args.source, args.destination)
    output = args.destination / "StreamingAssets/bd2-metal"
    output.mkdir(exist_ok=True)
    catalog = args.update_catalog if args.update_catalog.is_file() else args.source / "StreamingAssets/aa/catalog.json"
    compiler = Compiler(metal_envelope(args.source / "Resources/unity default resources"), args.vkd, args.cross, args.shader_cache)
    cache = args.shader_cache / 'full-version'
    with exclusive(cache):
        converted, report, objects = preprocess(read_bundle_catalog(catalog), args.download_cache, compiler, cache)
        for _, key, version, *_ in converted:
            name = f'{key}-{version}.bundle'
            link_or_copy(objects / name, output / name)
        (output / 'bundles.tsv').write_bytes(tsv(records + converted))
        (output / 'report.json').write_bytes(json_bytes(report))
    register_assembly(args.source, args.destination, 'BD2MacOS.dll')
