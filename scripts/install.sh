#!/bin/bash
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
install_dir=${INSTALL_DIR:-/Applications}
no_build=0
target=
active_stage=

usage() {
    cat <<'EOF'
用法：./scripts/install.sh [all|launcher|dashboard|game] [--no-build]

  all         构建并安装 BD2Launcher.app、BD2Dashboard.app 与 BD2Game.app（默认）
  launcher    仅构建并安装 BD2Launcher.app
  dashboard   仅构建并安装 BD2Dashboard.app
  game        仅构建并安装 BD2Game.app
  --no-build  跳过构建，直接将 dist/ 下已有产物安装到目标目录

环境变量：
  INSTALL_DIR 安装目标目录（默认：/Applications）
EOF
}

while (( $# )); do
    case "$1" in
        -h|--help)
            usage
            exit 0
            ;;
        --no-build)
            no_build=1
            ;;
        all|launcher|dashboard|game)
            if [[ -n "$target" ]]; then
                echo "只能指定一个安装目标：$target 与 $1" >&2
                usage >&2
                exit 2
            fi
            target=$1
            ;;
        *)
            echo "未知参数：$1" >&2
            usage >&2
            exit 2
            ;;
    esac
    shift
done

target=${target:-all}

cleanup() {
    if [[ -n "${active_stage:-}" ]]; then
        rm -rf "$active_stage"
        active_stage=
    fi
}
trap cleanup EXIT

install_app() {
    local name=$1
    local src="$root/dist/$name"
    local dest="$install_dir/$name"
    if [[ ! -d "$src" ]]; then
        echo "缺少构建产物：$src（请先移除 --no-build 或先执行构建）" >&2
        exit 1
    fi
    if [[ ! -d "$install_dir" || ! -w "$install_dir" ]]; then
        echo "安装目录不可写：$install_dir（可改用 INSTALL_DIR=\"\$HOME/Applications\"）" >&2
        exit 1
    fi
    if ps -axo args= | awk -v p="$dest/Contents/MacOS/" 'index($0, p) == 1 { found = 1 } END { exit !found }'; then
        echo "请先退出正在运行的 $dest 后再安装。" >&2
        exit 1
    fi
    active_stage=$(mktemp -d "$install_dir/.bd2-install.XXXXXXXX")
    ditto "$src" "$active_stage/$name"
    codesign --verify --deep --strict "$active_stage/$name"
    /usr/bin/python3 -B - "$active_stage/$name" "$dest" <<'PY'
import ctypes
import os
import sys

src, dst = sys.argv[1], sys.argv[2]
mode = 0x2 if os.path.lexists(dst) else 0x4
libc = ctypes.CDLL(None, use_errno=True)
if libc.renamex_np(os.fsencode(src), os.fsencode(dst), mode) != 0:
    err = ctypes.get_errno()
    raise SystemExit(f"替换 {dst} 失败：{os.strerror(err)}")
PY
    rm -rf "$active_stage"
    active_stage=
    printf '已安装 %s\n' "$dest"
}

if (( !no_build )); then
    if [[ "$target" == launcher || "$target" == all ]]; then
        "$root/scripts/bd2.py" build-launcher
    fi
    if [[ "$target" == dashboard || "$target" == all ]]; then
        "$root/scripts/bd2.py" build-dashboard
    fi
    if [[ "$target" == game || "$target" == all ]]; then
        "$root/scripts/bd2.py" build-game
    fi
fi

if [[ "$target" == launcher || "$target" == all ]]; then
    install_app BD2Launcher.app
fi
if [[ "$target" == dashboard || "$target" == all ]]; then
    install_app BD2Dashboard.app
fi
if [[ "$target" == game || "$target" == all ]]; then
    install_app BD2Game.app
fi
