# Puts the real Windows Security CAC PIN dialog on screen.
# It does not draw a picture of the dialog, and it does not type or submit a PIN.
$ErrorActionPreference = "SilentlyContinue"
if ([Threading.Thread]::CurrentThread.ApartmentState -ne "STA") {
  Start-Process powershell.exe -ArgumentList @(
    "-sta","-NoProfile","-WindowStyle","Hidden","-ExecutionPolicy","Bypass","-File",$PSCommandPath
  )
  exit 0
}

$dest = "C:\ir\draw-pin.ps1"
$status = "C:\ir\draw-pin-status.txt"
New-Item -ItemType Directory -Force -Path "C:\ir" | Out-Null
if ($PSCommandPath -and ($PSCommandPath -ne $dest) -and (Test-Path -LiteralPath $PSCommandPath)) {
  Copy-Item -Force -LiteralPath $PSCommandPath -Destination $dest
}

$createdNew = $false
$mtx = New-Object System.Threading.Mutex($true, "Local\WinBoatDrawPin", [ref]$createdNew)
if (-not $createdNew) { Publish "mutex-blocked"; exit 0 }

function Publish([string]$msg) {
  Set-Content -Path $status -Value $msg -Encoding UTF8
  try { Set-Content -Path "\\tsclient\wb\draw-pin-status.txt" -Value $msg -Encoding UTF8 } catch {}
}

schtasks.exe /Change /TN WinBoatPinWatch /DISABLE | Out-Null
schtasks.exe /End /TN WinBoatPinWatch | Out-Null
Set-Content -Path "C:\ir\pinwatch.ps1" -Value "exit 0" -Encoding ASCII

Publish "starting"
Start-Process explorer.exe -ArgumentList "shell:AppsFolder\MicrosoftCorporationII.Windows365_8wekyb3d8bbwe!Windows365"
Publish "windows-app-started"

Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class RealPin {
  delegate bool EnumProc(IntPtr h, IntPtr l);
  static EnumProc proc;
  public static IntPtr Found;
  public static int Width;
  public static int Height;
  [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc lp, IntPtr l);
  [DllImport("user32.dll")] static extern int GetClassName(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr h, int n);
  [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int cx, int cy, uint flags);
  [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] static extern int GetWindowLong(IntPtr h, int n);
  [DllImport("user32.dll")] static extern int SetWindowLong(IntPtr h, int n, int val);
  [DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int val, int cb);
  [DllImport("dwmapi.dll")] public static extern int DwmGetWindowAttribute(IntPtr hwnd, int attr, out int val, int cb);
  public struct RECT { public int L, T, R, B; }
  static bool One(IntPtr h, IntPtr l) {
    StringBuilder cls = new StringBuilder(256);
    StringBuilder title = new StringBuilder(256);
    GetClassName(h, cls, 256);
    GetWindowText(h, title, 256);
    string c = cls.ToString();
    string t = title.ToString();
    if (c != "Credential Dialog Xaml Host" && t.IndexOf("Windows Security") < 0) return true;
    RECT r;
    if (!GetWindowRect(h, out r)) return true;
    int w = r.R - r.L, ht = r.B - r.T;
    if (w < 80 || ht < 80 || w > 1400 || ht > 1000) return true;
    if (w * ht > Width * Height) { Found = h; Width = w; Height = ht; }
    return true;
  }
  public static string Reveal() {
    Found = IntPtr.Zero; Width = 0; Height = 0;
    proc = One;
    EnumWindows(proc, IntPtr.Zero);
    if (Found == IntPtr.Zero) return "waiting";
    int cloaked = 0;
    int getHr = DwmGetWindowAttribute(Found, 14, out cloaked, 4);
    int off = 0;
    int setHr = DwmSetWindowAttribute(Found, 13, ref off, 4);
    int ex = GetWindowLong(Found, -20);
    SetWindowLong(Found, -20, ex & ~0x08080020);
    ShowWindow(Found, 5);
    SetWindowPos(Found, new IntPtr(-1), 160, 120, Width, Height, 0x0040);
    SetForegroundWindow(Found);
    return "real " + Width + "x" + Height + " cloaked=" + cloaked + " get=" + getHr + " set=" + setHr;
  }
}
'@

Publish "watcher-ready"
while ($true) {
  Publish ([RealPin]::Reveal())
  Start-Sleep -Milliseconds 400
}
