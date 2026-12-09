@echo off
Rem this script generate a .exe with support to all interfaces
if not defined OPENKORE_WX_LOADER_READY goto :prepare
cd /d "%~dp0\..\.."
set "OPENKORE_WX_BUILD_NAME=openkore-%RANDOM%-%RANDOM%"
set "OPENKORE_WX_BUILD_EXE=%TEMP%\%OPENKORE_WX_BUILD_NAME%.exe"
if exist "%OPENKORE_WX_BUILD_EXE%" exit /b 1
call wxpar -lib src -M LWP::Protocol::https -M IO::Socket::SSL -M Net::SSLeay -M Mozilla::CA %OPENKORE_PAR_SSL_LIBS% -o "%OPENKORE_WX_BUILD_EXE%" start.pl --module Wx::Perl::Packager --module Wx --module Wx:: --module Win32::GUI --module Win32::GUI::Constants --module Tk --module Tk:: --module Win32::API
set "OPENKORE_WX_BUILD_RC=%errorlevel%"
if not "%OPENKORE_WX_BUILD_RC%"=="0" goto :cleanup
if not exist "%OPENKORE_WX_BUILD_EXE%" (
    set "OPENKORE_WX_BUILD_RC=1"
    goto :cleanup
)
for %%F in ("%OPENKORE_WX_BUILD_EXE%") do if %%~zF equ 0 (
    set "OPENKORE_WX_BUILD_RC=1"
    goto :cleanup
)
"%OPENKORE_WX_BUILD_EXE%" --version
set "OPENKORE_WX_BUILD_RC=%errorlevel%"
if not "%OPENKORE_WX_BUILD_RC%"=="0" goto :cleanup
move /y "%OPENKORE_WX_BUILD_EXE%" openkore.exe >nul
set "OPENKORE_WX_BUILD_RC=%errorlevel%"
:cleanup
if exist "%TEMP%\%OPENKORE_WX_BUILD_NAME%.wxparargs" del /q "%TEMP%\%OPENKORE_WX_BUILD_NAME%.wxparargs"
if exist "%OPENKORE_WX_BUILD_EXE%" del /q "%OPENKORE_WX_BUILD_EXE%"
exit /b %OPENKORE_WX_BUILD_RC%

:prepare
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0prepare-wx-packer.ps1" -BuildScript "%~nx0" -IconPath "%~dp0openkore.ico"
set "OPENKORE_WX_BUILD_RC=%errorlevel%"
if not defined OPENKORE_WX_NO_PAUSE pause
exit /b %OPENKORE_WX_BUILD_RC%
