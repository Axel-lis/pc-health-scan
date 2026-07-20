@echo off
chcp 65001 >nul
echo Iniciando PC Health Check...
echo.

powershell.exe -ExecutionPolicy Bypass -NoProfile -File "%~dp0health-check.ps1" %*

echo.
pause