using System.Diagnostics;

class PinLaunch {
    static void Main() {
        var start = new ProcessStartInfo();
        start.FileName = "powershell.exe";
        start.Arguments = "-sta -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File C:\\ir\\enter-pin.ps1";
        start.UseShellExecute = false;
        start.CreateNoWindow = true;
        start.WindowStyle = ProcessWindowStyle.Hidden;
        Process.Start(start);
    }
}
