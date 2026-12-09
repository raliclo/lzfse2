#!/usr/bin/env zsh
# swift_tar_full.zsh [--musl] | --help -- build THIS platform's full swift_tar (with LZFSE) at the commit this tree
# pins, and package it with swift_tar's own `release.zsh --full`.
# swift_tar_full.zsh [--musl] | --help —— 以本樹釘住的 commit，為**本平台**建置含 LZFSE 的完整版 swift_tar，並以
# swift_tar 自己的 `release.zsh --full` 打包。
#   zsh swift_tar_full.zsh            macOS, Windows (MSYS2 zsh)
#   zsh swift_tar_full.zsh --musl     Linux: the static musl build / Linux：靜態 musl 建置
# Output: release/swift_tar-full/swift_tar-<V>-<plat>-full.tar.zst (+ .sha256); its path is the last line printed.
# release.zsh takes it as SWIFT_TAR_FULL and ships it as swift_tar/; lzfse-ui bundles the binary inside it.
# 輸出：release/swift_tar-full/swift_tar-<版本>-<平台>-full.tar.zst（含 .sha256）；最後一行印出它的路徑。release.zsh
# 以 SWIFT_TAR_FULL 取用並以 swift_tar/ 出貨；lzfse-ui 收錄其中的執行檔。
#
# Why a fresh clone and not the swift_tar/ submodule: a build writes tracked files there (version-*.txt), which would
# make this tree dirty, and release.zsh refuses a dirty tree. The clone is at the gitlink `HEAD:swift_tar`, so
# which swift_tar ships is decided by a commit here, not by whatever the submodule happens to have checked out. Its
# lzfse2 submodule is swift_tar's own pin, the engine swift_tar was tested with. ssh URLs are fetched over https,
# since CI runners have no ssh key.
# 為何另行 clone 而不用 swift_tar/ 子模組：建置會改寫那裡受版控的檔案（version-*.txt），使本樹變髒，而 release.zsh
# 拒絕不乾淨的工作樹。clone 位於 gitlink `HEAD:swift_tar`，所以出貨哪一版 swift_tar 由本樹的 commit 決定，而不是由
# 子模組當下剛好 checkout 的東西決定。它的 lzfse2 子模組是 swift_tar 自己的釘選，也就是 swift_tar 測試過的引擎。ssh
# 網址改走 https，因為 CI runner 沒有 ssh 金鑰。
# Env: SWIFT_STATIC_SDK (Linux, as swift_tar's compile_tar-linux.zsh reads it).
# 環境變數：SWIFT_STATIC_SDK（Linux，供 swift_tar 的 compile_tar-linux.zsh 讀取）。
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
die() { print -ru2 -- "$1"; [[ -z ${2:-} ]] || print -ru2 -- "$2"; exit 1; }

HERE=${0:A:h}
cd -- "$HERE"
pin=$(git rev-parse HEAD:swift_tar) || die "this tree has no swift_tar gitlink / 本樹沒有 swift_tar 的 gitlink"
src=$HERE/release/swift_tar-src
out=$HERE/release/swift_tar-full

rm -rf -- "$src"
https=(-c 'url.https://github.com/.insteadOf=git@github.com:')
git "${https[@]}" clone -q --no-checkout https://github.com/raliclo/swift_tar.git "$src"
git -C "$src" checkout -q "$pin"
git -C "$src" "${https[@]}" submodule update --init libarchive zlib zstd lz4 xz lzfse2
print -r -- "swift_tar at / swift_tar 位於 $pin（lzfse2 $(git -C "$src/lzfse2" rev-parse --short HEAD)）"

cd -- "$src"
# No EXCLUDE_LZFSE: the full build is the point. Clear an inherited one rather than build the public one by accident.
# 不設 EXCLUDE_LZFSE：要的就是完整版。繼承來的設定要清掉，免得意外建成公開版。
unset EXCLUDE_LZFSE
case $(uname -s) in
  Darwin) (( ! musl )) || die "--musl is for Linux only / --musl 只適用於 Linux"
          zsh ./compile_tar.zsh ;;
  Linux)  (( musl )) || die "Linux ships musl only; use --musl / Linux 只出 musl 版；請加 --musl"
          zsh ./compile_tar-linux.zsh --musl ;;
  MINGW*|MSYS*|CYGWIN*)
          zsh ./build_zlib-win.zsh
          zsh ./build_zstd-win.zsh
          zsh ./compile_tar-win.zsh ;;
  *) die "unsupported OS: $(uname -s) / 不支援的作業系統：$(uname -s)" ;;
esac
zsh ./release.zsh --full

made=( dist/swift_tar-*-full.tar.zst(N) )
(( ${#made} == 1 )) || die "expected one dist/swift_tar-*-full.tar.zst, found ${#made} / 預期一份完整版封存，找到 ${#made} 份"
mkdir -p -- "$out"
rm -f -- "$out/${made[1]:t}" "$out/${made[1]:t}.sha256"
cp -- "${made[1]}" "${made[1]}.sha256" "$out/"
print -r -- "$out/${made[1]:t}"
