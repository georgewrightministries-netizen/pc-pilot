<#
PC Pilot - for George (Windows, ZERO install)
================================================
A local resource monitor that does more than watch:
it suggests efficiency fixes and can carry them out,
with your confirmation, right from the window.

Built on the PC Check v2 lessons:
  - PowerShell 5.1 built into Windows. No Python, no downloads.
  - ASCII only. No PowerShell 7-only syntax.
  - This version ACTS, but only when you click and confirm.
    Nothing is ever killed, cleaned, or changed automatically.

Safety rails:
  - Windows core processes are on a hard block list and can
    never be ended from here (System, lsass, csrss, winlogon,
    services, svchost, dwm, and friends).
  - remoting_host (Chrome Remote Desktop) is blocked too:
    ending it would cut the remote session to this PC.
  - PC Pilot never ends its own process.
  - Every action asks first. Every action is written to the
    on-screen log and to pc-pilot-log.txt in this folder.

What it watches:
  - Overall CPU, RAM, C: drive free space, uptime
  - Top processes by CPU (100% = 1 full core) and by RAM
  - Temp folder size, startup item count

Suggestions it can make (and act on):
  - End a runaway or heavy process / all copies of it
  - Lower a heavy process's priority instead of ending it
  - Clean old Temp files, empty the Recycle Bin
  - Review startup apps, open Task Manager
  - Restart Windows when uptime is very long (suggestion only)

Usage:
  Double-click PC-Pilot.bat           (the window - recommended)
  powershell -ExecutionPolicy Bypass -File .\PC-Pilot.ps1 -Snapshot
      (writes a pc-pilot-report-*.txt snapshot, like PC Check)

Author: Bobby for George Wright - 2026-12-06
Version: 0.10.6 (Diagnostic fixed: log lines use the apps real logger - see README)
#>

param(
    [switch]$Snapshot
)

$ErrorActionPreference = "SilentlyContinue"
$script:PilotVersion = "0.10.6"
$script:PrevCpu = @{}
$script:PrevTime = $null
$script:LogPath = Join-Path $PSScriptRoot "pc-pilot-log.txt"
$script:Refreshing = $false
$script:InAction = $false
$script:CachedTempBytes = $null
$script:CachedStartupCount = $null
$script:SlowStatsAt = $null
$script:TotalRamCache = $null
$script:History = New-Object System.Collections.ArrayList
$script:LastStats = $null
$script:LastRows = $null
$script:LastSuggestions = @()
$script:CoreCounters = @()
$script:TotalCounter = $null
$script:CountersReady = $false
$script:ChartsReady = $false
$script:GraphX = 0
$script:CoreSeries = @()
$script:CpuSeriesTotal = $null
$script:RamSeries = $null
$script:ChartTitles = @()
$script:ChartLabels = @()
$script:SelectedGraph = ""
$script:DiskCounter = $null
$script:NetCounters = @()
$script:GpuCounters = @()
$script:GpuAvailable = $false
$script:DiskSeries = $null
$script:NetSeries = $null
$script:GpuSeries = $null
$script:NetPeakKBs = 10
$script:LastNetPerAdapter = @{}
$script:AreaOrder = @()
$script:TempCacheText = ""
$script:TempCacheTime = $null
$script:DiskCache = @()
$script:DiskCacheTime = $null
$script:ExtraSampleCount = 0
$script:Tiles = @{}
$script:TempTileTime = $null

# Processes that must never be ended from this app.
$script:ProtectedNames = @(
    "system","registry","smss","csrss","wininit","winlogon","services",
    "lsass","lsaiso","fontdrvhost","dwm","svchost","spoolsv","audiodg",
    "remoting_host","memory compression","secure system","system interrupts",
    "idle"
)

function Format-Bytes {
    param([double]$Bytes)
    if ($Bytes -ge 1GB) { return ("{0:N1} GB" -f ($Bytes / 1GB)) }
    if ($Bytes -ge 1MB) { return ("{0:N1} MB" -f ($Bytes / 1MB)) }
    if ($Bytes -ge 1KB) { return ("{0:N1} KB" -f ($Bytes / 1KB)) }
    return ("{0:N0} B" -f $Bytes)
}

function Write-PilotLog {
    param([string]$Text)
    $line = ("{0}  {1}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss"), $Text)
    Add-Content -Path $script:LogPath -Value $line -Encoding ASCII
}

function Test-Protected {
    param($Row)
    if ($Row.Id -le 4) { return $true }
    if ($Row.Id -eq $PID) { return $true }
    if ($script:ProtectedNames -contains $Row.Name.ToLower()) { return $true }
    return $false
}

function Get-TempBytes {
    $sum = 0
    $cutoff = (Get-Date).AddDays(-1)
    foreach ($f in (Get-ChildItem -Path $env:TEMP -Recurse -File -Force)) {
        if ($f.LastWriteTime -lt $cutoff) { $sum += $f.Length }
    }
    return [double]$sum
}

function Get-StartupCount {
    $count = 0
    foreach ($key in @("HKCU:\Software\Microsoft\Windows\CurrentVersion\Run",
                       "HKLM:\Software\Microsoft\Windows\CurrentVersion\Run")) {
        if (Test-Path $key) {
            $props = Get-ItemProperty -Path $key
            foreach ($prop in $props.PSObject.Properties) {
                if ($prop.Name -notlike "PS*") { $count++ }
            }
        }
    }
    return $count
}

function Get-SystemStats {
    param([double]$CpuPct = 0)
    $os = Get-CimInstance Win32_OperatingSystem
    $cpuLoad = $CpuPct
    if ($null -eq $script:TotalRamCache) {
        $cs = Get-CimInstance Win32_ComputerSystem
        $script:TotalRamCache = [double]$cs.TotalPhysicalMemory
    }
    $totalRam = $script:TotalRamCache
    $freeRam = [double]$os.FreePhysicalMemory * 1KB
    $ramPct = 0
    if ($totalRam -gt 0) { $ramPct = [math]::Round((($totalRam - $freeRam) / $totalRam) * 100, 1) }
    $drive = Get-PSDrive -Name C
    $diskFreePct = 0
    if (($drive.Used + $drive.Free) -gt 0) {
        $diskFreePct = [math]::Round(($drive.Free / ($drive.Used + $drive.Free)) * 100, 1)
    }
    $uptime = (Get-Date) - $os.LastBootUpTime
    return [PSCustomObject]@{
        CpuPct = $cpuLoad; RamPct = $ramPct
        RamUsed = ($totalRam - $freeRam); RamTotal = $totalRam
        DiskFreeBytes = [double]$drive.Free; DiskFreePct = $diskFreePct
        UptimeDays = $uptime.Days; UptimeHours = $uptime.Hours
        Cores = [int]$env:NUMBER_OF_PROCESSORS
    }
}

function Get-ProcessRows {
    # One pass only. Reading .Path (MainModule) for every process was a
    # major source of lag in v0.1.0, so Path is left blank here and is
    # filled in later only for the handful of rows actually displayed.
    $now = Get-Date
    $rows = @()
    $newCpu = @{}
    foreach ($p in Get-Process) {
        $pct = 0
        if ($p.CPU -ne $null) {
            $newCpu[$p.Id] = $p.CPU
            if ($script:PrevTime -ne $null -and $script:PrevCpu.ContainsKey($p.Id)) {
                $elapsed = ($now - $script:PrevTime).TotalSeconds
                if ($elapsed -gt 0) {
                    $pct = [math]::Round((($p.CPU - $script:PrevCpu[$p.Id]) / $elapsed) * 100, 1)
                    if ($pct -lt 0) { $pct = 0 }
                }
            }
        }
        $rows += [PSCustomObject]@{
            Id = $p.Id; Name = $p.ProcessName; CpuPct = $pct
            RamBytes = [double]$p.WorkingSet64; Path = ""
        }
    }
    $script:PrevCpu = $newCpu
    $script:PrevTime = $now
    return $rows
}

function Fill-ProcessPaths {
    param($Rows)
    foreach ($r in $Rows) {
        try {
            $p = Get-Process -Id $r.Id -ErrorAction Stop
            $r.Path = [string]$p.Path
        } catch { $r.Path = "" }
    }
}

function Get-TotalCpuPct {
    param($Rows)
    $cores = [int]$env:NUMBER_OF_PROCESSORS
    if ($cores -lt 1) { $cores = 1 }
    $sum = ($Rows | Measure-Object -Property CpuPct -Sum).Sum
    $pct = [math]::Round($sum / $cores, 1)
    if ($pct -gt 100) { $pct = 100 }
    if ($pct -lt 0) { $pct = 0 }
    return $pct
}

function Get-CachedTempBytes {
    $now = Get-Date
    if ($null -eq $script:CachedTempBytes -or $null -eq $script:SlowStatsAt -or (($now - $script:SlowStatsAt).TotalSeconds -ge 60)) {
        $script:CachedTempBytes = Get-TempBytes
        $script:SlowStatsAt = $now
    }
    return $script:CachedTempBytes
}

function Get-CachedStartupCount {
    if ($null -eq $script:CachedStartupCount) {
        $script:CachedStartupCount = Get-StartupCount
    }
    return $script:CachedStartupCount
}

function Init-CpuCounters {
    # Create one persistent .NET performance counter per core (plus the
    # _Total counter) ONCE, prime each with a first read, and afterwards
    # just call NextValue() per refresh. Creating counter objects per
    # refresh - or shelling to Get-Counter - was the v0.1.0 lag pattern.
    try {
        $cat = New-Object System.Diagnostics.PerformanceCounterCategory("Processor")
        $names = @($cat.GetInstanceNames())
        $coreNames = @($names | Where-Object { $_ -ne "_Total" } | Sort-Object { [int]$_ })
        $list = @()
        foreach ($n in $coreNames) {
            $pc = New-Object System.Diagnostics.PerformanceCounter("Processor", "% Processor Time", $n, $true)
            $null = $pc.NextValue()
            $list += $pc
        }
        $script:CoreCounters = $list
        if ($names -contains "_Total") {
            $script:TotalCounter = New-Object System.Diagnostics.PerformanceCounter("Processor", "% Processor Time", "_Total", $true)
            $null = $script:TotalCounter.NextValue()
        }
        $script:CountersReady = $true
    } catch {
        $script:CountersReady = $false
    }
}

function Get-CpuCounterSample {
    $total = $null
    $cores = @()
    if ($script:CountersReady) {
        try {
            if ($null -ne $script:TotalCounter) {
                $total = [math]::Round($script:TotalCounter.NextValue(), 1)
                if ($total -gt 100) { $total = 100 }
                if ($total -lt 0) { $total = 0 }
            }
            foreach ($pc in $script:CoreCounters) {
                $v = [math]::Round($pc.NextValue(), 1)
                if ($v -gt 100) { $v = 100 }
                if ($v -lt 0) { $v = 0 }
                $cores += $v
            }
        } catch {
            $total = $null
            $cores = @()
        }
    }
    return [PSCustomObject]@{ Total = $total; Cores = $cores }
}

function Init-ChartSeries {
    # Task Manager style small multiples (v0.6.0, George's reference):
    # every graph in a grid cell, all visible at once, filled areas,
    # no axis numbers, live value in each cell's header title.
    if ($script:ChartsReady) { return }
    $ct = [System.Windows.Forms.DataVisualization.Charting.SeriesChartType]::Area
    $coreCount = $script:CoreCounters.Count
    $extraAreas = 0
    if ($script:DiskCounter) { $extraAreas++ }
    if ($script:NetCounters.Count -gt 0) { $extraAreas++ }
    if ($script:GpuAvailable) { $extraAreas++ }
    $areaCount = $coreCount + 2 + $extraAreas
    if ($areaCount -ge 10) { $cols = 4 } elseif ($areaCount -ge 5) { $cols = 3 } else { $cols = 2 }
    $rows = [math]::Ceiling($areaCount / $cols)
    # v0.6.1: no rainbow palette - all CPU graphs share one blue (set per series below); RAM gets one purple.

    $areaNames = @("TotalCpu")
    for ($i = 0; $i -lt $coreCount; $i++) { $areaNames += ("Core{0}" -f $i) }
    $areaNames += "Ram"
    $labels = @("TOTAL CPU")
    for ($i = 0; $i -lt $coreCount; $i++) { $labels += ("CORE {0}" -f $i) }
    $labels += "RAM USED"
    if ($script:DiskCounter) { $areaNames += "Disk"; $labels += "DISK BUSY" }
    if ($script:NetCounters.Count -gt 0) { $areaNames += "Network"; $labels += "NETWORK" }
    if ($script:GpuAvailable) { $areaNames += "Gpu"; $labels += "GPU 3D" }
    $script:ChartLabels = $labels
    $script:AreaOrder = $areaNames
    $titleList = @()
    for ($a = 0; $a -lt $areaCount; $a++) {
        $area = New-Object System.Windows.Forms.DataVisualization.Charting.ChartArea
        $area.Name = $areaNames[$a]
        $area.AxisY.Minimum = 0
        $area.AxisY.Maximum = 100
        $area.AxisX.Minimum = 0
        $area.AxisX.Maximum = 120
        $area.AxisY.LabelStyle.Enabled = $false
        $area.AxisX.LabelStyle.Enabled = $false
        $area.AxisX.MajorGrid.Enabled = $false
        $area.BackColor = [System.Drawing.Color]::FromArgb(255, 23, 26, 33)
        $area.AxisY.MajorGrid.LineColor = [System.Drawing.Color]::FromArgb(255, 45, 49, 56)
        $area.AxisY.LineColor = [System.Drawing.Color]::FromArgb(255, 90, 96, 105)
        $area.AxisX.LineColor = [System.Drawing.Color]::FromArgb(255, 90, 96, 105)
        $col = $a % $cols
        $row = [math]::Floor($a / $cols)
        $area.Position.Auto = $false
        $area.Position.X = $col * (100 / $cols)
        $area.Position.Width = (100 / $cols) - 0.6
        $area.Position.Y = $row * (100 / $rows)
        $area.Position.Height = (100 / $rows) - 0.6
        $area.InnerPlotPosition.Auto = $false
        $area.InnerPlotPosition.X = 3
        $area.InnerPlotPosition.Y = 24
        $area.InnerPlotPosition.Width = 94
        $area.InnerPlotPosition.Height = 70
        $chart.ChartAreas.Add($area)
        $title = New-Object System.Windows.Forms.DataVisualization.Charting.Title
        $title.Text = $labels[$a]
        $title.Font = New-Object System.Drawing.Font("Segoe UI", 8, [System.Drawing.FontStyle]::Bold)
        $title.Alignment = [System.Drawing.ContentAlignment]::TopLeft
        $title.ForeColor = [System.Drawing.Color]::WhiteSmoke
        $title.DockedToChartArea = $areaNames[$a]
        $title.IsDockedInsideChartArea = $true
        $chart.Titles.Add($title)
        $titleList += $title
    }
    $script:ChartTitles = $titleList

    $s = New-Object System.Windows.Forms.DataVisualization.Charting.Series
    $s.Name = "Total CPU"
    $s.ChartType = $ct
    $s.ChartArea = "TotalCpu"
    $s.IsVisibleInLegend = $false
    $s.Color = [System.Drawing.Color]::FromArgb(90, 96, 165, 250)
    $s.BorderColor = [System.Drawing.Color]::FromArgb(255, 140, 180, 255)
    $s.BorderWidth = 2
    $chart.Series.Add($s)
    $script:CpuSeriesTotal = $s
    $list = @()
    for ($i = 0; $i -lt $coreCount; $i++) {
        $cs = New-Object System.Windows.Forms.DataVisualization.Charting.Series
        $cs.Name = ("Core {0}" -f $i)
        $cs.ChartType = $ct
        $cs.ChartArea = ("Core{0}" -f $i)
        $cs.IsVisibleInLegend = $false
        $cs.Color = [System.Drawing.Color]::FromArgb(90, 96, 165, 250)
        $cs.BorderColor = [System.Drawing.Color]::FromArgb(255, 140, 180, 255)
        $cs.BorderWidth = 2
        $chart.Series.Add($cs)
        $list += $cs
    }
    $script:CoreSeries = $list
    $rs = New-Object System.Windows.Forms.DataVisualization.Charting.Series
    $rs.Name = "RAM %"
    $rs.ChartType = $ct
    $rs.ChartArea = "Ram"
    $rs.IsVisibleInLegend = $false
    $rs.Color = [System.Drawing.Color]::FromArgb(90, 168, 130, 255)
    $rs.BorderColor = [System.Drawing.Color]::FromArgb(255, 190, 160, 255)
    $rs.BorderWidth = 2
    $chart.Series.Add($rs)
    $script:RamSeries = $rs
    if ($script:DiskCounter) {
        $ds = New-Object System.Windows.Forms.DataVisualization.Charting.Series
        $ds.Name = "Disk busy"
        $ds.ChartType = $ct
        $ds.ChartArea = "Disk"
        $ds.IsVisibleInLegend = $false
        $ds.Color = [System.Drawing.Color]::FromArgb(90, 80, 200, 120)
        $ds.BorderColor = [System.Drawing.Color]::FromArgb(255, 120, 230, 160)
        $ds.BorderWidth = 2
        $chart.Series.Add($ds)
        $script:DiskSeries = $ds
    }
    if ($script:NetCounters.Count -gt 0) {
        $ns = New-Object System.Windows.Forms.DataVisualization.Charting.Series
        $ns.Name = "Network"
        $ns.ChartType = $ct
        $ns.ChartArea = "Network"
        $ns.IsVisibleInLegend = $false
        $ns.Color = [System.Drawing.Color]::FromArgb(90, 240, 170, 60)
        $ns.BorderColor = [System.Drawing.Color]::FromArgb(255, 255, 200, 100)
        $ns.BorderWidth = 2
        $chart.Series.Add($ns)
        $script:NetSeries = $ns
    }
    if ($script:GpuAvailable) {
        $gs = New-Object System.Windows.Forms.DataVisualization.Charting.Series
        $gs.Name = "GPU 3D"
        $gs.ChartType = $ct
        $gs.ChartArea = "Gpu"
        $gs.IsVisibleInLegend = $false
        $gs.Color = [System.Drawing.Color]::FromArgb(90, 240, 100, 140)
        $gs.BorderColor = [System.Drawing.Color]::FromArgb(255, 255, 140, 180)
        $gs.BorderWidth = 2
        $chart.Series.Add($gs)
        $script:GpuSeries = $gs
    }
    $script:ChartsReady = $true
    Show-Log ("Charts ready: {0} areas, {1} series" -f $chart.ChartAreas.Count, $chart.Series.Count)
}

function Format-Rate {
    param([double]$KBs)
    if ($KBs -lt 0) { return "n/a" }
    if ($KBs -lt 1024) { return ("{0} KB/s" -f [math]::Round($KBs, 0)) }
    return ("{0} MB/s" -f [math]::Round($KBs / 1024, 1))
}

function Init-GpuCounters {
    try {
        $cat = New-Object System.Diagnostics.PerformanceCounterCategory("GPU Engine")
        $names = $cat.GetInstanceNames() | Where-Object { $_ -match 'engtype_3D' }
        $existing = @{}
        foreach ($gc in $script:GpuCounters) { $existing[$gc.Name] = $true }
        foreach ($n in $names) {
            if ($existing.ContainsKey($n)) { continue }
            try {
                $pc = New-Object System.Diagnostics.PerformanceCounter("GPU Engine", "Utilization Percentage", $n, $true)
                [void]$pc.NextValue()
                $script:GpuCounters += [PSCustomObject]@{ Name = $n; Counter = $pc }
            } catch { }
        }
        $script:GpuAvailable = ($script:GpuCounters.Count -gt 0)
    } catch { $script:GpuAvailable = $false }
}

function Init-ExtraCounters {
    try {
        $script:DiskCounter = New-Object System.Diagnostics.PerformanceCounter("PhysicalDisk", "% Disk Time", "_Total", $true)
        [void]$script:DiskCounter.NextValue()
    } catch { $script:DiskCounter = $null }
    try {
        $cat = New-Object System.Diagnostics.PerformanceCounterCategory("Network Interface")
        foreach ($n in $cat.GetInstanceNames()) {
            if ($n -match 'Loopback|isatap|Teredo') { continue }
            try {
                $pc = New-Object System.Diagnostics.PerformanceCounter("Network Interface", "Bytes Total/sec", $n, $true)
                [void]$pc.NextValue()
                $script:NetCounters += [PSCustomObject]@{ Name = $n; Counter = $pc }
            } catch { }
        }
    } catch { }
    Init-GpuCounters
}

function Get-ExtraSample {
    $disk = -1; $netKBs = -1; $gpu = -1
    if ($script:DiskCounter) {
        try { $disk = [math]::Round($script:DiskCounter.NextValue(), 1); if ($disk -gt 100) { $disk = 100 } } catch { }
    }
    if ($script:NetCounters.Count -gt 0) {
        $sum = 0.0; $per = @{}
        foreach ($nc in $script:NetCounters) {
            try { $v = $nc.Counter.NextValue(); $sum += $v; $per[$nc.Name] = [math]::Round($v / 1024, 1) } catch { }
        }
        $netKBs = [math]::Round($sum / 1024, 1)
        $script:LastNetPerAdapter = $per
    }
    if ($script:GpuAvailable) {
        $script:ExtraSampleCount++
        if (($script:ExtraSampleCount % 12) -eq 0) { Init-GpuCounters }
        $gsum = 0.0; $alive = @()
        foreach ($gc in $script:GpuCounters) {
            try { $gsum += $gc.Counter.NextValue(); $alive += $gc } catch { }
        }
        $script:GpuCounters = $alive
        if ($alive.Count -gt 0) { $gpu = [math]::Round($gsum, 1); if ($gpu -gt 100) { $gpu = 100 } }
    }
    return [PSCustomObject]@{ DiskPct = $disk; NetKBs = $netKBs; GpuPct = $gpu }
}

function Get-DiskInfoCached {
    if ($script:DiskCacheTime -and ((Get-Date) - $script:DiskCacheTime).TotalSeconds -lt 60) { return $script:DiskCache }
    $out = @()
    try {
        foreach ($d in (Get-PhysicalDisk -ErrorAction Stop)) {
            $tempC = -1
            try {
                $rel = $d | Get-StorageReliabilityCounter -ErrorAction Stop
                if ($rel -and $rel.Temperature) { $tempC = [int]$rel.Temperature }
            } catch { }
            $out += [PSCustomObject]@{ Name = $d.FriendlyName; TempC = $tempC; SizeGB = [math]::Round($d.Size / 1GB, 0); MediaType = [string]$d.MediaType }
        }
    } catch { }
    $script:DiskCache = $out
    $script:DiskCacheTime = Get-Date
    return $out
}

function Get-AcpiTempC {
    try {
        $z = Get-CimInstance -Namespace "root/wmi" -ClassName "MSAcpi_ThermalZoneTemperature" -ErrorAction Stop | Select-Object -First 1
        if ($z) {
            $c = [math]::Round($z.CurrentTemperature / 10 - 273.15, 0)
            if ($c -ge 10 -and $c -le 100) { return [int]$c }
        }
    } catch { }
    return -1
}

function Get-TempSuffix {
    if ($script:TempCacheTime -and ((Get-Date) - $script:TempCacheTime).TotalSeconds -lt 60) { return $script:TempCacheText }
    $parts = @()
    $temps = @(Get-DiskInfoCached | Where-Object { $_.TempC -ge 0 } | ForEach-Object { $_.TempC })
    if ($temps.Count -gt 0) { $parts += ("Drive temp {0}C" -f ($temps -join "/")) }
    $acpi = Get-AcpiTempC
    if ($acpi -ge 0) { $parts += ("Thermal zone {0}C" -f $acpi) }
    $txt = ""
    if ($parts.Count -gt 0) { $txt = "   |   " + ($parts -join "   |   ") }
    $script:TempCacheText = $txt
    $script:TempCacheTime = Get-Date
    return $txt
}

function Select-Graph {
    param([string]$AreaName)
    $script:SelectedGraph = $AreaName
    foreach ($a in $chart.ChartAreas) {
        if ($a.Name -eq $AreaName) { $a.BackColor = [System.Drawing.Color]::FromArgb(255, 38, 44, 56) }
        else { $a.BackColor = [System.Drawing.Color]::FromArgb(255, 23, 26, 33) }
    }
    Update-CorePanel
}

function Update-CorePanel {
    if ($null -eq $lvCore) { return }
    $sel = $script:SelectedGraph
    $lvCore.BeginUpdate()
    try {
        $lvCore.Items.Clear()
        if ([string]::IsNullOrEmpty($sel)) {
            $lblCoreInfo.Text = "Click any graph above to inspect it."
            return
        }
        $rows = @()
        if ($null -ne $script:LastRows) { $rows = @($script:LastRows) }
        $coreCount = $script:CoreCounters.Count
        if ($coreCount -lt 1) { $coreCount = [Environment]::ProcessorCount }
        $allMask = [int64]0
        for ($b = 0; $b -lt $coreCount; $b++) { $allMask = $allMask -bor ([int64]1 -shl $b) }
        if ($sel -eq "Ram") {
            $lblCoreInfo.Text = "RAM USED - the processes holding the most memory right now."
            foreach ($r in @($rows | Sort-Object RamBytes -Descending | Select-Object -First 15)) {
                $it = New-Object System.Windows.Forms.ListViewItem($r.Name)
                [void]$it.SubItems.Add([string]$r.CpuPct)
                [void]$it.SubItems.Add([string][math]::Round($r.RamBytes / 1MB, 0))
                [void]$it.SubItems.Add("")
                [void]$lvCore.Items.Add($it)
            }
            return
        }
        if ($sel -eq "Disk") {
            $lblCoreInfo.Text = "DISK BUSY - your physical drives. Temperature is reported by the drive itself, when it offers it."
            $lvCore.Columns[0].Text = "Disk"; $lvCore.Columns[1].Text = "Temp"; $lvCore.Columns[2].Text = "Size GB"; $lvCore.Columns[3].Text = "Type"
            foreach ($d in (Get-DiskInfoCached)) {
                $it = New-Object System.Windows.Forms.ListViewItem($d.Name)
                if ($d.TempC -ge 0) { [void]$it.SubItems.Add(("{0} C" -f $d.TempC)) } else { [void]$it.SubItems.Add("n/a") }
                [void]$it.SubItems.Add([string]$d.SizeGB)
                [void]$it.SubItems.Add($d.MediaType)
                [void]$lvCore.Items.Add($it)
            }
            return
        }
        if ($sel -eq "Network") {
            $lblCoreInfo.Text = "NETWORK - traffic per adapter right now (real adapters only; loopback excluded)."
            $lvCore.Columns[0].Text = "Adapter"; $lvCore.Columns[1].Text = "Rate"; $lvCore.Columns[2].Text = ""; $lvCore.Columns[3].Text = ""
            foreach ($kv in @($script:LastNetPerAdapter.GetEnumerator() | Sort-Object Value -Descending)) {
                $it = New-Object System.Windows.Forms.ListViewItem([string]$kv.Key)
                [void]$it.SubItems.Add((Format-Rate $kv.Value))
                [void]$it.SubItems.Add("")
                [void]$it.SubItems.Add("")
                [void]$lvCore.Items.Add($it)
            }
            return
        }
        if ($sel -eq "Gpu") {
            $lblCoreInfo.Text = "GPU 3D - total 3D-engine load across all apps. Per-app GPU detail lives in Task Manager; PC Pilot shows the honest total."
            $lvCore.Columns[0].Text = "Scope"; $lvCore.Columns[1].Text = "GPU 3D"; $lvCore.Columns[2].Text = ""; $lvCore.Columns[3].Text = ""
            if ($script:History.Count -gt 0) {
                $lastSample = $script:History[$script:History.Count - 1]
                if ($lastSample.GpuPct -ge 0) {
                    $it = New-Object System.Windows.Forms.ListViewItem("All apps (3D engine total)")
                    [void]$it.SubItems.Add(("{0}%" -f $lastSample.GpuPct))
                    [void]$it.SubItems.Add("")
                    [void]$it.SubItems.Add("")
                    [void]$lvCore.Items.Add($it)
                }
            }
            return
        }
        $lvCore.Columns[0].Text = "Process"; $lvCore.Columns[1].Text = "CPU % of one core"; $lvCore.Columns[2].Text = "RAM MB"; $lvCore.Columns[3].Text = "Can run on"
        $coreIdx = -1
        if ($sel -match '^Core(\d+)$') { $coreIdx = [int]$Matches[1] }
        if ($coreIdx -ge 0) {
            $lblCoreInfo.Text = ("CORE {0} - Windows moves threads between cores many times a second, so no process lives on one core. Below: the processes using CPU in the latest sample that are allowed to run on Core {0} (most allow every core)." -f $coreIdx)
        } else {
            $lblCoreInfo.Text = "TOTAL CPU - the processes using CPU in the latest sample."
        }
        $shown = 0
        foreach ($r in @($rows | Sort-Object CpuPct -Descending | Select-Object -First 40)) {
            if ($shown -ge 15) { break }
            $mask = $null
            try { $mask = (Get-Process -Id $r.Id -ErrorAction Stop).ProcessorAffinity.ToInt64() } catch { $mask = $null }
            if ($coreIdx -ge 0 -and $null -ne $mask) {
                if (($mask -band ([int64]1 -shl $coreIdx)) -eq 0) { continue }
            }
            $affText = "Unknown"
            if ($null -ne $mask) {
                if ($mask -eq $allMask) { $affText = "All cores" }
                else {
                    $parts = @()
                    for ($b = 0; $b -lt $coreCount; $b++) { if (($mask -band ([int64]1 -shl $b)) -ne 0) { $parts += $b } }
                    $affText = "Cores " + ($parts -join ", ")
                }
            }
            $it = New-Object System.Windows.Forms.ListViewItem($r.Name)
            [void]$it.SubItems.Add([string]$r.CpuPct)
            [void]$it.SubItems.Add([string][math]::Round($r.RamBytes / 1MB, 0))
            [void]$it.SubItems.Add($affText)
            [void]$lvCore.Items.Add($it)
            $shown++
        }
    } finally {
        $lvCore.EndUpdate()
    }
}

function Set-ChartHeight {
    # v0.7.0: the graphs take the top half of the tab, per George.
    $h = [int]($tabGraphs.ClientSize.Height / 2)
    if ($h -gt 100 -and $chart.Height -ne $h) { $chart.Height = $h }
}

function Trim-Series {
    param($Series)
    while ($Series.Points.Count -gt 120) { $Series.Points.RemoveAt(0) }
}

function Update-Charts {
    param($Sample)
    if (-not $script:ChartsReady) { return }
    $script:GraphX++
    $gx = $script:GraphX
    if ($gx -gt 120) {
        foreach ($a in $chart.ChartAreas) { $a.AxisX.Minimum = $gx - 119; $a.AxisX.Maximum = $gx }
    }
    $totalVal = $Sample.CpuPct
    if ($null -ne $Sample.CounterTotal) { $totalVal = $Sample.CounterTotal }
    [void]$script:CpuSeriesTotal.Points.AddXY($gx, $totalVal)
    Trim-Series $script:CpuSeriesTotal
    for ($i = 0; $i -lt $script:CoreSeries.Count; $i++) {
        if ($i -lt $Sample.Cores.Count) {
            [void]$script:CoreSeries[$i].Points.AddXY($gx, $Sample.Cores[$i])
            Trim-Series $script:CoreSeries[$i]
        }
    }
    [void]$script:RamSeries.Points.AddXY($gx, $Sample.RamPct)
    Trim-Series $script:RamSeries
    if ($script:DiskSeries -and $Sample.DiskPct -ge 0) {
        [void]$script:DiskSeries.Points.AddXY($gx, $Sample.DiskPct)
        Trim-Series $script:DiskSeries
    }
    if ($script:NetSeries -and $Sample.NetKBs -ge 0) {
        if ($Sample.NetKBs -gt $script:NetPeakKBs) { $script:NetPeakKBs = $Sample.NetKBs }
        $netMax = [math]::Max(10, $script:NetPeakKBs * 1.25)
        $setErr = ""
        try { $chart.ChartAreas["Network"].AxisY.Maximum = $netMax } catch { $setErr = $_.Exception.Message }
        $netY = $Sample.NetKBs
        $effMax = -1; $readErr = ""
        try {
            $effMax = $chart.ChartAreas["Network"].AxisY.Maximum
            if ($netY -gt $effMax) { $netY = $effMax }
        } catch { $readErr = $_.Exception.Message }
        if ($gx -le 12 -or $setErr -ne "" -or $readErr -ne "") {
            Show-Log ("NET gx={0} val={1} peak={2} netMax={3} effMax={4} setErr=[{5}] readErr=[{6}]" -f $gx, $Sample.NetKBs, $script:NetPeakKBs, $netMax, $effMax, $setErr, $readErr)
        }
        [void]$script:NetSeries.Points.AddXY($gx, $netY)
        Trim-Series $script:NetSeries
    }
    if ($script:GpuSeries -and $Sample.GpuPct -ge 0) {
        [void]$script:GpuSeries.Points.AddXY($gx, $Sample.GpuPct)
        Trim-Series $script:GpuSeries
    }
    if ($script:ChartTitles.Count -gt 0) {
        $script:ChartTitles[0].Text = ("{0} - {1}%" -f $script:ChartLabels[0], $totalVal)
        for ($i = 0; $i -lt $script:CoreSeries.Count; $i++) {
            if ($i -lt $Sample.Cores.Count) {
                $script:ChartTitles[$i + 1].Text = ("{0} - {1}%" -f $script:ChartLabels[$i + 1], $Sample.Cores[$i])
            }
        }
        $ramIdx = [array]::IndexOf($script:AreaOrder, "Ram")
        if ($ramIdx -ge 0) { $script:ChartTitles[$ramIdx].Text = ("RAM USED - {0}%" -f $Sample.RamPct) }
        if ($script:DiskSeries -and $Sample.DiskPct -ge 0) {
            $di = [array]::IndexOf($script:AreaOrder, "Disk")
            if ($di -ge 0) { $script:ChartTitles[$di].Text = ("DISK BUSY - {0}%" -f $Sample.DiskPct) }
        }
        if ($script:NetSeries -and $Sample.NetKBs -ge 0) {
            $ni = [array]::IndexOf($script:AreaOrder, "Network")
            if ($ni -ge 0) { $script:ChartTitles[$ni].Text = ("NETWORK - {0}" -f (Format-Rate $Sample.NetKBs)) }
        }
        if ($script:GpuSeries -and $Sample.GpuPct -ge 0) {
            $gi = [array]::IndexOf($script:AreaOrder, "Gpu")
            if ($gi -ge 0) { $script:ChartTitles[$gi].Text = ("GPU 3D - {0}%" -f $Sample.GpuPct) }
        }
    }
}

function Get-Suggestions {
    param($Stats, $Rows, [double]$TempBytes, [int]$StartupCount)
    $out = New-Object System.Collections.ArrayList

    if ($Stats.RamPct -ge 85) {
        $top = $Rows | Sort-Object RamBytes -Descending | Select-Object -First 3
        $names = ($top | ForEach-Object { ("{0} ({1})" -f $_.Name, (Format-Bytes $_.RamBytes)) }) -join ", "
        [void]$out.Add(("RAM is at {0}%. Biggest users: {1}. If you are not using one of these, select it below and use End Selected - or Lower Priority if you want it kept open but calmer." -f $Stats.RamPct, $names))
    } elseif ($Stats.RamPct -ge 70) {
        [void]$out.Add(("RAM is at {0}% - not critical, but closing one heavy app you are done with would give the PC breathing room." -f $Stats.RamPct))
    }

    if ($Stats.CpuPct -ge 80) {
        $top = $Rows | Sort-Object CpuPct -Descending | Select-Object -First 1
        if ($top) {
            [void]$out.Add(("CPU is at {0}%. The busiest process is {1} at {2}% (100% = one full core). If that is not work you are waiting on, End Selected or Lower Priority will settle the PC." -f $Stats.CpuPct, $top.Name, $top.CpuPct))
        }
    }

    foreach ($r in ($Rows | Sort-Object CpuPct -Descending | Select-Object -First 10)) {
        if ($r.CpuPct -ge 200 -and -not (Test-Protected $r)) {
            [void]$out.Add(("{0} (PID {1}) is using {2}% CPU - about {3} full cores. Unless it is rendering or exporting right now, this is a candidate to end." -f $r.Name, $r.Id, $r.CpuPct, [math]::Round($r.CpuPct / 100, 1)))
        }
        if ($r.Path) {
            $pl = $r.Path.ToLower()
            if ($pl.Contains("\temp\") -or $pl.Contains("\downloads\")) {
                [void]$out.Add(("{0} (PID {1}) is running from Temp or Downloads, which is unusual for an installed program. Worth ending and looking at." -f $r.Name, $r.Id))
            }
        }
    }

    # Apps split across many processes (browsers especially)
    $groups = $Rows | Group-Object Name | Where-Object { $_.Count -ge 8 }
    foreach ($g in $groups) {
        $ram = ($g.Group | Measure-Object -Property RamBytes -Sum).Sum
        if ($ram -ge 2GB) {
            [void]$out.Add(("{0} is running as {1} separate processes using {2} total. Closing tabs or the whole app frees all of it at once - End All Of This Name does that in one click." -f $g.Name, $g.Count, (Format-Bytes $ram)))
        }
    }

    if ($TempBytes -ge 500MB) {
        [void]$out.Add(("There is {0} of Temp files older than a day. Clean Temp below reclaims it - locked files in use are skipped automatically." -f (Format-Bytes $TempBytes)))
    }

    if ($Stats.DiskFreePct -lt 10) {
        [void]$out.Add(("Drive C: is down to {0}% free ({1}). That is low enough to slow Windows down. Clean Temp and Empty Recycle Bin are the quick wins below." -f $Stats.DiskFreePct, (Format-Bytes $Stats.DiskFreeBytes)))
    } elseif ($Stats.DiskFreePct -lt 20) {
        [void]$out.Add(("Drive C: has {0}% free ({1}). Not urgent, but a Temp clean now keeps it from becoming urgent." -f $Stats.DiskFreePct, (Format-Bytes $Stats.DiskFreeBytes)))
    }

    if ($StartupCount -ge 8) {
        [void]$out.Add(("{0} programs launch at sign-in. Every one of them slows the boot and sits in RAM afterwards. Startup Apps below opens the Windows list so you can turn off anything you do not need right away." -f $StartupCount))
    }

    if ($Stats.UptimeDays -ge 7) {
        [void]$out.Add(("This PC has been up {0} days. A restart clears stuck updates and slow leaks. Save your work and restart when it suits you - PC Pilot will not restart it for you." -f $Stats.UptimeDays))
    }

    if ($out.Count -eq 0) {
        [void]$out.Add("Nothing needs attention right now. CPU, RAM, disk, Temp and startup all look healthy in this sample.")
    }
    return $out
}

# ---------------------------------------------------------------- Snapshot
if ($Snapshot) {
    $null = Get-ProcessRows
    Start-Sleep -Seconds 1
    $rows = Get-ProcessRows
    Fill-ProcessPaths ($rows | Sort-Object CpuPct -Descending | Select-Object -First 10)
    $stats = Get-SystemStats -CpuPct (Get-TotalCpuPct $rows)
    $tempBytes = Get-TempBytes
    $startupCount = Get-StartupCount
    $lines = New-Object System.Collections.ArrayList
    [void]$lines.Add(("PC PILOT REPORT - {0} - {1} - v{2}" -f $env:COMPUTERNAME, (Get-Date -Format "yyyy-MM-dd HH:mm:ss"), $script:PilotVersion))
    [void]$lines.Add(("CPU {0}%  |  RAM {1}% ({2} of {3})  |  C: free {4}% ({5})  |  Uptime {6}d {7}h" -f $stats.CpuPct, $stats.RamPct, (Format-Bytes $stats.RamUsed), (Format-Bytes $stats.RamTotal), $stats.DiskFreePct, (Format-Bytes $stats.DiskFreeBytes), $stats.UptimeDays, $stats.UptimeHours) + (Get-TempSuffix))
    [void]$lines.Add("")
    [void]$lines.Add("TOP BY CPU (100% = 1 core):")
    foreach ($r in ($rows | Sort-Object CpuPct -Descending | Select-Object -First 10)) {
        [void]$lines.Add(("  PID {0,6}  {1,6}%  {2,10}  {3}" -f $r.Id, $r.CpuPct, (Format-Bytes $r.RamBytes), $r.Name))
    }
    [void]$lines.Add("")
    [void]$lines.Add("TOP BY RAM:")
    foreach ($r in ($rows | Sort-Object RamBytes -Descending | Select-Object -First 10)) {
        [void]$lines.Add(("  PID {0,6}  {1,10}  {2}" -f $r.Id, (Format-Bytes $r.RamBytes), $r.Name))
    }
    [void]$lines.Add("")
    [void]$lines.Add("SUGGESTIONS:")
    foreach ($s in (Get-Suggestions $stats $rows $tempBytes $startupCount)) {
        [void]$lines.Add(("  - {0}" -f $s))
    }
    $text = $lines -join "`r`n"
    Write-Host $text
    $reportPath = Join-Path $PSScriptRoot ("pc-pilot-report-{0}.txt" -f (Get-Date -Format "yyyyMMdd-HHmmss"))
    $text | Out-File -FilePath $reportPath -Encoding ASCII
    Write-Host ""
    Write-Host ("Report saved: {0}" -f $reportPath)
    Write-PilotLog ("Snapshot report saved: {0}" -f $reportPath)
    return
}

# ---------------------------------------------------------------- GUI
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.Windows.Forms.DataVisualization
[System.Windows.Forms.Application]::EnableVisualStyles()

$form = New-Object System.Windows.Forms.Form
$form.Text = ("PC Pilot v{0} - {1}" -f $script:PilotVersion, $env:COMPUTERNAME)
$form.Size = New-Object System.Drawing.Size(1020, 760)
$form.StartPosition = "CenterScreen"

$tabs = New-Object System.Windows.Forms.TabControl
$tabs.Location = New-Object System.Drawing.Point(4, 4)
$tabs.Size = New-Object System.Drawing.Size(1012, 752)
$form.Controls.Add($tabs)
$form.BackColor = [System.Drawing.Color]::FromArgb(255, 15, 17, 21)
$tabMain = New-Object System.Windows.Forms.TabPage
$tabMain.Text = "Processes"
$tabMain.BackColor = [System.Drawing.Color]::FromArgb(255, 15, 17, 21)
$tabs.TabPages.Add($tabMain)
$tabGraphs = New-Object System.Windows.Forms.TabPage
$tabGraphs.Text = "Graphs"
$tabs.TabPages.Add($tabGraphs)

$script:Tiles = @{}
function New-StatTile {
    param([string]$Key, [string]$Caption, [int]$X, [int]$TileWidth, $BarColor)
    $pnl = New-Object System.Windows.Forms.Panel
    $pnl.Location = New-Object System.Drawing.Point($X, 10)
    $pnl.Size = New-Object System.Drawing.Size($TileWidth, 74)
    $pnl.BackColor = [System.Drawing.Color]::FromArgb(255, 23, 26, 33)
    $tabMain.Controls.Add($pnl)
    $cap = New-Object System.Windows.Forms.Label
    $cap.Location = New-Object System.Drawing.Point(10, 6)
    $cap.Size = New-Object System.Drawing.Size(($TileWidth - 20), 14)
    $cap.Font = New-Object System.Drawing.Font("Segoe UI", 8, [System.Drawing.FontStyle]::Bold)
    $cap.ForeColor = [System.Drawing.Color]::FromArgb(255, 150, 156, 165)
    $cap.Text = $Caption
    $pnl.Controls.Add($cap)
    $val = New-Object System.Windows.Forms.Label
    $val.Location = New-Object System.Drawing.Point(10, 20)
    $val.Size = New-Object System.Drawing.Size(($TileWidth - 20), 28)
    $val.Font = New-Object System.Drawing.Font("Segoe UI", 15, [System.Drawing.FontStyle]::Bold)
    $val.ForeColor = [System.Drawing.Color]::WhiteSmoke
    $val.Text = "--"
    $pnl.Controls.Add($val)
    $sub = New-Object System.Windows.Forms.Label
    $sub.Location = New-Object System.Drawing.Point(10, 50)
    $sub.Size = New-Object System.Drawing.Size(($TileWidth - 20), 14)
    $sub.Font = New-Object System.Drawing.Font("Segoe UI", 8)
    $sub.ForeColor = [System.Drawing.Color]::FromArgb(255, 150, 156, 165)
    $pnl.Controls.Add($sub)
    $fill = $null
    if ($null -ne $BarColor) {
        $track = New-Object System.Windows.Forms.Panel
        $track.Location = New-Object System.Drawing.Point(10, 66)
        $track.Size = New-Object System.Drawing.Size(($TileWidth - 20), 4)
        $track.BackColor = [System.Drawing.Color]::FromArgb(255, 45, 49, 56)
        $pnl.Controls.Add($track)
        $fill = New-Object System.Windows.Forms.Panel
        $fill.Location = New-Object System.Drawing.Point(0, 0)
        $fill.Size = New-Object System.Drawing.Size(0, 4)
        $fill.BackColor = $BarColor
        $track.Controls.Add($fill)
    }
    $script:Tiles[$Key] = @{ Panel = $pnl; Value = $val; Sub = $sub; Fill = $fill; TrackWidth = ($TileWidth - 20) }
}
function Set-Tile {
    param([string]$Key, [string]$Value, [string]$Sub, [double]$Pct)
    $tile = $script:Tiles[$Key]
    if ($null -eq $tile) { return }
    $tile.Value.Text = $Value
    $tile.Sub.Text = $Sub
    if ($null -ne $tile.Fill) {
        $w = [int]($tile.TrackWidth * ([math]::Max(0, [math]::Min(100, $Pct)) / 100))
        $tile.Fill.Size = New-Object System.Drawing.Size($w, 4)
    }
}
New-StatTile "Cpu" "CPU" 12 190 ([System.Drawing.Color]::FromArgb(255, 96, 165, 250))
New-StatTile "Ram" "RAM" 208 190 ([System.Drawing.Color]::FromArgb(255, 168, 130, 255))
New-StatTile "Disk" "DISK C:" 404 190 ([System.Drawing.Color]::FromArgb(255, 80, 200, 120))
New-StatTile "Temp" "DRIVE TEMP" 600 190 $null
New-StatTile "Uptime" "UPTIME" 796 196 $null

$lv = New-Object System.Windows.Forms.ListView
$lv.Location = New-Object System.Drawing.Point(12, 94)
$lv.Size = New-Object System.Drawing.Size(980, 236)
$lv.View = "Details"
$lv.FullRowSelect = $true
$lv.MultiSelect = $false
[void]$lv.Columns.Add("PID", 60)
[void]$lv.Columns.Add("Name", 170)
[void]$lv.Columns.Add("CPU %", 70)
[void]$lv.Columns.Add("RAM", 90)
[void]$lv.Columns.Add("Path", 580)
$lv.BackColor = [System.Drawing.Color]::FromArgb(255, 23, 26, 33)
$lv.ForeColor = [System.Drawing.Color]::WhiteSmoke
$lv.BorderStyle = "None"
$lv.OwnerDraw = $true
$lv.Add_DrawColumnHeader({
    param($sender, $e)
    $brush = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(255, 38, 44, 56))
    $e.Graphics.FillRectangle($brush, $e.Bounds)
    $flags = [System.Windows.Forms.TextFormatFlags]::Left -bor [System.Windows.Forms.TextFormatFlags]::VerticalCenter
    [System.Windows.Forms.TextRenderer]::DrawText($e.Graphics, $e.Header.Text, $e.Font, $e.Bounds, [System.Drawing.Color]::WhiteSmoke, $flags)
    $brush.Dispose()
})
$lv.Add_DrawItem({ param($sender, $e) $e.DrawDefault = $true })
$lv.Add_DrawSubItem({ param($sender, $e) $e.DrawDefault = $true })
$tabMain.Controls.Add($lv)

$lblSug = New-Object System.Windows.Forms.Label
$lblSug.Location = New-Object System.Drawing.Point(12, 336)
$lblSug.Size = New-Object System.Drawing.Size(300, 18)
$lblSug.Text = "Suggestions  (process CPU: 100% = one full core)"
$lblSug.Font = New-Object System.Drawing.Font("Segoe UI", 9, [System.Drawing.FontStyle]::Bold)
$lblSug.ForeColor = [System.Drawing.Color]::WhiteSmoke
$lblSug.Size = New-Object System.Drawing.Size(600, 18)
$tabMain.Controls.Add($lblSug)

$lbSug = New-Object System.Windows.Forms.ListBox
$lbSug.Location = New-Object System.Drawing.Point(12, 356)
$lbSug.Size = New-Object System.Drawing.Size(980, 110)
$lbSug.HorizontalScrollbar = $true
$lbSug.BackColor = [System.Drawing.Color]::FromArgb(255, 23, 26, 33)
$lbSug.ForeColor = [System.Drawing.Color]::WhiteSmoke
$lbSug.BorderStyle = "None"
$tabMain.Controls.Add($lbSug)

function New-PilotButton {
    param([string]$Text, [int]$X)
    $b = New-Object System.Windows.Forms.Button
    $b.Text = $Text
    $b.Location = New-Object System.Drawing.Point($X, 474)
    $b.Size = New-Object System.Drawing.Size(118, 34)
    $b.FlatStyle = "Flat"
    $b.BackColor = [System.Drawing.Color]::FromArgb(255, 38, 44, 56)
    $b.ForeColor = [System.Drawing.Color]::WhiteSmoke
    $b.Font = New-Object System.Drawing.Font("Segoe UI", 9)
    $b.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(255, 90, 96, 105)
    $b.FlatAppearance.MouseOverBackColor = [System.Drawing.Color]::FromArgb(255, 52, 60, 74)
    $tabMain.Controls.Add($b)
    return $b
}
$btnRefresh  = New-PilotButton "Refresh Now" 12
$btnEnd      = New-PilotButton "End Selected" 136
$btnEndAll   = New-PilotButton "End All Of Name" 260
$btnLower    = New-PilotButton "Lower Priority" 384
$btnTemp     = New-PilotButton "Clean Temp" 508
$btnRecycle  = New-PilotButton "Empty Recycle" 632
$btnStartup  = New-PilotButton "Startup Apps" 756
$btnTaskMgr  = New-PilotButton "Task Manager" 880

$btnExport = New-Object System.Windows.Forms.Button
$btnExport.Text = "Export for AI"
$btnExport.Location = New-Object System.Drawing.Point(12, 514)
$btnExport.Size = New-Object System.Drawing.Size(180, 34)
$btnExport.FlatStyle = "Flat"
$btnExport.BackColor = [System.Drawing.Color]::FromArgb(255, 38, 44, 56)
$btnExport.ForeColor = [System.Drawing.Color]::WhiteSmoke
$btnExport.Font = New-Object System.Drawing.Font("Segoe UI", 9, [System.Drawing.FontStyle]::Bold)
$btnExport.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(255, 96, 165, 250)
$btnExport.FlatAppearance.MouseOverBackColor = [System.Drawing.Color]::FromArgb(255, 52, 60, 74)
$tabMain.Controls.Add($btnExport)

$lblHistory = New-Object System.Windows.Forms.Label
$lblHistory.Location = New-Object System.Drawing.Point(204, 522)
$lblHistory.Size = New-Object System.Drawing.Size(788, 18)
$lblHistory.Text = "Recording for export: 0 samples kept (last 60 minutes, only while PC Pilot is open)"
$lblHistory.ForeColor = [System.Drawing.Color]::FromArgb(255, 150, 156, 165)
$tabMain.Controls.Add($lblHistory)

$txtLog = New-Object System.Windows.Forms.TextBox
$txtLog.Location = New-Object System.Drawing.Point(12, 556)
$txtLog.Size = New-Object System.Drawing.Size(980, 152)
$txtLog.Multiline = $true
$txtLog.ReadOnly = $true
$txtLog.ScrollBars = "Vertical"
$txtLog.BackColor = [System.Drawing.Color]::FromArgb(255, 23, 26, 33)
$txtLog.ForeColor = [System.Drawing.Color]::FromArgb(255, 170, 176, 186)
$txtLog.BorderStyle = "None"
$txtLog.Font = New-Object System.Drawing.Font("Consolas", 9)
$tabMain.Controls.Add($txtLog)

$pnlCore = New-Object System.Windows.Forms.Panel
$pnlCore.Dock = "Fill"
$pnlCore.BackColor = [System.Drawing.Color]::FromArgb(255, 15, 17, 21)
$tabGraphs.Controls.Add($pnlCore)

$lvCore = New-Object System.Windows.Forms.ListView
$lvCore.Dock = "Fill"
$lvCore.View = "Details"
$lvCore.FullRowSelect = $true
$lvCore.MultiSelect = $false
$lvCore.BackColor = [System.Drawing.Color]::FromArgb(255, 23, 26, 33)
$lvCore.ForeColor = [System.Drawing.Color]::WhiteSmoke
$lvCore.BorderStyle = "None"
[void]$lvCore.Columns.Add("Process", 230)
[void]$lvCore.Columns.Add("CPU % of one core", 140)
[void]$lvCore.Columns.Add("RAM MB", 90)
[void]$lvCore.Columns.Add("Can run on", 240)
$pnlCore.Controls.Add($lvCore)

$lblCoreInfo = New-Object System.Windows.Forms.Label
$lblCoreInfo.Dock = "Top"
$lblCoreInfo.Height = 40
$lblCoreInfo.ForeColor = [System.Drawing.Color]::WhiteSmoke
$lblCoreInfo.Font = New-Object System.Drawing.Font("Segoe UI", 9)
$lblCoreInfo.Text = "Click any graph above to inspect it."
$pnlCore.Controls.Add($lblCoreInfo)

$chart = New-Object System.Windows.Forms.DataVisualization.Charting.Chart
$chart.Dock = "Top"
$chart.Height = 360
$chart.BackColor = [System.Drawing.Color]::FromArgb(255, 15, 17, 21)
$tabGraphs.BackColor = [System.Drawing.Color]::FromArgb(255, 15, 17, 21)
$tabGraphs.Controls.Add($chart)
$chart.Add_MouseClick({
    param($sender, $e)
    try {
        $hit = $chart.HitTest($e.X, $e.Y)
        if ($null -ne $hit -and $null -ne $hit.ChartArea) { Select-Graph $hit.ChartArea.Name }
    } catch { }
})

function Show-Log {
    param([string]$Text)
    $txtLog.AppendText(("{0}  {1}`r`n" -f (Get-Date -Format "HH:mm:ss"), $Text))
    Write-PilotLog $Text
}

function Get-SelectedRow {
    if ($lv.SelectedItems.Count -eq 0) { return $null }
    $item = $lv.SelectedItems[0]
    return [PSCustomObject]@{
        Id = [int]$item.Text; Name = $item.SubItems[1].Text
        CpuPct = $item.SubItems[2].Text; Path = $item.SubItems[4].Text
    }
}

function Confirm-Action {
    param([string]$Text)
    $script:InAction = $true
    $r = [System.Windows.Forms.MessageBox]::Show($Text, "PC Pilot - are you sure?", "YesNo", "Warning")
    $script:InAction = $false
    return ($r -eq "Yes")
}

function Show-NoSelection {
    param([string]$Action)
    Show-Log ($Action + ": nothing selected.")
    [System.Windows.Forms.MessageBox]::Show("Select a process in the list first, then click the button again.", "PC Pilot")
}

function Refresh-Pilot {
    if ($script:Refreshing -or $script:InAction) { return }
    $script:Refreshing = $true
    $rows = Get-ProcessRows
    $stats = Get-SystemStats -CpuPct (Get-TotalCpuPct $rows)
    $script:LastStats = $stats
    $script:LastRows = $rows
    Set-Tile "Cpu" ("{0}%" -f $stats.CpuPct) "" $stats.CpuPct
    Set-Tile "Ram" ("{0}%" -f $stats.RamPct) ("{0} of {1}" -f (Format-Bytes $stats.RamUsed), (Format-Bytes $stats.RamTotal)) $stats.RamPct
    Set-Tile "Disk" ("{0}% free" -f $stats.DiskFreePct) ("{0} free on C:" -f (Format-Bytes $stats.DiskFreeBytes)) (100 - $stats.DiskFreePct)
    Set-Tile "Uptime" ("{0}d {1}h" -f $stats.UptimeDays, $stats.UptimeHours) "" -1
    if (-not $script:TempTileTime -or ((Get-Date) - $script:TempTileTime).TotalSeconds -ge 60) {
        $script:TempTileTime = Get-Date
        $tempParts = @()
        $maxTemp = $null
        foreach ($d in (Get-DiskInfoCached)) {
            if ($d.TempC -ge 0) {
                $tempParts += ("{0} {1}C" -f ($d.Name -split ' ')[0], $d.TempC)
                if ($null -eq $maxTemp -or $d.TempC -gt $maxTemp) { $maxTemp = $d.TempC }
            }
        }
        $acpiNow = Get-AcpiTempC
        if ($acpiNow -ge 0) { $tempParts += ("Zone {0}C" -f $acpiNow); if ($null -eq $maxTemp) { $maxTemp = $acpiNow } }
        if ($tempParts.Count -gt 0) {
            $script:Tiles["Temp"].Panel.Visible = $true
            Set-Tile "Temp" ("{0} C" -f $maxTemp) ($tempParts -join "   ") -1
        } else {
            $script:Tiles["Temp"].Panel.Visible = $false
        }
    }
    $keepPid = $null
    if ($lv.SelectedItems.Count -gt 0) { $keepPid = $lv.SelectedItems[0].Text }
    $lv.BeginUpdate()
    $lv.Items.Clear()
    $topCpu = $rows | Sort-Object CpuPct -Descending | Select-Object -First 15
    $topRam = $rows | Sort-Object RamBytes -Descending | Select-Object -First 15
    $seen = @{}
    $show = @()
    foreach ($r in @($topCpu) + @($topRam)) {
        if (-not $seen.ContainsKey($r.Id)) { $seen[$r.Id] = $true; $show += $r }
    }
    $topCpuStr = (($topCpu | Select-Object -First 5 | ForEach-Object { ("{0}({1}) {2}%" -f $_.Name, $_.Id, $_.CpuPct) }) -join " | ")
    $topRamStr = (($topRam | Select-Object -First 5 | ForEach-Object { ("{0}({1}) {2} MB" -f $_.Name, $_.Id, [math]::Round($_.RamBytes / 1MB, 0)) }) -join " | ")
    $counterSample = Get-CpuCounterSample
    $extraSample = Get-ExtraSample
    $sample = [PSCustomObject]@{
        Time = Get-Date; CpuPct = $stats.CpuPct; RamPct = $stats.RamPct
        DiskFreePct = $stats.DiskFreePct; TopCpu = $topCpuStr; TopRam = $topRamStr
        CounterTotal = $counterSample.Total; Cores = $counterSample.Cores
        DiskPct = $extraSample.DiskPct; NetKBs = $extraSample.NetKBs; GpuPct = $extraSample.GpuPct
        CoreStr = (($counterSample.Cores | ForEach-Object { [string]$_ }) -join " | ")
    }
    [void]$script:History.Add($sample)
    Update-Charts $sample
    Update-CorePanel
    while ($script:History.Count -gt 720) { $script:History.RemoveAt(0) }
    $lblHistory.Text = ("Recording for export: {0} samples kept (last 60 minutes, only while PC Pilot is open)" -f $script:History.Count)
    Fill-ProcessPaths $show
    foreach ($r in ($show | Sort-Object RamBytes -Descending)) {
        $item = New-Object System.Windows.Forms.ListViewItem([string]$r.Id)
        [void]$item.SubItems.Add($r.Name)
        [void]$item.SubItems.Add([string]$r.CpuPct)
        [void]$item.SubItems.Add((Format-Bytes $r.RamBytes))
        [void]$item.SubItems.Add($r.Path)
        [void]$lv.Items.Add($item)
        if ($keepPid -and ([string]$r.Id -eq $keepPid)) { $item.Selected = $true }
    }
    $lv.EndUpdate()
    $lbSug.Items.Clear()
    $script:LastSuggestions = @(Get-Suggestions $stats $rows (Get-CachedTempBytes) (Get-CachedStartupCount))
    foreach ($s in $script:LastSuggestions) {
        [void]$lbSug.Items.Add($s)
    }
    $script:Refreshing = $false
}


function Export-ForAI {
    if ($script:InAction) { return }
    if ($null -eq $script:LastStats -or $script:History.Count -eq 0) {
        [System.Windows.Forms.MessageBox]::Show("No samples yet - give PC Pilot a few seconds to record, then export again.", "PC Pilot")
        return
    }
    $script:InAction = $true
    try {
        $os = Get-CimInstance Win32_OperatingSystem
        $stats = $script:LastStats
        $rows = $script:LastRows
        $first = $script:History[0]
        $last = $script:History[$script:History.Count - 1]
        $avgCpu = [math]::Round(($script:History | Measure-Object -Property CpuPct -Average).Average, 1)
        $peakCpu = ($script:History | Measure-Object -Property CpuPct -Maximum).Maximum
        $avgRam = [math]::Round(($script:History | Measure-Object -Property RamPct -Average).Average, 1)
        $peakRam = ($script:History | Measure-Object -Property RamPct -Maximum).Maximum
        $lines = New-Object System.Collections.ArrayList
        [void]$lines.Add("# PC Pilot Performance Export")
        [void]$lines.Add("")
        [void]$lines.Add(("Exported: {0}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss")))
        [void]$lines.Add(("Computer: {0}" -f $env:COMPUTERNAME))
        [void]$lines.Add(("Windows: {0} (Build {1})" -f $os.Caption, $os.BuildNumber))
        [void]$lines.Add(("Processor cores: {0}" -f $stats.Cores))
        [void]$lines.Add(("Total RAM: {0}" -f (Format-Bytes $stats.RamTotal)))
        [void]$lines.Add(("Uptime at export: {0} days, {1} hours" -f $stats.UptimeDays, $stats.UptimeHours))
        [void]$lines.Add(("PC Pilot version: {0}" -f $script:PilotVersion))
        [void]$lines.Add("")
        [void]$lines.Add("## Recording summary")
        [void]$lines.Add("")
        [void]$lines.Add(("Period: {0} to {1} ({2} samples, one every ~5 seconds, last 60 minutes kept)" -f $first.Time.ToString("yyyy-MM-dd HH:mm:ss"), $last.Time.ToString("yyyy-MM-dd HH:mm:ss"), $script:History.Count))
        [void]$lines.Add(("CPU: average {0}%, peak {1}%" -f $avgCpu, $peakCpu))
        [void]$lines.Add(("RAM: average {0}%, peak {1}%" -f $avgRam, $peakRam))
        $diskHist = @($script:History | Where-Object { $_.DiskPct -ge 0 })
        if ($diskHist.Count -gt 0) { [void]$lines.Add(("Disk busy: average {0}%" -f [math]::Round(($diskHist | Measure-Object -Property DiskPct -Average).Average, 1))) }
        $gpuHist = @($script:History | Where-Object { $_.GpuPct -ge 0 })
        if ($gpuHist.Count -gt 0) { [void]$lines.Add(("GPU 3D: average {0}%" -f [math]::Round(($gpuHist | Measure-Object -Property GpuPct -Average).Average, 1))) }
        $netHist = @($script:History | Where-Object { $_.NetKBs -ge 0 })
        if ($netHist.Count -gt 0) { [void]$lines.Add(("Network: peak {0}" -f (Format-Rate ($netHist | Measure-Object -Property NetKBs -Maximum).Maximum))) }
        foreach ($d in (Get-DiskInfoCached)) {
            if ($d.TempC -ge 0) { [void]$lines.Add(("Drive temperature ({0}): {1} C" -f $d.Name, $d.TempC)) }
        }
        $acpiT = Get-AcpiTempC
        if ($acpiT -ge 0) { [void]$lines.Add(("ACPI thermal zone: {0} C (motherboard zone, not CPU core)" -f $acpiT)) }
        [void]$lines.Add(("At export: CPU {0}%, RAM {1}% ({2} of {3}), C: free {4}% ({5})" -f $stats.CpuPct, $stats.RamPct, (Format-Bytes $stats.RamUsed), (Format-Bytes $stats.RamTotal), $stats.DiskFreePct, (Format-Bytes $stats.DiskFreeBytes)))
        [void]$lines.Add("")
        [void]$lines.Add("## Top processes at export (by CPU, 100% = one full core)")
        [void]$lines.Add("")
        foreach ($r in ($rows | Sort-Object CpuPct -Descending | Select-Object -First 10)) {
            [void]$lines.Add(("- {0} (PID {1}): CPU {2}%, RAM {3}" -f $r.Name, $r.Id, $r.CpuPct, (Format-Bytes $r.RamBytes)))
        }
        [void]$lines.Add("")
        [void]$lines.Add("## Top processes at export (by RAM)")
        [void]$lines.Add("")
        foreach ($r in ($rows | Sort-Object RamBytes -Descending | Select-Object -First 10)) {
            [void]$lines.Add(("- {0} (PID {1}): RAM {2}, CPU {3}%" -f $r.Name, $r.Id, (Format-Bytes $r.RamBytes), $r.CpuPct))
        }
        [void]$lines.Add("")
        [void]$lines.Add("## PC Pilot suggestions at export")
        [void]$lines.Add("")
        foreach ($s in $script:LastSuggestions) { [void]$lines.Add(("- {0}" -f $s)) }
        [void]$lines.Add("")
        [void]$lines.Add("## Time series (CSV)")
        [void]$lines.Add("")
        [void]$lines.Add('```csv')
        [void]$lines.Add("timestamp,cpu_pct,ram_pct,disk_free_pct,per_core_cpu_pct,top_cpu_processes,top_ram_processes,disk_busy_pct,network_kbs,gpu_3d_pct")
        foreach ($h in $script:History) {
            [void]$lines.Add(("{0},{1},{2},{3},{4},{5},{6},{7},{8},{9}" -f $h.Time.ToString("yyyy-MM-dd HH:mm:ss"), $h.CpuPct, $h.RamPct, $h.DiskFreePct, $h.CoreStr, $h.TopCpu, $h.TopRam, $h.DiskPct, $h.NetKBs, $h.GpuPct))
        }
        [void]$lines.Add('```')
        [void]$lines.Add("")
        [void]$lines.Add("## Recent PC Pilot action log")
        [void]$lines.Add("")
        if (Test-Path $script:LogPath) {
            foreach ($l in (Get-Content -Path $script:LogPath -Tail 30)) { [void]$lines.Add($l) }
        } else {
            [void]$lines.Add("(no actions logged yet)")
        }
        $path = Join-Path $PSScriptRoot ("pc-pilot-export-{0}.md" -f (Get-Date -Format "yyyyMMdd-HHmmss"))
        ($lines -join "`r`n") | Out-File -FilePath $path -Encoding ASCII
        Show-Log ("Exported performance file for AI analysis: {0}" -f $path)
        [System.Windows.Forms.MessageBox]::Show(("Saved:`r`n{0}`r`n`r`nUpload that file to the AI you want to analyze it." -f $path), "PC Pilot - Export for AI")
    } finally {
        $script:InAction = $false
    }
}

$btnRefresh.Add_Click({ Refresh-Pilot })

$btnExport.Add_Click({ Export-ForAI })

$btnEnd.Add_Click({
    $row = Get-SelectedRow
    if ($null -eq $row) { Show-NoSelection "End Selected"; return }
    if (Test-Protected $row) {
        Show-Log ("BLOCKED: {0} (PID {1}) is on the protected list and cannot be ended here." -f $row.Name, $row.Id)
        [System.Windows.Forms.MessageBox]::Show(("{0} is protected - Windows or your remote session needs it. PC Pilot will not end it." -f $row.Name), "PC Pilot")
        return
    }
    if (Confirm-Action ("End {0} (PID {1}) now?`r`n`r`nAny unsaved work inside it will be lost." -f $row.Name, $row.Id)) {
        try {
            Stop-Process -Id $row.Id -Force -ErrorAction Stop
            Show-Log ("Ended {0} (PID {1})." -f $row.Name, $row.Id)
        } catch {
            Show-Log ("Could not end {0} (PID {1}) - it may need Administrator. Try running PC Pilot as Administrator." -f $row.Name, $row.Id)
        }
        Refresh-Pilot
    }
})

$btnEndAll.Add_Click({
    $row = Get-SelectedRow
    if ($null -eq $row) { Show-NoSelection "End All Of Name"; return }
    $targets = @(Get-Process -Name $row.Name | Where-Object { $_.Id -ne $PID -and $_.Id -gt 4 })
    if ($targets.Count -eq 0) { Show-Log ("No endable copies of {0} found." -f $row.Name); return }
    if ($script:ProtectedNames -contains $row.Name.ToLower()) {
        Show-Log ("BLOCKED: {0} is on the protected list." -f $row.Name)
        [System.Windows.Forms.MessageBox]::Show(("{0} is protected and cannot be ended here." -f $row.Name), "PC Pilot")
        return
    }
    if (Confirm-Action ("End ALL {0} copies of {1} now?`r`n`r`nAny unsaved work inside them will be lost." -f $targets.Count, $row.Name)) {
        $done = 0
        foreach ($t in $targets) {
            try { Stop-Process -Id $t.Id -Force -ErrorAction Stop; $done++ } catch { }
        }
        Show-Log ("Ended {0} of {1} copies of {2}." -f $done, $targets.Count, $row.Name)
        Refresh-Pilot
    }
})

$btnLower.Add_Click({
    $row = Get-SelectedRow
    if ($null -eq $row) { Show-NoSelection "Lower Priority"; return }
    if (Test-Protected $row) { Show-Log ("BLOCKED: {0} is protected." -f $row.Name); return }
    try {
        $p = Get-Process -Id $row.Id -ErrorAction Stop
        $p.PriorityClass = "BelowNormal"
        Show-Log ("Lowered priority of {0} (PID {1}) to Below Normal. It stays open; Windows just feeds it after other work." -f $row.Name, $row.Id)
    } catch {
        Show-Log ("Could not change priority for {0} - it may need Administrator." -f $row.Name)
    }
})

$btnTemp.Add_Click({
    $before = Get-TempBytes
    if ($before -lt 1MB) { Show-Log "Clean Temp: nothing old enough to clean."; return }
    if (Confirm-Action ("Delete {0} of Temp files older than one day?`r`n`r`nFiles in use are skipped. This cannot be undone." -f (Format-Bytes $before))) {
        $cutoff = (Get-Date).AddDays(-1)
        foreach ($f in (Get-ChildItem -Path $env:TEMP -Recurse -File -Force)) {
            if ($f.LastWriteTime -lt $cutoff) { Remove-Item $f.FullName -Force -ErrorAction SilentlyContinue }
        }
        foreach ($d in (Get-ChildItem -Path $env:TEMP -Recurse -Directory -Force | Sort-Object FullName -Descending)) {
            if ((Get-ChildItem $d.FullName -Force | Measure-Object).Count -eq 0) { Remove-Item $d.FullName -Force -ErrorAction SilentlyContinue }
        }
        $after = Get-TempBytes
        $script:CachedTempBytes = $after
        $script:SlowStatsAt = Get-Date
        Show-Log ("Clean Temp done: reclaimed about {0}." -f (Format-Bytes ($before - $after)))
        Refresh-Pilot
    }
})

$btnRecycle.Add_Click({
    if (Confirm-Action "Empty the Recycle Bin on all drives?`r`n`r`nThis cannot be undone.") {
        try {
            Clear-RecycleBin -Force -ErrorAction Stop
            Show-Log "Recycle Bin emptied."
        } catch {
            Show-Log "Recycle Bin was already empty, or Windows refused - nothing was changed."
        }
        Refresh-Pilot
    }
})

$btnStartup.Add_Click({
    Start-Process "ms-settings:startupapps"
    Show-Log "Opened Windows Startup Apps settings. Turning an app off there is the safe way to stop it launching at sign-in."
})

$btnTaskMgr.Add_Click({
    Start-Process "taskmgr"
    Show-Log "Opened Task Manager."
})

$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 5000
$timer.Add_Tick({ Refresh-Pilot })

$form.Add_Resize({ Set-ChartHeight })

$form.Add_Shown({
    $null = Get-ProcessRows
    Init-CpuCounters
    Init-ExtraCounters
    Init-ChartSeries
    Set-ChartHeight
    Refresh-Pilot
    $timer.Start()
    Show-Log ("PC Pilot v{0} started on {1}. Protected processes cannot be ended from here. Nothing happens without your click and confirmation." -f $script:PilotVersion, $env:COMPUTERNAME)
})

[void]$form.ShowDialog()
