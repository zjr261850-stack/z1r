@echo off
chcp 65001 >nul
cd /d "%~dp0"

set "VENV_PY=C:\Users\zjr\.gemini\antigravity\scratch\ios-quick-loc\.venv\Scripts\python.exe"
if exist "%VENV_PY%" (
    "%VENV_PY%" "export_pairing.py"
) else (
    python "export_pairing.py"
)

echo.
pause
