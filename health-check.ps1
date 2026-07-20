function Get-SystemInfo {
    try {
        $os = Get-CimInstance Win32_OperatingSystem -ErrorAction Stop
        $cpu = Get-CimInstance Win32_Processor -ErrorAction Stop | Select-Object -First 1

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

function Get-CPUMetrics {
    try {
        try {
            $samples = @()

            $utilityCounter = Get-Counter '\Processor Information(_Total)\% Processor Utility' -SampleInterval 1 -MaxSamples 5 -ErrorAction SilentlyContinue
            if ($utilityCounter) {
                $samples += $utilityCounter.CounterSamples | Select-Object -ExpandProperty CookedValue
            }

            if ($samples.Count -eq 0) {
                $cpuCounter = Get-Counter '\Processor(_Total)\% Processor Time' -SampleInterval 1 -MaxSamples 5 -ErrorAction Stop
                $samples += $cpuCounter.CounterSamples | Select-Object -ExpandProperty CookedValue
            }

            $cpuSamples = @($samples | Where-Object { $_ -ne $null })
            if ($cpuSamples.Count -eq 0) {
                throw "Sin muestras validas de CPU"
            }

            $queueCounter = Get-Counter '\System\Processor Queue Length' -ErrorAction SilentlyContinue

            return @{
                AverageUsagePercent = [math]::Round((($cpuSamples | Measure-Object -Average).Average), 2)
                PeakUsagePercent = [math]::Round((($cpuSamples | Measure-Object -Maximum).Maximum), 2)
                QueueLength = if ($queueCounter) { [math]::Round($queueCounter.CounterSamples[0].CookedValue, 2) } else { 0 }
                SampleSeconds = $cpuSamples.Count
                Source = "PerformanceCounter"
            }
        } catch {
            $cpuPerf = Get-CimInstance Win32_PerfFormattedData_PerfOS_Processor -ErrorAction SilentlyContinue |
                Where-Object Name -eq '_Total' |
                Select-Object -First 1
            $cpuLoad = Get-CimInstance Win32_Processor -ErrorAction SilentlyContinue | Select-Object -First 1
            $cpuAverage = if ($cpuPerf -and $null -ne $cpuPerf.PercentProcessorTime) { $cpuPerf.PercentProcessorTime } elseif ($cpuLoad) { $cpuLoad.LoadPercentage } else { 0 }
            $queueLength = if ($cpuPerf -and $null -ne $cpuPerf.ProcessorQueueLength) { $cpuPerf.ProcessorQueueLength } else { 0 }

            return @{
                AverageUsagePercent = [math]::Round($cpuAverage, 2)
                PeakUsagePercent = [math]::Round($cpuAverage, 2)
                QueueLength = [math]::Round($queueLength, 2)
                SampleSeconds = 1
                Source = "CIM"
            }
        }
    } catch {
        Write-Warning "Error obteniendo metricas de CPU: $_"
        return @{
            AverageUsagePercent = 0
            PeakUsagePercent = 0
            QueueLength = 0
            SampleSeconds = 0
            Source = "Unavailable"
        }
    }
}

function Get-MemoryMetrics {
    try {
        $os = Get-CimInstance Win32_OperatingSystem -ErrorAction Stop
        $memory = Get-CimInstance Win32_PerfFormattedData_PerfOS_Memory -ErrorAction SilentlyContinue
        $pagefileUsage = Get-CimInstance Win32_PageFileUsage -ErrorAction SilentlyContinue | Select-Object -First 1
        $pagefileSetting = Get-CimInstance Win32_PageFileSetting -ErrorAction SilentlyContinue | Select-Object -First 1

        $ramUsed = $os.TotalVisibleMemorySize - $os.FreePhysicalMemory
        $ramTotal = $os.TotalVisibleMemorySize
        $ramFree = $os.FreePhysicalMemory
        $commitCurrent = if ($memory) { $memory.CommittedBytes } else { 0 }
        $commitLimit = if ($memory) { $memory.CommitLimit } else { 0 }

        return @{
            RAMUsedGB = [math]::Round($ramUsed / 1MB, 2)
            RAMFreeGB = [math]::Round($ramFree / 1MB, 2)
            RAMAvailableGB = [math]::Round($ramFree / 1MB, 2)
            RAMTotalGB = [math]::Round($ramTotal / 1MB, 2)
            RAMUsedPercent = [math]::Round((($ramUsed / $ramTotal) * 100), 2)
            RAMAvailablePercent = [math]::Round((($ramFree / $ramTotal) * 100), 2)
            CommitCurrentGB = [math]::Round($commitCurrent / 1GB, 2)
            CommitLimitGB = [math]::Round($commitLimit / 1GB, 2)
            CommitPercent = if ($commitLimit -gt 0) { [math]::Round((($commitCurrent / $commitLimit) * 100), 2) } else { 0 }
            PagefileAllocatedGB = if ($pagefileSetting) { [math]::Round(($pagefileSetting.InitialSize / 1024), 2) } else { 0 }
            PagefileUsedMB = if ($pagefileUsage) { $pagefileUsage.CurrentUsage } else { 0 }
            PagefileUsedGB = if ($pagefileUsage) { [math]::Round(($pagefileUsage.CurrentUsage / 1024), 2) } else { 0 }
            PagefilePeakMB = if ($pagefileUsage) { $pagefileUsage.PeakUsage } else { 0 }
            PoolPagedGB = if ($memory) { [math]::Round(($memory.PoolPagedBytes / 1GB), 3) } else { 0 }
            PoolNonPagedGB = if ($memory) { [math]::Round(($memory.PoolNonpagedBytes / 1GB), 3) } else { 0 }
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
        $specificProcesses = foreach ($procName in $specific) {
            $grouped | Where-Object { $_.Name -like "*$procName*" }
        }

        $topByCpu = Get-Process -ErrorAction SilentlyContinue |
            Sort-Object CPU -Descending |
            Select-Object -First 15 |
            ForEach-Object {
                [PSCustomObject]@{
                    Name = $_.ProcessName
                    Id = $_.Id
                    CPUSeconds = [math]::Round($_.CPU, 2)
                    WorkingSetMB = [math]::Round($_.WorkingSet / 1MB, 2)
                    PrivateMemoryMB = [math]::Round($_.PrivateMemorySize / 1MB, 2)
                }
            }

        return @{
            TopByPrivateMemory = $grouped | Select-Object -First 15
            SpecificProcesses = @($specificProcesses)
            TopByCPU = @($topByCpu)
        }
    } catch {
        Write-Warning "Error obteniendo procesos: $_"
        return @{
            TopByPrivateMemory = @()
            SpecificProcesses = @()
            TopByCPU = @()
        }
    }
}

function Get-ASUSServices {
    try {
        $keywords = @('ASUS', 'Armoury', 'ROG', 'AURA', 'GameSDK')
        return Get-Service | Where-Object {
            $service = $_
            $keywords | Where-Object { $service.DisplayName -like "*$_*" -or $service.Name -like "*$_*" }
        } | ForEach-Object {
            [PSCustomObject]@{
                Name = $_.Name
                DisplayName = $_.DisplayName
                Status = $_.Status
                StartType = $_.StartType
            }
        }
    } catch {
        Write-Warning "Error obteniendo servicios ASUS: $_"
        return @()
    }
}

function Get-DiskInfo {
    try {
        $volumes = Get-CimInstance Win32_LogicalDisk -Filter "DriveType=3" -ErrorAction Stop | Sort-Object DeviceID
        $systemDisk = $volumes | Where-Object DeviceID -eq 'C:' | Select-Object -First 1
        if (-not $systemDisk) {
            $systemDisk = $volumes | Select-Object -First 1
        }

        $diskCounters = Get-Counter '\PhysicalDisk(_Total)\Avg. Disk Queue Length','\PhysicalDisk(_Total)\% Disk Time' -ErrorAction SilentlyContinue
        $queueLength = 0
        $activeTime = 0
        if ($diskCounters) {
            $queueSample = $diskCounters.CounterSamples | Where-Object Path -like '*Avg. Disk Queue Length'
            $activeSample = $diskCounters.CounterSamples | Where-Object Path -like '*% Disk Time'
            if ($queueSample) { $queueLength = [math]::Round($queueSample[0].CookedValue, 2) }
            if ($activeSample) { $activeTime = [math]::Round($activeSample[0].CookedValue, 2) }
        }

        $volumeDetails = $volumes | ForEach-Object {
            $freePercent = if ($_.Size -gt 0) { [math]::Round((($_.FreeSpace / $_.Size) * 100), 2) } else { 0 }
            [PSCustomObject]@{
                Drive = $_.DeviceID
                Label = $_.VolumeName
                FileSystem = $_.FileSystem
                FreeGB = [math]::Round($_.FreeSpace / 1GB, 2)
                TotalGB = [math]::Round($_.Size / 1GB, 2)
                FreePercent = $freePercent
                UsedPercent = [math]::Round((100 - $freePercent), 2)
            }
        }

        return @{
            Drive = $systemDisk.DeviceID
            FreeGB = [math]::Round($systemDisk.FreeSpace / 1GB, 2)
            TotalGB = [math]::Round($systemDisk.Size / 1GB, 2)
            FreePercent = [math]::Round((($systemDisk.FreeSpace / $systemDisk.Size) * 100), 2)
            UsedPercent = [math]::Round((100 - (($systemDisk.FreeSpace / $systemDisk.Size) * 100)), 2)
            HealthStatus = "Healthy"
            FileSystem = $systemDisk.FileSystem
            QueueLength = $queueLength
            ActiveTimePercent = $activeTime
            Volumes = @($volumeDetails)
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
            QueueLength = 0
            ActiveTimePercent = 0
            Volumes = @()
        }
    }
}

function Get-RecentEvents {
    try {
        $startTime = (Get-Date).AddHours(-72)
        $systemEvents = Get-WinEvent -FilterHashtable @{ LogName = 'System'; Level = 2; StartTime = $startTime } -ErrorAction SilentlyContinue
        $appEvents = Get-WinEvent -FilterHashtable @{ LogName = 'Application'; Level = 2; StartTime = $startTime } -ErrorAction SilentlyContinue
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
            $lastEvent = $_.Group | Sort-Object TimeCreated -Descending | Select-Object -First 1
            $message = [string]$lastEvent.Message
            [PSCustomObject]@{
                Source = $lastEvent.ProviderName
                EventID = $lastEvent.Id
                Count = $_.Count
                LastTime = $lastEvent.TimeCreated
                Message = if ($message.Length -gt 100) { $message.Substring(0, 100) + "..." } else { $message }
            }
        } | Sort-Object Count -Descending | Select-Object -First 15

        $dcom10010 = @($events | Where-Object { $_.ProviderName -eq 'Microsoft-Windows-DistributedCOM' -and $_.Id -eq 10010 }).Count
        $vss8193Events = @($events | Where-Object { $_.ProviderName -eq 'VSS' -and $_.Id -eq 8193 })
        $vss8193 = $vss8193Events.Count
        $vss8193LastMessage = if ($vss8193 -gt 0) { [string]$vss8193Events[0].Message } else { "" }

        return @{
            TotalErrors = $events.Count
            Grouped = @($grouped)
            NDIS10317 = @($events | Where-Object { $_.ProviderName -like '*NDIS*' -and $_.Id -eq 10317 }).Count
            DiskErrors = @($events | Where-Object { $_.ProviderName -like '*Disk*' -or $_.ProviderName -like '*Ntfs*' -or $_.ProviderName -like '*storahci*' }).Count
            DCOM10010 = $dcom10010
            VSS8193 = $vss8193
            VSS8193LastMessage = $vss8193LastMessage
        }
    } catch {
        Write-Warning "Error obteniendo eventos: $_"
        return @{
            TotalErrors = 0
            Grouped = @()
            NDIS10317 = 0
            DiskErrors = 0
            DCOM10010 = 0
            VSS8193 = 0
            VSS8193LastMessage = ""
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
            $cleanOutput = foreach ($line in $wslOutput) {
                ([string]$line) -replace "`0", ""
            }
            $distros = foreach ($line in $cleanOutput) {
                if ($line -match '^\s*\*?\s*([^\s][^\r\n]*?)\s{2,}(Running|Stopped|Installing)\s+\d+\s*$') {
                    $matches[1].Trim()
                }
            }
            $result.WSLDistributions = @($distros | Where-Object { $_ -and $_ -notmatch '^NAME$' })
            $result.WSLRunning = @($cleanOutput | Where-Object { $_ -match '\bRunning\b' }).Count -gt 0
        }
    } catch {
        Write-Warning "WSL no detectado o error: $_"
    }

    try {
        $dockerCommand = Get-Command docker -ErrorAction SilentlyContinue
        if ($dockerCommand) {
            $result.DockerInstalled = $true
            $dockerOutput = docker ps 2>&1
            if ($LASTEXITCODE -eq 0) {
                $result.DockerRunning = $true
                $result.DockerContainers = (@($dockerOutput | Select-Object -Skip 1) | Measure-Object).Count
            }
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

        return $startup | ForEach-Object {
            $commandText = [string]$_.Command
            $impact = "Medio"
            if ($commandText -match 'OneDrive|Teams|Discord|Steam|Adobe|Creative Cloud|Spotify|Docker|iCloud|GoogleDrive|Dropbox') {
                $impact = "Alto"
            } elseif ($commandText -match 'SecurityHealth|Windows Defender|Touchpad|Audio|Synaptics|Realtek|Intel|NVIDIA') {
                $impact = "Bajo"
            }

            [PSCustomObject]@{
                Name = $_.Name
                Command = if ($commandText.Length -gt 80) { $commandText.Substring(0, 80) + "..." } else { $commandText }
                User = if ($_.User -like "*$currentUser*") { "Usuario actual" } else { "Sistema" }
                Location = $_.Location
                Impact = $impact
            }
        }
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
            CpuAverage = @{ Warning = 60; Critical = 85 }
            DiskActive = @{ Warning = 70; Critical = 90 }
        }

        $checks = @(
            @{ Value = $CurrentMetrics.Memory.RAMUsedPercent; Warning = 80; Critical = 90; Metric = 'RAM usada'; Format = { param($v) "$v%" } }
            @{ Value = $CurrentMetrics.Memory.CommitPercent; Warning = 80; Critical = 90; Metric = 'Commit'; Format = { param($v) "$v%" } }
            @{ Value = $CurrentMetrics.Memory.PoolNonPagedGB; Warning = 2; Critical = 4; Metric = 'Pool no paginado'; Format = { param($v) "$v GB" } }
            @{ Value = $CurrentMetrics.System.UptimeDays; Warning = 7; Critical = 10; Metric = 'Uptime'; Format = { param($v) "$v dias" } }
            @{ Value = $CurrentMetrics.Memory.PagefileUsedGB; Warning = 2; Critical = 8; Metric = 'Pagefile usado'; Format = { param($v) "$v GB" } }
            @{ Value = $CurrentMetrics.CPU.AverageUsagePercent; Warning = 60; Critical = 85; Metric = 'CPU promedio'; Format = { param($v) "$v%" } }
            @{ Value = $CurrentMetrics.Disk.ActiveTimePercent; Warning = 70; Critical = 90; Metric = 'Actividad de disco'; Format = { param($v) "$v%" } }
        )

        foreach ($check in $checks) {
            if ($check.Value -gt $check.Warning) {
                $level = if ($check.Value -gt $check.Critical) { "Critico" } else { "Advertencia" }
                $differences += [PSCustomObject]@{
                    Metric = $check.Metric
                    Value = & $check.Format $check.Value
                    Level = $level
                }
                if ($level -eq "Critico") { $status = "Critico" }
                elseif ($status -ne "Critico") { $status = "Advertencia" }
            }
        }

        if ($CurrentMetrics.Disk.FreePercent -gt 0 -and $CurrentMetrics.Disk.FreePercent -lt $thresholds.FreePercent.Warning) {
            $level = if ($CurrentMetrics.Disk.FreePercent -lt $thresholds.FreePercent.Critical) { "Critico" } else { "Advertencia" }
            $differences += [PSCustomObject]@{ Metric = "Espacio libre C:"; Value = "$($CurrentMetrics.Disk.FreePercent)%"; Level = $level }
            if ($level -eq "Critico") { $status = "Critico" } elseif ($status -ne "Critico") { $status = "Advertencia" }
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
                UptimeDays = $Data.System.UptimeDays
                CpuAverage = $Data.CPU.AverageUsagePercent
            }
            Memory = @{
                RAMUsedPercent = $Data.Memory.RAMUsedPercent
                CommitPercent = $Data.Memory.CommitPercent
                PoolNonPagedGB = $Data.Memory.PoolNonPagedGB
                PagefileUsedGB = $Data.Memory.PagefileUsedGB
            }
            Disk = @{
                FreePercent = $Data.Disk.FreePercent
                ActiveTimePercent = $Data.Disk.ActiveTimePercent
            }
            Events = @{
                NDIS10317 = $Data.Events.NDIS10317
                DiskErrors = $Data.Events.DiskErrors
                VSS8193 = $Data.Events.VSS8193
            }
        }

        $baseline | ConvertTo-Json -Depth 4 | Out-File -FilePath $Path -Encoding utf8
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
    }

    if ($Value -lt $Critical) { return "CRITICO" }
    if ($Value -lt $Warning) { return "Advertencia" }
    return "OK"
}

function Get-HealthScore {
    param(
        [hashtable]$Data
    )

    $score = 100
    $findings = @()

    if ($Data.Memory.RAMUsedPercent -ge 90) { $score -= 25; $findings += "RAM muy alta" }
    elseif ($Data.Memory.RAMUsedPercent -ge 80) { $score -= 12; $findings += "RAM alta" }

    if ($Data.Memory.CommitPercent -ge 90) { $score -= 20; $findings += "Commit alto" }
    elseif ($Data.Memory.CommitPercent -ge 80) { $score -= 10; $findings += "Commit elevado" }

    if ($Data.CPU.AverageUsagePercent -ge 85) { $score -= 15; $findings += "CPU sostenida alta" }
    elseif ($Data.CPU.AverageUsagePercent -ge 60) { $score -= 8; $findings += "CPU moderadamente alta" }

    if ($Data.Disk.FreePercent -lt 8) { $score -= 20; $findings += "Disco del sistema casi lleno" }
    elseif ($Data.Disk.FreePercent -lt 15) { $score -= 10; $findings += "Poco espacio libre en disco" }

    if ($Data.Disk.ActiveTimePercent -ge 90) { $score -= 12; $findings += "Disco muy ocupado" }
    elseif ($Data.Disk.ActiveTimePercent -ge 70) { $score -= 6; $findings += "Disco con actividad alta" }

    if ($Data.System.UptimeDays -ge 10) { $score -= 8; $findings += "Uptime prolongado" }
    elseif ($Data.System.UptimeDays -ge 7) { $score -= 4; $findings += "Conviene reiniciar" }

    if ($Data.Events.DiskErrors -gt 0) { $score -= 25; $findings += "Errores de disco en eventos" }
    if ($Data.Events.VSS8193 -gt 0) { $score -= 5; $findings += "VSS 8193 requiere revision" }
    if (($Data.Events.TotalErrors - $Data.Events.DCOM10010) -gt 10) { $score -= 6; $findings += "Errores no rutinarios recientes" }
    elseif (($Data.Events.TotalErrors - $Data.Events.DCOM10010) -gt 3) { $score -= 3; $findings += "Algunos errores recientes a revisar" }

    if ($score -lt 0) { $score = 0 }

    return @{
        Value = $score
        Level = if ($score -ge 85) { "Bueno" } elseif ($score -ge 65) { "Atencion" } else { "Critico" }
        Findings = $findings
    }
}

function Export-HealthCheckJson {
    param(
        [string]$ReportPath,
        [hashtable]$Data
    )

    try {
        $jsonPath = Join-Path $ReportPath "health-check-$(Get-Date -Format 'yyyy-MM-dd-HH-mm-ss').json"
        $Data | ConvertTo-Json -Depth 6 | Out-File -FilePath $jsonPath -Encoding utf8
        return $jsonPath
    } catch {
        Write-Warning "Error exportando JSON: $_"
        return $null
    }
}

function Invoke-PerformanceAction {
    param(
        [ValidateSet('CleanTemp', 'RestartExplorer', 'StopDockerDesktop', 'PoolGuidance')]
        [string]$Action
    )

    switch ($Action) {
        'CleanTemp' {
            $targets = @(
                $env:TEMP,
                (Join-Path $env:LOCALAPPDATA 'Temp')
            ) | Select-Object -Unique

            $deletedFiles = 0
            $freedBytes = 0

            foreach ($target in $targets) {
                if (-not $target -or -not (Test-Path $target)) { continue }

                Get-ChildItem -LiteralPath $target -Force -File -Recurse -ErrorAction SilentlyContinue | ForEach-Object {
                    try {
                        $freedBytes += $_.Length
                        Remove-Item -LiteralPath $_.FullName -Force -ErrorAction Stop
                        $deletedFiles++
                    } catch {
                    }
                }
            }

            Write-Host "`nLimpieza de temporales finalizada." -ForegroundColor Green
            Write-Host "Archivos eliminados: $deletedFiles" -ForegroundColor White
            Write-Host "Espacio potencial recuperado: $([math]::Round($freedBytes / 1MB, 2)) MB`n" -ForegroundColor White
            return
        }
        'RestartExplorer' {
            Write-Host "`nReiniciando Explorer..." -ForegroundColor Yellow
            Get-Process explorer -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
            Start-Sleep -Seconds 2
            Start-Process explorer.exe
            Write-Host "Explorer reiniciado.`n" -ForegroundColor Green
            return
        }
        'StopDockerDesktop' {
            $dockerProcesses = Get-Process -ErrorAction SilentlyContinue | Where-Object {
                $_.ProcessName -match 'Docker|com\.docker|Docker Desktop'
            }

            if (-not $dockerProcesses) {
                Write-Host "`nDocker Desktop no esta corriendo.`n" -ForegroundColor Yellow
                return
            }

            $dockerProcesses | Stop-Process -Force -ErrorAction SilentlyContinue
            Write-Host "`nDocker Desktop y procesos asociados detenidos.`n" -ForegroundColor Green
            return
        }
        'PoolGuidance' {
            Write-Host "`nPool no paginado: no existe una limpieza segura y confiable desde este script." -ForegroundColor Yellow
            Write-Host "Acciones recomendadas:" -ForegroundColor White
            Write-Host "1. Reiniciar Windows si el pool crecio de forma anormal." -ForegroundColor White
            Write-Host "2. Revisar drivers o servicios si el pool sube sostenidamente entre reinicios." -ForegroundColor White
            Write-Host "3. Usar este health check para confirmar si el valor realmente esta alto." -ForegroundColor White
            Write-Host "4. Si reaparece, investigar con PoolMon/RAMMap como paso de diagnostico.`n" -ForegroundColor White
            return
        }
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
        "Sin baseline" { "[SIN BASELINE]" }
        default { "[DESCONOCIDO]" }
    }

    $uptimeStatus = Get-MetricStatus -Value $Data.System.UptimeDays -Warning 7 -Critical 10
    $cpuStatus = Get-MetricStatus -Value $Data.CPU.AverageUsagePercent -Warning 60 -Critical 85
    $ramStatus = Get-MetricStatus -Value $Data.Memory.RAMUsedPercent -Warning 80 -Critical 90
    $commitStatus = Get-MetricStatus -Value $Data.Memory.CommitPercent -Warning 80 -Critical 90
    $pagefileStatus = Get-MetricStatus -Value $Data.Memory.PagefileUsedGB -Warning 2 -Critical 8
    $poolStatus = Get-MetricStatus -Value $Data.Memory.PoolNonPagedGB -Warning 2 -Critical 4
    $diskStatus = Get-MetricStatus -Value $Data.Disk.FreePercent -Warning 15 -Critical 8 -Type "inverse"
    $diskActivityStatus = Get-MetricStatus -Value $Data.Disk.ActiveTimePercent -Warning 70 -Critical 90
    $wslInstalledText = if ($Data.WSLDocker.WSLInstalled) { "[SI] Si" } else { "[NO] No" }
    $wslRunningText = if ($Data.WSLDocker.WSLRunning) { "[ADVERTENCIA] Si" } else { "[OK] No" }
    $dockerInstalledText = if ($Data.WSLDocker.DockerInstalled) { "[SI] Si" } else { "[NO] No" }
    $dockerRunningText = if ($Data.WSLDocker.DockerRunning) { "[ADVERTENCIA] Si ($($Data.WSLDocker.DockerContainers) contenedores)" } else { "[OK] No" }
    $wslDistroText = if ($Data.WSLDocker.WSLDistributions.Count -gt 0) { $Data.WSLDocker.WSLDistributions -join ", " } else { "N/A" }
    $eventStatus = if ($Data.Events.TotalErrors -gt 10) { "[ADVERTENCIA]" } else { "[OK]" }
    $ndisStatus = if ($Data.Events.NDIS10317 -gt 0) { "[ADVERTENCIA]" } else { "[OK]" }
    $diskErrorsStatus = if ($Data.Events.DiskErrors -gt 0) { "[CRITICO]" } else { "[OK]" }
    $vssStatus = if ($Data.Events.VSS8193 -gt 0) { "[ADVERTENCIA]" } else { "[OK]" }

    $content = @"
# PC Health Check

## Veredicto

**Estado general: $statusEmoji $status**

**Health score:** $($Data.HealthScore.Value)/100 ($($Data.HealthScore.Level))

$($Data.Summary.ExecutiveSummary)

---

## Metricas principales

| Metrica | Valor actual | Estado |
|---------|--------------|--------|
| Uptime | $($Data.System.UptimeHuman) | $uptimeStatus |
| CPU promedio | $($Data.CPU.AverageUsagePercent)% | $cpuStatus |
| CPU pico | $($Data.CPU.PeakUsagePercent)% | N/A |
| RAM usada | $($Data.Memory.RAMUsedGB) GB ($($Data.Memory.RAMUsedPercent)%) | $ramStatus |
| Commit | $($Data.Memory.CommitCurrentGB) GB / $($Data.Memory.CommitLimitGB) GB ($($Data.Memory.CommitPercent)%) | $commitStatus |
| Disco libre ($($Data.Disk.Drive)) | $($Data.Disk.FreeGB) GB ($($Data.Disk.FreePercent)%) | $diskStatus |
| Actividad de disco | $($Data.Disk.ActiveTimePercent)% | $diskActivityStatus |
| Errores recientes | $($Data.Events.TotalErrors) | $eventStatus |
| VSS 8193 | $($Data.Events.VSS8193) | $vssStatus |
| WSL corriendo | $wslRunningText | N/A |
| Docker corriendo | $dockerRunningText | N/A |

---

## Diferencias con baseline
"@

    if ($Comparison.Differences.Count -gt 0) {
        $content += "`n| Metrica | Valor | Nivel |`n|---------|-------|-------|`n"
        foreach ($diff in $Comparison.Differences) {
            $content += "| $($diff.Metric) | $($diff.Value) | $($diff.Level) |`n"
        }
    } else {
        $content += "`nNo hay diferencias significativas con el baseline o no existe baseline.`n"
    }

    $content += @"

---

## Recursos

### CPU y memoria

| Metrica | Valor |
|---------|-------|
| CPU promedio | $($Data.CPU.AverageUsagePercent)% |
| CPU pico | $($Data.CPU.PeakUsagePercent)% |
| Cola de CPU | $($Data.CPU.QueueLength) |
| RAM total | $($Data.Memory.RAMTotalGB) GB |
| RAM libre | $($Data.Memory.RAMFreeGB) GB |
| Pagefile usado | $($Data.Memory.PagefileUsedMB) MB |
| Pool no paginado | $($Data.Memory.PoolNonPagedGB) GB |

### Top procesos por memoria

| Proceso | Instancias | Private Memory (MB) | Working Set (MB) | CPU (s) |
|---------|------------|---------------------|------------------|---------|
"@
    $content += "`n"

    foreach ($proc in $Data.Processes.TopByPrivateMemory) {
        $content += "| $($proc.Name) | $($proc.Instances) | $($proc.PrivateMemoryMB) | $($proc.WorkingSetMB) | $($proc.CPUSec) |`n"
    }

    $content += @"

### Top procesos por CPU acumulada

| Proceso | PID | CPU (s) | Working Set (MB) | Private Memory (MB) |
|---------|-----|---------|------------------|---------------------|
"@
    $content += "`n"

    foreach ($proc in $Data.Processes.TopByCPU) {
        $content += "| $($proc.Name) | $($proc.Id) | $($proc.CPUSeconds) | $($proc.WorkingSetMB) | $($proc.PrivateMemoryMB) |`n"
    }

    $content += @"

### Procesos de interes

| Proceso | Instancias | Private Memory (MB) | Working Set (MB) | CPU (s) |
|---------|------------|---------------------|------------------|---------|
"@
    $content += "`n"

    if ($Data.Processes.SpecificProcesses.Count -gt 0) {
        foreach ($proc in $Data.Processes.SpecificProcesses) {
            $content += "| $($proc.Name) | $($proc.Instances) | $($proc.PrivateMemoryMB) | $($proc.WorkingSetMB) | $($proc.CPUSec) |`n"
        }
    } else {
        $content += "| No detectados | - | - | - | - |`n"
    }

    $content += @"

---

## Disco

| Metrica | Valor | Estado |
|---------|-------|--------|
| Unidad del sistema | $($Data.Disk.Drive) | N/A |
| Espacio libre | $($Data.Disk.FreeGB) GB ($($Data.Disk.FreePercent)%) | $diskStatus |
| Actividad total | $($Data.Disk.ActiveTimePercent)% | $diskActivityStatus |
| Cola de disco | $($Data.Disk.QueueLength) | N/A |
| Sistema de archivos | $($Data.Disk.FileSystem) | N/A |

### Volumenes detectados

| Unidad | Etiqueta | Libre (GB) | Total (GB) | Libre (%) | FileSystem |
|--------|----------|------------|------------|-----------|------------|
"@
    $content += "`n"

    foreach ($volume in $Data.Disk.Volumes) {
        $content += "| $($volume.Drive) | $($volume.Label) | $($volume.FreeGB) | $($volume.TotalGB) | $($volume.FreePercent) | $($volume.FileSystem) |`n"
    }

    $content += @"

---

## Eventos relevantes (72h)

| Fuente | Event ID | Cantidad | Ultimo evento | Mensaje resumido |
|--------|----------|----------|---------------|------------------|
"@
    $content += "`n"

    if ($Data.Events.Grouped.Count -gt 0) {
        foreach ($evt in $Data.Events.Grouped) {
            $content += "| $($evt.Source) | $($evt.EventID) | $($evt.Count) | $($evt.LastTime) | $($evt.Message) |`n"
        }
    } else {
        $content += "| No detectados | - | - | - | - |`n"
    }

    $content += @"

Indicadores rapidos:
- NDIS 10317: $ndisStatus ($($Data.Events.NDIS10317))
- Errores de disco: $diskErrorsStatus ($($Data.Events.DiskErrors))
- DCOM 10010: $($Data.Events.DCOM10010)
- VSS 8193: $vssStatus ($($Data.Events.VSS8193))

---

## WSL / Docker / Startup

- WSL instalado: $wslInstalledText
- WSL corriendo: $wslRunningText
- Distribuciones WSL: $wslDistroText
- Docker instalado: $dockerInstalledText
- Docker corriendo: $dockerRunningText

| Programa | Usuario | Ubicacion | Impacto | Comando |
|----------|---------|-----------|---------|---------|
"@
    $content += "`n"

    if ($Data.Startup.Count -gt 0) {
        foreach ($item in $Data.Startup) {
            $content += "| $($item.Name) | $($item.User) | $($item.Location) | $($item.Impact) | $($item.Command) |`n"
        }
    } else {
        $content += "| No detectados | - | - | - | - |`n"
    }

    $content += @"

---

## Recomendaciones
"@

    if ($Data.HealthScore.Findings.Count -gt 0) {
        $content += "`nHallazgos principales: $($Data.HealthScore.Findings -join ', ').`n"
    }

    $content += "`n1. Reiniciar el equipo si el uptime supera 7 dias.`n"
    if ($Data.CPU.AverageUsagePercent -ge 60) {
        $content += "2. Revisar procesos con mas CPU; la carga promedio actual es $($Data.CPU.AverageUsagePercent)%." + "`n"
    } else {
        $content += "2. Mantener controlados procesos en segundo plano y overlays innecesarios." + "`n"
    }
    if ($Data.Disk.FreePercent -lt 15) {
        $content += "3. Liberar espacio del disco del sistema hasta dejar al menos 15-20% libre." + "`n"
    } else {
        $content += "3. Mantener al menos 15-20% de espacio libre en el disco del sistema." + "`n"
    }
    if ($Data.Processes.SpecificProcesses.Count -gt 0) {
        $content += "4. Revisar Chrome, VS Code, Docker o WSL si no los estas usando; aparecen entre procesos de interes." + "`n"
    } else {
        $content += "4. Revisar programas de inicio con impacto alto y desactivar los que no necesites." + "`n"
    }
    if ($Data.Events.DiskErrors -gt 0) {
        $content += "5. Prioridad alta: validar disco con SMART y revisar integridad del sistema de archivos por errores detectados." + "`n"
    }
    if ($Data.Events.VSS8193 -gt 0) {
        $content += "6. Ejecutar 'vssadmin list writers' como administrador y verificar que todos los writers esten en estado Stable." + "`n"
    }

    $content += @"

---

## Informacion del reporte

- Fecha: $timestamp
- Script version: 2.0
- Ubicacion: $mdPath
- Health score: $($Data.HealthScore.Value)/100 ($($Data.HealthScore.Level))
"@

    try {
        $content | Out-File -FilePath $mdPath -Encoding utf8
        return $mdPath
    } catch {
        Write-Warning "Error guardando reporte: $_"
        return $null
    }
}

function Invoke-HealthCheck {
    param(
        [switch]$SaveBaseline,
        [switch]$NoPause
    )

    $scriptPath = $PSScriptRoot
    $reportsPath = Join-Path $scriptPath "reports"
    $baselinesPath = Join-Path $scriptPath "baselines"
    $baselinePath = Join-Path $baselinesPath "baseline-latest.json"

    foreach ($path in @($reportsPath, $baselinesPath, (Join-Path $scriptPath "config"), (Join-Path $scriptPath "logs"))) {
        if (-not (Test-Path $path)) {
            New-Item -ItemType Directory -Path $path -Force | Out-Null
        }
    }

    Write-Host "`n=== PC Health Check ===`n" -ForegroundColor Cyan
    Write-Host "Iniciando diagnostico...`n" -ForegroundColor Green

    $data = @{}

    Write-Host "Recolectando informacion del sistema..." -ForegroundColor Yellow
    $data.System = Get-SystemInfo

    Write-Host "Recolectando metricas de CPU..." -ForegroundColor Yellow
    $data.CPU = Get-CPUMetrics

    Write-Host "Recolectando metricas de memoria..." -ForegroundColor Yellow
    $data.Memory = Get-MemoryMetrics

    Write-Host "Analizando procesos..." -ForegroundColor Yellow
    $data.Processes = Get-TopProcesses

    Write-Host "Revisando servicios ASUS..." -ForegroundColor Yellow
    $data.Services = Get-ASUSServices

    Write-Host "Analizando disco..." -ForegroundColor Yellow
    $data.Disk = Get-DiskInfo

    Write-Host "Revisando eventos..." -ForegroundColor Yellow
    $data.Events = Get-RecentEvents

    Write-Host "Revisando WSL/Docker..." -ForegroundColor Yellow
    $data.WSLDocker = Get-WSLDockerInfo

    Write-Host "Analizando programas de inicio..." -ForegroundColor Yellow
    $data.Startup = Get-StartupInfo

    Write-Host "`nComparando con baseline..." -ForegroundColor Yellow
    $comparison = Compare-WithBaseline -CurrentMetrics $data -BaselinePath $baselinePath
    $data.Comparison = $comparison
    $data.HealthScore = Get-HealthScore -Data $data

    $summary = "Sistema Windows $($data.System.WindowsVersion), uptime $($data.System.UptimeHuman), CPU promedio $($data.CPU.AverageUsagePercent)% (fuente: $($data.CPU.Source)), RAM usada $($data.Memory.RAMUsedPercent)%, commit $($data.Memory.CommitPercent)%, disco activo $($data.Disk.ActiveTimePercent)%."
    if ($comparison.Status -eq "Critico") {
        $summary += " Estado general critico. Hay hallazgos que pueden afectar el rendimiento o la estabilidad."
    } elseif ($comparison.Status -eq "Advertencia") {
        $summary += " Estado general con advertencias. Conviene revisar recomendaciones."
    } else {
        $summary += " Estado general estable."
    }

    $data.Summary = @{
        ExecutiveSummary = $summary
    }

    Write-Host "`nGenerando reportes..." -ForegroundColor Yellow
    $reportPath = New-HealthCheckReport -ReportPath $reportsPath -Data $data -Comparison $comparison
    $jsonReportPath = Export-HealthCheckJson -ReportPath $reportsPath -Data $data

    if ($SaveBaseline) {
        Write-Host "`nGuardando baseline..." -ForegroundColor Yellow
        Save-Baseline -Data $data -Path $baselinePath
    }

    $finalStatusColor = switch ($comparison.Status) {
        "OK" { "Green" }
        "Advertencia" { "Yellow" }
        "Critico" { "Red" }
        default { "White" }
    }
    $statusEmoji = switch ($comparison.Status) {
        "OK" { "[OK]" }
        "Advertencia" { "[ADVERTENCIA]" }
        "Critico" { "[CRITICO]" }
        "Sin baseline" { "[SIN BASELINE]" }
        default { "[?]" }
    }

    Write-Host "`n=== Resumen ===`n" -ForegroundColor Cyan
    Write-Host "Estado: $statusEmoji $($comparison.Status)" -ForegroundColor $finalStatusColor
    Write-Host "Health score: $($data.HealthScore.Value)/100 ($($data.HealthScore.Level))" -ForegroundColor White
    Write-Host "CPU promedio: $($data.CPU.AverageUsagePercent)%" -ForegroundColor White
    Write-Host "RAM usada: $($data.Memory.RAMUsedPercent)%" -ForegroundColor White
    Write-Host "Commit: $($data.Memory.CommitPercent)%" -ForegroundColor White
    Write-Host "Actividad de disco: $($data.Disk.ActiveTimePercent)%" -ForegroundColor White
    Write-Host "Uptime: $($data.System.UptimeHuman)" -ForegroundColor White
    Write-Host "Errores relevantes: $($data.Events.TotalErrors)" -ForegroundColor White
    Write-Host "Reporte Markdown: $reportPath" -ForegroundColor Green
    Write-Host "Reporte JSON: $jsonReportPath`n" -ForegroundColor Green

    if (-not $NoPause) {
        Write-Host "Presione una tecla para salir..." -ForegroundColor Gray
        $null = $Host.UI.RawUI.ReadKey("NoEcho,IncludeKeyDown")
    }
}

$saveBaseline = $args -contains "-SaveBaseline"
$noPause = $args -contains "-NoPause"
$actionIndex = [Array]::IndexOf($args, "-Action")

if ($actionIndex -ge 0 -and $actionIndex + 1 -lt $args.Count) {
    Invoke-PerformanceAction -Action $args[$actionIndex + 1]
} else {
    Invoke-HealthCheck -SaveBaseline:$saveBaseline -NoPause:$noPause
}
