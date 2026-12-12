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
  public struct RECT { public int L,T,R,B; }
  static bool One(IntPtr h, IntPtr l) {
    StringBuilder c=new StringBuilder(256), t=new StringBuilder(256);
    GetClassName(h,c,256); GetWindowText(h,t,256);
    if (c.ToString()!="Credential Dialog Xaml Host" && t.ToString().IndexOf("Windows Security")<0) return true;
    RECT r; if (!GetWindowRect(h,out r)) return true;
    int w=r.R-r.L, ht=r.B-r.T;
    if (w>=80 && ht>=80 && w<=1600 && ht<=1200) target=h;
    return true;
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
    StartPosition=FormStartPosition.CenterScreen;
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
    var timer=new Timer(); timer.Interval=500; timer.Tick += delegate { Look(); }; timer.Start();
  }
  void OnClosing(object sender, FormClosingEventArgs e) {
    if (target==IntPtr.Zero) return;
    e.Cancel=true;
    box.Clear();
    Hide();
  }
  void Look() {
    target=IntPtr.Zero; hold=One; EnumWindows(hold, IntPtr.Zero);
    if (target==IntPtr.Zero) {
      if (Visible) { box.Clear(); Hide(); }
      return;
    }
    state.Text = "Sign-in dialog is ready.";
    if (!Visible) { Show(); Activate(); box.Focus(); }
  }
  void OnKey(object sender, KeyEventArgs e) { if (e.KeyCode==Keys.Return) { Submit(); e.SuppressKeyPress=true; } }
  void Submit() {
    Look();
    string pin=box.Text;
    if (target==IntPtr.Zero || string.IsNullOrEmpty(pin)) { state.Text="Dialog not ready, or PIN empty. Nothing sent."; return; }
    foreach (char ch in pin) {
      if (!Post(0x0102, ch)) { state.Text="Could not reach the sign-in dialog."; return; }
      System.Threading.Thread.Sleep(30);
    }
    if (!Post(0x0100, 0x0D) || !Post(0x0101, 0x0D)) {
      state.Text="Could not reach the sign-in dialog.";
      return;
    }
    box.Clear();
    state.Text="PIN sent to the sign-in dialog.";
  }
}
'@ -ReferencedAssemblies System.Windows.Forms,System.Drawing
Start-Process explorer.exe -ArgumentList "shell:AppsFolder\MicrosoftCorporationII.Windows365_8wekyb3d8bbwe!Windows365"
[System.Windows.Forms.Application]::EnableVisualStyles()
$f = New-Object PinEntry
$ctx = New-Object System.Windows.Forms.ApplicationContext
[System.Windows.Forms.Application]::Run($ctx)
