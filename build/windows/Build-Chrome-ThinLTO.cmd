@echo off
rem Double-click to rebuild Chrome with ThinLTO and put it into a new image.
rem "Build-Chrome-ThinLTO.cmd -CheckOnly" only checks that it could start.
setlocal
set "DISTRO="
wsl.exe -d chromiumos-build -e true >nul 2>&1 && set "DISTRO=-Distro chromiumos-build"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Start-PinebookBuild.ps1" -Step ChromeThinLto %DISTRO% %*
set "RC=%ERRORLEVEL%"
echo.
if "%RC%"=="0" (echo Finished.) else (echo Stopped with an error. Read the lines above, then start this file again: it carries on.)
if not defined PINEBOOK_NO_PAUSE pause
exit /b %RC%
