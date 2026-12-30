# Helpers for live.ps1: starts the real app on a real desktop, looks at its windows and takes pictures of the screen.
$ErrorActionPreference = 'Stop'
$Root = Resolve-Path "$PSScriptRoot/../../.."; $Out = "$Root/build/live"; $Exe = "$Root/build/windows/win-x64/Vinyl/Vinyl.exe"
New-Item -ItemType Directory -Force $Out | Out-Null
$script:Failed = 0; $script:Started = @()
Add-Type -AssemblyName System.Drawing, System.Windows.Forms
Add-Type @'
using System; using System.Collections.Generic; using System.Runtime.InteropServices; using System.Text;
public static class Win {
  public delegate bool Each(IntPtr h, IntPtr l);
  [StructLayout(LayoutKind.Sequential)] public struct Rect { public int Left, Top, Right, Bottom; }
  [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
  [DllImport("user32.dll")] static extern bool EnumWindows(Each e, IntPtr l);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out Rect r);
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool MoveWindow(IntPtr h, int x, int y, int w, int hh, bool p);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int c);
  [DllImport("user32.dll")] public static extern void keybd_event(byte k, byte s, uint f, UIntPtr e);
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] public static extern void mouse_event(uint f, int x, int y, uint d, UIntPtr e);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder t, int n);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder t, int n);
  public static string Title(IntPtr h) { var b = new StringBuilder(512); GetWindowText(h, b, 512); return b.ToString(); }
  public static string Class(IntPtr h) { var b = new StringBuilder(256); GetClassName(h, b, 256); return b.ToString(); }
  /// Visible top-level windows from front to back. pid 0 means all.
  public static IntPtr[] Of(uint pid) { var l = new List<IntPtr>(); EnumWindows((h, _) => { uint p; GetWindowThreadProcessId(h, out p); if ((pid == 0 || p == pid) && IsWindowVisible(h)) l.Add(h); return true; }, IntPtr.Zero); return l.ToArray(); }
  public static bool OnScreen(IntPtr h, int wide) { Rect r; GetWindowRect(h, out r); return r.Right - r.Left >= wide && r.Left >= 0 && r.Top >= 0; }
  /// Presses keys together: Keys(0x11, 0x12, 0x4C) is Ctrl+Alt+L.
  public static void Keys(params byte[] k) { foreach (var x in k) keybd_event(x, 0, 0, UIntPtr.Zero); System.Threading.Thread.Sleep(60); Array.Reverse(k); foreach (var x in k) keybd_event(x, 0, 2, UIntPtr.Zero); }
  public static void Click(int x, int y) { SetCursorPos(x, y); System.Threading.Thread.Sleep(80); mouse_event(2, 0, 0, 0, UIntPtr.Zero); mouse_event(4, 0, 0, 0, UIntPtr.Zero); }
}
'@
[Win]::SetProcessDPIAware() | Out-Null

function Check($what, $ok, $more = '') { if ($ok) { "  ok    $what" } else { $script:Failed++; "  FAIL  $what $more" } }
function Until($seconds, [scriptblock]$test) { $end = (Get-Date).AddSeconds($seconds); while ((Get-Date) -lt $end) { if (& $test) { return $true }; Start-Sleep -Milliseconds 200 }; return $false }
# A picture of the whole screen, in build/live.
function Picture($name) {
  $b = [System.Windows.Forms.SystemInformation]::VirtualScreen; $p = New-Object System.Drawing.Bitmap $b.Width, $b.Height
  $g = [System.Drawing.Graphics]::FromImage($p); $g.CopyFromScreen($b.Left, $b.Top, 0, 0, $p.Size); $g.Dispose(); $p.Save("$Out/$name.png"); return $p
}
# How bright a small square of a picture is, from 0 to 255.
function Brightness($picture, $x, $y) { $s = 0; foreach ($i in 0..4) { foreach ($j in 0..4) { $c = $picture.GetPixel($x + $i, $y + $j); $s += ($c.R + $c.G + $c.B) / 3 } }; return $s / 25 }
# Starts the app with its own data folder. $settings is the text of state.json, $env a table of NAME_... values.
function StartApp($name, $settings = '{}', $env = @{}) {
  $data = "$Out/data-$name"; Remove-Item -Recurse -Force $data -ErrorAction Ignore; New-Item -ItemType Directory -Force $data | Out-Null
  [IO.File]::WriteAllText("$data/state.json", $settings); $env['VINYL_DATA'] = $data
  foreach ($k in $env.Keys) { Set-Item "env:$k" $env[$k] }
  $p = Start-Process $Exe -PassThru
  foreach ($k in $env.Keys) { Remove-Item "env:$k" }
  $script:Started += $p; $p | Add-Member Data $data; return $p
}
# Draws one screen of the app into build/live/<name>.png through VINYL_SNAPSHOT.
function Snapshot($name, $settings = '{}', $env = @{}) {
  $env['VINYL_SNAPSHOT'] = "$Out/$name.png"; $p = StartApp $name $settings $env
  if (-not $p.WaitForExit(40000)) { $p.Kill() }
  Check "picture $name" ((Test-Path "$Out/$name.png") -and (Get-Item "$Out/$name.png").Length -gt 1500)
}
# Copies the icon next to the clock, as the app drew it, into build/live/<name>.png.
function TrayPicture($p, $name) { Check "icon $name" (Test-Path "$($p.Data)/tray.png"); Copy-Item "$($p.Data)/tray.png" "$Out/$name.png" -ErrorAction Ignore }
# What a person does: opens the app with no test settings, and opens it again while it runs.
function LikeAPerson([switch]$NoPanel) {
  $home1 = "$env:APPDATA/Vinyl"; $p = Start-Process $Exe -PassThru; $script:Started += $p
  Check 'starts with its real data folder' ((Until 20 { (Test-Path "$home1/log.txt") -and (Select-String -Path "$home1/log.txt" -Pattern 'started' -Quiet) }) -and -not $p.HasExited)
  Start-Sleep 2; $q = Start-Process $Exe -PassThru; $script:Started += $q
  Check 'a second copy gives way to the first' ($q.WaitForExit(15000) -and -not $p.HasExited)
  if (-not $NoPanel) {
    Start-Sleep 3; Picture 'like-a-person' | Out-Null # late enough to see a panel that closes again at once
    Check 'and the first one shows itself' ([bool]([Win]::Of($p.Id) | Where-Object { [Win]::Title($_) -eq 'Vinyl' -and [Win]::OnScreen($_, 200) }))
  }
  $bad = Select-String -Path "$home1/log.txt" -Pattern 'unhandled|fatal'; Check 'no errors in its log' (-not $bad) "$bad"
  StopApp $p
}
function OpenNotepad($x, $y, $w, $h) {
  $old = [Win]::Of(0); Start-Process notepad.exe; $script:np = [IntPtr]::Zero
  Until 20 { $script:np = [Win]::Of(0) | Where-Object { $_ -notin $old -and [Win]::Class($_) -eq 'Notepad' } | Select-Object -First 1; $script:np } | Out-Null
  if (-not $script:np -or $script:np -eq [IntPtr]::Zero) { throw 'Notepad did not open' }
  [Win]::MoveWindow($script:np, $x, $y, $w, $h, $true) | Out-Null; Start-Sleep -Milliseconds 500; return $script:np
}
# Alt lets a program that is not in front bring a window to the front.
function Front($h) { [Win]::keybd_event(0x12, 0, 0, [UIntPtr]::Zero); [Win]::SetForegroundWindow($h) | Out-Null; [Win]::keybd_event(0x12, 0, 2, [UIntPtr]::Zero); Start-Sleep -Milliseconds 600 }
function StopApp($p) { if (-not $p.HasExited) { $p.Kill(); $p.WaitForExit() } }
# Call it last.
function Finish {
  foreach ($p in $script:Started) { StopApp $p }
  Get-ChildItem $Out -Recurse -Filter log.txt | ForEach-Object { $bad = Select-String -Path $_ -Pattern 'unhandled|fatal'; if ($bad) { $script:Failed++; "  FAIL  errors in $($_.FullName)"; Get-Content $_ | Select-Object -First 30 } }
  if ($script:Failed) { "$($script:Failed) failed"; exit 1 }; 'Everything passed'; exit 0
}
