#Requires -RunAsAdministrator

<#
.SYNOPSIS
    Generates a comprehensive server audit report
.DESCRIPTION
    Scans local server for login history, installed programs, Windows Update status,
    CPU, memory, certificates, and performance metrics
.NOTES
    Requires Administrator privileges
#>

# Set report path
$ReportPath = "$env:USERPROFILE\Desktop\ServerAuditReport_$env:COMPUTERNAME`_$(Get-Date -Format 'yyyyMMdd_HHmmss').html"

Write-Host "Starting Server Audit..." -ForegroundColor Cyan
Write-Host "This may take a few minutes..." -ForegroundColor Yellow

# Get Distinguished Name
$DistinguishedName = "Not available"
try {
    # Query Active Directory for the actual DN
    $computerName = $env:COMPUTERNAME
    $searcher = New-Object System.DirectoryServices.DirectorySearcher
    $searcher.Filter = "(&(objectCategory=computer)(name=$computerName))"
    $searcher.PropertiesToLoad.Add("distinguishedName") | Out-Null
    $result = $searcher.FindOne()
    
    if ($result) {
        $DistinguishedName = $result.Properties["distinguishedname"][0]
    } else {
        # Computer not found in AD - likely not domain-joined
        $DistinguishedName = "Not domain-joined or computer object not found in AD"
    }
} catch {
    # Error querying AD - computer may not be domain-joined
    $DistinguishedName = "Not domain-joined (Error: $($_.Exception.Message))"
    Write-Host "Could not retrieve Distinguished Name: $($_.Exception.Message)" -ForegroundColor Yellow
}

# Calculate Server Uptime
$UptimeString = "Unknown"
try {
    $os = Get-CimInstance Win32_OperatingSystem
    $lastBootTime = $os.LastBootUpTime
    $uptime = (Get-Date) - $lastBootTime
    
    $days = $uptime.Days
    $hours = $uptime.Hours
    $minutes = $uptime.Minutes
    
    $UptimeString = "$days day(s), $hours hour(s), $minutes minute(s)"
    
} catch {
    Write-Host "Could not calculate uptime: $($_.Exception.Message)" -ForegroundColor Yellow
    $UptimeString = "Unable to calculate"
}

# Initialize report content
$HTMLReport = @"
<!DOCTYPE html>
<html>
<head>
    <title>Server Audit Report - $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')</title>
    <style>
        body { font-family: Arial, sans-serif; margin: 20px; background-color: #f5f5f5; }
        h1 { color: #2c3e50; border-bottom: 3px solid #3498db; padding-bottom: 10px; }
        h2 { color: #34495e; margin-top: 30px; border-bottom: 2px solid #95a5a6; padding-bottom: 5px; }
        h3 { color: #2c3e50; margin-top: 20px; font-size: 18px; }
        table { border-collapse: collapse; width: 100%; margin: 20px 0; background-color: white; box-shadow: 0 2px 4px rgba(0,0,0,0.1); }
        th { background-color: #3498db; color: white; padding: 12px; text-align: left; }
        td { padding: 10px; border-bottom: 1px solid #ddd; }
        tr:hover { background-color: #f5f5f5; }
        tr.success { background-color: #d4edda; }
        tr.error { background-color: #f8d7da; }
        tr.warning { background-color: #fff3cd; }
        .info-box { background-color: white; padding: 15px; margin: 10px 0; border-left: 4px solid #3498db; box-shadow: 0 2px 4px rgba(0,0,0,0.1); }
        .warning { border-left-color: #e74c3c; background-color: #fff3cd; }
        .success { border-left-color: #2ecc71; background-color: #d4edda; }
        .error { background-color: #f8d7da; }
        .dn { font-family: 'Courier New', monospace; margin-left: 20px; }
    </style>
</head>
<body>
    <h1>Server Audit Report</h1>
    <div class="info-box">
        <strong>Server Name:</strong> $env:COMPUTERNAME<br>
        <strong>Distinguished Name:</strong> <span class="dn">$DistinguishedName</span><br>
        <strong>Report Generated:</strong> $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')<br>
        <strong>Operating System:</strong> $((Get-CimInstance Win32_OperatingSystem).Caption)<br>
        <strong>Server Uptime:</strong> $UptimeString
    </div>
"@

# ============================================
# Section 1: CPU Information
# ============================================
Write-Host "`nGathering CPU information..." -ForegroundColor Green

$HTMLReport += "<h2>CPU Information</h2>"

try {
    $processor = Get-CimInstance Win32_Processor
    $cpuUsage = (Get-Counter '\Processor(_Total)\% Processor Time' -SampleInterval 1 -MaxSamples 3 | 
                 Select-Object -ExpandProperty CounterSamples | 
                 Measure-Object -Property CookedValue -Average).Average
    
    $HTMLReport += "<table><tr><th>Property</th><th>Value</th></tr>"
    $HTMLReport += "<tr><td><strong>Name</strong></td><td>$($processor.Name)</td></tr>"
    $HTMLReport += "<tr><td><strong>Number of Cores</strong></td><td>$($processor.NumberOfCores)</td></tr>"
    $HTMLReport += "<tr><td><strong>Number of Logical Processors</strong></td><td>$($processor.NumberOfLogicalProcessors)</td></tr>"
    $HTMLReport += "<tr><td><strong>Max Clock Speed</strong></td><td>$($processor.MaxClockSpeed) MHz</td></tr>"
    $HTMLReport += "<tr><td><strong>Current Load</strong></td><td>$([Math]::Round($processor.LoadPercentage, 2))%</td></tr>"
    $HTMLReport += "<tr><td><strong>Average CPU Usage (3 sec)</strong></td><td>$([Math]::Round($cpuUsage, 2))%</td></tr>"
    $HTMLReport += "</table>"
    
    $HTMLReport += "<div class='info-box success'><strong>CPU Status:</strong> $($processor.NumberOfCores) cores, $($processor.NumberOfLogicalProcessors) logical processors detected</div>"
} catch {
    $HTMLReport += "<div class='info-box warning'>Error retrieving CPU information: $($_.Exception.Message)</div>"
}

# ============================================
# Section 2: Memory Information
# ============================================
Write-Host "Gathering memory information..." -ForegroundColor Green

$HTMLReport += "<h2>Memory Information</h2>"

try {
    $memory = Get-CimInstance Win32_OperatingSystem
    $totalMemoryGB = [Math]::Round($memory.TotalVisibleMemorySize / 1MB, 2)
    $freeMemoryGB = [Math]::Round($memory.FreePhysicalMemory / 1MB, 2)
    $usedMemoryGB = [Math]::Round($totalMemoryGB - $freeMemoryGB, 2)
    $memoryUsagePercent = [Math]::Round(($usedMemoryGB / $totalMemoryGB) * 100, 2)
    
    $HTMLReport += "<table><tr><th>Property</th><th>Value</th></tr>"
    $HTMLReport += "<tr><td><strong>Total Physical Memory</strong></td><td>$totalMemoryGB GB</td></tr>"
    $HTMLReport += "<tr><td><strong>Used Memory</strong></td><td>$usedMemoryGB GB</td></tr>"
    $HTMLReport += "<tr><td><strong>Free Memory</strong></td><td>$freeMemoryGB GB</td></tr>"
    $HTMLReport += "<tr><td><strong>Memory Usage</strong></td><td>$memoryUsagePercent%</td></tr>"
    $HTMLReport += "</table>"
    
    $memoryStatus = if ($memoryUsagePercent -gt 90) { "warning" } else { "success" }
    $HTMLReport += "<div class='info-box $memoryStatus'><strong>Memory Status:</strong> $usedMemoryGB GB of $totalMemoryGB GB in use ($memoryUsagePercent%)</div>"
} catch {
    $HTMLReport += "<div class='info-box warning'>Error retrieving memory information: $($_.Exception.Message)</div>"
}

# ============================================
# Section 3: SSL/TLS Certificates
# ============================================
Write-Host "Gathering SSL/TLS certificate information..." -ForegroundColor Green

$HTMLReport += "<h2>SSL/TLS Certificates</h2>"

try {
    # Dynamically get ALL certificate stores in LocalMachine
    $allStores = Get-ChildItem -Path "Cert:\LocalMachine" -ErrorAction SilentlyContinue | 
                 Select-Object -ExpandProperty Name
    
    if ($allStores) {
        $HTMLReport += "<div class='info-box'><strong>Certificate Stores Found:</strong> $($allStores.Count) store(s) - $($allStores -join ', ')</div>"
    }
    
    $allCerts = @()
    $storesChecked = 0
    $storesWithErrors = @()
    
    foreach ($storeName in $allStores) {
        try {
            $certs = Get-ChildItem -Path "Cert:\LocalMachine\$storeName" -ErrorAction Stop
            $storesChecked++
            
            foreach ($cert in $certs) {
                # Extract SAN (Subject Alternative Names)
                $san = @()
                $sanExtension = $cert.Extensions | Where-Object { $_.Oid.FriendlyName -eq "Subject Alternative Name" }
                if ($sanExtension) {
                    $sanString = $sanExtension.Format($false)
                    $san = $sanString -split ', ' | ForEach-Object { $_.Trim() }
                }
                
                $certInfo = [PSCustomObject]@{
                    Store = $storeName
                    Subject = $cert.Subject
                    Issuer = $cert.Issuer
                    Thumbprint = $cert.Thumbprint
                    NotBefore = $cert.NotBefore
                    NotAfter = $cert.NotAfter
                    DaysUntilExpiry = [Math]::Round(($cert.NotAfter - (Get-Date)).TotalDays, 0)
                    HasPrivateKey = $cert.HasPrivateKey
                    SANNames = ($san -join '; ')
                    SignatureAlgorithm = $cert.SignatureAlgorithm.FriendlyName
                    SerialNumber = $cert.SerialNumber
                }
                
                $allCerts += $certInfo
            }
        } catch {
            Write-Host "Warning: Could not access certificate store $storeName - $($_.Exception.Message)" -ForegroundColor Yellow
            $storesWithErrors += $storeName
        }
    }
    
    # Display summary of stores checked
    if ($storesWithErrors.Count -gt 0) {
        $HTMLReport += "<div class='info-box warning'><strong>Note:</strong> Unable to access $($storesWithErrors.Count) store(s): $($storesWithErrors -join ', '). This may require elevated permissions.</div>"
    }
    $HTMLReport += "<div class='info-box'><strong>Stores Successfully Scanned:</strong> $storesChecked of $($allStores.Count)</div>"
    
    if ($allCerts.Count -gt 0) {
        $HTMLReport += "<table><tr><th>Store</th><th>Subject</th><th>Issuer</th><th>Valid From</th><th>Valid Until</th><th>Days Until Expiry</th><th>Has Private Key</th><th>SAN Names</th></tr>"
        
        foreach ($cert in ($allCerts | Sort-Object DaysUntilExpiry)) {
            $expiryClass = ""
            if ($cert.DaysUntilExpiry -lt 0) {
                $expiryClass = "class='error'"
            } elseif ($cert.DaysUntilExpiry -lt 30) {
                $expiryClass = "class='warning'"
            }
            
            $HTMLReport += "<tr $expiryClass>"
            $HTMLReport += "<td>$($cert.Store)</td>"
            $HTMLReport += "<td>$($cert.Subject)</td>"
            $HTMLReport += "<td>$($cert.Issuer)</td>"
            $HTMLReport += "<td>$($cert.NotBefore.ToString('yyyy-MM-dd'))</td>"
            $HTMLReport += "<td>$($cert.NotAfter.ToString('yyyy-MM-dd'))</td>"
            $HTMLReport += "<td>$($cert.DaysUntilExpiry)</td>"
            $HTMLReport += "<td>$($cert.HasPrivateKey)</td>"
            $HTMLReport += "<td>$($cert.SANNames)</td>"
            $HTMLReport += "</tr>"
        }
        $HTMLReport += "</table>"
        
        $expiredCerts = ($allCerts | Where-Object { $_.DaysUntilExpiry -lt 0 }).Count
        $expiringSoon = ($allCerts | Where-Object { $_.DaysUntilExpiry -ge 0 -and $_.DaysUntilExpiry -lt 30 }).Count
        
        if ($expiredCerts -gt 0) {
            $HTMLReport += "<div class='info-box warning'><strong>Warning:</strong> $expiredCerts expired certificate(s) found</div>"
        }
        if ($expiringSoon -gt 0) {
            $HTMLReport += "<div class='info-box warning'><strong>Warning:</strong> $expiringSoon certificate(s) expiring within 30 days</div>"
        }
        if ($expiredCerts -eq 0 -and $expiringSoon -eq 0) {
            $HTMLReport += "<div class='info-box success'><strong>Certificate Status:</strong> All certificates are valid and not expiring soon</div>"
        }
        
        $HTMLReport += "<div class='info-box'><strong>Total Certificates Found:</strong> $($allCerts.Count) across $storesChecked store(s)</div>"
    } else {
        $HTMLReport += "<div class='info-box warning'>No certificates found in any LocalMachine stores</div>"
    }
} catch {
    $HTMLReport += "<div class='info-box warning'>Error retrieving certificate information: $($_.Exception.Message)</div>"
}

# ============================================
# Section 4: Performance History
# ============================================
Write-Host "Gathering performance metrics..." -ForegroundColor Green

$HTMLReport += "<h2>Performance Metrics</h2>"

try {
    $perfData = @()
    
    $cpuSamples = Get-Counter '\Processor(_Total)\% Processor Time' -SampleInterval 2 -MaxSamples 5 -ErrorAction SilentlyContinue
    if ($cpuSamples) {
        $avgCPU = ($cpuSamples.CounterSamples | Measure-Object -Property CookedValue -Average).Average
        $maxCPU = ($cpuSamples.CounterSamples | Measure-Object -Property CookedValue -Maximum).Maximum
        $minCPU = ($cpuSamples.CounterSamples | Measure-Object -Property CookedValue -Minimum).Minimum
        
        $perfData += [PSCustomObject]@{
            Metric = "CPU Usage"
            Average = [Math]::Round($avgCPU, 2)
            Maximum = [Math]::Round($maxCPU, 2)
            Minimum = [Math]::Round($minCPU, 2)
            Unit = "%"
        }
    }
    
    $memSamples = Get-Counter '\Memory\% Committed Bytes In Use' -SampleInterval 2 -MaxSamples 5 -ErrorAction SilentlyContinue
    if ($memSamples) {
        $avgMem = ($memSamples.CounterSamples | Measure-Object -Property CookedValue -Average).Average
        $maxMem = ($memSamples.CounterSamples | Measure-Object -Property CookedValue -Maximum).Maximum
        $minMem = ($memSamples.CounterSamples | Measure-Object -Property CookedValue -Minimum).Minimum
        
        $perfData += [PSCustomObject]@{
            Metric = "Memory Usage"
            Average = [Math]::Round($avgMem, 2)
            Maximum = [Math]::Round($maxMem, 2)
            Minimum = [Math]::Round($minMem, 2)
            Unit = "%"
        }
    }
    
    $diskSamples = Get-Counter '\PhysicalDisk(_Total)\% Disk Time' -SampleInterval 2 -MaxSamples 5 -ErrorAction SilentlyContinue
    if ($diskSamples) {
        $avgDisk = ($diskSamples.CounterSamples | Measure-Object -Property CookedValue -Average).Average
        $maxDisk = ($diskSamples.CounterSamples | Measure-Object -Property CookedValue -Maximum).Maximum
        $minDisk = ($diskSamples.CounterSamples | Measure-Object -Property CookedValue -Minimum).Minimum
        
        $perfData += [PSCustomObject]@{
            Metric = "Disk Activity"
            Average = [Math]::Round($avgDisk, 2)
            Maximum = [Math]::Round($maxDisk, 2)
            Minimum = [Math]::Round($minDisk, 2)
            Unit = "%"
        }
    }
    
    if ($perfData.Count -gt 0) {
        $HTMLReport += "<div class='info-box'><strong>Note:</strong> Performance data shows metrics sampled over 10 seconds.</div>"
        $HTMLReport += "<table><tr><th>Metric</th><th>Average</th><th>Maximum</th><th>Minimum</th><th>Unit</th></tr>"
        
        foreach ($perf in $perfData) {
            $HTMLReport += "<tr>"
            $HTMLReport += "<td><strong>$($perf.Metric)</strong></td>"
            $HTMLReport += "<td>$($perf.Average)</td>"
            $HTMLReport += "<td>$($perf.Maximum)</td>"
            $HTMLReport += "<td>$($perf.Minimum)</td>"
            $HTMLReport += "<td>$($perf.Unit)</td>"
            $HTMLReport += "</tr>"
        }
        $HTMLReport += "</table>"
        
        $cpuPerfIssue = $perfData | Where-Object { $_.Metric -eq "CPU Usage" -and $_.Average -gt 80 }
        $memPerfIssue = $perfData | Where-Object { $_.Metric -eq "Memory Usage" -and $_.Average -gt 90 }
        
        if ($cpuPerfIssue) {
            $HTMLReport += "<div class='info-box warning'><strong>Performance Warning:</strong> CPU usage is high (avg: $($cpuPerfIssue.Average)%)</div>"
        }
        if ($memPerfIssue) {
            $HTMLReport += "<div class='info-box warning'><strong>Performance Warning:</strong> Memory usage is high (avg: $($memPerfIssue.Average)%)</div>"
        }
        if (-not $cpuPerfIssue -and -not $memPerfIssue) {
            $HTMLReport += "<div class='info-box success'><strong>Performance Status:</strong> System performance is within normal parameters</div>"
        }
    } else {
        $HTMLReport += "<div class='info-box warning'>Could not collect performance data</div>"
    }
    
} catch {
    $HTMLReport += "<div class='info-box warning'>Error retrieving performance data: $($_.Exception.Message)</div>"
}

# ============================================
# Section 5: Critical Events and Errors
# ============================================
Write-Host "`nGathering critical events and errors from Event Viewer..." -ForegroundColor Green

$HTMLReport += "<h2>Critical Events and Errors (Last 7 Days)</h2>"

try {
    $eventLogs = @('System', 'Application', 'Security')
    $allEvents = @()
    $startTime = (Get-Date).AddDays(-7)
    
    Write-Host "  Scanning Event Logs (this may take a moment)..." -ForegroundColor Yellow
    
    foreach ($logName in $eventLogs) {
        try {
            # Get Critical (Level 1) and Error (Level 2) events
            $events = Get-WinEvent -FilterHashtable @{
                LogName = $logName
                Level = @(1, 2)  # 1 = Critical, 2 = Error
                StartTime = $startTime
            } -ErrorAction SilentlyContinue
            
            if ($events) {
                foreach ($evt in $events) {
                    $allEvents += [PSCustomObject]@{
                        LogName = $logName
                        Level = switch ($evt.Level) {
                            1 { "Critical" }
                            2 { "Error" }
                            default { $evt.Level }
                        }
                        EventID = $evt.Id
                        Source = $evt.ProviderName
                        Message = $evt.Message
                        TimeCreated = $evt.TimeCreated
                    }
                }
            }
        } catch {
            Write-Host "  Warning: Could not read $logName log - $($_.Exception.Message)" -ForegroundColor Yellow
        }
    }
    
    if ($allEvents.Count -gt 0) {
        # Group events by EventID and Source, count occurrences
        $eventSummary = $allEvents | Group-Object EventID, Source, Level | 
            Select-Object @{
                Name = 'Count'
                Expression = { $_.Count }
            }, @{
                Name = 'EventID'
                Expression = { $_.Group[0].EventID }
            }, @{
                Name = 'Source'
                Expression = { $_.Group[0].Source }
            }, @{
                Name = 'Level'
                Expression = { $_.Group[0].Level }
            }, @{
                Name = 'LogName'
                Expression = { $_.Group[0].LogName }
            }, @{
                Name = 'SampleMessage'
                Expression = { 
                    $msg = $_.Group[0].Message
                    if ($msg.Length -gt 150) {
                        $msg.Substring(0, 150) + "..."
                    } else {
                        $msg
                    }
                }
            }, @{
                Name = 'LastOccurrence'
                Expression = { ($_.Group | Sort-Object TimeCreated -Descending | Select-Object -First 1).TimeCreated }
            } | Sort-Object Count -Descending
        
        # Display summary stats
        $totalCritical = ($allEvents | Where-Object { $_.Level -eq "Critical" }).Count
        $totalErrors = ($allEvents | Where-Object { $_.Level -eq "Error" }).Count
        $uniqueEventTypes = $eventSummary.Count
        
        if ($totalCritical -gt 0) {
            $HTMLReport += "<div class='info-box error'><strong>Critical Events:</strong> $totalCritical critical event(s) found in the last 7 days</div>"
        }
        if ($totalErrors -gt 0) {
            $criticalityClass = if ($totalErrors -gt 100) { "error" } elseif ($totalErrors -gt 50) { "warning" } else { "" }
            $HTMLReport += "<div class='info-box $criticalityClass'><strong>Error Events:</strong> $totalErrors error event(s) found in the last 7 days</div>"
        }
        
        $HTMLReport += "<div class='info-box'><strong>Summary:</strong> $uniqueEventTypes unique error type(s) across $($eventLogs -join ', ') logs</div>"
        
        # Display top events in table
        $HTMLReport += "<h3>Top Events by Frequency</h3>"
        $HTMLReport += "<table><tr><th>Count</th><th>Level</th><th>Event ID</th><th>Source</th><th>Log</th><th>Sample Message</th><th>Last Occurrence</th></tr>"
        
        # Show top 50 most frequent events
        foreach ($evt in ($eventSummary | Select-Object -First 50)) {
            $levelClass = if ($evt.Level -eq "Critical") { "error" } elseif ($evt.Level -eq "Error") { "warning" } else { "" }
            
            $HTMLReport += "<tr class='$levelClass'>"
            $HTMLReport += "<td><strong>$($evt.Count)</strong></td>"
            $HTMLReport += "<td>$($evt.Level)</td>"
            $HTMLReport += "<td>$($evt.EventID)</td>"
            $HTMLReport += "<td>$($evt.Source)</td>"
            $HTMLReport += "<td>$($evt.LogName)</td>"
            $HTMLReport += "<td style='font-size: 11px;'>$($evt.SampleMessage)</td>"
            $HTMLReport += "<td>$($evt.LastOccurrence.ToString('yyyy-MM-dd HH:mm:ss'))</td>"
            $HTMLReport += "</tr>"
        }
        $HTMLReport += "</table>"
        
        if ($eventSummary.Count -gt 50) {
            $HTMLReport += "<div class='info-box'><strong>Note:</strong> Showing top 50 of $($eventSummary.Count) unique event types. Review Event Viewer for complete details.</div>"
        }
        
    } else {
        $HTMLReport += "<div class='info-box success'><strong>Excellent:</strong> No critical events or errors found in the last 7 days</div>"
    }
    
} catch {
    $HTMLReport += "<div class='info-box warning'>Error retrieving event log information: $($_.Exception.Message)</div>"
}

# ============================================
# Section 6: User Login Information
# ============================================
Write-Host "`nGathering login information..." -ForegroundColor Green

$HTMLReport += "<h2>User Login Information</h2>"

# Currently Logged In Users
$HTMLReport += "<h3>Currently Logged In Users</h3>"

try {
    $currentlyLoggedIn = @()
    
    try {
        $quserOutput = quser 2>$null
        if ($quserOutput) {
            $quserOutput | Select-Object -Skip 1 | ForEach-Object {
                $line = $_ -replace '\s{2,}', ','
                $fields = $line -split ','
                
                if ($fields.Count -ge 4) {
                    $sessionInfo = [PSCustomObject]@{
                        Username = $fields[0].Trim().TrimStart('>')
                        SessionName = if ($fields[1] -match '^\d+$') { 'Console' } else { $fields[1].Trim() }
                        SessionID = if ($fields[1] -match '^\d+$') { $fields[1].Trim() } else { $fields[2].Trim() }
                        State = if ($fields[1] -match '^\d+$') { $fields[2].Trim() } else { $fields[3].Trim() }
                        IdleTime = if ($fields.Count -ge 5) { $fields[-2].Trim() } else { 'N/A' }
                        LogonTime = if ($fields.Count -ge 5) { $fields[-1].Trim() } else { 'N/A' }
                    }
                    $currentlyLoggedIn += $sessionInfo
                }
            }
        }
    } catch {
        Write-Host "quser command failed, trying alternative method..." -ForegroundColor Yellow
    }
    
    if ($currentlyLoggedIn.Count -eq 0) {
        $logonSessions = Get-CimInstance -ClassName Win32_LogonSession -ErrorAction SilentlyContinue | 
                         Where-Object { $_.LogonType -in @(2, 10) }
        
        foreach ($session in $logonSessions) {
            $user = Get-CimInstance -ClassName Win32_LoggedOnUser -ErrorAction SilentlyContinue | 
                    Where-Object { $_.Dependent.LogonId -eq $session.LogonId } | 
                    Select-Object -First 1
            
            if ($user) {
                $username = $user.Antecedent.Name
                $domain = $user.Antecedent.Domain
                $logonTime = [Management.ManagementDateTimeConverter]::ToDateTime($session.StartTime)
                
                $sessionInfo = [PSCustomObject]@{
                    Username = "$domain\$username"
                    SessionName = switch ($session.LogonType) {
                        2 { "Interactive" }
                        10 { "RemoteInteractive" }
                        default { "Type $($session.LogonType)" }
                    }
                    SessionID = $session.LogonId
                    State = "Active"
                    IdleTime = "N/A"
                    LogonTime = $logonTime.ToString("MM/dd/yyyy HH:mm")
                }
                $currentlyLoggedIn += $sessionInfo
            }
        }
    }
    
    if ($currentlyLoggedIn.Count -gt 0) {
        $HTMLReport += "<table><tr><th>Username</th><th>Session Name</th><th>Session ID</th><th>State</th><th>Idle Time</th><th>Logon Time</th></tr>"
        foreach ($user in $currentlyLoggedIn) {
            $stateClass = if ($user.State -eq 'Active') { 'success' } else { '' }
            $HTMLReport += "<tr class='$stateClass'>"
            $HTMLReport += "<td><strong>$($user.Username)</strong></td>"
            $HTMLReport += "<td>$($user.SessionName)</td>"
            $HTMLReport += "<td>$($user.SessionID)</td>"
            $HTMLReport += "<td>$($user.State)</td>"
            $HTMLReport += "<td>$($user.IdleTime)</td>"
            $HTMLReport += "<td>$($user.LogonTime)</td>"
            $HTMLReport += "</tr>"
        }
        $HTMLReport += "</table>"
        $HTMLReport += "<div class='info-box success'><strong>Currently Logged In:</strong> $($currentlyLoggedIn.Count) active user session(s)</div>"
    } else {
        $HTMLReport += "<div class='info-box'>No users currently logged in</div>"
    }
} catch {
    $HTMLReport += "<div class='info-box warning'>Error retrieving currently logged in users: $($_.Exception.Message)</div>"
}

# Historical Login Information
$HTMLReport += "<h3>Login History (Last 30 Days)</h3>"

try {
    $LogonEvents = Get-WinEvent -FilterHashtable @{
        LogName = 'Security'
        ID = 4624
        StartTime = (Get-Date).AddDays(-30)
    } -ErrorAction SilentlyContinue | Where-Object {
        $_.Properties[8].Value -in @(2, 10)
    }

    $LogonSummary = $LogonEvents | ForEach-Object {
        [PSCustomObject]@{
            UserName = $_.Properties[5].Value
            LogonType = switch ($_.Properties[8].Value) {
                2 { "Interactive" }
                10 { "Remote Desktop" }
                default { $_.Properties[8].Value }
            }
            TimeCreated = $_.TimeCreated
        }
    } | Group-Object UserName | Select-Object @{
        Name = 'UserName'
        Expression = { $_.Name }
    }, @{
        Name = 'LoginCount'
        Expression = { $_.Count }
    }, @{
        Name = 'LastLogin'
        Expression = { ($_.Group | Sort-Object TimeCreated -Descending | Select-Object -First 1).TimeCreated }
    } | Sort-Object LoginCount -Descending

    if ($LogonSummary) {
        $HTMLReport += "<table><tr><th>Username</th><th>Login Count</th><th>Last Login</th></tr>"
        foreach ($user in $LogonSummary) {
            $HTMLReport += "<tr><td>$($user.UserName)</td><td>$($user.LoginCount)</td><td>$($user.LastLogin)</td></tr>"
        }
        $HTMLReport += "</table>"
        
        $TotalLogins = ($LogonSummary | Measure-Object -Property LoginCount -Sum).Sum
        $UniqueUsers = $LogonSummary.Count
        $HTMLReport += "<div class='info-box success'><strong>Summary:</strong> $UniqueUsers unique user(s) with $TotalLogins total login(s) in the last 30 days</div>"
    } else {
        $HTMLReport += "<div class='info-box warning'>No login events found in the last 30 days</div>"
    }
} catch {
    $HTMLReport += "<div class='info-box warning'>Error retrieving login history: $($_.Exception.Message)</div>"
}

# ============================================
# Section 7: Installed Programs
# ============================================
Write-Host "Gathering installed programs..." -ForegroundColor Green

$HTMLReport += "<h2>Installed Programs</h2>"

try {
    $InstalledPrograms = @()
    
    $RegistryPaths = @(
        'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\Software\Wow6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
    )
    
    foreach ($Path in $RegistryPaths) {
        $InstalledPrograms += Get-ItemProperty $Path -ErrorAction SilentlyContinue | 
            Where-Object { $_.DisplayName } |
            Select-Object DisplayName, DisplayVersion, Publisher, InstallDate
    }
    
    $InstalledPrograms = $InstalledPrograms | Sort-Object -Property DisplayName -Unique
    
    if ($InstalledPrograms) {
        $HTMLReport += "<table><tr><th>Program Name</th><th>Version</th><th>Publisher</th><th>Install Date</th></tr>"
        foreach ($program in $InstalledPrograms) {
            $HTMLReport += "<tr><td>$($program.DisplayName)</td><td>$($program.DisplayVersion)</td><td>$($program.Publisher)</td><td>$($program.InstallDate)</td></tr>"
        }
        $HTMLReport += "</table>"
        $HTMLReport += "<div class='info-box success'><strong>Total Programs:</strong> $($InstalledPrograms.Count)</div>"
    } else {
        $HTMLReport += "<div class='info-box warning'>No installed programs found</div>"
    }
} catch {
    $HTMLReport += "<div class='info-box warning'>Error retrieving installed programs: $($_.Exception.Message)</div>"
}

# ============================================
# Section 8: Windows Update Status
# ============================================
Write-Host "Gathering Windows Update status..." -ForegroundColor Green

$HTMLReport += "<h2>Windows Update Status</h2>"

try {
    $WUService = Get-Service -Name wuauserv
    $HTMLReport += "<div class='info-box'><strong>Windows Update Service Status:</strong> $($WUService.Status)</div>"
    
    $UpdateSession = New-Object -ComObject Microsoft.Update.Session
    $UpdateSearcher = $UpdateSession.CreateUpdateSearcher()
    
    Write-Host "Checking for available updates..." -ForegroundColor Yellow
    $SearchResult = $UpdateSearcher.Search("IsInstalled=0")
    
    $PendingUpdates = $SearchResult.Updates
    if ($PendingUpdates.Count -gt 0) {
        $HTMLReport += "<div class='info-box warning'><strong>Pending Updates:</strong> $($PendingUpdates.Count) update(s) available</div>"
        $HTMLReport += "<table><tr><th>Update Title</th><th>Severity</th><th>Size (MB)</th></tr>"
        foreach ($update in $PendingUpdates) {
            $SizeMB = [math]::Round($update.MaxDownloadSize / 1MB, 2)
            $HTMLReport += "<tr><td>$($update.Title)</td><td>$($update.MsrcSeverity)</td><td>$SizeMB</td></tr>"
        }
        $HTMLReport += "</table>"
    } else {
        $HTMLReport += "<div class='info-box success'><strong>No pending updates</strong></div>"
    }
    
    $UpdateHistory = $UpdateSearcher.GetTotalHistoryCount()
    if ($UpdateHistory -gt 0) {
        $History = $UpdateSearcher.QueryHistory(0, 10) | ForEach-Object {
            [PSCustomObject]@{
                Title = $_.Title
                Date = $_.Date
                Operation = switch ($_.Operation) {
                    1 { "Installation" }
                    2 { "Uninstallation" }
                    3 { "Other" }
                    default { $_.Operation }
                }
                Status = switch ($_.ResultCode) {
                    0 { "Not Started" }
                    1 { "In Progress" }
                    2 { "Succeeded" }
                    3 { "Succeeded With Errors" }
                    4 { "Failed" }
                    5 { "Aborted" }
                    default { $_.ResultCode }
                }
            }
        }
        
        $HTMLReport += "<h3>Recent Update History (Last 10)</h3>"
        $HTMLReport += "<table><tr><th>Update</th><th>Date</th><th>Operation</th><th>Status</th></tr>"
        foreach ($item in $History) {
            $HTMLReport += "<tr><td>$($item.Title)</td><td>$($item.Date)</td><td>$($item.Operation)</td><td>$($item.Status)</td></tr>"
        }
        $HTMLReport += "</table>"
    }
    
} catch {
    $HTMLReport += "<div class='info-box warning'>Error retrieving Windows Update status: $($_.Exception.Message)</div>"
}

# ============================================
# Finalize and Save Report
# ============================================
$HTMLReport += @"
    <div class="info-box" style="margin-top: 40px;">
        <strong>Report completed at:</strong> $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
    </div>
</body>
</html>
"@

$HTMLReport | Out-File -FilePath $ReportPath -Encoding UTF8

Write-Host "`nReport generated successfully!" -ForegroundColor Green
Write-Host "Location: $ReportPath" -ForegroundColor Cyan
Write-Host "`nOpening report in default browser..." -ForegroundColor Yellow

Start-Process $ReportPath