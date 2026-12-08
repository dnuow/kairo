@echo off
setlocal
echo Close mpv/KAIRO and its tray icon before continuing.
echo This update preserves settings, playlists, media and unrelated mpv files.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Update-KAIRO.ps1" %*
set "kairo_update_status=%ERRORLEVEL%"
if not "%kairo_update_status%"=="0" echo Update did not complete. Read the error above; no process was stopped.
pause
exit /b %kairo_update_status%
