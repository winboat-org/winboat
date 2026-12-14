@echo off
setlocal EnableDelayedExpansion
set "SCRIPTS=%~dp0"
if "%SCRIPTS:~-1%"=="\" set "SCRIPTS=%SCRIPTS:~0,-1%"
set "IR=C:\ir"
set "STAGE=C:\ir.staging"
set "BAK=C:\ir.backup"

if not exist "%IR%" mkdir "%IR%"
if exist "%STAGE%" rmdir /S /Q "%STAGE%" 2>nul
mkdir "%STAGE%"

copy /Y "%SCRIPTS%\enter-pin.ps1" "%STAGE%\enter-pin.ps1" >nul
if errorlevel 1 exit /b 1

set "CSC=%WINDIR%\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
if not exist "%CSC%" set "CSC=%WINDIR%\Microsoft.NET\Framework\v4.0.30319\csc.exe"
if not exist "%CSC%" (
  rmdir /S /Q "%STAGE%" 2>nul
  exit /b 1
)
"%CSC%" /nologo /target:winexe /out:"%STAGE%\PinLaunch.exe" "%SCRIPTS%\PinLaunch.cs"
if not exist "%STAGE%\PinLaunch.exe" (
  rmdir /S /Q "%STAGE%" 2>nul
  exit /b 1
)
"%CSC%" /nologo /target:winexe /out:"%SCRIPTS%\LaunchUwp.exe" "%SCRIPTS%\LaunchUwp.cs"
if not exist "%SCRIPTS%\LaunchUwp.exe" (
  rmdir /S /Q "%STAGE%" 2>nul
  exit /b 1
)

set "DEFAULT_OK="
set "HIVE_STUCK="
call :write_default_runkey
if defined HIVE_STUCK (
  call :stop_staged
  rmdir /S /Q "%STAGE%" 2>nul
  exit /b 1
)
for /f "delims=" %%K in ('reg query HKU 2^>nul ^| findstr /C:"S-1-5-21-"') do (
  echo %%K | findstr /I "_Classes" >nul
  if errorlevel 1 (
    reg add "%%K\Software\Microsoft\Windows\CurrentVersion\Run" /v WinBoatPinHelper /t REG_SZ /d "C:\ir\PinLaunch.exe" /f >nul 2>&1
  )
)

rem Confirm the staged script starts without touching live C:\ir or killing the running helper.
set "STAGE_OK="
set "SESSION_SEEN="
for /f "skip=1 tokens=1" %%a in ('quser 2^>nul') do (
  set "SESSION_SEEN=1"
  if not defined STAGE_OK (
    set "U=%%a"
    set "U=!U:>=!"
    for /f "tokens=*" %%t in ("!U!") do set "U=%%t"
    schtasks /Create /TN "WinBoatPinHelperStart" /TR "powershell.exe -sta -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File C:\ir.staging\enter-pin.ps1" /SC ONCE /ST 23:59 /RU "!U!" /IT /F >nul 2>&1
    if not errorlevel 1 (
      schtasks /Run /TN "WinBoatPinHelperStart" >nul 2>&1
      if not errorlevel 1 (
        call :wait_helper_staged
        if not errorlevel 1 set "STAGE_OK=1"
      )
    )
  )
)
schtasks /Delete /TN "WinBoatPinHelperStart" /F >nul 2>&1
if not defined STAGE_OK (
  if defined SESSION_SEEN (
    call :stop_staged
    rmdir /S /Q "%STAGE%" 2>nul
    exit /b 1
  )
  if not defined DEFAULT_OK (
    call :stop_staged
    rmdir /S /Q "%STAGE%" 2>nul
    exit /b 1
  )
  call :stop_staged
  call :backup_live
  copy /Y "%STAGE%\enter-pin.ps1" "%IR%\enter-pin.ps1" >nul
  if errorlevel 1 goto :fail_promote
  copy /Y "%STAGE%\PinLaunch.exe" "%IR%\PinLaunch.exe" >nul
  if errorlevel 1 goto :fail_promote
  call :cleanup_temp
  call :assert_default_unloaded
  if errorlevel 1 exit /b 1
  exit /b 0
)

rem Staged start confirmed. Backup live helper files, promote, then cut over.
call :backup_live

copy /Y "%STAGE%\enter-pin.ps1" "%IR%\enter-pin.ps1" >nul
if errorlevel 1 goto :fail_promote
copy /Y "%STAGE%\PinLaunch.exe" "%IR%\PinLaunch.exe" >nul
if errorlevel 1 goto :fail_promote

call :stop_staged
call :kill_helpers
set "CUTOVER=1"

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
  call :cleanup_temp
  call :assert_default_unloaded
  if errorlevel 1 exit /b 1
  exit /b 0
)
schtasks /Delete /TN "WinBoatPinHelperStart" /F >nul 2>&1

whoami | findstr /I /C:"nt authority\system" >nul
if not errorlevel 1 goto :fail_after_touch

start "" "C:\ir\PinLaunch.exe"
call :wait_helper
if errorlevel 1 goto :fail_after_touch
call :cleanup_temp
call :assert_default_unloaded
if errorlevel 1 exit /b 1
exit /b 0

:fail_after_touch
call :restore_previous
call :cleanup_temp
exit /b 1

:fail_promote
if exist "%BAK%\enter-pin.ps1" (
  copy /Y "%BAK%\enter-pin.ps1" "%IR%\enter-pin.ps1" >nul
) else (
  del /F /Q "%IR%\enter-pin.ps1" 2>nul
)
if exist "%BAK%\PinLaunch.exe" (
  copy /Y "%BAK%\PinLaunch.exe" "%IR%\PinLaunch.exe" >nul
) else (
  del /F /Q "%IR%\PinLaunch.exe" 2>nul
)
call :stop_staged
call :cleanup_temp
exit /b 1

:assert_default_unloaded
if defined HIVE_STUCK exit /b 1
reg query "HKU\WinBoatDefault" >nul 2>&1
if errorlevel 1 exit /b 0
call :unload_default_hive
if errorlevel 1 exit /b 1
exit /b 0

:write_default_runkey
set "DEFAULT_OK="
set "HIVE_STUCK="
reg load "HKU\WinBoatDefault" "C:\Users\Default\NTUSER.DAT" >nul 2>&1
if not errorlevel 1 goto :default_hive_ready
reg query "HKU\WinBoatDefault" >nul 2>&1
if errorlevel 1 exit /b 0
call :unload_default_hive
if errorlevel 1 (
  set "HIVE_STUCK=1"
  exit /b 1
)
reg load "HKU\WinBoatDefault" "C:\Users\Default\NTUSER.DAT" >nul 2>&1
if errorlevel 1 exit /b 0
:default_hive_ready
reg add "HKU\WinBoatDefault\Software\Microsoft\Windows\CurrentVersion\Run" /v WinBoatPinHelper /t REG_SZ /d "C:\ir\PinLaunch.exe" /f >nul 2>&1
if errorlevel 1 (
  call :unload_default_hive
  if errorlevel 1 set "HIVE_STUCK=1"
  exit /b 1
)
call :unload_default_hive
if errorlevel 1 (
  set "HIVE_STUCK=1"
  exit /b 1
)
set "DEFAULT_OK=1"
exit /b 0

:unload_default_hive
reg unload "HKU\WinBoatDefault" >nul 2>&1
if not errorlevel 1 exit /b 0
timeout /t 1 /nobreak >nul
reg unload "HKU\WinBoatDefault" >nul 2>&1
if not errorlevel 1 exit /b 0
exit /b 1

:backup_live
if exist "%BAK%" rmdir /S /Q "%BAK%" 2>nul
mkdir "%BAK%"
if exist "%IR%\enter-pin.ps1" copy /Y "%IR%\enter-pin.ps1" "%BAK%\enter-pin.ps1" >nul
if exist "%IR%\PinLaunch.exe" copy /Y "%IR%\PinLaunch.exe" "%BAK%\PinLaunch.exe" >nul
exit /b 0

:restore_previous
if defined CUTOVER call :kill_helpers
if exist "%BAK%\enter-pin.ps1" copy /Y "%BAK%\enter-pin.ps1" "%IR%\enter-pin.ps1" >nul
if exist "%BAK%\PinLaunch.exe" copy /Y "%BAK%\PinLaunch.exe" "%IR%\PinLaunch.exe" >nul
if not exist "%IR%\PinLaunch.exe" exit /b 0
set "RESTARTED="
for /f "skip=1 tokens=1" %%a in ('quser 2^>nul') do (
  if not defined RESTARTED (
    set "U=%%a"
    set "U=!U:>=!"
    for /f "tokens=*" %%t in ("!U!") do set "U=%%t"
    schtasks /Create /TN "WinBoatPinHelperStart" /TR "C:\ir\PinLaunch.exe" /SC ONCE /ST 23:59 /RU "!U!" /IT /F >nul 2>&1
    if not errorlevel 1 (
      schtasks /Run /TN "WinBoatPinHelperStart" >nul 2>&1
      if not errorlevel 1 (
        call :wait_helper
        if not errorlevel 1 set "RESTARTED=1"
      )
    )
  )
)
schtasks /Delete /TN "WinBoatPinHelperStart" /F >nul 2>&1
if defined RESTARTED exit /b 0
whoami | findstr /I /C:"nt authority\system" >nul
if not errorlevel 1 exit /b 0
start "" "C:\ir\PinLaunch.exe"
call :wait_helper
exit /b 0

:kill_helpers
powershell -NoProfile -Command "$d='C:\ir'; $s=$d+[char]92+'enter-pin.ps1'; Get-CimInstance Win32_Process -Filter \"Name='powershell.exe'\" | Where-Object { $_.CommandLine -and ($_.CommandLine.IndexOf('-File') -ge 0) -and ($_.CommandLine.IndexOf($s) -ge 0) } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }" >nul 2>&1
taskkill /F /IM PinLaunch.exe >nul 2>&1
exit /b 0

:stop_staged
powershell -NoProfile -Command "$d='C:\ir.staging'; $s=$d+[char]92+'enter-pin.ps1'; Get-CimInstance Win32_Process -Filter \"Name='powershell.exe'\" | Where-Object { $_.CommandLine -and ($_.CommandLine.IndexOf('-File') -ge 0) -and ($_.CommandLine.IndexOf($s) -ge 0) } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }" >nul 2>&1
exit /b 0

:cleanup_temp
if exist "%STAGE%" rmdir /S /Q "%STAGE%" 2>nul
if exist "%BAK%" rmdir /S /Q "%BAK%" 2>nul
exit /b 0

:wait_helper_staged
for /l %%i in (1,1,30) do (
  powershell -NoProfile -Command "$d='C:\ir.staging'; $s=$d+[char]92+'enter-pin.ps1'; if (@(Get-CimInstance Win32_Process -Filter \"Name='powershell.exe'\" | Where-Object { $_.CommandLine -and ($_.CommandLine.IndexOf('-File') -ge 0) -and ($_.CommandLine.IndexOf($s) -ge 0) }).Count -gt 0) { exit 0 } else { exit 1 }" >nul 2>&1
  if not errorlevel 1 exit /b 0
  timeout /t 1 /nobreak >nul
)
exit /b 1

:wait_helper
for /l %%i in (1,1,30) do (
  powershell -NoProfile -Command "$d='C:\ir'; $s=$d+[char]92+'enter-pin.ps1'; if (@(Get-CimInstance Win32_Process -Filter \"Name='powershell.exe'\" | Where-Object { $_.CommandLine -and ($_.CommandLine.IndexOf('-File') -ge 0) -and ($_.CommandLine.IndexOf($s) -ge 0) }).Count -gt 0) { exit 0 } else { exit 1 }" >nul 2>&1
  if not errorlevel 1 exit /b 0
  timeout /t 1 /nobreak >nul
)
exit /b 1
