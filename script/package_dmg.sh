#!/usr/bin/env bash
# Called by package_update.sh after the signed ZIP has been created.
set -euo pipefail
cd "$(dirname "$0")/.."
app="$PWD/dist/Launchpad.app"
version="$(plutil -extract CFBundleShortVersionString raw -o - "$app/Contents/Info.plist")"
out="${1:?Expected a release directory under dist}"
[[ "$(cd "$out" && pwd -P)" == "$PWD/dist/"* ]]
dmg="$out/Launchpad-$version-macOS-arm64.dmg"
mkdir -p tmp
work="$(mktemp -d "$PWD/tmp/dmg.XXXXXX")"
volume="Launchpad $version"
mount="$work/$volume"
mkdir "$mount"
export TMPDIR="$work/" PYTHONDONTWRITEBYTECODE=1

# Write Finder metadata without opening Finder or changing its preferences.
python3 -m pip install --disable-pip-version-check --only-binary=:all: --no-cache-dir \
    --no-compile --target "$work/packages" --require-hashes -r /dev/stdin <<'DEPS'
ds-store==1.3.1 --hash=sha256:fbacbb0bd5193ab3e66e5a47fff63619f15e374ffbec8ae29744251a6c8f05b5
mac-alias==2.2.2 --hash=sha256:504ab8ac546f35bbd75ad014d6ad977c426660aa721f2cd3acf3dc2f664141bd
DEPS
export PYTHONPATH="$work/packages"
hdiutil create -quiet -size 32m -fs HFS+ -volname "$volume" "$work/edit.dmg"
hdiutil attach -quiet -nobrowse -mountpoint "$mount" "$work/edit.dmg"
trap 'hdiutil detach -quiet "$mount"' EXIT
ditto --norsrc --noextattr "$app" "$mount/Launchpad.app"
ln -s /Applications "$mount/Applications"
swift -module-cache-path "$PWD/.build/ModuleCache" src/Tools/InstallArrow.swift "$mount/.background.tiff"
python3 src/Tools/InstallLayout.py "$mount"
hdiutil detach -quiet "$mount"
trap - EXIT

hdiutil convert -quiet "$work/edit.dmg" -format UDZO -o "$dmg"
hdiutil verify -quiet "$dmg"
hdiutil attach -quiet -readonly -nobrowse -mountpoint "$mount" "$dmg"
trap 'hdiutil detach -quiet "$mount"' EXIT
test "$(readlink "$mount/Applications")" = /Applications
codesign --verify --deep --strict "$mount/Launchpad.app"
cmp "$app/Contents/Info.plist" "$mount/Launchpad.app/Contents/Info.plist"
cmp "$app/Contents/MacOS/Launchpad" "$mount/Launchpad.app/Contents/MacOS/Launchpad"
