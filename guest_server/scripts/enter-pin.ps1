# Real PIN box. Characters are delivered into the Windows Security dialog
# only when you press Enter. Nothing here types a PIN by itself.
$ErrorActionPreference = "Continue"
if ([Threading.Thread]::CurrentThread.ApartmentState -ne "STA") {
  Start-Process powershell.exe -ArgumentList @("-sta","-NoProfile","-ExecutionPolicy","Bypass","-File",$PSCommandPath)
  exit 0
}
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Text;
using System.Windows.Forms;
public class PinEntry : Form {
  delegate bool EnumProc(IntPtr h, IntPtr l);
  static EnumProc hold;
  static IntPtr target;
  TextBox box;
  Label state;
  bool placed;
  bool sent;
  int misses;
  static IntPtr pinned;
  static byte[] code = new byte[]{83,72,131,236,32,72,137,203,72,139,11,139,83,16,76,139,67,24,69,49,201,72,139,67,8,255,208,72,131,196,32,91,49,192,195};
  [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc lp, IntPtr l);
  [DllImport("user32.dll")] static extern int GetClassName(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] static extern int GetWindowThreadProcessId(IntPtr h, out int pid);
  [DllImport("kernel32.dll", CharSet=CharSet.Unicode)] static extern IntPtr GetModuleHandle(string n);
  [DllImport("kernel32.dll", CharSet=CharSet.Unicode)] static extern IntPtr LoadLibrary(string n);
  [DllImport("kernel32.dll", CharSet=CharSet.Ansi)] static extern IntPtr GetProcAddress(IntPtr m, string n);
  [DllImport("kernel32.dll")] static extern IntPtr OpenProcess(uint a, bool i, int pid);
  [DllImport("kernel32.dll")] static extern IntPtr VirtualAllocEx(IntPtr p, IntPtr a, UIntPtr s, uint t, uint pr);
  [DllImport("kernel32.dll")] static extern bool WriteProcessMemory(IntPtr p, IntPtr a, byte[] b, UIntPtr s, out UIntPtr w);
  [DllImport("kernel32.dll")] static extern IntPtr CreateRemoteThread(IntPtr p, IntPtr a, UIntPtr s, IntPtr start, IntPtr param, uint f, out uint id);
  [DllImport("kernel32.dll")] static extern uint WaitForSingleObject(IntPtr h, uint ms);
  [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
  [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int cx, int cy, uint flags);
  [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr h, int cmd);
  [DllImport("user32.dll")] static extern bool IsWindow(IntPtr h);
  [DllImport("kernel32.dll")] static extern IntPtr GetConsoleWindow();
  [DllImport("kernel32.dll")] static extern bool FreeConsole();
  public struct RECT { public int L,T,R,B; }
  static IntPtr[] seen = new IntPtr[16];
  static int seenCount;
  static bool IsPin(IntPtr h) {
    StringBuilder c=new StringBuilder(256), t=new StringBuilder(256);
    GetClassName(h,c,256); GetWindowText(h,t,256);
    if (c.ToString()!="Credential Dialog Xaml Host" && t.ToString().IndexOf("Windows Security")<0) return false;
    RECT r; if (!GetWindowRect(h,out r)) return false;
    int w=r.R-r.L, ht=r.B-r.T;
    return w>=80 && ht>=80 && w<=1600 && ht<=1200;
  }
  static bool Remembered(IntPtr h) {
    for (int i=0;i<seenCount;) {
      if (!IsWindow(seen[i])) { seen[i]=seen[--seenCount]; seen[seenCount]=IntPtr.Zero; continue; }
      if (seen[i]==h) return true;
      i++;
    }
    return false;
  }
  static void Remember(IntPtr h) {
    if (h==IntPtr.Zero || Remembered(h) || seenCount>=16) return;
    seen[seenCount++]=h;
  }
  static bool One(IntPtr h, IntPtr l) {
    if (target!=IntPtr.Zero || Remembered(h) || !IsPin(h)) return true;
    target=h;
    return true;
  }
  static bool Collect(IntPtr h, IntPtr l) {
    if (IsPin(h)) Remember(h);
    return true;
  }
  public static void HideConsole() {
    IntPtr h=GetConsoleWindow();
    if (h!=IntPtr.Zero) ShowWindow(h, 0);
    FreeConsole();
  }
  void BringFront(bool move) {
    if (!IsHandleCreated) return;
    uint flags=0x0041;
    int x=0, y=0;
    if (move && target!=IntPtr.Zero) {
      RECT r;
      if (GetWindowRect(target, out r)) {
        int dw=r.R-r.L, dh=r.B-r.T;
        x=r.L + Math.Max(0, (dw - Width) / 2);
        y=r.T + Math.Max(0, (dh - Height) / 2);
      }
    } else {
      flags |= 0x0002;
    }
    SetWindowPos(Handle, new IntPtr(-1), x, y, 0, 0, flags);
    SetForegroundWindow(Handle);
    Activate();
    box.Focus();
  }
  static bool Post(uint msg, long wparam) {
    if (target==IntPtr.Zero) return false;
    int pid; GetWindowThreadProcessId(target, out pid);
    LoadLibrary("user32.dll");
    IntPtr post=GetProcAddress(GetModuleHandle("user32.dll"), "PostMessageW");
    IntPtr proc=OpenProcess(0x043A, false, pid);
    if (proc==IntPtr.Zero || post==IntPtr.Zero) return false;
    IntPtr mem=VirtualAllocEx(proc, IntPtr.Zero, (UIntPtr)0x200, 0x3000, 0x40);
    if (mem==IntPtr.Zero){ CloseHandle(proc); return false; }
    UIntPtr wr;
    if (!WriteProcessMemory(proc, mem, code, (UIntPtr)code.Length, out wr)){ CloseHandle(proc); return false; }
    byte[] block=new byte[0x20];
    Array.Copy(BitConverter.GetBytes(target.ToInt64()),0,block,0,8);
    Array.Copy(BitConverter.GetBytes(post.ToInt64()),0,block,8,8);
    Array.Copy(BitConverter.GetBytes(msg),0,block,0x10,4);
    Array.Copy(BitConverter.GetBytes(wparam),0,block,0x18,8);
    IntPtr param=new IntPtr(mem.ToInt64()+0x80);
    if (!WriteProcessMemory(proc, param, block, (UIntPtr)block.Length, out wr)){ CloseHandle(proc); return false; }
    uint tid; IntPtr th=CreateRemoteThread(proc, IntPtr.Zero, UIntPtr.Zero, mem, param, 0, out tid);
    if (th==IntPtr.Zero){ CloseHandle(proc); return false; }
    uint wait=WaitForSingleObject(th, 3000);
    CloseHandle(th); CloseHandle(proc);
    return wait==0;
  }
  public PinEntry() {
    Text="Enter CAC PIN";
    FormBorderStyle=FormBorderStyle.FixedDialog;
    StartPosition=FormStartPosition.Manual;
    ControlBox=false;
    MaximizeBox=false; MinimizeBox=false;
    ClientSize=new System.Drawing.Size(420, 160);
    TopMost=true;
    FormClosing += OnClosing;
    var label=new Label();
    label.Text="Type your CAC PIN and press Enter. It is sent to the Army sign-in dialog. Cancel sends nothing.";
    label.SetBounds(16,16,388,48);
    Controls.Add(label);
    box=new TextBox();
    box.UseSystemPasswordChar=true;
    box.Font=new System.Drawing.Font(Font.FontFamily, 18f);
    box.SetBounds(16,72,388,36);
    box.KeyDown += OnKey;
    Controls.Add(box);
    var ok=new Button(); ok.Text="Enter"; ok.SetBounds(220,116,88,32); ok.Click += delegate { Submit(); };
    var cancel=new Button(); cancel.Text="Cancel"; cancel.SetBounds(316,116,88,32); cancel.Click += delegate { box.Clear(); };
    Controls.Add(ok); Controls.Add(cancel);
    AcceptButton=ok;
    state=new Label(); state.SetBounds(16,120,190,24); state.Text="Waiting for the sign-in dialog.";
    Controls.Add(state);
    hold=Collect; EnumWindows(hold, IntPtr.Zero);
    var timer=new Timer(); timer.Interval=500; timer.Tick += delegate { Look(); }; timer.Start();
  }
  void OnClosing(object sender, FormClosingEventArgs e) {
    e.Cancel=true;
    box.Clear();
    Hide();
  }
  bool StillThere(IntPtr h) {
    if (h==IntPtr.Zero || !IsWindow(h)) return false;
    RECT r; if (!GetWindowRect(h, out r)) return false;
    int w=r.R-r.L, ht=r.B-r.T;
    return w>=80 && ht>=80 && w<=1600 && ht<=1200;
  }
  void Dismiss() {
    pinned=IntPtr.Zero; target=IntPtr.Zero;
    sent=false; placed=false; misses=0;
    if (Visible) Hide();
  }
  void Look() {
    HideConsole();
    if (pinned!=IntPtr.Zero) {
      if (StillThere(pinned)) {
        misses=0; target=pinned;
        if (!Visible) Show();
        BringFront(!placed);
        placed=true;
        if (!sent) state.Text="Sign-in dialog is ready.";
        return;
      }
      misses++;
      if (misses<2) return;
      Dismiss();
      return;
    }
    target=IntPtr.Zero; hold=One; EnumWindows(hold, IntPtr.Zero);
    if (target==IntPtr.Zero) {
      if (Visible) Dismiss();
      return;
    }
    pinned=target; misses=0; sent=false;
    state.Text="Sign-in dialog is ready.";
    if (!Visible) Show();
    BringFront(true);
    placed=true;
  }
  void OnKey(object sender, KeyEventArgs e) { if (e.KeyCode==Keys.Return) { Submit(); e.SuppressKeyPress=true; } }
  void Submit() {
    string pin=box.Text;
    if (pinned==IntPtr.Zero || !StillThere(pinned)) Look();
    target=pinned;
    if (target==IntPtr.Zero || string.IsNullOrEmpty(pin)) { state.Text="Dialog not ready, or PIN empty. Nothing sent."; return; }
    foreach (char ch in pin) {
      if (!Post(0x0102, ch)) { state.Text="Could not reach the sign-in dialog."; return; }
      System.Threading.Thread.Sleep(30);
    }
    if (!Post(0x0100, 0x0D) || !Post(0x0101, 0x0D)) {
      state.Text="Could not reach the sign-in dialog.";
      return;
    }
    Remember(pinned);
    pinned=IntPtr.Zero; target=IntPtr.Zero;
    sent=false; placed=false; misses=0;
    box.Clear();
    if (Visible) Hide();
  }
}
'@ -ReferencedAssemblies System.Windows.Forms,System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()
[PinEntry]::HideConsole()
$f = New-Object PinEntry
$ctx = New-Object System.Windows.Forms.ApplicationContext
[System.Windows.Forms.Application]::Run($ctx)
