#!/usr/bin/env zsh
#
# build-win.zsh — 建置 LZFSE_UI_Win（SwiftCrossUI / WinUIBackend）
# build-win.zsh — Build LZFSE_UI_Win (SwiftCrossUI / WinUIBackend)
#
# 從 lzfse-ui/ 目錄執行 / Run from the lzfse-ui/ directory:
#     ./build-win.zsh            # release 建置 / release build
#     ./build-win.zsh -c debug   # 傳遞額外參數給 swift build / extra args passed to swift build
#     ./build-win.zsh --test     # 供 test_ui.zsh 使用：SCUI_DEBUG=1，建在 .win-build-test，不打包（理由見 build-cross.zsh）
#                                # for test_ui.zsh: SCUI_DEBUG=1, in .win-build-test, not packaged (why: build-cross.zsh)
#     ./build-win.zsh --help     # 本說明；不會轉交給 swift build / this text, not forwarded
#
# 需求 / Requirements:
#   - Swift for Windows 工具鏈（已驗證 6.3.2，x86_64-windows-msvc；arm64 自 2026-12-09 由 ui.yml 建置）
#     Swift for Windows toolchain (verified with 6.3.2, x86_64-windows-msvc; arm64 built by ui.yml since 2026-12-09)
#     更正 2026-11-25：改由 helper_windows/swift_windows_env.zsh 選用最新安裝的版本，不再依賴繼承的
#     PATH／SDKROOT；上面的 6.3.2 是當時驗證的版本，不是要求。
#     CORRECTED 2026-11-25: the newest installed version is picked by helper_windows/swift_windows_env.zsh
#     instead of the inherited PATH/SDKROOT; 6.3.2 above is what was verified then, not a requirement.
#   - Visual Studio Build Tools（C++ 工作負載）+ Windows 10/11 SDK
#     —— WinUIBackend 的 WinRT/WinUI 投影需要。
#     Visual Studio Build Tools (C++ workload) + Windows 10/11 SDK
#     — required by WinUIBackend's WinRT/WinUI projection.
#   - 首次建置會由 SwiftPM 自動拉取 swift-cross-ui 及其相依套件（需網路）。
#     The first build lets SwiftPM fetch swift-cross-ui and its dependencies (needs network).
#     更正 2026-11-25：之後每次建置也都需要網路——建置前先 `swift package update`，才會拿到 develop 的最新版。
#     CORRECTED 2026-11-25: every later build needs the network too: `swift package update` runs first, which is
#     what brings in develop's latest commit.
#
# 本腳本依使用者選擇：將 lzfse-cli 當函式庫 import，
# 並以 grep -v 移除 lzfse-cli.swift 結尾的 runCLI() 呼叫後一起編入同一個 target。
# Per the chosen approach: import lzfse-cli as a library, stripping the trailing
# runCLI() call from lzfse-cli.swift with grep -v before compiling it into the target.

set -e

script_path="${0:A}"

# Ahead of everything, and ahead of the "$@" pass-through to `swift build` in
# particular: without this branch `--help` was forwarded to SwiftPM, which
# scaffolds the package and starts a build before printing anything.
# 置於一切之前，尤其是置於把 "$@" 轉交給 `swift build` 之前：若無此分支，`--help`
# 會被轉交給 SwiftPM，後者會先建立套件骨架並開始建置，之後才輸出任何內容。
if [[ "${1:-}" == "--help" || "${1:-}" == "-h" ]]; then
    sed -n '3,33p' "$script_path" | sed 's/^# \{0,1\}//'
    exit 0
fi
TEST_BUILD=0
if [[ "${1:-}" == "--test" ]]; then
    TEST_BUILD=1
    shift
    export SCUI_DEBUG=1
fi

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
# 最新安裝的 Swift（PATH／SDKROOT），與 build-cli-win.zsh、release.zsh 相同。
# The newest installed Swift (PATH/SDKROOT), as build-cli-win.zsh and release.zsh do.
source "${PROJECT_ROOT}/helper_windows/swift_windows_env.zsh"
# The target architecture, asked of the compiler: x86_64 or aarch64 (Windows arm64, added 2026-12-09). Not uname -m,
# which reports the shell's own architecture, and an emulated x64 shell may run on an arm64 machine.
# 目標架構，向編譯器詢問：x86_64 或 aarch64（Windows arm64，2026-12-09 加入）。不用 uname -m：它回報的是 shell 自己的
# 架構，而 arm64 機器上可能跑著模擬的 x64 shell。
SWIFT_TRIPLE="$(swiftc -print-target-info | sed -nE 's/.*"triple": *"([^"]+)".*/\1/p' | sed -n 1p)"
case "${SWIFT_TRIPLE%%-*}" in
    x86_64)  VS_LLVM_ARCH=x64 ;;
    aarch64) VS_LLVM_ARCH=ARM64 ;;
    *) echo "ERROR: unexpected Swift target '${SWIFT_TRIPLE}'" >&2; exit 1 ;;
esac
echo "Swift target / Swift 目標：${SWIFT_TRIPLE}"
APP_NAME="LZFSE_UI_Win"
BUILD_DIR="${SCRIPT_DIR}/.win-build"
(( TEST_BUILD )) && BUILD_DIR="${SCRIPT_DIR}/.win-build-test"
TARGET_DIR="${BUILD_DIR}/Sources/${APP_NAME}"
ICON_PNG="${SCRIPT_DIR}/AppIcon.png"
ICON_ICO="${BUILD_DIR}/AppIcon.ico"
ICON_RC="${BUILD_DIR}/AppIcon.rc"
ICON_RES="${BUILD_DIR}/AppIcon.res"
ICON_PS1="${SCRIPT_DIR}/make-icon.ps1"

# Must be the System32 bsdtar, not PATH's `tar`: in Git Bash that is GNU tar,
# which cannot write ZIP at all.
# 必須是 System32 的 bsdtar，不能用 PATH 上的 `tar`：Git Bash 下那是 GNU tar，
# 完全無法寫 ZIP。
WIN_TAR="/c/Windows/System32/tar.exe"

# `command -v` replaces a PowerShell Get-Command probe -- a plain PATH lookup
# never needed a whole PowerShell process, and reaching for one to *inspect*
# something is the easy slip the scripting policy calls out.
# 以 `command -v` 取代 PowerShell 的 Get-Command 探測——單純的 PATH 查找不需要
# 啟動一個 PowerShell 行程；為了「查詢」而動用 PowerShell 正是腳本政策點名的滑坡。
# Kept in MSYS form because llvm-rc is invoked directly rather than through
# cmd.exe -- see the call site for why that matters.
# 保留 MSYS 形式，因為 llvm-rc 是直接呼叫而非經由 cmd.exe——理由見呼叫處。
LLVM_RC="$(command -v llvm-rc.exe 2>/dev/null || true)"

echo "Building ${APP_NAME}..."

# 1. 重建 SwiftPM 套件骨架 / Re-scaffold the SwiftPM package
rm -rf "${BUILD_DIR}/Sources"
mkdir -p "$TARGET_DIR"

# Windows Explorer/taskbar icon:
# Use the same AppIcon.png as the macOS app, generate a Windows .ico, compile
# it into a .res resource, then pass that resource to the linker.
ICON_LINKER_FLAGS=""
if [ -f "$ICON_PNG" ] && [ -n "$LLVM_RC" ]; then
    echo "Generating Windows app icon resource..."
    ICON_PNG_WIN="$(printf '%s' "${ICON_PNG}" | sed -E 's#^/([a-zA-Z])/#\1:/#')"
    ICON_ICO_WIN="$(printf '%s' "${ICON_ICO}" | sed -E 's#^/([a-zA-Z])/#\1:/#')"
    ICON_RC_WIN="$(printf '%s' "${ICON_RC}" | sed -E 's#^/([a-zA-Z])/#\1:/#')"
    ICON_RES_WIN="$(printf '%s' "${ICON_RES}" | sed -E 's#^/([a-zA-Z])/#\1:/#')"

    # The icon generator now lives in make-icon.ps1 next to this script rather
    # than being written out at build time. It is the project's only PowerShell
    # file; see the header there for why it cannot be zsh.
    # 圖示產生器現在是與本腳本同層的 make-icon.ps1，不再於建置時寫出。它是本專案
    # 唯一的 PowerShell 檔案；無法改寫為 zsh 的理由見該檔開頭。
    ICON_PS1_WIN="$(printf '%s' "${ICON_PS1}" | sed -E 's#^/([a-zA-Z])/#\1:/#')"
    powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass \
        -File "$ICON_PS1_WIN" -SourcePng "$ICON_PNG_WIN" -OutIco "$ICON_ICO_WIN"

    printf 'IDI_APP_ICON ICON "%s"\n' "$ICON_ICO_WIN" > "$ICON_RC"
    # llvm-rc is a native exe, so call it directly: routing it through
    # `cmd.exe /d /c` meant MSYS rewrote the /d and /c switches into paths and
    # the command died as `'urrent' is not recognized`. Switching shell does not
    # help -- the zsh port mangles them identically. The flag is -fo, not /fo,
    # for the same reason: /fo is rewritten to <git-install>/fo.
    # llvm-rc 是原生執行檔，故直接呼叫：先前經由 `cmd.exe /d /c` 會使 MSYS 把
    # /d 與 /c 改寫成路徑，指令以 `'urrent' is not recognized` 失敗。換 shell 無效
    # ——zsh port 的改寫行為完全相同。旗標用 -fo 而非 /fo 也是同一原因：/fo 會被
    # 改寫為 <git 安裝路徑>/fo。
    "$LLVM_RC" -fo "$ICON_RES_WIN" "$ICON_RC_WIN"
    ICON_LINKER_FLAGS="                    \"-Xlinker\", \"${ICON_RES_WIN}\","
else
    echo "Warning: AppIcon.png or llvm-rc.exe not found; using default Windows exe icon."
fi

# 2. 移除 lzfse-cli.swift 結尾的 runCLI()，當函式庫編入
#    Strip the trailing runCLI() from lzfse-cli.swift and compile it as a library
grep -v '^runCLI()$' "${PROJECT_ROOT}/lzfse-cli.swift" > "${TARGET_DIR}/lzfse-cli.swift"

# 3. 複製 UI 原始碼 / Copy the UI source
cp "${SCRIPT_DIR}/lzfse-ui-win.swift" "${TARGET_DIR}/lzfse-ui-win.swift"

# 4. 產生 Package.swift（依使用者指定的 moreSwift/swift-cross-ui fork）
#    Generate Package.swift (using the user-specified moreSwift/swift-cross-ui fork)
cat > "${BUILD_DIR}/Package.swift" << EOF
// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "LZFSE_UI_Win",
    platforms: [.macOS(.v13)],
    dependencies: [
        .package(
            url: "https://github.com/raliclo/swift-cross-ui.git",
            branch: "develop"
        ),
    ],
    targets: [
        .executableTarget(
            name: "LZFSE_UI_Win",
            dependencies: [
                .product(name: "SwiftCrossUI", package: "swift-cross-ui"),
                .product(name: "DefaultBackend", package: "swift-cross-ui"),
            ],
            linkerSettings: [
                // 以 Windows（GUI）子系統連結，避免啟動時跳出主控台視窗；
                // 仍用標準 C 進入點 mainCRTStartup 呼叫 Swift @main 的 main()。
                // Link as the Windows (GUI) subsystem so no console window pops up on launch;
                // keep the standard C entry point mainCRTStartup, which calls Swift @main's main().
                .unsafeFlags([
${ICON_LINKER_FLAGS}
                    "-Xlinker", "/SUBSYSTEM:WINDOWS",
                    "-Xlinker", "/ENTRY:mainCRTStartup",
                ])
            ]
        ),
    ]
)
EOF

# 5. 建置 / Build
#    輸出同時寫入 .win-build/build.log（該資料夾已被 .gitignore 忽略）
#    Tee output to .win-build/build.log (that folder is ignored by .gitignore)
LOG="${BUILD_DIR}/build.log"
cd "$BUILD_DIR"
set -o pipefail

# MSVC 14.52's STL refuses any clang before 22 (STL1000), and Swift 6.4.3 still ships clang 21: the clean build
# of 2026-11-25 stopped in swift-cross-ui's WinUIInterop with "expected Clang 22 or newer". SwiftPM ignores CC, CXX
# and PATH for C/C++ targets; a --toolset naming Visual Studio's own clang is what changes it. Same fix as
# swift-cross-ui's testapp/compile.zsh and test_support/vs_clang_toolset.zsh (2026-11-19/24).
# MSVC 14.52 的 STL 拒絕 22 以前的 clang（STL1000），而 Swift 6.4.3 附的仍是 clang 21：2026-11-25 的乾淨建置停在
# swift-cross-ui 的 WinUIInterop，訊息為「expected Clang 22 or newer」。SwiftPM 的 C/C++ target 不理會 CC、CXX 與
# PATH；指向 Visual Studio 自帶 clang 的 --toolset 才改得了。與 swift-cross-ui 的 testapp/compile.zsh 及
# test_support/vs_clang_toolset.zsh 的修法相同（2026-11-19／24）。
typeset -a toolset_flags=()
# sed reads to the end: `| head -n 1` could SIGPIPE clang, which pipefail and set -e turn into a silent exit.
# sed 會讀到結尾：`| head -n 1` 可能讓 clang 收到 SIGPIPE，在 pipefail 與 set -e 之下就是無聲結束。
swift_clang_major="$(clang --version | sed -nE '1s/.*clang version ([0-9]+)\..*/\1/p')"
if [[ -n "$swift_clang_major" ]] && (( swift_clang_major < 22 )); then
    vswhere="/c/Program Files (x86)/Microsoft Visual Studio/Installer/vswhere.exe"
    vs_root="$(MSYS2_ARG_CONV_EXCL='*' "$vswhere" -latest -products '*' -property installationPath | tr -d '\r' | sed -n 1p)"
    vs_clang_dir="$(cygpath -u "$vs_root")/VC/Tools/Llvm/${VS_LLVM_ARCH}/bin"
    vs_clang_major=""
    if [ -x "$vs_clang_dir/clang.exe" ]; then
        vs_clang_major="$("$vs_clang_dir/clang.exe" --version | sed -nE '1s/.*clang version ([0-9]+)\..*/\1/p')"
    fi
    if [[ -z "$vs_clang_major" ]] || (( vs_clang_major < 22 )); then
        echo "ERROR: Swift clang ${swift_clang_major} is older than 22 and Visual Studio has no clang 22 in ${vs_clang_dir}; MSVC 14.52 would stop the C++ targets (STL1000)" >&2
        exit 1
    fi
    TOOLSET="${BUILD_DIR}/vs-clang-toolset.json"
    printf '{\n  "schemaVersion": "1.0",\n  "cCompiler": { "path": "%s" },\n  "cxxCompiler": { "path": "%s" }\n}\n' \
        "$(cygpath -m "$vs_clang_dir/clang.exe")" "$(cygpath -m "$vs_clang_dir/clang++.exe")" > "$TOOLSET"
    echo "Swift clang ${swift_clang_major} is older than 22; C/C++ use Visual Studio clang ${vs_clang_major}"
    toolset_flags=(--toolset "$(cygpath -m "$TOOLSET")")
fi

# Package.swift asks for branch "develop", but swift build never fetches: it builds the revision pinned in
# Package.resolved, and with that file deleted it re-resolved the branch from its cached clone in
# .build/repositories. Measured 2026-11-25: the build kept compiling 6603991 (2026-07-06) while develop was at
# 56600769. swift package update fetches and moves the pin, so the build really uses develop's head.
# Package.swift 要的是 "develop" 分支，但 swift build 從不抓取：它建置 Package.resolved 釘住的版本；刪掉該檔後，
# 它改用 .build/repositories 裡快取的 clone 重新解析分支。2026-11-25 實測：develop 已到 56600769，建置仍一直編
# 6603991（2026-07-06）。swift package update 會抓取並移動釘選，建置才真的用到 develop 的最新版。
swift package update 2>&1 | tee "$LOG"
# The revision taken, for the log. `|| true`: this line only reports; if the file's layout ever changes it prints
# nothing, and the build itself is unaffected.
# 採用的 revision，供日誌查閱。`|| true`：這行只負責回報；若檔案格式改變就什麼都不印，建置本身不受影響。
grep -A6 '"swift-cross-ui"' Package.resolved | grep '"revision"' || true

if [ "$#" -eq 0 ]; then
    swift build -c release "${toolset_flags[@]}" 2>&1 | tee -a "$LOG"
else
    swift build "$@" "${toolset_flags[@]}" 2>&1 | tee -a "$LOG"
fi

# 6. 打包 exe + 執行期必要檔案成 zip，複製到 lzfse-ui/
#    Package the exe with its required runtime files into a zip, copy to lzfse-ui/
# Swift 6.4's default build system (swiftbuild) writes the product under .build/out/Products/<Config>-windows-x86_64,
# newest first; the two older paths are the native build system's (6.3.x). Measured 2026-11-25 with Swift 6.4.3.
# Swift 6.4 的預設建置系統（swiftbuild）把產物寫在 .build/out/Products/<Config>-windows-x86_64，取最新的；後兩個較舊的
# 路徑屬於 native 建置系統（6.3.x）。2026-11-25 以 Swift 6.4.3 實測。
# Any architecture's directory (2026-12-09): what swiftbuild names the arm64 one has not been seen yet, and a build
# directory only ever holds this machine's.
# 任何架構的目錄（2026-12-09）：swiftbuild 給 arm64 取的名稱還沒看過，而建置目錄只會有本機架構的產物。
exe_candidates=( "${BUILD_DIR}"/.build/out/Products/*-windows-*/"${APP_NAME}.exe"(N.om) )
EXE_SRC="${exe_candidates[1]:-${BUILD_DIR}/.build/${SWIFT_TRIPLE}/release/${APP_NAME}.exe}"
[ -f "$EXE_SRC" ] || EXE_SRC="${BUILD_DIR}/.build/release/${APP_NAME}.exe"
REL_DIR="$(dirname "$EXE_SRC")"

# 6a. Build the companion CLI so the packaged Equivalent Command can use .\lzfse.exe.
#     建置隨附的 CLI，供打包後的 Equivalent Command 使用 .\lzfse.exe。
#     CORRECTED 2026-12-01: this called helper_windows/compile.bat, which installs its result over
#     helper_windows/lzfse.exe -- a tracked file, so every UI build left the repository modified. The same compile
#     (swiftc -O, Swift chosen by swift_windows_env.zsh) now writes into .win-build, which git ignores; compile.bat
#     stays the benchmark rounds' tool. History: until 2026-11-25 the call ran `cmd.exe /d /c "compile.bat < NUL"`,
#     MSYS rewrote /d and /c into paths, nothing was compiled, and a -f check passed on an lzfse.exe from 2026-08-15.
#     Here a failed swiftc stops the script (set -e, pipefail) and the old exe is removed first.
#     更正 2026-12-01：原本呼叫 helper_windows/compile.bat，它會把結果裝到 helper_windows/lzfse.exe——那是追蹤中的檔案，
#     所以每次建置 UI 都會弄髒 repo。現在以相同的編譯（swiftc -O，Swift 由 swift_windows_env.zsh 選定）寫進 git 忽略的
#     .win-build；compile.bat 仍供效能量測輪次使用。沿革：2026-11-25 以前執行 `cmd.exe /d /c "compile.bat < NUL"`，
#     MSYS 把 /d 與 /c 改寫成路徑，什麼都沒編譯，-f 檢查卻因 2026-08-15 的 lzfse.exe 而通過。這裡 swiftc 失敗就會停止
#     （set -e、pipefail），並先刪除舊的 exe。
#     -static-stdlib as in compile.bat and release.zsh; the three LNK4217 warnings are explained in release.zsh.
#     -static-stdlib 與 compile.bat、release.zsh 相同；三個 LNK4217 警告的原因見 release.zsh。
CLI_EXE="${BUILD_DIR}/lzfse.exe"
echo ""
echo "Building companion CLI lzfse.exe..."
rm -f "$CLI_EXE"
swiftc -O -static-stdlib "${PROJECT_ROOT}/lzfse-cli.swift" -o "$CLI_EXE" 2>&1 | tee -a "$LOG"

STAGE="${BUILD_DIR}/dist/${APP_NAME}"
rm -rf "${BUILD_DIR}/dist"
mkdir -p "$STAGE"

# 執行期必要檔案 / Required runtime files:
#   - <app>.exe                          主程式 / the app
#   - SwiftJava.dll                      Swift 端相依 / Swift-side dependency
#   - swift-winui_CWinAppSDK.resources/  內含 WindowsAppRuntime Bootstrap DLL，
#                                        WindowsAppRuntimeInitializer 由此相對路徑載入
#                                        contains the bootstrap DLL loaded by the initializer
#     swiftbuild 改名為 .bundle（2026-11-25 實測）。只複製產物旁邊那一份：bootstrapper 先找 .resources 再找 .bundle，
#     兩份都放會先載入錯的那份（swift-cross-ui 2026-11-06：1.5 的 .resources 讓 2.6.5 的 app 要求錯的 runtime）。
#     dist/ 每次都重建，所以不會有另一個名字的舊複本。
#     swiftbuild names it .bundle (measured 2026-11-25). Only the copy beside the product is taken: the bootstrapper
#     tries .resources before .bundle, so shipping both would load the wrong one (swift-cross-ui, 2026-11-06: a 1.5
#     .resources made a 2.6.5 app ask for the wrong runtime). dist/ is rebuilt each time, so no stale other name.
cp "$REL_DIR/${APP_NAME}.exe" "$STAGE/"
cp "$CLI_EXE" "$STAGE/"
cp "$ICON_ICO" "$STAGE/"
cp "$REL_DIR/SwiftJava.dll" "$STAGE/" 2>/dev/null || true
RES_DIR=""
for d in "$REL_DIR/swift-winui_CWinAppSDK.bundle" "$REL_DIR/swift-winui_CWinAppSDK.resources"; do
    if [ -d "$d" ]; then RES_DIR="$d"; break; fi
done
[ -n "$RES_DIR" ] || { echo "ERROR: no swift-winui_CWinAppSDK.bundle or .resources beside ${EXE_SRC}" >&2; exit 1; }
cp -r "$RES_DIR" "$STAGE/"

# The Swift and VC++ runtime DLLs the app and the CLI import, followed transitively, so the zip runs on a machine
# without Swift (until 2026-12-01 it did not: the app alone imports some fifteen Swift DLLs). The same walk as
# release.zsh: only what the Swift runtime directory holds; the rest are Windows system DLLs.
# app 與 CLI 匯入的 Swift 與 VC++ runtime DLL，遞移追蹤，讓 zip 在沒裝 Swift 的機器上也能執行（2026-12-01 以前不行：
# 光是 app 就匯入十幾個 Swift DLL）。走訪方式同 release.zsh：只收 Swift runtime 目錄裡有的，其餘是 Windows 系統 DLL。
RT_BIN="${SWIFT_RUNTIME_DIR:-${swift_windows_runtime_bin:-}}"
[ -f "$RT_BIN/swiftCore.dll" ] || { echo "ERROR: no Swift runtime directory (swift_windows_env.zsh)" >&2; exit 1; }
typeset -A seen=()
typeset -a queue=("$STAGE/${APP_NAME}.exe" "$STAGE/lzfse.exe")
while (( ${#queue} )); do
    current=${queue[1]}; shift queue
    # Captured first: inside the for word list an objdump failure would read as "no imports".
    # 先存下輸出：放在 for 的字詞清單裡，objdump 的失敗會被讀成「沒有 import」。
    dump="$(llvm-objdump -p "$current")"
    for dep in ${(f)"$(printf '%s\n' "$dump" | awk '/DLL Name:/ { print $3 }')"}; do
        [[ -n $dep && -z ${seen[$dep]:-} && -f $RT_BIN/$dep ]] || continue
        seen[$dep]=1
        cp "$RT_BIN/$dep" "$STAGE/"
        queue+=("$RT_BIN/$dep")
    done
done
echo "Bundled runtime DLLs: ${(ok)seen}"

if (( TEST_BUILD )); then
    echo "test build / 測試建置：${STAGE}/${APP_NAME}.exe"
    exit 0
fi

# 輸出到 release/ 子資料夾 / output into the release/ subfolder
mkdir -p "${SCRIPT_DIR}/release"
ZIP="${SCRIPT_DIR}/release/${APP_NAME}.zip"
rm -f "$ZIP"
# 以 Windows 內建的 bsdtar 打包，取代 PowerShell Compress-Archive；-C 進入 dist/
# 再收 ${APP_NAME}/，zip 內的目錄前綴與原本相同，也不必再改寫路徑前綴。
# Package with the bsdtar shipped in Windows instead of PowerShell's Compress-Archive;
# -C steps into dist/ and adds ${APP_NAME}/, so the archive keeps the same directory
# prefix as before and no path-prefix rewriting is needed.
"$WIN_TAR" -a -c -f "$ZIP" -C "${BUILD_DIR}/dist" "${APP_NAME}"

echo ""
echo "✓ Build complete!"
echo "Package:    ${ZIP}"
echo "  contents: ${APP_NAME}/ { ${APP_NAME}.exe, AppIcon.ico, lzfse.exe, $(basename "$RES_DIR")/, ${#seen} runtime DLLs }"
echo "Build log:  ${LOG}"
echo ""
echo "解壓後執行 ${APP_NAME}/${APP_NAME}.exe 即可測試。"
echo "Extract and run ${APP_NAME}/${APP_NAME}.exe to test."
echo "需求 / Requires:"
echo "  - Windows App Runtime 2.7（含 DDLM）已安裝 / installed (incl. DDLM)"
echo "  - Swift 與 VC++ runtime 已在 zip 內 / the Swift and VC++ runtimes are in the zip"
