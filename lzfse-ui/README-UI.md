# LZFSE UI

## The released app / 隨 release 出貨的 app

The `lzfse-ui-*` packages in a release are **not** the app this page describes below. They are the SwiftCrossUI
app, one source (`lzfse-ui-win.swift`) built by `build-cross.zsh` on macOS and Linux and by `build-win.zsh` on
Windows. From 0.2.3 that app holds no codec: every compression and decompression runs the **full swift_tar**
(built with LZFSE) shipped beside its executable (`LZFSE_UI.app/Contents/MacOS/swift_tar`, `swift_tar` in the Linux
package, `swift_tar.exe` in the Windows zip).

release 裡的 `lzfse-ui-*` 套件**不是**本頁下方描述的 app，而是 SwiftCrossUI app：同一份原始碼（`lzfse-ui-win.swift`），
macOS 與 Linux 由 `build-cross.zsh`、Windows 由 `build-win.zsh` 建置。自 0.2.3 起它不含 codec，所有壓縮與解壓縮都交給
放在執行檔旁邊的 **swift_tar 完整版**（含 LZFSE）執行。

| Format / 格式 | Output / 輸出 | swift_tar command / 指令 | Who can open it / 誰能打開 |
| --- | --- | --- | --- |
| Other3 | `.tar.lzfse` | `swift_tar -c --other3-fast` (Optimal3: `--other3-optimal`) | `lzfse -decode -algo other3` then any tar (checked by `verify_archive.zsh`) / `lzfse` 解壓後任何 tar（`verify_archive.zsh` 有檢查） |
| BVX3 | `.tar.bvx3` | `swift_tar -c --bvx3-fast` (Optimal Parsing: `--bvx3-optimal`) | only this app and the full swift_tar / 僅本 app 與 swift_tar 完整版 |
| Zstandard | `.tar.zst` | `swift_tar -c --zstd` | any zstd plus tar / 任何 zstd 加 tar |

- A file and a folder are compressed the same way: `swift_tar -c <flag> -n <n> -f <output> -C <parent> <name>`.
  檔案與資料夾相同：在上層目錄裡以名稱打包。
- Decompressing asks `swift_tar --identify` first. A tar is extracted with `swift_tar -x -f <input> -C <folder>`;
  anything else (an older UI's single-file `.lzfse`) is written as one file with `swift_tar --cat`.
  解壓縮先問 `swift_tar --identify`：是 tar 就 `-x` 解開，不是（舊版 UI 的單檔 `.lzfse`）就以 `--cat` 寫成一個檔案。
- The Apple algorithm and Lazy2 are not offered: swift_tar has no such flags. The app needs no system `tar`.
  不提供 Apple 演算法與 Lazy2（swift_tar 沒有對應旗標）。app 不需要系統的 `tar`。
- CI (`.github/workflows/ui.yml`) drives a test build of it with the action files in `actions/` on macOS, Linux
  and Windows (x86_64 and arm64), and opens every file it writes with swift_tar (`test_ui.zsh`). Every flag in the
  table is pressed: each Other3 and BVX3 output must equal `swift_tar -c <flag>` byte for byte, and the app then
  decompresses each archive it wrote, plus an older UI's single-file `.lzfse` and a folder.
  CI 以 `actions/` 的動作檔在 macOS、Linux、Windows（x86_64 與 arm64）操作它的測試建置，並以 swift_tar 打開它寫出的每個檔案。
  表中每個旗標都會按到：Other3 與 BVX3 的每份輸出都必須與 `swift_tar -c <旗標>` 逐位元組相同，之後 app 再解壓縮自己寫出的
  每一份封存，以及舊版 UI 的單檔 `.lzfse` 與一個資料夾。

Windows runtime requirements: `README-UI-Win.md`. Building it: `BUILD-INSTRUCTIONS.md`.
Windows 執行需求見 `README-UI-Win.md`，建置見 `BUILD-INSTRUCTIONS.md`。

---

## The macOS SwiftUI app (development build, not released) / macOS SwiftUI app（開發用，不隨 release 出貨）

Everything below describes `lzfse-ui.swift`, built by `build-ui.zsh`. It still compiles `lzfse-cli.swift` in and
keeps the Apple algorithm and Lazy2; it does not use swift_tar.
以下描述 `lzfse-ui.swift`（`build-ui.zsh` 建置）。它仍把 `lzfse-cli.swift` 編入，保留 Apple 演算法與 Lazy2，不使用 swift_tar。

A macOS SwiftUI app providing a graphical interface for the LZFSE compression engine.  
Mirrors the behaviour of `lzfseX` and `extract()` from `lz4bench.zsh` (both
functions used to live in `zshrc.zsh` and were moved to the project-root
`lz4bench.zsh`).

The compression engine itself is the project-root `lzfse-cli.swift`; the UI is a
front end over it, not a reimplementation. A Windows counterpart built on
SwiftCrossUI lives in `lzfse-ui-win.swift` — see `README-UI-Win.md`.

---

## Features

| Feature | Description |
|---------|-------------|
| **Compress files** | Single file → `.lzfse` with Apple / Other3 / BVX3 algorithm |
| **Compress folders** | Entire directory → `<folder>.lzfse` via `tar \| lzfse`; equivalent command still shows selected algorithm flags |
| **Decompress archives** | `.lzfse`, `.lzfse.apple`, `.lzfse.other3`, `.lzfse.other3.optimal3`, `.lzfse.bvx3*` suffixes are treated as lzfseX archives and extracted via `lzfse \| tar -xf -` |
| **Decompress files** | Use a non-lzfseX suffix only when you need direct single-file decode |
| **Auto-detect mode** | File suffix determines whether tar pipeline is used — no manual toggle |
| **Algorithm selection** | Apple / Other3 / BVX3 (+ Optimal3 for Other3, Lazy2 / Optimal for BVX3) |
| **Parallel tasks** | Configurable 1–`processorCount × 10` (default 8) |
| **Status panel** | Always visible beside controls; shows sizes, ratio, peak RSS, elapsed time |
| **Equivalent command** | Shows the exact `lzfse` CLI invocation for the current settings, with a Copy button |
| **Native file pickers** | `NSOpenPanel` / `NSSavePanel`; no content-type filter, so compound suffixes are selectable |
| **Auto-suggested paths** | Output path proposed from the input path and current options |
| **Bilingual UI** | English + Traditional Chinese throughout |

**Requirements**: macOS 13.0+, Apple Silicon (arm64). The build script targets
`arm64-apple-macos13.0`.

---

## Build

See **`BUILD-INSTRUCTIONS.md`** — it is the single source for build procedures
(build script, manual `swiftc`, and Xcode project setup), plus build-error
troubleshooting.

Shortest path:

```bash
cd lzfse-ui
./build-ui.zsh        # creates lzfse-ui/LZFSE_UI.app
open "LZFSE_UI.app"
```

For the Windows GUI, see `README-UI-Win.md` (`build-win.zsh` →
`LZFSE_UI_Win.exe`; requires the Windows App Runtime 2.7 including the DDLM package;
CORRECTED 2026-12-01, this said Windows App SDK 1.5; CORRECTED 2026-12-09, this said 2.6,
which CI never tested alone / 更正 2026-12-09：原本寫 2.6，CI 從未單獨測過）.

---

## Window Layout

```
┌──────────────────────────────────────────────────────────┐
│  LZFSE Compression Tool / 位元相容 LZFSE 壓縮工具         │
├────────────────────────────┬─────────────────────────────┤
│  Operation / 操作           │  Status / 狀態              │
│   [ Compress | Decompress ] │   ✓ Success! / 成功！        │
│                             │   Input size:  1.5 MB       │
│  Compression Algorithm      │   Output size: 456 KB       │
│   ○ Apple (Standard)        │   Compression ratio: 30.40% │
│   ● Other3 (Enhanced)       │   Peak RSS:  …              │
│   ○ BVX3 (Custom Format)    │   Time elapsed: … seconds   │
│   ☐ Optimal3   (Other3)     │   Output: /path/to/file     │
│   ☐ Lazy2      (BVX3)       │                             │
│   ☐ Optimal    (BVX3)       │                             │
│   Parallel Tasks (n): [ 8 ] │                             │
├────────────────────────────┴─────────────────────────────┤
│  Files / 檔案            [ Reset ]  [ Compress / 壓縮 ]   │
│   Input File:   <path>              [ Select File/Folder ]│
│   Output File:  <path>              [ Save As… ]          │
├──────────────────────────────────────────────────────────┤
│  Equivalent Command / 等效指令              [ Copy / 複製 ]│
│   /opt/homebrew/bin/lzfse -encode -algo other3 …          │
└──────────────────────────────────────────────────────────┘
```

The Reset and Compress/Decompress buttons sit in the Files header row rather
than in a separate footer, which keeps the required window height down. The
algorithm block (including the Optimal3 / Lazy2 / Optimal toggles) is disabled
while Operation is Decompress — the archive's own bitstream decides how it is
decoded. Parallel Tasks stays enabled for both operations.

See `UI-DESIGN.md` for the component-level architecture.

---

## Usage

### Compress a file

1. Operation → **Compress**
2. Choose algorithm (Other3 recommended for general use)
3. **Select File/Folder** → pick any file
4. Output path auto-suggested in same directory (e.g. `data.txt.lzfse`)
5. Optionally click **Save As…** to change output location
6. Click **Compress**
7. Read the status panel for input size, output size, ratio, peak RSS and elapsed time

### Compress a folder (lzfseX)

1. Operation → **Compress**
2. **Select File/Folder** → pick a **folder**
3. Output auto-named `<folder>.lzfse`
   - Algorithm and BVX3 parser flags change the command/bitstream, but the current UI output suffix remains `.lzfse`
4. Click **Compress**
   - Runs: `tar -cf - -C <parent> <folder> | lzfse encode`

### Decompress a lzfseX archive

1. Operation → **Decompress**
2. **Select .lzfse** → pick e.g. `mydata.lzfse` or `mydata.lzfse.bvx3`
   - Options panel shows: *"lzfseX archive detected"*
   - Output auto-suggested: same directory as archive
3. **Select Extract Dir** → choose where to extract
4. Click **Decompress**
   - Runs: `lzfse decode | tar -xf - -C <dir>`
   - Original folder structure restored

### Direct single-file decode

1. Operation → **Decompress**
2. Select an input whose suffix is not recognized by `isLzfseXArchive()`
3. **Select Folder** → choose output directory
4. Click **Decompress**
   - Decoded file placed inside chosen folder

Note: in the current implementation, `.lzfse` itself is included in the lzfseX
suffix list, so normal `.lzfse` selections route to `lzfse | tar -xf -`. Use the
CLI for direct decode of ordinary single-file `.lzfse` payloads if needed.

### Equivalent command

The bottom panel always shows the CLI invocation matching the current settings,
and **Copy / 複製** puts it on the clipboard. Four shapes are produced:

```bash
# file encode
lzfse -encode -algo other3 -i "<input>" -o "<output>" -n 8

# folder encode
tar -cf - -C "<parent>" "<folder>" \
  | lzfse -encode -algo other3 -si -o "<output>" -n 8

# lzfseX archive decode
lzfse -decode -i "<input>" -n 8 -so | tar -xf - -C "<extract dir>"

# direct single-file decode
lzfse -decode -i "<input>" -o "<output>" -n 8
```

The panel prints the full `/opt/homebrew/bin/lzfse` path. Use it to script a
run you first dialled in through the UI.

---

## Algorithms

| Algorithm | Current UI save suffix | Encode speed | Ratio | Decode compatibility | Use when |
|-----------|------------------------|--------------|-------|----------------------|----------|
| Apple | `.lzfse` | Fastest | Good | Apple Compression.framework for standard streams | Compatibility and speed matter most |
| Other3 | `.lzfse` | Medium | Better | Standard bvx2; Apple-compatible | General-purpose default |
| Other3 + Optimal3 | `.lzfse` | Slow | Better than Other3 | Standard bvx2; Apple-compatible; parser flag only affects encode | Best standard-format ratio |
| BVX3 | `.lzfse` | Slow | Best | This tool only | Maximum compression, private format acceptable |
| BVX3 + Lazy2 | `.lzfse` | Slower | Better than BVX3 | This tool only; parser flag only affects encode | Size matters more than time |
| BVX3 + Optimal | `.lzfse` | Slowest | Maximum | This tool only; parser flag only affects encode | Absolute smallest output |

CORRECTED 2026-12-01: the BVX3 rows' "Best", "Maximum" and "Absolute smallest output" are not always true. On the test
file of `test_ui.zsh` (CI run 46579561913), BVX3 + Optimal wrote 103.75 KB and Other3 95.79 KB.
更正 2026-12-01：BVX3 各列的「Best」「Maximum」「Absolute smallest output」不一定成立。`test_ui.zsh` 的測試檔
（CI run 46579561913）上，BVX3 + Optimal 寫出 103.75 KB，Other3 是 95.79 KB。

**Standard** output can be decompressed by Apple tools and by this app.
**BVX3** output is a private bitstream — only this tool (and `lzfse-cli.swift`)
can read it. Do not use BVX3 for files you intend to hand to someone else
unless they have this tool.

The parser flags (`Optimal3`, `Lazy2`, `Optimal`) change how the encoder
searches for matches. They affect encode time and ratio only; they are not
recorded as a separate format, and decoding never needs to know which was used.
Optimal overrides Lazy2 — enabling Optimal disables the Lazy2 toggle, and the
encode call passes `lazy2` only when Optimal is off.

---

## File Extensions (lzfseX convention)

| Suffix | Created by | Extracted by |
|--------|-----------|--------------|
| `.lzfse` | current UI default for file/folder encode | lzfseX tar extraction path in current UI suffix detection |
| `.lzfse.apple` | `lzfseX … apple` | `extract()` → tar pipeline |
| `.lzfse.other3` | `lzfseX … other3` | `extract()` → tar pipeline |
| `.lzfse.other3.optimal3` | `lzfseX -algo other3 -optimal3` | `extract()` → tar pipeline |
| `.lzfse.bvx3` | `lzfseX … bvx3` | `extract()` → tar pipeline |
| `.lzfse.bvx3.lazy2` | `lzfseX … lazy2` | `extract()` → tar pipeline |
| `.lzfse.bvx3.optimal` | `lzfseX … optimal` | `extract()` → tar pipeline |
| any other suffix | — | direct single-file decode path |

The UI uses the suffix — not the file contents — to decide whether to run the
tar extraction pipeline. On decode it also strips the recognized suffix to
propose an output name.

---

## Settings Reference

### Parallel Tasks (n)

- **Range**: `1...processorCount * 10`, clamped on every edit (`lzfse-ui.swift:410`)
- **Default**: 8
- **Effect**: controls in-flight chunk parallelism, and therefore both throughput and peak memory
- **Enabled** for both Compress and Decompress
- **Starting points**: small files 2–4; large files 8–16; limited RAM 2–4

The field accepts any number; values outside the range snap back to the nearest
bound rather than erroring. The upper bound is derived from
`ProcessInfo.processInfo.processorCount`, so it differs per machine — the label
next to the field shows the actual maximum.

### Optimal3 (Other3 only)

- **Shown**: only when Operation is Compress and Algorithm is Other3
- **Effect**: price-driven DP parsing, better ratio, slower encode
- **Output format**: standard Apple-compatible LZFSE — this is the reason to
  prefer it over BVX3 when the result has to stay portable
- **CLI equivalent**: `-algo other3 -optimal3`

### Lazy2 Mode (BVX3 only)

- **Shown**: only when Operation is Compress and Algorithm is BVX3
- **Effect**: deep hash-chain search — better compression, slower encode
- **Disabled** while Optimal is on
- **CLI equivalent**: `-algo bvx3 -lazy2`

### Optimal Parsing (BVX3 only)

- **Shown**: only when Operation is Compress and Algorithm is BVX3
- **Effect**: DP parsing for the best ratio this tool produces, slowest encode
- **Overrides Lazy2**
- **CLI equivalent**: `-algo bvx3 -optimal`

The app stores no preferences — every setting resets to its default on launch,
and uninstalling is just deleting `LZFSE_UI.app`.

---

## Performance Tips

- **Parallel Tasks**: default 8 is balanced. Increase for large files, decrease
  for low RAM (2–4). The UI clamps the value to `1...processorCount × 10`.
- **Optimal3**: available when encoding with Other3. It improves ratio while
  keeping the output in the standard Apple-compatible LZFSE format — usually a
  better trade than switching to BVX3.
- **Avoid compressing** already-compressed formats (JPEG, PNG, MP4, ZIP, zstd).
  The output is typically no smaller than the input, and the time is wasted.
- **Memory**: the status panel reports peak physical footprint for each
  operation. Actual memory depends on algorithm, parser mode, tar piping,
  decode fallback, and `n`. Measure with the value in the status panel rather
  than estimating.
- **Test with a small file first** when trying a new algorithm/flag combination,
  and verify the decompressed result before deleting any original.

Suggested starting configurations:

| Goal | Algorithm | Options | n |
|------|-----------|---------|---|
| Fastest encode | Apple | none | around CPU core count |
| Best standard-format ratio | Other3 | Optimal3 | 8–16 |
| Maximum compression | BVX3 | Optimal | 8–16 |
| Low memory | any | none | 2–4 |

---

## Typical Compression Ratios

Indicative only — ratio is output ÷ input, so lower is better. Actual results
depend on the data, the algorithm and the parser flags; the status panel
reports the real figure for each run.

| File type | Typical ratio | Example |
|-----------|---------------|---------|
| Text | 20–30% | 1 MB → ~250 KB |
| Log files | 10–20% | 1 MB → ~150 KB |
| Source code | 25–35% | 1 MB → ~300 KB |
| JSON / XML | 15–25% | 1 MB → ~200 KB |
| Executables | 40–60% | 1 MB → ~500 KB |
| Already compressed (ZIP, zstd) | 95–100% | little or no gain |
| Images (JPEG / PNG) | 98–100% | no benefit |
| Video | 98–100% | no benefit |

---

## Status Messages

The status panel is always visible beside the controls.

**While running**

```
Compressing... / 壓縮中...
Decompressing... / 解壓縮中...
```

**On success (compress)**

```
✓ Success! / 成功！

Input size / 輸入大小: …
Output size / 輸出大小: …
Compression ratio / 壓縮率: 30.40%
Peak RSS / 峰值記憶體: …
Time elapsed / 耗時: 1.23 seconds
Output / 輸出: /path/to/output
```

Decompression reports archive size instead of the input/output/ratio triple,
then the same peak RSS, elapsed time and output path. Peak RSS is sampled every
5 ms during the operation and reported as the increase over the pre-run
baseline, so it reflects this operation rather than total app memory.

**On failure**

```
Error / 錯誤: <message>
```

The message is the underlying error's description — commonly a decode failure
(corrupt or non-LZFSE input), a write failure (disk space or permissions), or a
missing input file.

---

## Troubleshooting

| Symptom | Solution |
|---------|----------|
| Can't select `.lzfse.apple` in file picker | Fixed — no content-type filter applied |
| Decode failed | Input may be corrupt or not LZFSE; verify the source, and confirm a BVX3 archive is being opened with this tool |
| Out of memory | Reduce Parallel Tasks, close other apps |
| Compression is very slow | Turn off Optimal / Optimal3 / Lazy2, or switch to Apple; reduce `n` |
| Can't find the output | The status panel prints the full output path on success |
| Compress button greyed out | Both input and output must be selected (`canProcess`) |
| Algorithm controls greyed out | Operation is set to Decompress — the archive determines its own decode path |
| App icon does not appear | Rebuild with `./build-ui.zsh`; verify `Contents/Resources/AppIcon.icns` exists |
| App won't open (unidentified developer) | Right-click → Open, or allow it in System Settings → Privacy & Security |
| App crashes on launch | Check both Swift files are in the build target; run from Xcode and read the console |

Build-time errors (`Cannot find type 'LZFSEv1'`, `expressions are not allowed at
the top level`, signing problems) are covered in `BUILD-INSTRUCTIONS.md`.

---

## Privacy

- All processing is local — the app performs no network I/O.
- No telemetry, no cloud, no update checks.
- It reads and writes only the paths you select through the pickers.
- No preferences or cache files are created.

---

## Known Limitations

- One file or folder at a time; there is no batch queue. Use the CLI in a shell
  loop for bulk work.
- No drag and drop; input is chosen through the pickers.
- No custom keyboard shortcuts are defined. Standard macOS window/app shortcuts
  such as `⌘W` and `⌘Q` still come from the system.
- All encodes save as `.lzfse` regardless of algorithm, so the suffix does not
  record which algorithm produced the file.
- Settings are not persisted between launches.

---

## Documentation Index

| Document | Purpose |
|----------|---------|
| `README-UI.md` | This file — features, usage, algorithms, settings, troubleshooting |
| `BUILD-INSTRUCTIONS.md` | Build procedures (script, manual `swiftc`, Xcode) and build errors |
| `UI-DESIGN.md` | UI architecture, components, workflows, design principles |
| `README-UI-Win.md` | Windows GUI (`lzfse-ui-win.swift` / `build-win.zsh`) and its runtime requirements |

Source files:

| File | Lines | Role |
|------|-------|------|
| `../lzfse-cli.swift` | 4246 | Compression engine and CLI; compiled into every build with its trailing `runCLI()` stripped |
| `lzfse-ui.swift` | 999 | macOS SwiftUI app |
| `lzfse-ui-win.swift` | 1136 | Windows SwiftCrossUI app |

---

## License

BSD-3-Clause (derived from Apple LZFSE reference implementation)
