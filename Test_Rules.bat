@echo off
powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0Propose.ps1" -SelfTest
if errorlevel 1 echo SELF TEST FAILED
pause
