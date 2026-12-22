@echo off
if not exist "%~dp0app\install.ps1" (
  echo.
  echo  This is running from inside the zip file.
  echo  Right-click the zip file and choose "Extract All" first.
  echo  Then open the new folder and double-click "Install or Update.bat".
  echo.
  pause
  exit /b
)
start "" powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -STA -File "%~dp0app\install.ps1"
