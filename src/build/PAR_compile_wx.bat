@echo off
if not defined OPENKORE_WX_LOADER_READY goto :prepare
cd /d "%~dp0\..\.."
wxpar -lib src -M LWP::Protocol::https -M IO::Socket::SSL -M Net::SSLeay -M Mozilla::CA %OPENKORE_PAR_SSL_LIBS% -o wxstart.exe start.pl --module Wx::Perl::Packager --module Wx --module Wx::
set "OPENKORE_WX_BUILD_RC=%errorlevel%"
if exist "%~dp0\..\..\wxstart.wxparargs" del /q "%~dp0\..\..\wxstart.wxparargs"
exit /b %OPENKORE_WX_BUILD_RC%

:prepare
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0prepare-wx-packer.ps1" -BuildScript "%~nx0"
set "OPENKORE_WX_BUILD_RC=%errorlevel%"
if not defined OPENKORE_WX_NO_PAUSE pause
exit /b %OPENKORE_WX_BUILD_RC%

Rem --icon src\build\openkore.ico