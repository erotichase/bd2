#!/bin/bash
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
exec "$root/scripts/compile-managed.sh" "$1" "$2/BD2MacOS.dll" \
    UnityEngine.AssetBundleModule Unity.ResourceManager Vuplex.WebView -- \
    "$root/native/BD2WebKit.cs" "$root/native/BD2LocalBundles.cs" "$root/native/BD2FramePacing.cs"
