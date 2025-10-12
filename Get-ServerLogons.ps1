<#
.SYNOPSIS
    Scans all Windows servers to identify logged-in users, idle times, and session IDs.

.DESCRIPTION
    This script connects to Windows servers in your environment and collects information about:
    - Currently logged-in users
    - Session IDs
    - Idle time for each session
    - Session type (Console, RDP, etc.)
    - Login time
    
    Generates console output, CSV, and HTML reports.

.PARAMETER ComputerName
    Array of computer names to scan. If not specified, queries Active Directory for all servers.

.PARAMETER OUPath
    LDAP path to specific OU to scan servers from. Example: "OU=Servers,DC=contoso,DC=com"

.PARAMETER OutputPath
    Directory path where reports will be saved. Defaults to current directory.

.PARAMETER ExportFormat
    Export formats. Valid: 'Console', 'CSV', 'HTML', 'All'. Default: 'All'.

.PARAMETER Credential
    PSCredential for remote server access if needed.

.PARAMETER IncludeOffline
    Include offline servers in the report with status.

.PARAMETER SkipCIMFallback
    Skip CIM/WMI fallback method. Only use PowerShell Remoting (quser). Servers without PSRemoting will be marked as inaccessible.

.PARAMETER CIMTimeout
    Timeout in seconds for CIM queries. Default: 30 seconds.

.EXAMPLE
    .\Get-ServerLogons.ps1
    Scans all servers from Active Directory.

.EXAMPLE
    .\Get-ServerLogons.ps1 -ComputerName "SERVER01","SERVER02","SERVER03"
    Scans specific servers.

.EXAMPLE
    .\Get-ServerLogons.ps1 -SkipCIMFallback
    Only uses PowerShell Remoting, skips CIM fallback method.

.EXAMPLE
    .\Get-ServerLogons.ps1 -CIMTimeout 60
    Uses 60 second timeout for CIM queries instead of default 30 seconds.

.NOTES
    Author: Server Logon Scanner Script
    Version: 1.1
    Requires: PowerShell 5.1+ and appropriate permissions
#>

[CmdletBinding()]
param(
    [Parameter(HelpMessage = "Array of computer names to scan")]
    [string[]]$ComputerName,
    
    [Parameter(HelpMessage = "LDAP path to OU containing servers")]
    [string]$OUPath,
    
    [Parameter(HelpMessage = "Directory path for reports")]
    [string]$OutputPath = (Get-Location).Path,
    
    [Parameter(HelpMessage = "Export format(s)")]
    [ValidateSet('Console', 'CSV', 'HTML', 'All')]
    [string[]]$ExportFormat = @('All'),
    
    [Parameter(HelpMessage = "Credential for remote access")]
    [System.Management.Automation.PSCredential]$Credential,
    
    [Parameter(HelpMessage = "Include offline servers in report")]
    [switch]$IncludeOffline,
    
    [Parameter(HelpMessage = "Skip CIM/WMI fallback method, only use PowerShell Remoting")]
    [switch]$SkipCIMFallback,
    
    [Parameter(HelpMessage = "Timeout in seconds for CIM queries")]
    [ValidateRange(5, 300)]
    [int]$CIMTimeout = 30
)

#region INITIALIZATION

$script:StartTime = Get-Date
$script:LogonData = @()
$script:OfflineServers = @()

if (-not (Test-Path $OutputPath)) {
    New-Item -Path $OutputPath -ItemType Directory -Force | Out-Null
}

$timestamp = Get-Date -Format "yyyyMMdd_HHmmss"

if ($ExportFormat -contains 'All') {
    $ExportFormat = @('Console', 'CSV', 'HTML')
}

#endregion INITIALIZATION

#region FUNCTIONS

function Write-ColorOutput {
    param(
        [string]$Message,
        [string]$Color = 'White',
        [switch]$NoNewline
    )
    
    if ($NoNewline) {
        Write-Host $Message -ForegroundColor $Color -NoNewline
    } else {
        Write-Host $Message -ForegroundColor $Color
    }
}

function Get-ServerList {
    param(
        [string[]]$Computers,
        [string]$OU
    )
    
    $serverList = @()
    
    if ($Computers) {
        Write-ColorOutput "Using provided computer list: $($Computers.Count) server(s)" -Color Cyan
        return $Computers
    }
    
    try {
        Write-ColorOutput "Querying Active Directory for Windows servers..." -Color Cyan
        
        $searcher = New-Object System.DirectoryServices.DirectorySearcher
        $searcher.Filter = "(&(objectCategory=computer)(operatingSystem=*server*))"
        
        if ($OU) {
            $searcher.SearchRoot = New-Object System.DirectoryServices.DirectoryEntry("LDAP://$OU")
            Write-ColorOutput "  Searching in OU: $OU" -Color Gray
        }
        
        $searcher.PropertiesToLoad.Add("name") | Out-Null
        $searcher.PropertiesToLoad.Add("dnshostname") | Out-Null
        $searcher.PageSize = 1000
        
        $results = $searcher.FindAll()
        
        foreach ($result in $results) {
            $dnsName = $result.Properties["dnshostname"]
            if ($dnsName) {
                $serverList += $dnsName[0]
            } else {
                $serverList += $result.Properties["name"][0]
            }
        }
        
        Write-ColorOutput "  Found $($serverList.Count) server(s) in Active Directory" -Color Green
        return $serverList
        
    } catch {
        Write-ColorOutput "  Error querying Active Directory: $($_.Exception.Message)" -Color Red
        Write-ColorOutput "  Please provide server names using -ComputerName parameter" -Color Yellow
        return @()
    }
}

function Get-RemoteLogonSessions {
    param(
        [string]$Computer,
        [System.Management.Automation.PSCredential]$Cred,
        [switch]$SkipCIM,
        [int]$TimeoutSeconds = 30
    )
    
    $sessions = @()
    
    if (-not (Test-Connection -ComputerName $Computer -Count 1 -Quiet -ErrorAction SilentlyContinue)) {
        Write-ColorOutput "    ✗ $Computer is offline or unreachable" -Color Red
        $script:OfflineServers += [PSCustomObject]@{
            ServerName = $Computer
            Status = "Offline/Unreachable"
            Error = "Failed to ping"
        }
        return $null
    }
    
    try {
        $scriptBlock = {
            $quserOutput = quser 2>$null
            if ($quserOutput) {
                $sessions = @()
                $quserOutput | Select-Object -Skip 1 | ForEach-Object {
                    $line = $_ -replace '\s{2,}', ','
                    $fields = $line -split ','
                    
                    if ($fields.Count -ge 4) {
                        $username = $fields[0].Trim().TrimStart('>')
                        
                        if ($fields[1] -match '^\d+$') {
                            $sessionName = 'Console'
                            $sessionID = $fields[1]
                            $state = $fields[2]
                            $idleTime = $fields[3]
                            $logonTime = if ($fields.Count -ge 5) { $fields[4..($fields.Count-1)] -join ',' } else { '' }
                        } else {
                            $sessionName = $fields[1]
                            $sessionID = $fields[2]
                            $state = $fields[3]
                            $idleTime = if ($fields.Count -ge 5) { $fields[4] } else { '.' }
                            $logonTime = if ($fields.Count -ge 6) { $fields[5..($fields.Count-1)] -join ',' } else { '' }
                        }
                        
                        $sessions += [PSCustomObject]@{
                            Username = $username
                            SessionName = $sessionName
                            SessionID = $sessionID
                            State = $state
                            IdleTime = $idleTime
                            LogonTime = $logonTime
                        }
                    }
                }
                return $sessions
            }
            return $null
        }
        
        if ($Cred) {
            $remoteSessions = Invoke-Command -ComputerName $Computer -ScriptBlock $scriptBlock -Credential $Cred -ErrorAction Stop
        } else {
            $remoteSessions = Invoke-Command -ComputerName $Computer -ScriptBlock $scriptBlock -ErrorAction Stop
        }
        
        if ($remoteSessions) {
            foreach ($session in $remoteSessions) {
                $sessions += [PSCustomObject]@{
                    ServerName = $Computer
                    Username = $session.Username
                    SessionName = $session.SessionName
                    SessionID = $session.SessionID
                    State = $session.State
                    IdleTime = $session.IdleTime
                    LogonTime = $session.LogonTime
                    Status = "Online"
                }
            }
            return $sessions
        }
        
        # Check if CIM fallback should be skipped
        if ($SkipCIM) {
            Write-ColorOutput "    ⚠ $Computer - PowerShell Remoting failed, CIM fallback is disabled" -Color Yellow
            $script:OfflineServers += [PSCustomObject]@{
                ServerName = $Computer
                Status = "PSRemoting Failed"
                Error = "PowerShell Remoting not available and CIM fallback is disabled"
            }
            return $null
        }
        
        Write-ColorOutput "    Trying alternate method (CIM) with $TimeoutSeconds second timeout..." -Color Yellow
        
        # Use job with timeout for CIM queries
        $cimJob = Start-Job -ScriptBlock {
            param($CompName, $TimeoutSec)
            
            $sessions = @()
            
            try {
                $cimSessionOption = New-CimSessionOption -Protocol Dcom
                $cimSession = New-CimSession -ComputerName $CompName -SessionOption $cimSessionOption -OperationTimeoutSec $TimeoutSec -ErrorAction Stop
                
                $cimSessions = Get-CimInstance -CimSession $cimSession -ClassName Win32_LogonSession -ErrorAction Stop |
                    Where-Object { $_.LogonType -in @(2, 10) }
                
                foreach ($cimSess in $cimSessions) {
                    $user = Get-CimInstance -CimSession $cimSession -ClassName Win32_LoggedOnUser -ErrorAction SilentlyContinue |
                        Where-Object { $_.Dependent.LogonId -eq $cimSess.LogonId } |
                        Select-Object -First 1
                    
                    if ($user) {
                        $username = "$($user.Antecedent.Domain)\$($user.Antecedent.Name)"
                        
                        # Filter out system accounts
                        $systemAccounts = @('DWM-', 'UMFD-', 'SYSTEM', 'LOCAL SERVICE', 'NETWORK SERVICE')
                        $isSystemAccount = $false
                        foreach ($sysAccount in $systemAccounts) {
                            if ($username -like "*$sysAccount*") {
                                $isSystemAccount = $true
                                break
                            }
                        }
                        
                        if ($isSystemAccount) {
                            continue
                        }
                        
                        $logonTimeString = "Unknown"
                        try {
                            if ($cimSess.StartTime) {
                                $logonTime = [Management.ManagementDateTimeConverter]::ToDateTime($cimSess.StartTime)
                                $logonTimeString = $logonTime.ToString("MM/dd/yyyy HH:mm")
                            }
                        } catch {
                            $logonTimeString = "Unable to determine"
                        }
                        
                        $sessionType = switch ($cimSess.LogonType) {
                            2 { "Interactive" }
                            10 { "RemoteInteractive" }
                            default { "Type $($cimSess.LogonType)" }
                        }
                        
                        $sessions += [PSCustomObject]@{
                            Username = $username
                            SessionName = $sessionType
                            SessionID = $cimSess.LogonId
                            State = "Active"
                            IdleTime = "Unable to determine (enable PSRemoting for idle time)"
                            LogonTime = $logonTimeString
                        }
                    }
                }
                
                Remove-CimSession -CimSession $cimSession -ErrorAction SilentlyContinue
                
            } catch {
                throw $_.Exception.Message
            }
            
            return $sessions
        } -ArgumentList $Computer, $TimeoutSeconds
        
        # Wait for job to complete with timeout
        $jobCompleted = Wait-Job -Job $cimJob -Timeout $TimeoutSeconds
        
        if ($jobCompleted) {
            $jobResult = Receive-Job -Job $cimJob -ErrorAction SilentlyContinue
            Remove-Job -Job $cimJob -Force
            
            if ($jobResult) {
                foreach ($session in $jobResult) {
                    $sessions += [PSCustomObject]@{
                        ServerName = $Computer
                        Username = $session.Username
                        SessionName = $session.SessionName
                        SessionID = $session.SessionID
                        State = $session.State
                        IdleTime = $session.IdleTime
                        LogonTime = $session.LogonTime
                        Status = "Online"
                    }
                }
            }
        } else {
            # Job timed out
            Stop-Job -Job $cimJob -ErrorAction SilentlyContinue
            Remove-Job -Job $cimJob -Force -ErrorAction SilentlyContinue
            
            Write-ColorOutput "    ⏱ $Computer - CIM query timed out after $TimeoutSeconds seconds" -Color Red
            $script:OfflineServers += [PSCustomObject]@{
                ServerName = $Computer
                Status = "Timeout"
                Error = "CIM query exceeded timeout of $TimeoutSeconds seconds"
            }
            return $null
        }
        
        if ($sessions.Count -eq 0) {
            Write-ColorOutput "    ✓ $Computer is online but no users logged in" -Color Gray
        }
        
        return $sessions
        
    } catch {
        Write-ColorOutput "    ✗ Error accessing $Computer : $($_.Exception.Message)" -Color Red
        $script:OfflineServers += [PSCustomObject]@{
            ServerName = $Computer
            Status = "Access Denied / Error"
            Error = $_.Exception.Message
        }
        return $null
    }
}

function Export-ConsoleReport {
    Write-ColorOutput "`n╔══════════════════════════════════════════════════════════════════════════╗" -Color Cyan
    Write-ColorOutput "║                    SERVER LOGON SESSIONS REPORT                          ║" -Color Cyan
    Write-ColorOutput "╚══════════════════════════════════════════════════════════════════════════╝`n" -Color Cyan
    
    if ($script:LogonData.Count -eq 0) {
        Write-ColorOutput "No active logon sessions found on any servers." -Color Yellow
    } else {
        $serverGroups = $script:LogonData | Group-Object ServerName | Sort-Object Name
        
        foreach ($group in $serverGroups) {
            Write-ColorOutput "┌─────────────────────────────────────────────────────────────────────────" -Color Cyan
            Write-ColorOutput "│ Server: " -Color Cyan -NoNewline
            Write-ColorOutput $group.Name -Color White
            Write-ColorOutput "├─────────────────────────────────────────────────────────────────────────" -Color Cyan
            
            foreach ($session in ($group.Group | Sort-Object Username)) {
                $idleColor = if ($session.IdleTime -match '^\d+\+') {
                    'Red'
                } elseif ($session.IdleTime -match '^\d{2,}:') {
                    'Yellow'
                } else {
                    'Green'
                }
                
                Write-ColorOutput "│   User: " -Color White -NoNewline
                Write-ColorOutput "$($session.Username)" -Color Cyan -NoNewline
                Write-ColorOutput " | Session: " -Color White -NoNewline
                Write-ColorOutput "$($session.SessionName)" -Color Gray -NoNewline
                Write-ColorOutput " | ID: " -Color White -NoNewline
                Write-ColorOutput "$($session.SessionID)" -Color Gray
                
                Write-ColorOutput "│     State: " -Color White -NoNewline
                Write-ColorOutput "$($session.State)" -Color Green -NoNewline
                Write-ColorOutput " | Idle: " -Color White -NoNewline
                Write-ColorOutput "$($session.IdleTime)" -Color $idleColor -NoNewline
                Write-ColorOutput " | Logon: " -Color White -NoNewline
                Write-ColorOutput "$($session.LogonTime)" -Color Gray
            }
            
            Write-ColorOutput "└─────────────────────────────────────────────────────────────────────────`n" -Color Cyan
        }
    }
    
    $totalServers = ($script:LogonData | Select-Object -Property ServerName -Unique).Count
    $totalSessions = $script:LogonData.Count
    $totalOffline = $script:OfflineServers.Count
    
    Write-ColorOutput "╔══════════════════════════════════════════════════════════════════════════╗" -Color Green
    Write-ColorOutput "║                              SUMMARY                                     ║" -Color Green
    Write-ColorOutput "╠══════════════════════════════════════════════════════════════════════════╣" -Color Green
    Write-ColorOutput "║ Servers with active sessions: $totalServers" -Color White
    Write-ColorOutput "║ Total active sessions: $totalSessions" -Color White
    Write-ColorOutput "║ Offline/Inaccessible servers: $totalOffline" -Color White
    Write-ColorOutput "╚══════════════════════════════════════════════════════════════════════════╝`n" -Color Green
}

function Export-CSVReports {
    param([string]$Path)
    
    try {
        Write-ColorOutput "Exporting CSV reports..." -Color Yellow
        
        if ($script:LogonData.Count -gt 0) {
            $csvFile = Join-Path $Path "ServerLogonSessions_$timestamp.csv"
            $script:LogonData | Export-Csv -Path $csvFile -NoTypeInformation -Encoding UTF8
            Write-ColorOutput "✓ Active sessions CSV saved: $csvFile" -Color Green
        }
        
        if ($script:OfflineServers.Count -gt 0) {
            $offlineFile = Join-Path $Path "ServerLogonSessions_Offline_$timestamp.csv"
            $script:OfflineServers | Export-Csv -Path $offlineFile -NoTypeInformation -Encoding UTF8
            Write-ColorOutput "✓ Offline servers CSV saved: $offlineFile" -Color Green
        }
        
    } catch {
        Write-ColorOutput "✗ Failed to export CSV reports: $($_.Exception.Message)" -Color Red
    }
}

function Export-HTMLReport {
    param([string]$Path)
    
    try {
        Write-ColorOutput "Generating HTML report..." -Color Yellow
        
        $htmlFile = Join-Path $Path "ServerLogonSessions_$timestamp.html"
        
        $totalServers = ($script:LogonData | Select-Object -Property ServerName -Unique).Count
        $totalSessions = $script:LogonData.Count
        $totalOffline = $script:OfflineServers.Count
        $reportTime = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
        $duration = (Get-Date) - $script:StartTime
        
        $htmlContent = @"
<!DOCTYPE html>
<html>
<head>
    <title>Server Logon Sessions Report</title>
    <meta charset="UTF-8">
    <style>
        * { box-sizing: border-box; margin: 0; padding: 0; }
        body {
            font-family: 'Segoe UI', Tahoma, Geneva, Verdana, sans-serif;
            background: linear-gradient(135deg, #667eea 0%, #764ba2 100%);
            padding: 20px;
        }
        .container {
            max-width: 1400px;
            margin: 0 auto;
            background: white;
            border-radius: 10px;
            box-shadow: 0 10px 40px rgba(0,0,0,0.3);
            overflow: hidden;
        }
        .header {
            background: linear-gradient(135deg, #2c3e50 0%, #34495e 100%);
            color: white;
            padding: 30px;
            text-align: center;
        }
        .header h1 { font-size: 32px; margin-bottom: 10px; }
        .header-info { font-size: 14px; opacity: 0.9; }
        .summary-grid {
            display: grid;
            grid-template-columns: repeat(auto-fit, minmax(200px, 1fr));
            gap: 20px;
            padding: 30px;
            background: #f8f9fa;
        }
        .summary-card {
            background: linear-gradient(135deg, #667eea 0%, #764ba2 100%);
            color: white;
            padding: 20px;
            border-radius: 10px;
            text-align: center;
        }
        .summary-value { font-size: 36px; font-weight: bold; margin: 10px 0; }
        .summary-label { font-size: 14px; opacity: 0.9; text-transform: uppercase; }
        .content { padding: 30px; }
        .server-section {
            background: white;
            margin: 20px 0;
            padding: 20px;
            border-radius: 10px;
            border-left: 5px solid #3498db;
            box-shadow: 0 2px 5px rgba(0,0,0,0.1);
        }
        .server-name { font-size: 20px; font-weight: bold; color: #2c3e50; margin-bottom: 15px; }
        table {
            width: 100%;
            border-collapse: collapse;
            margin: 10px 0;
        }
        th {
            background: #34495e;
            color: white;
            padding: 12px;
            text-align: left;
        }
        td {
            padding: 10px;
            border-bottom: 1px solid #ecf0f1;
        }
        tr:hover { background: #f8f9fa; }
        .idle-low { color: #27ae60; font-weight: bold; }
        .idle-medium { color: #f39c12; font-weight: bold; }
        .idle-high { color: #e74c3c; font-weight: bold; }
        .status-active { color: #27ae60; font-weight: bold; }
        .status-disc { color: #e74c3c; font-weight: bold; }
        .footer {
            text-align: center;
            padding: 20px;
            background: #ecf0f1;
            color: #7f8c8d;
            font-size: 12px;
        }
    </style>
</head>
<body>
    <div class="container">
        <div class="header">
            <h1>🖥️ Server Logon Sessions Report</h1>
            <div class="header-info">
                <strong>Generated:</strong> $reportTime<br>
                <strong>Scan Duration:</strong> $duration
            </div>
        </div>
        
        <div class="summary-grid">
            <div class="summary-card">
                <div class="summary-label">Servers Scanned</div>
                <div class="summary-value">$($totalServers + $totalOffline)</div>
            </div>
            <div class="summary-card">
                <div class="summary-label">Servers with Logons</div>
                <div class="summary-value">$totalServers</div>
            </div>
            <div class="summary-card">
                <div class="summary-label">Active Sessions</div>
                <div class="summary-value">$totalSessions</div>
            </div>
            <div class="summary-card">
                <div class="summary-label">Offline Servers</div>
                <div class="summary-value">$totalOffline</div>
            </div>
        </div>
        
        <div class="content">
"@

        if ($script:LogonData.Count -gt 0) {
            $serverGroups = $script:LogonData | Group-Object ServerName | Sort-Object Name
            
            foreach ($group in $serverGroups) {
                $htmlContent += "<div class='server-section'><div class='server-name'>$($group.Name)</div><table><thead><tr><th>Username</th><th>Session Name</th><th>Session ID</th><th>State</th><th>Idle Time</th><th>Logon Time</th></tr></thead><tbody>"
                
                foreach ($session in ($group.Group | Sort-Object Username)) {
                    $idleClass = if ($session.IdleTime -match '^\d+\+') {
                        'idle-high'
                    } elseif ($session.IdleTime -match '^\d{2,}:') {
                        'idle-medium'
                    } else {
                        'idle-low'
                    }
                    
                    $stateClass = if ($session.State -eq 'Active') { 'status-active' } else { 'status-disc' }
                    
                    $htmlContent += "<tr><td><strong>$($session.Username)</strong></td><td>$($session.SessionName)</td><td>$($session.SessionID)</td><td class='$stateClass'>$($session.State)</td><td class='$idleClass'>$($session.IdleTime)</td><td>$($session.LogonTime)</td></tr>"
                }
                
                $htmlContent += "</tbody></table></div>"
            }
        } else {
            $htmlContent += "<div class='server-section'><p>No active logon sessions found.</p></div>"
        }
        
        if ($script:OfflineServers.Count -gt 0) {
            $htmlContent += "<div class='server-section' style='border-left-color: #e74c3c;'><div class='server-name' style='color: #e74c3c;'>Offline / Inaccessible Servers</div><table><thead><tr><th>Server Name</th><th>Status</th><th>Error</th></tr></thead><tbody>"
            
            foreach ($server in $script:OfflineServers) {
                $htmlContent += "<tr><td><strong>$($server.ServerName)</strong></td><td>$($server.Status)</td><td style='font-size: 11px;'>$($server.Error)</td></tr>"
            }
            
            $htmlContent += "</tbody></table></div>"
        }
        
        $htmlContent += "</div><div class='footer'><p><strong>Server Logon Sessions Scanner</strong></p><p>Report generated on $reportTime | Execution time: $duration</p></div></div></body></html>"
        
        $htmlContent | Out-File -FilePath $htmlFile -Encoding UTF8
        Write-ColorOutput "✓ HTML report saved: $htmlFile" -Color Green
        
        try {
            Start-Process $htmlFile
            Write-ColorOutput "✓ Opening report in default browser..." -Color Green
        } catch {
            Write-ColorOutput "⚠ Could not open report automatically" -Color Yellow
        }
        
    } catch {
        Write-ColorOutput "✗ Failed to generate HTML report: $($_.Exception.Message)" -Color Red
    }
}

#endregion FUNCTIONS

#region MAIN EXECUTION

try {
    Write-Host ""
    Write-Host "================================================================" -ForegroundColor Cyan
    Write-Host "  WINDOWS SERVER LOGON SESSION SCANNER" -ForegroundColor Cyan
    Write-Host "================================================================" -ForegroundColor Cyan
    Write-Host ""
    
    if ($SkipCIMFallback) {
        Write-ColorOutput "CIM Fallback: DISABLED - Only using PowerShell Remoting" -Color Yellow
    } else {
        Write-ColorOutput "CIM Fallback: ENABLED - Timeout set to $CIMTimeout seconds" -Color Cyan
    }
    Write-Host ""
    
    $servers = Get-ServerList -Computers $ComputerName -OU $OUPath
    
    if ($servers.Count -eq 0) {
        Write-ColorOutput "No servers found to scan. Exiting." -Color Red
        exit 1
    }
    
    Write-ColorOutput "`nScanning $($servers.Count) server(s) for active logon sessions...`n" -Color Yellow
    
    $serverCount = 0
    foreach ($server in $servers) {
        $serverCount++
        Write-Progress -Activity "Scanning Servers" `
                      -Status "Processing $server ($serverCount of $($servers.Count))" `
                      -PercentComplete (($serverCount / $servers.Count) * 100)
        
        Write-ColorOutput "  [$serverCount/$($servers.Count)] Checking: " -Color White -NoNewline
        Write-ColorOutput $server -Color Cyan
        
        $sessions = Get-RemoteLogonSessions -Computer $server -Cred $Credential -SkipCIM:$SkipCIMFallback -TimeoutSeconds $CIMTimeout
        
        if ($sessions) {
            Write-ColorOutput "    ✓ Found $($sessions.Count) active session(s)" -Color Green
            foreach ($session in $sessions) {
                $script:LogonData += $session
            }
        }
    }
    
    Write-Progress -Activity "Scanning Servers" -Completed
    
    if ($ExportFormat -contains 'Console') {
        Export-ConsoleReport
    }
    
    if ($ExportFormat -contains 'CSV') {
        Export-CSVReports -Path $OutputPath
    }
    
    if ($ExportFormat -contains 'HTML') {
        Export-HTMLReport -Path $OutputPath
    }
    
    Write-ColorOutput "`n================================================================" -Color Green
    Write-ColorOutput "  SCAN COMPLETE" -Color Green
    Write-ColorOutput "================================================================" -Color Green
    Write-ColorOutput "Total Execution Time: $((Get-Date) - $script:StartTime)" -Color Yellow
    Write-ColorOutput "Reports saved to: $OutputPath" -Color Cyan
    Write-ColorOutput "================================================================`n" -Color Green
    
} catch {
    Write-ColorOutput "`n✗ Script execution failed: $($_.Exception.Message)" -Color Red
    Write-ColorOutput "Stack Trace:" -Color Red
    Write-ColorOutput $_.ScriptStackTrace -Color Red
    exit 1
}

#endregion MAIN EXECUTION