@echo off
where pwsh.exe >nul 2>nul
if errorlevel 1 (
    echo PowerShell 7.4 or later is required. Open README.md for setup instructions.
    pause
    exit /b 1
)
pwsh.exe -NoProfile -File "%~dp0Run.ps1" %*
set "pulseRunExitCode=%ERRORLEVEL%"
echo.
pause
exit /b %pulseRunExitCode%
