//  lzfse-ui-win.swift — SwiftCrossUI 圖形介面（Windows、macOS、Linux），用於 LZFSE 壓縮/解壓縮工具
//  lzfse-ui-win.swift — SwiftCrossUI GUI (Windows, macOS, Linux) for the LZFSE compression tool
//
//  檔名沿用 Windows 時期；2026-12-01 起同一份原始碼也由 build-cross.zsh 建成 macOS（AppKitBackend）與
//  Linux（GtkBackend）版，平台差異以 #if 分開。
//  The file name dates from when this was Windows only; since 2026-12-01 build-cross.zsh builds the same
//  source for macOS (AppKitBackend) and Linux (GtkBackend), with platform differences under #if.
//
//  啟動引數 / Launch arguments: [--input PATH] [--output PATH] [--decompress]
//    預先填入路徑與模式。動作檔（lzfse-ui/actions/）無法操作系統的開檔對話框，故由此帶入路徑。
//    Prefill the paths and the mode. An action file (lzfse-ui/actions/) cannot drive the system's
//    file dialogs, so this is how a test supplies its paths.
//
//  設計參考 lzfse-ui/lzfse-ui.swift（macOS / SwiftUI 版）。
//  Designed after lzfse-ui/lzfse-ui.swift (the macOS / SwiftUI version).
//
//  與 macOS 版的差異 / Differences from the macOS version:
//    1. 介面框架改用 SwiftCrossUI（跨平台），Windows 後端為 WinUIBackend。
//       UI framework is SwiftCrossUI; the Windows backend is WinUIBackend.
//    2. 所有壓縮與解壓縮都交給隨附的 swift_tar（含 LZFSE 的完整版）執行，app 本身不含 codec，也不用系統的 tar。
//       檔案與資料夾一律寫成 swift_tar 封存：other3、bvx3 或 zstd。解壓縮先以 --identify 判斷內容：是 tar 就 -x，
//       不是（舊版 UI 的單檔 .lzfse）就 --cat 寫成一個檔案。2026-12-09 起如此；之前 lzfse-cli.swift 編入 app，
//       資料夾則經由系統 tar。
//       Every compression and decompression runs the bundled swift_tar (the full build, with LZFSE); the app holds no
//       codec and uses no system tar. Files and folders alike become swift_tar archives: other3, bvx3 or zstd.
//       Decompressing asks --identify first: a tar is extracted with -x, anything else (an older UI's single-file
//       .lzfse) is written as one file with --cat. So since 2026-12-09; before, lzfse-cli.swift was compiled into
//       the app and folders went through the system tar.
//       swift_tar 依序在 $LZFSE_UI_SWIFT_TAR（測試用）與 app 執行檔旁邊尋找。
//       swift_tar is looked for in $LZFSE_UI_SWIFT_TAR (for tests), then next to the app's executable.
//    3. 移除 Apple (.apple) 演算法——Windows 無 Compression framework。
//       The Apple (.apple) algorithm is removed — no Compression framework on Windows.
//    4. WinUIBackend 的開檔對話框一次只能選「檔案」或「資料夾」其一，
//       故壓縮輸入提供「選檔案 / 選資料夾」兩顆按鈕。
//       WinUI's open dialog only allows files OR directories (not both) in one dialog,
//       so the compress input offers two separate buttons (Select File / Select Folder).
//    5. 移除 macOS 專屬的 task_vm_info RSS 量測與 NSPasteboard 複製。
//       Removed the macOS-only task_vm_info RSS sampling and NSPasteboard copy.

import Foundation
import SwiftCrossUI
import DefaultBackend
#if canImport(WinSDK)
import WinSDK
import ucrt
#endif
#if os(macOS)
import class AppKit.NSPasteboard
#endif

// MARK: - Clipboard (Win32)

// SwiftCrossUI/WinUIBackend 未提供剪貼簿 API，且 WinUI TextBox 的 Ctrl+C 未接上，
// 故以 Win32 剪貼簿 API 直接寫入 UTF-16 文字（CF_UNICODETEXT）。
// Neither SwiftCrossUI nor WinUIBackend exposes a clipboard API, and the WinUI TextBox's
// Ctrl+C isn't wired up, so write UTF-16 text directly via the Win32 clipboard (CF_UNICODETEXT).
#if canImport(WinSDK)
private func copyToClipboard(_ text: String) {
    guard OpenClipboard(nil) else { return }
    defer { CloseClipboard() }
    _ = EmptyClipboard()
    let utf16 = Array(text.utf16) + [UInt16(0)]                 // null-terminated
    let byteCount = utf16.count * MemoryLayout<UInt16>.size
    guard let hMem = GlobalAlloc(UINT(0x0002), SIZE_T(byteCount)) else { return }  // GMEM_MOVEABLE
    guard let dst = GlobalLock(hMem) else { GlobalFree(hMem); return }
    utf16.withUnsafeBytes { src in
        dst.copyMemory(from: src.baseAddress!, byteCount: byteCount)
    }
    _ = GlobalUnlock(hMem)
    if SetClipboardData(UINT(13), hMem) == nil {               // CF_UNICODETEXT = 13
        GlobalFree(hMem)                                       // 失敗才釋放；成功後由系統接管
    }
}

// 依 CreateProcessW 命令列解析規則（反斜線+雙引號跳脫）逐一 quote 參數。
// Quote a single argument per the CreateProcessW command-line parsing rules
// (backslash + double-quote escaping).
private func windowsQuoteArg(_ arg: String) -> String {
    if !arg.isEmpty && !arg.contains(where: { $0 == " " || $0 == "\t" || $0 == "\n" || $0 == "\"" }) {
        return arg
    }
    var result = "\""
    var backslashes = 0
    for ch in arg {
        if ch == "\\" {
            backslashes += 1
        } else if ch == "\"" {
            result += String(repeating: "\\", count: backslashes * 2 + 1)
            result.append("\"")
            backslashes = 0
        } else {
            result += String(repeating: "\\", count: backslashes)
            backslashes = 0
            result.append(ch)
        }
    }
    result += String(repeating: "\\", count: backslashes * 2)
    result += "\""
    return result
}

// 以 CREATE_NO_WINDOW 執行一個主控台程式並等它結束：stdin 為 NUL，stdout 與 stderr 各寫入一個檔案。回傳結束碼，
// 無法啟動時為 nil。Foundation 的 Process.run() 在 Windows 上不帶 CREATE_NO_WINDOW，GUI 程式以它啟動主控台程式
// 會跳出主控台視窗，故不用它。輸出寫入檔案而非管線：沒有人讀的管線一滿，子程序就會卡住。
// Run a console program with CREATE_NO_WINDOW and wait for it: stdin from NUL, stdout and stderr each into a file.
// Returns the exit code, or nil when it could not start. Foundation's Process.run() does not pass CREATE_NO_WINDOW on
// Windows, so a GUI app starting a console program with it flashes a console window. Files rather than pipes: a pipe
// nobody is reading stalls the child once it fills.
private func runHidden(executable: String, arguments: [String], stdoutPath: String, stderrPath: String) -> Int32? {
    var sa = SECURITY_ATTRIBUTES()
    sa.nLength = DWORD(MemoryLayout<SECURITY_ATTRIBUTES>.size)
    sa.bInheritHandle = true
    sa.lpSecurityDescriptor = nil
    // 存取權直接寫成 DWORD 常值，繞開 WinSDK Swift 綁定對 GENERIC_READ/GENERIC_WRITE 型別不一致造成的多載歧義。
    // Access rights as literal DWORDs, sidestepping the overload ambiguity the WinSDK Swift bindings cause by typing
    // GENERIC_READ/GENERIC_WRITE inconsistently.
    func open(_ path: String, access: DWORD, disposition: DWORD) -> HANDLE? {
        let h = path.withCString(encodedAs: UTF16.self) { p in
            CreateFileW(p, access, DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE), &sa, disposition, 0, nil)
        }
        guard let h, h != HANDLE(bitPattern: -1) else { return nil }   // INVALID_HANDLE_VALUE
        return h
    }
    guard let nul = open("NUL", access: DWORD(0xC0000000), disposition: DWORD(OPEN_EXISTING)) else { return nil }
    defer { CloseHandle(nul) }
    guard let out = open(stdoutPath, access: DWORD(0x40000000), disposition: DWORD(CREATE_ALWAYS)) else { return nil }
    defer { CloseHandle(out) }
    guard let err = open(stderrPath, access: DWORD(0x40000000), disposition: DWORD(CREATE_ALWAYS)) else { return nil }
    defer { CloseHandle(err) }

    var si = STARTUPINFOW()
    si.cb = DWORD(MemoryLayout<STARTUPINFOW>.size)
    si.dwFlags = DWORD(STARTF_USESTDHANDLES)
    si.hStdInput = nul
    si.hStdOutput = out
    si.hStdError = err

    var pi = PROCESS_INFORMATION()
    let commandLine = ([executable] + arguments).map(windowsQuoteArg).joined(separator: " ")
    var commandLineW = Array(commandLine.utf16) + [0]
    let created = commandLineW.withUnsafeMutableBufferPointer { buffer in
        CreateProcessW(nil, buffer.baseAddress, nil, nil, true,
                       DWORD(0x08000000),   // CREATE_NO_WINDOW
                       nil, nil, &si, &pi)
    }
    guard created else { return nil }
    WaitForSingleObject(pi.hProcess, INFINITE)
    var code: DWORD = 0
    GetExitCodeProcess(pi.hProcess, &code)
    CloseHandle(pi.hThread)
    CloseHandle(pi.hProcess)
    return Int32(bitPattern: code)
}

private struct LZFSEIconWindowSearch {
    var pid: DWORD
    var hwnd: HWND?
}

private let lzfseIconInstallEnumProc: WNDENUMPROC = { hwnd, lParam in
    guard let search = UnsafeMutablePointer<LZFSEIconWindowSearch>(bitPattern: Int(lParam)) else {
        return true
    }
    var pid: DWORD = 0
    GetWindowThreadProcessId(hwnd, &pid)
    if pid == search.pointee.pid && IsWindowVisible(hwnd) {
        search.pointee.hwnd = hwnd
        return false
    }
    return true
}

private func installTaskbarIconWhenReady() {
    let thread = Thread {
        let iconPath = (Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0]))
            .deletingLastPathComponent()
            .appendingPathComponent("AppIcon.ico")
            .path
        guard FileManager.default.fileExists(atPath: iconPath) else { return }

        let iconPathW = Array(iconPath.utf16) + [0]
        var hwnd: HWND? = nil

        for _ in 0..<80 {
            var search = LZFSEIconWindowSearch(pid: GetCurrentProcessId(), hwnd: nil)
            _ = withUnsafeMutablePointer(to: &search) { ptr in
                EnumWindows(lzfseIconInstallEnumProc, LPARAM(Int(bitPattern: ptr)))
            }
            hwnd = search.hwnd
            if hwnd != nil { break }
            Thread.sleep(forTimeInterval: 0.10)
        }
        guard let hwnd else { return }

        iconPathW.withUnsafeBufferPointer { iptr in
            let big = LoadImageW(nil, iptr.baseAddress, UINT(1), 256, 256, UINT(0x0010))
            let small = LoadImageW(nil, iptr.baseAddress, UINT(1), 32, 32, UINT(0x0010))
            if let big {
                _ = SendMessageW(hwnd, UINT(0x0080), WPARAM(1), LPARAM(Int(bitPattern: big)))
                _ = SetClassLongPtrW(hwnd, Int32(-14), LONG_PTR(Int(bitPattern: big)))
            }
            if let small {
                _ = SendMessageW(hwnd, UINT(0x0080), WPARAM(0), LPARAM(Int(bitPattern: small)))
                _ = SetClassLongPtrW(hwnd, Int32(-34), LONG_PTR(Int(bitPattern: small)))
            }
        }
    }
    thread.stackSize = 1 << 20
    thread.start()
}
#else
#if os(macOS)
@MainActor
private func copyToClipboard(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
}
#else
// Linux 沒有可用的剪貼簿 API，故不顯示 Copy 按鈕（canCopyToClipboard）。
// No clipboard API to use on Linux, so the Copy buttons are not shown there (canCopyToClipboard).
private func copyToClipboard(_ text: String) {}
#endif
private func installTaskbarIconWhenReady() {}
#endif

#if os(Linux)
private let canCopyToClipboard = false
#else
private let canCopyToClipboard = true
#endif

// MARK: - Models

enum LZFSEAlgorithm: String, CaseIterable {
    case other3 = "Other3 (Enhanced)"
    // 更正 2026-12-01：原為「BVX3 (Maximum Compression)」，但它不一定最小：CI 的測試檔上 bvx3 -optimal 是 103.75 KB，
    // other3 是 95.79 KB。
    // CORRECTED 2026-12-01, this said "BVX3 (Maximum Compression)": it is not always the smallest. On CI's test file
    // bvx3 -optimal gives 103.75 KB and other3 95.79 KB.
    case bvx3 = "BVX3 (Custom Format)"
    // 標準的 .tar.zst：任何 zstd 加 tar 都能解開。2026-12-09 加入。
    // A standard .tar.zst, which any zstd and tar can open. Added 2026-12-09.
    case zstd = "Zstandard (.tar.zst)"

    // 壓縮輸出的副檔名 / the suffix a compressed output gets
    var suffix: String {
        switch self {
        case .other3: return ".tar.lzfse"
        case .bvx3: return ".tar.bvx3"
        case .zstd: return ".tar.zst"
        }
    }

    // swift_tar -c 的 codec 旗標 / swift_tar -c's codec flag
    func swiftTarFlag(optimal: Bool) -> String {
        switch self {
        case .other3: return optimal ? "--other3-optimal" : "--other3-fast"
        case .bvx3: return optimal ? "--bvx3-optimal" : "--bvx3-fast"
        case .zstd: return "--zstd"
        }
    }
}

// 解壓縮時用來還原名稱的副檔名，長的在前：本 UI 寫出的三種，以及舊版 UI 與 lzfse CLI 的 lzfseX 命名。
// Suffixes taken off when decompressing, longest first: the three this UI writes, then the lzfseX names of older
// UIs and the lzfse CLI.
private let archiveSuffixes = [
    ".tar.lzfse", ".tar.bvx3", ".tar.zst",
    ".lzfse.other3.optimal3", ".lzfse.bvx3.optimal", ".lzfse.bvx3.lazy2", ".lzfse.bvx3",
    ".lzfse.other3", ".lzfse.apple", ".lzfse",
]

// 僅用於「等效指令」顯示：--identify 還沒有結果時，依副檔名猜是否為 tar 封存。實際解壓縮以 --identify 為準。
// Used only for the "equivalent command": while --identify has no answer yet, guess by suffix whether the input is a
// tar archive. Decompressing itself goes by --identify.
private func looksLikeTarArchive(_ path: String) -> Bool {
    LZFSEAlgorithm.allCases.contains { path.hasSuffix($0.suffix) }
}

// Windows PowerShell 的重導向會改寫二進位 stdout；顯示可貼上執行的 --cat 指令時，
// 改用 cmd.exe 的重導向，並將 cmd /c 內層引號加倍。
// Windows PowerShell's redirection re-encodes binary stdout. For the copyable --cat command,
// redirect through cmd.exe instead and double the quotes inside the cmd /c payload.
private func cmdInnerQuote(_ s: String) -> String {
    "\"\"\(s.replacingOccurrences(of: "\"", with: "\"\""))\"\""
}

// MARK: - swift_tar arguments / swift_tar 引數

// 壓縮：在輸入的上層目錄裡以名稱打包，封存裡只有那個名稱，不帶上層路徑。檔案與資料夾相同。
// Compress: archive the input by name from inside its parent, so the archive holds that name and no parent path.
// The same for a file and a folder.
private func encodeArguments(
    input: String, output: String, algorithm: LZFSEAlgorithm, optimal: Bool, parallel: Int
) -> [String] {
    let url = URL(fileURLWithPath: input)
    return ["-c", algorithm.swiftTarFlag(optimal: optimal), "-n", "\(parallel)", "-f", output,
            "-C", url.deletingLastPathComponent().path, url.lastPathComponent]
}

// 解開 tar 封存到資料夾 / extract a tar archive into a folder
private func extractArguments(input: String, outputFolder: String, parallel: Int) -> [String] {
    ["-x", "-n", "\(parallel)", "-f", input, "-C", outputFolder]
}

// 只解壓縮、不拆 tar，內容寫到 stdout：舊版 UI 的單檔 .lzfse。
// Decompress only, no tar, the content to stdout: an older UI's single-file .lzfse.
private func catArguments(input: String, parallel: Int) -> [String] {
    ["--cat", "-n", "\(parallel)", "-f", input]
}

private func needsQuote(_ s: String) -> Bool {
    s.isEmpty || s.contains { !($0.isLetter || $0.isNumber || "-_./:=+@%,\\".contains($0)) }
}

private func shellQuote(_ s: String) -> String {
    needsQuote(s) ? "\"\(s.replacingOccurrences(of: "\"", with: "\\\""))\"" : s
}

private func displayCommand(_ arguments: [String]) -> String {
    #if os(Windows)
    let exe = ".\\swift_tar.exe"
    #else
    let exe = "swift_tar"
    #endif
    return ([exe] + arguments.map(shellQuote)).joined(separator: " ")
}

// MARK: - 配色與卡片樣式（比照 macOS lzfse-ui.swift 的 GroupBox 外觀）
// Palette & card style (mirrors the GroupBox look of macOS lzfse-ui.swift)
private let lzfseAccent = Color.blue
private let lzfseCardBG = Color.adaptive(light: Color(white: 0.95), dark: Color(white: 0.16))
private let lzfseHeaderBG = Color.adaptive(light: Color(white: 0.92), dark: Color(white: 0.12))

extension View {
    // 仿 GroupBox：淺底 + 圓角 + 內距，讓每個區塊像一張卡片
    // Mimics a GroupBox: subtle fill + rounded corners + padding so each section looks like a card
    func lzfseCard() -> some View {
        self.padding(12)
            .frame(maxWidth: .infinity)
            .background(lzfseCardBG)
            .cornerRadius(8)
    }
}

// MARK: - App entry point

@main
struct LZFSEWinApp: App {
    // 操作與演算法以字串綁定（SwiftCrossUI 的 Picker 直接以選項陣列顯示）
    // Operation/algorithm are bound as strings (SwiftCrossUI's Picker renders the option array directly)
    @State var operationLabel: String? = "Compress / 壓縮"
    @State var algorithmLabel: String? = LZFSEAlgorithm.other3.rawValue

    // Lazy2 已移除：swift_tar 沒有對應的旗標（2026-12-09）。 / Lazy2 is gone: swift_tar has no such flag (2026-12-09).
    @State var parallelText: String = "8"
    @State var useOptimal: Bool = false
    @State var useOptimal3: Bool = false

    @State var inputPath: String? = nil
    @State var outputPath: String? = nil

    @State var isProcessing: Bool = false
    @State var statusMessage: String = ""
    @State var hasError: Bool = false

    // swift_tar --identify 的結果，連同它所屬的路徑 / swift_tar --identify's answer, with the path it belongs to
    @State var detectedPath: String? = nil
    @State var detectedTar: Bool? = nil

    @Environment(\.chooseFile) var chooseFile
    @Environment(\.chooseFileSaveDestination) var chooseFileSaveDestination

    init() {
        installTaskbarIconWhenReady()
        let arguments = CommandLine.arguments
        func value(after flag: String) -> String? {
            guard let i = arguments.firstIndex(of: flag), i + 1 < arguments.count else { return nil }
            return arguments[i + 1]
        }
        if arguments.contains("--decompress") {
            _operationLabel = State(wrappedValue: "Decompress / 解壓縮")
        }
        _inputPath = State(wrappedValue: value(after: "--input"))
        _outputPath = State(wrappedValue: value(after: "--output"))
    }

    // MARK: Derived state

    var isEncode: Bool { operationLabel == "Compress / 壓縮" }
    var algorithm: LZFSEAlgorithm { LZFSEAlgorithm(rawValue: algorithmLabel ?? "") ?? .other3 }
    var isBVX3: Bool { algorithm == .bvx3 }
    var isOther3: Bool { algorithm == .other3 }

    var parallelTasks: Int {
        let n = Int(parallelText.trimmingCharacters(in: .whitespaces)) ?? 8
        return min(max(n, 1), ProcessInfo.processInfo.activeProcessorCount * 10)
    }

    var inputIsDirectory: Bool {
        guard let p = inputPath else { return false }
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: p, isDirectory: &isDir) && isDir.boolValue
    }

    var canProcess: Bool { inputPath != nil && outputPath != nil && !isProcessing }

    // 最優解析開關：other3 看 Optimal3，bvx3 看 Optimal Parsing，zstd 沒有。
    // The optimal-parsing switch: Optimal3 for other3, Optimal Parsing for bvx3, none for zstd.
    var optimalParsing: Bool { isBVX3 ? useOptimal : (isOther3 && useOptimal3) }

    // 顯示的就是實際執行的引數（同一組 *Arguments 函式）。 / Shows the very arguments the run uses (the same
    // *Arguments functions).
    var equivalentCommand: String {
        let input = inputPath ?? "<input>"
        let output = outputPath ?? "<output>"
        let n = parallelTasks
        if isEncode {
            return displayCommand(encodeArguments(
                input: input, output: output, algorithm: algorithm, optimal: optimalParsing, parallel: n))
        }
        // 與實際執行一樣依 --identify 判斷，尚未有結果時才看副檔名。
        // By --identify, as the run goes; by suffix only until it has answered.
        if (detectedPath == input ? detectedTar : nil) ?? looksLikeTarArchive(input) {
            return displayCommand(extractArguments(input: input, outputFolder: output, parallel: n))
        }
        let target = (output as NSString).appendingPathComponent(strippedDecodeName(input))
        let cat = catArguments(input: input, parallel: n)
        #if os(Windows)
        let words = ([".\\swift_tar.exe"] + cat).map { needsQuote($0) ? cmdInnerQuote($0) : $0 }
        return "cmd /d /c \"\(words.joined(separator: " ")) > \(cmdInnerQuote(target))\""
        #else
        return displayCommand(cat) + " > " + shellQuote(target)
        #endif
    }

    // MARK: Body

    var body: some Scene {
        WindowGroup("LZFSE Compression Tool / LZFSE 壓縮工具") {
            // 版面依 UI-DESIGN.md：header / Divider / ScrollView，
            // 上方 HStack 左欄（operation + algorithm, 280–360 寬）＋右欄（status 填滿），
            // 下方 files、command 全寬。
            // Layout per UI-DESIGN.md: header / Divider / ScrollView; a top HStack with a left
            // column (operation + algorithm, 280–360 wide) and a right column (status, fills),
            // then files and command full-width below.
            VStack(spacing: 0) {
                header
                Divider()
                ScrollView {
                    VStack(spacing: 20) {
                        HStack(alignment: .top, spacing: 16) {
                            VStack(spacing: 16) {
                                operationSection
                                algorithmSection
                            }
                            .frame(minWidth: 280, maxWidth: 360)

                            statusSection
                                .frame(maxWidth: .infinity)
                        }

                        fileSection
                        commandSection

                        if isProcessing {
                            VStack(spacing: 8) {
                                ProgressView()
                                Text(isEncode ? "Compressing... / 壓縮中..." : "Decompressing... / 解壓縮中...")
                                    .foregroundColor(.gray)
                            }
                        }
                    }
                    .padding(20)
                }
            }
        }
        .defaultSize(width: 1040, height: 900)
    }

    private var header: some View {
        VStack(spacing: 4) {
            Text("🗜️ LZFSE Compression Tool")
                .font(.system(size: 22))
                .foregroundColor(lzfseAccent)
            Text("位元相容 LZFSE 壓縮工具（SwiftCrossUI）")
                .foregroundColor(.gray)
        }
        .padding()
        .frame(maxWidth: .infinity)
        .background(lzfseHeaderBG)
    }

    private var operationSection: some View {
        VStack(spacing: 8) {
            Text("Operation / 操作").font(.system(size: 15)).foregroundColor(lzfseAccent)
            // 仿 lzfse-ui.swift 的 segmented：左右兩顆按鈕。WinUIBackend 不支援 .segmented
            // （用 Picker 會退化成下拉選單），故改用兩顆並排按鈕，● 標示目前選取。
            // Mimics lzfse-ui.swift's segmented control with two side-by-side buttons. WinUIBackend
            // doesn't support .segmented (a Picker falls back to a dropdown), so use two buttons;
            // ● marks the current selection.
            HStack(spacing: 8) {
                Button((isEncode ? "● " : "○ ") + "Compress / 壓縮") { setOperation(encode: true) }
                Button((isEncode ? "○ " : "● ") + "Decompress / 解壓縮") { setOperation(encode: false) }
            }
        }
        .lzfseCard()
    }

    private func setOperation(encode: Bool) {
        let newLabel = encode ? "Compress / 壓縮" : "Decompress / 解壓縮"
        guard operationLabel != newLabel else { return }
        operationLabel = newLabel
        outputPath = nil   // 切換模式清除輸出路徑 / switching mode clears the stale output path
    }

    private var algorithmSection: some View {
        VStack(spacing: 8) {
            if isEncode {
                Text("Compression Algorithm / 壓縮演算法").font(.system(size: 15)).foregroundColor(lzfseAccent)
                // 換演算法時，輸出路徑若帶著上一個演算法的副檔名就一併換掉。
                // Changing the algorithm also swaps the output path's suffix when it carries the previous one's.
                Picker(of: LZFSEAlgorithm.allCases.map(\.rawValue), selection: Binding(
                    get: { algorithmLabel },
                    set: { newLabel in
                        let new = LZFSEAlgorithm(rawValue: newLabel ?? "") ?? .other3
                        if let out = outputPath, out.hasSuffix(algorithm.suffix) {
                            outputPath = String(out.dropLast(algorithm.suffix.count)) + new.suffix
                        }
                        algorithmLabel = newLabel
                    }
                ))
                    .pickerStyle(.radioGroup)

                switch algorithm {
                case .bvx3:
                    Text("BVX3：自訂格式，僅本工具與 swift_tar 可解壓縮 / custom format, only this tool and swift_tar can decompress")
                        .foregroundColor(.orange)
                    Toggle("Optimal Parsing / 最優解析（最慢、最佳壓縮率）", isOn: $useOptimal)
                case .other3:
                    Text("Other3：強化比對，標準 LZFSE 格式 / enhanced matching, standard LZFSE format")
                        .foregroundColor(.gray)
                    Toggle("Optimal3 / 最優解析", isOn: $useOptimal3)
                case .zstd:
                    Text("Zstandard：標準 .tar.zst，zstd 加 tar 即可解開 / a standard .tar.zst any zstd and tar can open")
                        .foregroundColor(.gray)
                }
            } else {
                Text("Decompress mode auto-detects the format / 解壓縮模式自動偵測格式")
                    .foregroundColor(.gray)
            }

            HStack(spacing: 8) {
                Text("Parallel Tasks (n) / 並行任務數:")
                TextField("8", text: $parallelText)
                    .frame(width: 70)
            }
        }
        .lzfseCard()
    }

    private var fileSection: some View {
        VStack(spacing: 12) {
            HStack(spacing: 8) {
                Text("Files / 檔案").font(.system(size: 15)).foregroundColor(lzfseAccent)

                Spacer()

                Button("Reset / 重置") { reset() }.disabled(isProcessing)
                Button(isEncode ? "Compress / 壓縮" : "Decompress / 解壓縮") { process() }
                    .disabled(!canProcess)
            }

            // Input — 可編輯路徑 TextField，聯動 equivalentCommand 與實際執行
            // Editable path TextField; drives the equivalent command and the actual run
            VStack(spacing: 6) {
                TextField(
                    isEncode ? "Input file or folder path / 輸入檔案或資料夾路徑"
                             : "Input archive path / 輸入壓縮檔路徑",
                    text: Binding(
                        get: { inputPath ?? "" },
                        set: { inputPath = $0.isEmpty ? nil : $0 }
                    )
                )
                .font(.system(size: 12))
                HStack(spacing: 8) {
                    if isEncode {
                        Button("Select File / 選檔案") { selectInput(directory: false) }
                        Button("Select Folder / 選資料夾") { selectInput(directory: true) }
                    } else {
                        Button("Select Archive / 選壓縮檔") { selectInput(directory: false) }
                    }
                    if inputPath != nil {
                        Button("Clear / 清除") { inputPath = nil; outputPath = nil }
                    }
                }
            }

            Divider()

            // Output — 可編輯路徑 TextField / editable path TextField
            VStack(spacing: 6) {
                TextField(
                    "Output path / 輸出路徑",
                    text: Binding(
                        get: { outputPath ?? "" },
                        set: { outputPath = $0.isEmpty ? nil : $0 }
                    )
                )
                .font(.system(size: 12))
                HStack(spacing: 8) {
                    Button(outputButtonLabel) { selectOutput() }
                    if outputPath != nil {
                        Button("Clear / 清除") { outputPath = nil }
                    }
                }
            }

        }
        .lzfseCard()
    }

    private var outputButtonLabel: String {
        if isEncode { return "Save As… / 另存為…" }
        return "Select Output Folder / 選輸出資料夾"
    }

    private var commandSection: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Text("Equivalent Command / 等效指令")
                    .font(.system(size: 15))
                    .foregroundColor(lzfseAccent)
                if canCopyToClipboard {
                    Button("Copy / 複製") { copyToClipboard(equivalentCommand) }
                }
            }
            // 用 TextField（對應 WinUI TextBox，等同 HTML input）呈現，使文字可被選取與複製；
            // SwiftCrossUI 的 Text 無法選取。讀取用 binding（setter 為 no-op → 顯示永遠是計算值）。
            // Render in a TextField (a WinUI TextBox, like an HTML input) so the text can be
            // selected & copied; SwiftCrossUI's Text isn't selectable. Read-only via a binding
            // whose setter is a no-op (the displayed value always reflects the computed command).
            TextField("", text: Binding(get: { equivalentCommand }, set: { _ in }))
                .font(.system(size: 12))
        }
        .lzfseCard()
        // 換輸入、切換模式或處理完畢後重新偵測（同一路徑的內容可能已變）。
        // Detect again after a new input, a mode switch or a finished run (the same path may hold something else).
        .onChange(of: "\(isEncode) \(isProcessing) \(inputPath ?? "")", initial: true) { detectArchive() }
    }

    // 在獨立執行緒執行 swift_tar --identify，理由見 process()。 / Runs swift_tar --identify on its own thread; see
    // process() for why.
    private func detectArchive() {
        guard !isEncode, !isProcessing, let path = inputPath else { return }
        Thread {
            let isTar = try? identifiesAsTar(path)
            Task { @MainActor in
                guard inputPath == path else { return }   // 期間已換了檔案 / another file was chosen meanwhile
                detectedPath = path
                detectedTar = isTar
            }
        }.start()
    }

    private var statusSection: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Text(hasError ? "⚠ Status / 狀態" : "Status / 狀態")
                    .foregroundColor(hasError ? .orange : .blue)
                if !statusMessage.isEmpty {
                    // WinUI TextBox 的 Ctrl+C 未接上，故用 Win32 剪貼簿按鈕確保可複製
                    // The WinUI TextBox's Ctrl+C isn't wired up, so a Win32 clipboard button ensures copy
                    if canCopyToClipboard {
                        Button("Copy / 複製") { copyToClipboard(statusMessage) }
                    }
                    Button("Clear / 清除") { statusMessage = ""; hasError = false }
                }
            }
            // 唯讀多行文字框：可選取複製、禁止修改（setter no-op）。狀態訊息為多行，故用 TextEditor。
            // Read-only multi-line text box: selectable & copyable, no edits (no-op setter).
            // Status messages are multi-line, hence TextEditor rather than a single-line TextField.
            TextEditor(text: Binding(
                get: { statusMessage.isEmpty ? "Output will appear here / 輸出結果顯示於此" : statusMessage },
                set: { _ in }
            ))
            .font(.system(size: 13))
        }
        .lzfseCard()
    }

    // MARK: - File dialogs

    private func selectInput(directory: Bool) {
        if directory {
            // SwiftCrossUI develop: directories-only open dialog uses WinUI FolderPicker.
            Task {
                let url = await chooseFile(
                    title: "Select Folder / 選擇資料夾",
                    defaultButtonLabel: "Select / 選擇",
                    allowSelectingFiles: false,
                    allowSelectingDirectories: true
                )
                guard let url else { return }
                inputPath = url.path
                if outputPath == nil { suggestOutput(for: url.path) }
            }
        } else {
            Task {
                let url = await chooseFile(
                    title: "Select File / 選擇檔案",
                    allowSelectingFiles: true,
                    allowSelectingDirectories: false
                )
                guard let url else { return }
                inputPath = url.path
                if outputPath == nil { suggestOutput(for: url.path) }
            }
        }
    }

    private func selectOutput() {
        if isEncode {
            Task {
                let url = await chooseFileSaveDestination(
                    title: "Save Compressed File / 儲存壓縮檔",
                    defaultFileName: suggestedOutputName()
                )
                if let url { outputPath = url.path }
            }
        } else {
            // 解碼輸出一律為資料夾（內容偵測決定 tar 解包或單檔輸出）
            // decode output is always a folder (content detection decides tar-extract vs single file)
            Task {
                let url = await chooseFile(
                    title: "Select Output Folder / 選擇輸出資料夾",
                    defaultButtonLabel: "Select / 選擇",
                    allowSelectingFiles: false,
                    allowSelectingDirectories: true
                )
                guard let url else { return }
                outputPath = url.path
            }
        }
    }

    private func suggestOutput(for path: String) {
        let url = URL(fileURLWithPath: path)
        if isEncode {
            outputPath = path + algorithm.suffix
        } else {
            // 解碼輸出建議為壓縮檔所在資料夾 / suggest the archive's parent folder
            outputPath = url.deletingLastPathComponent().path
        }
    }

    private func suggestedOutputName() -> String {
        guard let p = inputPath else {
            return isEncode ? "compressed" + algorithm.suffix : "decompressed"
        }
        let name = URL(fileURLWithPath: p).lastPathComponent
        if isEncode { return name + algorithm.suffix }
        for suffix in archiveSuffixes where name.hasSuffix(suffix) {
            return String(name.dropLast(suffix.count))
        }
        return name
    }

    // MARK: - Process

    private func reset() {
        inputPath = nil
        outputPath = nil
        statusMessage = ""
        hasError = false
    }

    private func process() {
        guard let input = inputPath, let output = outputPath else { return }
        isProcessing = true
        hasError = false
        statusMessage = isEncode ? "Compressing... / 壓縮中..." : "Decompressing... / 解壓縮中..."

        let encode = isEncode
        let algorithm = algorithm
        let optimal = optimalParsing
        let n = parallelTasks

        let start = Date()

        // 重活在「獨立 OS 執行緒」執行（非 Task.detached）。
        // 實測 Task.detached 在 SwiftCrossUI/WinUI 下仍會卡住 UI 訊息泵（事件日誌出現 AppHangB1）；
        // 改用專屬 Thread 確保 UI 執行緒全程不被阻塞，結束後再跳回 MainActor 更新狀態。
        // Run the heavy work on a dedicated OS thread (not Task.detached). In practice Task.detached
        // still blocked the WinUI message pump under SwiftCrossUI (AppHangB1 in the event log); a
        // dedicated Thread keeps the UI thread free, then we hop back to the MainActor to update state.
        let thread = Thread {
            var msg: String
            var isError: Bool
            do {
                let note: String?
                if encode {
                    note = try swiftTarCompress(
                        input: input, output: output, algorithm: algorithm, optimal: optimal, parallel: n)
                } else {
                    note = try swiftTarDecompress(input: input, outputFolder: output, parallel: n)
                }
                let elapsed = Date().timeIntervalSince(start)
                var m = "✓ Success! / 成功！\n"
                if encode {
                    let inSize = directorySize(atPath: input)
                    let outSize = fileSize(atPath: output)
                    m += "Input / 輸入: \(formatBytes(inSize))\n"
                    m += "Output / 輸出: \(formatBytes(outSize))\n"
                    if inSize > 0 {
                        m += "Ratio / 壓縮率: \(String(format: "%.2f%%", Double(outSize) / Double(inSize) * 100))\n"
                    }
                } else {
                    m += "Archive / 壓縮檔: \(formatBytes(fileSize(atPath: input)))\n"
                    m += "Output / 輸出: \(formatBytes(directorySize(atPath: output)))\n"
                }
                if let note { m += note + "\n" }
                m += "Time / 耗時: \(String(format: "%.2f", elapsed)) s\n"
                m += "→ \(output)"
                msg = m; isError = false
            } catch {
                msg = "Error / 錯誤: \(error.localizedDescription)"; isError = true
            }
            let finalMsg = msg; let finalErr = isError
            Task { @MainActor in
                statusMessage = finalMsg
                hasError = finalErr
                isProcessing = false
            }
        }
        thread.stackSize = 4 << 20
        thread.start()
    }
}

// MARK: - swift_tar work (nonisolated free functions; safe to run off the main thread)

enum LZFSEUIError: LocalizedError {
    case swiftTarMissing(String)
    case swiftTarNotStarted(String)
    case swiftTarFailed(Int32, String)

    var errorDescription: String? {
        switch self {
        case .swiftTarMissing(let path):
            return "swift_tar not found at \(path); it ships next to the app / 找不到 swift_tar（\(path)）；它隨 app 一起出貨"
        case .swiftTarNotStarted(let path):
            return "could not start swift_tar / 無法啟動 swift_tar：\(path)"
        case .swiftTarFailed(let status, let detail):
            return "swift_tar exited \(status) / swift_tar 以 \(status) 結束：\(detail)"
        }
    }
}

private func appExecutableFolder() -> URL {
    if let exe = Bundle.main.executableURL {
        return exe.deletingLastPathComponent()
    }
    let argv0 = URL(fileURLWithPath: CommandLine.arguments.first ?? ".")
    return argv0.deletingLastPathComponent()
}

// $LZFSE_UI_SWIFT_TAR 給測試用（test_ui.zsh 以它指定剛建好的 swift_tar）；否則是 app 執行檔旁邊那一份，
// macOS 上即 LZFSE_UI.app/Contents/MacOS/swift_tar。
// $LZFSE_UI_SWIFT_TAR is for tests (test_ui.zsh names the swift_tar it just built); otherwise the copy next to the
// app's executable, which on macOS is LZFSE_UI.app/Contents/MacOS/swift_tar.
private func swiftTarPath() throws -> String {
    #if os(Windows)
    let name = "swift_tar.exe"
    #else
    let name = "swift_tar"
    #endif
    let env = ProcessInfo.processInfo.environment["LZFSE_UI_SWIFT_TAR"] ?? ""
    let path = env.isEmpty ? appExecutableFolder().appendingPathComponent(name).path : env
    guard FileManager.default.isExecutableFile(atPath: path) else { throw LZFSEUIError.swiftTarMissing(path) }
    return path
}

// 執行 swift_tar 並等它結束。stdout 寫到 stdoutPath（未給時收集起來回傳），stderr 一律收集；非 0 結束即擲出錯誤，
// 錯誤裡帶著 stderr。兩者都經由暫存檔，不用管線：管線一滿而沒有人讀，swift_tar 就會卡住。
// Run swift_tar and wait for it. stdout goes to stdoutPath (or is collected and returned when none is given); stderr
// is always collected. A non-zero exit throws, carrying stderr. Both go through files, not pipes: a full pipe nobody
// reads would stall swift_tar.
@discardableResult
private func runSwiftTar(_ arguments: [String], stdoutPath: String? = nil) throws -> (stdout: String, stderr: String) {
    let exe = try swiftTarPath()
    let tmp = NSTemporaryDirectory() as NSString
    let id = UUID().uuidString
    let errPath = tmp.appendingPathComponent("lzfse-ui-\(id).err")
    let outPath = stdoutPath ?? tmp.appendingPathComponent("lzfse-ui-\(id).out")
    // 暫存檔用完即刪；刪不掉只會留下一個暫存檔，不影響結果。
    // The temporary files are removed after use; one that cannot be removed is only left behind.
    defer {
        try? FileManager.default.removeItem(atPath: errPath)
        if stdoutPath == nil { try? FileManager.default.removeItem(atPath: outPath) }
    }
    #if os(Windows)
    guard let status = runHidden(executable: exe, arguments: arguments, stdoutPath: outPath, stderrPath: errPath)
    else { throw LZFSEUIError.swiftTarNotStarted(exe) }
    #else
    guard FileManager.default.createFile(atPath: outPath, contents: nil),
          FileManager.default.createFile(atPath: errPath, contents: nil) else {
        throw LZFSEUIError.swiftTarNotStarted("cannot create \(outPath) / 無法建立 \(outPath)")
    }
    let outHandle = try FileHandle(forWritingTo: URL(fileURLWithPath: outPath))
    let errHandle = try FileHandle(forWritingTo: URL(fileURLWithPath: errPath))
    let process = Process()
    process.executableURL = URL(fileURLWithPath: exe)
    process.arguments = arguments
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = outHandle
    process.standardError = errHandle
    do { try process.run() } catch {
        try? outHandle.close(); try? errHandle.close()
        throw LZFSEUIError.swiftTarNotStarted("\(exe): \(error.localizedDescription)")
    }
    process.waitUntilExit()
    try outHandle.close()
    try errHandle.close()
    let status = process.terminationStatus
    #endif
    let stderr = ((try? String(contentsOfFile: errPath, encoding: .utf8)) ?? "")
        .trimmingCharacters(in: .whitespacesAndNewlines)
    guard status == 0 else { throw LZFSEUIError.swiftTarFailed(status, stderr) }
    let stdout = stdoutPath == nil ? ((try? String(contentsOfFile: outPath, encoding: .utf8)) ?? "") : ""
    return (stdout, stderr)
}

// swift_tar --identify 印出 filter 鏈，例如「a.tar.zst: zstd → tar」或「a.lzfse: lzfse → raw payload / 原始內容」。
// 鏈的最後一層是 tar 才算 tar 封存。
// swift_tar --identify prints the filter chain, e.g. "a.tar.zst: zstd → tar" or "a.lzfse: lzfse → raw payload".
// Only a chain that ends in tar is a tar archive.
private func identifiesAsTar(_ path: String) throws -> Bool {
    let line = try runSwiftTar(["--identify", "-f", path]).stdout
        .trimmingCharacters(in: .whitespacesAndNewlines)
    return line.hasSuffix("→ tar")
}

// 壓縮；回傳 swift_tar 的 stderr（有的話）供狀態欄顯示。 / Compress; returns swift_tar's stderr, if any, for the
// status box.
private func swiftTarCompress(
    input: String, output: String, algorithm: LZFSEAlgorithm, optimal: Bool, parallel: Int
) throws -> String? {
    let result = try runSwiftTar(encodeArguments(
        input: input, output: output, algorithm: algorithm, optimal: optimal, parallel: parallel))
    return result.stderr.isEmpty ? nil : "[swift_tar]\n\(result.stderr)"
}

// 解壓縮到資料夾：tar 封存以 -x 解開；其他（舊版 UI 的單檔 .lzfse）以 --cat 寫成一個檔案。
// Decompress into a folder: a tar archive is extracted with -x; anything else (an older UI's single-file .lzfse) is
// written as one file with --cat.
private func swiftTarDecompress(input: String, outputFolder: String, parallel: Int) throws -> String {
    try FileManager.default.createDirectory(atPath: outputFolder, withIntermediateDirectories: true)
    if try identifiesAsTar(input) {
        let result = try runSwiftTar(extractArguments(input: input, outputFolder: outputFolder, parallel: parallel))
        var note = "Extracted / 已解開 -> \(outputFolder)"
        if !result.stderr.isEmpty { note += "\n[swift_tar]\n\(result.stderr)" }
        return note
    }
    let name = strippedDecodeName(input)
    let target = (outputFolder as NSString).appendingPathComponent(name)
    do {
        try runSwiftTar(catArguments(input: input, parallel: parallel), stdoutPath: target)
    } catch {
        // 失敗時不留下寫了一半的檔案；刪不掉也不改變要回報的錯誤。
        // A failure leaves no half-written file; a failed removal does not change the error reported.
        try? FileManager.default.removeItem(atPath: target)
        throw error
    }
    return "Wrote single file / 寫出單一檔案：\(name) (\(formatBytes(fileSize(atPath: target))))"
}

// 去除封存副檔名得回原始檔名 / strip the archive suffix to recover the original name
private func strippedDecodeName(_ inputPath: String) -> String {
    let name = URL(fileURLWithPath: inputPath).lastPathComponent
    for suffix in archiveSuffixes where name.hasSuffix(suffix) {
        let stripped = String(name.dropLast(suffix.count))
        return stripped.isEmpty ? "decompressed" : stripped
    }
    return name + ".out"
}

// MARK: - File helpers

private func fileSize(atPath path: String) -> Int64 {
    (try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? Int64 ?? 0
}

private func directorySize(atPath path: String) -> Int64 {
    var isDir: ObjCBool = false
    guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir) else { return 0 }
    if !isDir.boolValue { return fileSize(atPath: path) }
    guard let e = FileManager.default.enumerator(atPath: path) else { return 0 }
    var total: Int64 = 0
    for case let name as String in e {
        total += fileSize(atPath: (path as NSString).appendingPathComponent(name))
    }
    return total
}

private func formatBytes(_ bytes: Int64) -> String {
    let units = ["B", "KB", "MB", "GB", "TB"]
    var value = Double(bytes)
    var idx = 0
    while value >= 1024 && idx < units.count - 1 {
        value /= 1024
        idx += 1
    }
    return idx == 0 ? "\(bytes) B" : String(format: "%.2f %@", value, units[idx])
}
