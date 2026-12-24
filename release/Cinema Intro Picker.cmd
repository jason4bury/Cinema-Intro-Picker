@echo off
rem Cinema Intro Picker - double-click to start it.
rem Each time, this makes (or refreshes) the Cinema Intro Picker shortcut in this folder and in the Start menu,
rem then starts Cinema Intro Picker from it. After the first run you can use the shortcut, the Start menu or
rem a pinned taskbar button instead: they start Cinema Intro Picker without a console window.
rem The execution-policy bypass applies to Cinema Intro Picker's own run only; no Windows settings are changed.
rem If Cinema Intro Picker doesn't open, run   "Cinema Intro Picker.cmd" debug   to start it in this window and see any errors.
setlocal
set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if /i "%~1"=="debug" (
    "%PS%" -NoProfile -ExecutionPolicy Bypass -STA -File "%~dp0Cinema-Intro-Picker.ps1"
    pause
    exit /b
)
"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0New-CinemaIntroPickerShortcut.ps1" -Launch
if errorlevel 1 pause
