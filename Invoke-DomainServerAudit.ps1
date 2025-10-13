#Requires -RunAsAdministrator
#Requires -Modules ActiveDirectory

<#
.SYNOPSIS
    Optimized Domain-Wide Windows Server Audit using Invoke-Command Remoting.
.DESCRIPTION
    Enumerates all Windows Servers in the AD domain and audits them in parallel via Invoke-Command.
    Generates per-server HTML and CSV reports in the output directory. Tuned for speed with throttling.
.PARAMETER OutputPath
    UNC path for reports (e.g., "\\fileserver\Audits"). Creates timestamped subfolder.
.PARAMETER EventLogDays
    Days back for event logs (default: 3).
.PARAMETER LoginHistoryDays
    Days back for logins (default: 7).
.PARAMETER ThrottleLimit
    Concurrent remote connections (default: 10; dynamic: min(10, logical cores / 2)).
.PARAMETER Credential
    Optional PSCredential for remoting (prompts if not provided).
.EXAMPLE
    .\Invoke-DomainServerAudit.ps1 -OutputPath "\\shared\Audits" -ThrottleLimit 8
#>

[CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'High')]
param(
    [Parameter(Mandatory = $true)]
    [string]$OutputPath,

    [Parameter(Mandatory = $false)]
    [int]$EventLogDays = 3,

    [Parameter(Mandatory = $false)]
    [int]$LoginHistoryDays = 7,

    [Parameter(Mandatory = $false)]
    [int]$ThrottleLimit,

    [Parameter(Mandatory = $false)]
    [PSCredential]$Credential
)

if (-not $ThrottleLimit) {
    $LogicalCores = (Get-CimInstance Win32_Processor | Measure-Object -Property NumberOfLogicalProcessors -Sum).Sum
    $ThrottleLimit = [Math]::Min(10, [Math]::Floor($LogicalCores / 2))
    Write-Verbose "Dynamic ThrottleLimit: $ThrottleLimit (based on $LogicalCores logical cores)"
}

# Error Handling: Verify OutputPath accessibility
try {
    if (-not (Test-Path $OutputPath -PathType Container)) {
        throw "Output path '$OutputPath' is inaccessible (does not exist or no permissions)."
    }
    Write-Verbose "Output path verified: $OutputPath"
} catch {
    Write-Error "Failed to access output path: $($_.Exception.Message)"
    return
}

if ($PSCmdlet.ShouldProcess("Domain '$env:USERDNSDOMAIN' with ThrottleLimit $ThrottleLimit", "Run Optimized Domain-Wide Server Audit")) {
    Write-Verbose "Starting optimized audit with ThrottleLimit: $ThrottleLimit"
    Write-Warning "Expected runtime: ~1-2 min per 10 servers; monitor network usage."

    # Ensure output path (UNC)
    $Timestamp = Get-Date -Format 'yyyyMMdd_HHmmss'
    $ReportDir = Join-Path $OutputPath "DomainAudit_$Timestamp"
    try {
        New-Item -Path $ReportDir -ItemType Directory -Force -ErrorAction Stop | Out-Null
        Write-Output "Reports will save to: $ReportDir"
    } catch {
        Write-Error "Failed to create report directory '$ReportDir': $($_.Exception.Message)"
        return
    }

    # Enumerate servers (enabled, server OS, skip DCs)
    try {
        Write-Verbose "Enumerating servers..."
        $Servers = Get-ADComputer -Filter {Enabled -eq $true -and OperatingSystem -like "*Server*"} -Properties OperatingSystem, DistinguishedName -ErrorAction Stop |
                   Where-Object { $_.OperatingSystem -notlike "*Domain Controller*" } |
                   Select-Object -ExpandProperty Name |
                   Sort-Object
    } catch {
        Write-Error "Failed to enumerate servers: $($_.Exception.Message)"
        return
    }

    if ($Servers.Count -eq 0) {
        Write-Error "No servers found."
        return
    }
    Write-Output "Auditing $($Servers.Count) servers in parallel (ThrottleLimit: $ThrottleLimit)."

    # Remote Audit ScriptBlock: Full modified original function (uses $env:COMPUTERNAME for server-specific paths)
    $RemoteAuditBlock = {
        param($EventLogDays, $LoginHistoryDays, $ReportDirPath)

        $ServerName = $env:COMPUTERNAME
        $ReportPathBase = Join-Path $ReportDirPath "${ServerName}_Audit.html"

        # Initialize data collection for CSV
        $AllAuditData = New-Object System.Collections.ArrayList
        $ServerNameProp = $ServerName

        # Pre-fetch reusable CIM/WMI objects
        $os = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
        $processor = Get-CimInstance Win32_Processor -ErrorAction SilentlyContinue
        
        # Distinguished Name
        $DistinguishedName = "Not available"
        try {
            $searcher = New-Object System.DirectoryServices.DirectorySearcher
            $searcher.Filter = "(&(objectCategory=computer)(name=$ServerName))"
            $searcher.PropertiesToLoad.Add("distinguishedName") | Out-Null
            $result = $searcher.FindOne()
            if ($result) {
                $DistinguishedName = $result.Properties["distinguishedname"][0]
            }
        } catch {
            $DistinguishedName = "Error: $($_.Exception.Message)"
        }

        # Uptime
        $UptimeString = "Unable to calculate"
        if ($os) {
            $lastBootTime = $os.LastBootUpTime
            $uptime = (Get-Date) - $lastBootTime
            $days = $uptime.Days
            $hours = $uptime.Hours
            $minutes = $uptime.Minutes
            $UptimeString = "$days day(s), $hours hour(s), $minutes minute(s)"
        }

        # Initialize HTML
        $HTMLReport = @"
<!DOCTYPE html>
<html>
<head>
    <title>Server Audit Report - $ServerName</title>
    <style>
        body { font-family: Arial, sans-serif; margin: 20px; background-color: #f5f5f5; }
        h1 { color: #2c3e50; border-bottom: 3px solid #3498db; padding-bottom: 10px; }
        h2 { color: #34495e; margin-top: 30px; border-bottom: 2px solid #95a5a6; padding-bottom: 5px; }
        h3 { color: #2c3e50; margin-top: 20px; font-size: 18px; }
        table { border-collapse: collapse; width: 100%; margin: 20px 0; background-color: white; box-shadow: 0 2px 4px rgba(0,0,0,0.1); }
        th { background-color: #3498db; color: white; padding: 12px; text-align: left; }
        td { padding: 10px; border-bottom: 1px solid #ddd; word-break: break-all; }
        tr:nth-child(even) { background-color: #f9f9f9; }
        tr:hover { background-color: #e0f2f1; }
        .info-box { padding: 15px; margin: 10px 0; border-left: 4px solid #3498db; box-shadow: 0 2px 4px rgba(0,0,0,0.1); background-color: white; }
        .warning { border-left-color: #f39c12; background-color: #fff3cd; }
        .success { border-left-color: #2ecc71; background-color: #d4edda; }
        .error { border-left-color: #e74c3c; background-color: #f8d7da; }
        .dn { font-family: 'Courier New', monospace; }
    </style>
</head>
<body>
    <h1>Server Audit Report - $ServerName</h1>
    <div class="info-box">
        <strong>Report Generated:</strong> $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')<br>
        <strong>Operating System:</strong> $($os.Caption)<br>
        <strong>Server Uptime:</strong> $UptimeString<br>
        <strong>Distinguished Name:</strong> <span class="dn">$DistinguishedName</span>
    </div>
"@

        # ============================================
        # Section 1: CPU Information
        # ============================================
        try {
            $cpuUsage = (Get-Counter '\Processor(_Total)\% Processor Time' -SampleInterval 1 -MaxSamples 3 -ErrorAction Stop | 
                         Select-Object -ExpandProperty CounterSamples | 
                         Measure-Object -Property CookedValue -Average).Average
            
            $cpuData = [PSCustomObject]@{
                Section = 'CPU'
                ServerName = $ServerNameProp
                Name = $processor.Name
                Cores = $processor.NumberOfCores
                LogicalProcessors = $processor.NumberOfLogicalProcessors
                MaxClockSpeed = "$($processor.MaxClockSpeed) MHz"
                CurrentLoad = "$([Math]::Round($processor.LoadPercentage, 2))%"
                AverageUsage = "$([Math]::Round($cpuUsage, 2))%"
            }
            $null = $AllAuditData.Add($cpuData)

            $HTMLReport += "<h2>CPU Information</h2>"
            $HTMLReport += $cpuData | Select-Object Name, Cores, LogicalProcessors, MaxClockSpeed, CurrentLoad, AverageUsage | ConvertTo-Html -Fragment
            
            $HTMLReport += "<div class='info-box success'><strong>CPU Status:</strong> $($processor.NumberOfCores) cores, $($processor.NumberOfLogicalProcessors) logical processors detected</div>"
        } catch {
            $cpuError = [PSCustomObject]@{ Section = 'CPU'; ServerName = $ServerNameProp; Error = $_.Exception.Message }
            $null = $AllAuditData.Add($cpuError)
            $HTMLReport += "<h2>CPU Information</h2><div class='info-box warning'>Error retrieving CPU information: $($_.Exception.Message)</div>"
        }

        # ============================================
        # Section 2: Memory Information
        # ============================================
        try {
            $totalMemoryGB = [Math]::Round($os.TotalVisibleMemorySize / 1MB, 2)
            $freeMemoryGB = [Math]::Round($os.FreePhysicalMemory / 1MB, 2)
            $usedMemoryGB = [Math]::Round($totalMemoryGB - $freeMemoryGB, 2)
            $memoryUsagePercent = [Math]::Round(($usedMemoryGB / $totalMemoryGB) * 100, 2)
            
            $memData = [PSCustomObject]@{
                Section = 'Memory'
                ServerName = $ServerNameProp
                TotalMemory = "$totalMemoryGB GB"
                UsedMemory = "$usedMemoryGB GB"
                FreeMemory = "$freeMemoryGB GB"
                MemoryUsage = "$memoryUsagePercent %"
            }
            $null = $AllAuditData.Add($memData)

            $HTMLReport += "<h2>Memory Information</h2>"
            $HTMLReport += $memData | ConvertTo-Html -Fragment

            $memoryStatus = if ($memoryUsagePercent -gt 90) { "error" } elseif ($memoryUsagePercent -gt 75) { "warning" } else { "success" }
            $HTMLReport += "<div class='info-box $memoryStatus'><strong>Memory Status:</strong> $usedMemoryGB GB of $totalMemoryGB GB in use ($memoryUsagePercent%)</div>"
        } catch {
            $memError = [PSCustomObject]@{ Section = 'Memory'; ServerName = $ServerNameProp; Error = $_.Exception.Message }
            $null = $AllAuditData.Add($memError)
            $HTMLReport += "<h2>Memory Information</h2><div class='info-box warning'>Error retrieving memory information: $($_.Exception.Message)</div>"
        }

        # ============================================
        # Section 3: Disk Space Information
        # ============================================
        try {
            $disks = Get-CimInstance Win32_LogicalDisk -Filter "DriveType = 3" | Select-Object -Property DeviceID, `
                @{Name='SizeGB'; Expression={[Math]::Round($_.Size / 1GB, 2)}}, `
                @{Name='FreeSpaceGB'; Expression={[Math]::Round($_.FreeSpace / 1GB, 2)}}, `
                @{Name='PercentFree'; Expression={[Math]::Round(($_.FreeSpace / $_.Size) * 100, 2)}} | 
                Sort-Object DeviceID

            foreach ($disk in $disks) {
                $diskData = [PSCustomObject]@{
                    Section = 'Disk'
                    ServerName = $ServerNameProp
                    DeviceID = $disk.DeviceID
                    SizeGB = $disk.SizeGB
                    FreeSpaceGB = $disk.FreeSpaceGB
                    PercentFree = $disk.PercentFree
                }
                $null = $AllAuditData.Add($diskData)
            }

            $HTMLReport += "<h2>Disk Space</h2>"

            if ($disks.Count -gt 0) {
                $HTMLReport += $disks | Select-Object DeviceID, SizeGB, FreeSpaceGB, PercentFree | ConvertTo-Html -Fragment
                
                $lowSpaceDrives = $disks | Where-Object { $_.PercentFree -lt 10 }
                if ($lowSpaceDrives.Count -gt 0) {
                    $driveList = $lowSpaceDrives.DeviceID -join ', '
                    $HTMLReport += "<div class='info-box error'><strong>Warning:</strong> Drive(s) $driveList have less than 10% free space!</div>"
                } else {
                    $HTMLReport += "<div class='info-box success'><strong>Disk Status:</strong> All drives have adequate free space (min 10%)</div>"
                }
            } else {
                $HTMLReport += "<div class='info-box warning'>No local drives found.</div>"
            }
        } catch {
            $diskError = [PSCustomObject]@{ Section = 'Disk'; ServerName = $ServerNameProp; Error = $_.Exception.Message }
            $null = $AllAuditData.Add($diskError)
            $HTMLReport += "<h2>Disk Space</h2><div class='info-box warning'>Error retrieving disk information: $($_.Exception.Message)</div>"
        }

        # ============================================
        # Section 4: Network Information
        # ============================================
        try {
            $nics = Get-NetAdapter | Where-Object { $_.Status -eq 'Up' }
            
            if ($nics.Count -gt 0) {
                foreach ($nic in $nics) {
                    $ip = Get-NetIPAddress -InterfaceAlias $nic.Name -AddressFamily IPv4 | Select-Object -First 1
                    
                    $linkSpeedBPS = $nic.LinkSpeed
                    $linkSpeedFormatted = if ($linkSpeedBPS -ge 1000000000) {
                        "$([Math]::Round($linkSpeedBPS / 1000000000, 0)) Gbps"
                    } elseif ($linkSpeedBPS -ge 1000000) {
                        "$([Math]::Round($linkSpeedBPS / 1000000, 0)) Mbps"
                    } else {
                        "$linkSpeedBPS bps"
                    }

                    $netData = [PSCustomObject]@{
                        Section = 'Network'
                        ServerName = $ServerNameProp
                        Interface = $nic.Name
                        Status = $nic.Status
                        LinkSpeed = $linkSpeedFormatted 
                        MACAddress = $nic.MacAddress
                        IPAddress = if ($ip) { $ip.IPAddress } else { "N/A" }
                        SubnetPrefix = if ($ip) { $ip.PrefixLength } else { "N/A" }
                    }
                    $null = $AllAuditData.Add($netData)
                }
                
                $HTMLReport += "<h2>Network Information</h2>"
                $netInfo = $AllAuditData | Where-Object { $_.Section -eq 'Network' } | Select-Object Interface, LinkSpeed, IPAddress, SubnetPrefix, MACAddress, Status
                $HTMLReport += $netInfo | ConvertTo-Html -Fragment
                $HTMLReport += "<div class='info-box success'><strong>Network Status:</strong> $($nics.Count) active network adapter(s) detected.</div>"
            } else {
                $netWarn = [PSCustomObject]@{ Section = 'Network'; ServerName = $ServerNameProp; Warning = "No active network adapters found." }
                $null = $AllAuditData.Add($netWarn)
                $HTMLReport += "<h2>Network Information</h2><div class='info-box warning'>No active network adapters found.</div>"
            }
        } catch {
            $netError = [PSCustomObject]@{ Section = 'Network'; ServerName = $ServerNameProp; Error = $_.Exception.Message }
            $null = $AllAuditData.Add($netError)
            $HTMLReport += "<h2>Network Information</h2><div class='info-box warning'>Error retrieving network information: $($_.Exception.Message)</div>"
        }

        # ============================================
        # Section 5: SSL/TLS Certificates
        # ============================================
        try {
            $allStores = Get-ChildItem -Path "Cert:\LocalMachine" -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Name
            
            $certSummary = [PSCustomObject]@{
                Section = 'Certificates'
                ServerName = $ServerNameProp
                StoresFound = if ($allStores) { $allStores.Count } else { 0 }
                StoresList = if ($allStores) { $allStores -join ', ' } else { "None" }
            }
            $null = $AllAuditData.Add($certSummary)
            
            $HTMLReport += "<h2>SSL/TLS Certificates</h2>"
            if ($allStores) {
                $HTMLReport += "<div class='info-box'><strong>Certificate Stores Found:</strong> $($allStores.Count) store(s) - $($allStores -join ', ')</div>"
            }
            
            $allCerts = @()
            $storesWithErrors = @()
            
            foreach ($storeName in $allStores) {
                try {
                    $certs = Get-ChildItem -Path "Cert:\LocalMachine\$storeName" -ErrorAction Stop
                    
                    foreach ($cert in $certs) {
                        $san = @()
                        $sanExtension = $cert.Extensions | Where-Object { $_.Oid.FriendlyName -eq "Subject Alternative Name" }
                        if ($sanExtension) {
                            $sanString = $sanExtension.Format($false)
                            $san = $sanString -split ', ' | ForEach-Object { $_.Trim() }
                        }
                        
                        $certData = [PSCustomObject]@{
                            Section = 'Certificates'
                            ServerName = $ServerNameProp
                            Store = $storeName
                            Subject = $cert.Subject -replace '^CN=', ''
                            Issuer = $cert.Issuer -replace '^CN=', ''
                            NotBefore = $cert.NotBefore.ToString('yyyy-MM-dd')
                            NotAfter = $cert.NotAfter.ToString('yyyy-MM-dd')
                            DaysUntilExpiry = [Math]::Round(($cert.NotAfter - (Get-Date)).TotalDays, 0)
                            HasPrivateKey = $cert.HasPrivateKey
                            SANNames = ($san -join '; ')
                            Thumbprint = $cert.Thumbprint
                        }
                        $null = $AllAuditData.Add($certData)
                        $allCerts += $certData
                    }
                } catch {
                    $storesWithErrors += $storeName
                }
            }
            
            if ($storesWithErrors.Count -gt 0) {
                $HTMLReport += "<div class='info-box warning'><strong>Note:</strong> Unable to access $($storesWithErrors.Count) store(s): $($storesWithErrors -join ', ').</div>"
            }
            
            if ($allCerts.Count -gt 0) {
                $expiredCerts = ($allCerts | Where-Object { $_.DaysUntilExpiry -lt 0 }).Count
                $expiringSoon = ($allCerts | Where-Object { $_.DaysUntilExpiry -ge 0 -and $_.DaysUntilExpiry -lt 30 }).Count
                
                $HTMLReport += "<h3>Summary of all Certificates</h3>"
                $HTMLReport += "<table><tr><th>Store</th><th>Subject</th><th>Issuer</th><th>Valid From</th><th>Valid Until</th><th>Days Until Expiry</th><th>Has Private Key</th><th>SAN Names</th></tr>"
                
                foreach ($cert in ($allCerts | Sort-Object DaysUntilExpiry)) {
                    $expiryClass = ""
                    if ($cert.DaysUntilExpiry -lt 0) {
                        $expiryClass = "error"
                    } elseif ($cert.DaysUntilExpiry -lt 30) {
                        $expiryClass = "warning"
                    }
                    
                    $HTMLReport += "<tr class='$expiryClass'>"
                    $HTMLReport += "<td>$($cert.Store)</td>"
                    $HTMLReport += "<td>$($cert.Subject)</td>"
                    $HTMLReport += "<td>$($cert.Issuer)</td>"
                    $HTMLReport += "<td>$($cert.NotBefore)</td>"
                    $HTMLReport += "<td>$($cert.NotAfter)</td>"
                    $HTMLReport += "<td><strong>$($cert.DaysUntilExpiry)</strong></td>"
                    $HTMLReport += "<td>$($cert.HasPrivateKey)</td>"
                    $HTMLReport += "<td>$($cert.SANNames)</td>"
                    $HTMLReport += "</tr>"
                }
                $HTMLReport += "</table>"
                
                if ($expiredCerts -gt 0) {
                    $HTMLReport += "<div class='info-box error'><strong>Critical Warning:</strong> $expiredCerts expired certificate(s) found</div>"
                }
                if ($expiringSoon -gt 0) {
                    $HTMLReport += "<div class='info-box warning'><strong>Warning:</strong> $expiringSoon certificate(s) expiring within 30 days</div>"
                }
                if ($expiredCerts -eq 0 -and $expiringSoon -eq 0) {
                    $HTMLReport += "<div class='info-box success'><strong>Certificate Status:</strong> All certificates are valid and not expiring soon</div>"
                }
            } else {
                $certWarn = [PSCustomObject]@{ Section = 'Certificates'; ServerName = $ServerNameProp; Warning = "No certificates found in any LocalMachine stores" }
                $null = $AllAuditData.Add($certWarn)
                $HTMLReport += "<div class='info-box warning'>No certificates found in any LocalMachine stores</div>"
            }
        } catch {
            $certError = [PSCustomObject]@{ Section = 'Certificates'; ServerName = $ServerNameProp; Error = $_.Exception.Message }
            $null = $AllAuditData.Add($certError)
            $HTMLReport += "<h2>SSL/TLS Certificates</h2><div class='info-box warning'>Error retrieving certificate information: $($_.Exception.Message)</div>"
        }

        # ============================================
        # Section 6: Performance History 
        # ============================================
        try {
            $perfData = @()
            $sampleDuration = 10

            $cpuSamples = Get-Counter '\Processor(_Total)\% Processor Time' -SampleInterval 2 -MaxSamples 5 -ErrorAction SilentlyContinue
            if ($cpuSamples) {
                $avgCPU = ($cpuSamples.CounterSamples | Measure-Object -Property CookedValue -Average).Average
                $maxCPU = ($cpuSamples.CounterSamples | Measure-Object -Property CookedValue -Maximum).Maximum
                $cpuPerf = [PSCustomObject]@{ Section = 'Performance'; ServerName = $ServerNameProp; Metric = "CPU Usage"; Average = [Math]::Round($avgCPU, 2); Maximum = [Math]::Round($maxCPU, 2); Unit = "%" }
                $null = $AllAuditData.Add($cpuPerf)
                $perfData += $cpuPerf
            }
            
            $memSamples = Get-Counter '\Memory\% Committed Bytes In Use' -SampleInterval 2 -MaxSamples 5 -ErrorAction SilentlyContinue
            if ($memSamples) {
                $avgMem = ($memSamples.CounterSamples | Measure-Object -Property CookedValue -Average).Average
                $maxMem = ($memSamples.CounterSamples | Measure-Object -Property CookedValue -Maximum).Maximum
                $memPerf = [PSCustomObject]@{ Section = 'Performance'; ServerName = $ServerNameProp; Metric = "Memory Usage"; Average = [Math]::Round($avgMem, 2); Maximum = [Math]::Round($maxMem, 2); Unit = "%" }
                $null = $AllAuditData.Add($memPerf)
                $perfData += $memPerf
            }
            
            $diskSamples = Get-Counter '\PhysicalDisk(_Total)\% Disk Time' -SampleInterval 2 -MaxSamples 5 -ErrorAction SilentlyContinue
            if ($diskSamples) {
                $avgDisk = ($diskSamples.CounterSamples | Measure-Object -Property CookedValue -Average).Average
                $maxDisk = ($diskSamples.CounterSamples | Measure-Object -Property CookedValue -Maximum).Maximum
                $diskPerf = [PSCustomObject]@{ Section = 'Performance'; ServerName = $ServerNameProp; Metric = "Disk Activity"; Average = [Math]::Round($avgDisk, 2); Maximum = [Math]::Round($maxDisk, 2); Unit = "%" }
                $null = $AllAuditData.Add($diskPerf)
                $perfData += $diskPerf
            }
            
            $HTMLReport += "<h2>Performance Metrics</h2>"
            if ($perfData.Count -gt 0) {
                $HTMLReport += "<div class='info-box'><strong>Note:</strong> Performance data shows metrics sampled over $sampleDuration seconds.</div>"
                $HTMLReport += $perfData | ConvertTo-Html -Fragment
                
                $cpuPerfIssue = $perfData | Where-Object { $_.Metric -eq "CPU Usage" -and $_.Average -gt 80 }
                $memPerfIssue = $perfData | Where-Object { $_.Metric -eq "Memory Usage" -and $_.Average -gt 90 }
                
                if ($cpuPerfIssue) { $HTMLReport += "<div class='info-box warning'><strong>Performance Warning:</strong> CPU usage is high (avg: $($cpuPerfIssue.Average)%)</div>" }
                if ($memPerfIssue) { $HTMLReport += "<div class='info-box warning'><strong>Performance Warning:</strong> Memory usage is high (avg: $($memPerfIssue.Average)%)</div>" }
                if (-not $cpuPerfIssue -and -not $memPerfIssue) { $HTMLReport += "<div class='info-box success'><strong>Performance Status:</strong> System performance is within normal parameters</div>" }
            } else {
                $perfWarn = [PSCustomObject]@{ Section = 'Performance'; ServerName = $ServerNameProp; Warning = "Could not collect performance data" }
                $null = $AllAuditData.Add($perfWarn)
                $HTMLReport += "<div class='info-box warning'>Could not collect performance data</div>"
            }
            
        } catch {
            $perfError = [PSCustomObject]@{ Section = 'Performance'; ServerName = $ServerNameProp; Error = $_.Exception.Message }
            $null = $AllAuditData.Add($perfError)
            $HTMLReport += "<h2>Performance Metrics</h2><div class='info-box warning'>Error retrieving performance data: $($_.Exception.Message)</div>"
        }

        # ============================================
        # Section 7: Critical Events and Errors 
        # ============================================
        try {
            $eventLogs = @('System', 'Application', 'Security')
            $startTime = (Get-Date).AddDays(-$EventLogDays)
            $allEvents = @()
            
            foreach ($logName in $eventLogs) {
                try {
                    $events = Get-WinEvent -FilterHashtable @{LogName = $logName; Level = @(1, 2); StartTime = $startTime} -ErrorAction Stop
                    
                    if ($events) {
                        foreach ($evt in $events) {
                            $eventData = [PSCustomObject]@{
                                Section = 'Events'
                                ServerName = $ServerNameProp
                                LogName = $logName
                                Level = switch ($evt.Level) { 1 {"Critical"} 2 {"Error"} default {$evt.Level} }
                                Id = $evt.Id
                                ProviderName = $evt.ProviderName
                                TimeCreated = $evt.TimeCreated
                                Message = $evt.Message.Substring(0, [Math]::Min(150, $evt.Message.Length)) + "..."
                            }
                            $null = $AllAuditData.Add($eventData)
                        }
                        $allEvents += $events
                    }
                } catch {
                    # Skip log errors
                }
            }
            
            $HTMLReport += "<h2>Critical Events and Errors (Last $EventLogDays Days)</h2>"

            if ($allEvents.Count -gt 0) {
                $eventSummary = $allEvents | Group-Object Id, ProviderName, Level | 
                    Select-Object @{N='Count'; E={$_.Count}}, 
                                  @{N='Level'; E={$_.Group[0].Level}}, 
                                  @{N='EventID'; E={$_.Group[0].Id}}, 
                                  @{N='Source'; E={$_.Group[0].ProviderName}}, 
                                  @{N='LogName'; E={$_.Group[0].LogName}}, 
                                  @{N='SampleMessage'; E={$_.Group[0].Message.Substring(0, [System.Math]::Min(150, $_.Group[0].Message.Length)) + "..."}},
                                  @{N='LastOccurrence'; E={($_.Group | Sort-Object TimeCreated -Descending | Select-Object -First 1).TimeCreated.ToString('yyyy-MM-dd HH:mm:ss')}} | 
                    Sort-Object Count -Descending

                $totalCritical = ($allEvents | Where-Object { $_.Level -eq "Critical" }).Count
                $totalErrors = ($allEvents | Where-Object { $_.Level -eq "Error" }).Count
                
                foreach ($sum in $eventSummary | Select-Object -First 50) {
                    $sumData = [PSCustomObject]@{
                        Section = 'EventSummary'
                        ServerName = $ServerNameProp
                        Count = $sum.Count
                        Level = $sum.Level
                        EventID = $sum.EventID
                        Source = $sum.Source
                        LogName = $sum.LogName
                        SampleMessage = $sum.SampleMessage
                        LastOccurrence = $sum.LastOccurrence
                    }
                    $null = $AllAuditData.Add($sumData)
                }
                
                if ($totalCritical -gt 0) { $HTMLReport += "<div class='info-box error'><strong>Critical Events:</strong> $totalCritical critical event(s) found.</div>" }
                if ($totalErrors -gt 0) { 
                    $criticalityClass = if ($totalErrors -gt 100) { "error" } elseif ($totalErrors -gt 50) { "warning" } else { "" }
                    $HTMLReport += "<div class='info-box $criticalityClass'><strong>Error Events:</strong> $totalErrors error event(s) found.</div>" }
                
                $HTMLReport += "<h3>Top Events by Frequency (Showing up to 50)</h3>"
                $eventSummaryTop50 = $eventSummary | Select-Object -First 50
                
                $HTMLReport += "<table><tr><th>Count</th><th>Level</th><th>Event ID</th><th>Source</th><th>Log</th><th>Sample Message</th><th>Last Occurrence</th></tr>"
                foreach ($evt in $eventSummaryTop50) {
                    $levelClass = if ($evt.Level -eq "Critical") { "error" } elseif ($evt.Level -eq "Error") { "warning" } else { "" }
                    $HTMLReport += "<tr class='$levelClass'><td><strong>$($evt.Count)</strong></td><td>$($evt.Level)</td><td>$($evt.EventID)</td><td>$($evt.Source)</td><td>$($evt.LogName)</td><td style='font-size: 11px;'>$($evt.SampleMessage)</td><td>$($evt.LastOccurrence)</td></tr>"
                }
                $HTMLReport += "</table>"

                if ($eventSummary.Count -gt 50) { $HTMLReport += "<div class='info-box'><strong>Note:</strong> Showing top 50 of $($eventSummary.Count) unique event types.</div>" }
                
            } else {
                $eventSuccess = [PSCustomObject]@{ Section = 'Events'; ServerName = $ServerNameProp; Status = "No critical events or errors found" }
                $null = $AllAuditData.Add($eventSuccess)
                $HTMLReport += "<div class='info-box success'><strong>Excellent:</strong> No critical events or errors found in the last $EventLogDays days</div>"
            }
            
        } catch {
            $eventError = [PSCustomObject]@{ Section = 'Events'; ServerName = $ServerNameProp; Error = $_.Exception.Message }
            $null = $AllAuditData.Add($eventError)
            $HTMLReport += "<h2>Critical Events and Errors</h2><div class='info-box warning'>Error retrieving event log information: $($_.Exception.Message)</div>"
        }

        # ============================================
        # Section 8: User Login Information 
        # ============================================
        # Currently Logged In Users
        try {
            $currentlyLoggedIn = @()
            $logonSessions = Get-CimInstance -ClassName Win32_LogonSession -ErrorAction SilentlyContinue | Where-Object { $_.LogonType -in @(2, 10) }
            
            foreach ($session in $logonSessions) {
                $user = Get-CimInstance -ClassName Win32_LoggedOnUser -ErrorAction SilentlyContinue | 
                        Where-Object { $_.Dependent.LogonId -eq $session.LogonId } | Select-Object -First 1
                
                if ($user) {
                    $username = $user.Antecedent.Name
                    $domain = $user.Antecedent.Domain
                    
                    $logonTime = "Unknown"
                    try {
                        $logonTime = [Management.ManagementDateTimeConverter]::ToDateTime($session.StartTime).ToString("MM/dd/yyyy HH:mm")
                    } catch {
                        $logonTime = "System/Service Logon"
                    }
                    
                    $currentLoginData = [PSCustomObject]@{
                        Section = 'CurrentLogins'
                        ServerName = $ServerNameProp
                        Username = "$domain\$username"
                        SessionType = switch ($session.LogonType) { 2 { "Interactive" } 10 { "Remote Desktop" } default { "Type $($session.LogonType)" } }
                        SessionID = $session.LogonId
                        LogonTime = $logonTime
                    }
                    $null = $AllAuditData.Add($currentLoginData)
                    $currentlyLoggedIn += $currentLoginData
                }
            }

            $HTMLReport += "<h2>User Login Information</h2><h3>Currently Logged In Users</h3>"
            if ($currentlyLoggedIn.Count -gt 0) {
                $HTMLReport += $currentlyLoggedIn | ConvertTo-Html -Fragment
                $HTMLReport += "<div class='info-box success'><strong>Currently Logged In:</strong> $($currentlyLoggedIn.Count) interactive user session(s)</div>"
            } else {
                $loginWarn = [PSCustomObject]@{ Section = 'CurrentLogins'; ServerName = $ServerNameProp; Warning = "No users currently logged in" }
                $null = $AllAuditData.Add($loginWarn)
                $HTMLReport += "<div class='info-box'>No users currently logged in</div>"
            }
        } catch {
            $currentError = [PSCustomObject]@{ Section = 'CurrentLogins'; ServerName = $ServerNameProp; Error = $_.Exception.Message }
            $null = $AllAuditData.Add($currentError)
            $HTMLReport += "<h3>Currently Logged In Users</h3><div class='info-box warning'>Error retrieving currently logged in users: $($_.Exception.Message)</div>"
        }

        # Historical Login Information
        try {
            $startLoginTime = (Get-Date).AddDays(-$LoginHistoryDays)
            
            $LogonEvents = Get-WinEvent -FilterHashtable @{LogName = 'Security'; ID = 4624; StartTime = $startLoginTime} -ErrorAction SilentlyContinue | 
                Where-Object { $_.Properties[8].Value -in @(2, 10) }

            $LogonSummary = $LogonEvents | ForEach-Object {
                [PSCustomObject]@{
                    Section = 'LoginHistory'
                    ServerName = $ServerNameProp
                    UserName = $_.Properties[5].Value
                    TimeCreated = $_.TimeCreated
                }
            } | Group-Object UserName | Select-Object @{N='UserName'; E={$_.Name}}, 
                                                      @{N='LoginCount'; E={$_.Count}}, 
                                                      @{N='LastLogin'; E={($_.Group | Sort-Object TimeCreated -Descending | Select-Object -First 1).TimeCreated.ToString('yyyy-MM-dd HH:mm')}} | 
                Sort-Object LoginCount -Descending

            foreach ($summary in $LogonSummary) {
                $histData = [PSCustomObject]@{
                    Section = 'LoginHistory'
                    ServerName = $ServerNameProp
                    UserName = $summary.UserName
                    LoginCount = $summary.LoginCount
                    LastLogin = $summary.LastLogin
                }
                $null = $AllAuditData.Add($histData)
            }

            $HTMLReport += "<h3>Login History (Last $LoginHistoryDays Days)</h3>"

            if ($LogonSummary) {
                $HTMLReport += $LogonSummary | ConvertTo-Html -Fragment
                
                $TotalLogins = ($LogonSummary | Measure-Object -Property LoginCount -Sum).Sum
                $UniqueUsers = $LogonSummary.Count
                $HTMLReport += "<div class='info-box success'><strong>Summary:</strong> $UniqueUsers unique user(s) with $TotalLogins total login(s) in the last $LoginHistoryDays days</div>"
            } else {
                $histWarn = [PSCustomObject]@{ Section = 'LoginHistory'; ServerName = $ServerNameProp; Warning = "No interactive login events found" }
                $null = $AllAuditData.Add($histWarn)
                $HTMLReport += "<div class='info-box warning'>No interactive login events found in the last $LoginHistoryDays days</div>"
            }
        } catch {
            $histError = [PSCustomObject]@{ Section = 'LoginHistory'; ServerName = $ServerNameProp; Error = $_.Exception.Message }
            $null = $AllAuditData.Add($histError)
            $HTMLReport += "<h3>Login History</h3><div class='info-box warning'>Error retrieving login history: $($_.Exception.Message)</div>"
        }

        # ============================================
        # Section 9: Installed Programs
        # ============================================
        try {
            $InstalledPrograms = @()
            
            $InstalledPrograms = Get-Package -Provider Programs -ErrorAction SilentlyContinue | 
                Select-Object Name, Version, Publisher, InstallDate | Sort-Object Name -Unique
            
            if (-not $InstalledPrograms) {
                $RegistryPaths = @('HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\Software\Wow6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*')
                
                foreach ($Path in $RegistryPaths) {
                    $InstalledPrograms += Get-ItemProperty $Path -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName } |
                        Select-Object @{N='Name'; E={$_.DisplayName}}, @{N='Version'; E={$_.DisplayVersion}}, Publisher, InstallDate
                }
                $InstalledPrograms = $InstalledPrograms | Sort-Object -Property Name -Unique
            }
            
            foreach ($prog in $InstalledPrograms) {
                $progData = [PSCustomObject]@{
                    Section = 'Programs'
                    ServerName = $ServerNameProp
                    Name = $prog.Name
                    Version = $prog.Version
                    Publisher = $prog.Publisher
                    InstallDate = $prog.InstallDate
                }
                $null = $AllAuditData.Add($progData)
            }
            
            $HTMLReport += "<h2>Installed Programs</h2>"
            if ($InstalledPrograms) {
                $HTMLReport += $InstalledPrograms | Select-Object Name, Version, Publisher, InstallDate | ConvertTo-Html -Fragment
                $HTMLReport += "<div class='info-box success'><strong>Total Programs:</strong> $($InstalledPrograms.Count)</div>"
            } else {
                $progWarn = [PSCustomObject]@{ Section = 'Programs'; ServerName = $ServerNameProp; Warning = "No installed programs found" }
                $null = $AllAuditData.Add($progWarn)
                $HTMLReport += "<div class='info-box warning'>No installed programs found</div>"
            }
        } catch {
            $progError = [PSCustomObject]@{ Section = 'Programs'; ServerName = $ServerNameProp; Error = $_.Exception.Message }
            $null = $AllAuditData.Add($progError)
            $HTMLReport += "<h2>Installed Programs</h2><div class='info-box warning'>Error retrieving installed programs: $($_.Exception.Message)</div>"
        }

        # ============================================
        # Section 10: Windows Update Status 
        # ============================================
        try {
            $WUService = Get-Service -Name wuauserv
            $wuServiceData = [PSCustomObject]@{
                Section = 'WindowsUpdate'
                ServerName = $ServerNameProp
                ServiceStatus = $WUService.Status
            }
            $null = $AllAuditData.Add($wuServiceData)
            $HTMLReport += "<h2>Windows Update Status</h2>"
            $HTMLReport += "<div class='info-box'><strong>Windows Update Service Status:</strong> $($WUService.Status)</div>"
            
            $UpdateSession = New-Object -ComObject Microsoft.Update.Session
            $UpdateSearcher = $UpdateSession.CreateUpdateSearcher()
            
            $SearchResult = $UpdateSearcher.Search("IsInstalled=0")
            $PendingUpdates = $SearchResult.Updates
            
            if ($PendingUpdates.Count -gt 0) {
                $HTMLReport += "<div class='info-box warning'><strong>Pending Updates:</strong> $($PendingUpdates.Count) update(s) available</div>"
                
                foreach ($update in $PendingUpdates) {
                    $updateData = [PSCustomObject]@{
                        Section = 'WindowsUpdate'
                        ServerName = $ServerNameProp
                        Title = $update.Title
                        Severity = $update.MsrcSeverity
                        SizeMB = [math]::Round($update.MaxDownloadSize / 1MB, 2)
                        Type = "Pending"
                    }
                    $null = $AllAuditData.Add($updateData)
                }
                $pendingTable = $AllAuditData | Where-Object { $_.Section -eq 'WindowsUpdate' -and $_.Type -eq "Pending" } | Select-Object Title, Severity, SizeMB
                $HTMLReport += $pendingTable | ConvertTo-Html -Fragment
            } else {
                $updateSuccess = [PSCustomObject]@{ Section = 'WindowsUpdate'; ServerName = $ServerNameProp; Status = "No pending updates" }
                $null = $AllAuditData.Add($updateSuccess)
                $HTMLReport += "<div class='info-box success'><strong>No pending updates</strong></div>"
            }
            
            $UpdateHistory = $UpdateSearcher.GetTotalHistoryCount()
            if ($UpdateHistory -gt 0) {
                $History = $UpdateSearcher.QueryHistory(0, 10) | ForEach-Object {
                    [PSCustomObject]@{
                        Section = 'WindowsUpdate'
                        ServerName = $ServerNameProp
                        Title = $_.Title
                        Date = $_.Date.ToString('yyyy-MM-dd HH:mm:ss')
                        Operation = switch ($_.Operation) { 1 { "Installation" } 2 { "Uninstallation" } default { $_.Operation } }
                        Status = switch ($_.ResultCode) { 2 { "Succeeded" } 3 { "Succeeded w/ Errors" } 4 { "Failed" } default { $_.ResultCode } }
                        Type = "History"
                    }
                }
                
                foreach ($hist in $History) {
                    $null = $AllAuditData.Add($hist)
                }
                
                $HTMLReport += "<h3>Recent Update History (Last 10)</h3>"
                $histTable = $History | Select-Object Title, Date, Operation, Status
                $HTMLReport += $histTable | ConvertTo-Html -Fragment
            }
            
        } catch {
            $wuError = [PSCustomObject]@{ Section = 'WindowsUpdate'; ServerName = $ServerNameProp; Error = $_.Exception.Message }
            $null = $AllAuditData.Add($wuError)
            $HTMLReport += "<h2>Windows Update Status</h2><div class='info-box warning'>Error retrieving Windows Update status: $($_.Exception.Message)</div>"
        }

        # Finalize HTML
        $HTMLReport += @"
    <div class="info-box" style="margin-top: 40px;">
        <strong>Report completed at:</strong> $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
    </div>
</body>
</html>
"@

        # Write files to UNC with error handling
        try {
            $HTMLPath = $ReportPathBase
            $CSVPath = $ReportPathBase -replace '\.html$', '.csv'
            $HTMLReport | Out-File -FilePath $HTMLPath -Encoding UTF8 -ErrorAction Stop
            $AllAuditData | Export-Csv -Path $CSVPath -NoTypeInformation -ErrorAction Stop
        } catch {
            return @{ Success = $false; HTMLPath = $null; CSVPath = $null; Error = "Failed to write reports: $($_.Exception.Message)" }
        }

        return @{ Success = $true; HTMLPath = $HTMLPath; CSVPath = $CSVPath; Error = $null }
    }

    # Execute in parallel via Invoke-Command with error handling
    $Job = $null
    try {
        $Job = Invoke-Command -ComputerName $Servers -ScriptBlock $RemoteAuditBlock -ArgumentList $EventLogDays, $LoginHistoryDays, $ReportDir -ThrottleLimit $ThrottleLimit -AsJob -Credential $Credential -ErrorAction Stop
    } catch {
        Write-Error "Failed to start remote audit job: $($_.Exception.Message)"
        return
    }

    Write-Output "Job started: $($Job.Id). Monitoring progress..."
    try {
        $Job | Wait-Job -Timeout 3600 | Out-Null  # 1-hour timeout; adjust
    } catch {
        Write-Warning "Job timed out after 1 hour. Cleaning up..."
        $Job | Stop-Job -ErrorAction SilentlyContinue
        $Job | Remove-Job -Force -ErrorAction SilentlyContinue
        return
    }

    # Receive results with error handling
    $Results = $null
    try {
        $Results = $Job | Receive-Job -ErrorAction Stop
    } catch {
        Write-Error "Failed to receive job results: $($_.Exception.Message)"
        $Results = @()
    } finally {
        $Job | Remove-Job -Force -ErrorAction SilentlyContinue
    }

    # Summary CSV with failures
    $SummaryPath = Join-Path $ReportDir "Summary_$Timestamp.csv"
    try {
        $Results | Export-Csv -Path $SummaryPath -NoTypeInformation -ErrorAction Stop
    } catch {
        Write-Error "Failed to export summary: $($_.Exception.Message)"
        return
    }

    $SuccessCount = ($Results | Where-Object { $_.Success }).Count
    $FailCount = $Results.Count - $SuccessCount
    $FailedServers = $Results | Where-Object { -not $_.Success } | ForEach-Object { @{ Server = $_.PSComputerName; Error = $_.Error } }

    Write-Output "Audit complete! $SuccessCount / $($Servers.Count) succeeded."
    if ($FailCount -gt 0) {
        Write-Warning "$FailCount failed. Details in summary CSV or below:"
        $FailedServers | Format-Table -AutoSize
    }
    Write-Output "Summary: $SummaryPath"
}
