#!/bin/bash
set -euo pipefail

project_dir=$(cd "$(dirname "$0")/.." && pwd)
dist_dir="$project_dir/dist"
app_name=BD2Starter
destination="$dist_dir/$app_name.app"
build_options=(--package-path "$project_dir" -c release --arch arm64 --arch x86_64)

xcrun swift build "${build_options[@]}" --product "$app_name"
bin_dir=$(xcrun swift build "${build_options[@]}" --show-bin-path)
mkdir -p "$dist_dir"
staging=$(mktemp -d "$dist_dir/.package.XXXXXXXX")
trap 'rm -rf "$staging"' EXIT
bundle="$staging/$app_name.app"
contents="$bundle/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources"
install -m 755 "$bin_dir/$app_name" "$contents/MacOS/$app_name"
install -m 644 "$project_dir/Resources/Info.plist" "$contents/Info.plist"
install -m 644 "$project_dir/Resources/AppIcon.icns" "$contents/Resources/AppIcon.icns"

"$project_dir/scripts/build-metal-helper.sh" "$contents"
plutil -lint "$contents/Info.plist"
for cpu in arm64 x86_64; do
    xcrun lipo "$contents/MacOS/$app_name" -verify_arch "$cpu"
done
codesign --force --sign - "$bundle"
codesign --verify --deep --strict --all-architectures "$bundle"

# 将已通过签名检查的新包发布到 dist，构建失败时保留已有版本。
xcrun swift - "$bundle" "$destination" <<'SWIFT'
import Foundation
let files = FileManager.default
let source = URL(fileURLWithPath: CommandLine.arguments[1])
let destination = URL(fileURLWithPath: CommandLine.arguments[2])
if files.fileExists(atPath: destination.path) {
    _ = try files.replaceItemAt(destination, withItemAt: source, options: .usingNewMetadataOnly)
} else {
    try files.moveItem(at: source, to: destination)
}
SWIFT
printf '已构建通用应用 %s\n' "$destination"
