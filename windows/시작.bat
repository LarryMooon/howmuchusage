@echo off
setlocal
cd /d "%~dp0"
set "PYTHONW="
for /f "delims=" %%p in ('where pythonw.exe 2^>nul') do call :try "%%p"
if not defined PYTHONW goto missing
"%PYTHON%" -c "import PySide6.QtWidgets" 2>nul
if not errorlevel 1 goto run
echo Installing PySide6, once...
"%PYTHON%" -m pip install --user PySide6-Essentials
if errorlevel 1 ( pause & exit /b 1 )
:run
start "" "%PYTHONW%" howmuchusage.pyw
exit /b 0

:missing
echo Python is needed: https://www.python.org/downloads/  ^(check "Add python.exe to PATH"^)
pause
exit /b 1

rem The first one with its python.exe beside it. Those in WindowsApps are
rem shortcuts of the Microsoft Store, which may lead to no Python at all.
:try
if defined PYTHONW exit /b
set "FOUND=%~1"
if not "%FOUND:\WindowsApps\=%"=="%FOUND%" exit /b
if not exist "%~dp1python.exe" exit /b
set "PYTHONW=%~1"
set "PYTHON=%~dp1python.exe"
exit /b
