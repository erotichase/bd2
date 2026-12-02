#!/bin/bash
# 用真实签名游戏检查重复发布和换包失败，测试只写临时目录。
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
app=${1:-"$root/dist/BD2Game.app"}
work=$(mktemp -d "${TMPDIR:-/tmp}/bd2-publish-check.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
export BD2_MAC_UPDATES_DIR="$work/更新"
current="$BD2_MAC_UPDATES_DIR/current"
mkdir -p "$current"
cp -cR "$app" "$current/BD2Game.app" || ditto "$app" "$current/BD2Game.app"
cp -cR "$app" "$work/候选.app" || ditto "$app" "$work/候选.app"
hash=$(codesign -d --arch arm64 -vvv "$app" 2>&1 | sed -n 's/^CDHash=//p')
python3 - "$app" "$current/release.json" "$hash" <<'PY'
import json, plistlib, sys
from pathlib import Path
app, manifest, cdhash = sys.argv[1:]
info = plistlib.loads((Path(app) / "Contents/Info.plist").read_bytes())
Path(manifest).write_text(json.dumps(dict(pcBuild=info["CFBundleVersion"],
    gameVersion=info["CFBundleShortVersionString"], portRevision=info.get("BD2PortRevision", 1),
    cdHash=cdhash)), encoding="utf-8")
PY
cp "$current/release.json" "$work/原清单"
inode=$(stat -f %i "$current")
"$root/scripts/publish-native-update.sh" "$work/候选.app" >"$work/结果" 2>&1
grep -Fq "此原生构建已发布" "$work/结果"
[[ $(stat -f %i "$current") == "$inode" ]]
plutil -replace CFBundleDisplayName -string "同版本不同内容" "$work/候选.app/Contents/Info.plist"
refuse() {
    if "$root/scripts/publish-native-update.sh" "$work/候选.app" >"$work/结果" 2>&1; then
        echo "发布命令接受了无效候选" >&2
        exit 1
    fi
    if ! grep -Fq "$1" "$work/结果"; then cat "$work/结果" >&2; exit 1; fi
    cmp "$work/原清单" "$current/release.json"
    codesign --verify --deep --strict "$current/BD2Game.app"
    [[ $(codesign -d --arch arm64 -vvv "$current/BD2Game.app" 2>&1 | sed -n 's/^CDHash=//p') == "$hash" ]]
}
refuse "签名"
codesign --force --sign - "$work/候选.app"
refuse "BD2PortRevision"
echo "已验证重复发布保留原目录，签名损坏和同修订号内容冲突保留原发布。"
