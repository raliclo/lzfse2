#!/usr/bin/env zsh
# release.zsh [--musl] | --help -- build, strip, verify and package THIS machine's lzfse release as one .tar.zst.
# release.zsh [--musl] | --help —— 為**本機**的 os/arch 建置、strip、驗證並打包 lzfse 正式版成一份 .tar.zst。
#   zsh release.zsh          macOS, Windows: release/dist/<plat>/lzfse-<X.Y.Z>-<plat>.tar.zst (+ .sha256)
#   zsh release.zsh --musl   Linux: the static musl build, plat linux-<arch>-musl / Linux：靜態 musl 建置
# Platforms: linux-{x86_64,aarch64}-musl (fully static, runs on any Linux; needs the Swift Static Linux SDK),
# macos-{x86_64,arm64}, windows-{x86_64,arm64} (MSYS2 zsh; Swift runtime linked in, only the VC++ runtime DLLs ride
# along; until 2026-11-06 the Swift runtime DLLs rode along instead). Linux ships musl only,
# as swift_tar (7e8acf8): a glibc build needs a glibc at least as new as its build machine's (GLIBC_2.38 and
# GLIBCXX_3.4.32 for the Ubuntu 24.04 CI image), so on Linux this script refuses to run without --musl. The version is
# VERSION; the build id is `git describe` of a clean tree, so on tag v<X.Y.Z> it reads `v<X.Y.Z> / <commit8>`. Every
# shipped executable is stripped (only the staged copy; release/lzfse keeps its symbols). Uploading is publish.zsh's job.
# 平台：linux-{x86_64,aarch64}-musl（完全靜態，任何 Linux 都能跑；需要 Swift Static Linux SDK）、macos-{x86_64,arm64}、
# windows-{x86_64,arm64}（MSYS2 zsh；Swift runtime 直接連結進來，只附 VC++ runtime DLL；2026-11-06 以前附的是 Swift runtime
# DLL）。Linux 只出 musl 版，與 swift_tar（7e8acf8）相同：
# glibc 建置需要不比建置機器舊的 glibc（Ubuntu 24.04 的 CI 映像建出的是 GLIBC_2.38 與 GLIBCXX_3.4.32），所以在 Linux
# 上沒有 --musl 時本腳本拒絕執行。版本取自 VERSION；build id 是乾淨工作樹的 `git describe`，所以在 tag v<X.Y.Z> 上它是
# `v<X.Y.Z> / <commit 前 8 碼>`。每個出貨的執行檔都 strip（只處理暫存區副本；release/lzfse 保留符號）。
# 上傳是 publish.zsh 的事。
# Env: SWIFT_STATIC_SDK (Linux: the swift-linux-musl directory), SWIFT_RUNTIME_DIR (Windows: …/Runtimes/<v>/usr/bin),
# SWIFT_TAR_FULL (required: swift_tar-<V>-<plat>-full.tar.zst from swift_tar's `release.zsh --full`, shipped as
# swift_tar/; swift_tar_full.zsh makes it).
# 環境變數：SWIFT_STATIC_SDK（Linux：swift-linux-musl 目錄）、SWIFT_RUNTIME_DIR（Windows：…/Runtimes/<v>/usr/bin）、
# SWIFT_TAR_FULL（必要：swift_tar 的 `release.zsh --full` 打出的 swift_tar-<版本>-<平台>-full.tar.zst，以 swift_tar/
# 出貨；由 swift_tar_full.zsh 產生）。
# Windows picks the newest installed Swift via helper_windows/swift_windows_env.zsh; SWIFT_RUNTIME_DIR still overrides
# the runtime. / Windows 經 helper_windows/swift_windows_env.zsh 選用最新安裝的 Swift；SWIFT_RUNTIME_DIR 仍可覆寫 runtime。
# The finished archive is checked by verify_archive.zsh, which runs the extracted copy; a refusal removes the archive.
# 完成的封存交給 verify_archive.zsh 檢查，它執行解開後的副本；被拒絕時封存會被刪除。

# -h / --help: print the comment block above and exit, before anything is built.
# -h／--help：在建置任何東西之前，印出上方的註解區塊後結束。
musl=0
case ${1:-} in
  '') ;;
  --musl) musl=1 ;;
  -h|--help) awk 'NR == 1 { next } /^#/ { sub(/^# ?/, ""); print; next } { exit }' "${0:A}"; exit 0 ;;
  *) print -ru2 -- "unknown argument: $1; see --help / 未知的引數：$1，請見 --help"; exit 2 ;;
esac
(( $# <= 1 )) || { print -ru2 -- "one argument at most; see --help / 最多一個引數，請見 --help"; exit 2; }

emulate -L zsh
setopt no_unset pipe_fail err_exit

HERE=${0:A:h}
cd -- "$HERE"

# A refusal after packing removes what this run packed: a failed archive left under the release's own name is one
# upload away from being published. Only this run's file: it was checked not to exist before packing.
# 打包之後的拒絕會刪掉這次打出的東西：沒通過檢查、卻以正式名稱留著的封存，離被發布只差一次上傳。只刪這次的
# 檔案：打包前已確認它原本不存在。
PACKED=
die() {
  print -ru2 -- "$1"; [[ -z ${2:-} ]] || print -ru2 -- "$2"
  [[ -z $PACKED ]] || rm -f -- "$PACKED" "$PACKED.sha256"
  exit 1
}
TRAPZERR() {
  print -u2 -- "release.zsh: a command failed; nothing this run left in release/dist should be trusted"
  print -u2 -- "release.zsh：某個命令失敗；這次執行在 release/dist 留下的東西一律不可信"
  [[ -z ${PACKED:-} ]] || rm -f -- "$PACKED" "$PACKED.sha256"
}
sha256_of() {
  local h
  if command -v sha256sum >/dev/null 2>&1; then h=$(sha256sum -- "$1")
  elif command -v shasum >/dev/null 2>&1; then h=$(shasum -a 256 -- "$1")
  else h=$(openssl dgst -sha256 -r "$1"); fi
  h=${h%% *}
  [[ $h =~ '^[0-9a-f]{64}$' ]] || die "the sha256 of $1 came out as [$h] / $1 的 sha256 算出來是 [$h]"
  print -r -- $h
}

VERSION=$(<VERSION)
[[ $VERSION =~ '^[0-9]+\.[0-9]+\.[0-9]+$' ]] || die "VERSION must hold X.Y.Z (got: $VERSION) / VERSION 必須是 X.Y.Z（收到：$VERSION）"

exe=
case $(uname -s) in
  Darwin) os=macos ;;
  Linux)  os=linux ;;
  MINGW*|MSYS*|CYGWIN*) os=windows exe=.exe ;;
  *) die "unsupported OS: $(uname -s) / 不支援的作業系統：$(uname -s)" ;;
esac
(( ! musl )) || [[ $os == linux ]] || die "--musl is for Linux only / --musl 只適用於 Linux"
(( musl )) || [[ $os != linux ]] || die "Linux ships musl only (a glibc build needs a glibc as new as this machine's); use --musl" \
                                        "Linux 只出 musl 版（glibc 建置需要不比本機舊的 glibc）；請加 --musl"
# Windows: build with the newest installed Swift, not whatever the inherited PATH/SDKROOT names (an upgrade deletes
# the old version, and shells opened before it keep pointing there). On a runner with one Swift this changes nothing.
# Windows：用最新安裝的 Swift 建置，而不是繼承來的 PATH／SDKROOT 剛好指的那一版（升級會刪掉舊版，而在那之前開的
# shell 仍指向它）。只裝一版 Swift 的 runner 上，這不改變任何事。
[[ $os != windows ]] || source "${0:A:h}/helper_windows/swift_windows_env.zsh"
for tool in swiftc zstd tar git; do command -v $tool >/dev/null 2>&1 || die "$tool is not on PATH / PATH 上沒有 $tool"; done

# ---------------------------------------------------------------------
# Build id. A dirty tree would carry an id that names some other state.
# Build id。不乾淨的工作樹會帶著一個指向別的狀態的 id。
# ---------------------------------------------------------------------
dirty=$(git status --porcelain --untracked-files=no)
[[ -z $dirty ]] || { print -ru2 -- "$dirty"; die "the working tree is not clean; commit first" "工作樹不乾淨；請先提交"; }
commit=$(git rev-parse HEAD)
describe=$(git describe --tags --always --match 'v[0-9]*' --abbrev=12)
# On a release tag, the tag must be VERSION's: otherwise the archive says one version outside and another inside.
# 在 release tag 上，tag 必須是 VERSION 的那一個：否則封存外面寫一個版本、裡面是另一個。
# Untagged HEAD is the normal case for a branch build: describe then exits 128 with "no tag exactly matches",
# which is the answer, not an error, so that exit and message are expected here.
# 分支建置時 HEAD 沒有 tag 是常態：describe 會以 128 結束並印出 "no tag exactly matches"，那就是答案而不是錯誤，
# 所以這裡預期那個退出碼與訊息。
exact=$(git describe --tags --exact-match --match 'v[0-9]*' 2>/dev/null || true)
[[ -z $exact || $exact == v$VERSION ]] || die "HEAD is tagged $exact but VERSION says $VERSION" "HEAD 的 tag 是 $exact，VERSION 卻是 $VERSION"
build_id="$describe / ${commit[1,8]}"

# ---------------------------------------------------------------------
# Compile: lzfse-cli.swift without its top-level runCLI(), plus a generated main.swift that carries the version
# and calls it. Relative paths throughout: on Windows swiftc is a native program.
# 編譯：去掉頂層 runCLI() 的 lzfse-cli.swift，加上一份帶版本並呼叫它的 main.swift。全程用相對路徑：Windows 上的
# swiftc 是原生程式。
# ---------------------------------------------------------------------
B=release/build
rm -rf -- "$B"
mkdir -p -- "$B"
# `|| true`: grep -c prints 0 and exits 1 when nothing matches; the count is checked on the next line.
# `|| true`：沒有符合時 grep -c 印出 0 並以 1 結束；計數在下一行檢查。
removed=$(grep -c '^runCLI()$' lzfse-cli.swift || true)
[[ $removed == 1 ]] || die "lzfse-cli.swift must have exactly one top-level runCLI() line (found $removed)" \
                           "lzfse-cli.swift 必須恰好有一行頂層 runCLI()（找到 $removed 行）"
grep -v '^runCLI()$' lzfse-cli.swift > "$B/lzfse-cli.swift"
cat > "$B/main.swift" <<EOF
// Generated by release.zsh; not committed. / 由 release.zsh 產生，不納入版控。
let lzfseReleaseVersion = "$VERSION"
let lzfseReleaseBuildID = "$build_id"
runCLI()
EOF

typeset -a target=()
if (( musl )); then
  # --musl: a fully static executable, as swift_tar's --musl: no Swift runtime and no glibc needed. The SDK must
  # match swiftc exactly, so its name comes from swiftc's own version.
  # --musl：完全靜態的執行檔，與 swift_tar 的 --musl 相同：不需要 Swift runtime，也不挑 glibc。SDK 必須與 swiftc 完全
  # 相符，所以名稱取自 swiftc 自己的版本。
  arch=$(uname -m); [[ $arch == arm64 ]] && arch=aarch64
  # With SWIFT_STATIC_SDK the sysroot is found by its own name, musl-*.sdk/<arch>, at any depth below it, since
  # the directories between a bundle and its sysroot differ between SDK releases.
  # 設定 SWIFT_STATIC_SDK 時，sysroot 以它自己的名稱 musl-*.sdk/<arch> 在其下任意深度尋找，因為 bundle 與 sysroot
  # 之間的目錄層次隨 SDK 版本不同。
  typeset -a sysroots=()
  if [[ -n ${SWIFT_STATIC_SDK:-} ]]; then
    sysroots=( $SWIFT_STATIC_SDK/**/musl-*.sdk/$arch(N/) )
  else
    swift_ver=$(swiftc --version 2>&1 | sed -n 's/.*(swift-\([0-9][0-9.]*\)-RELEASE).*/\1/p' | head -1)
    [[ -n $swift_ver ]] || die "cannot read a release version from swiftc --version / 讀不出 swiftc 的版本"
    [[ $swift_ver == *.*.* ]] || swift_ver=$swift_ver.0
    # Ask SwiftPM where it installed the SDK rather than guess a directory: in the CI container it was not under
    # $HOME at all (CI run 41818672332), as SwiftPM takes the home directory from the user account, not $HOME.
    # 直接問 SwiftPM 把 SDK 裝在哪，而不是猜目錄：在 CI 容器裡它根本不在 $HOME 底下（CI 執行 41818672332），因為
    # SwiftPM 的家目錄取自使用者帳號，而不是 $HOME。
    sdk_id=$(swift sdk list | grep -x "swift-$swift_ver-RELEASE_static-linux-[0-9.]*" | head -1)
    [[ -n $sdk_id ]] || die "no Static Linux SDK for Swift $swift_ver in swift sdk list; install it (swift sdk install) or set SWIFT_STATIC_SDK" \
                            "swift sdk list 裡沒有 Swift $swift_ver 的 Static Linux SDK；請安裝（swift sdk install）或設定 SWIFT_STATIC_SDK"
    root=$(swift sdk configure --show-configuration "$sdk_id" "$arch-swift-linux-musl" | sed -n 's/^sdkRootPath: //p')
    [[ -d $root ]] && sysroots=( $root )
  fi
  (( ${#sysroots} == 1 )) || die "need exactly one Static Linux SDK sysroot musl-*.sdk/$arch for swiftc ${swift_ver:-}, found ${#sysroots}: ${sysroots[*]}; install it (swift sdk install) or set SWIFT_STATIC_SDK" \
                                 "需要恰好一個 musl-*.sdk/$arch（swiftc ${swift_ver:-}），找到 ${#sysroots} 個：${sysroots[*]}；請安裝（swift sdk install）或設定 SWIFT_STATIC_SDK"
  sysroot=${sysroots[1]}
  target=(-target $arch-swift-linux-musl -sdk "$sysroot" -resource-dir "$sysroot/usr/lib/swift_static"
          -static-executable -static-stdlib
          -Xclang-linker -resource-dir -Xclang-linker "$sysroot/usr/lib/swift/clang")
elif [[ $os == windows ]]; then
  # Windows: the Swift runtime is linked in (-static-stdlib), so lzfse.exe runs with no Swift DLL beside it; only
  # the VC++ runtime DLLs still ship (see the bundling below). The link prints three LNK4217 warnings
  # (_NSConcreteStackBlock, _Block_copy, _Block_release imported by runCLI): the one DispatchQueue.async in
  # runParallelEncode becomes a block literal, and swiftc declares the Blocks runtime dllimport even under
  # -static-stdlib. Measured 2026-11-06 with Swift 6.4.2: `.async` alone gives all three, concurrentPerform, sync
  # and Thread give none, and -Xcc -DBlocksRuntime_STATIC changes nothing, since the references come from swiftc,
  # not from Block.h. The linker resolves them to the static definitions; they are left visible, not silenced.
  # Windows：Swift runtime 直接連結進來（-static-stdlib），lzfse.exe 旁邊不需要任何 Swift DLL；只剩 VC++ runtime DLL
  # 仍需附上（見下方收錄）。連結時印出三個 LNK4217（_NSConcreteStackBlock、_Block_copy、_Block_release 由 runCLI
  # 匯入）：runParallelEncode 裡唯一的 DispatchQueue.async 變成 block literal，而 swiftc 即使在 -static-stdlib 下也把
  # Blocks runtime 宣告為 dllimport。2026-11-06 以 Swift 6.4.2 實測：只有 `.async` 會產生這三個，concurrentPerform、
  # sync、Thread 都不會；-Xcc -DBlocksRuntime_STATIC 毫無作用，因為這些參照來自 swiftc 而非 Block.h。連結器會把
  # 它們解析到靜態定義；保留可見，不壓掉。
  target=(-static-stdlib)
fi
print -r -- "building lzfse $VERSION ($build_id) / 建置中"
swiftc -O -wmo -swift-version 6 -D LZFSE_RELEASE "${target[@]}" "$B/lzfse-cli.swift" "$B/main.swift" -o "release/lzfse$exe"

# The name comes from what the BINARY says, never from this script: an archive named from anywhere else can carry
# one version on the outside and another inside. A Windows binary ends the line with CR.
# 名稱取自**執行檔**自己說的，不取自本腳本：從別處取名的封存，外面寫一個版本、裡面可能是另一個。Windows 執行檔
# 的輸出行以 CR 結尾。
line=$("release/lzfse$exe" -version | tr -d '\r')
plat=${line##* }
# <os>-<arch>, and on Linux <os>-<arch>-musl as in swift_tar; <arch> itself holds no dash.
# <os>-<arch>，Linux 則為 <os>-<arch>-musl，與 swift_tar 相同；<arch> 本身不含連字號。
want_libc=; (( musl )) && want_libc=-musl
plat_arch=${${plat#$os-}%$want_libc}
[[ $line == "lzfse $VERSION ($build_id) $plat" && $plat == $os-$plat_arch$want_libc && -n $plat_arch && $plat_arch != *-* \
   && $plat != *unknown* ]] \
  || die "release/lzfse$exe reports [$line], expected [lzfse $VERSION ($build_id) $os-<arch>$want_libc]" \
         "release/lzfse$exe 回報 [$line]，預期 [lzfse $VERSION ($build_id) $os-<arch>$want_libc]"
if (( musl )); then
  ! readelf -lW "release/lzfse" | grep -q 'program interpreter' && ! readelf -dW "release/lzfse" | grep -q NEEDED \
    || die "release/lzfse is not a static executable / release/lzfse 不是靜態執行檔"
fi

# ---------------------------------------------------------------------
# Stage: one top-level directory, so extracting cannot scatter files into the caller's cwd.
# 暫存：只有一個頂層目錄，解開時不會把檔案灑進呼叫端的目前目錄。
# ---------------------------------------------------------------------
stem=lzfse-$VERSION-$plat
out=release/dist/$plat
archive=$out/$stem.tar.zst
mkdir -p -- "$out"
[[ ! -e $archive ]] || die "$archive already exists; remove it first if you mean to replace it" \
                           "$archive 已經存在；若真要取代它，請先自行刪除"
stage=$out/$stem
rm -rf -- "$stage"
mkdir -p -- "$stage"
cp -- "release/lzfse$exe" "$stage/"
cp -- LICENSE README.md README.zh-TW.md "$stage/"

# Strip the staged copy. macOS: strip invalidates the linker's ad-hoc signature and an arm64 binary without a
# valid one is killed on launch, so it is signed again. The runtime DLLs are not ours and ship as they come.
# strip 暫存區的副本。macOS：strip 會讓連結器的 ad-hoc 簽章失效，沒有有效簽章的 arm64 執行檔一啟動就被終止，
# 所以重新簽章。runtime DLL 不是我們的，照原樣出貨。
staged=$stage/lzfse$exe
case $os in
  macos)   strip "$staged" && codesign -s - -f "$staged" ;;
  linux)   strip --strip-all "$staged" ;;
  windows) command -v llvm-strip >/dev/null 2>&1 || die "llvm-strip is not on PATH / PATH 上沒有 llvm-strip"
           llvm-strip --strip-all "$staged" ;;
esac
print -r -- "stripped / 已 strip：$(wc -c < "release/lzfse$exe" | tr -d ' ') -> $(wc -c < "$staged" | tr -d ' ') bytes"

if [[ $os == windows ]]; then
  # The runtime DLLs, resolved transitively from the PE imports: MSVCP140.dll imports VCRUNTIME140_1.dll, which a
  # one-level scan never sees. (Before -static-stdlib this walk also collected Foundation.dll and what it pulls in.)
  # Only what the Swift runtime directory provides ships; everything else is a Windows system DLL.
  # runtime DLL，順著 PE import 遞移解析：MSVCP140.dll 匯入 VCRUNTIME140_1.dll，單層掃描看不到它。（改用 -static-stdlib
  # 以前，這段走訪也會收集 Foundation.dll 及其拉進來的 DLL。）只帶 Swift runtime 目錄裡有的；其餘都是 Windows 系統 DLL。
  # CORRECTED 2026-11-06: the fallback was `$swift_root/Runtimes/*/usr/bin(N/On)`, a reverse NAME sort, so 6.10.0
  # would lose to 6.4.2 and the runtime could differ from the swiftc that compiled. It is now the runtime
  # swift_windows_env.zsh paired with that swiftc.
  # 更正 2026-11-06：後備原本是 `$swift_root/Runtimes/*/usr/bin(N/On)`，依名稱反向排序，6.10.0 會輸給 6.4.2，
  # runtime 可能與編譯用的 swiftc 不同版。現在改用 swift_windows_env.zsh 為該 swiftc 配好的 runtime。
  rt=${SWIFT_RUNTIME_DIR:-${swift_windows_runtime_bin:-}}
  [[ -n $rt && -f $rt/swiftCore.dll ]] || die "no Swift runtime (swiftCore.dll); set SWIFT_RUNTIME_DIR" "找不到 Swift runtime（swiftCore.dll）；請設定 SWIFT_RUNTIME_DIR"
  # `|| true`: neither tool present is answered by the die on the next line, with a message that names them.
  # `|| true`：兩個工具都不在時，由下一行的 die 以點名它們的訊息回答。
  objdump_bin=$(command -v llvm-objdump || command -v objdump || true)
  [[ -n $objdump_bin ]] || die "no llvm-objdump or objdump on PATH / PATH 上沒有 llvm-objdump 或 objdump"
  typeset -A seen=()
  typeset -a queue=("release/lzfse.exe")
  while (( ${#queue} )); do
    current=${queue[1]}; shift queue
    deps=$("$objdump_bin" -p "$current" | awk '/DLL Name:/ { print $3 }')
    for dep in ${(f)deps}; do
      [[ -n $dep && -z ${seen[$dep]:-} && -f $rt/$dep ]] || continue
      seen[$dep]=1
      cp -- "$rt/$dep" "$stage/"
      queue+=("$rt/$dep")
    done
  done
  # CORRECTED 2026-11-06: this required swiftCore.dll to be reached, which held while the Swift runtime shipped as
  # DLLs. Built with -static-stdlib it must NOT be reached: an import of any Swift runtime DLL means the static link
  # did not happen, and the archive would fail on a machine without Swift. What the walk still finds is the VC++
  # runtime (VCRUNTIME140, MSVCP140 and what they import), which a Windows without the redistributable lacks.
  # 更正 2026-11-06：這裡原本要求走到 swiftCore.dll，那在 Swift runtime 以 DLL 出貨時成立。以 -static-stdlib 建置後
  # 則**不得**走到它：只要匯入任何 Swift runtime DLL，就代表靜態連結沒有發生，封存在沒有 Swift 的機器上會失敗。走訪
  # 仍會找到的是 VC++ runtime（VCRUNTIME140、MSVCP140 及其匯入），沒裝可轉散發套件的 Windows 沒有它們。
  # Import tables spell names their own way (VCRUNTIME140.dll), so compare lower-cased; case patterns need no
  # extended_glob, which this script does not set.
  # import 表的拼法各自不同（VCRUNTIME140.dll），所以轉小寫比對；case 樣式不需要本腳本沒有開啟的 extended_glob。
  typeset -a swift_dlls=()
  vc=0
  for dep in ${(k)seen}; do
    case ${dep:l} in
      swift*.dll|foundation*.dll|_foundation*.dll|dispatch.dll|blocksruntime.dll) swift_dlls+=($dep) ;;
      vcruntime140.dll) vc=1 ;;
    esac
  done
  (( ${#swift_dlls} == 0 )) || die "lzfse.exe still imports Swift runtime DLLs (${swift_dlls[*]}); -static-stdlib did not take" \
                                   "lzfse.exe 仍匯入 Swift runtime DLL（${swift_dlls[*]}）；-static-stdlib 沒有生效"
  (( vc )) || die "the PE imports of lzfse.exe never reach vcruntime140.dll in $rt" \
                  "lzfse.exe 的 PE import 一路下來都沒有用到 $rt 裡的 vcruntime140.dll"
  print -r -- "bundled VC++ runtime DLLs / 已收錄 VC++ runtime DLL：${(ok)seen}"
fi

# ---------------------------------------------------------------------
# swift_tar, the full build (with LZFSE), rides along in swift_tar/ (the user's decision, 2026-12-09). It comes as
# the archive swift_tar's `release.zsh --full` made for THIS platform, taken whole: its licences, and on Windows its
# Swift runtime DLLs, stay beside its binary, apart from lzfse's own files, so nothing collides and lzfse.exe's
# static-runtime check above still sees only lzfse's DLLs.
# swift_tar 的完整版（含 LZFSE）放在 swift_tar/ 一起出貨（使用者 2026-12-09 的決定）。來源是 swift_tar 的
# `release.zsh --full` 為**本平台**打出的封存，整份帶入：它的授權檔、以及 Windows 上它的 Swift runtime DLL，都留在它
# 的執行檔旁，與 lzfse 自己的檔案分開，因此不會撞名，上面對 lzfse.exe 的靜態 runtime 檢查也仍只看到 lzfse 的 DLL。
# ---------------------------------------------------------------------
st_archive=${SWIFT_TAR_FULL:-}
[[ -n $st_archive ]] || die "set SWIFT_TAR_FULL to swift_tar-<V>-$plat-full.tar.zst (swift_tar's release.zsh --full)" \
                           "請把 SWIFT_TAR_FULL 設為 swift_tar-<版本>-$plat-full.tar.zst（swift_tar 的 release.zsh --full）"
[[ -f $st_archive && -f $st_archive.sha256 ]] || die "$st_archive or its .sha256 is missing / 缺少 $st_archive 或其 .sha256"
[[ ${st_archive:t} == swift_tar-*-$plat-full.tar.zst ]] || die "${st_archive:t} is not a full swift_tar for $plat" \
                                                                "${st_archive:t} 不是 $plat 的完整版 swift_tar"
st_sum=$(<$st_archive.sha256)
[[ $(sha256_of "$st_archive") == ${st_sum%% *} ]] || die "${st_archive:t}: .sha256 disagrees / ${st_archive:t}：.sha256 不符"
st_x=$B/swift_tar
rm -rf -- "$st_x"; mkdir -p -- "$st_x"
zstd -dqc -- "$st_archive" > "$st_x/.st.tar"
tar -xf "$st_x/.st.tar" -C "$st_x"
rm -f -- "$st_x/.st.tar"
st_top=( $st_x/*(N) )
(( ${#st_top} == 1 )) && [[ -f ${st_top[1]}/swift_tar$exe ]] || die "${st_archive:t} does not hold one directory with swift_tar$exe" \
                                                                     "${st_archive:t} 裡不是一個含 swift_tar$exe 的目錄"
cp -R -- "${st_top[1]}" "$stage/swift_tar"
print -r -- "bundled / 已收錄：swift_tar/ from ${st_archive:t}"

# ---------------------------------------------------------------------
# Verify the STRIPPED copy, from inside the stage: it reports what release/ reports and round-trips data with
# both engines, so a strip that broke it fails here rather than on a user's machine. On Windows it runs with only
# the system directories on PATH, so every DLL it loads must come from the stage itself.
# 驗證 **strip 後**的副本，從暫存區裡執行：它回報的與 release/ 相同，且兩種引擎都能完成往返，所以 strip 若弄壞了
# 它，會在這裡失敗而不是在使用者的機器上。Windows 上以只含系統目錄的 PATH 執行，它載入的每個 DLL 都必須來自暫存區。
# ---------------------------------------------------------------------
run_path=$PATH
[[ $os == windows ]] && run_path=/c/Windows/System32:/c/Windows
got=$(cd -- "$stage" && PATH=$run_path "./lzfse$exe" -version | tr -d '\r')
[[ $got == "$line" ]] || die "the stripped copy reports [$got], release/ reports [$line]" "strip 後的副本回報 [$got]，release/ 回報 [$line]"
probe=$B/probe
mkdir -p -- "$probe"
seq 1 200000 > "$probe/in.txt"
for algo in other3 bvx3; do
  ( cd -- "$probe" && PATH=$run_path "../../../$staged" -encode -algo $algo -i in.txt -o in.$algo.lzfse \
                   && PATH=$run_path "../../../$staged" -decode -algo $algo -i in.$algo.lzfse -o out.$algo.txt ) \
    || die "the stripped copy failed to encode/decode with $algo" "strip 後的副本無法以 $algo 壓縮／解壓縮"
  cmp -s "$probe/in.txt" "$probe/out.$algo.txt" || die "$algo round trip differs from the input" "$algo 往返結果與輸入不同"
done
print -r -- "verified the stripped copy: -version, other3 and bvx3 round trips / 已驗證 strip 後的副本：-version、other3 與 bvx3 往返"
# The bundled swift_tar is checked by verify_archive.zsh below, on the extracted archive.
# 隨附的 swift_tar 由下方的 verify_archive.zsh 在解開後的封存上檢查。

# ---------------------------------------------------------------------
# Pack, then extract and compare. macOS's bsdtar stores xattrs/ACLs/flags as pax headers by default, which other
# tars report as unknown keywords, so those are turned off there.
# 打包，再解開比對。macOS 的 bsdtar 預設把 xattr／ACL／flags 存成 pax 標頭，別的 tar 會報不認得的關鍵字，所以在
# 那裡關掉。
# ---------------------------------------------------------------------
typeset -a tar_opts=()
[[ $os == macos ]] && tar_opts=(--no-mac-metadata --no-xattrs --no-acls --no-fflags)
PACKED=$archive
( cd -- "$out" && COPYFILE_DISABLE=1 tar "${tar_opts[@]}" -cf - "$stem" | zstd -19 -q -o "$stem.tar.zst" )
check=$B/extract
mkdir -p -- "$check"
zstd -dqc -- "$archive" > "$check/.verify.tar"
tar -xf "$check/.verify.tar" -C "$check"
rm -f -- "$check/.verify.tar"
top=( $check/*(N) )
(( ${#top} == 1 )) && [[ ${top[1]:t} == $stem ]] || die "the archive does not hold exactly one directory $stem" "封存裡不是恰好一個 $stem 目錄"
cmp -s "$check/$stem/lzfse$exe" "$staged" || die "the extracted binary differs from the verified one" "解開後的執行檔與驗證過的不同"
rm -rf -- "$stage"
print -r -- "$(sha256_of "$archive")  $stem.tar.zst" > "$archive.sha256"

# Run the EXTRACTED copy as a user would get it, as csv2's release.zsh does: the checks above ran the staged copy,
# and cmp only showed the extracted exe matches it, not that the archive holds the DLLs it needs. The CI job
# `verify` runs the same script again on a runner without Swift.
# 以使用者會拿到的樣子執行**解開後**的副本，與 csv2 的 release.zsh 相同：上面的檢查跑的是暫存區的副本，cmp 只證明
# 解開後的 exe 與它相同，沒有證明封存裡有它需要的 DLL。CI 的 `verify` job 會在沒有 Swift 的 runner 上再跑一次同一支腳本。
zsh "${0:A:h}/verify_archive.zsh" "$archive" "$plat" || die "verify_archive.zsh refused $archive" "verify_archive.zsh 拒絕了 $archive"

print -r -- "$archive"
cat -- "$archive.sha256"
print -r -- "$line"
