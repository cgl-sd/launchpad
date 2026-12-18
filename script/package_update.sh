#!/usr/bin/env bash
# Build one app for the Sparkle ZIP and the drag-to-install disk image.
set -euo pipefail
cd "$(dirname "$0")/.."

app=dist/Launchpad.app
info="$app/Contents/Info.plist"
key=.env.sparkle-key
if [[ ! -s "$key" ]]; then
    echo "Restore the original Launchpad signing key in $key before packaging." >&2
    exit 1
fi

bash script/build_and_run.sh --build-only
codesign --verify --deep --strict "$app"
version="$(plutil -extract CFBundleShortVersionString raw -o - "$info")"
build="$(plutil -extract CFBundleVersion raw -o - "$info")"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$build" =~ ^[1-9][0-9]*$ ]]
test "$(lipo -archs "$app/Contents/MacOS/Launchpad")" = arm64

sparkle=(.build/artifacts/*/Sparkle/bin)
out="$(mktemp -d "$PWD/dist/update-$version-XXXXXX")"
zip="$out/Launchpad-$version-macOS-arm64.zip"
feed="$out/appcast.xml"
base="https://github.com/cgl-sd/launchpad/releases/download/v$version/"
ditto -c -k --keepParent --norsrc --noextattr "$app" "$zip"
"${sparkle[0]}/generate_appcast" --ed-key-file "$key" --maximum-deltas 0 \
    --download-url-prefix "$base" "$out"
"${sparkle[0]}/sign_update" --ed-key-file "$key" --verify "$feed"
test "$(xmllint --xpath 'string(/rss/channel/*[local-name()="bundleIdentifier"])' "$feed")" = com.cgl.appdeck
test "$(xmllint --xpath 'string(//item/*[local-name()="version"])' "$feed")" = "$build"
test "$(xmllint --xpath 'string(//enclosure/@url)' "$feed")" = "$base${zip##*/}"
signature="$(xmllint --xpath 'string(//enclosure/@*[local-name()="edSignature"])' "$feed")"
"${sparkle[0]}/sign_update" --ed-key-file "$key" --verify "$zip" "$signature"
dmg="$out/Launchpad-$version-macOS-arm64.dmg"
bash script/package_dmg.sh "$out"
printf 'Attach all three files to v%s before marking it latest:\n%s\n%s\n%s\n' "$version" "$dmg" "$zip" "$feed"
