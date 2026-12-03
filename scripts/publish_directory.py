"""将同卷的暂存目录原子发布到目标位置。交换后的旧目录由调用方随暂存目录回收。"""
import ctypes
import os
from pathlib import Path
import sys


def publish_directory(source, destination):
    # macOS renamex_np。首装使用 RENAME_EXCL，两个构建同时完成时也不会覆盖新出现的目标。
    RENAME_SWAP, RENAME_EXCL = 0x2, 0x4
    mode = RENAME_SWAP if destination.exists() else RENAME_EXCL
    libc = ctypes.CDLL(None, use_errno=True)
    if libc.renamex_np(os.fsencode(source), os.fsencode(destination), mode) != 0:
        error = ctypes.get_errno()
        raise OSError(error, os.strerror(error), str(destination))


if __name__ == '__main__':
    publish_directory(Path(sys.argv[1]), Path(sys.argv[2]))
