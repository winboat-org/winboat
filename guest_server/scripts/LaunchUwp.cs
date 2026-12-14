using System;
using System.Diagnostics;
using System.Runtime.InteropServices;

// RemoteApp publishes one program. explorer.exe with shell:AppsFolder is that
// program, so the user gets an Explorer window and the packaged app never
// becomes the session window. This process activates the AUMID directly and
// stays alive until that app exits, which keeps the RemoteApp session up.

[ComImport, Guid("2E941141-7F97-4756-BA1D-9DECDE894A3D"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IApplicationActivationManager
{
    int ActivateApplication(
        [MarshalAs(UnmanagedType.LPWStr)] string appUserModelId,
        [MarshalAs(UnmanagedType.LPWStr)] string arguments,
        int options,
        out uint processId);

    int ActivateForFile(
        [MarshalAs(UnmanagedType.LPWStr)] string appUserModelId,
        IntPtr itemArray,
        [MarshalAs(UnmanagedType.LPWStr)] string verb,
        out uint processId);

    int ActivateForProtocol(
        [MarshalAs(UnmanagedType.LPWStr)] string appUserModelId,
        IntPtr itemArray,
        out uint processId);
}

class LaunchUwp
{
    [STAThread]
    static int Main(string[] args)
    {
        string aumid = null;
        int i;
        for (i = 0; i < args.Length; i++)
        {
            string candidate = args[i].Trim().Trim('"');
            if (candidate.IndexOf('!') >= 0)
                aumid = candidate;
        }
        if (aumid == null)
            return 1;

        try
        {
            Type managerType = Type.GetTypeFromCLSID(new Guid("45BA127D-10A8-46EA-8AB7-56EA9078943C"));
            if (managerType == null)
                return 2;
            object instance = Activator.CreateInstance(managerType);
            IApplicationActivationManager manager = (IApplicationActivationManager)instance;
            uint processId;
            int hr = manager.ActivateApplication(aumid, null, 0, out processId);
            if (hr < 0)
                return 3;
            try
            {
                Process.GetProcessById((int)processId).WaitForExit();
            }
            catch (ArgumentException)
            {
            }
            return 0;
        }
        catch
        {
            return 3;
        }
    }
}
