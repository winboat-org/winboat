---
cursor:
  subagentId: "bc-ddbe4db9-d8cd-539c-a104-b8127a845b61"
---

# CAC passthrough status (zorin-uber)

Written Saturday, Dec 12, 2026, about 10:56 AM ET.

`/cursor/stores/self` is not mounted on this machine. This file is the status copy in the WinBoat checkout. The same note is at `/home/melchior/.local/state/cursor/agent-stores/cursor_agent_stores/bc-30215200-ccea-4309-95dc-7a21f9584bba/files/docs/cac-passthrough.md`.

## PIN prompt

Yes. A real Windows Security PIN dialog is on the Zorin desktop right now.

- Host window title: `Windows Security`
- Guest window class: `Credential Dialog Xaml Host`
- It came from `certutil -scinfo` inside a WinBoat RemoteApp whose FreeRDP command included `/smartcard`
- The SCR3310 had the card inserted. Guest ATR matched the host: `3B 7D 96 00 00 80 31 80 65 B0 75 49 17 0F 83 00 90 00`
- No PIN was typed. Nothing was submitted. Cancel or Escape dismisses it. Do not click OK on an empty PIN.

The WinBoat container is still running, and the FreeRDP session holding that dialog is still running. Leave both alone if you want the prompt to stay.

## What was wrong

Two separate mechanisms exist:

1. **FreeRDP `/smartcard`** redirects the host PC/SC reader (pcscd) into the Windows session. Flatpak FreeRDP 3.34.2 already has the `pcsc` socket, and pcscd sees `SCM Microsystems Inc. SCR 3310`.
2. **QEMU USB passthrough** (`usb-host` via QMP, plus `/dev/bus/usb` in the container) tries to move the physical device into the VM.

They cannot both own the reader. pcscd has the CCID interface open (`Driver=usbfs`). The running container's `ARGUMENTS` were only the QMP socket. `~/.winboat/docker-compose.yml` also had a static `-device usb-host,vendorid=0x04e6,productid=0x5116` that had never been applied to the container. The reader was on the USB passthrough list. `smartcardEnabled` was false.

The Smartcard Passthrough switch only added `/smartcard` for the full Windows desktop. Launched apps (Edge, and anything else using RemoteApp) never got it. That is why guest apps could not see the CAC.

Microsoft Windows App is installed. Its Start Menu name is `Windows App`. Its launch id is `MicrosoftCorporationII.Windows365_8wekyb3d8bbwe!Windows365`. WinBoat's app scan was showing that package as `Windows 365`, so there was no entry named Windows App.

## What changed

Fork (local branch, not pushed):

- Every app launch gets `/smartcard` when Smartcard Passthrough is on, not only the desktop.
- Flatpak FreeRDP is started with `--socket=pcsc`.
- While Smartcard Passthrough is on, a CCID reader is not USB-attached to QEMU, so pcscd keeps it.
- A built-in `Windows App` entry launches that Windows365 AUMID. The guest app scan prefers the Start Menu name, and a discovered duplicate of that AUMID is hidden.

This machine, so the current install works without sudo:

- `~/.winboat/winboat.config.json`: Smartcard Passthrough on, SCR331 removed from the USB list, custom app `Windows App` added.
- `~/.winboat/docker-compose.yml`: static `usb-host` argument removed (it was not in the running container).
- Patched copy of the installed 0.9.2 app at `~/.local/share/winboat-cac`, with the same `/smartcard`-on-every-launch change in the bundled script. It started, saw the guest online, and did not grab the reader.
- `~/.local/share/applications/winboat.desktop` points the menu entry at that copy (`--no-sandbox`). `/usr/bin/winboat` is still upstream 0.9.2 and still omits `/smartcard` on app launches. Replacing `/opt/winboat` needs sudo, and sudo asked for a password.
- Guest discovery script also copied to `~/.winboat/oem/scripts/apps.ps1` for a future OEM install. The running guest still has the old script; the custom app entry covers the name today.

Windows App was launched with `/smartcard`. FreeRDP logged `registered [smartcard] device`. A window titled `Windows App` appeared. Opening the PIN session disconnected that client (`ERRINFO_DISCONNECTED_BY_OTHER_CONNECTION`), so the Windows App window may still be on screen but is not the live session. The live session is the PIN dialog.

An AVD sign-in was not attempted. That needs your workspace login and would be another PIN prompt. Windows App, launched from WinBoat with Smartcard Passthrough on, is the session that can redirect this same reader into AVD.

## Reproduce the PIN prompt

1. Leave the SCR3310 plugged in with the CAC inserted. Leave `pcscd` running. Do not put the reader back on the WinBoat USB passthrough list.
2. Start the container if it is stopped: `docker start WinBoat`. Wait until Windows is up. RDP is published on `127.0.0.1` in the `47300-47309` range (`docker port WinBoat` shows the current one; this boot used `47301`).
3. Open WinBoat from the application menu (the patched copy). Confirm Smartcard Passthrough is on.
4. Launch PowerShell from WinBoat and run `certutil -scinfo`.
5. The Windows Security PIN dialog appears on the Zorin desktop. Stop there.

Direct check, without the WinBoat UI, using the same FreeRDP the patched app uses:

```
flatpak run --socket=pcsc --command=xfreerdp com.freerdp.FreeRDP \
  /u:<guest user> /p:<guest password> /v:127.0.0.1 /port:<rdp port> \
  /cert:ignore /smartcard \
  /app:program:C:\Windows\System32\certutil.exe,cmd:"-scinfo"
```

Guest user and password are the `USERNAME` and `PASSWORD` already in `~/.winboat/docker-compose.yml`.

## Launch Windows App with the reader

1. Dismiss the current PIN dialog with Cancel or Escape if it is still up. Do not click OK.
2. Open the patched WinBoat. Smartcard Passthrough stays on.
3. Launch **Windows App**.
4. In Windows App, connect to the Army National Guard AVD workspace as usual. The smart-card channel is already on that connection. When AVD asks for the CAC, the PIN dialog is the place to type the real PIN.

## When you are back

- Reader and card were already attached. No USB approval dialog came up.
- The thing on screen is the PIN prompt. Cancel it if you do not want to unlock the card right now.
- Use the WinBoat menu entry, not `/usr/bin/winboat`, until the patched copy is installed system-wide.
- Do not add the SCR331 back to USB passthrough while Smartcard Passthrough is on.
- Source changes are a local commit on this checkout. Nothing was pushed. `origin` is `https://github.com/ryokubaka/winboat`.
