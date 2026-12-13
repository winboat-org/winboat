@echo off
setlocal EnableDelayedExpansion
set "SCRIPTS=%~dp0"
if "%SCRIPTS:~-1%"=="\" set "SCRIPTS=%SCRIPTS:~0,-1%"

if not exist "C:\ir" mkdir "C:\ir"
copy /Y "%SCRIPTS%\enter-pin.ps1" "C:\ir\enter-pin.ps1" >nul
if errorlevel 1 exit /b 1

set "CSC=%WINDIR%\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
if not exist "%CSC%" set "CSC=%WINDIR%\Microsoft.NET\Framework\v4.0.30319\csc.exe"
if not exist "%CSC%" exit /b 1
"%CSC%" /nologo /target:winexe /out:C:\ir\PinLaunch.exe "%SCRIPTS%\PinLaunch.cs"
if not exist "C:\ir\PinLaunch.exe" exit /b 1

reg add "HKCU\Software\Microsoft\Windows\CurrentVersion\Run" /v WinBoatPinHelper /t REG_SZ /d "C:\ir\PinLaunch.exe" /f >nul 2>&1
for /f "delims=" %%K in ('reg query HKU 2^>nul ^| findstr /C:"S-1-5-21-"') do (
  echo %%K | findstr /I "_Classes" >nul
  if errorlevel 1 (
    reg add "%%K\Software\Microsoft\Windows\CurrentVersion\Run" /v WinBoatPinHelper /t REG_SZ /d "C:\ir\PinLaunch.exe" /f >nul 2>&1
  )
)

powershell -NoProfile -Command "Get-CimInstance Win32_Process -Filter \"Name='powershell.exe'\" | Where-Object { $_.CommandLine -like '*enter-pin.ps1*' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }" >nul 2>&1
taskkill /F /IM PinLaunch.exe >nul 2>&1

set "STARTED="
for /f "skip=1 tokens=1" %%a in ('quser 2^>nul') do (
  if not defined STARTED (
    set "U=%%a"
    set "U=!U:>=!"
    for /f "tokens=*" %%t in ("!U!") do set "U=%%t"
    schtasks /Create /TN "WinBoatPinHelperStart" /TR "C:\ir\PinLaunch.exe" /SC ONCE /ST 23:59 /RU "!U!" /IT /F >nul 2>&1
    if not errorlevel 1 (
      schtasks /Run /TN "WinBoatPinHelperStart" >nul 2>&1
      if not errorlevel 1 (
        call :wait_helper
        if not errorlevel 1 set "STARTED=1"
      )
    )
  )
)
if defined STARTED (
  schtasks /Delete /TN "WinBoatPinHelperStart" /F >nul 2>&1
  exit /b 0
)
schtasks /Delete /TN "WinBoatPinHelperStart" /F >nul 2>&1

whoami | findstr /I /C:"nt authority\system" >nul
if not errorlevel 1 exit /b 1

start "" "C:\ir\PinLaunch.exe"
call :wait_helper
if errorlevel 1 exit /b 1
exit /b 0

:wait_helper
for /l %%i in (1,1,30) do (
  tasklist /FI "IMAGENAME eq PinLaunch.exe" 2>nul | find /I "PinLaunch.exe" >nul
  if not errorlevel 1 exit /b 0
  powershell -NoProfile -Command "if (@(Get-CimInstance Win32_Process -Filter \"Name='powershell.exe'\" | Where-Object { $_.CommandLine -like '*enter-pin.ps1*' }).Count -gt 0) { exit 0 } else { exit 1 }" >nul 2>&1
  if not errorlevel 1 exit /b 0
  timeout /t 1 /nobreak >nul
)
exit /b 1
