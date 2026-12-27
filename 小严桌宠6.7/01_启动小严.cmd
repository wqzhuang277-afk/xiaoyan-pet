@echo off
setlocal
if not exist "%~dp0PetData\Pet.ps1" (
  echo Please extract the entire ZIP before opening.
  pause
  exit /b 1
)
if not exist "%~dp0PetData\PetAssets.pak" (
  echo Missing resource pack. Please extract the entire ZIP.
  pause
  exit /b 1
)
attrib +h "%~dp0PetData" >nul 2>&1
start "" /min "%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File "%~dp0PetData\Pet.ps1"
exit /b
