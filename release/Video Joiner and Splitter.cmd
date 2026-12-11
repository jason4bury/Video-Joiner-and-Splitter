@echo off
rem Video Joiner and Splitter - double-click to start it.
rem Each time, this makes (or refreshes) the Video Joiner and Splitter shortcut in this folder and in the Start menu,
rem then starts Video Joiner and Splitter from it. After the first run you can use the shortcut, the Start menu or
rem a pinned taskbar button instead: they start Video Joiner and Splitter without a console window.
rem The execution-policy bypass applies to Video Joiner and Splitter's own run only; no Windows settings are changed.
rem If Video Joiner and Splitter doesn't open, run   "Video Joiner and Splitter.cmd" debug   to start it in this window and see any errors.
setlocal
set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if /i "%~1"=="debug" (
    "%PS%" -NoProfile -ExecutionPolicy Bypass -STA -File "%~dp0Video-Joiner-and-Splitter.ps1"
    pause
    exit /b
)
"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0New-VideoJoinerSplitterShortcut.ps1" -Launch
if errorlevel 1 pause
