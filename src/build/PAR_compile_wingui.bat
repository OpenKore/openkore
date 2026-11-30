@echo off
if not defined OPENKORE_WX_LOADER_READY goto :prepare
cd /d "%~dp0\..\.."
pp -lib src -M LWP::Protocol::https -M IO::Socket::SSL -M Net::SSLeay -M Mozilla::CA %OPENKORE_PAR_SSL_LIBS% -o winguistart.exe start.pl -g --module Win32::GUI --module Win32::GUI::Constants
exit /b %errorlevel%

:prepare
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0prepare-wx-packer.ps1" -BuildScript "%~nx0"
set "OPENKORE_WX_BUILD_RC=%errorlevel%"
if not defined OPENKORE_WX_NO_PAUSE pause
exit /b %OPENKORE_WX_BUILD_RC%

Rem --icon src\build\openkore.ico