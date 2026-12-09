@echo off
setlocal EnableExtensions DisableDelayedExpansion
set "INJIKAWA_ENTRY=%~dp0Injikawa.ps1"
set "INJIKAWA_PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
set "INJIKAWA_DIAG="
if /i "%~1"=="--diagnose" set "INJIKAWA_DIAG=1"
if not exist "%INJIKAWA_ENTRY%" (
    echo Injikawa.ps1 is missing. Extract the full ZIP and run Launch.cmd from the extracted folder.
    if not defined INJIKAWA_DIAG pause
    exit /b 2
)
if not exist "%INJIKAWA_PS%" (
    echo Windows PowerShell 5.1 is required.
    if not defined INJIKAWA_DIAG pause
    exit /b 2
)
set "INJIKAWA_BOOT=$ErrorActionPreference='Stop'; try { & $env:INJIKAWA_ENTRY -OpenOnStart } catch { $problem=$_.Exception.GetType().Name + ': ' + $_.Exception.Message; [Console]::Error.WriteLine($problem); if (-not $env:INJIKAWA_DIAG) { Add-Type -AssemblyName PresentationFramework; [void][Windows.MessageBox]::Show($problem + [Environment]::NewLine + 'See the README startup help or run Launch.cmd --diagnose.', 'Injikawa could not start') }; exit 1 }"
if defined INJIKAWA_DIAG goto diagnose
start "" /min "%INJIKAWA_PS%" -NoLogo -NoProfile -STA -WindowStyle Hidden -Command "%INJIKAWA_BOOT%"
exit /b %errorlevel%

:diagnose
"%INJIKAWA_PS%" -NoLogo -NoProfile -STA -Command "%INJIKAWA_BOOT%"
exit /b %errorlevel%
