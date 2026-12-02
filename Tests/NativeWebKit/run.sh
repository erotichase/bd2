#!/bin/bash
# 离线原生边界回归；可将 TMPDIR 指向专用临时父目录。
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/bd2-callback.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
app="$work/OfflineCallbackChecks.app"
mkdir -p "$work/user" "$work/tmp" "$app/Contents/MacOS"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.bd2.offline-callback-checks</string>
<key>CFBundleExecutable</key><string>checks</string>
<key>CFBundleName</key><string>OfflineCallbackChecks</string>
<key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
PLIST
cat > "$work/offline.sb" <<'SB'
(version 1)
(allow default)
(deny network-outbound)
(deny network-inbound)
(deny network-bind)
SB
xcrun clang -fobjc-arc -Wall -framework AppKit -framework WebKit -lsandbox \
    "$here/CallbackChecks.m" "$root/native/BD2WebKit.m" -o "$app/Contents/MacOS/checks"
set +e
/usr/bin/env HOME="$work/user" CFFIXED_USER_HOME="$work/user" TMPDIR="$work/tmp" \
  /usr/bin/sandbox-exec -f "$work/offline.sb" "$app/Contents/MacOS/checks" "$root/native/Info.plist" >"$work/test.out" 2>"$work/test.err"
status=$?
set -e
if /usr/bin/grep -Fq 'BD2_FIXTURE_ONLY' "$work/test.out" "$work/test.err"; then
    echo '失败 测试进程输出包含合成回调标记' >&2
    exit 1
fi
/bin/cat "$work/test.out"
# 仅公布自己的断言；不向终端转录 WebKit 的系统诊断内容。
/usr/bin/grep '^失败 ' "$work/test.err" >&2 || true
if (( status != 0 )); then exit "$status"; fi
echo '通过 标准输出和标准错误均不含合成回调参数'
