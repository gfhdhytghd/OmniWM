#!/bin/bash
# Local ad-hoc build only. Upstream release and notarization remain separate.
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
export LIBRARY_PATH="$(Scripts/ghostty-preflight.sh print-library-dir)${LIBRARY_PATH:+:$LIBRARY_PATH}"
swift="${SWIFTLY_HOME_DIR:-$HOME/.swiftly}/bin/swift"
args=(--arch arm64 -c "${CONFIG:-debug}" -j "${JOBS:-6}")
"$swift" build "${args[@]}"
bin=$("$swift" build "${args[@]}" --show-bin-path)
app="$PWD/dist/OmniWM HyprV.app"
mkdir -p dist
stage=$(mktemp -d "$PWD/dist/stage.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
bundle="$stage/OmniWM HyprV.app"
d="$bundle/Contents"
mkdir -p "$d/MacOS" "$d/Frameworks" "$d/Resources/Licenses"
cp "$bin"/{OmniWM,omniwmctl} "$d/MacOS/"
cp "$bin/libOmniWMNowPlaying.dylib" "$d/Frameworks/"
cp -R "$bin/OmniWM_OmniWM.bundle" "$d/Resources/"
cp Resources/AppIcon.icns "$d/Resources/"
cp Resources/Licenses/*.txt "$d/Resources/Licenses/"
cp Sources/OmniWMLuau/LICENSE.txt "$d/Resources/Licenses/Luau-LICENSE.txt"
cp Sources/OmniWMLuau/lua_LICENSE.txt "$d/Resources/Licenses/Lua-LICENSE.txt"
cp Info.plist "$d/"
plutil -replace CFBundleIdentifier -string app.hyprv.OmniWM "$d/Info.plist"
for key in CFBundleName CFBundleDisplayName; do
    plutil -replace "$key" -string 'OmniWM HyprV' "$d/Info.plist"
done
plutil -replace OMNIWMGitHash -string "$(git rev-parse --short HEAD)" "$d/Info.plist"
identity="${SIGN_IDENTITY:--}"
codesign -fs "$identity" "$d/Frameworks/libOmniWMNowPlaying.dylib"
codesign -fs "$identity" "$d/MacOS/omniwmctl"
codesign -fs "$identity" --entitlements OmniWM.entitlements "$bundle"
codesign --verify --deep --strict "$bundle"
if [[ -e "$app" ]]; then mv "$app" "$stage/previous.app"; fi
mv "$bundle" "$app"
echo "$app"
if [[ ${1:-} == --install ]]; then
    dest="$HOME/Applications/OmniWM HyprV.app"
    mkdir -p "$HOME/Applications"
    mkdir -p "$HOME/.config/hyprv"
    clang -O2 -fobjc-arc -framework Cocoa HyprV/CalendarToggle.m -o "$HOME/.config/hyprv/calendar-toggle"
    if [[ -d "$dest" ]]; then
        old=$(codesign -d -r- "$dest" 2>&1 | sed -n 's/^designated => //p')
        if [[ -n "$old" ]] && ! codesign --verify -R="$old" "$app" 2>/dev/null; then
            echo "Signature requirement changed. macOS may request permissions again." >&2
        fi
    fi
    ditto "$app" "$dest"
    codesign --verify --deep --strict "$dest"
    echo "Installed $dest"
fi
