# Draws the cloaked Windows App CAC PIN dialog into a normal window.
# CredentialUIBroker does not paint that dialog into RemoteApp, so FreeRDP
# receives an empty window. This process captures the dialog and shows the
# capture. It does not type a PIN and it has no button that submits one.
# Keystrokes still go to the real dialog, which stays focused.
$ErrorActionPreference = "Continue"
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
if (-not $createdNew) { exit 0 }

function Publish([string]$msg) {
  Set-Content -Path $status -Value $msg -Encoding UTF8
  try { Set-Content -Path "\\tsclient\wb\draw-pin-status.txt" -Value $msg -Encoding UTF8 } catch {}
}
Publish "starting"
try {
  Start-Process explorer.exe -ArgumentList "shell:AppsFolder\MicrosoftCorporationII.Windows365_8wekyb3d8bbwe!Windows365"
  Add-Content $status "windows-app-started"
} catch {
  Add-Content $status "windows-app-error $($_.Exception.Message)"
}

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
$code = @'
using System;
using System.Drawing;
using System.Runtime.InteropServices;
using System.Text;
using System.Windows.Forms;
public class DrawPin : Form {
  IntPtr target;
  PictureBox box;
  Timer timer;
  int misses;
  int ticks;
  EnumProc enumProc;
  IntPtr enumBest;
  int enumArea;
  delegate bool EnumProc(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc lp, IntPtr l);
  [DllImport("user32.dll")] static extern int GetClassName(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] static extern bool IsWindow(IntPtr h);
  [DllImport("user32.dll")] static extern bool PrintWindow(IntPtr h, IntPtr hdc, uint flags);
  [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
  [DllImport("kernel32.dll")] static extern IntPtr GetConsoleWindow();
  [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr h, int n);
  public struct RECT { public int L,T,R,B; }
  public static string State = "init";
  TextBox pinBox;
  [DllImport("user32.dll")] static extern void keybd_event(byte vk, byte scan, uint flags, System.UIntPtr extra);
  [DllImport("user32.dll")] static extern short VkKeyScan(char ch);
  public DrawPin() {
    enumProc = EnumOne;
    Text = "CAC PIN";
    FormBorderStyle = FormBorderStyle.FixedToolWindow;
    StartPosition = FormStartPosition.Manual;
    ShowInTaskbar = true;
    TopMost = true;
    BackColor = Color.White;
    Location = new Point(80, 80);
    ClientSize = new Size(420, 260);
    box = new PictureBox();
    box.Dock = DockStyle.Top;
    box.Height = 220;
    box.SizeMode = PictureBoxSizeMode.Zoom;
    box.BackColor = Color.White;
    Controls.Add(box);
    pinBox = new TextBox();
    pinBox.UseSystemPasswordChar = true;
    pinBox.Dock = DockStyle.Bottom;
    pinBox.Font = new Font(Font.FontFamily, 16f);
    pinBox.KeyPress += OnPinKey;
    pinBox.KeyDown += OnPinKeyDown;
    Controls.Add(pinBox);
    IntPtr con = GetConsoleWindow();
    if (con != IntPtr.Zero) ShowWindow(con, 0);
    timer = new Timer();
    timer.Interval = 120;
    timer.Tick += delegate { Tick(); };
    timer.Start();
  }
  protected override bool ShowWithoutActivation { get { return false; } }
  void Tap(byte vk, bool shift) {
    if (target == IntPtr.Zero) return;
    SetForegroundWindow(target);
    if (shift) keybd_event(0x10, 0, 0, System.UIntPtr.Zero);
    keybd_event(vk, 0, 0, System.UIntPtr.Zero);
    keybd_event(vk, 0, 2, System.UIntPtr.Zero);
    if (shift) keybd_event(0x10, 0, 2, System.UIntPtr.Zero);
  }
  void OnPinKey(object sender, KeyPressEventArgs e) {
    if (e.KeyChar == (char)8 || e.KeyChar == (char)13) return;
    short vk = VkKeyScan(e.KeyChar);
    if (vk == -1) return;
    Tap((byte)(vk & 0xff), (vk & 0x100) != 0);
  }
  void OnPinKeyDown(object sender, KeyEventArgs e) {
    if (target == IntPtr.Zero || pinBox.TextLength == 0) return;
    if (e.KeyCode == Keys.Back) Tap(0x08, false);
    if (e.KeyCode == Keys.Return) Tap(0x0D, false);
  }
  bool EnumOne(IntPtr h, IntPtr l) {
    if (h == Handle) return true;
    StringBuilder cls = new StringBuilder(256);
    GetClassName(h, cls, 256);
    string c = cls.ToString();
    StringBuilder title = new StringBuilder(256);
    GetWindowText(h, title, 256);
    string t = title.ToString();
    bool pin = c == "Credential Dialog Xaml Host" || t.IndexOf("Windows Security") >= 0;
    if (!pin) return true;
    if (t.IndexOf("CAC PIN") >= 0) return true;
    RECT r;
    if (!GetWindowRect(h, out r)) return true;
    int w = r.R - r.L, ht = r.B - r.T;
    if (w < 80 || ht < 80 || w > 1200 || ht > 1000) return true;
    int area = w * ht;
    if (area > enumArea) { enumArea = area; enumBest = h; }
    return true;
  }
  IntPtr FindPin() {
    enumBest = IntPtr.Zero;
    enumArea = 0;
    EnumWindows(enumProc, IntPtr.Zero);
    return enumBest;
  }
  int Ink(Bitmap bmp) {
    int n = 0;
    for (int y = 0; y < bmp.Height; y += 6) {
      for (int x = 0; x < bmp.Width; x += 6) {
        Color c = bmp.GetPixel(x, y);
        if (c.R > 8 || c.G > 8 || c.B > 8) n++;
      }
    }
    return n;
  }
  Bitmap GrabPin(IntPtr h, int w, int ht) {
    Bitmap best = null;
    int bestInk = 0;
    uint[] flags = new uint[] { 2, 0, 1 };
    foreach (uint flag in flags) {
      Bitmap bmp = new Bitmap(w, ht);
      bool ok;
      using (Graphics g = Graphics.FromImage(bmp)) {
        IntPtr hdc = g.GetHdc();
        ok = PrintWindow(h, hdc, flag);
        g.ReleaseHdc(hdc);
      }
      int ink = ok ? Ink(bmp) : 0;
      if (ink > bestInk) {
        if (best != null) best.Dispose();
        best = bmp;
        bestInk = ink;
      } else {
        bmp.Dispose();
      }
    }
    State = "capture ink=" + bestInk;
    return best;
  }
  void Tick() {
    try {
      IntPtr h = FindPin();
      if (h == IntPtr.Zero || !IsWindow(h)) {
        misses++;
        if (misses > 8 && Visible) Hide();
        if (misses == 8) State = "waiting";
        target = IntPtr.Zero;
        return;
      }
      misses = 0;
      target = h;
      RECT r;
      if (!GetWindowRect(h, out r)) return;
      int w = r.R - r.L, ht = r.B - r.T;
      Bitmap bmp = GrabPin(h, w, ht);
      int ink = bmp == null ? 0 : Ink(bmp);
      if (!Visible) {
        Show();
        pinBox.Focus();
      }
      if (ink >= 8 && bmp != null) {
        if (ClientSize.Width != w || ClientSize.Height != ht) ClientSize = new Size(w, Math.Min(ht, 640));
        Image old = box.Image;
        box.Image = bmp;
        if (old != null) old.Dispose();
      } else if (bmp != null) {
        bmp.Dispose();
      }
      ticks++;
      State = "showing " + w + "x" + ht + " ink=" + ink;
      if (ticks == 1 || ticks % 8 == 0) {
        try { System.IO.File.WriteAllText("C:\\ir\\draw-pin-status.txt", State); } catch {}
        try { System.IO.File.WriteAllText("\\\\tsclient\\wb\\draw-pin-status.txt", State); } catch {}
      }
    } catch (Exception ex) {
      State = "err " + ex.Message;
    }
  }
}
'@
try {
  Add-Type -TypeDefinition $code -ReferencedAssemblies System.Windows.Forms,System.Drawing -ErrorAction Stop
} catch {
  Publish ($_ | Out-String)
  exit 1
}
$f = New-Object DrawPin
Publish "watcher-ready"
$f.Show()
$f.Hide()
[System.Windows.Forms.Application]::Run()
