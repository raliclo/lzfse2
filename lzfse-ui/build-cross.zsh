#!/usr/bin/env zsh
# build-cross.zsh [--test] | --help -- build the SwiftCrossUI app on macOS (AppKitBackend) or Linux (GtkBackend).
# build-cross.zsh [--test] | --help —— 在 macOS（AppKitBackend）或 Linux（GtkBackend）建置 SwiftCrossUI app。
#   ./build-cross.zsh          release build, packaged into lzfse-ui/release/ / release 建置並打包到 lzfse-ui/release/
#   ./build-cross.zsh --test   SCUI_DEBUG=1 build for test_ui.zsh; prints the executable, packages nothing
#                              供 test_ui.zsh 使用的 SCUI_DEBUG=1 建置；印出執行檔路徑，不打包
#   ./build-cross.zsh --help
# Packages: macOS lzfse-ui-<VERSION>-macos-<arch>.zip (LZFSE_UI.app, ad-hoc signed, not notarized),
# Linux lzfse-ui-<VERSION>-linux-<arch>.tar.zst; each with a .sha256.
# 打包：macOS 為 lzfse-ui-<VERSION>-macos-<arch>.zip（LZFSE_UI.app，ad-hoc 簽章、未公證），
# Linux 為 lzfse-ui-<VERSION>-linux-<arch>.tar.zst；各附 .sha256。
# Needs: Swift 6.4; macOS 27 or later (swift-cross-ui's own minimum); Linux: GTK 4.22 development files, zstd.
# 需求：Swift 6.4；macOS 27 以上（swift-cross-ui 的下限）；Linux：GTK 4.22 開發檔、zstd。
# Packaging also needs SWIFT_TAR=<path>: a swift_tar built WITH LZFSE (swift_tar/compile_tar.zsh, or
# compile_tar-linux.zsh), which the app runs for all its work and which ships beside the executable.
# 打包另需 SWIFT_TAR=<路徑>：一份**含 LZFSE** 的 swift_tar（swift_tar/compile_tar.zsh 或 compile_tar-linux.zsh），
# app 的所有工作都交給它，它也隨執行檔一起出貨。
# Windows uses build-win.zsh. The two generate the same Package.swift apart from the Windows linker settings.
# Windows 用 build-win.zsh。兩者產生的 Package.swift 除了 Windows 的連結設定外相同。
#
# Why two builds: -actionfile and the event synthesiser are compiled in only with SCUI_DEBUG=1, and a shipped app
# must not carry them (swift-cross-ui Sources/DebugFeatures/README.md), so a test build is never packaged.
# 為何要兩種建置：-actionfile 與事件合成器只在 SCUI_DEBUG=1 時編入，出貨的 app 不得帶著它們（swift-cross-ui 的
# Sources/DebugFeatures/README.md），所以測試建置一律不打包。
set -euo pipefail

script_path="${0:A}"
if [[ ${1:-} == --help || ${1:-} == -h ]]; then
  sed -n '2,24p' "$script_path" | sed 's/^# \{0,1\}//'
  exit 0
fi
test_build=0
case ${1:-} in
  '') ;;
  --test) test_build=1 ;;
  *) printf 'unknown argument: %s; see --help / 未知的引數：%s，請見 --help\n' "$1" "$1" >&2; exit 2 ;;
esac

ui="${script_path:h}"
root="${ui:h}"
app=LZFSE_UI
version=$(<"$root/VERSION")
case $(uname -s) in
  Darwin) os=macos arch=$(uname -m) platforms='platforms: [.macOS("27.0")],' ;;
  Linux)  os=linux arch=$(uname -m) platforms= ;;
  *) printf 'build-cross.zsh is for macOS and Linux; Windows uses build-win.zsh / Windows 請用 build-win.zsh\n' >&2; exit 2 ;;
esac

build="$ui/.cross-build"
(( test_build )) && build="$ui/.cross-build-test"
target="$build/Sources/$app"
rm -rf "$build/Sources"
mkdir -p "$target"
# The app holds no codec since 2026-12-09: it runs swift_tar. / 自 2026-12-09 起 app 不含 codec，改為執行 swift_tar。
cp "$ui/lzfse-ui-win.swift" "$target/"
cat > "$build/Package.swift" <<EOF
// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "$app",
    $platforms
    dependencies: [
        .package(url: "https://github.com/raliclo/swift-cross-ui.git", branch: "develop"),
    ],
    targets: [
        .executableTarget(
            name: "$app",
            dependencies: [
                .product(name: "SwiftCrossUI", package: "swift-cross-ui"),
                .product(name: "DefaultBackend", package: "swift-cross-ui"),
            ]
        ),
    ]
)
EOF

cd "$build"
# swift build never fetches a branch dependency; see build-win.zsh. / swift build 不會抓取分支相依；見 build-win.zsh。
swift package update
typeset -a flags=(-c release)
# The Swift runtime is linked in on Linux, so a user needs only GTK. macOS has it in the system.
# Linux 把 Swift runtime 連結進來，使用者只需要 GTK；macOS 系統內建。
[[ $os == linux ]] && flags+=(--static-swift-stdlib)
(( test_build )) && export SCUI_DEBUG=1
swift build "${flags[@]}"
products=$(swift build "${flags[@]}" --show-bin-path)
exe="$products/$app"
[[ -x $exe ]] || { printf 'no executable at %s / 找不到執行檔\n' "$exe" >&2; exit 1; }
if (( test_build )); then
  printf 'test build / 測試建置：%s\n' "$exe"
  exit 0
fi

# The swift_tar to ship must carry LZFSE: the public build refuses --other3-fast, and an app bundling it would fail
# on its default algorithm. Its help text is read whole rather than piped into grep -q (SIGPIPE under pipefail).
# 要出貨的 swift_tar 必須含 LZFSE：公開版不認得 --other3-fast，附上它的 app 用預設演算法就會失敗。說明文字整份讀入
# 再比對，不接 grep -q（pipefail 下的 SIGPIPE）。
swift_tar=${SWIFT_TAR:-}
[[ -n $swift_tar && -x $swift_tar ]] || { printf 'SWIFT_TAR must name a swift_tar built with LZFSE (got: %s) / SWIFT_TAR 必須指向含 LZFSE 的 swift_tar\n' "$swift_tar" >&2; exit 1; }
help=$("$swift_tar" --help 2>&1)
[[ $help == *--other3-fast* ]] || { printf '%s has no LZFSE (the public build?) / %s 不含 LZFSE（公開版？）\n' "$swift_tar" "$swift_tar" >&2; exit 1; }

stem="lzfse-ui-$version-$os-$arch"
out="$ui/release"
stage="$build/dist"
rm -rf "$stage"
mkdir -p "$stage" "$out"
if [[ $os == macos ]]; then
  contents="$stage/$app.app/Contents"
  mkdir -p "$contents/MacOS" "$contents/Resources"
  cp "$exe" "$contents/MacOS/"
  for bundle in "$products"/*.bundle(N/); do cp -R "$bundle" "$contents/Resources/"; done
  cp "$ui/AppIcon.icns" "$contents/Resources/"
  cat > "$contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>$app</string>
    <key>CFBundleIdentifier</key><string>com.lzfse.ui</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>CFBundleName</key><string>$app</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$version</string>
    <key>CFBundleVersion</key><string>$version</string>
    <key>LSMinimumSystemVersion</key><string>27.0</string>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
EOF
  strip "$contents/MacOS/$app"
  # swift_tar beside the app's executable, signed on its own first: signing the bundle does not sign a nested tool.
  # swift_tar 放在 app 執行檔旁邊，先單獨簽章：簽 bundle 不會順帶簽到其中的工具。
  cp "$swift_tar" "$contents/MacOS/swift_tar"
  codesign --force --sign - "$contents/MacOS/swift_tar"
  codesign --force --sign - "$stage/$app.app"
  codesign --verify --deep --strict "$stage/$app.app"
  package="$out/$stem.zip"
  rm -f "$package"
  ditto -c -k --keepParent "$stage/$app.app" "$package"
else
  mkdir -p "$stage/$stem"
  cp "$exe" "$swift_tar" "$ui/AppIcon.png" "$root/LICENSE" "$stage/$stem/"
  for resources in "$products"/*.(resources|bundle)(N/); do cp -R "$resources" "$stage/$stem/"; done
  strip --strip-all "$stage/$stem/$app"
  package="$out/$stem.tar.zst"
  rm -f "$package"
  tar -C "$stage" -cf "$stage/$stem.tar" "$stem"
  zstd -19 -q "$stage/$stem.tar" -o "$package"
fi
cd "$out"
if command -v sha256sum >/dev/null; then sha256sum "${package:t}" > "${package:t}.sha256"
else shasum -a 256 "${package:t}" > "${package:t}.sha256"; fi
printf 'package / 封存：%s\n' "$package"
cat "${package:t}.sha256"
