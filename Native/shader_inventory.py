"""从 UnityFS 的目录和序列化对象表定位 GPU 程序，只解压覆盖元数据的分块。"""
from bisect import bisect_right
from functools import lru_cache
import struct

from UnityPy.enums import CompressionFlags
from UnityPy.helpers.CompressionHelper import DECOMPRESSION_MAP
from UnityPy.streams import EndianBinaryReader

GPU_CLASSES = {48: 'Shader', 72: 'ComputeShader', 825902497: 'RayTracingShader'}


def unpack_block(data, size, flags):
    result = DECOMPRESSION_MAP[CompressionFlags(flags & 63)](data, size)
    if len(result) != size:
        raise ValueError('UnityFS 分块长度不符')
    return result


def gpu_object_count(metadata, endian):
    reader = EndianBinaryReader(metadata, endian=endian)
    reader.read_string_to_null()  # Unity 版本
    reader.read_int()             # 目标平台
    tree = reader.read_boolean()
    gpu_types = set()
    for index in range(reader.read_u_int()):
        kind = reader.read_int()
        reader.Position += 19 + (16 if kind == 114 else 0)  # stripped、脚本索引与类型哈希
        if kind in GPU_CLASSES:
            gpu_types.add(index)
        if tree:
            nodes, strings = reader.read_u_int_array(2)
            reader.Position += 32 * nodes + strings  # 版本 22 的节点含 64 位引用类型哈希
            dependencies = reader.read_u_int()
            reader.Position += 4 * dependencies
    count = reader.read_u_int()
    reader.align_stream(4)
    length = count * 24
    if reader.Position + length > len(metadata):
        raise ValueError('Unity 对象表长度不符')
    if not gpu_types:
        return 0
    objects = memoryview(metadata)[reader.Position:reader.Position + length]
    return sum(type_index in gpu_types for (type_index,) in struct.iter_unpack(endian + '20xi', objects))


def shader_inventory(path):
    """返回精确对象数。遇到其他容器或序列化版本时由调用方交给 UnityPy 完整解析。"""
    with path.open('rb') as stream:
        src = EndianBinaryReader(stream)
        if src.read_string_to_null() != 'UnityFS' or src.read_u_int() < 7:
            raise NotImplementedError('需要完整解析此资源包版本')
        src.read_string_to_null()
        src.read_string_to_null()
        file_size = src.read_long()
        encoded, decoded, flags = src.read_u_int_array(3)
        if file_size != src.Length or flags & ~0x2ff:
            raise NotImplementedError('需要完整解析此 UnityFS 布局')
        src.align_stream(16)
        data_start = src.Position
        if flags & 0x80:
            src.Position = file_size - encoded
        table = EndianBinaryReader(unpack_block(src.read_bytes(encoded), decoded, flags))
        if not flags & 0x80:
            data_start += encoded
        if flags & 0x200:
            data_start = (data_start + 15) & ~15
        table.Position = 16
        offsets, blocks = [], []
        end = 0
        for _ in range(table.read_u_int()):
            size, packed, compression = table.read_u_int(), table.read_u_int(), table.read_u_short()
            offsets.append(end)
            blocks.append((data_start, size, packed, compression))
            end += size
            data_start += packed

        @lru_cache(maxsize=2)
        def read_block(index):
            start, size, packed, compression = blocks[index]
            stream.seek(start)
            return unpack_block(stream.read(packed), size, compression)

        def span(start, length):
            if length < 0 or start < 0 or start + length > end:
                raise ValueError('UnityFS 元数据超出数据范围')
            data = bytearray()
            while length:
                index = bisect_right(offsets, start) - 1
                block = read_block(index)
                off = start - offsets[index]
                take = min(length, len(block) - off)
                if take <= 0:
                    raise ValueError('UnityFS 分块偏移错误')
                data.extend(block[off:off + take])
                start += take
                length -= take
            return data

        total = 0
        for _ in range(table.read_u_int()):
            start, length, node_flags = table.read_long(), table.read_long(), table.read_u_int()
            table.read_string_to_null()
            if not node_flags & 4:
                continue
            header = span(start, 48)
            if struct.unpack_from('>I', header, 8)[0] != 22:
                raise NotImplementedError('需要完整解析此序列化文件版本')
            metadata_size = struct.unpack_from('>I', header, 20)[0]
            if metadata_size > length - 48:
                raise ValueError('Unity 元数据长度不符')
            total += gpu_object_count(span(start + 48, metadata_size), '>' if header[16] else '<')
        return total
