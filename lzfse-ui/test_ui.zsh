#!/usr/bin/env zsh
# test_ui.zsh <UI executable> <lzfse CLI> [log dir] | --help -- drive the UI with lzfse-ui/actions and check the files it writes.
# test_ui.zsh <UI 執行檔> <lzfse CLI> [日誌目錄] | --help —— 以 lzfse-ui/actions 操作 UI，並檢查它寫出的檔案。
#   zsh test_ui.zsh .cross-build-test/.build/release/LZFSE_UI ../release/lzfse
#   zsh test_ui.zsh .win-build-test/dist/LZFSE_UI_Win/LZFSE_UI_Win.exe .win-build-test/lzfse.exe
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
# What is checked is the file on disk, not the replay: "replayed" only says the input was sent. Each output is decoded
# by the CLI, or compared byte for byte, so a button that did nothing fails here.
# 檢查的是磁碟上的檔案，不是重放：「replayed」只表示輸入已送出。每個輸出都由 CLI 解開或逐位元組比對，所以沒有反應的
# 按鈕會在這裡失敗。
set -uo pipefail

script_path="${0:A}"
if [[ ${1:-} == --help || ${1:-} == -h ]]; then
  sed -n '2,19p' "$script_path" | sed 's/^# \{0,1\}//'
  exit 0
fi
(( $# == 2 || $# == 3 )) || { printf 'usage: %s <UI executable> <lzfse CLI> [log dir]  (--help)\n' "${script_path:t}" >&2; exit 2 }
ui=${1:A} cli=${2:A}
for f in "$ui" "$cli"; do [[ -x $f ]] || { printf 'not an executable: %s / 不是執行檔\n' "$f" >&2; exit 2 }; done
actions=${script_path:h}/actions
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
logs=${3:-$work/logs}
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

# decodes_to <name> <archive> <expected>: the CLI decodes the UI's archive to the original.
# decodes_to <名稱> <封存> <原檔>：CLI 解開 UI 的封存後與原檔相同。
decodes_to() {
  if [[ ! -s $2 ]]; then bad "$1: no output file / 沒有輸出檔"; return; fi
  "$cli" -decode -i "$(native "$2")" -o "$(native "$2.out")" </dev/null
  if cmp -s "$2.out" "$3"; then ok "$1"; else bad "$1: decodes to something else / 解開後內容不同"; fi
}

replay compress-other3 compress-other3.actions --input "$(native "$work/in.txt")" --output "$(native "$work/a.txt.lzfse")"
decodes_to "compress a file (other3) / 壓縮單檔（other3）" "$work/a.txt.lzfse" "$work/in.txt"

replay compress-bvx3 compress-bvx3-optimal.actions --input "$(native "$work/in.txt")" --output "$(native "$work/b.txt.lzfse")"
decodes_to "compress a file (bvx3 -optimal) / 壓縮單檔（bvx3 -optimal）" "$work/b.txt.lzfse" "$work/in.txt"
# The same bytes the CLI writes with those options: both the algorithm and the toggle reached the encoder.
# 與 CLI 以相同選項寫出的位元組一致：演算法與開關都確實傳到編碼器。
"$cli" -encode -algo bvx3 -optimal -i "$(native "$work/in.txt")" -o "$(native "$work/cli.lzfse")" </dev/null
if cmp -s "$work/cli.lzfse" "$work/b.txt.lzfse"; then ok "bvx3 -optimal equals the CLI's output / 與 CLI 輸出相同"
else bad "bvx3 -optimal differs from the CLI's output / 與 CLI 輸出不同"; fi

if [[ -s $work/a.txt.lzfse ]]; then
  replay decompress-file decompress.actions --decompress --input "$(native "$work/a.txt.lzfse")" --output "$(native "$work/outfile")"
  if cmp -s "$work/outfile/a.txt" "$work/in.txt"; then ok "decompress a file / 解壓縮單檔"
  else bad "decompress a file: no a.txt equal to the input / 沒有與輸入相同的 a.txt"; fi
fi

replay compress-folder compress-other3.actions --input "$(native "$work/folder")" --output "$(native "$work/folder.lzfse")"
if [[ -s $work/folder.lzfse ]]; then
  replay decompress-folder decompress.actions --decompress --input "$(native "$work/folder.lzfse")" --output "$(native "$work/outdir")"
  if diff -r "$work/folder" "$work/outdir/folder"; then ok "compress and extract a folder / 壓縮並解開資料夾"
  else bad "the extracted folder differs / 解開的資料夾不同"; fi
else bad "compress a folder: no output file / 壓縮資料夾：沒有輸出檔"; fi

mkdir -p "$work/none"
replay switch-mode switch-mode.actions --input "$(native "$work/a.txt.lzfse")" --output "$(native "$work/none/x")"
left=( "$work/none"/*(N) )
if (( ${#left} == 0 )); then ok "switching the mode clears the output / 切換模式會清除輸出路徑"
else bad "switching the mode wrote ${left[*]} / 切換模式後寫出了檔案"; fi

printf 'PASS: %d  FAIL: %d\n' $pass $fail
(( fail == 0 ))
