#!/usr/bin/env zsh
# test_ui.zsh <UI executable> <swift_tar> <lzfse CLI> [log dir] | --help -- drive the UI with lzfse-ui/actions and check the files it writes.
# test_ui.zsh <UI 執行檔> <swift_tar> <lzfse CLI> [日誌目錄] | --help —— 以 lzfse-ui/actions 操作 UI，並檢查它寫出的檔案。
#   zsh test_ui.zsh .cross-build-test/.build/release/LZFSE_UI ../swift_tar/release/swift_tar ../release/lzfse
#   zsh test_ui.zsh .win-build-test/dist/LZFSE_UI_Win/LZFSE_UI_Win.exe swift_tar.exe .win-build-test/lzfse.exe
# swift_tar must be built WITH LZFSE. The app runs it (passed in $LZFSE_UI_SWIFT_TAR), and this script uses it to open
# what the app wrote. The lzfse CLI only makes the older UI's single-file .lzfse, which the app must still open.
# swift_tar 必須含 LZFSE。app 執行它（經由 $LZFSE_UI_SWIFT_TAR 傳入），本腳本也用它打開 app 寫出的東西。lzfse CLI 只用來
# 做出舊版 UI 的單檔 .lzfse，app 仍須能打開它。
#   LZFSE_UI_SHOTS=1 zsh test_ui.zsh ...   also photograph the WHOLE SCREEN after each replay into the log dir (CI only:
#                                          on a desk it captures whatever else is open)
#                                          每次重放後另把**整個螢幕**拍進日誌目錄（僅供 CI：在一般桌面上會拍到其他視窗）
#   zsh test_ui.zsh --help
# The UI must be a test build (SCUI_DEBUG=1: build-cross.zsh --test, build-win.zsh --test); a release build has no
# -actionfile. It needs a screen nobody is using: the clicks are real, and on Windows and Linux they go to whatever
# window is in front. Linux CI runs it under xvfb-run with openbox.
# UI 必須是測試建置（SCUI_DEBUG=1：build-cross.zsh --test、build-win.zsh --test）；出貨建置沒有 -actionfile。需要一個
# 沒有人在用的螢幕：點擊是真的，Windows 與 Linux 上會送到最前面的視窗。Linux CI 在 xvfb-run 與 openbox 下執行。
#
# What is checked is the file on disk, not the replay: "replayed" only says the input was sent. Each output is opened
# by swift_tar, or compared byte for byte, so a button that did nothing fails here.
# 檢查的是磁碟上的檔案，不是重放：「replayed」只表示輸入已送出。每個輸出都由 swift_tar 打開或逐位元組比對，所以沒有
# 反應的按鈕會在這裡失敗。
set -uo pipefail

script_path="${0:A}"
if [[ ${1:-} == --help || ${1:-} == -h ]]; then
  sed -n '2,23p' "$script_path" | sed 's/^# \{0,1\}//'
  exit 0
fi
(( $# == 3 || $# == 4 )) || { printf 'usage: %s <UI executable> <swift_tar> <lzfse CLI> [log dir]  (--help)\n' "${script_path:t}" >&2; exit 2 }
ui=${1:A} st=${2:A} cli=${3:A}
for f in "$ui" "$st" "$cli"; do [[ -x $f ]] || { printf 'not an executable: %s / 不是執行檔\n' "$f" >&2; exit 2 }; done
actions=${script_path:h}/actions
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
logs=${4:-$work/logs}
mkdir -p "$logs"
logs=${logs:A}

# Native Windows programs get Windows paths. / 原生 Windows 程式使用 Windows 路徑。
case $(uname -s) in
  MINGW*|MSYS*|CYGWIN*) native() { cygpath -m "$1" } ;;
  *) native() { printf '%s' "$1" } ;;
esac

seq 1 60000 > "$work/in.txt"
cp "${script_path:h:h}/lzfse-cli.swift" "$work/"
cat "$work/lzfse-cli.swift" >> "$work/in.txt"
mkdir -p "$work/folder/sub"
cp "$work/in.txt" "$work/folder/"
cp "$work/lzfse-cli.swift" "$work/folder/sub/"

pass=0 fail=0
ok()  { printf 'PASS: %s\n' "$1"; (( ++pass )) }
bad() { printf 'FAIL: %s\n' "$1"; (( ++fail )) }

# shot <name>: the screen as it is now, into $logs/<name>.png. A failed capture is a failed check: a CI run that
# silently stopped taking pictures would look the same as one that takes them.
# shot <名稱>：把目前的螢幕存成 $logs/<名稱>.png。拍攝失敗算測試失敗：默默不再拍照的 CI 看起來與有拍的一樣。
shot() {
  local png=$logs/$1.png
  case $(uname -s) in
    Darwin) screencapture -x "$png" ;;
    Linux)  import -window root "$png" ;;
    *)      ffmpeg -hide_banner -loglevel error -y -f gdigrab -i desktop -frames:v 1 "$(native "$png")" </dev/null ;;
  esac
  [[ -s $png ]] || bad "$1: no screenshot / 沒有拍到螢幕"
}

# replay <name> <action file> <app arguments...>: start the app, wait for its replay to end, leave it 60 s at most.
# replay <名稱> <動作檔> <app 引數…>：啟動 app、等它重放結束，最多等 60 秒。
replay() {
  local name=$1 file=$2 pid i
  shift 2
  "$ui" "$@" -actionfile "$(native "$actions/$file")" </dev/null > "$logs/$name.log" 2>&1 &
  pid=$!
  for i in {1..60}; do
    grep -aqE -- '-actionfile: (replayed|failed)' "$logs/$name.log" && break
    kill -0 $pid 2>/dev/null || break   # the app is gone; the line below reports it / app 已結束，由下面回報
    sleep 1
  done
  [[ ${LZFSE_UI_SHOTS:-0} != 1 ]] || shot "$name"
  if kill -0 $pid 2>/dev/null; then   # "no such process" is an answer here / 「沒有這個行程」在此是答案
    kill $pid
  else
    bad "$name: the app exited during the test / app 在測試途中結束"
  fi
  wait $pid
  if grep -aqE -- '-actionfile: replayed' "$logs/$name.log"; then return 0; fi
  bad "$name: the replay did not finish / 重放沒有完成"
  tail -n 20 "$logs/$name.log"
  return 1
}

# The app finds swift_tar through this; a release build finds the copy beside it instead.
# app 經由它找到 swift_tar；release 建置則用自己旁邊那一份。
export LZFSE_UI_SWIFT_TAR="$(native "$st")"

# opens_to <name> <archive> <codec> <member>: swift_tar identifies the UI's archive as <codec> → tar, and extracting
# it gives <member> equal to the original (a file is compared byte for byte, a folder with diff -r).
# opens_to <名稱> <封存> <codec> <成員>：swift_tar 判定 UI 的封存為 <codec> → tar，解開後 <成員> 與原物相同（檔案逐位元組
# 比對，資料夾用 diff -r）。
opens_to() {
  local name=$1 archive=$2 codec=$3 member=$4 out=$2.x chain
  if [[ ! -s $archive ]]; then bad "$name: no output file / 沒有輸出檔"; return; fi
  chain=$("$st" --identify -f "$(native "$archive")" </dev/null)
  [[ $chain == *": $codec → tar" ]] || { bad "$name: swift_tar sees [$chain], not $codec → tar / swift_tar 判定為 [$chain]"; return; }
  mkdir -p "$out"
  "$st" -x -f "$(native "$archive")" -C "$(native "$out")" </dev/null || { bad "$name: swift_tar -x failed / swift_tar -x 失敗"; return; }
  if diff -r "$work/$member" "$out/$member" >/dev/null; then ok "$name"; else bad "$name: opens to something else / 解開後內容不同"; fi
}

# same_bytes <name> <UI archive> <swift_tar flag>: the UI's archive of in.txt is byte for byte what swift_tar -c <flag>
# writes. swift_tar --identify says "lzfse → tar" for other3 and bvx3 alike, so this is what shows the algorithm and
# its toggle reached swift_tar.
# same_bytes <名稱> <UI 封存> <swift_tar 旗標>：UI 對 in.txt 寫出的封存與 swift_tar -c <旗標> 寫出的逐位元組相同。
# swift_tar --identify 對 other3 與 bvx3 都回報「lzfse → tar」，所以要靠這一項證明演算法與開關確實傳到 swift_tar。
same_bytes() {
  local name=$1 archive=$2 flag=$3 ref=$2.ref
  [[ -s $archive ]] || { bad "$name: no output file / 沒有輸出檔"; return; }
  "$st" -c "$flag" -f "$(native "$ref")" -C "$(native "$work")" in.txt </dev/null || { bad "$name: swift_tar -c $flag failed / 失敗"; return; }
  if cmp -s "$ref" "$archive"; then ok "$name"; else bad "$name: differs from swift_tar -c $flag / 與 swift_tar 輸出不同"; fi
}

replay compress-other3 compress-other3.actions --input "$(native "$work/in.txt")" --output "$(native "$work/a.tar.lzfse")"
opens_to "compress a file (other3) / 壓縮單檔（other3）" "$work/a.tar.lzfse" lzfse in.txt
same_bytes "other3 equals swift_tar --other3-fast / 與 swift_tar 輸出相同" "$work/a.tar.lzfse" --other3-fast

replay compress-other3-optimal compress-other3-optimal.actions --input "$(native "$work/in.txt")" --output "$(native "$work/e.tar.lzfse")"
opens_to "compress a file (other3 + Optimal3) / 壓縮單檔（other3 + Optimal3）" "$work/e.tar.lzfse" lzfse in.txt
same_bytes "other3 + Optimal3 equals swift_tar --other3-optimal / 與 swift_tar 輸出相同" "$work/e.tar.lzfse" --other3-optimal

replay compress-bvx3 compress-bvx3-optimal.actions --input "$(native "$work/in.txt")" --output "$(native "$work/b.tar.bvx3")"
opens_to "compress a file (bvx3 -optimal) / 壓縮單檔（bvx3 -optimal）" "$work/b.tar.bvx3" lzfse in.txt
# The same bytes swift_tar writes with those options: both the algorithm and the toggle reached it.
# 與 swift_tar 以相同選項寫出的位元組一致：演算法與開關都確實傳到它那裡。
"$st" -c --bvx3-optimal -f "$(native "$work/st.tar.bvx3")" -C "$(native "$work")" in.txt </dev/null
if cmp -s "$work/st.tar.bvx3" "$work/b.tar.bvx3"; then ok "bvx3 -optimal equals swift_tar's output / 與 swift_tar 輸出相同"
else bad "bvx3 -optimal differs from swift_tar's output / 與 swift_tar 輸出不同"; fi

replay compress-bvx3-fast compress-bvx3.actions --input "$(native "$work/in.txt")" --output "$(native "$work/f.tar.bvx3")"
opens_to "compress a file (bvx3) / 壓縮單檔（bvx3）" "$work/f.tar.bvx3" lzfse in.txt
same_bytes "bvx3 equals swift_tar --bvx3-fast / 與 swift_tar 輸出相同" "$work/f.tar.bvx3" --bvx3-fast

replay compress-zstd compress-zstd.actions --input "$(native "$work/in.txt")" --output "$(native "$work/c.tar.zst")"
opens_to "compress a file (zstd) / 壓縮單檔（zstd）" "$work/c.tar.zst" zstd in.txt

if [[ -s $work/a.tar.lzfse ]]; then
  replay decompress-file decompress.actions --decompress --input "$(native "$work/a.tar.lzfse")" --output "$(native "$work/outfile")"
  if cmp -s "$work/outfile/in.txt" "$work/in.txt"; then ok "decompress a file / 解壓縮單檔"
  else bad "decompress a file: no in.txt equal to the input / 沒有與輸入相同的 in.txt"; fi
fi
# Every other archive the app wrote above, opened by the app itself: what it detects must reach swift_tar -x too.
# 上面 app 寫出的其餘每一份封存，再由 app 自己打開：它的判定也要讓 swift_tar -x 接手。
#   b.tar.bvx3 bvx3 -optimal, c.tar.zst zstd, e.tar.lzfse other3 + Optimal3, f.tar.bvx3 bvx3
for src in b.tar.bvx3 c.tar.zst e.tar.lzfse f.tar.bvx3; do
  tag=${src%%.*}
  [[ -s $work/$src ]] || { bad "decompress $src: no such archive / 沒有 $src"; continue; }
  replay decompress-$tag decompress.actions --decompress --input "$(native "$work/$src")" --output "$(native "$work/out$tag")"
  if cmp -s "$work/out$tag/in.txt" "$work/in.txt"; then ok "decompress $src / 解壓縮 $src"
  else bad "decompress $src: no in.txt equal to the input / 沒有與輸入相同的 in.txt"; fi
done

# An older UI's single-file .lzfse is a bare LZFSE stream, no tar: the app must write it out as one file (--cat).
# 舊版 UI 的單檔 .lzfse 是沒有 tar 的 LZFSE 串流：app 必須把它寫成一個檔案（--cat）。
"$cli" -encode -algo other3 -i "$(native "$work/in.txt")" -o "$(native "$work/old.txt.lzfse")" </dev/null
replay decompress-legacy decompress.actions --decompress --input "$(native "$work/old.txt.lzfse")" --output "$(native "$work/outlegacy")"
if cmp -s "$work/outlegacy/old.txt" "$work/in.txt"; then ok "decompress an older UI's .lzfse / 解壓縮舊版 UI 的 .lzfse"
else bad "decompress an older UI's .lzfse: no old.txt equal to the input / 沒有與輸入相同的 old.txt"; fi

replay compress-folder compress-other3.actions --input "$(native "$work/folder")" --output "$(native "$work/folder.tar.lzfse")"
if [[ -s $work/folder.tar.lzfse ]]; then
  replay decompress-folder decompress.actions --decompress --input "$(native "$work/folder.tar.lzfse")" --output "$(native "$work/outdir")"
  if diff -r "$work/folder" "$work/outdir/folder"; then ok "compress and extract a folder / 壓縮並解開資料夾"
  else bad "the extracted folder differs / 解開的資料夾不同"; fi
else bad "compress a folder: no output file / 壓縮資料夾：沒有輸出檔"; fi

mkdir -p "$work/none"
replay switch-mode switch-mode.actions --input "$(native "$work/a.tar.lzfse")" --output "$(native "$work/none/x")"
left=( "$work/none"/*(N) )
if (( ${#left} == 0 )); then ok "switching the mode clears the output / 切換模式會清除輸出路徑"
else bad "switching the mode wrote ${left[*]} / 切換模式後寫出了檔案"; fi

printf 'PASS: %d  FAIL: %d\n' $pass $fail
(( fail == 0 ))
