@echo off
setlocal
chcp 65001 >nul
set "report=%TEMP%\TrailerNamer_Test_%RANDOM%_%RANDOM%.txt"
powershell.exe -NoLogo -NoProfile -STA -ExecutionPolicy Bypass -File "%~dp0TrailerNamer.ps1" -SelfTest > "%report%" 2>&1
set "rc=%errorlevel%"
>> "%report%" echo.
>> "%report%" echo PowerShell exit code: %rc%
type "%report%"
if not "%rc%"=="0" echo SELF TEST FAILED - upload the report above.
if "%rc%"=="0" echo SELF TEST PASSED.
echo Report: "%report%"
pause
exit /b %rc%
