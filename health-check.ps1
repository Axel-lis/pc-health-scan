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
    param(
        [int]$SampleSeconds = 5   # 0 = snapshot rapido (compatibilidad); >0 = muestreo temporal
    )

    # --- Modo muestreo: Get-Counter a lo largo de N segundos ---
    if ($SampleSeconds -gt 0) {
        try {
            $start = Get-Date
            # Intentar el counter en ingles primero; caer al localizado si falla
            # (sistemas en espanol tienen "Procesador" / "% de tiempo de procesador").
            $counterPaths = @(
                '\Processor(_Total)\% Processor Time',
                '\Procesador(_Total)\% de tiempo de procesador'
            )
            $counter = $null
            foreach ($p in $counterPaths) {
                try {
                    $counter = Get-Counter $p -SampleInterval 1 -MaxSamples $SampleSeconds -ErrorAction Stop
                    if ($counter) { break }
                } catch {
                    $counter = $null
                }
            }
            if (-not $counter) { throw "Ningun counter de CPU disponible" }

            $cpuSamples = @($counter.CounterSamples | Select-Object -ExpandProperty CookedValue | Where-Object { $_ -ne $null -and $_ -ge 0 })
            if ($cpuSamples.Count -lt 3) { throw "Muestras insuficientes de Get-Counter" }

            # Queue length: probar ambos nombres
            $queueCounter = $null
            foreach ($qp in @('\System\Processor Queue Length', '\Sistema\Longitud de cola del procesador')) {
                $queueCounter = Get-Counter $qp -ErrorAction SilentlyContinue
                if ($queueCounter) { break }
            }
            $duration = [math]::Round(((Get-Date) - $start).TotalSeconds, 2)

            return @{
                AverageUsagePercent = [math]::Round((($cpuSamples | Measure-Object -Average).Average), 2)
                PeakUsagePercent = [math]::Round((($cpuSamples | Measure-Object -Maximum).Maximum), 2)
                QueueLength = if ($queueCounter) { [math]::Round($queueCounter.CounterSamples[0].CookedValue, 2) } else { 0 }
                SampleSeconds = $cpuSamples.Count
                DurationSeconds = $duration
                Source = "PerformanceCounter"
                MeasurementOk = $true
                CIMOnly = $false
            }
        } catch {
            Write-Warning "CPU sampling falló, cayendo a snapshot: $_"
            # cae al modo snapshot
        }
    }

    # --- Modo snapshot (preserva comportamiento original, sin promedio ni pico reales) ---
    try {
        $samples = @()

        # Intento primario: counter util (puede no existir en builds modernos)
        $utilityCounter = Get-Counter '\Processor Information(_Total)\% Processor Utility' -SampleInterval 1 -MaxSamples 5 -ErrorAction SilentlyContinue
        if ($utilityCounter) {
            $samples += $utilityCounter.CounterSamples | Select-Object -ExpandProperty CookedValue
        }

        # Fallback solido: % Processor Time (existe en todos los builds)
        if ($samples.Count -lt 3) {
            $cpuCounter = Get-Counter '\Processor(_Total)\% Processor Time' -SampleInterval 1 -MaxSamples 5 -ErrorAction SilentlyContinue
            if ($cpuCounter) {
                $samples += $cpuCounter.CounterSamples | Select-Object -ExpandProperty CookedValue
            }
        }

        $cpuSamples = @($samples | Where-Object { $_ -ne $null -and $_ -ge 0 })
        if ($cpuSamples.Count -lt 3) {
            throw "Muestras insuficientes de PerformanceCounter"
        }

        $queueCounter = Get-Counter '\System\Processor Queue Length' -ErrorAction SilentlyContinue

        return @{
            AverageUsagePercent = [math]::Round((($cpuSamples | Measure-Object -Average).Average), 2)
            PeakUsagePercent = [math]::Round((($cpuSamples | Measure-Object -Maximum).Maximum), 2)
            QueueLength = if ($queueCounter) { [math]::Round($queueCounter.CounterSamples[0].CookedValue, 2) } else { 0 }
            SampleSeconds = $cpuSamples.Count
            DurationSeconds = [math]::Round($cpuSamples.Count, 2)
            Source = "PerformanceCounter"
            MeasurementOk = $true
            CIMOnly = $false
        }
    } catch {
        # Fallback CIM — snapshot unico, sin promedio ni pico reales
        $cpuPerf = Get-CimInstance Win32_PerfFormattedData_PerfOS_Processor -ErrorAction SilentlyContinue |
            Where-Object Name -eq '_Total' |
            Select-Object -First 1
        $cpuLoad = Get-CimInstance Win32_Processor -ErrorAction SilentlyContinue | Select-Object -First 1

        $cpuAverage = $null
        if ($cpuPerf -and $null -ne $cpuPerf.PercentProcessorTime -and $cpuPerf.PercentProcessorTime -ge 0) {
            $cpuAverage = $cpuPerf.PercentProcessorTime
        } elseif ($cpuLoad -and $null -ne $cpuLoad.LoadPercentage -and $cpuLoad.LoadPercentage -ge 0) {
            $cpuAverage = $cpuLoad.LoadPercentage
        }

        if ($null -eq $cpuAverage) {
            Write-Warning "CPU no se pudo medir (PerformanceCounter y CIM fallaron)"
            return @{
                AverageUsagePercent = $null
                PeakUsagePercent = $null
                QueueLength = 0
                SampleSeconds = 0
                DurationSeconds = 0
                Source = "Unavailable"
                MeasurementOk = $false
                CIMOnly = $false
            }
        }

        return @{
            AverageUsagePercent = [math]::Round($cpuAverage, 2)
            PeakUsagePercent = $null   # CIM es snapshot, no hay pico real
            QueueLength = if ($cpuPerf -and $null -ne $cpuPerf.ProcessorQueueLength) { [math]::Round($cpuPerf.ProcessorQueueLength, 2) } else { 0 }
            SampleSeconds = 1
            DurationSeconds = 0
            Source = "CIM"
            MeasurementOk = $true    # valor real (no promedio), pero mejor que 0% falso
            CIMOnly = $true          # marca que es snapshot unico, sin serie temporal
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
        # Filtrar procesos kernel y pseudo-procesos con memoria negativa (vmmemWSL, MemCompression, System, Idle)
        $processes = Get-Process -ErrorAction Stop | Where-Object {
            $_.PrivateMemorySize -ge 0 -and
            $_.WorkingSet -ge 0 -and
            $_.ProcessName -notin @('vmmemWSL', 'vmmem', 'MemCompression', 'System', 'Idle')
        }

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
            Where-Object { $_.PrivateMemorySize -ge 0 -and $_.ProcessName -notin @('System', 'Idle') } |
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

# ponytail: Get-ASUSServices sin uso en renderer/score/.md, eliminado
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

function Get-DiskHealth {
    # Lee SMART y reliability counters por disco fisico.
    # Si smartctl esta disponible (binario portable), lo intenta primero para cada disco;
    # si smartctl falla para un disco, cae al path WMI/Get-StorageReliabilityCounter.
    # Metadata siempre desde Get-PhysicalDisk (no requiere admin).
    # Expone $Script:DiskHealthHint y $Script:DiskHealthSmartCtlAvailable para el renderer.
    param(
        [string]$SmartCtlPath = (Join-Path $PSScriptRoot "tools\smartmontools\bin\smartctl.exe")
    )

    $Script:DiskHealthHint = $null
    $Script:DiskHealthSmartCtlAvailable = $false

    # Detectar si smartctl existe y responde a -V (no requiere admin)
    if ($SmartCtlPath -and (Test-Path -LiteralPath $SmartCtlPath)) {
        try {
            $vOut = & $SmartCtlPath -V 2>$null
            if ($LASTEXITCODE -eq 0 -and ($vOut -join "`n") -match 'smartctl\s+\d+\.\d+') {
                $Script:DiskHealthSmartCtlAvailable = $true
            }
        } catch { $Script:DiskHealthSmartCtlAvailable = $false }
    }

    try {
        $disks = Get-PhysicalDisk -ErrorAction Stop
        if (-not $disks) { return @() }

        $results = foreach ($disk in $disks) {
            # --- Intentar smartctl primero (solo si esta disponible) ---
            $smartCtlData = $null
            $usedSmartCtl = $false
            if ($Script:DiskHealthSmartCtlAvailable) {
                $isNvme = ($null -ne $disk.MediaType) -and ([string]$disk.MediaType -match 'NVMe')
                $devName = if ($isNvme) { "/dev/nvme$($disk.DeviceId)" } else { "/dev/pd$($disk.DeviceId)" }
                try {
                    $jOut = & $SmartCtlPath -a -j $devName 2>$null
                } catch { $jOut = $null }
                if ($jOut) {
                    try {
                        $raw = ($jOut -join "`n").TrimStart([char]0xFEFF)
                        $smartCtlData = $raw | ConvertFrom-Json -ErrorAction Stop
                        $usedSmartCtl = $true
                    } catch { $smartCtlData = $null; $usedSmartCtl = $false }
                }
            }

            # --- Fallback WMI si smartctl no dio datos para este disco ---
            $counter = $null
            if (-not $usedSmartCtl) {
                try {
                    $counter = $disk | Get-StorageReliabilityCounter -ErrorAction Stop
                } catch {
                    $counter = $null
                    if ($_.FullyQualifiedErrorId -match 'MI RESULT 2') {
                        $Script:DiskHealthHint = 'Los contadores SMART requieren ejecutar el script como administrador. Sin permisos elevados solo se muestran datos basicos del disco (modelo, tipo, tamano, salud).'
                    }
                }
            }

            # --- Extraer campos segun fuente ---
            $temp = $null; $powerOn = $null; $wear = $null; $reallocated = $null
            $readUnc = $null; $writeUnc = $null; $predict = 'Desconocido'
            $unsafeShutdowns = $null; $mediaErrors = $null; $availableSpare = $null
            $powerCycles = $null

            if ($usedSmartCtl -and $smartCtlData) {
                $nvmeHealth = $smartCtlData.nvme_smart_health_information_log
                if ($nvmeHealth) {
                    # NVMe: campos en nvme_smart_health_information_log
                    $temp = [int]$nvmeHealth.temperature
                    $powerOn = [int64]$nvmeHealth.power_on_hours
                    $powerCycles = [int64]$nvmeHealth.power_cycles
                    $wear = [int]$nvmeHealth.percentage_used
                    $unsafeShutdowns = [int64]$nvmeHealth.unsafe_shutdowns
                    $mediaErrors = [int64]$nvmeHealth.media_and_data_integrity_errors
                    $availableSpare = [int]$nvmeHealth.available_spare
                    $critWarn = [int]$nvmeHealth.critical_warning
                    $predict = if ($critWarn -ne 0) { 'Si' } else { 'No' }
                    $reallocated = $null  # NVMe no expone reallocated sectors en este log
                } else {
                    # ATA: campos en temperature/power_on_time/ata_smart_attributes
                    $tempObj = $smartCtlData.temperature
                    if ($tempObj -and ($tempObj.PSObject.Properties.Match('current').Count -gt 0)) {
                        $temp = [int]$tempObj.current
                    }
                    $po = $smartCtlData.power_on_time
                    if ($po -and ($po.PSObject.Properties.Match('hours').Count -gt 0)) {
                        $powerOn = [int64]$po.hours
                    }
                    if ($smartCtlData.power_cycle_count) { $powerCycles = [int64]$smartCtlData.power_cycle_count }

                    $attrTable = $smartCtlData.ata_smart_attributes
                    if ($attrTable -and $attrTable.table) {
                        # ID 5 = Reallocated_Sector_Count
                        $row = $attrTable.table | Where-Object { $_.id -eq 5 } | Select-Object -First 1
                        if ($row -and $row.raw -and ($row.raw.PSObject.Properties.Match('value').Count -gt 0)) {
                            $reallocated = [int64]$row.raw.value
                        }
                        # ID 177 = Wear_Leveling_Count (algunos SSD reportan desgaste aqui)
                        $wearRow = $attrTable.table | Where-Object { $_.id -eq 177 } | Select-Object -First 1
                        if ($wearRow -and $wearRow.raw -and ($wearRow.raw.PSObject.Properties.Match('value').Count -gt 0)) {
                            $wear = 100 - [int]$wearRow.raw.value
                        }
                    }
                    $ss = $smartCtlData.smart_status
                    if ($ss) {
                        $predict = switch ([string]$ss.passed) {
                            'True' { 'No' }
                            'False' { 'Si' }
                            default { 'Desconocido' }
                        }
                    }
                }
            } else {
                # WMI fallback
                $temp = if ($counter -and $null -ne $counter.Temperature) { [math]::Round($counter.Temperature, 1) } else { $null }
                $powerOn = if ($counter -and $null -ne $counter.PowerOnHours) { [int64]$counter.PowerOnHours } else { $null }
                $wear = if ($counter -and $null -ne $counter.Wear) { [int]$counter.Wear } else { $null }
                $readUnc = if ($counter -and $null -ne $counter.ReadErrorsUncorrected) { [int64]$counter.ReadErrorsUncorrected } else { $null }
                $writeUnc = if ($counter -and $null -ne $counter.WriteErrorsUncorrected) { [int64]$counter.WriteErrorsUncorrected } else { $null }
                $predict = switch ([string]$disk.HealthStatus) {
                    'Healthy' { 'No' }
                    'Warning' { 'Posible' }
                    'Unhealthy' { 'Si' }
                    default { 'Desconocido' }
                }

                # Reallocated sectors: best-effort via WMI SMART (atributo ID 5)
                # NVMe normalmente no expone esta clase — degradar con N/A silenciosamente
                try {
                    $smartList = Get-CimInstance -Namespace root\wmi -ClassName MSStorageDriver_ATAPISmartData -ErrorAction SilentlyContinue
                    $smart = $smartList | Where-Object { $_.InstanceName -like "*$($disk.DeviceId)*" } | Select-Object -First 1
                    if (-not $smart) {
                        $smart = $smartList | Where-Object { $_.InstanceName -like "*$($disk.UniqueId)*" } | Select-Object -First 1
                    }
                    if ($smart -and $smart.VendorSpecific) {
                        $vs = $smart.VendorSpecific
                        if ($vs.Length -ge 362) {
                            for ($i = 0; $i -lt 30; $i++) {
                                $off = 2 + $i * 12
                                $id = [int]$vs[$off]
                                if ($id -eq 5) {
                                    $reallocated = ([uint32]$vs[$off + 5]) + ([uint32]$vs[$off + 6] * 256) + ([uint32]$vs[$off + 7] * 65536) + ([uint32]$vs[$off + 8] * 16777216)
                                    break
                                }
                            }
                        }
                    }
                } catch { $reallocated = $null }
            }

            [PSCustomObject]@{
                DeviceId = $disk.DeviceId
                Model = $disk.FriendlyName
                MediaType = if ($disk.MediaType) { [string]$disk.MediaType } else { 'Desconocido' }
                SizeGB = if ($disk.Size) { [math]::Round($disk.Size / 1GB, 2) } else { 0 }
                HealthStatus = [string]$disk.HealthStatus
                OperationalStatus = [string]$disk.OperationalStatus
                TemperatureC = $temp
                PowerOnHours = $powerOn
                WearPercent = $wear
                ReallocatedSectors = $reallocated
                PredictFailure = $predict
                ReadErrorsUncorrected = $readUnc
                WriteErrorsUncorrected = $writeUnc
                # smartctl-only fields (additive; null cuando no se uso smartctl o no aplica)
                SmartCtlUsed = $usedSmartCtl
                UnsafeShutdowns = $unsafeShutdowns
                AvailableSparePercent = $availableSpare
                MediaErrors = $mediaErrors
                PowerCycles = $powerCycles
            }
        }
        return @($results)
    } catch {
        Write-Warning "Error obteniendo salud SMART: $_"
        return @()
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

        # BitLocker critico: 24641 (recovery fallo), 24592/24593/24640 (estado/volumen)
        $bitLockerEvents = @($events | Where-Object {
            ($_.ProviderName -like '*BitLocker*' -or $_.ProviderName -like '*Bitlocker*') -and
            ($_.Id -in @(24641, 24592, 24593, 24640))
        })
        $bitLockerCritical = $bitLockerEvents.Count

        return @{
            TotalErrors = $events.Count
            Grouped = @($grouped)
            NDIS10317 = @($events | Where-Object { $_.ProviderName -like '*NDIS*' -and $_.Id -eq 10317 }).Count
            DiskErrors = @($events | Where-Object { $_.ProviderName -like '*Disk*' -or $_.ProviderName -like '*Ntfs*' -or $_.ProviderName -like '*storahci*' }).Count
            DCOM10010 = $dcom10010
            VSS8193 = $vss8193
            VSS8193LastMessage = $vss8193LastMessage
            BitLockerCritical = $bitLockerCritical
            BitLockerLastMessage = if ($bitLockerCritical -gt 0) { [string]$bitLockerEvents[0].Message } else { "" }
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
            BitLockerCritical = 0
            BitLockerLastMessage = ""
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

function Get-ReportTrend {
    param(
        [string]$ReportsPath,
        [hashtable]$CurrentData,   # datos del run actual (la "medicion mas reciente")
        [int]$Days = 7             # cantidad maxima de reportes a leer (incluye el actual)
    )

    $result = @{
        ReportCount = 0
        DaysRequested = $Days
        Rows = @()
    }

    try {
        # El nombre de archivo es health-check-yyyy-MM-dd-HH-mm-ss.json
        # Ordenar lexicograficamente == ordenar cronologicamente
        # ponytail: N incluye current, por eso se leen N-1 archivos previos
        $files = Get-ChildItem -Path $ReportsPath -Filter 'health-check-*.json' -File -ErrorAction SilentlyContinue |
            Sort-Object Name -Descending |
            Select-Object -First ([Math]::Max(0, $Days - 1))

        # Construir la fila del run actual
        # UnsafeShutdowns: primer disco del array DiskHealth, $null si falta o es null
        $currentUnsafe = $null
        if ($CurrentData -and $CurrentData.DiskHealth) {
            $dh0 = @($CurrentData.DiskHealth) | Select-Object -First 1
            if ($dh0 -and $null -ne $dh0.UnsafeShutdowns) { $currentUnsafe = [int]$dh0.UnsafeShutdowns }
        }

        $currentRow = $null
        if ($CurrentData -and $CurrentData.System -and $CurrentData.HealthScore) {
            $currentRow = @{
                Timestamp = $CurrentData.System.Timestamp
                Source = 'current'
                HealthScore = [int]$CurrentData.HealthScore.Value
                RAMUsedPercent = [double]$CurrentData.Memory.RAMUsedPercent
                CommitPercent = [double]$CurrentData.Memory.CommitPercent
                DiskFreePercent = [double]$CurrentData.Disk.FreePercent
                TotalErrors = [int]$CurrentData.Events.TotalErrors
                UnsafeShutdowns = $currentUnsafe
            }
        }

        # Construir filas de reportes previos desde disco
        $priorRows = foreach ($file in $files) {
            try {
                $raw = Get-Content -Raw -Path $file.FullName | ConvertFrom-Json -ErrorAction Stop
                if (-not $raw.System -or -not $raw.HealthScore -or -not $raw.Memory -or -not $raw.Disk -or -not $raw.Events) {
                    continue
                }
                # UnsafeShutdowns: primer disco, $null si el campo falta o es null (back-compat con JSONs viejos)
                $priorUnsafe = $null
                if ($raw.DiskHealth) {
                    $dh0 = @($raw.DiskHealth) | Select-Object -First 1
                    if ($dh0 -and $null -ne $dh0.UnsafeShutdowns) { $priorUnsafe = [int]$dh0.UnsafeShutdowns }
                }
                [PSCustomObject]@{
                    Timestamp = [string]$raw.System.Timestamp
                    Source = 'file'
                    HealthScore = [int]$raw.HealthScore.Value
                    RAMUsedPercent = [double]$raw.Memory.RAMUsedPercent
                    CommitPercent = [double]$raw.Memory.CommitPercent
                    DiskFreePercent = [double]$raw.Disk.FreePercent
                    TotalErrors = [int]$raw.Events.TotalErrors
                    UnsafeShutdowns = $priorUnsafe
                }
            } catch {
                continue
            }
        }

        $allRows = @($priorRows)
        if ($currentRow) { $allRows = @($currentRow) + $allRows }
        $result.ReportCount = $allRows.Count

        # Calcular delta = current - prior para cada fila previa
        if ($currentRow -and $allRows.Count -ge 2) {
            $result.Rows = foreach ($row in $allRows) {
                if ($row.Source -eq 'current') {
                    [PSCustomObject]@{
                        Timestamp = $row.Timestamp
                        Source = 'current'
                        HealthScore = $row.HealthScore
                        HealthScoreDelta = 0
                        RAMUsedPercent = $row.RAMUsedPercent
                        RAMUsedPercentDelta = 0
                        CommitPercent = $row.CommitPercent
                        CommitPercentDelta = 0
                        DiskFreePercent = $row.DiskFreePercent
                        DiskFreePercentDelta = 0
                        TotalErrors = $row.TotalErrors
                        TotalErrorsDelta = 0
                        UnsafeShutdowns = $row.UnsafeShutdowns
                        UnsafeShutdownsDelta = 0
                    }
                } else {
                    # UnsafeShutdownsDelta: 0 si current o prior es null, sino current - prior
                    $usDelta = 0
                    if ($null -ne $currentRow.UnsafeShutdowns -and $null -ne $row.UnsafeShutdowns) {
                        $usDelta = [int]($currentRow.UnsafeShutdowns - $row.UnsafeShutdowns)
                    }
                    [PSCustomObject]@{
                        Timestamp = $row.Timestamp
                        Source = 'file'
                        HealthScore = $row.HealthScore
                        HealthScoreDelta = [int]($currentRow.HealthScore - $row.HealthScore)
                        RAMUsedPercent = $row.RAMUsedPercent
                        RAMUsedPercentDelta = [double][math]::Round(($currentRow.RAMUsedPercent - $row.RAMUsedPercent), 2)
                        CommitPercent = $row.CommitPercent
                        CommitPercentDelta = [double][math]::Round(($currentRow.CommitPercent - $row.CommitPercent), 2)
                        DiskFreePercent = $row.DiskFreePercent
                        DiskFreePercentDelta = [double][math]::Round(($currentRow.DiskFreePercent - $row.DiskFreePercent), 2)
                        TotalErrors = $row.TotalErrors
                        TotalErrorsDelta = [int]($currentRow.TotalErrors - $row.TotalErrors)
                        UnsafeShutdowns = $row.UnsafeShutdowns
                        UnsafeShutdownsDelta = $usDelta
                    }
                }
            }
        } else {
            # Solo 1 (o 0) reporte: no hay con que comparar
            $result.Rows = foreach ($row in $allRows) {
                [PSCustomObject]@{
                    Timestamp = $row.Timestamp
                    Source = $row.Source
                    HealthScore = $row.HealthScore
                    HealthScoreDelta = 0
                    RAMUsedPercent = $row.RAMUsedPercent
                    RAMUsedPercentDelta = 0
                    CommitPercent = $row.CommitPercent
                    CommitPercentDelta = 0
                    DiskFreePercent = $row.DiskFreePercent
                    DiskFreePercentDelta = 0
                    TotalErrors = $row.TotalErrors
                    TotalErrorsDelta = 0
                    UnsafeShutdowns = $row.UnsafeShutdowns
                    UnsafeShutdownsDelta = 0
                }
            }
        }

        return $result
    } catch {
        Write-Warning "Error calculando tendencia: $_"
        return @{
            ReportCount = 0
            DaysRequested = $Days
            Rows = @()
        }
    }
}

function Compare-WithBaseline {
    param(
        [hashtable]$CurrentMetrics,
        [string]$BaselinePath,
        [hashtable]$BaselineData
    )

    if (-not $BaselineData -and -not (Test-Path $BaselinePath)) {
        return @{
            Status = "Sin baseline"
            Differences = @()
            BaselineAge = $null
        }
    }

    if (-not $BaselineData) {
        try {
            $raw = Get-Content -Raw -Path $BaselinePath | ConvertFrom-Json
            # PowerShell 5.1 no soporta ConvertFrom-Json -AsHashtable, convertir manualmente
            $BaselineData = @{
                Timestamp = $raw.Timestamp
                System = @{
                    UptimeDays = $raw.System.UptimeDays
                    CpuAverage = $raw.System.CpuAverage
                }
                Memory = @{
                    RAMUsedPercent = $raw.Memory.RAMUsedPercent
                    CommitPercent = $raw.Memory.CommitPercent
                    PoolNonPagedGB = $raw.Memory.PoolNonPagedGB
                    PagefileUsedGB = $raw.Memory.PagefileUsedGB
                }
                Disk = @{
                    FreePercent = $raw.Disk.FreePercent
                    ActiveTimePercent = $raw.Disk.ActiveTimePercent
                }
                Events = @{
                    NDIS10317 = $raw.Events.NDIS10317
                    DiskErrors = $raw.Events.DiskErrors
                    VSS8193 = $raw.Events.VSS8193
                }
            }
        } catch {
            return @{
                Status = "Sin baseline"
                Differences = @()
                BaselineAge = $null
            }
        }
    }

    $baselineAge = $null
    if ($BaselineData.Timestamp) {
        try {
            $baselineTs = [datetime]$BaselineData.Timestamp
            $baselineAge = [math]::Round(((Get-Date) - $baselineTs).TotalHours, 1)
        } catch {}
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
            BaselineAge = $baselineAge
        }
    } catch {
        Write-Warning "Error comparando con baseline: $_"
        return @{
            Status = "Error de comparacion"
            Differences = @()
            BaselineAge = $null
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
    $baselineConfidence = ($Data.Comparison.Status -ne "Sin baseline")
    if (-not $baselineConfidence) {
        $findings += "Score sin baseline de referencia (confianza baja)"
    }

    if ($Data.Memory.RAMUsedPercent -ge 90) { $score -= 25; $findings += "RAM muy alta" }
    elseif ($Data.Memory.RAMUsedPercent -ge 80) { $score -= 12; $findings += "RAM alta" }

    if ($Data.Memory.CommitPercent -ge 90) { $score -= 20; $findings += "Commit alto" }
    elseif ($Data.Memory.CommitPercent -ge 80) { $score -= 10; $findings += "Commit elevado" }

    # Pool no paginado: 1-2 GB esperable con 64 GB RAM. >2 GB = driver leak probable.
    if ($Data.Memory.PoolNonPagedGB -ge 4) { $score -= 15; $findings += "Pool no paginado muy alto (posible leak de driver)" }
    elseif ($Data.Memory.PoolNonPagedGB -ge 2.5) { $score -= 8; $findings += "Pool no paginado elevado" }

    if ($null -ne $Data.CPU.AverageUsagePercent -and $Data.CPU.AverageUsagePercent -ge 85) { $score -= 15; $findings += "CPU sostenida alta" }
    elseif ($null -ne $Data.CPU.AverageUsagePercent -and $Data.CPU.AverageUsagePercent -ge 60) { $score -= 8; $findings += "CPU moderadamente alta" }

    # Si la CPU no se midio, no penalizar pero avisar
    if ($Data.CPU.MeasurementOk -eq $false) {
        $findings += "CPU no medida (PerformanceCounter y CIM fallaron)"
    }

    if ($Data.Disk.FreePercent -lt 8) { $score -= 20; $findings += "Disco del sistema casi lleno" }
    elseif ($Data.Disk.FreePercent -lt 15) { $score -= 10; $findings += "Poco espacio libre en disco" }

    if ($Data.Disk.ActiveTimePercent -ge 90) { $score -= 12; $findings += "Disco muy ocupado" }
    elseif ($Data.Disk.ActiveTimePercent -ge 70) { $score -= 6; $findings += "Disco con actividad alta" }

    if ($Data.System.UptimeDays -ge 10) { $score -= 8; $findings += "Uptime prolongado" }
    elseif ($Data.System.UptimeDays -ge 7) { $score -= 4; $findings += "Conviene reiniciar" }

    if ($Data.Events.DiskErrors -gt 0) { $score -= 25; $findings += "Errores de disco en eventos" }
    if ($Data.Events.VSS8193 -gt 0) { $score -= 5; $findings += "VSS 8193 requiere revision" }
    if ($Data.Events.BitLockerCritical -gt 0) {
        $score -= 15
        $findings += "BitLocker reporta eventos criticos (revisar TPM/Sleep)"
    }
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
        [string]$Action,
        [switch]$WhatIf,
        [switch]$Force
    )

    switch ($Action) {
        'CleanTemp' {
            $targets = @(
                $env:TEMP,
                (Join-Path $env:LOCALAPPDATA 'Temp')
            ) | Select-Object -Unique

            # ponytail: recolectar primero para WhatIf/confirmacion sin borrar
            $files = foreach ($target in $targets) {
                if (-not $target -or -not (Test-Path $target)) { continue }
                Get-ChildItem -LiteralPath $target -Force -File -Recurse -ErrorAction SilentlyContinue
            }
            $files = @($files)
            $totalMB = [math]::Round((($files | Measure-Object Length -Sum).Sum / 1MB), 2)

            if ($WhatIf) {
                Write-Host "`nModo simulacion: se eliminarian $($files.Count) archivos ($totalMB MB). No se borro nada." -ForegroundColor Yellow
                $files | Select-Object -First 10 | ForEach-Object { Write-Host "  $($_.FullName)" -ForegroundColor White }
                if ($files.Count -gt 10) { Write-Host "  ... y $($files.Count - 10) mas" -ForegroundColor White }
                return
            }

            Write-Host "`nSe eliminaran $($files.Count) archivos ($totalMB MB) de temporales." -ForegroundColor Yellow
            if ($Force) {
                Write-Host "Modo -Force: sin confirmacion." -ForegroundColor Yellow
            } else {
                # ponytail: sin consola interactiva no colgar, salir con aviso
                if (-not [Environment]::UserInteractive) { Write-Host "Sin consola interactiva: use -Force para limpiar sin confirmacion. No se borro nada.`n" -ForegroundColor Yellow; return }
                $confirm = Read-Host "Confirmar limpieza (S/N)"
                if ($confirm -notin @('S', 's', 'Y', 'y', 'Si', 'SI', 'si')) { Write-Host "Limpieza cancelada.`n" -ForegroundColor Yellow; return }
            }

            $deletedFiles = 0
            $freedBytes = 0
            foreach ($f in $files) {
                try {
                    Remove-Item -LiteralPath $f.FullName -Force -ErrorAction Stop
                    $deletedFiles++
                    $freedBytes += $f.Length
                } catch {
                }
            }

            Write-Host "`nLimpieza de temporales finalizada." -ForegroundColor Green
            Write-Host "Archivos eliminados: $deletedFiles" -ForegroundColor White
            Write-Host "Espacio recuperado: $([math]::Round($freedBytes / 1MB, 2)) MB`n" -ForegroundColor White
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

            # ponytail: orden graceful; wsl --shutdown solo si sigue vivo, -Force ultimo recurso
            if (Get-Command docker -ErrorAction SilentlyContinue) {
                try {
                    $ids = docker ps --format "{{.ID}}" 2>$null
                    foreach ($id in @($ids)) {
                        if ($id) { try { docker stop -t 10 $id 2>$null | Out-Null } catch {} }
                    }
                } catch { Write-Host "Docker no responde: se continua con el cierre gradual." -ForegroundColor Yellow }
            }
            $dockerProcesses | ForEach-Object { try { $_.CloseMainWindow() | Out-Null } catch {} }
            Start-Sleep -Seconds 3
            $still = Get-Process -ErrorAction SilentlyContinue | Where-Object {
                $_.ProcessName -match 'Docker|com\.docker|Docker Desktop'
            }
            if (-not $still) {
                Write-Host "`nDocker Desktop detenido correctamente.`n" -ForegroundColor Green
                return
            }
            if (Get-Command wsl -ErrorAction SilentlyContinue) {
                try { wsl --shutdown 2>$null } catch {}
                Start-Sleep -Seconds 2
                $still = Get-Process -ErrorAction SilentlyContinue | Where-Object {
                    $_.ProcessName -match 'Docker|com\.docker|Docker Desktop'
                }
                if (-not $still) {
                    Write-Host "`nDocker Desktop detenido correctamente.`n" -ForegroundColor Green
                    return
                }
            }
            if (-not $Force) {
                Write-Host "`nDocker Desktop sigue en ejecucion. Reintente con -Force para forzar el cierre.`n" -ForegroundColor Yellow
                return
            }
            Write-Host "`nForzando cierre de Docker Desktop (-Force)...`n" -ForegroundColor Yellow
            $still | Stop-Process -Force -ErrorAction SilentlyContinue
            Write-Host "Docker Desktop y procesos asociados detenidos.`n" -ForegroundColor Green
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
        "Baseline inicial" { "[INICIAL]" }
        default { "[DESCONOCIDO]" }
    }

    $uptimeStatus = Get-MetricStatus -Value $Data.System.UptimeDays -Warning 7 -Critical 10
    # CPU: si no se midio, mostrar NO MEDIDO en lugar de OK falso
    $cpuStatus = if ($Data.CPU.MeasurementOk -eq $false) {
        "[NO MEDIDO]"
    } elseif ($null -eq $Data.CPU.AverageUsagePercent) {
        "[NO MEDIDO]"
    } else {
        Get-MetricStatus -Value $Data.CPU.AverageUsagePercent -Warning 60 -Critical 85
    }
    $cpuPeakDisplay = if ($null -eq $Data.CPU.PeakUsagePercent) { "N/A" } else { "$($Data.CPU.PeakUsagePercent)%" }
    $cpuSampleNote = if ($Data.CPU.CIMOnly -eq $true) { " (snapshot, sin promedio)" } else { "" }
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
    $bitLockerStatus = if ($Data.Events.BitLockerCritical -gt 0) { "[CRITICO]" } else { "[OK]" }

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
    | CPU promedio | $(if ($null -eq $Data.CPU.AverageUsagePercent) { "[NO MEDIDO]" } else { "$($Data.CPU.AverageUsagePercent)%" })$cpuSampleNote | $cpuStatus |
    | CPU pico | $cpuPeakDisplay | N/A |
    | RAM usada | $($Data.Memory.RAMUsedGB) GB ($($Data.Memory.RAMUsedPercent)%) | $ramStatus |
| Commit | $($Data.Memory.CommitCurrentGB) GB / $($Data.Memory.CommitLimitGB) GB ($($Data.Memory.CommitPercent)%) | $commitStatus |
| Disco libre ($($Data.Disk.Drive)) | $($Data.Disk.FreeGB) GB ($($Data.Disk.FreePercent)%) | $diskStatus |
| Actividad de disco | $($Data.Disk.ActiveTimePercent)% | $diskActivityStatus |
| Errores recientes | $($Data.Events.TotalErrors) | $eventStatus |
    | VSS 8193 | $($Data.Events.VSS8193) | $vssStatus |
    | BitLocker critico | $($Data.Events.BitLockerCritical) | $bitLockerStatus |
    | WSL corriendo | $wslRunningText | N/A |
| Docker corriendo | $dockerRunningText | N/A |
"@

    # ponytail: sin diferencias no se imprime la seccion
    if ($Comparison.Differences.Count -gt 0) {
        $content += "`n---`n`n## Diferencias con baseline`n`n| Metrica | Valor | Nivel |`n|---------|-------|-------|`n"
        foreach ($diff in $Comparison.Differences) {
            $content += "| $($diff.Metric) | $($diff.Value) | $($diff.Level) |`n"
        }
    }

    $content += @"

---

## Recursos

### CPU y memoria

| Metrica | Valor |
    |---------|-------|
    | CPU promedio | $(if ($null -eq $Data.CPU.AverageUsagePercent) { "[NO MEDIDO] (fuente: $($Data.CPU.Source))" } else { "$($Data.CPU.AverageUsagePercent)% (fuente: $($Data.CPU.Source))$cpuSampleNote" }) |
    | CPU pico | $cpuPeakDisplay |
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

    # Detectar si smartctl aporto datos en al menos un disco
    # ponytail: .md resumido a 5 columnas; recoleccion intacta
    $content += "`n### Salud SMART`n`n| Modelo | Salud | Temp (C) | Desgaste (%) | Falla predicha |`n|--------|-------|----------|--------------|----------------|`n"
    $content += "`n"

    if ($Data.DiskHealth) {
        $diskHealthList = @($Data.DiskHealth)
        if ($diskHealthList.Count -gt 0) {
            foreach ($d in $diskHealthList) {
                $tempStr = if ($null -eq $d.TemperatureC) { 'N/A' } else { "$($d.TemperatureC)" }
                $wearStr = if ($null -eq $d.WearPercent) { 'N/A' } else { "$($d.WearPercent)" }
                $predictStr = if ([string]::IsNullOrEmpty($d.PredictFailure)) { 'N/A' } else { [string]$d.PredictFailure }
                $content += "| $($d.Model) | $($d.HealthStatus) | $tempStr | $wearStr | $predictStr |`n"
            }
    } else {
        $content += "| No detectados | - | - | - | - |`n"
    }
    if (-not [string]::IsNullOrEmpty($Data.DiskHealthHint)) {
        $content += "`n> **Nota:** $($Data.DiskHealthHint)`n"
    }
    } else {
        $content += "| No detectados | - | - | - | - |`n"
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
- BitLocker critico: $bitLockerStatus ($($Data.Events.BitLockerCritical))$(if ($Data.Events.BitLockerCritical -gt 0) { " - revisar TPM/Sleep" } else { "" })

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

## Tendencia (ultimos $($Data.Trend.ReportCount) reportes)

"@

    if ($Data.Trend.ReportCount -lt 2) {
        $content += "> Necesita al menos 2 reportes para calcular tendencia. Hoy: $($Data.Trend.ReportCount).`n"
    } else {
        $content += @"
| Fecha | Health Score | RAM usada (%) | Commit (%) | Disco libre (%) | Errores relevantes | UnsafeShutdowns |
|-------|--------------|---------------|------------|-----------------|---------------------|------------------|
"@
        $content += "`n"
        # current es siempre Rows[0] (Get-ReportTrend lo prepende)
        $currentUnsafeForDelta = @($Data.Trend.Rows)[0].UnsafeShutdowns
        foreach ($row in $Data.Trend.Rows) {
            $tag = if ($row.Source -eq 'current') { ' (actual)' } else { '' }
            $hsDelta = if ($row.Source -eq 'current') { '0' } else { if ($row.HealthScoreDelta -gt 0) { "+$($row.HealthScoreDelta)" } else { "$($row.HealthScoreDelta)" } }
            $ramDelta = if ($row.Source -eq 'current') { '0' } else { if ($row.RAMUsedPercentDelta -gt 0) { "+$($row.RAMUsedPercentDelta)" } else { "$($row.RAMUsedPercentDelta)" } }
            $cmDelta = if ($row.Source -eq 'current') { '0' } else { if ($row.CommitPercentDelta -gt 0) { "+$($row.CommitPercentDelta)" } else { "$($row.CommitPercentDelta)" } }
            $dfDelta = if ($row.Source -eq 'current') { '0' } else { if ($row.DiskFreePercentDelta -gt 0) { "+$($row.DiskFreePercentDelta)" } else { "$($row.DiskFreePercentDelta)" } }
            $teDelta = if ($row.Source -eq 'current') { '0' } else { if ($row.TotalErrorsDelta -gt 0) { "+$($row.TotalErrorsDelta)" } else { "$($row.TotalErrorsDelta)" } }
            $usStr = if ($null -eq $row.UnsafeShutdowns) { 'N/A' } else { "$($row.UnsafeShutdowns)" }
            # Delta: para current siempre '0'; para prior, N/A si current o prior es null (no hay delta computable)
            $usDelta = if ($row.Source -eq 'current') { '0' } else { if ($null -eq $currentUnsafeForDelta -or $null -eq $row.UnsafeShutdowns) { 'N/A' } else { if ($row.UnsafeShutdownsDelta -gt 0) { "+$($row.UnsafeShutdownsDelta)" } else { "$($row.UnsafeShutdownsDelta)" } } }
            $content += "| $($row.Timestamp)$tag | $($row.HealthScore) ($hsDelta) | $($row.RAMUsedPercent) ($ramDelta) | $($row.CommitPercent) ($cmDelta) | $($row.DiskFreePercent) ($dfDelta) | $($row.TotalErrors) ($teDelta) | $usStr ($usDelta) |`n"
        }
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
        [switch]$NoPause,
        [int]$CPUSampleSeconds = 5,
        [int]$TrendDays = 7,
        [string]$SmartCtlPath = ""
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
    $data.CPU = Get-CPUMetrics -SampleSeconds $CPUSampleSeconds

    Write-Host "Recolectando metricas de memoria..." -ForegroundColor Yellow
    $data.Memory = Get-MemoryMetrics

    Write-Host "Analizando procesos..." -ForegroundColor Yellow
    $data.Processes = Get-TopProcesses

    Write-Host "Analizando disco..." -ForegroundColor Yellow
    $data.Disk = Get-DiskInfo

    Write-Host "Leyendo salud SMART..." -ForegroundColor Yellow
    # Determinar ruta de smartctl: param si viene, sino default portable junto al script
    $smartCtlResolved = if (-not [string]::IsNullOrEmpty($SmartCtlPath)) { $SmartCtlPath } else { (Join-Path $scriptPath "tools\smartmontools\bin\smartctl.exe") }
    $data.DiskHealth = Get-DiskHealth -SmartCtlPath $smartCtlResolved
    $data.DiskHealthHint = $Script:DiskHealthHint

    Write-Host "Revisando eventos..." -ForegroundColor Yellow
    $data.Events = Get-RecentEvents

    Write-Host "Revisando WSL/Docker..." -ForegroundColor Yellow
    $data.WSLDocker = Get-WSLDockerInfo

    Write-Host "Analizando programas de inicio..." -ForegroundColor Yellow
    $data.Startup = Get-StartupInfo

    Write-Host "`nComparando con baseline..." -ForegroundColor Yellow
    # Si vamos a guardar baseline nuevo, primero comparamos contra el viejo (si existe)
    # para que el usuario vea diferencias reales y no contra el snapshot recien guardado.
    $existingBaselineData = $null
    if ($SaveBaseline -and (Test-Path $baselinePath)) {
        try {
            $rawExisting = Get-Content -Raw -Path $baselinePath | ConvertFrom-Json
            # PowerShell 5.1 no soporta -AsHashtable, convertir manualmente
            $existingBaselineData = @{
                Timestamp = $rawExisting.Timestamp
                System = @{
                    UptimeDays = $rawExisting.System.UptimeDays
                    CpuAverage = $rawExisting.System.CpuAverage
                }
                Memory = @{
                    RAMUsedPercent = $rawExisting.Memory.RAMUsedPercent
                    CommitPercent = $rawExisting.Memory.CommitPercent
                    PoolNonPagedGB = $rawExisting.Memory.PoolNonPagedGB
                    PagefileUsedGB = $rawExisting.Memory.PagefileUsedGB
                }
                Disk = @{
                    FreePercent = $rawExisting.Disk.FreePercent
                    ActiveTimePercent = $rawExisting.Disk.ActiveTimePercent
                }
                Events = @{
                    NDIS10317 = $rawExisting.Events.NDIS10317
                    DiskErrors = $rawExisting.Events.DiskErrors
                    VSS8193 = $rawExisting.Events.VSS8193
                }
            }
        } catch {
            $existingBaselineData = $null
        }
    }

    $comparison = Compare-WithBaseline -CurrentMetrics $data -BaselinePath $baselinePath -BaselineData $existingBaselineData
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

    Write-Host "Calculando tendencia de reportes..." -ForegroundColor Yellow
    $data.Trend = Get-ReportTrend -ReportsPath $reportsPath -CurrentData $data -Days $TrendDays

    if ($SaveBaseline) {
        Write-Host "`nGuardando baseline..." -ForegroundColor Yellow
        Save-Baseline -Data $data -Path $baselinePath
        # Si no habia baseline previo, el reporte no debe decir "Sin baseline" como si fuera un problema
        if ($comparison.Status -eq "Sin baseline") {
            $comparison = @{
                Status = "Baseline inicial"
                Differences = @()
                BaselineAge = 0
            }
            $data.Comparison = $comparison
            Write-Host "Este es tu primer baseline. Los proximos runs mostraran diferencias." -ForegroundColor Cyan
        }
    }

    Write-Host "`nGenerando reportes..." -ForegroundColor Yellow
    $reportPath = New-HealthCheckReport -ReportPath $reportsPath -Data $data -Comparison $comparison
    $jsonReportPath = Export-HealthCheckJson -ReportPath $reportsPath -Data $data
    # ponytail: rotacion simple, solo health-check-* .md/.json, conserva 30 mas nuevos
    Get-ChildItem -Path $reportsPath -Filter 'health-check-*' -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in '.md', '.json' } | Sort-Object Name -Descending | Select-Object -Skip 30 | Remove-Item -Force -ErrorAction SilentlyContinue

    # ponytail: veredicto unico desde HealthScore; Comparison queda como dato interno (.md/score).
    $verdict = switch ($data.HealthScore.Level) {
        "Bueno" { @{ Text = "OK"; Color = "Green" } }
        "Atencion" { @{ Text = "ATENCION"; Color = "Yellow" } }
        default { @{ Text = "CRITICO"; Color = "Red" } }
    }
    $baselineText = if ($null -eq $comparison.BaselineAge) { "sin baseline" } else { "hace $([math]::Round($comparison.BaselineAge / 24, 1)) dias" }

    Write-Host "`n=== Resumen ===`n" -ForegroundColor Cyan
    Write-Host "Estado: $($verdict.Text)" -ForegroundColor $verdict.Color
    Write-Host "Health score: $($data.HealthScore.Value)/100 ($($data.HealthScore.Level))" -ForegroundColor White
    Write-Host "Baseline: $baselineText | Fecha: $($data.System.Timestamp)" -ForegroundColor White
    Write-Host "`nAcciones principales:" -ForegroundColor Cyan
    $topFindings = @($data.HealthScore.Findings) | Select-Object -First 3
    if ($topFindings.Count -eq 0) {
        Write-Host "Sin hallazgos criticos." -ForegroundColor White
    } else {
        for ($i = 0; $i -lt $topFindings.Count; $i++) { Write-Host "$($i + 1). $($topFindings[$i])" -ForegroundColor White }
    }
    $cpuText = if ($null -eq $data.CPU.AverageUsagePercent) { "NO MEDIDO" } else { "$($data.CPU.AverageUsagePercent)%" }
    @(
        [PSCustomObject]@{ Metrica = "RAM usada"; Valor = "$($data.Memory.RAMUsedPercent)%" }
        [PSCustomObject]@{ Metrica = "Commit"; Valor = "$($data.Memory.CommitPercent)%" }
        [PSCustomObject]@{ Metrica = "CPU promedio"; Valor = $cpuText }
        [PSCustomObject]@{ Metrica = "Disco libre"; Valor = "$($data.Disk.FreePercent)%" }
        [PSCustomObject]@{ Metrica = "Errores 72h"; Valor = "$($data.Events.TotalErrors)" }
    ) | Format-Table -AutoSize
    # ponytail: sparkline ASCII con Rows ya calculados, 1 linea
    $chrono = @($data.Trend.Rows | Select-Object -ExpandProperty HealthScore)
    if ($chrono.Count -gt 0) {
        [array]::Reverse($chrono)
        $blocks = @(' ', '.', ':', '-', '=', '+', '*', '#')
        $tMin = ($chrono | Measure-Object -Minimum).Minimum; $tMax = ($chrono | Measure-Object -Maximum).Maximum
        $spark = foreach ($v in $chrono) { if ($tMax -eq $tMin) { $blocks[4] } else { $blocks[[int][math]::Round(($v - $tMin) / ($tMax - $tMin) * 7)] } }
        Write-Host "Tendencia 7d: $($chrono -join ' ') $($spark -join '')" -ForegroundColor Cyan
    }
    Write-Host "Reporte: $reportPath" -ForegroundColor Green

    if (-not $NoPause) {
        Write-Host "Presione una tecla para salir..." -ForegroundColor Gray
        $null = $Host.UI.RawUI.ReadKey("NoEcho,IncludeKeyDown")
    }
}

$saveBaseline = $args -contains "-SaveBaseline"
$noPause = $args -contains "-NoPause"
$cpuSampleSeconds = 5
$trendDays = 7
$smartCtlPathArg = ""
$cpuIdx = [Array]::IndexOf($args, "-CPUSampleSeconds")
if ($cpuIdx -ge 0 -and $cpuIdx + 1 -lt $args.Count) { [int]$cpuSampleSeconds = $args[$cpuIdx + 1] }
$trendIdx = [Array]::IndexOf($args, "-TrendDays")
if ($trendIdx -ge 0 -and $trendIdx + 1 -lt $args.Count) { [int]$trendDays = $args[$trendIdx + 1] }
$smartCtlIdx = [Array]::IndexOf($args, "-SmartCtlPath")
if ($smartCtlIdx -ge 0 -and $smartCtlIdx + 1 -lt $args.Count) { $smartCtlPathArg = $args[$smartCtlIdx + 1] }
$actionIndex = [Array]::IndexOf($args, "-Action")

if ($actionIndex -ge 0 -and $actionIndex + 1 -lt $args.Count) {
    Invoke-PerformanceAction -Action $args[$actionIndex + 1] -WhatIf:($args -contains "-WhatIf") -Force:($args -contains "-Force")
} else {
    Invoke-HealthCheck -SaveBaseline:$saveBaseline -NoPause:$noPause -CPUSampleSeconds $cpuSampleSeconds -TrendDays $trendDays -SmartCtlPath $smartCtlPathArg
}
