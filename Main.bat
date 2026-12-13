@echo off
setlocal
powershell.exe -NoLogo -NoProfile -STA -ExecutionPolicy Bypass -File "%~dp0TrailerNamer.ps1" %*
set "rc=%errorlevel%"
if not "%rc%"=="0" (
    echo.
    echo TrailerNamer did not complete. Run Test_Rules.bat if startup fails.
    pause
)
exit /b %rc%
