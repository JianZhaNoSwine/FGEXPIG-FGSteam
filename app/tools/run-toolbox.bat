@echo off
setlocal
cd /d "%~dp0"
where pyw >nul 2>nul
if %errorlevel%==0 (
  start "" pyw -3 "%~dp0fgsteam_toolbox.pyw"
  exit /b 0
)
where pythonw >nul 2>nul
if %errorlevel%==0 (
  start "" pythonw "%~dp0fgsteam_toolbox.pyw"
  exit /b 0
)
echo 未找到 Python 3。请安装 Python 3 后重试。
pause
