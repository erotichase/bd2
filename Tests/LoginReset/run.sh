#!/bin/bash
# 使用随机应用标识，以便在系统实际的 Cookie 存储中验证跨进程登录重置。
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/bd2-login-reset.XXXXXXXX")
work=$(cd "$work" && pwd -P)
app="$work/Fixture.app/Contents"
domain="local.bd2.login-check.$(uuidgen | tr '[:upper:]' '[:lower:]')"
server=
cleanup() {
    if [[ -n "$server" ]]; then kill "$server" 2>/dev/null || true; wait "$server" 2>/dev/null || true; fi
    /usr/bin/env -u CFFIXED_USER_HOME /usr/bin/defaults delete "$domain" >/dev/null 2>&1 || true
    for area in 'Application Support' Caches WebKit HTTPStorages; do rm -rf "$HOME/Library/$area/$domain"; done
    rm -f "$HOME/Library/HTTPStorages/$domain.binarycookies"
    rm -rf "$work"
}
trap cleanup EXIT
mkdir -p "$app/MacOS" "$app/Resources/Data/StreamingAssets"
plutil -create xml1 "$app/Info.plist"
plutil -insert CFBundleIdentifier -string "$domain" "$app/Info.plist"
plutil -insert CFBundleExecutable -string UnityPlayer "$app/Info.plist"
plutil -insert CFBundlePackageType -string APPL "$app/Info.plist"
cat > "$app/Resources/Data/StreamingAssets/google-services-desktop.json" <<'JSON'
{"project_info":{"project_id":"fixture-project"},"client":[{"client_info":{"android_client_info":{"package_name":"fixture.game"}}}]}
JSON
xcrun clang -fobjc-arc -framework AppKit -framework WebKit "$root/Tests/LoginReset/Fixture.m" -o "$app/MacOS/UnityPlayer"
# 钥匙串用夹具替身核对删除条件，测试不会访问用户的钥匙串。
xcrun clang++ -std=c++17 -fobjc-arc -DSecItemDelete=BD2FixtureDelete -c "$root/native/BD2ResetLogin.mm" -o "$work/reset.o"
xcrun clang -fobjc-arc -c "$root/Tests/LoginReset/KeychainFixture.m" -o "$work/keychain.o"
xcrun clang++ "$work/reset.o" "$work/keychain.o" -framework AppKit -framework WebKit -framework Security -o "$app/MacOS/BD2ResetLogin"
unset CFFIXED_USER_HOME
export BD2_RESET_TEST_DIR="$work"
python3 - "$work/port" <<'PY' &
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
import sys

class Page(BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(200)
        self.send_header("Content-Type", "text/html")
        if self.path == "/seed":
            self.send_header("Set-Cookie", "bd2-test" + "=local; Path=/; Max-Age=3600; SameSite=Lax")
        self.end_headers()
        self.wfile.write(b"<!doctype html><title>Fixture</title>")

    def log_message(self, *args):
        pass

with HTTPServer(("127.0.0.1", 0), Page) as server:
    Path(sys.argv[1]).write_text(str(server.server_port))
    server.serve_forever()
PY
server=$!
for ((i=0; i<100; i++)); do [[ -s "$work/port" ]] && break; sleep 0.05; done
[[ -s "$work/port" ]]
codesign --force --deep --sign - "$work/Fixture.app"
"$app/MacOS/UnityPlayer" seed
"$app/MacOS/UnityPlayer" before
if BD2_RESET_TEST_DENY=1 "$app/MacOS/BD2ResetLogin" --reset-login; then exit 1; fi
[[ -f "$work/test-login" ]]
"$app/MacOS/BD2ResetLogin" --reset-login
"$app/MacOS/UnityPlayer" check
"$app/MacOS/BD2ResetLogin" --reset-login
"$app/MacOS/UnityPlayer" check
