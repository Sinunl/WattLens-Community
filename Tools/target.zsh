# Shared deployment target for Swift, C, libraries and tests.
wl_minimum="$(plutil -extract LSMinimumSystemVersion raw Resources/Info.plist)"
[[ "$wl_minimum" == "$(plutil -extract LSMinimumSystemVersion raw Widget/Info.plist)" ]] || {
    echo "主程序与小组件的最低系统版本不一致" >&2
    exit 1
}
wl_arch="$(uname -m)"
if [[ "$(sysctl -n hw.optional.arm64 2>/dev/null || true)" == 1 ]]; then wl_arch=arm64; fi
wl_target="$wl_arch-apple-macos$wl_minimum"
