@echo off
setlocal
if not exist "%~dp0PetData\Create-DesktopShortcut.ps1" (
  echo Please extract the entire ZIP before opening.
  pause
  exit /b 1
)
attrib +h "%~dp0PetData" >nul 2>&1
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -STA -ExecutionPolicy Bypass -File "%~dp0PetData\Create-DesktopShortcut.ps1"
exit /b
