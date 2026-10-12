# Instalador de acceso directo para PC Health Check
# Este script crea un acceso directo en el escritorio

$ErrorActionPreference = "Stop"

function New-DesktopShortcut {
    $scriptPath = $PSScriptRoot
    $desktopPath = [Environment]::GetFolderPath("Desktop")
    $shortcutPath = Join-Path $desktopPath "PC Health Check.lnk"
    $batPath = Join-Path $scriptPath "run-health-check.bat"
    
    if (-not (Test-Path $batPath)) {
        Write-Error "No se encontró run-health-check.bat en: $scriptPath"
        Read-Host "Presione Enter para salir..."
        exit 1
    }
    
    if (Test-Path $shortcutPath) {
        Write-Host "El acceso directo ya existe en: $shortcutPath" -ForegroundColor Yellow
        $response = Read-Host "¿Deseas sobrescribirlo? (S/N)"
        if ($response -ne "S" -and $response -ne "s") {
            Write-Host "Cancelado. El acceso directo existente se mantuvo." -ForegroundColor Yellow
            Read-Host "Presione Enter para salir..."
            exit 0
        }
    }
    
    Write-Host "Creando acceso directo en escritorio..." -ForegroundColor Green
    
    $WshShell = New-Object -ComObject WScript.Shell
    $shortcut = $WshShell.CreateShortcut($shortcutPath)
    
    $shortcut.TargetPath = $batPath
    $shortcut.WorkingDirectory = $scriptPath
    $shortcut.Description = "PC Health Check - Herramienta de diagnóstico de rendimiento"
    # ponytail: icono nativo de monitor de rendimiento, sin .ico nuevo ni dependencias
    $shortcut.IconLocation = "$env:SystemRoot\System32\perfmon.exe,0"
    $shortcut.WindowStyle = 1
    
    $shortcut.Save()
    
    Write-Host "Acceso directo creado exitosamente:" -ForegroundColor Green
    Write-Host "  $shortcutPath" -ForegroundColor Cyan
    Write-Host "`nAhora puedes ejecutar PC Health Check desde el escritorio." -ForegroundColor Green
    
    Read-Host "`nPresione Enter para salir..."
}

New-DesktopShortcut