# close-cover.ps1 [-WatchSeconds N] [-StopFile PATH] -- end whatever covers the desktop with a CoreWindow (ui.yml).
# close-cover.ps1 [-WatchSeconds N] [-StopFile PATH] —— 結束以 CoreWindow 蓋住桌面的行程（ui.yml 使用）。
#
# windows-11-arm signs in to Windows 11's first-sign-in screens, which cover the desktop with a Windows.UI.Core.CoreWindow,
# so -actionfile refuses every click (runs 48182561185, 48219275313, 48247352015). A CoreWindow has no MainWindowTitle,
# and its owner is not named CloudExperienceHost there, so the top-level windows are enumerated directly (user32), and
# the owner of any shown, uncloaked CoreWindow outside the shell's own hosts is ended. Cloaked matters: TextInputHost's
# CoreWindow is "visible" but cloaked on every Windows 11 desktop (measured by LZFSE2-W11 on Windows 11 Home).
# windows-11-arm 登入後停在 Windows 11 的首次登入畫面，以 Windows.UI.Core.CoreWindow 蓋住桌面，-actionfile 因此拒絕每次點擊
# （run 48182561185、48219275313、48247352015）。CoreWindow 沒有 MainWindowTitle，擁有者在那裡也不叫 CloudExperienceHost，
# 所以直接（以 user32）列舉頂層視窗，凡是顯示中、未被 cloak、且不屬於殼層自身宿主的 CoreWindow，就結束其擁有者。cloak
# 很重要：每個 Windows 11 桌面上 TextInputHost 的 CoreWindow 都是「可見」但被 cloak（LZFSE2-W11 於 Windows 11 Home 實測）。
#
# Without -WatchSeconds: list the windows, end the covers, list again, and fail if one is left.
# With it: also keep ending covers every second until N seconds pass or -StopFile exists. In run 48247352015 the
# desktop was clear before the 16-minute build and covered (pid 9124) when the replays began, so a single pass before
# the build is not enough; ui.yml runs this in the background while test_ui.zsh replays.
# 不加 -WatchSeconds：列出視窗、結束蓋住桌面者、再列一次，仍有則失敗。
# 加上它：之後每秒再結束一次，直到 N 秒過去或 -StopFile 出現。run 48247352015 中，16 分鐘的建置之前桌面是乾淨的，
# 重放開始時卻被蓋住（pid 9124），所以建置前清一次不夠；ui.yml 在 test_ui.zsh 重放期間於背景執行本腳本。
#
# The first-sign-in privacy screen is also turned off by policy. / 首次登入的隱私權畫面另以原則關閉。
param([int]$WatchSeconds = 0, [string]$StopFile = '')
$ErrorActionPreference = 'Stop'

Add-Type -TypeDefinition @'
using System; using System.Collections.Generic; using System.Runtime.InteropServices; using System.Text;
public static class TopWindows {
  delegate bool EnumProc(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc f, IntPtr l);
  [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("dwmapi.dll")] static extern int DwmGetWindowAttribute(IntPtr h, int a, out int v, int n);
  [StructLayout(LayoutKind.Sequential)] struct POINT { public int X; public int Y; }
  [DllImport("user32.dll")] static extern IntPtr WindowFromPoint(POINT p);
  [DllImport("user32.dll")] static extern IntPtr GetAncestor(IntPtr h, uint flags);
  [DllImport("user32.dll")] static extern int GetSystemMetrics(int index);
  // What a click would hit: the root window under each point of a 12 x 9 grid over the primary screen, as
  // -actionfile checks it. Run 48252857732 showed why: the CoreWindow that covered the app (pid 8012) never appeared
  // in EnumWindows, yet -actionfile found it under its click points.
  // 點擊會落到的視窗：主螢幕上 12 x 9 格點下的根視窗，與 -actionfile 的檢查方式相同。理由見 run 48252857732：蓋住 app
  // 的 CoreWindow（pid 8012）從未出現在 EnumWindows 裡，-actionfile 卻在它的點擊位置下找到它。
  public static List<object[]> AtPoints() {
    var r = new List<object[]>();
    var seen = new HashSet<IntPtr>();
    int w = GetSystemMetrics(0), h = GetSystemMetrics(1);   // SM_CXSCREEN, SM_CYSCREEN
    for (int i = 0; i < 12; i++) for (int j = 0; j < 9; j++) {
      var p = new POINT { X = w * (2 * i + 1) / 24, Y = h * (2 * j + 1) / 18 };
      var hw = WindowFromPoint(p);
      if (hw == IntPtr.Zero) continue;
      var root = GetAncestor(hw, 2);   // GA_ROOT
      if (root == IntPtr.Zero) root = hw;
      if (!seen.Add(root)) continue;
      var c = new StringBuilder(256); GetClassName(root, c, 256);
      var t = new StringBuilder(256); GetWindowText(root, t, 256);
      uint pid; GetWindowThreadProcessId(root, out pid);
      r.Add(new object[] { (int)pid, c.ToString(), false, t.ToString(), p.X + "," + p.Y });
    }
    return r;
  }
  public static List<object[]> List() {
    var r = new List<object[]>();
    EnumWindows((h, l) => {
      if (!IsWindowVisible(h)) return true;
      var c = new StringBuilder(256); GetClassName(h, c, 256);
      var t = new StringBuilder(256); GetWindowText(h, t, 256);
      uint pid; GetWindowThreadProcessId(h, out pid);
      int cloaked; if (DwmGetWindowAttribute(h, 14, out cloaked, 4) != 0) cloaked = 0;   // 14 = DWMWA_CLOAKED
      r.Add(new object[] { (int)pid, c.ToString(), cloaked != 0, t.ToString() });
      return true;
    }, IntPtr.Zero);
    return r;
  }
}
'@

function Show-Windows([string]$when) {
  "-- visible top-level windows $when / 可見的頂層視窗（$when）"
  foreach ($w in [TopWindows]::List()) {
    $n = (Get-Process -Id $w[0] -ErrorAction SilentlyContinue).ProcessName
    "{0,7} {1,-26} {2,-34} {3,-7} {4}" -f $w[0], $n, $w[1], $(if ($w[2]) { 'cloaked' } else { 'shown' }), $w[3]
  }
  "-- under the screen's grid points $when / 螢幕格點下的視窗（$when）"
  foreach ($w in [TopWindows]::AtPoints()) {
    $n = (Get-Process -Id $w[0] -ErrorAction SilentlyContinue).ProcessName
    "{0,7} {1,-26} {2,-34} at {3,-9} {4}" -f $w[0], $n, $w[1], $w[4], $w[3]
  }
}

# The shell's own hosts own CoreWindows on every desktop; they are left alone.
# 殼層自身的宿主在每個桌面上都擁有 CoreWindow，不動它們。
$shell = 'explorer.exe', 'ShellExperienceHost.exe', 'StartMenuExperienceHost.exe', 'SearchHost.exe', 'TextInputHost.exe'
# A cover is a CoreWindow outside the shell's hosts that is either listed as shown and uncloaked, or under a point a
# click could hit. Each owning process is reported once.
# 蓋住桌面者：殼層宿主以外的 CoreWindow，列舉時為顯示中且未被 cloak，或位於點擊可能落到的格點下。每個擁有行程只回報一次。
function Get-Cover {
  $pids = @{}
  foreach ($w in @([TopWindows]::List()) + @([TopWindows]::AtPoints())) {
    if ($w[1] -ne 'Windows.UI.Core.CoreWindow' -or $w[2] -or $pids.ContainsKey($w[0])) { continue }
    $pids[$w[0]] = $true
    $p = Get-CimInstance Win32_Process -Filter "ProcessId=$($w[0])"
    if ($p -and $p.Name -notin $shell) { $p }
  }
}
function Stop-Cover {
  foreach ($p in Get-Cover) {
    "{0} ending / 結束：{1} {2} {3}" -f (Get-Date -Format o), $p.ProcessId, $p.Name, $p.CommandLine
    Stop-Process -Id $p.ProcessId -Force -ErrorAction Continue
  }
}

Show-Windows "before"
$k = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\OOBE'
New-Item -Path $k -Force | Out-Null
New-ItemProperty -Path $k -Name DisablePrivacyExperience -PropertyType DWord -Value 1 -Force | Out-Null
Stop-Cover
Start-Sleep -Seconds 3
Show-Windows "after"
$left = Get-Cover
if ($left) { throw "a shown CoreWindow is still there / 仍有顯示中的 CoreWindow：$(($left | ForEach-Object { '{0} {1}' -f $_.ProcessId, $_.Name }) -join ', ')" }

if ($WatchSeconds -gt 0) {
  "-- watching for $WatchSeconds s / 監看 $WatchSeconds 秒"
  $end = (Get-Date).AddSeconds($WatchSeconds)
  while ((Get-Date) -lt $end -and -not ($StopFile -and (Test-Path $StopFile))) {
    Stop-Cover
    Start-Sleep -Seconds 1
  }
  Show-Windows "at the end of the watch"
}
