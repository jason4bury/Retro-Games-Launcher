@echo off
rem Retro Games Launcher - double-click to start it.
rem Each time, this makes (or refreshes) the Retro Games Launcher shortcut in this folder and in the Start menu,
rem then starts Retro Games Launcher from it. After the first run you can use the shortcut, the Start menu or
rem a pinned taskbar button instead: they start Retro Games Launcher without a console window.
rem The execution-policy bypass applies to Retro Games Launcher's own run only; no Windows settings are changed.
rem If Retro Games Launcher doesn't open, run   "Retro Games Launcher.cmd" debug   to start it in this window and see any errors.
setlocal
set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if /i "%~1"=="debug" (
    "%PS%" -NoProfile -ExecutionPolicy Bypass -STA -File "%~dp0Retro-Games-Launcher.ps1"
    pause
    exit /b
)
"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0New-RetroGamesLauncherShortcut.ps1" -Launch
if errorlevel 1 pause
