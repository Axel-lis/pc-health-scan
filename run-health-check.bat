@echo off
chcp 65001 >nul
setlocal

:menu
cls
echo ==============================
echo        PC Health Check
echo ==============================
echo.
echo 1. Ejecutar health check
echo 2. Ejecutar health check y guardar baseline
echo 3. Limpiar archivos temporales de usuario
echo 4. Reiniciar Explorer
echo 5. Detener Docker Desktop
echo 6. Ayuda sobre pool no paginado
echo 0. Salir
echo.
set /p choice=Elegi una opcion: 

if "%choice%"=="1" goto run_check
if "%choice%"=="2" goto run_baseline
if "%choice%"=="3" goto clean_temp
if "%choice%"=="4" goto restart_explorer
if "%choice%"=="5" goto stop_docker
if "%choice%"=="6" goto pool_help
if "%choice%"=="0" goto end

echo.
echo Opcion no valida.
pause
goto menu

:run_check
echo.
echo Ejecutando diagnostico...
powershell.exe -ExecutionPolicy Bypass -NoProfile -File "%~dp0health-check.ps1" -NoPause
goto after_action

:run_baseline
echo.
echo Ejecutando diagnostico y guardando baseline...
powershell.exe -ExecutionPolicy Bypass -NoProfile -File "%~dp0health-check.ps1" -SaveBaseline -NoPause
goto after_action

:clean_temp
echo.
echo Limpiando temporales de usuario...
powershell.exe -ExecutionPolicy Bypass -NoProfile -File "%~dp0health-check.ps1" -Action CleanTemp -NoPause
goto after_action

:restart_explorer
echo.
echo Reiniciando Explorer...
powershell.exe -ExecutionPolicy Bypass -NoProfile -File "%~dp0health-check.ps1" -Action RestartExplorer -NoPause
goto after_action

:stop_docker
echo.
echo Deteniendo Docker Desktop...
powershell.exe -ExecutionPolicy Bypass -NoProfile -File "%~dp0health-check.ps1" -Action StopDockerDesktop -NoPause
goto after_action

:pool_help
echo.
echo Mostrando guia sobre pool no paginado...
powershell.exe -ExecutionPolicy Bypass -NoProfile -File "%~dp0health-check.ps1" -Action PoolGuidance -NoPause
goto after_action

:after_action
echo.
pause
goto menu

:end
endlocal
