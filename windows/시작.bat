@echo off
cd /d "%~dp0"
where pythonw >nul 2>nul
if errorlevel 1 (
  echo Python is needed: https://www.python.org/downloads/  ^(check "Add python.exe to PATH"^)
  pause
  exit /b 1
)
python -c "import PySide6.QtWidgets" 2>nul
if errorlevel 1 (
  echo Installing PySide6, once...
  python -m pip install --user PySide6-Essentials
  if errorlevel 1 ( pause & exit /b 1 )
)
start "" pythonw howmuchusage.pyw
