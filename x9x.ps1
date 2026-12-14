<#
.SYNOPSIS
    X9X — Control Center • Toolbox (Standalone PowerShell Edition for irm | iex)
.DESCRIPTION
    Self-contained Windows System Optimizer with cosmic HUD UI.
    Launch via: irm <RAW_URL_TO_x9x.ps1> | iex
    License Key: X9X
#>

function Start-X9X {
    [CmdletBinding()]
    param()

    $ErrorActionPreference = "SilentlyContinue"
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

    $DataDir = Join-Path $env:LOCALAPPDATA "X9X"
    New-Item -ItemType Directory -Path $DataDir -Force | Out-Null
    $ConfigFile = Join-Path $DataDir "config.json"
    $BackupFile = Join-Path $DataDir "backup_state.json"

    function Test-IsAdmin {
        $p = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
        return $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    }

    # Auto-elevate to Administrator for full Windows tweaking capability
    if (-not (Test-IsAdmin) -and -not $env:X9X_NO_ELEVATE) {
        try {
            $RunnerPath = Join-Path $DataDir "x9x-elevated.ps1"
            $ScriptBody = "function Start-X9X {`r`n${function:Start-X9X}`r`n}`r`nStart-X9X`r`n"
            [System.IO.File]::WriteAllText($RunnerPath, $ScriptBody, (New-Object System.Text.UTF8Encoding($true)))
            Start-Process -FilePath "powershell.exe" -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$RunnerPath`"" -ErrorAction Stop
            return
        } catch {
            Write-Host "[X9X] Running without Administrator privileges (some system tweaks require Admin)." -ForegroundColor Yellow
        }
    }

    # Load P/Invoke for RAM Working Set trimming
    if (-not ("X9X.NativeMemory" -as [type])) {
        Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
namespace X9X {
    public static class NativeMemory {
        [DllImport("psapi.dll", SetLastError = true)]
        public static extern bool EmptyWorkingSet(IntPtr hProcess);
    }
}
"@ -ErrorAction SilentlyContinue
    }

    $LicenseKey = "X9X"
    $ProtectedProcesses = @(
        "system", "system idle process", "registry", "smss", "csrss", "wininit",
        "services", "lsass", "svchost", "winlogon", "fontdrvhost", "dwm",
        "explorer", "sihost", "taskhostw", "ctfmon", "audiodg", "spoolsv",
        "securityhealthservice", "msmpeng", "powershell", "pwsh", "conhost",
        "msedgewebview2"
    )

    $ManagedServices = @(
        @{ name = "SysMain"; label_en = "SysMain (Superfetch)"; label_th = "SysMain (Superfetch)"; desc_en = "Preloads frequently used apps into RAM; disabling can reduce disk/RAM spikes."; desc_th = "โหลดแอปล่วงหน้าเข้า RAM การปิดอาจช่วยลดการใช้ Disk/RAM ที่ไม่จำเป็น" },
        @{ name = "DiagTrack"; label_en = "Connected User Experiences & Telemetry"; label_th = "Telemetry & การเก็บข้อมูลผู้ใช้ (DiagTrack)"; desc_en = "Collects and sends Windows diagnostic telemetry in the background."; desc_th = "บริการส่งข้อมูลวิเคราะห์และ Telemetry เบื้องหลังของ Windows" },
        @{ name = "WSearch"; label_en = "Windows Search Indexing"; label_th = "Windows Search Indexing"; desc_en = "Continuously indexes files on disk; disabling lowers background disk & CPU usage."; desc_th = "จัดทำดัชนีไฟล์ตลอดเวลา การปิดช่วยลดภาระ Disk และ CPU เบื้องหลัง" },
        @{ name = "MapsBroker"; label_en = "Downloaded Maps Manager"; label_th = "Downloaded Maps Manager"; desc_en = "Manages offline map downloads; rarely needed on desktop PCs."; desc_th = "จัดการแผนที่ออฟไลน์ ไม่จำเป็นสำหรับเครื่องพีซีทั่วไป" },
        @{ name = "WerSvc"; label_en = "Windows Error Reporting Service"; label_th = "Windows Error Reporting (WerSvc)"; desc_en = "Reports application crashes in the background."; desc_th = "ส่งรายงานข้อผิดพลาดของโปรแกรมเบื้องหลัง" },
        @{ name = "Fax"; label_en = "Windows Fax Service"; label_th = "Windows Fax Service"; desc_en = "Legacy fax support service."; desc_th = "บริการส่งแฟกซ์แบบเก่าที่ไม่ได้ใช้งาน" },
        @{ name = "RetailDemo"; label_en = "Retail Demo Service"; label_th = "Retail Demo Service"; desc_en = "Store display demo mode service."; desc_th = "โหมดสาธิตสำหรับเครื่องหน้าร้าน" },
        @{ name = "dmwappushservice"; label_en = "WAP Push Message Routing"; label_th = "WAP Push Message Routing"; desc_en = "Telemetry/MDM push routing service."; desc_th = "บริการรับส่งข้อความ Push/Telemetry ของระบบ" }
    )

    # -----------------------------------------------------------------------
    # Helpers: Config, Backup & Registry
    # -----------------------------------------------------------------------
    function Get-X9XConfig {
        if (Test-Path $ConfigFile) {
            try {
                return (Get-Content $ConfigFile -Raw -Encoding UTF8 | ConvertFrom-Json)
            } catch {}
        }
        return [pscustomobject]@{ remember_pc = $false; language = "th"; unlocked_hwid = "" }
    }

    function Save-X9XConfig($Updates) {
        $cfg = Get-X9XConfig
        foreach ($k in $Updates.Keys) {
            if ($cfg.PSObject.Properties[$k]) {
                $cfg.$k = $Updates[$k]
            } else {
                $cfg | Add-Member -NotePropertyName $k -NotePropertyValue $Updates[$k] -Force
            }
        }
        $json = $cfg | ConvertTo-Json -Depth 6
        [System.IO.File]::WriteAllText($ConfigFile, $json, (New-Object System.Text.UTF8Encoding($false)))
        return $cfg
    }

    function Get-X9XBackups {
        if (Test-Path $BackupFile) {
            try {
                $raw = Get-Content $BackupFile -Raw -Encoding UTF8
                $obj = $raw | ConvertFrom-Json
                if (-not $obj.tweaks) { $obj | Add-Member -NotePropertyName "tweaks" -NotePropertyValue ([pscustomobject]@{}) -Force }
                if (-not $obj.history) { $obj | Add-Member -NotePropertyName "history" -NotePropertyValue @() -Force }
                return $obj
            } catch {}
        }
        return [pscustomobject]@{ tweaks = [pscustomobject]@{}; history = @() }
    }

    function Save-X9XBackups($Obj) {
        $json = $Obj | ConvertTo-Json -Depth 12
        [System.IO.File]::WriteAllText($BackupFile, $json, (New-Object System.Text.UTF8Encoding($false)))
    }

    function Add-X9XHistory([string]$Action, [string]$Detail, [bool]$Ok = $true) {
        $b = Get-X9XBackups
        $entry = [pscustomobject]@{
            time   = (Get-Date -Format "HH:mm:ss")
            action = $Action
            detail = $Detail
            ok     = $Ok
        }
        $hist = @($entry) + @($b.history)
        if ($hist.Count -gt 80) { $hist = $hist[0..79] }
        $b.history = $hist
        Save-X9XBackups $b
    }

    function ConvertTo-HivePath([string]$Hive, [string]$Subkey) {
        $prefix = if ($Hive -eq "HKCU") { "HKCU:" } else { "HKLM:" }
        return "$prefix\$Subkey"
    }

    function Read-RegSnapshot([string]$Hive, [string]$Subkey, [string]$Name) {
        $base = if ($Hive -eq "HKCU") { [Microsoft.Win32.Registry]::CurrentUser } else { [Microsoft.Win32.Registry]::LocalMachine }
        try {
            $k = $base.OpenSubKey($Subkey, $false)
            if ($null -eq $k) { return [pscustomobject]@{ existed = $false; kind = $null; value = $null } }
            $val = $k.GetValue($Name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
            if ($null -eq $val) {
                $k.Close()
                return [pscustomobject]@{ existed = $false; kind = $null; value = $null }
            }
            $kind = $k.GetValueKind($Name).ToString()
            $k.Close()
            if ($val -is [byte[]]) { $val = @($val | ForEach-Object { [int]$_ }) }
            return [pscustomobject]@{ existed = $true; kind = $kind; value = $val }
        } catch {
            return [pscustomobject]@{ existed = $false; kind = $null; value = $null }
        }
    }

    function Write-RegValue([string]$Hive, [string]$Subkey, [string]$Name, [string]$Kind, $Value) {
        $base = if ($Hive -eq "HKCU") { [Microsoft.Win32.Registry]::CurrentUser } else { [Microsoft.Win32.Registry]::LocalMachine }
        $k = $base.CreateSubKey($Subkey, $true)
        try {
            $rk = [Microsoft.Win32.RegistryValueKind]::$Kind
            if ($Kind -eq "Binary" -and $Value -is [System.Collections.IEnumerable] -and -not ($Value -is [byte[]])) {
                $Value = [byte[]]@($Value | ForEach-Object { [byte]$_ })
            }
            if ($Kind -eq "DWord") {
                $u32 = [uint32]([int64]$Value -band 0xFFFFFFFF)
                $Value = [System.BitConverter]::ToInt32([System.BitConverter]::GetBytes($u32), 0)
            }
            $k.SetValue($Name, $Value, $rk)
        } finally {
            $k.Close()
        }
    }

    function Remove-RegValue([string]$Hive, [string]$Subkey, [string]$Name) {
        $base = if ($Hive -eq "HKCU") { [Microsoft.Win32.Registry]::CurrentUser } else { [Microsoft.Win32.Registry]::LocalMachine }
        try {
            $k = $base.OpenSubKey($Subkey, $true)
            if ($null -ne $k) {
                $k.DeleteValue($Name, $false)
                $k.Close()
            }
        } catch {}
    }

    function Ensure-TweakBackup([string]$TweakId, [string]$Category, [string]$Title) {
        $b = Get-X9XBackups
        if (-not $b.tweaks.PSObject.Properties[$TweakId]) {
            $entry = [pscustomobject]@{
                id        = $TweakId
                category  = $Category
                title     = $Title
                timestamp = (Get-Date -Format "yyyy-MM-ddTHH:mm:ss")
                registry  = @()
                commands  = [pscustomobject]@{}
                active    = $true
            }
            $b.tweaks | Add-Member -NotePropertyName $TweakId -NotePropertyValue $entry -Force
        } else {
            $b.tweaks.$TweakId.active = $true
            $b.tweaks.$TweakId.timestamp = (Get-Date -Format "yyyy-MM-ddTHH:mm:ss")
        }
        Save-X9XBackups $b
    }

    function Backup-RegEntries([string]$TweakId, [string]$Category, [string]$Title, $Entries) {
        Ensure-TweakBackup $TweakId $Category $Title
        $b = Get-X9XBackups
        $tw = $b.tweaks.$TweakId
        $existing = @{}
        foreach ($r in @($tw.registry)) {
            $existing["$($r.hive)|$($r.subkey)|$($r.name)"] = $true
        }
        $list = [System.Collections.ArrayList]@($tw.registry)
        foreach ($e in $Entries) {
            $k = "$($e.hive)|$($e.subkey)|$($e.name)"
            if ($existing.ContainsKey($k)) { continue }
            $snap = Read-RegSnapshot $e.hive $e.subkey $e.name
            [void]$list.Add([pscustomobject]@{
                hive    = $e.hive
                subkey  = $e.subkey
                name    = $e.name
                existed = $snap.existed
                kind    = $snap.kind
                value   = $snap.value
            })
            $existing[$k] = $true
        }
        $tw.registry = @($list)
        Save-X9XBackups $b
    }

    function Backup-CommandState([string]$TweakId, [string]$Category, [string]$Title, [string]$StateKey, $StateVal) {
        Ensure-TweakBackup $TweakId $Category $Title
        $b = Get-X9XBackups
        $cmds = $b.tweaks.$TweakId.commands
        if (-not $cmds.PSObject.Properties[$StateKey]) {
            $cmds | Add-Member -NotePropertyName $StateKey -NotePropertyValue $StateVal -Force
        }
        Save-X9XBackups $b
    }

    function Get-BackupSummary {
        $b = Get-X9XBackups
        $items = @()
        foreach ($prop in $b.tweaks.PSObject.Properties) {
            $it = $prop.Value
            if ($it.active -eq $false) { continue }
            $cmdKeys = @($it.commands.PSObject.Properties | ForEach-Object { $_.Name })
            $items += [pscustomobject]@{
                id        = $it.id
                category  = $it.category
                title     = $it.title
                timestamp = $it.timestamp
                reg_count = @($it.registry).Count
                cmd_keys  = $cmdKeys
            }
        }
        return [pscustomobject]@{
            active_count = $items.Count
            items        = @($items)
            history      = @($b.history | Select-Object -First 25)
        }
    }

    # -----------------------------------------------------------------------
    # System Telemetry
    # -----------------------------------------------------------------------
    function Get-HWID {
        $snap = Read-RegSnapshot "HKLM" "SOFTWARE\Microsoft\Cryptography" "MachineGuid"
        $seed = if ($snap.value) { [string]$snap.value } else { $env:COMPUTERNAME }
        $sha = [System.Security.Cryptography.SHA256]::Create()
        $bytes = $sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($seed))
        $hex = ([BitConverter]::ToString($bytes) -replace "-", "").ToUpper()
        return "$($hex.Substring(0,8))-$($hex.Substring(8,8))"
    }

    function Get-ActivePowerPlan {
        $out = (& powercfg /getactivescheme 2>$null) -join " "
        if ($out -match "([0-9a-fA-F\-]{36})\s*\((.+?)\)") {
            return [pscustomobject]@{ guid = $Matches[1].ToLower(); name = $Matches[2].Trim() }
        }
        return [pscustomobject]@{ guid = ""; name = "Unknown" }
    }

    function Get-ActiveAdapter {
        $nic = Get-NetAdapter | Where-Object { $_.Status -eq "Up" -and -not $_.Virtual } | Select-Object -First 1
        if (-not $nic) { $nic = Get-NetAdapter | Where-Object { $_.Status -eq "Up" } | Select-Object -First 1 }
        if ($nic) {
            $dns = @((Get-DnsClientServerAddress -InterfaceIndex $nic.InterfaceIndex -AddressFamily IPv4).ServerAddresses)
            return [pscustomobject]@{
                name  = $nic.Name
                desc  = $nic.InterfaceDescription
                index = $nic.InterfaceIndex
                speed = $nic.LinkSpeed
                dns   = $dns
            }
        }
        return [pscustomobject]@{ name = "Network Adapter"; desc = "Unknown"; index = $null; speed = "-"; dns = @() }
    }

    function Get-FullTelemetry([bool]$IncludePing = $false) {
        $cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
        $os = Get-CimInstance Win32_OperatingSystem | Select-Object -First 1
        $totalGb = [math]::Round(($os.TotalVisibleMemorySize * 1KB) / 1GB, 2)
        $freeGb = [math]::Round(($os.FreePhysicalMemory * 1KB) / 1GB, 2)
        $usedGb = [math]::Round($totalGb - $freeGb, 2)
        $ramPct = if ($totalGb -gt 0) { [math]::Round(($usedGb / $totalGb) * 100, 1) } else { 0 }

        # GPU
        $gpuName = "Standard Display Adapter"; $gpuDriver = "-"; $vramGb = 0.0; $gpuPct = $null; $gpuTemp = $null
        $nvOut = (& nvidia-smi --query-gpu=name,driver_version,memory.total,utilization.gpu,temperature.gpu --format=csv,noheader,nounits 2>$null)
        if ($LASTEXITCODE -eq 0 -and $nvOut) {
            $p = ($nvOut | Select-Object -First 1) -split ","
            if ($p.Count -ge 5) {
                $gpuName = $p[0].Trim()
                $gpuDriver = $p[1].Trim()
                $vramGb = [math]::Round(([double]$p[2].Trim()) / 1024.0, 1)
                $gpuPct = [math]::Round([double]$p[3].Trim(), 1)
                $gpuTemp = [math]::Round([double]$p[4].Trim(), 1)
            }
        } else {
            $vc = Get-CimInstance Win32_VideoController | Select-Object -First 1
            if ($vc) {
                $gpuName = $vc.Name
                $gpuDriver = $vc.DriverVersion
                if ($vc.AdapterRAM -gt 0) { $vramGb = [math]::Round($vc.AdapterRAM / 1GB, 1) }
            }
            try {
                $samples = (Get-Counter '\GPU Engine(*engtype_3D)\Utilization Percentage' -ErrorAction Stop).CounterSamples
                $sum = ($samples | Measure-Object -Property CookedValue -Sum).Sum
                $gpuPct = [math]::Min(100, [math]::Round($sum, 1))
            } catch {}
        }

        $adapter = Get-ActiveAdapter
        $pingMs = $null
        if ($IncludePing) {
            $pingOut = (& ping -n 1 -w 850 1.1.1.1 2>$null) -join " "
            if ($pingOut -match "(?:time|temps|Zeit)[=<]\s*(\d+)\s*ms") { $pingMs = [double]$Matches[1] }
            elseif ($pingOut -match "<1ms") { $pingMs = 1.0 }
        }

        $plan = Get-ActivePowerPlan
        $planLower = $plan.name.ToLower()
        $isHighPerf = ($planLower -match "high|ultimate|สูงสุด")

        $throttling = (Read-RegSnapshot "HKLM" "SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile" "NetworkThrottlingIndex").value
        $prioSep = (Read-RegSnapshot "HKLM" "SYSTEM\CurrentControlSet\Control\PriorityControl" "Win32PrioritySeparation").value
        $gameGpu = (Read-RegSnapshot "HKLM" "SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile\Tasks\Games" "GPU Priority").value
        $hags = (Read-RegSnapshot "HKLM" "SYSTEM\CurrentControlSet\Control\GraphicsDrivers" "HwSchMode").value
        $gamemode = (Read-RegSnapshot "HKCU" "Software\Microsoft\GameBar" "AutoGameModeEnabled").value
        $nvPre = Read-RegSnapshot "HKLM" "SYSTEM\CurrentControlSet\Control\GraphicsDrivers\Scheduler" "EnablePreemption"
        $bgApps = (Read-RegSnapshot "HKCU" "Software\Microsoft\Windows\CurrentVersion\BackgroundAccessApplications" "GlobalUserDisabled").value
        $stDelay = Read-RegSnapshot "HKCU" "Software\Microsoft\Windows\CurrentVersion\Explorer\Serialize" "StartupDelayInMSec"
        $telem = Read-RegSnapshot "HKLM" "SOFTWARE\Policies\Microsoft\Windows\DataCollection" "AllowTelemetry"

        return [pscustomobject]@{
            admin = (Test-IsAdmin)
            hwid  = (Get-HWID)
            cpu   = [pscustomobject]@{
                name       = ($cpu.Name -replace "\s+", " ").Trim()
                percent    = [math]::Round([double]($cpu.LoadPercentage), 1)
                per_core   = @()
                cores      = [int]$cpu.NumberOfCores
                threads    = [int]$cpu.NumberOfLogicalProcessors
                mhz        = [int]$cpu.CurrentClockSpeed
                power_plan = $plan
            }
            ram   = [pscustomobject]@{
                total_gb = $totalGb
                used_gb  = $usedGb
                free_gb  = $freeGb
                percent  = $ramPct
            }
            gpu   = [pscustomobject]@{
                name    = $gpuName
                driver  = $gpuDriver
                vram_gb = $vramGb
                percent = $gpuPct
                temp_c  = $gpuTemp
            }
            network = [pscustomobject]@{
                adapter = $adapter
                ping_ms = $pingMs
            }
            tweaks = [pscustomobject]@{
                net_latency        = ($throttling -eq -1 -or $throttling -eq 4294967295)
                cpu_powerplan      = $isHighPerf
                cpu_powerplan_name = $plan.name
                cpu_scheduling     = ($prioSep -eq 38)
                cpu_game_priority  = ($gameGpu -eq 8)
                gpu_nvidia         = ($nvPre.existed -and $nvPre.value -eq 0)
                gpu_hags           = ($hags -eq 2)
                gpu_gamemode       = ($gamemode -eq 1)
                win_bg_apps        = ($bgApps -eq 1)
                win_startup        = ($stDelay.existed -and $stDelay.value -eq 0)
                win_reduce_bg      = ($telem.existed -and $telem.value -eq 0)
            }
        }
    }

    function Get-X9XProcesses {
        $list = Get-Process | Sort-Object WorkingSet64 -Descending | Select-Object -First 45
        $out = @()
        foreach ($p in $list) {
            $lname = $p.ProcessName.ToLower()
            $isProt = ($p.Id -le 4) -or ($ProtectedProcesses -contains $lname)
            $out += [pscustomobject]@{
                pid       = $p.Id
                name      = "$($p.ProcessName).exe"
                mem_mb    = [math]::Round($p.WorkingSet64 / 1MB, 1)
                protected = $isProt
            }
        }
        return @($out)
    }

    function Get-X9XStartupApps {
        $apps = @()
        $locs = @(
            @{ hive = "HKCU"; run = "Software\Microsoft\Windows\CurrentVersion\Run"; app = "Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run" },
            @{ hive = "HKLM"; run = "SOFTWARE\Microsoft\Windows\CurrentVersion\Run"; app = "SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run" }
        )
        foreach ($loc in $locs) {
            $base = if ($loc.hive -eq "HKCU") { [Microsoft.Win32.Registry]::CurrentUser } else { [Microsoft.Win32.Registry]::LocalMachine }
            try {
                $k = $base.OpenSubKey($loc.run, $false)
                if ($null -eq $k) { continue }
                foreach ($name in $k.GetValueNames()) {
                    $cmd = [string]$k.GetValue($name, "")
                    $snap = Read-RegSnapshot $loc.hive $loc.app $name
                    $enabled = $true
                    if ($snap.existed -and $snap.value -and $snap.value.Count -gt 0) {
                        $enabled = ($snap.value[0] -eq 2 -or $snap.value[0] -eq 6)
                    }
                    $apps += [pscustomobject]@{
                        id      = "$($loc.hive):$name"
                        hive    = $loc.hive
                        name    = $name
                        command = $cmd
                        enabled = $enabled
                    }
                }
                $k.Close()
            } catch {}
        }
        return @($apps)
    }

    function Get-X9XServices {
        $out = @()
        foreach ($meta in $ManagedServices) {
            $svc = Get-Service -Name $meta.name -ErrorAction SilentlyContinue
            $out += [pscustomobject]@{
                name       = $meta.name
                label_en   = $meta.label_en
                label_th   = $meta.label_th
                desc_en    = $meta.desc_en
                desc_th    = $meta.desc_th
                status     = if ($svc) { $svc.Status.ToString() } else { "NotFound" }
                start_type = if ($svc) { $svc.StartType.ToString() } else { "Unknown" }
            }
        }
        return @($out)
    }

    # -----------------------------------------------------------------------
    # Optimization & Restore Actions
    # -----------------------------------------------------------------------
    function Find-TcpipInterfaces {
        $base = "SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces"
        $list = @()
        try {
            $root = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($base, $false)
            if ($null -ne $root) {
                foreach ($name in $root.GetSubKeyNames()) {
                    $full = "$base\$name"
                    $ip = (Read-RegSnapshot "HKLM" $full "IPAddress").value
                    $dhcp = (Read-RegSnapshot "HKLM" $full "DhcpIPAddress").value
                    $hasIp = @($ip | Where-Object { $_ -and $_ -ne "0.0.0.0" }).Count -gt 0
                    if ($hasIp -or ($dhcp -and ($dhcp -ne "0.0.0.0"))) {
                        $list += $full
                    }
                }
                $root.Close()
            }
        } catch {}
        return @($list)
    }

    function Invoke-Tweak([string]$Action, $Body) {
        switch ($Action) {
            "net_tcpip" {
                $targets = @(
                    @{ hive = "HKLM"; subkey = "SYSTEM\CurrentControlSet\Services\Tcpip\Parameters"; name = "DefaultTTL" },
                    @{ hive = "HKLM"; subkey = "SYSTEM\CurrentControlSet\Services\Tcpip\Parameters"; name = "MaxUserPort" },
                    @{ hive = "HKLM"; subkey = "SYSTEM\CurrentControlSet\Services\Tcpip\Parameters"; name = "TcpTimedWaitDelay" },
                    @{ hive = "HKLM"; subkey = "SYSTEM\CurrentControlSet\Services\Tcpip\Parameters"; name = "EnablePMTUDiscovery" }
                )
                Backup-RegEntries "net_tcpip" "network" "TCP/IP Optimization" $targets
                Backup-CommandState "net_tcpip" "network" "TCP/IP Optimization" "tcp_global_applied" $true
                & netsh int tcp set global autotuninglevel=normal | Out-Null
                & netsh int tcp set global rss=enabled | Out-Null
                & netsh int tcp set global ecncapability=disabled | Out-Null
                & netsh int tcp set global timestamps=disabled | Out-Null
                try {
                    Write-RegValue "HKLM" "SYSTEM\CurrentControlSet\Services\Tcpip\Parameters" "DefaultTTL" "DWord" 64
                    Write-RegValue "HKLM" "SYSTEM\CurrentControlSet\Services\Tcpip\Parameters" "MaxUserPort" "DWord" 65534
                    Write-RegValue "HKLM" "SYSTEM\CurrentControlSet\Services\Tcpip\Parameters" "TcpTimedWaitDelay" "DWord" 30
                    Write-RegValue "HKLM" "SYSTEM\CurrentControlSet\Services\Tcpip\Parameters" "EnablePMTUDiscovery" "DWord" 1
                    Add-X9XHistory "Network TCP/IP" "TCP/IP optimized successfully." $true
                    return @{ ok = $true; message = "TCP/IP optimized successfully." }
                } catch {
                    return @{ ok = $false; message = "Requires Administrator privileges: $($_.Exception.Message)" }
                }
            }
            "net_dns" {
                $preset = if ($Body.preset) { [string]$Body.preset } else { "cloudflare" }
                $adapter = Get-ActiveAdapter
                if ($null -eq $adapter.index) { return @{ ok = $false; message = "No active network adapter found." } }
                Backup-CommandState "net_dns" "network" "DNS Optimization" "original_dns" ([pscustomobject]@{
                    index   = $adapter.index
                    name    = $adapter.name
                    servers = @($adapter.dns)
                })
                try {
                    if ($preset -eq "auto") {
                        Set-DnsClientServerAddress -InterfaceIndex $adapter.index -ResetServerAddresses -ErrorAction Stop
                        & ipconfig /flushdns | Out-Null
                        Add-X9XHistory "Network DNS" "DNS reset to Auto (DHCP)." $true
                        return @{ ok = $true; message = "DNS reset to Automatic (DHCP)." }
                    }
                    $dnsMap = @{
                        cloudflare = @("1.1.1.1", "1.0.0.1")
                        google     = @("8.8.8.8", "8.8.4.4")
                        quad9      = @("9.9.9.9", "149.112.112.112")
                    }
                    $servers = if ($dnsMap.ContainsKey($preset)) { $dnsMap[$preset] } else { $dnsMap["cloudflare"] }
                    Set-DnsClientServerAddress -InterfaceIndex $adapter.index -ServerAddresses $servers -ErrorAction Stop
                    & ipconfig /flushdns | Out-Null
                    $msg = "DNS set to $($preset.ToUpper()) ($($servers -join ', ')) on $($adapter.name)."
                    Add-X9XHistory "Network DNS" $msg $true
                    return @{ ok = $true; message = $msg }
                } catch {
                    return @{ ok = $false; message = "Failed to change DNS (Run as Admin): $($_.Exception.Message)" }
                }
            }
            "net_adapter" {
                $adapter = Get-ActiveAdapter
                if (-not $adapter.name) { return @{ ok = $false; message = "No active adapter found." } }
                $pm = Get-NetAdapterPowerManagement -Name $adapter.name -ErrorAction SilentlyContinue
                $adv = @(Get-NetAdapterAdvancedProperty -Name $adapter.name -ErrorAction SilentlyContinue |
                    Where-Object { $_.RegistryKeyword -match "EEE|Green|PowerSaving|WakeOnMagicPacket" } |
                    Select-Object RegistryKeyword, RegistryValue)
                Backup-CommandState "net_adapter" "network" "Network Adapter Optimization" "adapter_state" ([pscustomobject]@{
                    name = $adapter.name
                    adv  = $adv
                })
                try {
                    Disable-NetAdapterPowerManagement -Name $adapter.name -ErrorAction SilentlyContinue
                    foreach ($p in $adv) {
                        Set-NetAdapterAdvancedProperty -Name $adapter.name -RegistryKeyword $p.RegistryKeyword -RegistryValue 0 -NoRestart -ErrorAction SilentlyContinue
                    }
                    $msg = "Network adapter '$($adapter.name)' power-saving features disabled."
                    Add-X9XHistory "Network Adapter" $msg $true
                    return @{ ok = $true; message = $msg }
                } catch {
                    return @{ ok = $false; message = "Adapter tweak requires Admin." }
                }
            }
            "net_latency" {
                $mm = "SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile"
                $targets = @(
                    @{ hive = "HKLM"; subkey = $mm; name = "NetworkThrottlingIndex" },
                    @{ hive = "HKLM"; subkey = $mm; name = "SystemResponsiveness" }
                )
                $ifaces = Find-TcpipInterfaces
                foreach ($ifc in $ifaces) {
                    $targets += @{ hive = "HKLM"; subkey = $ifc; name = "TcpAckFrequency" }
                    $targets += @{ hive = "HKLM"; subkey = $ifc; name = "TCPNoDelay" }
                }
                Backup-RegEntries "net_latency" "network" "Reduce Network Latency" $targets
                try {
                    Write-RegValue "HKLM" $mm "NetworkThrottlingIndex" "DWord" 0xFFFFFFFF
                    Write-RegValue "HKLM" $mm "SystemResponsiveness" "DWord" 0
                    foreach ($ifc in $ifaces) {
                        Write-RegValue "HKLM" $ifc "TcpAckFrequency" "DWord" 1
                        Write-RegValue "HKLM" $ifc "TCPNoDelay" "DWord" 1
                    }
                    $msg = "Network latency tweaks applied ($($ifaces.Count) interface(s))."
                    Add-X9XHistory "Network Latency" $msg $true
                    return @{ ok = $true; message = $msg }
                } catch {
                    return @{ ok = $false; message = "Failed (Run as Admin): $($_.Exception.Message)" }
                }
            }
            "cpu_powerplan" {
                $mode = if ($Body.mode) { [string]$Body.mode } else { "high" }
                $cur = Get-ActivePowerPlan
                if ($cur.guid) {
                    Backup-CommandState "cpu_powerplan" "cpu" "CPU Power Plan" "original_guid" $cur.guid
                }
                $schemes = @{
                    ultimate = "e9a42b02-d5df-448d-aa00-03f14749eb61"
                    high     = "8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c"
                    balanced = "381b4222-f694-41f0-9685-ff5bb260df2e"
                }
                $guid = if ($schemes.ContainsKey($mode)) { $schemes[$mode] } else { $schemes["high"] }
                if ($mode -eq "ultimate") {
                    $listed = (& powercfg /list 2>$null) -join "`n"
                    if ($listed.ToLower() -notmatch $guid) {
                        $dup = (& powercfg -duplicatescheme $guid 2>$null) -join " "
                        if ($dup -match "([0-9a-fA-F\-]{36})") { $guid = $Matches[1] }
                    }
                }
                & powercfg /setactive $guid | Out-Null
                $newPlan = Get-ActivePowerPlan
                $msg = "Power Plan set to: $($newPlan.name)"
                Add-X9XHistory "CPU Power Plan" $msg ($LASTEXITCODE -eq 0)
                return @{ ok = ($LASTEXITCODE -eq 0); message = $msg }
            }
            "cpu_scheduling" {
                $pk = "SYSTEM\CurrentControlSet\Control\PriorityControl"
                Backup-RegEntries "cpu_scheduling" "cpu" "CPU Scheduling Optimization" @(@{ hive = "HKLM"; subkey = $pk; name = "Win32PrioritySeparation" })
                Backup-CommandState "cpu_scheduling" "cpu" "CPU Scheduling Optimization" "unpark_applied" $true
                try {
                    Write-RegValue "HKLM" $pk "Win32PrioritySeparation" "DWord" 0x26
                    & powercfg -setacvalueindex scheme_current sub_processor CPMINCORES 100 | Out-Null
                    & powercfg -setactive scheme_current | Out-Null
                    $msg = "CPU Scheduling (0x26) & Core Unparking applied."
                    Add-X9XHistory "CPU Scheduling" $msg $true
                    return @{ ok = $true; message = $msg }
                } catch {
                    return @{ ok = $false; message = "Failed (Run as Admin): $($_.Exception.Message)" }
                }
            }
            "cpu_game_priority" {
                $gk = "SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile\Tasks\Games"
                Backup-RegEntries "cpu_game_priority" "cpu" "CPU Game Priority" @(
                    @{ hive = "HKLM"; subkey = $gk; name = "GPU Priority" },
                    @{ hive = "HKLM"; subkey = $gk; name = "Priority" },
                    @{ hive = "HKLM"; subkey = $gk; name = "Scheduling Category" },
                    @{ hive = "HKLM"; subkey = $gk; name = "SFIO Priority" }
                )
                try {
                    Write-RegValue "HKLM" $gk "GPU Priority" "DWord" 8
                    Write-RegValue "HKLM" $gk "Priority" "DWord" 6
                    Write-RegValue "HKLM" $gk "Scheduling Category" "String" "High"
                    Write-RegValue "HKLM" $gk "SFIO Priority" "String" "High"
                    Add-X9XHistory "Game Priority" "Game CPU & Scheduling Priority set to High." $true
                    return @{ ok = $true; message = "Game CPU & Scheduling Priority elevated to High." }
                } catch {
                    return @{ ok = $false; message = "Failed (Run as Admin): $($_.Exception.Message)" }
                }
            }
            "gpu_nvidia" {
                $sk = "SYSTEM\CurrentControlSet\Control\GraphicsDrivers\Scheduler"
                $gd = "SYSTEM\CurrentControlSet\Control\GraphicsDrivers"
                $dx = "Software\Microsoft\DirectX\UserGpuPreferences"
                $nv = "SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}\0000"
                $targets = @(
                    @{ hive = "HKLM"; subkey = $sk; name = "EnablePreemption" },
                    @{ hive = "HKLM"; subkey = $gd; name = "TdrDelay" },
                    @{ hive = "HKCU"; subkey = $dx; name = "DirectXUserGlobalSettings" }
                )
                $desc = [string](Read-RegSnapshot "HKLM" $nv "DriverDesc").value
                $isNv = $desc.ToLower().Contains("nvidia")
                if ($isNv) {
                    $targets += @(
                        @{ hive = "HKLM"; subkey = $nv; name = "PowerMizerEnable" },
                        @{ hive = "HKLM"; subkey = $nv; name = "PowerMizerLevel" },
                        @{ hive = "HKLM"; subkey = $nv; name = "PerfLevelSrc" }
                    )
                }
                Backup-RegEntries "gpu_nvidia" "gpu" "NVIDIA / GPU Latency Settings" $targets
                try {
                    Write-RegValue "HKCU" $dx "DirectXUserGlobalSettings" "String" "VRROptimizeEnable=1;SwapEffectUpgradeEnable=1;"
                    Write-RegValue "HKLM" $sk "EnablePreemption" "DWord" 0
                    Write-RegValue "HKLM" $gd "TdrDelay" "DWord" 10
                    if ($isNv) {
                        Write-RegValue "HKLM" $nv "PowerMizerEnable" "DWord" 1
                        Write-RegValue "HKLM" $nv "PowerMizerLevel" "DWord" 1
                        Write-RegValue "HKLM" $nv "PerfLevelSrc" "DWord" 0x2222
                    }
                    Add-X9XHistory "NVIDIA / GPU Settings" "NVIDIA / GPU Settings optimized." $true
                    return @{ ok = $true; message = "NVIDIA / GPU Settings optimized." }
                } catch {
                    return @{ ok = $false; message = "Partial/Failed (Run as Admin): $($_.Exception.Message)" }
                }
            }
            "gpu_hags" {
                $gd = "SYSTEM\CurrentControlSet\Control\GraphicsDrivers"
                Backup-RegEntries "gpu_hags" "gpu" "Hardware-Accelerated GPU Scheduling" @(@{ hive = "HKLM"; subkey = $gd; name = "HwSchMode" })
                try {
                    Write-RegValue "HKLM" $gd "HwSchMode" "DWord" 2
                    $msg = "Hardware-Accelerated GPU Scheduling enabled (Restart PC to take full effect)."
                    Add-X9XHistory "GPU HAGS" $msg $true
                    return @{ ok = $true; message = $msg }
                } catch {
                    return @{ ok = $false; message = "Failed (Run as Admin): $($_.Exception.Message)" }
                }
            }
            "gpu_gamemode" {
                $gb = "Software\Microsoft\GameBar"; $dvr = "Software\Microsoft\Windows\CurrentVersion\GameDVR"; $gcs = "System\GameConfigStore"
                Backup-RegEntries "gpu_gamemode" "gpu" "Windows Game Mode" @(
                    @{ hive = "HKCU"; subkey = $gb; name = "AutoGameModeEnabled" },
                    @{ hive = "HKCU"; subkey = $gb; name = "AllowAutoGameMode" },
                    @{ hive = "HKCU"; subkey = $dvr; name = "AppCaptureEnabled" },
                    @{ hive = "HKCU"; subkey = $gcs; name = "GameDVR_Enabled" }
                )
                Write-RegValue "HKCU" $gb "AutoGameModeEnabled" "DWord" 1
                Write-RegValue "HKCU" $gb "AllowAutoGameMode" "DWord" 1
                Write-RegValue "HKCU" $dvr "AppCaptureEnabled" "DWord" 0
                Write-RegValue "HKCU" $gcs "GameDVR_Enabled" "DWord" 0
                $msg = "Windows Game Mode enabled & Game DVR capture disabled."
                Add-X9XHistory "GPU Game Mode" $msg $true
                return @{ ok = $true; message = $msg }
            }
            "ram_clean" {
                $osBefore = Get-CimInstance Win32_OperatingSystem
                $trimmed = 0
                foreach ($p in Get-Process) {
                    if ($p.Id -le 4 -or ($ProtectedProcesses -contains $p.ProcessName.ToLower())) { continue }
                    try {
                        if ([X9X.NativeMemory]::EmptyWorkingSet($p.Handle)) { $trimmed++ }
                    } catch {}
                }
                $osAfter = Get-CimInstance Win32_OperatingSystem
                $freedMb = [math]::Max(0, [math]::Round((($osAfter.FreePhysicalMemory - $osBefore.FreePhysicalMemory) * 1KB) / 1MB))
                $msg = "Trimmed $trimmed processes · Freed ~${freedMb} MB RAM."
                Add-X9XHistory "RAM Clean" $msg $true
                return @{ ok = $true; message = $msg }
            }
            "ram_kill" {
                $targetPid = [int]$Body.pid
                if ($targetPid -le 4) { return @{ ok = $false; message = "Protected system process." } }
                try {
                    $proc = Get-Process -Id $targetPid -ErrorAction Stop
                    if ($ProtectedProcesses -contains $proc.ProcessName.ToLower()) {
                        return @{ ok = $false; message = "'$($proc.ProcessName)' is protected." }
                    }
                    $pname = $proc.ProcessName
                    Stop-Process -Id $targetPid -Force -ErrorAction Stop
                    $msg = "Closed $pname (PID $targetPid)."
                    Add-X9XHistory "Close App" $msg $true
                    return @{ ok = $true; message = $msg }
                } catch {
                    return @{ ok = $false; message = "Could not close PID ${targetPid}: $($_.Exception.Message)" }
                }
            }
            "ram_close_bloat" {
                $targets = @("widgets", "widgetservice", "phoneexperiencehost", "yourphone", "msteams", "teams", "cortana", "skypeapp", "skypebackgroundhost", "onedrive", "gamebar", "gamebarpresencewriter")
                $closed = @()
                foreach ($p in Get-Process) {
                    if ($targets -contains $p.ProcessName.ToLower()) {
                        try {
                            Stop-Process -Id $p.Id -Force -ErrorAction Stop
                            $closed += $p.ProcessName
                        } catch {}
                    }
                }
                $msg = if ($closed.Count -gt 0) { "Closed $($closed.Count) background app(s): $(($closed | Select-Object -Unique) -join ', ')" } else { "No common unnecessary background apps were running." }
                Add-X9XHistory "Close Unnecessary Apps" $msg $true
                return @{ ok = $true; message = $msg }
            }
            "ram_startup_toggle" {
                $hive = if ($Body.hive -eq "HKLM") { "HKLM" } else { "HKCU" }
                $name = [string]$Body.name
                $enable = [bool]$Body.enable
                $sub = if ($hive -eq "HKLM") { "SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run" } else { "Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run" }
                Backup-RegEntries "startup_${hive}_${name}" "ram" "Startup App: $name" @(@{ hive = $hive; subkey = $sub; name = $name })
                try {
                    $bytes = [byte[]]@( $(if ($enable) { 2 } else { 3 }), 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 )
                    Write-RegValue $hive $sub $name "Binary" $bytes
                    $msg = "Startup app '$name' $(if ($enable) { 'Enabled' } else { 'Disabled' })."
                    Add-X9XHistory "Startup App" $msg $true
                    return @{ ok = $true; message = $msg }
                } catch {
                    return @{ ok = $false; message = "Failed to update '$name' (may require Admin)." }
                }
            }
            "win_bg_apps" {
                $bg = "Software\Microsoft\Windows\CurrentVersion\BackgroundAccessApplications"
                $sr = "Software\Microsoft\Windows\CurrentVersion\Search"
                Backup-RegEntries "win_bg_apps" "windows" "Windows Background Apps" @(
                    @{ hive = "HKCU"; subkey = $bg; name = "GlobalUserDisabled" },
                    @{ hive = "HKCU"; subkey = $sr; name = "BackgroundAppGlobalToggle" }
                )
                Write-RegValue "HKCU" $bg "GlobalUserDisabled" "DWord" 1
                Write-RegValue "HKCU" $sr "BackgroundAppGlobalToggle" "DWord" 0
                Add-X9XHistory "Windows Background Apps" "Windows Background Apps disabled." $true
                return @{ ok = $true; message = "Windows Background Apps disabled." }
            }
            "win_service" {
                $sname = [string]$Body.name
                $mode = [string]$Body.mode
                $allowed = @("SysMain", "DiagTrack", "WSearch", "MapsBroker", "WerSvc", "Fax", "RetailDemo", "dmwappushservice")
                if ($allowed -notcontains $sname) { return @{ ok = $false; message = "Service '$sname' is not in managed list." } }
                $cur = Get-Service -Name $sname -ErrorAction SilentlyContinue
                $origType = if ($cur) { $cur.StartType.ToString() } else { "Manual" }
                Backup-CommandState "svc_$sname" "windows" "Service: $sname" "service_state" ([pscustomobject]@{ name = $sname; start_type = $origType })
                try {
                    if ($mode -eq "Disabled") { Stop-Service -Name $sname -Force -ErrorAction SilentlyContinue }
                    Set-Service -Name $sname -StartupType $mode -ErrorAction Stop
                    if ($mode -eq "Automatic") { Start-Service -Name $sname -ErrorAction SilentlyContinue }
                    $msg = "Service '$sname' set to $mode."
                    Add-X9XHistory "Windows Service" $msg $true
                    return @{ ok = $true; message = $msg }
                } catch {
                    return @{ ok = $false; message = "Failed (Run as Admin): $($_.Exception.Message)" }
                }
            }
            "win_services_optimize" {
                $targets = @("DiagTrack", "MapsBroker", "WerSvc", "Fax", "RetailDemo", "dmwappushservice")
                $okCnt = 0
                foreach ($s in $targets) {
                    $r = Invoke-Tweak "win_service" @{ name = $s; mode = "Disabled" }
                    if ($r.ok) { $okCnt++ }
                }
                return @{ ok = ($okCnt -gt 0); message = "Optimized $okCnt/$($targets.Count) background services." }
            }
            "win_startup" {
                $ser = "Software\Microsoft\Windows\CurrentVersion\Explorer\Serialize"
                $pwr = "SYSTEM\CurrentControlSet\Control\Session Manager\Power"
                Backup-RegEntries "win_startup" "windows" "Windows Startup Optimization" @(
                    @{ hive = "HKCU"; subkey = $ser; name = "StartupDelayInMSec" },
                    @{ hive = "HKCU"; subkey = $ser; name = "WaitForIdleState" },
                    @{ hive = "HKLM"; subkey = $pwr; name = "HiberbootEnabled" }
                )
                try {
                    Write-RegValue "HKCU" $ser "StartupDelayInMSec" "DWord" 0
                    Write-RegValue "HKCU" $ser "WaitForIdleState" "DWord" 0
                    Write-RegValue "HKLM" $pwr "HiberbootEnabled" "DWord" 1
                    Add-X9XHistory "Windows Startup" "Startup delay removed & Fast Startup enabled." $true
                    return @{ ok = $true; message = "Windows Startup delay removed & Fast Startup enabled." }
                } catch {
                    return @{ ok = $false; message = "Partial startup update (Run as Admin for HKLM)." }
                }
            }
            "win_reduce_bg" {
                $dc = "SOFTWARE\Policies\Microsoft\Windows\DataCollection"
                $cdm = "Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager"
                $adv = "Software\Microsoft\Windows\CurrentVersion\AdvertisingInfo"
                $gdvr = "SOFTWARE\Policies\Microsoft\Windows\GameDVR"
                Backup-RegEntries "win_reduce_bg" "windows" "Reduce Background Overhead" @(
                    @{ hive = "HKLM"; subkey = $dc; name = "AllowTelemetry" },
                    @{ hive = "HKCU"; subkey = $cdm; name = "SubscribedContent-338389Enabled" },
                    @{ hive = "HKCU"; subkey = $cdm; name = "SilentInstalledAppsEnabled" },
                    @{ hive = "HKCU"; subkey = $adv; name = "Enabled" },
                    @{ hive = "HKLM"; subkey = $gdvr; name = "AllowGameDVR" }
                )
                try {
                    Write-RegValue "HKCU" $cdm "SubscribedContent-338389Enabled" "DWord" 0
                    Write-RegValue "HKCU" $cdm "SilentInstalledAppsEnabled" "DWord" 0
                    Write-RegValue "HKCU" $adv "Enabled" "DWord" 0
                    Write-RegValue "HKLM" $dc "AllowTelemetry" "DWord" 0
                    Write-RegValue "HKLM" $gdvr "AllowGameDVR" "DWord" 0
                    Add-X9XHistory "Reduce Background" "Background Windows telemetry & GameDVR reduced." $true
                    return @{ ok = $true; message = "Background Windows telemetry, suggestions & GameDVR reduced." }
                } catch {
                    return @{ ok = $false; message = "Partial update (Run as Admin for HKLM policies)." }
                }
            }
            "optimize_all" {
                $actions = @("net_tcpip", "net_latency", "net_adapter", "cpu_powerplan", "cpu_scheduling", "cpu_game_priority", "gpu_nvidia", "gpu_hags", "gpu_gamemode", "win_bg_apps", "win_startup", "win_reduce_bg", "ram_clean")
                $okCnt = 0
                foreach ($a in $actions) {
                    $r = Invoke-Tweak $a @{ mode = "high" }
                    if ($r.ok) { $okCnt++ }
                }
                return @{ ok = ($okCnt -gt 0); message = "Applied $okCnt/$($actions.Count) system optimizations." }
            }
        }
        return @{ ok = $false; message = "Unknown action: $Action" }
    }

    function Restore-TweakById([string]$TweakId) {
        $b = Get-X9XBackups
        if (-not $b.tweaks.PSObject.Properties[$TweakId]) {
            return @{ ok = $false; message = "No backup found for '$TweakId'." }
        }
        $entry = $b.tweaks.$TweakId
        $errors = @()
        $regCount = 0

        foreach ($reg in @($entry.registry)) {
            try {
                if ($reg.existed) {
                    Write-RegValue $reg.hive $reg.subkey $reg.name $reg.kind $reg.value
                } else {
                    Remove-RegValue $reg.hive $reg.subkey $reg.name
                }
                $regCount++
            } catch {
                $errors += "$($reg.hive)\$($reg.subkey)\$($reg.name): $($_.Exception.Message)"
            }
        }

        $cmds = $entry.commands
        if ($TweakId -eq "net_tcpip" -and $cmds.tcp_global_applied) {
            & netsh int tcp set global autotuninglevel=normal | Out-Null
            & netsh int tcp set global rss=default | Out-Null
            & netsh int tcp set global ecncapability=default | Out-Null
            & netsh int tcp set global timestamps=default | Out-Null
        }
        if ($TweakId -eq "net_dns" -and $cmds.original_dns) {
            $orig = $cmds.original_dns
            if ($null -ne $orig.index) {
                if ($orig.servers -and @($orig.servers).Count -gt 0) {
                    Set-DnsClientServerAddress -InterfaceIndex $orig.index -ServerAddresses @($orig.servers) -ErrorAction SilentlyContinue
                } else {
                    Set-DnsClientServerAddress -InterfaceIndex $orig.index -ResetServerAddresses -ErrorAction SilentlyContinue
                }
            }
        }
        if ($TweakId -eq "net_adapter" -and $cmds.adapter_state) {
            $st = $cmds.adapter_state
            if ($st.name) {
                Enable-NetAdapterPowerManagement -Name $st.name -ErrorAction SilentlyContinue
                foreach ($p in @($st.adv)) {
                    $v0 = if ($p.RegistryValue -is [array]) { $p.RegistryValue[0] } else { $p.RegistryValue }
                    if ($p.RegistryKeyword -and $null -ne $v0) {
                        Set-NetAdapterAdvancedProperty -Name $st.name -RegistryKeyword $p.RegistryKeyword -RegistryValue $v0 -NoRestart -ErrorAction SilentlyContinue
                    }
                }
            }
        }
        if ($TweakId -eq "cpu_powerplan" -and $cmds.original_guid) {
            & powercfg /setactive $cmds.original_guid | Out-Null
        }
        if ($TweakId -eq "cpu_scheduling" -and $cmds.unpark_applied) {
            & powercfg -setacvalueindex scheme_current sub_processor CPMINCORES 5 | Out-Null
            & powercfg -setactive scheme_current | Out-Null
        }
        if ($cmds.service_state) {
            $sv = $cmds.service_state
            $st = if ($sv.start_type -in @("Automatic", "Manual", "Disabled")) { $sv.start_type } else { "Manual" }
            Set-Service -Name $sv.name -StartupType $st -ErrorAction SilentlyContinue
        }

        if ($errors.Count -eq 0) {
            $b = Get-X9XBackups
            $b.tweaks.PSObject.Properties.Remove($TweakId)
            Save-X9XBackups $b
            $msg = "Restored defaults for '$($entry.title)' ($regCount registry item(s))."
            Add-X9XHistory "Restore" $msg $true
            return @{ ok = $true; message = $msg }
        }
        return @{ ok = $false; message = "Restored with warnings: $($errors -join '; ')" }
    }

    function Invoke-Restore([string]$Scope, [string]$Id, [string]$Category) {
        $b = Get-X9XBackups
        $targets = @()
        foreach ($prop in $b.tweaks.PSObject.Properties) {
            $it = $prop.Value
            if ($it.active -eq $false) { continue }
            if ($Scope -eq "tweak" -and $it.id -eq $Id) { $targets += $it.id }
            elseif ($Scope -eq "category" -and $it.category -eq $Category) { $targets += $it.id }
            elseif ($Scope -eq "all") { $targets += $it.id }
        }
        if ($targets.Count -eq 0) {
            return @{ ok = $true; message = "No modified settings found to restore (already at defaults)." }
        }
        $okCnt = 0
        foreach ($tid in $targets) {
            $r = Restore-TweakById $tid
            if ($r.ok) { $okCnt++ }
        }
        return @{ ok = ($okCnt -gt 0); message = "Restored $okCnt/$($targets.Count) setting(s) to original Windows defaults." }
    }

    # -----------------------------------------------------------------------
    # Embedded Cosmic HUD Single-Page Application
    # -----------------------------------------------------------------------
    $HtmlPage = @'
<!DOCTYPE html>
<html lang="th">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>X9X — Control Center • Toolbox</title>
  <style>
:root {
  --bg: #050507;
  --panel: rgba(12, 12, 16, 0.84);
  --border: rgba(255, 255, 255, 0.12);
  --border-strong: rgba(255, 255, 255, 0.28);
  --text: #f5f6f8;
  --muted: rgba(255, 255, 255, 0.52);
  --white: #ffffff;
  --ok: #7ef7b8;
  --warn: #ffd479;
  --danger: #ff7a8a;
  --font-sans: "Segoe UI", "Inter", system-ui, sans-serif;
  --font-mono: "Cascadia Mono", "Consolas", monospace;
}
* { box-sizing: border-box; margin: 0; padding: 0; }
html, body { width: 100%; height: 100%; background: var(--bg); color: var(--text); font-family: var(--font-sans); overflow: hidden; user-select: none; }
.hidden { display: none !important; }
.bg-grid {
  position: fixed; inset: 0; pointer-events: none; z-index: 0;
  background-image: linear-gradient(to right, rgba(255,255,255,0.032) 1px, transparent 1px), linear-gradient(to bottom, rgba(255,255,255,0.032) 1px, transparent 1px);
  background-size: 46px 46px;
}
.bg-vignette { position: fixed; inset: 0; background: radial-gradient(circle at 50% 45%, transparent 25%, rgba(0,0,0,0.78) 100%); pointer-events: none; z-index: 1; }
#starfield { position: fixed; inset: 0; width: 100%; height: 100%; pointer-events: none; z-index: 0; }
.hud-corner { position: fixed; width: 18px; height: 18px; pointer-events: none; z-index: 20; border-color: rgba(255,255,255,0.28); border-style: solid; border-width: 0; }
.hud-corner.tl { top: 44px; left: 16px; border-top-width: 1.5px; border-left-width: 1.5px; }
.hud-corner.tr { top: 44px; right: 16px; border-top-width: 1.5px; border-right-width: 1.5px; }
.hud-corner.bl { bottom: 16px; left: 16px; border-bottom-width: 1.5px; border-left-width: 1.5px; }
.hud-corner.br { bottom: 16px; right: 16px; border-bottom-width: 1.5px; border-right-width: 1.5px; }
.titlebar { position: fixed; top: 0; left: 0; right: 0; height: 40px; padding: 0 16px; display: flex; align-items: center; justify-content: space-between; z-index: 30; }
.titlebar-left, .titlebar-right { display: flex; align-items: center; gap: 10px; }
.brand-dot { width: 6px; height: 6px; border-radius: 50%; background: var(--white); box-shadow: 0 0 8px rgba(255,255,255,0.85); }
.brand-text { font-size: 11px; font-weight: 600; letter-spacing: 0.42em; color: rgba(255,255,255,0.82); }
.ico { width: 14px; height: 14px; fill: currentColor; flex-shrink: 0; }
.pill-btn { display: inline-flex; align-items: center; gap: 6px; padding: 5px 12px; border-radius: 999px; border: 1px solid rgba(255,255,255,0.16); background: rgba(18,18,22,0.78); color: rgba(255,255,255,0.88); font-size: 12px; cursor: pointer; transition: all .18s; }
.pill-btn:hover { border-color: rgba(255,255,255,0.42); background: rgba(255,255,255,0.08); }
.pill-btn.warn { border-color: rgba(255,212,121,0.45); color: var(--warn); }
.status-pill { font-family: var(--font-mono); font-size: 10px; letter-spacing: 0.12em; padding: 2px 8px; border-radius: 999px; border: 1px solid var(--border); color: var(--muted); }
.status-pill.admin { border-color: rgba(126,247,184,0.35); color: var(--ok); }
.icon-btn { width: 28px; height: 28px; border-radius: 8px; border: 1px solid rgba(255,255,255,0.14); background: rgba(255,255,255,0.03); color: var(--muted); display: inline-flex; align-items: center; justify-content: center; cursor: pointer; }
.icon-btn:hover { color: var(--white); border-color: var(--border-strong); }
.win-btn { width: 28px; height: 26px; border: none; background: transparent; color: rgba(255,255,255,0.55); font-size: 14px; border-radius: 6px; cursor: pointer; }
.win-btn.close:hover { background: rgba(255,90,105,0.25); color: #ff9ca6; }
.login-view { position: relative; z-index: 10; height: 100%; display: grid; grid-template-columns: 1.05fr 0.95fr; align-items: center; padding: 50px 7vw 36px; gap: 32px; }
.hero-col { display: flex; flex-direction: column; align-items: center; justify-content: center; text-align: center; }
.globe-wrap { width: 300px; height: 300px; display: flex; align-items: center; justify-content: center; margin-bottom: 10px; }
.hero-title { font-size: clamp(44px, 5.2vw, 60px); font-weight: 700; letter-spacing: 0.45em; text-indent: 0.45em; color: #fff; text-shadow: 0 0 18px rgba(255,255,255,0.55), 0 0 42px rgba(255,255,255,0.22); margin-bottom: 14px; }
.hero-sub { font-family: var(--font-mono); font-size: 11px; letter-spacing: 0.42em; color: rgba(255,255,255,0.48); }
.auth-col { display: flex; justify-content: center; }
.auth-card { position: relative; width: 100%; max-width: 440px; padding: 28px 28px 22px; background: var(--panel); border: 1px solid rgba(255,255,255,0.13); border-radius: 12px; backdrop-filter: blur(18px); box-shadow: 0 24px 70px rgba(0,0,0,0.78); }
.card-corner { position: absolute; width: 14px; height: 14px; pointer-events: none; border-color: rgba(255,255,255,0.78); border-style: solid; border-width: 0; }
.card-corner.tl { top: -1px; left: -1px; border-top-width: 1.5px; border-left-width: 1.5px; border-top-left-radius: 3px; }
.card-corner.br { bottom: -1px; right: -1px; border-bottom-width: 1.5px; border-right-width: 1.5px; border-bottom-right-radius: 3px; }
.auth-meta { display: flex; align-items: center; justify-content: space-between; margin-bottom: 20px; }
.meta-label { font-family: var(--font-mono); font-size: 11px; letter-spacing: 0.26em; color: rgba(255,255,255,0.46); }
.auth-pill { display: inline-flex; align-items: center; gap: 6px; padding: 4px 11px; border-radius: 999px; border: 1px solid rgba(255,255,255,0.14); background: rgba(255,255,255,0.03); font-family: var(--font-mono); font-size: 10px; letter-spacing: 0.16em; color: rgba(255,255,255,0.75); }
.auth-pill .dot { width: 5px; height: 5px; border-radius: 50%; background: rgba(255,255,255,0.72); }
.auth-heading { font-size: 21px; font-weight: 600; color: var(--white); margin-bottom: 6px; }
.auth-desc { font-size: 13px; color: var(--muted); margin-bottom: 22px; }
.key-input-wrap { display: flex; align-items: center; gap: 8px; padding: 7px 8px 7px 14px; background: rgba(4,4,6,0.92); border: 1px solid rgba(255,255,255,0.22); border-radius: 10px; transition: border-color .2s, box-shadow .2s; }
.key-input-wrap:focus-within { border-color: rgba(255,255,255,0.78); box-shadow: 0 0 18px rgba(255,255,255,0.14); }
.key-input-wrap.shake { border-color: var(--danger); animation: shakeX .36s ease; }
.input-ico { width: 16px; height: 16px; color: var(--muted); flex-shrink: 0; }
.key-input-wrap input { flex: 1; min-width: 0; background: transparent; border: none; outline: none; color: var(--white); font-family: var(--font-mono); font-size: 15px; letter-spacing: 0.14em; }
.ghost-mini-btn { background: transparent; border: none; color: var(--muted); cursor: pointer; padding: 4px; display: flex; align-items: center; }
.paste-btn { display: inline-flex; align-items: center; gap: 5px; padding: 7px 12px; border-radius: 7px; border: 1px solid rgba(255,255,255,0.12); background: rgba(255,255,255,0.05); color: rgba(255,255,255,0.8); font-size: 12px; cursor: pointer; }
.paste-btn:hover { background: rgba(255,255,255,0.12); color: var(--white); }
.login-error { margin-top: 8px; font-size: 12px; color: var(--danger); }
.remember-row { display: inline-flex; align-items: center; gap: 10px; margin: 16px 0 18px; font-size: 13px; color: rgba(255,255,255,0.78); cursor: pointer; }
.remember-row input { display: none; }
.custom-chk { width: 18px; height: 18px; border-radius: 5px; border: 1px solid rgba(255,255,255,0.35); background: rgba(255,255,255,0.04); display: inline-flex; align-items: center; justify-content: center; }
.custom-chk svg { width: 12px; height: 12px; opacity: 0; }
.remember-row input:checked + .custom-chk { background: var(--white); border-color: var(--white); }
.remember-row input:checked + .custom-chk svg { opacity: 1; }
.verify-btn { width: 100%; height: 46px; border: none; border-radius: 10px; background: #fff; color: #09090c; font-size: 14px; font-weight: 600; display: inline-flex; align-items: center; justify-content: center; gap: 8px; cursor: pointer; box-shadow: 0 8px 26px rgba(255,255,255,0.16); }
.verify-btn:hover { background: #f0f2f5; }
.auth-footer { margin-top: 22px; padding-top: 14px; border-top: 1px solid rgba(255,255,255,0.08); text-align: center; font-family: var(--font-mono); font-size: 11px; color: rgba(255,255,255,0.42); }
.auth-footer strong { color: rgba(255,255,255,0.72); font-weight: 500; }
@keyframes shakeX { 0%,100%{transform:translateX(0)} 25%{transform:translateX(-7px)} 50%{transform:translateX(7px)} 75%{transform:translateX(-4px)} }

.dashboard-view { position: relative; z-index: 10; height: 100%; padding-top: 44px; display: grid; grid-template-columns: 235px 1fr; }
.sidebar { border-right: 1px solid rgba(255,255,255,0.09); background: rgba(8,8,11,0.72); backdrop-filter: blur(14px); padding: 18px 14px 20px; display: flex; flex-direction: column; gap: 16px; }
.sidebar-brand { display: flex; align-items: center; gap: 11px; padding: 4px 8px 12px; border-bottom: 1px solid rgba(255,255,255,0.07); }
.mini-orb { width: 28px; height: 28px; border-radius: 50%; background: radial-gradient(circle at 35% 35%, #fff 0%, #7a7f8a 45%, #111216 100%); border: 1px solid rgba(255,255,255,0.35); box-shadow: 0 0 14px rgba(255,255,255,0.25); }
.sb-title { font-size: 12px; font-weight: 700; letter-spacing: 0.2em; }
.sb-sub { font-family: var(--font-mono); font-size: 9px; letter-spacing: 0.18em; color: var(--muted); }
.nav-list { display: flex; flex-direction: column; gap: 5px; flex: 1; }
.nav-item { display: flex; align-items: center; gap: 10px; padding: 10px 12px; border-radius: 9px; border: 1px solid transparent; background: transparent; color: var(--muted); font-size: 13px; cursor: pointer; text-align: left; }
.nav-item:hover { color: var(--white); background: rgba(255,255,255,0.04); }
.nav-item.active { color: var(--white); background: rgba(255,255,255,0.08); border-color: rgba(255,255,255,0.2); box-shadow: inset 2px 0 0 #fff; }
.nav-badge { margin-left: auto; font-family: var(--font-mono); font-size: 10px; padding: 1px 6px; border-radius: 999px; background: rgba(255,255,255,0.12); color: var(--white); }
.sidebar-actions { display: flex; flex-direction: column; gap: 8px; }
.content-area { padding: 18px 26px 28px; overflow-y: auto; height: 100%; }
.tab-panel { display: none; flex-direction: column; gap: 16px; }
.tab-panel.active { display: flex; }
.panel-header { display: flex; align-items: flex-end; justify-content: space-between; gap: 12px; flex-wrap: wrap; }
.kicker { font-family: var(--font-mono); font-size: 10px; letter-spacing: 0.26em; color: var(--muted); display: block; margin-bottom: 4px; }
.panel-header h2 { font-size: 22px; font-weight: 600; }
.header-actions { display: flex; gap: 8px; flex-wrap: wrap; }
.hud-card { position: relative; background: var(--panel); border: 1px solid var(--border); border-radius: 11px; padding: 16px 18px; backdrop-filter: blur(14px); }
.stat-grid { display: grid; grid-template-columns: repeat(4, minmax(170px, 1fr)); gap: 14px; }
.stat-card .stat-top { display: flex; align-items: baseline; justify-content: space-between; margin-bottom: 10px; }
.stat-label { font-family: var(--font-mono); font-size: 10px; letter-spacing: 0.16em; color: var(--muted); }
.stat-value { font-family: var(--font-mono); font-size: 20px; font-weight: 700; }
.stat-sub { margin-top: 8px; font-size: 12px; color: rgba(255,255,255,0.78); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.progress-track { width: 100%; height: 5px; border-radius: 999px; background: rgba(255,255,255,0.08); overflow: hidden; }
.progress-track.lg { height: 7px; }
.progress-fill { height: 100%; width: 0%; background: linear-gradient(90deg, rgba(255,255,255,0.55), #fff); box-shadow: 0 0 10px rgba(255,255,255,0.5); transition: width .35s ease; }
.info-banner { display: flex; align-items: center; justify-content: space-between; gap: 18px; flex-wrap: wrap; }
.info-banner h3 { font-size: 15px; margin-bottom: 4px; }
.info-banner p { font-size: 12.5px; color: var(--muted); }
.banner-stats { display: flex; gap: 20px; font-family: var(--font-mono); font-size: 12px; }
.mini-telemetry { display: flex; align-items: center; justify-content: space-between; flex-wrap: wrap; gap: 14px; font-size: 13px; }
.monitor-card .monitor-top { display: flex; justify-content: space-between; align-items: center; margin-bottom: 10px; }
.monitor-card h3 { font-size: 15px; margin-top: 2px; }
.big-metric { font-family: var(--font-mono); font-size: 28px; font-weight: 700; }
.monitor-meta { display: flex; gap: 22px; flex-wrap: wrap; margin-top: 10px; font-size: 12px; color: var(--muted); }
.monitor-meta strong { color: var(--white); }
.tweak-grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(330px, 1fr)); gap: 14px; }
.tweak-card { display: flex; flex-direction: column; justify-content: space-between; gap: 14px; }
.tweak-info h3 { font-size: 15px; font-weight: 600; }
.tweak-info p { font-size: 12.5px; color: var(--muted); margin-top: 5px; line-height: 1.45; }
.title-with-state { display: flex; align-items: center; justify-content: space-between; gap: 8px; }
.state-pill { font-family: var(--font-mono); font-size: 10px; letter-spacing: 0.1em; padding: 2px 8px; border-radius: 999px; border: 1px solid rgba(255,255,255,0.14); color: var(--muted); }
.state-pill.on { border-color: rgba(126,247,184,0.45); color: var(--ok); background: rgba(126,247,184,0.08); }
.tweak-actions { display: flex; align-items: center; gap: 8px; flex-wrap: wrap; }
.chip-row { display: flex; flex-wrap: wrap; gap: 7px; margin-top: 12px; }
.chip-btn { padding: 6px 11px; border-radius: 7px; border: 1px solid rgba(255,255,255,0.16); background: rgba(255,255,255,0.04); color: var(--text); font-size: 12px; cursor: pointer; }
.chip-btn:hover { border-color: var(--white); background: rgba(255,255,255,0.14); }
.btn-primary, .btn-outline, .btn-ghost { padding: 8px 14px; border-radius: 8px; font-size: 12.5px; font-weight: 600; cursor: pointer; display: inline-flex; align-items: center; justify-content: center; gap: 6px; }
.btn-primary { background: #fff; color: #09090c; border: 1px solid #fff; }
.btn-outline { background: rgba(255,255,255,0.04); color: var(--white); border: 1px solid rgba(255,255,255,0.22); }
.btn-outline.danger { border-color: rgba(255,122,138,0.35); color: #ffb2bc; }
.btn-ghost { background: transparent; color: var(--muted); border: 1px solid rgba(255,255,255,0.12); }
.btn-ghost:hover { color: var(--white); border-color: rgba(255,255,255,0.32); }
.sm { padding: 4px 10px; font-size: 11.5px; }
.full { width: 100%; }
.two-col { display: grid; grid-template-columns: 1fr 1fr; gap: 14px; }
.card-head-row { display: flex; align-items: center; justify-content: space-between; gap: 10px; margin-bottom: 12px; }
.card-head-row h3 { font-size: 15px; }
.table-scroll { max-height: 280px; overflow-y: auto; }
.hud-table { width: 100%; border-collapse: collapse; font-size: 12px; }
.hud-table th { text-align: left; font-family: var(--font-mono); font-size: 10px; color: var(--muted); padding: 6px 8px; border-bottom: 1px solid rgba(255,255,255,0.1); }
.hud-table td { padding: 8px; border-bottom: 1px solid rgba(255,255,255,0.05); }
.log-list, .backup-list { display: flex; flex-direction: column; gap: 8px; max-height: 260px; overflow-y: auto; }
.log-row, .backup-row { display: flex; align-items: center; justify-content: space-between; gap: 12px; padding: 9px 12px; border-radius: 8px; background: rgba(255,255,255,0.03); border: 1px solid rgba(255,255,255,0.07); font-size: 12.5px; }
.log-time { font-family: var(--font-mono); font-size: 11px; color: var(--muted); }
.muted { color: var(--muted); }
.muted.sm { font-size: 12px; }
.toast-container { position: fixed; right: 20px; bottom: 20px; display: flex; flex-direction: column; gap: 8px; z-index: 50; }
.toast { min-width: 280px; max-width: 420px; padding: 11px 15px; border-radius: 9px; background: rgba(14,14,18,0.94); border: 1px solid rgba(255,255,255,0.2); font-size: 12.5px; box-shadow: 0 12px 30px rgba(0,0,0,0.65); }
.toast.ok { border-left: 3px solid var(--ok); }
.toast.err { border-left: 3px solid var(--danger); }
  </style>
</head>
<body>
  <div class="bg-grid"></div>
  <div class="bg-vignette"></div>
  <canvas id="starfield"></canvas>
  <div class="hud-corner tl"></div><div class="hud-corner tr"></div><div class="hud-corner bl"></div><div class="hud-corner br"></div>

  <header class="titlebar">
    <div class="titlebar-left">
      <span class="brand-dot"></span>
      <span class="brand-text">X9X</span>
      <span id="adminBadge" class="status-pill hidden"></span>
    </div>
    <div class="titlebar-right">
      <button id="elevateBtn" class="pill-btn warn hidden" type="button"><span data-i18n="run_admin">เปิดสิทธิ์ Admin</span></button>
      <button id="globalRestoreTopBtn" class="pill-btn hidden" type="button"><span data-i18n="restore_all_short">Restore ค่าเดิม</span></button>
      <button id="langBtn" class="pill-btn" type="button">
        <svg viewBox="0 0 24 24" class="ico"><circle cx="12" cy="12" r="9" fill="none" stroke="currentColor" stroke-width="1.8"/><path d="M3 12h18M12 3a14 14 0 0 1 0 18M12 3a14 14 0 0 0 0 18" fill="none" stroke="currentColor" stroke-width="1.6"/></svg>
        <span id="langLabel">ไทย</span>
      </button>
      <button id="lockBtn" class="icon-btn hidden" type="button" title="Lock">
        <svg viewBox="0 0 24 24" class="ico"><rect x="5" y="11" width="14" height="10" rx="2" fill="none" stroke="currentColor" stroke-width="1.8"/><path d="M8 11V7a4 4 0 1 1 8 0v4" fill="none" stroke="currentColor" stroke-width="1.8"/></svg>
      </button>
      <button id="winClose" class="win-btn close" type="button" title="Close">×</button>
    </div>
  </header>

  <main id="loginView" class="login-view">
    <section class="hero-col">
      <div class="globe-wrap"><canvas id="globeCanvas" width="320" height="320"></canvas></div>
      <h1 class="hero-title">X9X</h1>
      <p class="hero-sub">CONTROL CENTER &nbsp;•&nbsp; TOOLBOX</p>
    </section>

    <section class="auth-col">
      <div class="auth-card">
        <span class="card-corner tl"></span><span class="card-corner br"></span>
        <div class="auth-meta">
          <span class="meta-label">LICENSE ACCESS</span>
          <span class="auth-pill"><span class="dot"></span> AUTH</span>
        </div>
        <h2 class="auth-heading" data-i18n="login_title">Sign in with your License Key</h2>
        <p class="auth-desc" data-i18n="login_subtitle">Enter your license key to unlock X9X</p>
        <form id="loginForm" autocomplete="off">
          <div class="key-input-wrap" id="keyInputWrap">
            <svg viewBox="0 0 24 24" class="input-ico"><rect x="5" y="11" width="14" height="10" rx="2" fill="none" stroke="currentColor" stroke-width="1.8"/><path d="M8 11V7a4 4 0 1 1 8 0v4" fill="none" stroke="currentColor" stroke-width="1.8"/></svg>
            <input id="licenseInput" type="password" placeholder="••••••••" spellcheck="false" autofocus />
            <button id="toggleEyeBtn" class="ghost-mini-btn" type="button">
              <svg viewBox="0 0 24 24" class="ico"><path d="M1 12s4-7 11-7 11 7 11 7-4 7-11 7-11-7-11-7z" fill="none" stroke="currentColor" stroke-width="1.8"/><circle cx="12" cy="12" r="3" fill="none" stroke="currentColor" stroke-width="1.8"/></svg>
            </button>
            <button id="pasteBtn" class="paste-btn" type="button"><span data-i18n="paste">Paste</span></button>
          </div>
          <p id="loginError" class="login-error hidden"></p>
          <label class="remember-row">
            <input type="checkbox" id="rememberChk" />
            <span class="custom-chk"><svg viewBox="0 0 24 24"><polyline points="20 6 9 17 4 12" fill="none" stroke="#08080a" stroke-width="3" stroke-linecap="round" stroke-linejoin="round"/></svg></span>
            <span data-i18n="remember_pc">Remember on this PC</span>
          </label>
          <button class="verify-btn" type="submit">
            <svg viewBox="0 0 24 24" class="ico"><circle cx="7.5" cy="15.5" r="4.5" fill="none" stroke="currentColor" stroke-width="2"/><path d="M21 2l-9.6 9.6M15.5 7.5l3 3" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"/></svg>
            <span data-i18n="verify_license">Verify License</span>
          </button>
        </form>
        <div class="auth-footer">
          <span>HWID <strong id="hwidText">CHECKING...</strong> · <span data-i18n="bound_pc">bound to this PC</span></span>
        </div>
      </div>
    </section>
  </main>

  <div id="dashboardView" class="dashboard-view hidden">
    <aside class="sidebar">
      <div class="sidebar-brand">
        <div class="mini-orb"></div>
        <div><div class="sb-title">X9X TOOLBOX</div><div class="sb-sub">SYSTEM OPTIMIZER</div></div>
      </div>
      <nav class="nav-list">
        <button class="nav-item active" data-tab="overview" type="button"><span data-i18n="nav_overview">ภาพรวมระบบ</span></button>
        <button class="nav-item" data-tab="network" type="button"><span data-i18n="nav_network">1. Network</span></button>
        <button class="nav-item" data-tab="cpu" type="button"><span data-i18n="nav_cpu">2. CPU</span></button>
        <button class="nav-item" data-tab="gpu" type="button"><span data-i18n="nav_gpu">3. GPU</span></button>
        <button class="nav-item" data-tab="ram" type="button"><span data-i18n="nav_ram">4. RAM</span></button>
        <button class="nav-item" data-tab="windows" type="button"><span data-i18n="nav_windows">5. Windows</span></button>
        <button class="nav-item" data-tab="restore" type="button"><span data-i18n="nav_restore">Restore ค่าเดิม</span><span id="backupCountBadge" class="nav-badge">0</span></button>
      </nav>
      <div class="sidebar-actions">
        <button id="optimizeAllBtn" class="btn-primary full" type="button"><span data-i18n="optimize_all">Optimize ทั้งหมด (1-Click)</span></button>
        <button id="restoreAllSidebarBtn" class="btn-outline danger full" type="button"><span data-i18n="restore_all">Restore ค่าเดิมทั้งหมด</span></button>
      </div>
    </aside>

    <main class="content-area">
      <section class="tab-panel active" id="tab-overview">
        <div class="panel-header">
          <div><span class="kicker">TELEMETRY • REAL-TIME</span><h2 data-i18n="ov_title">ศูนย์ควบคุมระบบ (Control Center)</h2></div>
          <button class="btn-outline" id="refreshTelemetryBtn" type="button"><span data-i18n="refresh">รีเฟรช &amp; วัด Ping</span></button>
        </div>
        <div class="stat-grid">
          <div class="hud-card stat-card"><div class="stat-top"><span class="stat-label">CPU USAGE</span><span class="stat-value" id="ovCpuPct">--%</span></div><div class="progress-track"><div class="progress-fill" id="ovCpuBar"></div></div><div class="stat-sub" id="ovCpuName">--</div></div>
          <div class="hud-card stat-card"><div class="stat-top"><span class="stat-label">GPU USAGE</span><span class="stat-value" id="ovGpuPct">--%</span></div><div class="progress-track"><div class="progress-fill" id="ovGpuBar"></div></div><div class="stat-sub" id="ovGpuName">--</div></div>
          <div class="hud-card stat-card"><div class="stat-top"><span class="stat-label">RAM USAGE</span><span class="stat-value" id="ovRamPct">--%</span></div><div class="progress-track"><div class="progress-fill" id="ovRamBar"></div></div><div class="stat-sub" id="ovRamDetail">-- / -- GB</div></div>
          <div class="hud-card stat-card"><div class="stat-top"><span class="stat-label">NETWORK PING</span><span class="stat-value" id="ovPing">-- ms</span></div><div class="stat-sub" id="ovNetName">--</div><div class="stat-sub muted" id="ovDnsList">DNS: --</div></div>
        </div>
        <div class="hud-card info-banner">
          <div><h3 data-i18n="ov_safe_title">ระบบสำรองค่าเดิมอัตโนมัติ</h3><p data-i18n="ov_safe_desc">ทุกการปรับแต่งจะถูกบันทึกค่าเดิมไว้ก่อนเสมอ สามารถกด Restore ค่าเดิมได้ตลอดเวลา</p></div>
          <div class="banner-stats"><div><span class="muted">HWID</span> <strong id="ovHwid">--</strong></div><div><span class="muted" data-i18n="active_tweaks">ปรับแต่งแล้ว</span> <strong id="ovActiveCount">0</strong></div></div>
        </div>
        <div class="hud-card"><div class="card-head-row"><h3 data-i18n="recent_logs">บันทึกล่าสุด (Activity Log)</h3></div><div id="ovLogList" class="log-list"></div></div>
      </section>

      <section class="tab-panel" id="tab-network">
        <div class="panel-header">
          <div><span class="kicker">MODULE 01 • CONNECTIVITY</span><h2 data-i18n="net_title">1. Network Optimization</h2></div>
          <button class="btn-outline danger" data-restore-cat="network" type="button"><span data-i18n="restore_section">Restore ค่าเดิม (Network)</span></button>
        </div>
        <div class="hud-card mini-telemetry">
          <div><span class="muted" data-i18n="active_adapter">การ์ดเน็ตเวิร์ก:</span> <strong id="netAdapterName">--</strong></div>
          <div><span class="muted">Speed:</span> <strong id="netAdapterSpeed">--</strong></div>
          <div><span class="muted">DNS:</span> <strong id="netCurrentDns">--</strong></div>
          <div><span class="muted">Ping:</span> <strong id="netPingVal">-- ms</strong></div>
        </div>
        <div class="tweak-grid">
          <div class="hud-card tweak-card"><div class="tweak-info"><h3 data-i18n="net_tcpip_title">ปรับ TCP/IP</h3><p data-i18n="net_tcpip_desc">ปรับ Auto-Tuning, RSS, DefaultTTL, MaxUserPort และลด TCP Wait Delay</p></div><div class="tweak-actions"><button class="btn-primary" data-tweak="net_tcpip" type="button" data-i18n="apply">ปรับใช้งาน</button><button class="btn-ghost" data-restore-id="net_tcpip" type="button" data-i18n="restore">คืนค่าเดิม</button></div></div>
          <div class="hud-card tweak-card"><div class="tweak-info"><h3 data-i18n="net_dns_title">ปรับ DNS</h3><p data-i18n="net_dns_desc">เปลี่ยน DNS ความเร็วสูงและล้าง DNS Cache ทันที</p><div class="chip-row"><button class="chip-btn" data-dns="cloudflare" type="button">Cloudflare (1.1.1.1)</button><button class="chip-btn" data-dns="google" type="button">Google (8.8.8.8)</button><button class="chip-btn" data-dns="quad9" type="button">Quad9 (9.9.9.9)</button><button class="chip-btn" data-dns="auto" type="button">Auto (DHCP)</button></div></div><div class="tweak-actions"><button class="btn-ghost" data-restore-id="net_dns" type="button" data-i18n="restore">คืนค่าเดิม</button></div></div>
          <div class="hud-card tweak-card"><div class="tweak-info"><h3 data-i18n="net_adapter_title">ปรับ Network Adapter</h3><p data-i18n="net_adapter_desc">ปิดโหมดประหยัดพลังงานของ NIC, EEE และ Green Ethernet</p></div><div class="tweak-actions"><button class="btn-primary" data-tweak="net_adapter" type="button" data-i18n="apply">ปรับใช้งาน</button><button class="btn-ghost" data-restore-id="net_adapter" type="button" data-i18n="restore">คืนค่าเดิม</button></div></div>
          <div class="hud-card tweak-card"><div class="tweak-info"><div class="title-with-state"><h3 data-i18n="net_latency_title">ลด Network Latency</h3><span class="state-pill" id="state-net_latency">DEFAULT</span></div><p data-i18n="net_latency_desc">ปิด Nagle's Algorithm และ NetworkThrottlingIndex</p></div><div class="tweak-actions"><button class="btn-primary" data-tweak="net_latency" type="button" data-i18n="apply">ปรับใช้งาน</button><button class="btn-ghost" data-restore-id="net_latency" type="button" data-i18n="restore">คืนค่าเดิม</button></div></div>
        </div>
      </section>

      <section class="tab-panel" id="tab-cpu">
        <div class="panel-header">
          <div><span class="kicker">MODULE 02 • PROCESSOR</span><h2 data-i18n="cpu_title">2. CPU Optimization</h2></div>
          <button class="btn-outline danger" data-restore-cat="cpu" type="button"><span data-i18n="restore_section_cpu">Restore ค่าเดิม (CPU)</span></button>
        </div>
        <div class="hud-card monitor-card">
          <div class="monitor-top"><div><span class="muted" data-i18n="cpu_usage_label">ตรวจสอบ CPU Usage</span><h3 id="cpuModelTitle">--</h3></div><div class="big-metric" id="cpuBigPct">--%</div></div>
          <div class="progress-track lg"><div class="progress-fill" id="cpuBigBar"></div></div>
          <div class="monitor-meta"><span>Cores/Threads: <strong id="cpuCores">--</strong></span><span>Clock: <strong id="cpuClock">-- MHz</strong></span><span>Power Plan: <strong id="cpuPlanName">--</strong></span></div>
        </div>
        <div class="tweak-grid">
          <div class="hud-card tweak-card"><div class="tweak-info"><div class="title-with-state"><h3 data-i18n="cpu_power_title">ปรับ Power Plan</h3><span class="state-pill" id="state-cpu_powerplan">--</span></div><p data-i18n="cpu_power_desc">เลือกแผนพลังงานเพื่อปลดล็อกประสิทธิภาพ CPU</p><div class="chip-row"><button class="chip-btn" data-power="ultimate" type="button">Ultimate Performance</button><button class="chip-btn" data-power="high" type="button">High Performance</button><button class="chip-btn" data-power="balanced" type="button">Balanced</button></div></div><div class="tweak-actions"><button class="btn-ghost" data-restore-id="cpu_powerplan" type="button" data-i18n="restore">คืนค่าเดิม</button></div></div>
          <div class="hud-card tweak-card"><div class="tweak-info"><div class="title-with-state"><h3 data-i18n="cpu_sched_title">ปรับ CPU Scheduling</h3><span class="state-pill" id="state-cpu_scheduling">DEFAULT</span></div><p data-i18n="cpu_sched_desc">ตั้งค่า Win32PrioritySeparation = 0x26 และปิด Core Parking</p></div><div class="tweak-actions"><button class="btn-primary" data-tweak="cpu_scheduling" type="button" data-i18n="apply">ปรับใช้งาน</button><button class="btn-ghost" data-restore-id="cpu_scheduling" type="button" data-i18n="restore">คืนค่าเดิม</button></div></div>
          <div class="hud-card tweak-card"><div class="tweak-info"><div class="title-with-state"><h3 data-i18n="cpu_game_title">ปรับ Game Priority</h3><span class="state-pill" id="state-cpu_game_priority">DEFAULT</span></div><p data-i18n="cpu_game_desc">เพิ่ม Priority และ Scheduling Category ของเกมเป็น High</p></div><div class="tweak-actions"><button class="btn-primary" data-tweak="cpu_game_priority" type="button" data-i18n="apply">ปรับใช้งาน</button><button class="btn-ghost" data-restore-id="cpu_game_priority" type="button" data-i18n="restore">คืนค่าเดิม</button></div></div>
        </div>
      </section>

      <section class="tab-panel" id="tab-gpu">
        <div class="panel-header">
          <div><span class="kicker">MODULE 03 • GRAPHICS</span><h2 data-i18n="gpu_title">3. GPU Optimization</h2></div>
          <button class="btn-outline danger" data-restore-cat="gpu" type="button"><span data-i18n="restore_section_gpu">Restore ค่าเดิม (GPU)</span></button>
        </div>
        <div class="hud-card monitor-card">
          <div class="monitor-top"><div><span class="muted" data-i18n="gpu_usage_label">ตรวจสอบ GPU Usage</span><h3 id="gpuModelTitle">--</h3></div><div class="big-metric" id="gpuBigPct">--%</div></div>
          <div class="progress-track lg"><div class="progress-fill" id="gpuBigBar"></div></div>
          <div class="monitor-meta"><span>VRAM: <strong id="gpuVram">-- GB</strong></span><span>Driver: <strong id="gpuDriver">--</strong></span><span>Temp: <strong id="gpuTemp">-- °C</strong></span></div>
        </div>
        <div class="tweak-grid">
          <div class="hud-card tweak-card"><div class="tweak-info"><div class="title-with-state"><h3 data-i18n="gpu_nv_title">ปรับ NVIDIA Settings</h3><span class="state-pill" id="state-gpu_nvidia">DEFAULT</span></div><p data-i18n="gpu_nv_desc">ปรับ DirectX VRR/SwapEffect, ปิด Preemption และ PowerMizer Maximum Performance</p></div><div class="tweak-actions"><button class="btn-primary" data-tweak="gpu_nvidia" type="button" data-i18n="apply">ปรับใช้งาน</button><button class="btn-ghost" data-restore-id="gpu_nvidia" type="button" data-i18n="restore">คืนค่าเดิม</button></div></div>
          <div class="hud-card tweak-card"><div class="tweak-info"><div class="title-with-state"><h3 data-i18n="gpu_hags_title">เปิด Hardware-Accelerated GPU Scheduling</h3><span class="state-pill" id="state-gpu_hags">DEFAULT</span></div><p data-i18n="gpu_hags_desc">เปิด HAGS (HwSchMode = 2) เพื่อลด Latency ระหว่าง CPU และ GPU</p></div><div class="tweak-actions"><button class="btn-primary" data-tweak="gpu_hags" type="button" data-i18n="enable">เปิดใช้งาน</button><button class="btn-ghost" data-restore-id="gpu_hags" type="button" data-i18n="restore">คืนค่าเดิม</button></div></div>
          <div class="hud-card tweak-card"><div class="tweak-info"><div class="title-with-state"><h3 data-i18n="gpu_gamemode_title">ปรับ Game Mode</h3><span class="state-pill" id="state-gpu_gamemode">DEFAULT</span></div><p data-i18n="gpu_gamemode_desc">เปิด Windows Game Mode และปิด Game DVR เบื้องหลัง</p></div><div class="tweak-actions"><button class="btn-primary" data-tweak="gpu_gamemode" type="button" data-i18n="enable">เปิดใช้งาน</button><button class="btn-ghost" data-restore-id="gpu_gamemode" type="button" data-i18n="restore">คืนค่าเดิม</button></div></div>
        </div>
      </section>

      <section class="tab-panel" id="tab-ram">
        <div class="panel-header">
          <div><span class="kicker">MODULE 04 • MEMORY</span><h2 data-i18n="ram_title">4. RAM Optimization</h2></div>
          <div class="header-actions">
            <button class="btn-primary" id="cleanRamBtn" type="button" data-i18n="clean_ram">ล้าง RAM ที่ค้าง</button>
            <button class="btn-outline danger" id="closeBloatBtn" type="button" data-i18n="close_bloat">ปิดโปรแกรมที่ไม่จำเป็น</button>
            <button class="btn-outline" data-restore-cat="ram" type="button" data-i18n="restore">คืนค่าเดิม</button>
          </div>
        </div>
        <div class="hud-card monitor-card">
          <div class="monitor-top"><div><span class="muted" data-i18n="ram_usage_label">ตรวจสอบ RAM Usage</span><h3 id="ramUsedTitle">-- / -- GB</h3></div><div class="big-metric" id="ramBigPct">--%</div></div>
          <div class="progress-track lg"><div class="progress-fill" id="ramBigBar"></div></div>
          <div class="monitor-meta"><span>Available: <strong id="ramFreeText">-- GB</strong></span></div>
        </div>
        <div class="two-col">
          <div class="hud-card"><div class="card-head-row"><h3 data-i18n="bg_apps_monitor">ตรวจสอบ Background Apps</h3><button class="btn-ghost sm" id="refreshProcsBtn" type="button" data-i18n="refresh_short">รีเฟรช</button></div><div class="table-scroll"><table class="hud-table"><thead><tr><th>Process</th><th>RAM</th><th>Action</th></tr></thead><tbody id="procTableBody"></tbody></table></div></div>
          <div class="hud-card"><div class="card-head-row"><h3 data-i18n="startup_apps_mgr">จัดการ Startup Apps</h3><button class="btn-ghost sm" id="refreshStartupBtn" type="button" data-i18n="refresh_short">รีเฟรช</button></div><div class="table-scroll"><table class="hud-table"><thead><tr><th>App</th><th>Status</th><th>Toggle</th></tr></thead><tbody id="startupTableBody"></tbody></table></div></div>
        </div>
      </section>

      <section class="tab-panel" id="tab-windows">
        <div class="panel-header">
          <div><span class="kicker">MODULE 05 • OS TUNING</span><h2 data-i18n="win_title">5. Windows Optimization</h2></div>
          <button class="btn-outline danger" data-restore-cat="windows" type="button"><span data-i18n="restore_section_win">Restore ค่าเดิม (Windows)</span></button>
        </div>
        <div class="tweak-grid">
          <div class="hud-card tweak-card"><div class="tweak-info"><div class="title-with-state"><h3 data-i18n="win_bg_title">ปิด Background Apps ที่ไม่จำเป็น</h3><span class="state-pill" id="state-win_bg_apps">DEFAULT</span></div><p data-i18n="win_bg_desc">ปิดการทำงานเบื้องหลังของแอป UWP</p></div><div class="tweak-actions"><button class="btn-primary" data-tweak="win_bg_apps" type="button" data-i18n="apply">ปรับใช้งาน</button><button class="btn-ghost" data-restore-id="win_bg_apps" type="button" data-i18n="restore">คืนค่าเดิม</button></div></div>
          <div class="hud-card tweak-card"><div class="tweak-info"><div class="title-with-state"><h3 data-i18n="win_startup_title">จัดการ Startup</h3><span class="state-pill" id="state-win_startup">DEFAULT</span></div><p data-i18n="win_startup_desc">ลบ StartupDelayInMSec และเปิด Fast Startup</p></div><div class="tweak-actions"><button class="btn-primary" data-tweak="win_startup" type="button" data-i18n="apply">ปรับใช้งาน</button><button class="btn-ghost" data-restore-id="win_startup" type="button" data-i18n="restore">คืนค่าเดิม</button></div></div>
          <div class="hud-card tweak-card"><div class="tweak-info"><div class="title-with-state"><h3 data-i18n="win_reduce_title">ลดแอปที่ทำงานเบื้องหลัง</h3><span class="state-pill" id="state-win_reduce_bg">DEFAULT</span></div><p data-i18n="win_reduce_desc">ลด Telemetry, โฆษณา, คำแนะนำแอป และ GameDVR</p></div><div class="tweak-actions"><button class="btn-primary" data-tweak="win_reduce_bg" type="button" data-i18n="apply">ปรับใช้งาน</button><button class="btn-ghost" data-restore-id="win_reduce_bg" type="button" data-i18n="restore">คืนค่าเดิม</button></div></div>
        </div>
        <div class="hud-card">
          <div class="card-head-row">
            <div><h3 data-i18n="win_services_title">จัดการ Services</h3><p class="muted sm" data-i18n="win_services_desc">จัดการ Services ที่ไม่จำเป็นได้อย่างปลอดภัย</p></div>
            <div class="header-actions"><button class="btn-primary sm" id="optServicesBtn" type="button" data-i18n="opt_services">ปรับ Services แนะนำ</button><button class="btn-ghost sm" id="refreshServicesBtn" type="button" data-i18n="refresh_short">รีเฟรช</button></div>
          </div>
          <div class="table-scroll"><table class="hud-table"><thead><tr><th>Service</th><th>Status</th><th>StartType</th><th>Control</th></tr></thead><tbody id="servicesTableBody"></tbody></table></div>
        </div>
      </section>

      <section class="tab-panel" id="tab-restore">
        <div class="panel-header">
          <div><span class="kicker">MODULE 06 • RECOVERY</span><h2 data-i18n="restore_center_title">Backup &amp; Restore ค่าเดิม</h2></div>
          <button class="btn-primary" id="restoreAllMainBtn" type="button" data-i18n="restore_all">Restore ค่าเดิมทั้งหมด</button>
        </div>
        <div class="hud-card"><div class="card-head-row"><h3 data-i18n="saved_backups">รายการที่ปรับแต่งและสามารถคืนค่าเดิมได้</h3></div><div id="backupList" class="backup-list"></div></div>
      </section>
    </main>
  </div>

  <div id="toastContainer" class="toast-container"></div>

  <script>
const I18N = {
  th: {
    run_admin: "เปิดสิทธิ์ Admin", restore_all_short: "Restore ค่าเดิม",
    login_title: "เข้าสู่ระบบด้วย License Key", login_subtitle: "กรอกรหัสผ่านเพื่อปลดล็อก X9X Control Center",
    paste: "วาง", remember_pc: "จดจำการเข้าสู่ระบบบนเครื่องนี้", verify_license: "ตรวจสอบรหัสผ่าน",
    bound_pc: "ผูกกับเครื่องนี้", invalid_key: "รหัสผ่านไม่ถูกต้อง (รหัสผ่านคือ X9X)",
    nav_overview: "ภาพรวมระบบ", nav_network: "1. Network", nav_cpu: "2. CPU", nav_gpu: "3. GPU", nav_ram: "4. RAM", nav_windows: "5. Windows", nav_restore: "Restore ค่าเดิม",
    optimize_all: "Optimize ทั้งหมด (1-Click)", restore_all: "Restore ค่าเดิมทั้งหมด",
    ov_title: "ศูนย์ควบคุมระบบ (Control Center)", refresh: "รีเฟรช & วัด Ping", refresh_short: "รีเฟรช",
    ov_safe_title: "ระบบสำรองค่าเดิมอัตโนมัติ (Auto-Backup Enabled)", ov_safe_desc: "ทุกการปรับแต่ง Registry, Power Plan, DNS และ Services จะถูกบันทึกค่าเดิมไว้ก่อนเสมอ สามารถกด Restore ค่าเดิมได้ตลอดเวลา",
    active_tweaks: "ปรับแต่งแล้ว", recent_logs: "บันทึกล่าสุด (Activity Log)",
    net_title: "1. Network Optimization", restore_section: "Restore ค่าเดิม (Network)", active_adapter: "การ์ดเน็ตเวิร์ก:",
    net_tcpip_title: "ปรับ TCP/IP", net_tcpip_desc: "ปรับ Auto-Tuning, RSS, DefaultTTL, MaxUserPort และลด TCP Wait Delay เพื่อความเสถียร",
    net_dns_title: "ปรับ DNS", net_dns_desc: "เปลี่ยน DNS ความเร็วสูงและล้าง DNS Cache ทันที",
    net_adapter_title: "ปรับ Network Adapter", net_adapter_desc: "ปิดโหมดประหยัดพลังงานของ NIC, EEE และ Green Ethernet",
    net_latency_title: "ลด Network Latency", net_latency_desc: "ปิด Nagle's Algorithm (TcpAckFrequency / TCPNoDelay) และ NetworkThrottlingIndex",
    cpu_title: "2. CPU Optimization", restore_section_cpu: "Restore ค่าเดิม (CPU)", cpu_usage_label: "ตรวจสอบ CPU Usage",
    cpu_power_title: "ปรับ Power Plan", cpu_power_desc: "เลือกแผนพลังงานเพื่อปลดล็อกประสิทธิภาพสูงสุดของ CPU",
    cpu_sched_title: "ปรับ CPU Scheduling", cpu_sched_desc: "ตั้งค่า Win32PrioritySeparation = 0x26 และปิด CPU Core Parking",
    cpu_game_title: "ปรับ Game Priority", cpu_game_desc: "เพิ่มระดับ Priority และ Scheduling Category ของเกมเป็น High",
    gpu_title: "3. GPU Optimization", restore_section_gpu: "Restore ค่าเดิม (GPU)", gpu_usage_label: "ตรวจสอบ GPU Usage",
    gpu_nv_title: "ปรับ NVIDIA Settings", gpu_nv_desc: "ปรับ DirectX VRR/SwapEffect, ปิด Preemption และ PowerMizer Maximum Performance",
    gpu_hags_title: "เปิด Hardware-Accelerated GPU Scheduling", gpu_hags_desc: "เปิด HAGS (HwSchMode = 2) เพื่อลด Latency ระหว่าง CPU และ GPU",
    gpu_gamemode_title: "ปรับ Game Mode", gpu_gamemode_desc: "เปิด Windows Game Mode และปิด Game DVR เบื้องหลังที่กิน FPS",
    ram_title: "4. RAM Optimization", clean_ram: "ล้าง RAM ที่ค้าง", close_bloat: "ปิดโปรแกรมที่ไม่จำเป็น", ram_usage_label: "ตรวจสอบ RAM Usage",
    bg_apps_monitor: "ตรวจสอบ Background Apps", startup_apps_mgr: "จัดการ Startup Apps",
    win_title: "5. Windows Optimization", restore_section_win: "Restore ค่าเดิม (Windows)",
    win_bg_title: "ปิด Background Apps ที่ไม่จำเป็น", win_bg_desc: "ปิดการทำงานเบื้องหลังของแอป UWP และ Search Background Toggle",
    win_startup_title: "จัดการ Startup", win_startup_desc: "ลบ StartupDelayInMSec ให้บูตไวขึ้น และเปิด Fast Startup",
    win_reduce_title: "ลดแอปที่ทำงานเบื้องหลัง", win_reduce_desc: "ลด Telemetry, โฆษณา, คำแนะนำแอปอัตโนมัติ และ Background GameDVR",
    win_services_title: "จัดการ Services", win_services_desc: "จัดการ Services ที่ไม่จำเป็นได้อย่างปลอดภัย พร้อมบันทึกค่าเดิมก่อนเปลี่ยนแปลง", opt_services: "ปรับ Services แนะนำ",
    restore_center_title: "Backup & Restore ค่าเดิม", saved_backups: "รายการที่ปรับแต่งและสามารถคืนค่าเดิมได้",
    apply: "ปรับใช้งาน", enable: "เปิดใช้งาน", restore: "คืนค่าเดิม", no_backups: "ยังไม่มีรายการปรับแต่ง — ระบบอยู่ในค่าเดิมทั้งหมด"
  },
  en: {
    run_admin: "Run as Admin", restore_all_short: "Restore Defaults",
    login_title: "Sign in with your License Key", login_subtitle: "Enter your license key to unlock X9X",
    paste: "Paste", remember_pc: "Remember on this PC", verify_license: "Verify License",
    bound_pc: "bound to this PC", invalid_key: "Invalid License Key (Expected: X9X)",
    nav_overview: "Overview", nav_network: "1. Network", nav_cpu: "2. CPU", nav_gpu: "3. GPU", nav_ram: "4. RAM", nav_windows: "5. Windows", nav_restore: "Restore Defaults",
    optimize_all: "Optimize All (1-Click)", restore_all: "Restore All Defaults",
    ov_title: "System Control Center", refresh: "Refresh & Ping", refresh_short: "Refresh",
    ov_safe_title: "Automatic Backup Protection Enabled", ov_safe_desc: "Original Registry, Power Plan, DNS, and Service configurations are saved before every tweak so you can restore defaults anytime.",
    active_tweaks: "Active Tweaks", recent_logs: "Activity Log",
    net_title: "1. Network Optimization", restore_section: "Restore Defaults (Network)", active_adapter: "Active Adapter:",
    net_tcpip_title: "Optimize TCP/IP", net_tcpip_desc: "Configure Auto-Tuning, RSS, DefaultTTL, MaxUserPort, and lower TcpTimedWaitDelay.",
    net_dns_title: "Optimize DNS", net_dns_desc: "Switch to ultra-fast DNS resolvers and flush Windows DNS cache immediately.",
    net_adapter_title: "Optimize Network Adapter", net_adapter_desc: "Disable NIC power saving, EEE, and Green Ethernet throttling.",
    net_latency_title: "Reduce Network Latency", net_latency_desc: "Disable Nagle's Algorithm (TcpAckFrequency / TCPNoDelay) & NetworkThrottlingIndex.",
    cpu_title: "2. CPU Optimization", restore_section_cpu: "Restore Defaults (CPU)", cpu_usage_label: "CPU Usage Monitor",
    cpu_power_title: "Power Plan", cpu_power_desc: "Switch active Windows Power Plan to unlock maximum CPU performance.",
    cpu_sched_title: "CPU Scheduling", cpu_sched_desc: "Set Win32PrioritySeparation = 0x26 and unpark CPU cores.",
    cpu_game_title: "Game Priority", cpu_game_desc: "Elevate Multimedia Games GPU/CPU scheduling priority to High.",
    gpu_title: "3. GPU Optimization", restore_section_gpu: "Restore Defaults (GPU)", gpu_usage_label: "GPU Usage Monitor",
    gpu_nv_title: "NVIDIA / GPU Settings", gpu_nv_desc: "Tune DirectX VRR/SwapEffect, disable Preemption & enable NVIDIA Maximum Performance.",
    gpu_hags_title: "Hardware-Accelerated GPU Scheduling", gpu_hags_desc: "Enable HAGS (HwSchMode = 2) to reduce frame scheduling latency.",
    gpu_gamemode_title: "Game Mode", gpu_gamemode_desc: "Enable Windows Game Mode and turn off Game DVR background capture.",
    ram_title: "4. RAM Optimization", clean_ram: "Clean Working Set RAM", close_bloat: "Close Unnecessary Apps", ram_usage_label: "RAM Usage Monitor",
    bg_apps_monitor: "Background Apps Monitor", startup_apps_mgr: "Startup Apps Manager",
    win_title: "5. Windows Optimization", restore_section_win: "Restore Defaults (Windows)",
    win_bg_title: "Disable Unnecessary Background Apps", win_bg_desc: "Disable global UWP background app execution and background search toggle.",
    win_startup_title: "Startup Optimization", win_startup_desc: "Remove StartupDelayInMSec and enable Fast Startup.",
    win_reduce_title: "Reduce Background Overhead", win_reduce_desc: "Minimize Windows Telemetry, suggestions, advertising ID, and GameDVR policy.",
    win_services_title: "Services Manager", win_services_desc: "Safely manage non-essential Windows services with automatic backup.", opt_services: "Optimize Recommended Services",
    restore_center_title: "Backup & Restore Defaults", saved_backups: "Modified Tweaks Ready to Restore",
    apply: "Optimize", enable: "Enable", restore: "Restore", no_backups: "No active modifications — all settings are at defaults."
  }
};

let currentLang = "th";
let telemetryTimer = null;

function initStarfield() {
  const c = document.getElementById("starfield"), ctx = c.getContext("2d");
  let stars = [];
  function resize() {
    c.width = window.innerWidth; c.height = window.innerHeight;
    stars = Array.from({ length: 130 }, () => ({ x: Math.random()*c.width, y: Math.random()*c.height, r: Math.random()*1.45+0.3, a: Math.random()*0.7+0.15, da: (Math.random()-0.5)*0.012, vy: -(Math.random()*0.14+0.03) }));
  }
  resize(); window.addEventListener("resize", resize);
  (function frame() {
    ctx.clearRect(0, 0, c.width, c.height);
    for (const s of stars) {
      s.y += s.vy; if (s.y < -2) { s.y = c.height + 2; s.x = Math.random()*c.width; }
      s.a += s.da; if (s.a > 0.92 || s.a < 0.12) s.da *= -1;
      ctx.beginPath(); ctx.arc(s.x, s.y, s.r, 0, Math.PI*2); ctx.fillStyle = `rgba(255,255,255,${s.a.toFixed(2)})`; ctx.fill();
    }
    requestAnimationFrame(frame);
  })();
}

function initGlobe() {
  const c = document.getElementById("globeCanvas"); if (!c) return;
  const ctx = c.getContext("2d"), cx = c.width/2, cy = c.height/2;
  let angle = 0;
  (function draw() {
    ctx.clearRect(0, 0, c.width, c.height); angle += 0.007;
    const tickR = 112, total = 72;
    ctx.save(); ctx.translate(cx, cy); ctx.rotate(angle*0.25);
    for (let i=0; i<total; i++) {
      const a = (i/total)*Math.PI*2, maj = i%6===0, r2 = tickR + (maj?11:6);
      ctx.beginPath(); ctx.moveTo(Math.cos(a)*tickR, Math.sin(a)*tickR); ctx.lineTo(Math.cos(a)*r2, Math.sin(a)*r2);
      ctx.strokeStyle = maj ? "rgba(255,255,255,0.88)" : "rgba(255,255,255,0.34)"; ctx.lineWidth = maj ? 1.8 : 1.0; ctx.stroke();
    }
    ctx.beginPath(); ctx.arc(0,0,tickR-4,0,Math.PI*2); ctx.strokeStyle="rgba(255,255,255,0.16)"; ctx.lineWidth=1; ctx.stroke(); ctx.restore();

    const R = 68; ctx.save(); ctx.translate(cx, cy); ctx.strokeStyle="rgba(255,255,255,0.28)"; ctx.lineWidth=0.9;
    ctx.beginPath(); ctx.arc(0,0,R,0,Math.PI*2); ctx.stroke();
    for (let m=0; m<6; m++) {
      const phi = angle + (m*Math.PI)/6, rx = Math.abs(Math.cos(phi))*R;
      ctx.beginPath(); ctx.ellipse(0,0,Math.max(2,rx),R,0,0,Math.PI*2); ctx.strokeStyle=`rgba(255,255,255,${0.12+0.16*Math.abs(Math.sin(phi))})`; ctx.stroke();
    }
    for (let l=-2; l<=2; l++) {
      const yOff = (l/3)*R, latR = Math.sqrt(Math.max(0, R*R - yOff*yOff));
      ctx.beginPath(); ctx.ellipse(0,yOff,latR,latR*0.28,0,0,Math.PI*2); ctx.strokeStyle="rgba(255,255,255,0.18)"; ctx.stroke();
    }
    ctx.save(); ctx.rotate(-0.42); ctx.beginPath(); ctx.ellipse(0,0,92,26,0,0,Math.PI*2); ctx.strokeStyle="rgba(255,255,255,0.34)"; ctx.stroke();
    ctx.beginPath(); ctx.arc(Math.cos(angle*2.2)*92, Math.sin(angle*2.2)*26, 2.8, 0, Math.PI*2); ctx.fillStyle="#fff"; ctx.shadowBlur=10; ctx.shadowColor="#fff"; ctx.fill(); ctx.restore();
    ctx.save(); ctx.rotate(0.55); ctx.beginPath(); ctx.ellipse(0,0,86,22,0,0,Math.PI*2); ctx.strokeStyle="rgba(255,255,255,0.2)"; ctx.stroke(); ctx.restore();

    const grad = ctx.createRadialGradient(-7,-7,3,0,0,26);
    grad.addColorStop(0,"#fff"); grad.addColorStop(0.45,"#a7acb8"); grad.addColorStop(1,"rgba(25,27,32,0.9)");
    ctx.beginPath(); ctx.arc(0,0,24,0,Math.PI*2); ctx.fillStyle=grad; ctx.shadowBlur=26; ctx.shadowColor="rgba(255,255,255,0.55)"; ctx.fill();
    ctx.restore(); requestAnimationFrame(draw);
  })();
}

async function apiGet(u) { const r = await fetch(u, { cache: "no-store" }); return r.json(); }
async function apiPost(u, d = {}) { const r = await fetch(u, { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(d) }); return { status: r.status, data: await r.json() }; }
function toast(msg, ok = true) {
  const b = document.getElementById("toastContainer"), el = document.createElement("div");
  el.className = `toast ${ok ? "ok" : "err"}`; el.textContent = msg; b.appendChild(el);
  setTimeout(() => { el.style.opacity = "0"; setTimeout(() => el.remove(), 260); }, 3800);
}
function applyLanguage(lang) {
  currentLang = lang === "en" ? "en" : "th";
  const dict = I18N[currentLang];
  document.getElementById("langLabel").textContent = currentLang === "th" ? "ไทย" : "EN";
  document.querySelectorAll("[data-i18n]").forEach((el) => { const k = el.getAttribute("data-i18n"); if (dict[k]) el.textContent = dict[k]; });
}
function setStatePill(id, isOn, custom) {
  const el = document.getElementById(`state-${id}`); if (!el) return;
  el.classList.toggle("on", Boolean(isOn)); el.textContent = custom || (isOn ? "OPTIMIZED" : "DEFAULT");
}

async function refreshTelemetry(includePing = false) {
  try {
    const t = await apiGet(`/api/telemetry?ping=${includePing ? "1" : "0"}`);
    const badge = document.getElementById("adminBadge"), elev = document.getElementById("elevateBtn");
    if (t.admin) { badge.textContent = "ADMIN"; badge.className = "status-pill admin"; elev.classList.add("hidden"); }
    else { badge.textContent = "STANDARD"; badge.className = "status-pill"; elev.classList.remove("hidden"); }

    document.getElementById("ovCpuPct").textContent = `${t.cpu.percent}%`;
    document.getElementById("ovCpuBar").style.width = `${Math.min(100, t.cpu.percent)}%`;
    document.getElementById("ovCpuName").textContent = t.cpu.name;
    const gpuPct = t.gpu.percent !== null && t.gpu.percent !== undefined ? t.gpu.percent : 0;
    document.getElementById("ovGpuPct").textContent = t.gpu.percent !== null && t.gpu.percent !== undefined ? `${t.gpu.percent}%` : "N/A";
    document.getElementById("ovGpuBar").style.width = `${Math.min(100, gpuPct)}%`;
    document.getElementById("ovGpuName").textContent = t.gpu.name;
    document.getElementById("ovRamPct").textContent = `${t.ram.percent}%`;
    document.getElementById("ovRamBar").style.width = `${Math.min(100, t.ram.percent)}%`;
    document.getElementById("ovRamDetail").textContent = `${t.ram.used_gb} / ${t.ram.total_gb} GB`;

    const dnsStr = (t.network.adapter?.dns || []).join(", ") || "Auto (DHCP)";
    document.getElementById("ovNetName").textContent = t.network.adapter?.name || "--";
    document.getElementById("ovDnsList").textContent = `DNS: ${dnsStr}`;
    if (t.network.ping_ms !== null && t.network.ping_ms !== undefined) {
      document.getElementById("ovPing").textContent = `${t.network.ping_ms} ms`;
      document.getElementById("netPingVal").textContent = `${t.network.ping_ms} ms`;
    }
    document.getElementById("ovHwid").textContent = t.hwid;
    document.getElementById("netAdapterName").textContent = t.network.adapter?.name || "--";
    document.getElementById("netAdapterSpeed").textContent = t.network.adapter?.speed || "--";
    document.getElementById("netCurrentDns").textContent = dnsStr;

    document.getElementById("cpuModelTitle").textContent = t.cpu.name;
    document.getElementById("cpuBigPct").textContent = `${t.cpu.percent}%`;
    document.getElementById("cpuBigBar").style.width = `${Math.min(100, t.cpu.percent)}%`;
    document.getElementById("cpuCores").textContent = `${t.cpu.cores}C / ${t.cpu.threads}T`;
    document.getElementById("cpuClock").textContent = t.cpu.mhz ? `${t.cpu.mhz} MHz` : "--";
    document.getElementById("cpuPlanName").textContent = t.cpu.power_plan?.name || "--";

    document.getElementById("gpuModelTitle").textContent = t.gpu.name;
    document.getElementById("gpuBigPct").textContent = t.gpu.percent !== null && t.gpu.percent !== undefined ? `${t.gpu.percent}%` : "N/A";
    document.getElementById("gpuBigBar").style.width = `${Math.min(100, gpuPct)}%`;
    document.getElementById("gpuVram").textContent = t.gpu.vram_gb ? `${t.gpu.vram_gb} GB` : "--";
    document.getElementById("gpuDriver").textContent = t.gpu.driver || "--";
    document.getElementById("gpuTemp").textContent = t.gpu.temp_c !== null && t.gpu.temp_c !== undefined ? `${t.gpu.temp_c} °C` : "--";

    document.getElementById("ramUsedTitle").textContent = `${t.ram.used_gb} / ${t.ram.total_gb} GB`;
    document.getElementById("ramBigPct").textContent = `${t.ram.percent}%`;
    document.getElementById("ramBigBar").style.width = `${Math.min(100, t.ram.percent)}%`;
    document.getElementById("ramFreeText").textContent = `${t.ram.free_gb} GB`;

    const tw = t.tweaks || {};
    setStatePill("net_latency", tw.net_latency);
    setStatePill("cpu_powerplan", tw.cpu_powerplan, tw.cpu_powerplan_name || "CUSTOM");
    setStatePill("cpu_scheduling", tw.cpu_scheduling);
    setStatePill("cpu_game_priority", tw.cpu_game_priority);
    setStatePill("gpu_nvidia", tw.gpu_nvidia);
    setStatePill("gpu_hags", tw.gpu_hags);
    setStatePill("gpu_gamemode", tw.gpu_gamemode);
    setStatePill("win_bg_apps", tw.win_bg_apps);
    setStatePill("win_startup", tw.win_startup);
    setStatePill("win_reduce_bg", tw.win_reduce_bg);
  } catch (e) {}
}

function renderBackups(summary) {
  if (!summary) return;
  document.getElementById("backupCountBadge").textContent = summary.active_count || 0;
  document.getElementById("ovActiveCount").textContent = summary.active_count || 0;
  const logBox = document.getElementById("ovLogList"), logs = summary.history || [];
  logBox.innerHTML = logs.length ? logs.slice(0, 12).map((l) => `<div class="log-row"><div><strong>${l.action}</strong> — <span class="muted">${l.detail}</span></div><span class="log-time">${l.time}</span></div>`).join("") : `<div class="log-row"><span class="muted">No actions recorded yet.</span></div>`;
  const bList = document.getElementById("backupList"), items = summary.items || [];
  bList.innerHTML = items.length ? items.map((it) => `<div class="backup-row"><div><strong>${it.title}</strong><div class="muted sm">${it.category.toUpperCase()} · ${it.reg_count} Registry / ${it.cmd_keys.length} System state · ${it.timestamp}</div></div><button class="btn-outline sm" data-restore-id="${it.id}" type="button">${I18N[currentLang].restore}</button></div>`).join("") : `<div class="backup-row"><span class="muted">${I18N[currentLang].no_backups}</span></div>`;
}

async function refreshBackups() { renderBackups(await apiGet("/api/backups")); }
async function refreshProcesses() {
  const data = await apiGet("/api/processes");
  document.getElementById("procTableBody").innerHTML = (data.processes || []).map((p) => `<tr><td>${p.name} <span class="muted">(${p.pid})</span></td><td>${p.mem_mb} MB</td><td>${p.protected ? `<span class="muted sm">Protected</span>` : `<button class="btn-ghost sm" data-kill-pid="${p.pid}" type="button">End</button>`}</td></tr>`).join("");
}
async function refreshStartupApps() {
  const data = await apiGet("/api/startup");
  document.getElementById("startupTableBody").innerHTML = (data.startup || []).map((s) => `<tr><td title="${(s.command||"").replace(/"/g,"&quot;")}">${s.name} <span class="muted">(${s.hive})</span></td><td><span class="state-pill ${s.enabled?"on":""}">${s.enabled?"ON":"OFF"}</span></td><td><button class="btn-ghost sm" data-startup-hive="${s.hive}" data-startup-name="${s.name.replace(/"/g,"&quot;")}" data-startup-next="${!s.enabled}" type="button">${s.enabled?"Disable":"Enable"}</button></td></tr>`).join("");
}
async function refreshServices() {
  const data = await apiGet("/api/services");
  document.getElementById("servicesTableBody").innerHTML = (data.services || []).map((sv) => {
    const label = currentLang === "th" ? sv.label_th : sv.label_en, desc = currentLang === "th" ? sv.desc_th : sv.desc_en;
    return `<tr><td><div><strong>${label}</strong></div><div class="muted sm">${desc}</div></td><td><span class="state-pill ${sv.status==="Running"?"on":""}">${sv.status}</span></td><td>${sv.start_type}</td><td><div class="tweak-actions"><button class="btn-ghost sm" data-svc="${sv.name}" data-svc-mode="Disabled" type="button">Disable</button><button class="btn-ghost sm" data-svc="${sv.name}" data-svc-mode="Manual" type="button">Manual</button><button class="btn-ghost sm" data-svc="${sv.name}" data-svc-mode="Automatic" type="button">Auto</button></div></td></tr>`;
  }).join("");
}

async function runTweak(payload) {
  const { data } = await apiPost("/api/tweak", payload);
  toast(data.message || "Done", Boolean(data.ok));
  if (data.backups) renderBackups(data.backups);
  await refreshTelemetry(payload.action === "net_dns");
}
async function runRestore(payload) {
  const { data } = await apiPost("/api/restore", payload);
  toast(data.message || "Restored", Boolean(data.ok));
  if (data.backups) renderBackups(data.backups);
  await refreshTelemetry(true); await refreshServices(); await refreshStartupApps();
}
function enterDashboard() {
  document.getElementById("loginView").classList.add("hidden");
  document.getElementById("dashboardView").classList.remove("hidden");
  document.getElementById("adminBadge").classList.remove("hidden");
  document.getElementById("globalRestoreTopBtn").classList.remove("hidden");
  document.getElementById("lockBtn").classList.remove("hidden");
  refreshTelemetry(true); refreshBackups(); refreshProcesses(); refreshStartupApps(); refreshServices();
  if (telemetryTimer) clearInterval(telemetryTimer);
  telemetryTimer = setInterval(() => refreshTelemetry(false), 3000);
}
function lockToLogin() {
  if (telemetryTimer) clearInterval(telemetryTimer);
  document.getElementById("dashboardView").classList.add("hidden");
  document.getElementById("loginView").classList.remove("hidden");
  document.getElementById("adminBadge").classList.add("hidden");
  document.getElementById("elevateBtn").classList.add("hidden");
  document.getElementById("globalRestoreTopBtn").classList.add("hidden");
  document.getElementById("lockBtn").classList.add("hidden");
  document.getElementById("licenseInput").value = "";
}

window.addEventListener("DOMContentLoaded", async () => {
  initStarfield(); initGlobe();
  const init = await apiGet("/api/init");
  document.getElementById("hwidText").textContent = init.hwid || "UNKNOWN";
  applyLanguage(init.config?.language || "th");
  document.getElementById("rememberChk").checked = Boolean(init.config?.remember_pc);
  renderBackups(init.backups);
  if (init.auto_unlock) enterDashboard();

  document.getElementById("winClose").addEventListener("click", async () => { await apiPost("/api/window", { command: "close" }); window.close(); });
  document.getElementById("langBtn").addEventListener("click", async () => {
    const next = currentLang === "th" ? "en" : "th"; applyLanguage(next);
    await apiPost("/api/config", { language: next }); refreshServices(); refreshBackups();
  });
  document.getElementById("elevateBtn").addEventListener("click", () => apiPost("/api/elevate", {}));
  document.getElementById("lockBtn").addEventListener("click", async () => { await apiPost("/api/logout", {}); lockToLogin(); });
  document.getElementById("pasteBtn").addEventListener("click", async () => {
    let txt = ""; try { txt = await navigator.clipboard.readText(); } catch { txt = (await apiGet("/api/clipboard")).text || ""; }
    if (txt) { document.getElementById("licenseInput").value = txt.trim(); document.getElementById("licenseInput").focus(); }
  });
  document.getElementById("toggleEyeBtn").addEventListener("click", () => { const i = document.getElementById("licenseInput"); i.type = i.type === "password" ? "text" : "password"; });
  document.getElementById("loginForm").addEventListener("submit", async (e) => {
    e.preventDefault();
    const inp = document.getElementById("licenseInput"), wrap = document.getElementById("keyInputWrap"), errEl = document.getElementById("loginError");
    const { status } = await apiPost("/api/auth", { key: inp.value.trim(), remember: document.getElementById("rememberChk").checked });
    if (status === 200) { errEl.classList.add("hidden"); enterDashboard(); }
    else { errEl.textContent = I18N[currentLang].invalid_key; errEl.classList.remove("hidden"); wrap.classList.remove("shake"); void wrap.offsetWidth; wrap.classList.add("shake"); }
  });

  document.querySelectorAll(".nav-item").forEach((btn) => {
    btn.addEventListener("click", () => {
      document.querySelectorAll(".nav-item").forEach((b) => b.classList.remove("active"));
      document.querySelectorAll(".tab-panel").forEach((p) => p.classList.remove("active"));
      btn.classList.add("active");
      const tabId = btn.getAttribute("data-tab");
      document.getElementById(`tab-${tabId}`).classList.add("active");
      if (tabId === "ram") { refreshProcesses(); refreshStartupApps(); }
      else if (tabId === "windows") refreshServices();
      else if (tabId === "restore") refreshBackups();
    });
  });

  document.getElementById("refreshTelemetryBtn").addEventListener("click", () => refreshTelemetry(true));
  document.getElementById("optimizeAllBtn").addEventListener("click", () => runTweak({ action: "optimize_all" }));
  document.getElementById("restoreAllSidebarBtn").addEventListener("click", () => runRestore({ scope: "all" }));
  document.getElementById("restoreAllMainBtn").addEventListener("click", () => runRestore({ scope: "all" }));
  document.getElementById("globalRestoreTopBtn").addEventListener("click", () => runRestore({ scope: "all" }));
  document.getElementById("cleanRamBtn").addEventListener("click", () => runTweak({ action: "ram_clean" }));
  document.getElementById("closeBloatBtn").addEventListener("click", async () => { await runTweak({ action: "ram_close_bloat" }); refreshProcesses(); });
  document.getElementById("refreshProcsBtn").addEventListener("click", refreshProcesses);
  document.getElementById("refreshStartupBtn").addEventListener("click", refreshStartupApps);
  document.getElementById("refreshServicesBtn").addEventListener("click", refreshServices);
  document.getElementById("optServicesBtn").addEventListener("click", async () => { await runTweak({ action: "win_services_optimize" }); refreshServices(); });

  document.body.addEventListener("click", async (e) => {
    const t = e.target.closest("button"); if (!t) return;
    if (t.dataset.tweak) await runTweak({ action: t.dataset.tweak });
    else if (t.dataset.dns) await runTweak({ action: "net_dns", preset: t.dataset.dns });
    else if (t.dataset.power) await runTweak({ action: "cpu_powerplan", mode: t.dataset.power });
    else if (t.dataset.restoreId) await runRestore({ scope: "tweak", id: t.dataset.restoreId });
    else if (t.dataset.restoreCat) await runRestore({ scope: "category", category: t.dataset.restoreCat });
    else if (t.dataset.killPid) { await runTweak({ action: "ram_kill", pid: Number(t.dataset.killPid) }); refreshProcesses(); }
    else if (t.dataset.startupName) { await runTweak({ action: "ram_startup_toggle", hive: t.dataset.startupHive, name: t.dataset.startupName, enable: t.dataset.startupNext === "true" }); refreshStartupApps(); }
    else if (t.dataset.svc) { await runTweak({ action: "win_service", name: t.dataset.svc, mode: t.dataset.svcMode }); refreshServices(); }
  });
});
  </script>
</body>
</html>
'@

    # -----------------------------------------------------------------------
    # Local HTTP Server + Standalone App Window Launch
    # -----------------------------------------------------------------------
    $tcp = New-Object System.Net.Sockets.TcpListener([Net.IPAddress]::Loopback, 0)
    $tcp.Start()
    $Port = $tcp.LocalEndpoint.Port
    $tcp.Stop()

    $BaseUrl = "http://127.0.0.1:$Port/"
    $Listener = New-Object System.Net.HttpListener
    $Listener.Prefixes.Add($BaseUrl)
    $Listener.Start()

    # Launch standalone app window via Microsoft Edge (--app mode)
    $EdgePaths = @(
        "${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe",
        "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe"
    )
    $EdgeExe = $EdgePaths | Where-Object { Test-Path $_ } | Select-Object -First 1
    $UiProcess = $null
    $EdgeProfile = Join-Path $DataDir "edge_profile"

    if ($EdgeExe) {
        $UiProcess = Start-Process -FilePath $EdgeExe -ArgumentList "--app=$BaseUrl", "--window-size=1220,760", "--user-data-dir=`"$EdgeProfile`"" -PassThru
    } else {
        Start-Process $BaseUrl
    }

    function Send-Response($Context, [int]$StatusCode, [string]$ContentType, [string]$BodyText) {
        $resp = $Context.Response
        $resp.StatusCode = $StatusCode
        $resp.ContentType = $ContentType
        $resp.Headers.Add("Cache-Control", "no-store")
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($BodyText)
        $resp.ContentLength64 = $bytes.Length
        $resp.OutputStream.Write($bytes, 0, $bytes.Length)
        $resp.OutputStream.Close()
    }

    function Read-JsonBody($Request) {
        if (-not $Request.HasEntityBody) { return @{} }
        $sr = New-Object System.IO.StreamReader($Request.InputStream, [System.Text.Encoding]::UTF8)
        $raw = $sr.ReadToEnd()
        $sr.Close()
        if ([string]::IsNullOrWhiteSpace($raw)) { return @{} }
        try { return ($raw | ConvertFrom-Json) } catch { return @{} }
    }

    $Running = $true
    try {
        while ($Running -and $Listener.IsListening) {
            if ($UiProcess -and $UiProcess.HasExited) { break }
            $async = $Listener.BeginGetContext($null, $null)
            while (-not $async.AsyncWaitHandle.WaitOne(250)) {
                if ($UiProcess -and $UiProcess.HasExited) {
                    $Running = $false
                    break
                }
            }
            if (-not $Running) { break }
            $ctx = $Listener.EndGetContext($async)
            $req = $ctx.Request
            $path = $req.Url.AbsolutePath
            $method = $req.HttpMethod

            if ($method -eq "GET" -and $path -eq "/") {
                Send-Response $ctx 200 "text/html; charset=utf-8" $HtmlPage
                continue
            }
            if ($method -eq "GET" -and $path -eq "/api/init") {
                $hwid = Get-HWID
                $cfg = Get-X9XConfig
                $autoUnlock = ($cfg.remember_pc -eq $true) -and ($cfg.unlocked_hwid -eq $hwid)
                $payload = [pscustomobject]@{
                    hwid        = $hwid
                    admin       = (Test-IsAdmin)
                    config      = $cfg
                    auto_unlock = $autoUnlock
                    backups     = (Get-BackupSummary)
                } | ConvertTo-Json -Depth 10
                Send-Response $ctx 200 "application/json; charset=utf-8" $payload
                continue
            }
            if ($method -eq "GET" -and $path -eq "/api/telemetry") {
                $incPing = ($req.QueryString["ping"] -eq "1")
                $payload = (Get-FullTelemetry $incPing) | ConvertTo-Json -Depth 10
                Send-Response $ctx 200 "application/json; charset=utf-8" $payload
                continue
            }
            if ($method -eq "GET" -and $path -eq "/api/processes") {
                $payload = ([pscustomobject]@{ processes = @(Get-X9XProcesses) }) | ConvertTo-Json -Depth 6
                Send-Response $ctx 200 "application/json; charset=utf-8" $payload
                continue
            }
            if ($method -eq "GET" -and $path -eq "/api/startup") {
                $payload = ([pscustomobject]@{ startup = @(Get-X9XStartupApps) }) | ConvertTo-Json -Depth 6
                Send-Response $ctx 200 "application/json; charset=utf-8" $payload
                continue
            }
            if ($method -eq "GET" -and $path -eq "/api/services") {
                $payload = ([pscustomobject]@{ services = @(Get-X9XServices) }) | ConvertTo-Json -Depth 6
                Send-Response $ctx 200 "application/json; charset=utf-8" $payload
                continue
            }
            if ($method -eq "GET" -and $path -eq "/api/backups") {
                $payload = (Get-BackupSummary) | ConvertTo-Json -Depth 10
                Send-Response $ctx 200 "application/json; charset=utf-8" $payload
                continue
            }
            if ($method -eq "GET" -and $path -eq "/api/clipboard") {
                $txt = ""
                try { $txt = (Get-Clipboard -Raw) } catch {}
                Send-Response $ctx 200 "application/json; charset=utf-8" (([pscustomobject]@{ text = [string]$txt }) | ConvertTo-Json)
                continue
            }

            if ($method -eq "POST") {
                $body = Read-JsonBody $req
                if ($path -eq "/api/auth") {
                    $key = ([string]$body.key).Trim()
                    $rem = [bool]$body.remember
                    $hwid = Get-HWID
                    if ($key -ceq $LicenseKey) {
                        Save-X9XConfig @{ remember_pc = $rem; unlocked_hwid = $(if ($rem) { $hwid } else { "" }) } | Out-Null
                        Send-Response $ctx 200 "application/json; charset=utf-8" (([pscustomobject]@{ ok = $true; hwid = $hwid }) | ConvertTo-Json)
                    } else {
                        Send-Response $ctx 401 "application/json; charset=utf-8" (([pscustomobject]@{ ok = $false; error = "Invalid License Key" }) | ConvertTo-Json)
                    }
                    continue
                }
                if ($path -eq "/api/logout") {
                    Save-X9XConfig @{ remember_pc = $false; unlocked_hwid = "" } | Out-Null
                    Send-Response $ctx 200 "application/json; charset=utf-8" '{"ok":true}'
                    continue
                }
                if ($path -eq "/api/config") {
                    $upd = @{}
                    if ($body.language -in @("th", "en")) { $upd["language"] = $body.language }
                    $cfg = Save-X9XConfig $upd
                    Send-Response $ctx 200 "application/json; charset=utf-8" (([pscustomobject]@{ ok = $true; config = $cfg }) | ConvertTo-Json -Depth 6)
                    continue
                }
                if ($path -eq "/api/tweak") {
                    $res = Invoke-Tweak ([string]$body.action) $body
                    $res["backups"] = Get-BackupSummary
                    Send-Response $ctx 200 "application/json; charset=utf-8" ($res | ConvertTo-Json -Depth 10)
                    continue
                }
                if ($path -eq "/api/restore") {
                    $res = Invoke-Restore ([string]$body.scope) ([string]$body.id) ([string]$body.category)
                    $res["backups"] = Get-BackupSummary
                    Send-Response $ctx 200 "application/json; charset=utf-8" ($res | ConvertTo-Json -Depth 10)
                    continue
                }
                if ($path -eq "/api/elevate") {
                    try {
                        $RunnerPath = Join-Path $DataDir "x9x-elevated.ps1"
                        $ScriptBody = "function Start-X9X {`r`n${function:Start-X9X}`r`n}`r`nStart-X9X`r`n"
                        [System.IO.File]::WriteAllText($RunnerPath, $ScriptBody, (New-Object System.Text.UTF8Encoding($true)))
                        Start-Process -FilePath "powershell.exe" -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$RunnerPath`""
                        Send-Response $ctx 200 "application/json; charset=utf-8" '{"ok":true}'
                        if ($UiProcess -and -not $UiProcess.HasExited) { $UiProcess.CloseMainWindow() | Out-Null }
                        $Running = $false
                    } catch {
                        Send-Response $ctx 500 "application/json; charset=utf-8" '{"ok":false}'
                    }
                    continue
                }
                if ($path -eq "/api/window") {
                    Send-Response $ctx 200 "application/json; charset=utf-8" '{"ok":true}'
                    if ($body.command -eq "close") { $Running = $false }
                    continue
                }
            }

            Send-Response $ctx 404 "application/json; charset=utf-8" '{"error":"Not Found"}'
        }
    } finally {
        if ($Listener.IsListening) { $Listener.Stop() }
        $Listener.Close()
    }
}

Start-X9X
