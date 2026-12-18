#!/usr/bin/env bash
set -euo pipefail

mode="${1:-run}"
case "$mode" in
  run|--build-only|--verify|--debug|--logs) ;;
  *) echo "usage: $0 [--build-only|--verify|--debug|--logs]" >&2; exit 2 ;;
esac

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

app="$root/dist/Launchpad.app"
executable="$app/Contents/MacOS/Launchpad"
build_cache="$root/.build"
iconset="$build_cache/AppDeck.iconset"
mkdir -p "$build_cache/ModuleCache" "$iconset"
export CLANG_MODULE_CACHE_PATH="$build_cache/ModuleCache"
export SWIFTPM_MODULECACHE_OVERRIDE="$CLANG_MODULE_CACHE_PATH"

swift_command=(/usr/bin/swift)
if ! /usr/bin/xcrun --find swift >/dev/null 2>&1; then
    tools_dir=/Library/Developer/CommandLineTools
    if [[ -x "$tools_dir/usr/bin/swift" ]]; then
        export DEVELOPER_DIR="$tools_dir"
        swift_command=("$tools_dir/usr/bin/swift")
    fi
fi

build_args=(build --disable-sandbox --cache-path "$build_cache/cache" -c release)
# Standalone Command Line Tools 27 can ship without the SwiftUI @State macro
# plugin. Prefer their bundled macOS 26 SDK in that configuration only.
sdk_path="$(/usr/bin/xcrun --sdk macosx --show-sdk-path)"
sdk_dir="$(dirname "$sdk_path")"
if [[ "$sdk_dir" == */CommandLineTools/SDKs && -d "$sdk_dir/MacOSX26.sdk" &&
      ! -f "$sdk_dir/../usr/lib/swift/host/plugins/libSwiftUIMacros.dylib" &&
      "$(/usr/bin/xcrun --sdk macosx --show-sdk-version)" == 27.* ]]; then
    build_args+=(--build-system native --sdk "$sdk_dir/MacOSX26.sdk")
fi
"${swift_command[@]}" "${build_args[@]}"
binary_dir="$("${swift_command[@]}" "${build_args[@]}" --show-bin-path)"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
install -m 755 "$binary_dir/AppDeck" "$executable"
rm -f "$app/Contents/MacOS/AppDeck" "$app/Contents/Resources/AppDeck.icns"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp -R Resources/zh-Hans.lproj "$app/Contents/Resources/"

# Preserve the framework's version symlinks and signed updater helpers.
sparkle=("$build_cache"/artifacts/*/Sparkle)
framework="$app/Contents/Frameworks/Sparkle.framework"
mkdir -p "$app/Contents/Frameworks"
if [[ -d "$framework" ]]; then rm -rf "$framework"; fi
ditto "${sparkle[0]}/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework" "$framework"
cp "${sparkle[0]}/LICENSE" "$app/Contents/Resources/Sparkle-LICENSE.txt"

icon="$build_cache/Launchpad.icns"
if [[ ! -f "$icon" || src/Tools/MakeIcon.swift -nt "$icon" ]]; then
    "${swift_command[@]}" -module-cache-path "$CLANG_MODULE_CACHE_PATH" src/Tools/MakeIcon.swift "$iconset"
    /usr/bin/iconutil --convert icns --output "$icon" "$iconset"
fi
cp "$icon" "$app/Contents/Resources/Launchpad.icns"
codesign --force --sign - "$app"

if [[ "$mode" == --build-only ]]; then
    printf '%s\n' "$app"
    exit 0
fi

# Relaunch only the executable staged by this project.
while IFS= read -r pid; do
    [[ -n "$pid" ]] && kill "$pid" 2>/dev/null || true
done < <(/bin/ps -ax -o pid=,comm= | awk -v path="$executable" -v legacy="$root/dist/AppDeck.app/Contents/MacOS/AppDeck" '
    { pid = $1; sub(/^[[:space:]]*[0-9]+[[:space:]]+/, "") }
    $0 == path || $0 == legacy { print pid }
')

if [[ "$mode" == --debug ]]; then
    exec /usr/bin/lldb -- "$executable"
fi

/usr/bin/open -n "$app"
case "$mode" in
    --verify)
        for attempt in {1..20}; do
            # Read all of ps output so an early match cannot trigger SIGPIPE under pipefail.
            if /bin/ps -ax -o comm= | /usr/bin/grep -Fx "$executable" >/dev/null; then
                printf 'Running %s\n' "$app"
                exit 0
            fi
            sleep 0.25
        done
        echo "Launchpad did not appear in the process list." >&2
        exit 1
        ;;
    --logs)
        exec /usr/bin/log stream --info --style compact --predicate 'process == "Launchpad"'
        ;;
esac
