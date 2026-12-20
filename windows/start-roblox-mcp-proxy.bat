@echo off
cd /d "%~dp0"
REM One-click entry point. setup.ps1 is idempotent: it installs only what is
REM missing (Python, mcp-proxy) and recreates token.txt if it was deleted,
REM then start-proxy.ps1 runs the proxy.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0setup.ps1"
if errorlevel 1 goto :done
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0start-proxy.ps1"
:done
echo.
pause
