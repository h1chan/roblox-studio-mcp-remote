@echo off
cd /d "%~dp0"
REM One-click entry point: run setup.ps1 only if nothing is installed yet,
REM then start the proxy. Setup/start logic lives in the two .ps1 files.
if not exist ".venv\Scripts\mcp-proxy.exe" if not exist ".python-runtime\Scripts\mcp-proxy.exe" (
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0setup.ps1"
    if errorlevel 1 goto :done
)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0start-proxy.ps1"
:done
echo.
pause
