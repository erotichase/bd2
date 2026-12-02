"""离线把发行包中的 DXBC 顶点/片元变体重新编译为 Unity 可加载的 Metal 程序。"""
import argparse
import hashlib
import os
import re
import shutil
import struct
import subprocess
import tempfile
from pathlib import Path

import lz4.block
import UnityPy
from UnityPy.files import BundleFile
from UnityPy.streams import EndianBinaryReader

UnityPy.config.FALLBACK_UNITY_VERSION = "2022.3.62f2"
DX11, METAL = 4, 14
PROGRAM_TYPES = {15: 23, 16: 23, 17: 24, 18: 24}
CHANNEL = {"POSITION": 0, "NORMAL": 1, "TANGENT": 2, "COLOR": 3, "TEXCOORD": 4,
           "BLENDWEIGHT": 12, "BLENDINDICES": 13}
ENTRY_SIZE = 12


def u32(data, pos):
    return struct.unpack_from("<I", data, pos)[0]


def aligned(size):
    return (size + 3) & ~3


def entries(tree, platform):
    index = tree["platforms"].index(platform)
    packed = bytes(tree["compressedBlob"])
    segments = [
        lz4.block.decompress(packed[start:start + count], uncompressed_size=size)
        for start, count, size in zip(tree["offsets"][index], tree["compressedLengths"][index],
                                      tree["decompressedLengths"][index], strict=True)
    ]
    table = segments[0]
    result = []
    for i in range(u32(table, 0)):
        start, size, segment = struct.unpack_from("<3I", table, 4 + i * ENTRY_SIZE)
        result.append(segments[segment][start:start + size])
        if len(result[-1]) != size:
            raise ValueError("着色器分块长度错误")
    return result


def program_offset(entry):
    pos = 28
    for _ in range(u32(entry, 24)):
        pos += 4 + aligned(u32(entry, pos))
    return pos


def metal_envelope(default_resources):
    # 版本相关的编译标记和入口名取自同一发行包内的原生 Metal 子程序。
    env = UnityPy.load(str(default_resources))
    for obj in env.objects:
        if obj.type.name != "Shader":
            continue
        t = obj.read_typetree()
        if METAL not in t["platforms"]:
            continue
        for entry in entries(t, METAL):
            if u32(entry, 4) != 23:
                continue
            off = program_offset(entry)
            code = entry[off + 4:off + 4 + u32(entry, off)]
            function = u32(code, 4)
            end = code.index(0, function) + 1
            if code[function:end] == b"xlatMtlMain\0":
                return code[:end]
    raise ValueError("发行包中缺少同版本的 Metal 编译标记")


def dxbc_signature(dx, direction):
    """读取寄存器与 HLSL 语义，避免把片元反射位置误作顶点属性位置。"""
    for i in range(u32(dx, 28)):
        off = u32(dx, 32 + i * 4)
        tag = dx[off:off + 4]
        if tag not in (direction + b"SGN", direction + b"SG1", direction + b"SG5"):
            continue
        data = dx[off + 8:off + 8 + u32(dx, off + 4)]
        stride = {b"N": 24, b"1": 32, b"5": 28}[tag[-1:]]
        result = {}
        for j in range(u32(data, 0)):
            pos = 8 + j * stride + (4 if stride != 24 else 0)
            name_at, number, _, _, register = struct.unpack_from("<5I", data, pos)
            name = data[name_at:data.index(0, name_at)].decode("ascii").upper()
            result[register] = (name, number)
        return result
    return {}


def unity_msl(source, dx, vertex):
    # SPIRV-Cross 默认按活跃资源紧凑编号；Unity 的参数块沿用 DXBC 中的寄存器号。
    for name, attr in ((r"cb(\d+)_\d+", "buffer"), (r"t(\d+)", "texture"), (r"s(\d+)", "sampler")):
        pattern = rf"\b({name})\s+\[\[{attr}\(\d+\)\]\]"
        source = re.sub(pattern, lambda m: f"{m[1]} [[{attr}({m[2]})]]", source)
    sig = dxbc_signature(dx, b"O" if vertex else b"I")

    def varying(match):
        key = int(match[1])
        if key not in sig:
            return match[0]
        name, index = sig[key]
        return f"user({name}{index})"

    source = re.sub(r"user\(locn(\d+)\)", varying, source)
    if not vertex and "[[color(" in source:
        slots = sorted(set(map(int, re.findall(r"\[\[color\((\d+)\)\]\]", source))))
        constants = "constant uint rp_output_remap_mask [[function_constant(1)]];\n"
        for slot in slots:
            constants += f"constant uint bd2Target{slot} = (rp_output_remap_mask >> {4 * slot}) & 15;\n"
            source = source.replace(f"[[color({slot})]]", f"[[color(bd2Target{slot})]]")
        source = source.replace("using namespace metal;", "using namespace metal;\n" + constants, 1)
    return source.encode()


def variant_samplers(blob):
    """读取 Unity 2022 单个变体参数块里的独立采样器。"""
    reader = EndianBinaryReader(blob, endian="<")
    if reader.read_u_int() != 202012090:
        raise ValueError("未识别着色器变体参数版本")

    def skip_fields():
        for _ in range(reader.read_u_int()):
            reader.read_aligned_string()
            reader.Position += 24  # 类型、行列数、矩阵标志、数组长度、字节偏移

    for _ in range(reader.read_u_int()):
        reader.read_aligned_string()
        reader.Position += 4  # 常量缓冲区大小
        skip_fields()
        for _ in range(reader.read_u_int()):
            reader.read_aligned_string()
            reader.Position += 12  # 结构体起始位置、数组长度、元素大小
            skip_fields()

    samplers = {}
    for _ in range(reader.read_u_int()):
        reader.read_aligned_string()
        kind, slot, value = reader.read_u_int_array(3)
        if kind == 0:
            reader.Position += 4  # 纹理维度与多重采样标志
        elif kind == 4:
            samplers[slot] = value
        elif kind not in (1, 2, 3):
            raise ValueError(f"未识别着色器资源参数类型 {kind}")
    if reader.Position != reader.Length:
        raise ValueError("着色器变体参数长度错误")
    return samplers


def metal_samplers(source, bindings):
    # 与 Unity 的 Metal 编译器一致，独立采样状态直接写入 MSL。与纹理配对的采样器仍由 Player 绑定。
    declarations = []
    for slot, state in bindings:
        filters = ("filter::nearest", "filter::linear, mip_filter::nearest", "filter::linear, mip_filter::linear")
        if state & ~0x1FF or (state & 3) >= len(filters):
            raise ValueError(f"未识别独立采样器状态 {state}")
        options = [filters[state & 3]]
        wrap = ("repeat", "clamp_to_edge", "mirrored_repeat", "mirrored_repeat")
        axes = [wrap[(state >> shift) & 3] for shift in (2, 4, 6)]
        if len(set(axes)) == 1:
            options.append(f"address::{axes[0]}")
        else:
            options.extend(f"{axis}_address::{mode}" for axis, mode in zip("str", axes))
        if state & 0x100:
            options.append("compare_func::greater_equal")
        argument = f", sampler s{slot} [[sampler({slot})]]".encode()
        if source.count(argument) != 1:
            raise ValueError(f"Metal 入口未找到独立采样器 s{slot}")
        source = source.replace(argument, b"", 1)
        declarations.append(f"constexpr sampler s{slot}({', '.join(options)});")
    if declarations:
        source = source.replace(b"using namespace metal;", b"using namespace metal;\n" +
                                "\n".join(declarations).encode(), 1)
    return source


class Compiler:
    def __init__(self, envelope, vkd, cross, cache):
        self.envelope = envelope
        self.vkd = vkd
        self.cross = cross
        # 编译工具或绑定算法变化时重新生成。缓存不随应用分发。
        signature = hashlib.sha256(Path(__file__).read_bytes())
        for executable in (vkd, cross):
            with open(shutil.which(executable) or executable, "rb") as binary:
                signature.update(hashlib.file_digest(binary, "sha256").digest())
        self.cache = cache / signature.hexdigest()[:16]
        self.cache.mkdir(parents=True, exist_ok=True)

    def program(self, original, metal_type, samplers):
        at = program_offset(original)
        code = original[at + 4:at + 4 + u32(original, at)]
        start = code.index(b"DXBC")
        dx = code[start:start + u32(code, start + 24)]
        vertex = metal_type == 23
        path = self.cache / (hashlib.sha256(dx).hexdigest() + ".metal")
        if not path.exists():
            intermediate = subprocess.run([self.vkd, "-x", "dxbc-tpf", "-b", "spirv-binary"],
                                          input=dx, capture_output=True, check=True)
            result = subprocess.run([self.cross, "-", "--msl", "--msl-version", "20100",
                                     "--rename-entry-point", "main", "xlatMtlMain",
                                     "vert" if vertex else "frag"], input=intermediate.stdout,
                                    capture_output=True, check=True)
            with tempfile.NamedTemporaryFile(dir=self.cache, delete=False) as temp:
                temp.write(unity_msl(result.stdout.decode(), dx, vertex))
            os.replace(temp.name, path)
        msl = self.envelope + metal_samplers(path.read_bytes(), samplers)
        header = bytearray(original[:at])
        struct.pack_into("<I", header, 4, metal_type)
        tail = bytearray(original[aligned(at + 4 + len(code)):])
        if vertex:
            sig = dxbc_signature(dx, b"I")
            indices = {CHANNEL[n] + i: loc for loc, (n, i) in sig.items() if n in CHANNEL}
            for j in range(u32(tail, 4)):
                field = 8 + 8 * j
                channel = u32(tail, field)
                if channel not in indices:
                    raise ValueError(f"顶点通道 {channel} 不在输入签名中：{sig}")
                # Unity 用 kShaderVertexCompAttr0（13）开始描述 Metal 顶点输入。
                struct.pack_into("<I", tail, field + 4, 13 + indices[channel])
        return header + struct.pack("<I", len(msl)) + msl.ljust(aligned(len(msl)), b"\0") + tail


def repack(tree, blobs):
    # 第一段还要容纳全部条目的寻址表；条目不跨段。
    table = bytearray(4 + ENTRY_SIZE * len(blobs))
    struct.pack_into("<I", table, 0, len(blobs))
    segments = [table]
    for i, blob in enumerate(blobs):
        if len(segments[-1]) + len(blob) > 1024 * 1024:
            segments.append(bytearray())
        segment = segments[-1]
        struct.pack_into("<3I", table, 4 + i * ENTRY_SIZE, len(segment), len(blob), len(segments) - 1)
        segment.extend(blob)
    packed = bytearray()
    offsets, lengths = [], []
    for segment in segments:
        block = lz4.block.compress(segment, store_size=False)
        offsets.append(len(packed))
        lengths.append(len(block))
        packed.extend(block)
    i = tree["platforms"].index(DX11)
    tree.update(platforms=[METAL], offsets=[offsets], compressedLengths=[lengths],
                decompressedLengths=[[len(s) for s in segments]], compressedBlob=bytes(packed),
                stageCounts=[tree["stageCounts"][i]])


def convert_shader(tree, compiler):
    if tree["platforms"] != [DX11]:
        return False
    originals = entries(tree, DX11)
    blobs = originals.copy()
    variants = {}
    parameter_samplers = {}
    for sub in tree["m_ParsedForm"]["m_SubShaders"]:
        for shader_pass in sub["m_Passes"]:
            for stage in ("progHull", "progDomain", "progGeometry"):
                if any(shader_pass.get(stage, {}).get("m_PlayerSubPrograms", [])):
                    print(f"保留含曲面细分或几何阶段的着色器：{tree['m_ParsedForm']['m_Name']}", flush=True)
                    return False
            shader_pass["m_Platforms"] = [METAL if n == DX11 else n for n in shader_pass["m_Platforms"]]
            for stage in ("progVertex", "progFragment"):
                gpu = shader_pass[stage]
                common = {p["bindPoint"]: p["sampler"] for p in gpu["m_CommonParameters"]["m_Samplers"]}
                for tier, parameters in zip(gpu["m_PlayerSubPrograms"], gpu["m_ParameterBlobIndices"], strict=True):
                    for program, param in zip(tier, parameters, strict=True):
                        if param not in parameter_samplers:
                            parameter_samplers[param] = variant_samplers(originals[param])
                        samplers = tuple(sorted((common | parameter_samplers[param]).items()))
                        metal = PROGRAM_TYPES[program["m_GpuProgramType"]]
                        index = program["m_BlobIndex"]
                        # 如 CoreBlit 的最近邻和双线性 Pass 共享同一段 DXBC，Metal 程序须按状态分开。
                        by_state = variants.setdefault(index, {})
                        if samplers not in by_state:
                            compiled = compiler.program(originals[index], metal, samplers)
                            if by_state:
                                by_state[samplers] = len(blobs)
                                blobs.append(compiled)
                            else:
                                by_state[samplers] = index
                                blobs[index] = compiled
                        program["m_BlobIndex"] = by_state[samplers]
                        program["m_GpuProgramType"] = metal
    if not variants:
        return False
    repack(tree, blobs)
    return True


def convert_file(source, destination, compiler, included):
    env = UnityPy.load(str(source))
    names = []
    for o in env.objects:
        if o.type.name != "Shader":
            continue
        tree = o.read_typetree()
        name = tree["m_ParsedForm"]["m_Name"]
        if included and name not in included:
            continue
        try:
            changed = convert_shader(tree, compiler)
        except subprocess.CalledProcessError as error:
            detail = error.stderr.decode(errors="replace")
            if name == "Hidden/VR/BlitFromTex2DToTexArraySlice" and "decoration Layer" in detail:
                print(f"保留用于 VR 数组切片的着色器：{name}", flush=True)
                continue
            raise RuntimeError(f"编译着色器 {name} 失败：{detail[:500]}") from error
        if changed:
            o.save_typetree(tree)
            names.append(name)
    if names:
        tmp = destination.with_name(destination.name + ".partial")
        data = env.file.save(packer="original") if isinstance(env.file, BundleFile) else env.file.save()
        tmp.write_bytes(data)
        os.replace(tmp, destination)
    print(f"{source.name}：已转换 {len(names)} 个着色器", flush=True)
    return names


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("destination", type=Path)
    parser.add_argument("--vkd", default="vkd3d-compiler")
    parser.add_argument("--cross", default="spirv-cross")
    parser.add_argument("--cache", required=True, type=Path)
    group = parser.add_mutually_exclusive_group(required=True)
    group.add_argument("--file", action="append")
    group.add_argument("--startup", action="store_true", help="处理发行包自带的序列化资产和本地资源包")
    parser.add_argument("--shader", action="append")
    args = parser.parse_args()
    compiler = Compiler(metal_envelope(args.source / "Resources/unity default resources"), args.vkd, args.cross, args.cache)
    if args.source.resolve() == args.destination.resolve():
        parser.error("输入与目标目录必须不同")
    files = args.file
    if args.startup:
        files = [p.relative_to(args.source) for pattern in
                 ("*.assets", "Resources/unity_builtin_extra", "StreamingAssets/aa/*.bundle")
                 for p in sorted(args.source.glob(pattern))]
    for file in files:
        convert_file(args.source / file, args.destination / file, compiler, args.shader)
