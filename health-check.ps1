function Get-SystemInfo {
    try {
        $os = Get-CimInstance Win32_OperatingSystem -ErrorAction Stop
        $cpu = Get-CimInstance Win32_Processor -ErrorAction Stop
        
        $bootTime = $os.LastBootUpTime
        $uptime = (Get-Date) - $bootTime
        $uptimeDays = [math]::Round($uptime.TotalDays, 2)
        
        return @{
            Timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
            UptimeDays = $uptimeDays
            UptimeHuman = if ($uptimeDays -ge 1) { "$([math]::Round($uptimeDays, 1)) dias" } else { "$([math]::Round($uptime.TotalHours, 1)) horas" }
            WindowsVersion = $os.Caption
            WindowsBuild = $os.BuildNumber
            CPUName = $cpu.Name
            CPUCores = $cpu.NumberOfCores
            CPULogicalProcessors = $cpu.NumberOfLogicalProcessors
            RAMTotalGB = [math]::Round($os.TotalVisibleMemorySize / 1MB, 2)
        }
    } catch {
        Write-Warning "Error obteniendo info de sistema: $_"
        return @{
            Timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
            UptimeDays = 0
            UptimeHuman = "No disponible"
            WindowsVersion = "No disponible"
            WindowsBuild = 0
            CPUName = "No disponible"
            CPUCores = 0
            CPULogicalProcessors = 0
            RAMTotalGB = 0
        }
    }
}

function Get-MemoryMetrics {
    try {
        $os = Get-CimInstance Win32_OperatingSystem -ErrorAction Stop
        
        $ramUsed = ($os.TotalVisibleMemorySize - $os.FreePhysicalMemory)
        $ramFree = $os.FreePhysicalMemory
        $ramAvailable = $os.FreePhysicalMemory
        $ramTotal = $os.TotalVisibleMemorySize
        $ramUsedPercent = ($ramUsed / $ramTotal) * 100
        $ramAvailablePercent = ($ramAvailable / $ramTotal) * 100
        
        $memory = Get-CimInstance Win32_PerfFormattedData_PerfOS_Memory -ErrorAction SilentlyContinue
        
        if ($memory) {
            $commitCurrent = $memory.CommittedBytes
            $commitLimit = $memory.CommitLimit
            $commitPercent = ($commitCurrent / $commitLimit) * 100
            $poolPaged = $memory.PoolPagedBytes
            $poolNonPaged = $memory.PoolNonpagedBytes
        } else {
            Write-Warning "No se pudieron obtener contadores de memoria via WMI, usando fallback basico"
            $commitCurrent = 0
            $commitLimit = 0
            $commitPercent = 0
            $poolPaged = 0
            $poolNonPaged = 0
        }
        
        $pagefileUsage = Get-CimInstance Win32_PageFileUsage -ErrorAction SilentlyContinue
        $pagefileSetting = Get-CimInstance Win32_PageFileSetting -ErrorAction SilentlyContinue
        
        $pagefileAllocatedMB = if ($pagefileSetting) { $pagefileSetting.InitialSize } else { 0 }
        $pagefileUsedMB = if ($pagefileUsage) { $pagefileUsage.CurrentUsage } else { 0 }
        $pagefilePeakMB = if ($pagefileUsage) { $pagefileUsage.PeakUsage } else { 0 }
        
        return @{
            RAMUsedGB = [math]::Round($ramUsed / 1MB, 2)
            RAMFreeGB = [math]::Round($ramFree / 1MB, 2)
            RAMAvailableGB = [math]::Round($ramAvailable / 1MB, 2)
            RAMTotalGB = [math]::Round($ramTotal / 1MB, 2)
            RAMUsedPercent = [math]::Round($ramUsedPercent, 2)
            RAMAvailablePercent = [math]::Round($ramAvailablePercent, 2)
            CommitCurrentGB = [math]::Round($commitCurrent / 1GB, 2)
            CommitLimitGB = [math]::Round($commitLimit / 1GB, 2)
            CommitPercent = [math]::Round($commitPercent, 2)
            PagefileAllocatedGB = [math]::Round($pagefileAllocatedMB / 1024, 2)
            PagefileUsedMB = $pagefileUsedMB
            PagefileUsedGB = [math]::Round($pagefileUsedMB / 1024, 2)
            PagefilePeakMB = $pagefilePeakMB
            PoolPagedGB = [math]::Round($poolPaged / 1GB, 3)
            PoolNonPagedGB = [math]::Round($poolNonPaged / 1GB, 3)
        }
    } catch {
        Write-Warning "Error obteniendo metricas de memoria: $_"
        return @{
            RAMUsedGB = 0
            RAMFreeGB = 0
            RAMAvailableGB = 0
            RAMTotalGB = 0
            RAMUsedPercent = 0
            RAMAvailablePercent = 0
            CommitCurrentGB = 0
            CommitLimitGB = 0
            CommitPercent = 0
            PagefileAllocatedGB = 0
            PagefileUsedMB = 0
            PagefileUsedGB = 0
            PagefilePeakMB = 0
            PoolPagedGB = 0
            PoolNonPagedGB = 0
        }
    }
}

function Get-TopProcesses {
    try {
        $processes = Get-Process -ErrorAction Stop
        
        $grouped = $processes | Group-Object Name | ForEach-Object {
            $group = $_.Group
            [PSCustomObject]@{
                Name = $_.Name
                Instances = $group.Count
                PrivateMemoryMB = [math]::Round(($group | Measure-Object PrivateMemorySize -Sum).Sum / 1MB, 2)
                WorkingSetMB = [math]::Round(($group | Measure-Object WorkingSet -Sum).Sum / 1MB, 2)
                CPUSec = [math]::Round(($group | Measure-Object CPU -Sum).Sum, 2)
            }
        } | Sort-Object PrivateMemoryMB -Descending
        
        $specific = @('chrome', 'Code', 'msedgewebview2', 'opencode', 'MsMpEng', 'nvcontainer', 'ArmouryCrate', 'DockerDesktop', 'wsl', 'node', 'php', 'mysql', 'postgres')
        
        $specificProcesses = @()
        foreach ($procName in $specific) {
            $procGroup = $grouped | Where-Object { $_.Name -like "*$procName*" }
            if ($procGroup) {
                $specificProcesses += $procGroup
            }
        }
        
        return @{
            TopByPrivateMemory = $grouped | Select-Object -First 15
            SpecificProcesses = $specificProcesses
        }
    } catch {
        Write-Warning "Error obteniendo procesos: $_"
        return @{
            TopByPrivateMemory = @()
            SpecificProcesses = @()
        }
    }
}

function Get-ASUSServices {
    try {
        $keywords = @('ASUS', 'Armoury', 'ROG', 'AURA', 'GameSDK')
        
        $services = Get-Service | Where-Object { 
            $keywords | Where-Object { $_.DisplayName -like "*$_*" -or $_.Name -like "*$_*" }
        } | ForEach-Object {
            [PSCustomObject]@{
                Name = $_.Name
                DisplayName = $_.DisplayName
                Status = $_.Status
                StartType = $_.StartType
            }
        }
        
        return $services
    } catch {
        Write-Warning "Error obteniendo servicios ASUS: $_"
        return @()
    }
}

function Get-DiskInfo {
    try {
        $disk = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='C:'" -ErrorAction Stop
        
        $freeGB = [math]::Round($disk.FreeSpace / 1GB, 2)
        $sizeGB = [math]::Round($disk.Size / 1GB, 2)
        $freePercent = ($disk.FreeSpace / $disk.Size) * 100
        
        $physicalDisk = Get-CimInstance Win32_DiskDrive -ErrorAction SilentlyContinue | 
            Where-Object { $_.Index -eq 0 }
        
        $healthStatus = if ($physicalDisk) { "Healthy" } else { "Unknown" }
        
        return @{
            Drive = $disk.DeviceID
            FreeGB = $freeGB
            TotalGB = $sizeGB
            FreePercent = [math]::Round($freePercent, 2)
            UsedPercent = [math]::Round(100 - $freePercent, 2)
            HealthStatus = $healthStatus
            FileSystem = $disk.FileSystem
        }
    } catch {
        Write-Warning "Error obteniendo info de disco: $_"
        return @{
            Drive = "No disponible"
            FreeGB = 0
            TotalGB = 0
            FreePercent = 0
            UsedPercent = 0
            HealthStatus = "No disponible"
            FileSystem = "No disponible"
        }
    }
}

function Get-RecentEvents {
    try {
        $startTime = (Get-Date).AddHours(-72)
        
        $systemEvents = Get-WinEvent -FilterHashtable @{LogName='System'; Level=2; StartTime=$startTime} -ErrorAction SilentlyContinue
        $appEvents = Get-WinEvent -FilterHashtable @{LogName='Application'; Level=2; StartTime=$startTime} -ErrorAction SilentlyContinue
        
        $events = @($systemEvents) + @($appEvents)
        
        if ($events.Count -eq 0) {
            return @{
                TotalErrors = 0
                Grouped = @()
                NDIS10317 = 0
                DiskErrors = 0
            }
        }
        
        $grouped = $events | Group-Object ProviderName, Id | ForEach-Object {
            $provider = $_.Group[0].ProviderName
            $id = $_.Group[0].Id
            $lastEvent = $_.Group | Sort-Object TimeCreated -Descending | Select-Object -First 1
            
            [PSCustomObject]@{
                Source = $provider
                EventID = $id
                Count = $_.Count
                LastTime = $lastEvent.TimeCreated
                Message = if ($lastEvent.Message.Length -gt 100) { $lastEvent.Message.Substring(0, 100) + "..." } else { $lastEvent.Message }
            }
        } | Sort-Object Count -Descending | Select-Object -First 15
        
        $ndis10317 = @($events | Where-Object { $_.ProviderName -like "*NDIS*" -and $_.Id -eq 10317 }).Count
        $diskErrors = @($events | Where-Object { $_.ProviderName -like "*Disk*" -or $_.ProviderName -like "*Ntfs*" -or $_.ProviderName -like "*storahci*" }).Count
        
        return @{
            TotalErrors = $events.Count
            Grouped = $grouped
            NDIS10317 = $ndis10317
            DiskErrors = $diskErrors
        }
    } catch {
        Write-Warning "Error obteniendo eventos: $_"
        return @{
            TotalErrors = 0
            Grouped = @()
            NDIS10317 = 0
            DiskErrors = 0
        }
    }
}

function Get-WSLDockerInfo {
    $result = @{
        WSLInstalled = $false
        WSLRunning = $false
        WSLDistributions = @()
        DockerInstalled = $false
        DockerRunning = $false
        DockerContainers = 0
    }
    
    try {
        $wslOutput = wsl --list --verbose 2>&1
        if ($LASTEXITCODE -eq 0) {
            $result.WSLInstalled = $true
            $result.WSLDistributions = $wslOutput -match "^\w+" | ForEach-Object { $_.Trim() }
            if ($result.WSLDistributions -match '\*') {
                $result.WSLRunning = $true
            }
        }
    } catch {
        Write-Warning "WSL no detectado o error: $_"
    }
    
    try {
        $dockerOutput = docker ps 2>&1
        if ($LASTEXITCODE -eq 0) {
            $result.DockerInstalled = $true
            $result.DockerRunning = $true
            $containers = $dockerOutput | Select-Object -Skip 1
            $result.DockerContainers = ($containers | Measure-Object).Count
        }
    } catch {
        Write-Warning "Docker no detectado o error: $_"
    }
    
    return $result
}

function Get-StartupInfo {
    try {
        $startup = Get-CimInstance Win32_StartupCommand -ErrorAction Stop
        $currentUser = $env:USERNAME
        
        $filtered = $startup | ForEach-Object {
            [PSCustomObject]@{
                Name = $_.Name
                Command = if ($_.Command.Length -gt 80) { $_.Command.Substring(0, 80) + "..." } else { $_.Command }
                User = if ($_.User -like "*$currentUser*") { "Usuario actual" } else { "Sistema" }
                Location = $_.Location
            }
        }
        
        return $filtered
    } catch {
        Write-Warning "Error obteniendo info de inicio: $_"
        return @()
    }
}

function Compare-WithBaseline {
    param(
        [hashtable]$CurrentMetrics,
        [string]$BaselinePath
    )
    
    if (-not (Test-Path $BaselinePath)) {
        return @{
            Status = "Sin baseline"
            Differences = @()
        }
    }
    
    try {
        $baseline = Get-Content $BaselinePath | ConvertFrom-Json
        
        $differences = @()
        $status = "OK"
        
        $thresholds = @{
            RAMUsedPercent = @{ Warning = 80; Critical = 90 }
            CommitPercent = @{ Warning = 80; Critical = 90 }
            PoolNonPagedGB = @{ Warning = 2; Critical = 4 }
            UptimeDays = @{ Warning = 7; Critical = 10 }
            PagefileUsedGB = @{ Warning = 2; Critical = 8 }
            FreePercent = @{ Warning = 15; Critical = 8 }
            NDIS10317 = @{ Warning = 1; Critical = 5 }
            DiskErrors = @{ Warning = 1; Critical = 5 }
        }
        
        if ($CurrentMetrics.Memory.RAMUsedPercent -gt 0 -and $CurrentMetrics.Memory.RAMUsedPercent -gt $thresholds.RAMUsedPercent.Warning) {
            $level = if ($CurrentMetrics.Memory.RAMUsedPercent -gt $thresholds.RAMUsedPercent.Critical) { "Critico" } else { "Advertencia" }
            $differences += [PSCustomObject]@{ Metric = "RAM usada"; Value = "$($CurrentMetrics.Memory.RAMUsedPercent)%"; Level = $level }
            if ($level -eq "Critico") { $status = "Critico" }
            elseif ($status -ne "Critico") { $status = "Advertencia" }
        }
        
        if ($CurrentMetrics.Memory.CommitPercent -gt 0 -and $CurrentMetrics.Memory.CommitPercent -gt $thresholds.CommitPercent.Warning) {
            $level = if ($CurrentMetrics.Memory.CommitPercent -gt $thresholds.CommitPercent.Critical) { "Critico" } else { "Advertencia" }
            $differences += [PSCustomObject]@{ Metric = "Commit"; Value = "$($CurrentMetrics.Memory.CommitPercent)%"; Level = $level }
            if ($level -eq "Critico") { $status = "Critico" }
            elseif ($status -ne "Critico") { $status = "Advertencia" }
        }
        
        if ($CurrentMetrics.Memory.PoolNonPagedGB -gt 0 -and $CurrentMetrics.Memory.PoolNonPagedGB -gt $thresholds.PoolNonPagedGB.Warning) {
            $level = if ($CurrentMetrics.Memory.PoolNonPagedGB -gt $thresholds.PoolNonPagedGB.Critical) { "Critico" } else { "Advertencia" }
            $differences += [PSCustomObject]@{ Metric = "Pool no paginado"; Value = "$($CurrentMetrics.Memory.PoolNonPagedGB) GB"; Level = $level }
            if ($level -eq "Critico") { $status = "Critico" }
            elseif ($status -ne "Critico") { $status = "Advertencia" }
        }
        
        if ($CurrentMetrics.System.UptimeDays -gt 0 -and $CurrentMetrics.System.UptimeDays -gt $thresholds.UptimeDays.Warning) {
            $level = if ($CurrentMetrics.System.UptimeDays -gt $thresholds.UptimeDays.Critical) { "Critico" } else { "Advertencia" }
            $differences += [PSCustomObject]@{ Metric = "Uptime"; Value = "$($CurrentMetrics.System.UptimeDays) dias"; Level = $level }
            if ($level -eq "Critico") { $status = "Critico" }
            elseif ($status -ne "Critico") { $status = "Advertencia" }
        }
        
        if ($CurrentMetrics.Memory.PagefileUsedGB -gt 0 -and $CurrentMetrics.Memory.PagefileUsedGB -gt $thresholds.PagefileUsedGB.Warning) {
            $level = if ($CurrentMetrics.Memory.PagefileUsedGB -gt $thresholds.PagefileUsedGB.Critical) { "Critico" } else { "Advertencia" }
            $differences += [PSCustomObject]@{ Metric = "Pagefile usado"; Value = "$($CurrentMetrics.Memory.PagefileUsedGB) GB"; Level = $level }
            if ($level -eq "Critico") { $status = "Critico" }
            elseif ($status -ne "Critico") { $status = "Advertencia" }
        }
        
        if ($CurrentMetrics.Disk.FreePercent -gt 0 -and $CurrentMetrics.Disk.FreePercent -lt $thresholds.FreePercent.Warning) {
            $level = if ($CurrentMetrics.Disk.FreePercent -lt $thresholds.FreePercent.Critical) { "Critico" } else { "Advertencia" }
            $differences += [PSCustomObject]@{ Metric = "Espacio libre C:"; Value = "$($CurrentMetrics.Disk.FreePercent)%"; Level = $level }
            if ($level -eq "Critico") { $status = "Critico" }
            elseif ($status -ne "Critico") { $status = "Advertencia" }
        }
        
        if ($CurrentMetrics.Events.NDIS10317 -gt 0) {
            $differences += [PSCustomObject]@{ Metric = "Wi-Fi Virtual Adapter"; Value = "$($CurrentMetrics.Events.NDIS10317) errores"; Level = "Advertencia" }
            if ($status -ne "Critico") { $status = "Advertencia" }
        }
        
        if ($CurrentMetrics.Events.DiskErrors -gt 0) {
            $differences += [PSCustomObject]@{ Metric = "Errores de disco"; Value = "$($CurrentMetrics.Events.DiskErrors) errores"; Level = "Critico" }
            $status = "Critico"
        }
        
        return @{
            Status = $status
            Differences = $differences
        }
    } catch {
        Write-Warning "Error comparando con baseline: $_"
        return @{
            Status = "Error de comparacion"
            Differences = @()
        }
    }
}

function Save-Baseline {
    param(
        [hashtable]$Data,
        [string]$Path
    )
    
    try {
        $baseline = @{
            Timestamp = $Data.System.Timestamp
            System = @{
                RAMUsedPercent = $Data.Memory.RAMUsedPercent
                CommitPercent = $Data.Memory.CommitPercent
                PoolNonPagedGB = $Data.Memory.PoolNonPagedGB
                PagefileUsedGB = $Data.Memory.PagefileUsedGB
            }
            Disk = @{
                FreePercent = $Data.Disk.FreePercent
            }
            Events = @{
                NDIS10317 = $Data.Events.NDIS10317
                DiskErrors = $Data.Events.DiskErrors
            }
        }
        
        $baseline | ConvertTo-Json -Depth 3 | Out-File -FilePath $Path -Encoding UTF8
        Write-Host "Baseline guardado en: $Path" -ForegroundColor Green
    } catch {
        Write-Warning "Error guardando baseline: $_"
    }
}

function Get-MetricStatus {
    param(
        [decimal]$Value,
        [decimal]$Warning,
        [decimal]$Critical,
        [string]$Type = "standard"
    )
    
    if ($Type -eq "standard") {
        if ($Value -gt $Critical) { return "CRITICO" }
        if ($Value -gt $Warning) { return "Advertencia" }
        return "OK"
    } else {
        if ($Value -lt $Critical) { return "CRITICO" }
        if ($Value -lt $Warning) { return "Advertencia" }
        return "OK"
    }
}

function New-HealthCheckReport {
    param(
        [string]$ReportPath,
        [hashtable]$Data,
        [hashtable]$Comparison
    )
    
    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    $reportName = "health-check-$(Get-Date -Format 'yyyy-MM-dd-HH-mm-ss')"
    $mdPath = Join-Path $ReportPath "$reportName.md"
    
    $status = $Comparison.Status
    $statusEmoji = switch ($status) {
        "OK" { "[OK]" }
        "Advertencia" { "[ADVERTENCIA]" }
        "Critico" { "[CRITICO]" }
        default { "[DESCONOCIDO]" }
    }
    
    $uptimeStatus = Get-MetricStatus -Value $Data.System.UptimeDays -Warning 7 -Critical 10
    $ramStatus = Get-MetricStatus -Value $Data.Memory.RAMUsedPercent -Warning 80 -Critical 90
    $commitStatus = Get-MetricStatus -Value $Data.Memory.CommitPercent -Warning 80 -Critical 90
    $pagefileStatus = Get-MetricStatus -Value $Data.Memory.PagefileUsedGB -Warning 2 -Critical 8
    $poolStatus = Get-MetricStatus -Value $Data.Memory.PoolNonPagedGB -Warning 2 -Critical 4
    $diskStatus = Get-MetricStatus -Value $Data.Disk.FreePercent -Warning 15 -Critical 8 -Type "inverse"
    
    $wslStatus = if ($Data.WSLDocker.WSLRunning) { "[ADVERTENCIA] Si" } else { "[OK] No" }
    $wslImpact = if ($Data.WSLDocker.WSLRunning) { "[ADVERTENCIA] Usando recursos" } else { "[OK] Detenido" }
    $dockerStatus = if ($Data.WSLDocker.DockerRunning) { "[ADVERTENCIA] Si ($($Data.WSLDocker.DockerContainers) contenedores)" } else { "[OK] No" }
    $dockerImpact = if ($Data.WSLDocker.DockerRunning) { "[ADVERTENCIA] Usando recursos" } else { "[OK] Detenido" }
    
    $ndisStatus = if ($Data.Events.NDIS10317 -gt 0) { "[ADVERTENCIA]" } else { "[OK]" }
    $diskErrorsStatus = if ($Data.Events.DiskErrors -gt 0) { "[CRITICO]" } else { "[OK]" }
    
    $content = @"
# PC Health Check

## Veredicto

**Estado general: $statusEmoji $status**

$($Data.Summary.ExecutiveSummary)

---

## Resumen ejecutivo

$($Data.Summary.ExecutiveSummary)

---

## Metricas principales

| Metrica | Valor actual | Estado |
|---------|-------------|--------|
| **Sistema** | | |
| Uptime | $($Data.System.UptimeHuman) | $uptimeStatus |
| Windows | $($Data.System.WindowsVersion) | N/A |
| CPU | $($Data.System.CPUName) | N/A |
| RAM Total | $($Data.System.RAMTotalGB) GB | N/A |
| **Memoria** | | |
| RAM usada | $($Data.Memory.RAMUsedGB) GB ($($Data.Memory.RAMUsedPercent)%) | $ramStatus |
| RAM libre | $($Data.Memory.RAMFreeGB) GB ($($Data.Memory.RAMAvailablePercent)%) | N/A |
| Commit | $($Data.Memory.CommitCurrentGB) GB / $($Data.Memory.CommitLimitGB) GB ($($Data.Memory.CommitPercent)%) | $commitStatus |
| Pagefile usado | $($Data.Memory.PagefileUsedMB) MB / $($Data.Memory.PagefileAllocatedGB) GB | $pagefileStatus |
| Pool paginado | $($Data.Memory.PoolPagedGB) GB | N/A |
| Pool no paginado | $($Data.Memory.PoolNonPagedGB) GB | $poolStatus |
| **Disco** | | |
| Espacio libre C: | $($Data.Disk.FreeGB) GB ($($Data.Disk.FreePercent)%) | $diskStatus |
| Salud disco | $($Data.Disk.HealthStatus) | N/A |
| **Eventos (72h)** | | |
| Errores totales | $($Data.Events.TotalErrors) | if ($Data.Events.TotalErrors -gt 10) { "[ADVERTENCIA]" } else { "[OK]" } |
| Wi-Fi Virtual Adapter (10317) | $($Data.Events.NDIS10317) | $ndisStatus |
| Errores de disco | $($Data.Events.DiskErrors) | $diskErrorsStatus |
| **WSL/Docker** | | |
| WSL instalado | if ($Data.WSLDocker.WSLInstalled) { "[SI] Si" } else { "[NO] No" } | N/A |
| WSL corriendo | $wslStatus | $wslImpact |
| Docker instalado | if ($Data.WSLDocker.DockerInstalled) { "[SI] Si" } else { "[NO] No" } | N/A |
| Docker corriendo | $dockerStatus | $dockerImpact |

---

## Diferencias con baseline

"@

    if ($Comparison.Differences.Count -gt 0) {
        $content += @"

| Metrica | Valor | Nivel |
|---------|-------|-------|
"@
        foreach ($diff in $Comparison.Differences) {
            $content += "| $($diff.Metric) | $($diff.Value) | $($diff.Level) |`n"
        }
    } else {
        $content += @"

No hay diferencias significativas con el baseline o no existe baseline.
"@
    }
    
    $content += @"

---

## Memoria detallada

| Componente | Valor |
|------------|-------|
| RAM usada | $($Data.Memory.RAMUsedGB) GB ($($Data.Memory.RAMUsedPercent)%) |
| RAM libre | $($Data.Memory.RAMFreeGB) GB ($($Data.Memory.RAMAvailablePercent)%) |
| Commit actual | $($Data.Memory.CommitCurrentGB) GB |
| Commit limite | $($Data.Memory.CommitLimitGB) GB ($($Data.Memory.CommitPercent)%) |
| Pagefile asignado | $($Data.Memory.PagefileAllocatedGB) GB |
| Pagefile usado | $($Data.Memory.PagefileUsedMB) MB (pico: $($Data.Memory.PagefilePeakMB) MB) |
| Pool paginado | $($Data.Memory.PoolPagedGB) GB |
| Pool no paginado | $($Data.Memory.PoolNonPagedGB) GB |

---

## Procesos principales

### Top 15 por Private Memory

| Proceso | Instancias | Private Memory (MB) | Working Set (MB) | CPU (s) |
|---------|------------|-------------------|------------------|----------|
"@

    foreach ($proc in $Data.Processes.TopByPrivateMemory) {
        $content += "| $($proc.Name) | $($proc.Instances) | $($proc.PrivateMemoryMB) | $($proc.WorkingSetMB) | $($proc.CPUSec) |`n"
    }
    
    $content += @"

### Procesos especificos

| Proceso | Instancias | Private Memory (MB) | Working Set (MB) | CPU (s) |
|---------|------------|-------------------|------------------|----------|
"@

    if ($Data.Processes.SpecificProcesses.Count -gt 0) {
        foreach ($proc in $Data.Processes.SpecificProcesses) {
            $content += "| $($proc.Name) | $($proc.Instances) | $($proc.PrivateMemoryMB) | $($proc.WorkingSetMB) | $($proc.CPUSec) |`n"
        }
    } else {
        $content += "| No detectados | - | - | - | - |`n"
    }
    
    $content += @"

---

## Servicios ASUS / Armoury / ROG

| Servicio | Estado | Inicio | Clasificacion | Comentario |
|----------|--------|--------|---------------|------------|
"@

    if ($Data.Services.Count -gt 0) {
        foreach ($svc in $Data.Services) {
            $classification = switch -Wildcard ($svc.Name) {
                "*Certificate*" { "Mantener" }
                "*PTP*" { "Mantener (si usa touch)" }
                "*Switch*" { "Mantener (perfiles energia)" }
                "*Optimization*" { "Opcional" }
                "*SystemAnalysis*" { "Opcional" }
                "*SystemDiagnosis*" { "Opcional" }
                "*SoftwareManager*" { "Opcional" }
                "*Armoury*" { "Opcional" }
                "*Aura*" { "Opcional (si usa RGB)" }
                "*GameSDK*" { "Opcional (si usa gaming)" }
                default { "Opcional" }
            }
            $content += "| $($svc.DisplayName) | $($svc.Status) | $($svc.StartType) | $classification | |`n"
        }
    } else {
        $content += "| No detectados | - | - | - | - |`n"
    }
    
    $content += @"

---

## Disco

| Metrica | Valor | Estado |
|---------|-------|--------|
| Unidad | $($Data.Disk.Drive) | N/A |
| Espacio libre | $($Data.Disk.FreeGB) GB ($($Data.Disk.FreePercent)%) | $diskStatus |
| Espacio usado | $($Data.Disk.UsedPercent)% ($([math]::Round($Data.Disk.TotalGB - $Data.Disk.FreeGB, 2)) GB) | N/A |
| Total | $($Data.Disk.TotalGB) GB | N/A |
| Sistema de archivos | $($Data.Disk.FileSystem) | N/A |
| Salud | $($Data.Disk.HealthStatus) | N/A |

---

## Eventos relevantes (ultimas 72h)

**Errores totales:** $($Data.Events.TotalErrors)

| Fuente | Event ID | Cantidad | Ultimo evento | Mensaje resumido |
|--------|----------|----------|---------------|------------------|
"@

    if ($Data.Events.Grouped.Count -gt 0) {
        foreach ($evt in $Data.Events.Grouped) {
            $content += "| $($evt.Source) | $($evt.EventID) | $($evt.Count) | $($evt.LastTime) | $($evt.Message) |`n"
        }
    } else {
        $content += "| No detectados | - | - | - | - |`n"
    }
    
    $content += @"

---

## WSL / Docker

### WSL
- **Instalado:** if ($Data.WSLDocker.WSLInstalled) { "[SI] Si" } else { "[NO] No" }
- **Corriendo:** if ($Data.WSLDocker.WSLRunning) { "[ADVERTENCIA] Si" } else { "[OK] No" }
- **Distribuciones:** if ($Data.WSLDocker.WSLDistributions.Count -gt 0) { $($Data.WSLDocker.WSLDistributions -join ", ") } else { "N/A" }

### Docker
- **Instalado:** if ($Data.WSLDocker.DockerInstalled) { "[SI] Si" } else { "[NO] No" }
- **Corriendo:** if ($Data.WSLDocker.DockerRunning) { "[ADVERTENCIA] Si ($($Data.WSLDocker.DockerContainers) contenedores)" } else { "[OK] No" }

---

## Startup

| Programa | Comando | Usuario | Ubicacion |
|----------|---------|---------|-----------|
"@

    if ($Data.Startup.Count -gt 0) {
        foreach ($item in $Data.Startup) {
            $content += "| $($item.Name) | $($item.Command) | $($item.User) | $($item.Location) |`n"
        }
    } else {
        $content += "| No detectados | - | - | - |`n"
    }
    
    $content += @"

---

## Recomendaciones

### Acciones seguras (sin riesgo)

"@

    if ($Data.System.UptimeDays -gt 7) {
        $content += "1. **Reiniciar el equipo** - Uptime >7 dias, reiniciar para limpiar memoria latente. (Mejor que apagar/prender si inicio rapido esta activo)`n"
    } else {
        $content += "1. **Reiniciar el equipo** - Si el uptime es >7 dias, reiniciar para limpiar memoria latente. (Mejor que apagar/prender si inicio rapido esta activo)`n"
    }
    
    $chromeTotal = ($Data.Processes.SpecificProcesses | Where-Object { $_.Name -like "*chrome*" })
    if ($chromeTotal) {
        $chromeMemory = ($chromeTotal | Measure-Object PrivateMemoryMB -Sum).Sum
        if ($chromeMemory -gt 2000) {
            $content += "2. **Cerrar pestañas Chrome no usadas** - Chrome usa $([math]::Round($chromeMemory, 0)) MB, reducir pestañas`n"
        } else {
            $content += "2. **Cerrar pestañas Chrome no usadas** - Reducir uso de RAM si Chrome esta alto.`n"
        }
    } else {
        $content += "2. **Cerrar pestañas Chrome no usadas** - Reducir uso de RAM si Chrome esta alto.`n"
    }
    
    $content += "3. **Revisar modo de energia** - Segun temperatura/uso, considerar cambiar a 'Alto rendimiento' en desktop o 'Equilibrado' en notebook (no automatico en notebooks gamer para evitar sobrecalentamiento)`n"
    
    $content += @"

### Acciones reversibles con bajo riesgo

"@
    
    if ($Data.Services.Count -gt 0) {
        $hasOptimization = $Data.Services | Where-Object { $_.Name -like "*Optimization*" }
        if ($hasOptimization) {
            $content += "1. **Desactivar ASUS Optimization** - Servicio opcional, ahorra recursos.`n"
        } else {
            $content += "1. **Desactivar ASUS Optimization** - Servicio opcional, ahorra recursos (si esta activo).`n"
        }
        
        $hasAnalysis = $Data.Services | Where-Object { $_.Name -like "*SystemAnalysis*" }
        if ($hasAnalysis) {
            $content += "2. **Desactivar ASUS System Analysis** - Servicio opcional, ahorra recursos.`n"
        } else {
            $content += "2. **Desactivar ASUS System Analysis** - Servicio opcional, ahorra recursos (si esta activo).`n"
        }
        
        $hasDiagnosis = $Data.Services | Where-Object { $_.Name -like "*SystemDiagnosis*" }
        if ($hasDiagnosis) {
            $content += "3. **Desactivar ASUS System Diagnosis** - Servicio opcional, ahorra recursos.`n"
        } else {
            $content += "3. **Desactivar ASUS System Diagnosis** - Servicio opcional, ahorra recursos (si esta activo).`n"
        }
        
        $hasManager = $Data.Services | Where-Object { $_.Name -like "*SoftwareManager*" }
        if ($hasManager) {
            $content += "4. **Desactivar ASUS Software Manager** - Servicio opcional, ahorra recursos.`n"
        } else {
            $content += "4. **Desactivar ASUS Software Manager** - Servicio opcional, ahorra recursos (si esta activo).`n"
        }
    } else {
        $content += "1. **Desactivar ASUS Optimization** - Servicio opcional, ahorra recursos (si esta activo).`n"
        $content += "2. **Desactivar ASUS System Analysis** - Servicio opcional, ahorra recursos (si esta activo).`n"
        $content += "3. **Desactivar ASUS System Diagnosis** - Servicio opcional, ahorra recursos (si esta activo).`n"
        $content += "4. **Desactivar ASUS Software Manager** - Servicio opcional, ahorra recursos (si esta activo).`n"
    }
    
    $content += @"

### Acciones que requieren admin

"@

    if ($Data.Events.NDIS10317 -gt 0) {
        $content += "1. **Desactivar Wi-Fi Direct Virtual Adapter** - Se detectaron $($Data.Events.NDIS10317) errores NDIS 10317 en ultimas 72h. Desactivar si no se usa Wi-Fi Direct.`n"
    } else {
        $content += "1. **Desactivar Wi-Fi Direct Virtual Adapter** - Si hay errores NDIS 10317 y no se usa Wi-Fi Direct.`n"
    }
    
    $content += "2. **Desactivar ASUS AURA SYNC lighting service** - Solo si no controlas RGB.`n"
    $content += "3. **Desactivar Armoury Crate Service** - Solo si no controlas RGB/teclado/gaming.`n"
    
    $content += @"

### Acciones no recomendadas por ahora

"@

    if ($Data.Memory.PagefileUsedGB -lt 2 -and $Data.Memory.CommitPercent -lt 90) {
        $content += "1. **Cambiar pagefile** - NO recomendado. Pagefile usado bajo ($($Data.Memory.PagefileUsedMB) MB), commit $($Data.Memory.CommitPercent)%. Sistema OK.`n"
    } else {
        $content += "1. **Cambiar pagefile** - NO recomendado salvo evidencia real de uso sostenido.`n"
    }
    
    if (-not $Data.WSLDocker.WSLRunning -and -not $Data.WSLDocker.DockerRunning) {
        $content += "2. **Desinstalar WSL/Docker** - NO recomendado. Estan detenidos, no consumen recursos.`n"
    } else {
        $content += "2. **Desinstalar WSL/Docker** - NO recomendado salvo que no se usen nunca.`n"
    }
    
    $content += "3. **Modificar registro** - NO recomendado. Esta herramienta solo diagnostica.`n"
    
    $content += @"

---

## Informacion del reporte

- **Fecha:** $timestamp
- **Script version:** 1.0
- **Ubicacion:** $mdPath

---
*Este reporte fue generado automaticamente por PC Health Check. No se modifico ningun archivo ni configuracion del sistema.*
"@

    try {
        $content | Out-File -FilePath $mdPath -Encoding UTF8
        return $mdPath
    } catch {
        Write-Warning "Error guardando reporte: $_"
        return $null
    }
}

function Invoke-HealthCheck {
    param(
        [switch]$SaveBaseline
    )
    
    $scriptPath = $PSScriptRoot
    $reportsPath = Join-Path $scriptPath "reports"
    $baselinesPath = Join-Path $scriptPath "baselines"
    $configPath = Join-Path $scriptPath "config"
    $logsPath = Join-Path $scriptPath "logs"
    $baselinePath = Join-Path $baselinesPath "baseline-latest.json"
    
    if (-not (Test-Path $reportsPath)) { New-Item -ItemType Directory -Path $reportsPath -Force | Out-Null }
    if (-not (Test-Path $baselinesPath)) { New-Item -ItemType Directory -Path $baselinesPath -Force | Out-Null }
    if (-not (Test-Path $configPath)) { New-Item -ItemType Directory -Path $configPath -Force | Out-Null }
    if (-not (Test-Path $logsPath)) { New-Item -ItemType Directory -Path $logsPath -Force | Out-Null }
    
    Write-Host "`n=== PC Health Check ===`n" -ForegroundColor Cyan
    Write-Host "Iniciando diagnostico...`n" -ForegroundColor Green
    
    $Data = @{}
    
    Write-Host "Recolectando informacion del sistema..." -ForegroundColor Yellow
    $Data.System = Get-SystemInfo
    
    Write-Host "Recolectando metricas de memoria..." -ForegroundColor Yellow
    $Data.Memory = Get-MemoryMetrics
    
    Write-Host "Analizando procesos..." -ForegroundColor Yellow
    $Data.Processes = Get-TopProcesses
    
    Write-Host "Revisando servicios ASUS..." -ForegroundColor Yellow
    $Data.Services = Get-ASUSServices
    
    Write-Host "Analizando disco..." -ForegroundColor Yellow
    $Data.Disk = Get-DiskInfo
    
    Write-Host "Revisando eventos..." -ForegroundColor Yellow
    $Data.Events = Get-RecentEvents
    
    Write-Host "Revisando WSL/Docker..." -ForegroundColor Yellow
    $Data.WSLDocker = Get-WSLDockerInfo
    
    Write-Host "Analizando programas de inicio..." -ForegroundColor Yellow
    $Data.Startup = Get-StartupInfo
    
    Write-Host "`nComparando con baseline..." -ForegroundColor Yellow
    $Comparison = Compare-WithBaseline -CurrentMetrics $Data -BaselinePath $baselinePath
    $Data.Comparison = $Comparison
    
    Write-Host "`nGenerando resumen..." -ForegroundColor Yellow
    
    $summary = "Sistema Windows $($Data.System.WindowsVersion) con uptime de $($Data.System.UptimeHuman). RAM usada: $($Data.Memory.RAMUsedPercent)%, Commit: $($Data.Memory.CommitPercent)%, Pool no paginado: $($Data.Memory.PoolNonPagedGB) GB. "
    
    if ($Comparison.Status -eq "OK") {
        $summary += "Estado general: optimo. Sin problemas detectados."
    } elseif ($Comparison.Status -eq "Advertencia") {
        $summary += "Estado general: advertencia. Se detectaron $($Comparison.Differences.Count) metricas fuera de rango. Revisar tabla de diferencias."
    } else {
        $summary += "Estado general: critico. Se detectaron $($Comparison.Differences.Count) metricas criticas. Se recomienda accion inmediata."
    }
    
    $Data.Summary = @{
        ExecutiveSummary = $summary
    }
    
    Write-Host "`nGenerando reporte..." -ForegroundColor Yellow
    $reportPath = New-HealthCheckReport -ReportPath $reportsPath -Data $Data -Comparison $Comparison
    
    if ($SaveBaseline) {
        Write-Host "`nGuardando baseline..." -ForegroundColor Yellow
        Save-Baseline -Data $Data -Path $baselinePath
    }
    
    $finalStatusColor = switch ($Comparison.Status) { "OK" { "Green" } "Advertencia" { "Yellow" } "Critico" { "Red" } default { "White" } }
    
    Write-Host "`n=== Resumen ===`n" -ForegroundColor Cyan
    Write-Host "Estado: $statusEmoji $($Comparison.Status)" -ForegroundColor $finalStatusColor
    Write-Host "RAM usada: $($Data.Memory.RAMUsedPercent)%" -ForegroundColor White
    Write-Host "Commit: $($Data.Memory.CommitPercent)%" -ForegroundColor White
    Write-Host "Pool no paginado: $($Data.Memory.PoolNonPagedGB) GB" -ForegroundColor White
    Write-Host "Uptime: $($Data.System.UptimeHuman)" -ForegroundColor White
    Write-Host "Errores relevantes: $($Data.Events.TotalErrors)" -ForegroundColor White
    Write-Host "Reporte generado: $reportPath`n" -ForegroundColor Green
    
    Write-Host "Presione una tecla para salir..." -ForegroundColor Gray
    $null = $Host.UI.RawUI.ReadKey("NoEcho,IncludeKeyDown")
}

if ($args -contains "-SaveBaseline") {
    Invoke-HealthCheck -SaveBaseline
} else {
    Invoke-HealthCheck
}