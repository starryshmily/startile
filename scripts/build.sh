#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

config="${1:-release}"
build_args=(-c "$config")
if [[ "${STARTILE_UNIVERSAL:-0}" == "1" ]]; then
    build_args+=(--arch arm64 --arch x86_64)
fi
swift build "${build_args[@]}"
binary_dir="$(swift build "${build_args[@]}" --show-bin-path)"

mkdir -p build
staging="$(mktemp -d "$PWD/build/.stage.XXXXXX")"
trap 'rm -rf "$staging"' EXIT
app="$staging/Startile.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$binary_dir/Startile" "$app/Contents/MacOS/"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp LICENSE "$app/Contents/Resources/LICENSE"
cp Resources/PaymentQR.png "$app/Contents/Resources/PaymentQR.png"
"$binary_dir/Startile" --write-icon "$staging/AppIcon.iconset"
iconutil -c icns "$staging/AppIcon.iconset" -o "$app/Contents/Resources/AppIcon.icns"
codesign --force --sign "${SIGN_IDENTITY:--}" "$app"
codesign --verify --deep --strict "$app"

if [[ -e build/Startile.app ]]; then mv build/Startile.app "$staging/previous.app"; fi
if ! mv "$app" build/Startile.app; then
    if [[ -e "$staging/previous.app" ]]; then mv "$staging/previous.app" build/Startile.app; fi
    exit 1
fi
echo "Built build/Startile.app"
