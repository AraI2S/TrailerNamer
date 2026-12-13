@echo off
setlocal
powershell.exe -NoLogo -NoProfile -STA -ExecutionPolicy Bypass -File "%~dp0Propose.ps1" %*
if errorlevel 1 (
    echo.
    echo Trailer Propose did not complete. See the message above.
    pause
)
