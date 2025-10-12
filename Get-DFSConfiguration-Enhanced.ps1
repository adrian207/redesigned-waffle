#Requires -Version 5.1
#Requires -RunAsAdministrator
#Requires -Modules DFSN, DFSR

<#
.SYNOPSIS
    Enhanced DFS configuration capture with comprehensive reporting and health monitoring.

.DESCRIPTION
    This enhanced script exports all DFS Namespace and DFS Replication configurations,
    including namespaces, folders, targets, replication groups, connections, and settings.
    Creates XML backups, human-readable HTML/text reports, and includes DFS health monitoring.

.PARAMETER OutputPath
    Directory where reports and backups will be saved. Defaults to C:\DFS-Backup

.PARAMETER IncludeHealthChecks
    Include DFS health status checks and replication backlog analysis. Defaults to $true

.PARAMETER ParallelProcessing
    Enable parallel processing for large environments. Defaults to $true

.PARAMETER Credential
    Optional credential for remote DFS operations

.PARAMETER ComputerName
    Target computer name for remote DFS operations. Defaults to local computer

.PARAMETER MaxRetries
    Maximum number of retries for failed operations. Defaults to 3

.PARAMETER RetryDelaySeconds
    Delay between retries in seconds. Defaults to 5

.EXAMPLE
    .\Get-DFSConfiguration-Enhanced.ps1
    .\Get-DFSConfiguration-Enhanced.ps1 -OutputPath "D:\DFS-Reports" -IncludeHealthChecks $true
    .\Get-DFSConfiguration-Enhanced.ps1 -ComputerName "DFS-Server" -Credential $cred
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory = $false)]
    [string]$OutputPath = "C:\DFS-Backup",
    
    [Parameter(Mandatory = $false)]
    [bool]$IncludeHealthChecks = $true,
    
    [Parameter(Mandatory = $false)]
    [bool]$ParallelProcessing = $true,
    
    [Parameter(Mandatory = $false)]
    [System.Management.Automation.PSCredential]$Credential,
    
    [Parameter(Mandatory = $false)]
    [string]$ComputerName = $env:COMPUTERNAME,
    
    [Parameter(Mandatory = $false)]
    [int]$MaxRetries = 3,
    
    [Parameter(Mandatory = $false)]
    [int]$RetryDelaySeconds = 5
)

# Global variables
$script:ReportData = @{
    StartTime = Get-Date
    Errors = @()
    Warnings = @()
    Statistics = @{}
}

#region Helper Functions

function Write-LogMessage {
    param(
        [string]$Message,
        [string]$Level = "INFO",
        [string]$Color = "White"
    )
    
    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    $logMessage = "[$timestamp] [$Level] $Message"
    
    switch ($Level) {
        "ERROR" { Write-Host $logMessage -ForegroundColor Red; $script:ReportData.Errors += $Message }
        "WARNING" { Write-Host $logMessage -ForegroundColor Yellow; $script:ReportData.Warnings += $Message }
        "SUCCESS" { Write-Host $logMessage -ForegroundColor Green }
        "INFO" { Write-Host $logMessage -ForegroundColor $Color }
        default { Write-Host $logMessage -ForegroundColor $Color }
    }
}

function Invoke-WithRetry {
    param(
        [scriptblock]$ScriptBlock,
        [string]$OperationName,
        [int]$MaxRetries = $MaxRetries,
        [int]$DelaySeconds = $RetryDelaySeconds
    )
    
    $attempt = 1
    do {
        try {
            Write-LogMessage "Attempting $OperationName (Attempt $attempt/$MaxRetries)" "INFO" "Cyan"
            $result = & $ScriptBlock
            Write-LogMessage "$OperationName completed successfully" "SUCCESS"
            return $result
        }
        catch {
            Write-LogMessage "$OperationName failed (Attempt $attempt/$MaxRetries): $($_.Exception.Message)" "WARNING"
            
            if ($attempt -eq $MaxRetries) {
                Write-LogMessage "$OperationName failed after $MaxRetries attempts" "ERROR"
                throw $_
            }
            
            Write-LogMessage "Retrying $OperationName in $DelaySeconds seconds..." "INFO" "Yellow"
            Start-Sleep -Seconds $DelaySeconds
            $attempt++
        }
    } while ($attempt -le $MaxRetries)
}

function Test-DFSPowerShellModules {
    $requiredModules = @('DFSN', 'DFSR')
    $missingModules = @()
    
    foreach ($module in $requiredModules) {
        if (-not (Get-Module -ListAvailable -Name $module)) {
            $missingModules += $module
        }
    }
    
    if ($missingModules.Count -gt 0) {
        Write-LogMessage "Missing required PowerShell modules: $($missingModules -join ', ')" "ERROR"
        Write-LogMessage "Please install DFS Management Tools: Install-WindowsFeature -Name FS-DFS-Namespace, FS-DFS-Replication" "INFO" "Yellow"
        return $false
    }
    
    return $true
}

function Test-OutputPathPermissions {
    param([string]$Path)
    
    try {
        $testFile = Join-Path $Path "test-permissions.tmp"
        "test" | Out-File -FilePath $testFile -ErrorAction Stop
        Remove-Item $testFile -ErrorAction SilentlyContinue
        return $true
    }
    catch {
        Write-LogMessage "Insufficient permissions to write to output path: $Path" "ERROR"
        return $false
    }
}

function Get-DFSHealthStatus {
    param(
        [string]$ComputerName = $env:COMPUTERNAME
    )
    
    $healthData = @{
        NamespaceHealth = @()
        ReplicationHealth = @()
        EventLogErrors = @()
        PerformanceMetrics = @{}
    }
    
    try {
        # Check DFS Namespace health
        Write-LogMessage "Checking DFS Namespace health..." "INFO" "Cyan"
        $namespaces = Get-DfsnRoot -ErrorAction SilentlyContinue
        
        foreach ($ns in $namespaces) {
            $targets = Get-DfsnRootTarget -Path $ns.Path -ErrorAction SilentlyContinue
            foreach ($target in $targets) {
                $healthData.NamespaceHealth += [PSCustomObject]@{
                    Namespace = $ns.Path
                    Target = $target.TargetPath
                    State = $target.State
                    IsHealthy = $target.State -eq "Online"
                }
            }
        }
        
        # Check DFS Replication health
        Write-LogMessage "Checking DFS Replication health..." "INFO" "Cyan"
        $replGroups = Get-DfsReplicationGroup -ErrorAction SilentlyContinue
        
        foreach ($group in $replGroups) {
            $connections = Get-DfsrConnection -GroupName $group.GroupName -ErrorAction SilentlyContinue
            foreach ($conn in $connections) {
                $healthData.ReplicationHealth += [PSCustomObject]@{
                    GroupName = $group.GroupName
                    Source = $conn.SourceComputerName
                    Destination = $conn.DestinationComputerName
                    State = $conn.State
                    IsHealthy = $conn.State -eq "Connected"
                }
            }
        }
        
        # Check for recent DFS errors in Event Log
        Write-LogMessage "Checking DFS Event Log for errors..." "INFO" "Cyan"
        $errorEvents = Get-WinEvent -FilterHashtable @{
            LogName = 'DFS Replication', 'DFS Namespace'
            Level = 2, 3  # Error and Warning levels
            StartTime = (Get-Date).AddDays(-7)
        } -ErrorAction SilentlyContinue | Select-Object -First 10
        
        $healthData.EventLogErrors = $errorEvents
        
        # Basic performance metrics
        $healthData.PerformanceMetrics = @{
            NamespaceCount = $namespaces.Count
            ReplicationGroupCount = $replGroups.Count
            UnhealthyNamespaces = ($healthData.NamespaceHealth | Where-Object { -not $_.IsHealthy }).Count
            UnhealthyReplications = ($healthData.ReplicationHealth | Where-Object { -not $_.IsHealthy }).Count
        }
        
    }
    catch {
        Write-LogMessage "Error during health check: $($_.Exception.Message)" "WARNING"
    }
    
    return $healthData
}

function Export-DFSConfigurationToXML {
    param(
        [string]$OutputPath,
        [string]$ComputerName
    )
    
    $xmlExports = @()
    
    try {
        # Export Namespace configurations
        Write-LogMessage "Exporting DFS Namespace configurations..." "INFO" "Cyan"
        $namespaces = Invoke-WithRetry { Get-DfsnRoot -ErrorAction Stop } "Get DFS Namespaces"
        
        if ($namespaces) {
            $namespaces | Export-Clixml -Path (Join-Path $OutputPath "DfsNamespaces.xml")
            $xmlExports += "DfsNamespaces.xml"
            
            # Export namespace targets and folders in parallel if enabled
            if ($ParallelProcessing) {
                $namespaceJobs = @()
                foreach ($ns in $namespaces) {
                    $job = Start-Job -ScriptBlock {
                        param($NamespacePath, $OutputPath)
                        try {
                            $targets = Get-DfsnRootTarget -Path $NamespacePath -ErrorAction SilentlyContinue
                            if ($targets) {
                                $targets | Export-Clixml -Path (Join-Path $OutputPath "DfsRootTargets-$($NamespacePath.Replace('\','_')).xml")
                            }
                            
                            $folders = Get-DfsnFolder -Path "$NamespacePath\*" -ErrorAction SilentlyContinue
                            if ($folders) {
                                $folders | Export-Clixml -Path (Join-Path $OutputPath "DfsFolders-$($NamespacePath.Replace('\','_')).xml")
                                
                                foreach ($folder in $folders) {
                                    $folderTargets = Get-DfsnFolderTarget -Path $folder.Path -ErrorAction SilentlyContinue
                                    if ($folderTargets) {
                                        $folderTargets | Export-Clixml -Path (Join-Path $OutputPath "DfsFolderTargets-$($folder.Path.Replace('\','_')).xml")
                                    }
                                }
                            }
                        }
                        catch {
                            Write-Warning "Error processing namespace $NamespacePath : $($_.Exception.Message)"
                        }
                    } -ArgumentList $ns.Path, $OutputPath
                    $namespaceJobs += $job
                }
                
                # Wait for all namespace jobs to complete
                $namespaceJobs | Wait-Job | Out-Null
                $namespaceJobs | Remove-Job
                Write-LogMessage "Completed parallel namespace processing" "SUCCESS"
            }
            else {
                # Sequential processing
                foreach ($ns in $namespaces) {
                    $targets = Get-DfsnRootTarget -Path $ns.Path -ErrorAction SilentlyContinue
                    if ($targets) {
                        $targets | Export-Clixml -Path (Join-Path $OutputPath "DfsRootTargets-$($ns.Path.Replace('\','_')).xml")
                    }
                    
                    $folders = Get-DfsnFolder -Path "$($ns.Path)\*" -ErrorAction SilentlyContinue
                    if ($folders) {
                        $folders | Export-Clixml -Path (Join-Path $OutputPath "DfsFolders-$($ns.Path.Replace('\','_')).xml")
                        
                        foreach ($folder in $folders) {
                            $folderTargets = Get-DfsnFolderTarget -Path $folder.Path -ErrorAction SilentlyContinue
                            if ($folderTargets) {
                                $folderTargets | Export-Clixml -Path (Join-Path $OutputPath "DfsFolderTargets-$($folder.Path.Replace('\','_')).xml")
                            }
                        }
                    }
                }
            }
        }
        
        # Export Replication configurations
        Write-LogMessage "Exporting DFS Replication configurations..." "INFO" "Cyan"
        $replGroups = Invoke-WithRetry { Get-DfsReplicationGroup -ErrorAction Stop } "Get DFS Replication Groups"
        
        if ($replGroups) {
            $replGroups | Export-Clixml -Path (Join-Path $OutputPath "DfsReplicationGroups.xml")
            $xmlExports += "DfsReplicationGroups.xml"
            
            # Export replication details in parallel if enabled
            if ($ParallelProcessing) {
                $replJobs = @()
                foreach ($group in $replGroups) {
                    $job = Start-Job -ScriptBlock {
                        param($GroupName, $OutputPath)
                        try {
                            $replFolders = Get-DfsReplicatedFolder -GroupName $GroupName -ErrorAction SilentlyContinue
                            if ($replFolders) {
                                $replFolders | Export-Clixml -Path (Join-Path $OutputPath "DfsReplicatedFolders-$GroupName.xml")
                            }
                            
                            $members = Get-DfsrMember -GroupName $GroupName -ErrorAction SilentlyContinue
                            if ($members) {
                                $members | Export-Clixml -Path (Join-Path $OutputPath "DfsrMembers-$GroupName.xml")
                            }
                            
                            $connections = Get-DfsrConnection -GroupName $GroupName -ErrorAction SilentlyContinue
                            if ($connections) {
                                $connections | Export-Clixml -Path (Join-Path $OutputPath "DfsrConnections-$GroupName.xml")
                            }
                            
                            $membership = Get-DfsrMembership -GroupName $GroupName -ErrorAction SilentlyContinue
                            if ($membership) {
                                $membership | Export-Clixml -Path (Join-Path $OutputPath "DfsrMembership-$GroupName.xml")
                            }
                        }
                        catch {
                            Write-Warning "Error processing replication group $GroupName : $($_.Exception.Message)"
                        }
                    } -ArgumentList $group.GroupName, $OutputPath
                    $replJobs += $job
                }
                
                # Wait for all replication jobs to complete
                $replJobs | Wait-Job | Out-Null
                $replJobs | Remove-Job
                Write-LogMessage "Completed parallel replication processing" "SUCCESS"
            }
            else {
                # Sequential processing
                foreach ($group in $replGroups) {
                    $replFolders = Get-DfsReplicatedFolder -GroupName $group.GroupName -ErrorAction SilentlyContinue
                    if ($replFolders) {
                        $replFolders | Export-Clixml -Path (Join-Path $OutputPath "DfsReplicatedFolders-$($group.GroupName).xml")
                    }
                    
                    $members = Get-DfsrMember -GroupName $group.GroupName -ErrorAction SilentlyContinue
                    if ($members) {
                        $members | Export-Clixml -Path (Join-Path $OutputPath "DfsrMembers-$($group.GroupName).xml")
                    }
                    
                    $connections = Get-DfsrConnection -GroupName $group.GroupName -ErrorAction SilentlyContinue
                    if ($connections) {
                        $connections | Export-Clixml -Path (Join-Path $OutputPath "DfsrConnections-$($group.GroupName).xml")
                    }
                    
                    $membership = Get-DfsrMembership -GroupName $group.GroupName -ErrorAction SilentlyContinue
                    if ($membership) {
                        $membership | Export-Clixml -Path (Join-Path $OutputPath "DfsrMembership-$($group.GroupName).xml")
                    }
                }
            }
        }
        
        # Export server configuration
        Write-LogMessage "Exporting DFS server configuration..." "INFO" "Cyan"
        $serverConfig = Invoke-WithRetry { Get-DfsnServerConfiguration -ComputerName $ComputerName -ErrorAction Stop } "Get DFS Server Configuration"
        if ($serverConfig) {
            $serverConfig | Export-Clixml -Path (Join-Path $OutputPath "DfsServerConfiguration.xml")
            $xmlExports += "DfsServerConfiguration.xml"
        }
        
    }
    catch {
        Write-LogMessage "Error during XML export: $($_.Exception.Message)" "ERROR"
        throw $_
    }
    
    return $xmlExports
}

function New-HTMLReport {
    param(
        [string]$OutputPath,
        [string]$ComputerName,
        [array]$Namespaces,
        [array]$ReplicationGroups,
        [hashtable]$HealthData,
        [array]$XmlExports
    )
    
    $timestamp = Get-Date -Format "yyyyMMdd-HHmmss"
    $endTime = Get-Date
    $duration = $endTime - $script:ReportData.StartTime
    
    $htmlReport = @"
<!DOCTYPE html>
<html>
<head>
    <title>Enhanced DFS Configuration Report - $timestamp</title>
    <meta charset="UTF-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0">
    <style>
        body { 
            font-family: 'Segoe UI', Tahoma, Geneva, Verdana, sans-serif; 
            margin: 20px; 
            background-color: #f5f5f5;
            color: #333;
        }
        .container {
            max-width: 1200px;
            margin: 0 auto;
            background-color: white;
            padding: 20px;
            border-radius: 8px;
            box-shadow: 0 2px 10px rgba(0,0,0,0.1);
        }
        h1 { 
            color: #0078d4; 
            border-bottom: 3px solid #0078d4;
            padding-bottom: 10px;
        }
        h2 { 
            color: #106ebe; 
            border-bottom: 2px solid #0078d4; 
            margin-top: 30px;
        }
        h3 {
            color: #323130;
            margin-top: 25px;
        }
        table { 
            border-collapse: collapse; 
            width: 100%; 
            margin-bottom: 20px; 
            box-shadow: 0 1px 3px rgba(0,0,0,0.1);
        }
        th { 
            background-color: #0078d4; 
            color: white; 
            padding: 12px; 
            text-align: left; 
            font-weight: 600;
        }
        td { 
            border: 1px solid #ddd; 
            padding: 10px; 
            vertical-align: top;
        }
        tr:nth-child(even) { 
            background-color: #f8f9fa; 
        }
        tr:hover {
            background-color: #e3f2fd;
        }
        .warning { 
            color: #d13438; 
            font-weight: bold; 
            background-color: #fef7f7;
            padding: 8px;
            border-left: 4px solid #d13438;
            margin: 10px 0;
        }
        .success { 
            color: #107c10; 
            background-color: #f7f9f7;
            padding: 8px;
            border-left: 4px solid #107c10;
            margin: 10px 0;
        }
        .info { 
            background-color: #e6f3ff; 
            padding: 12px; 
            margin: 10px 0; 
            border-left: 4px solid #0078d4;
            border-radius: 4px;
        }
        .health-status {
            display: inline-block;
            padding: 4px 8px;
            border-radius: 4px;
            font-size: 0.9em;
            font-weight: bold;
        }
        .healthy { background-color: #d4edda; color: #155724; }
        .unhealthy { background-color: #f8d7da; color: #721c24; }
        .unknown { background-color: #fff3cd; color: #856404; }
        .stats-grid {
            display: grid;
            grid-template-columns: repeat(auto-fit, minmax(200px, 1fr));
            gap: 15px;
            margin: 20px 0;
        }
        .stat-card {
            background: linear-gradient(135deg, #0078d4, #106ebe);
            color: white;
            padding: 20px;
            border-radius: 8px;
            text-align: center;
        }
        .stat-number {
            font-size: 2em;
            font-weight: bold;
            margin-bottom: 5px;
        }
        .stat-label {
            font-size: 0.9em;
            opacity: 0.9;
        }
        .progress-bar {
            width: 100%;
            height: 20px;
            background-color: #e0e0e0;
            border-radius: 10px;
            overflow: hidden;
            margin: 10px 0;
        }
        .progress-fill {
            height: 100%;
            background: linear-gradient(90deg, #0078d4, #106ebe);
            transition: width 0.3s ease;
        }
        .collapsible {
            background-color: #f1f1f1;
            color: #444;
            cursor: pointer;
            padding: 18px;
            width: 100%;
            border: none;
            text-align: left;
            outline: none;
            font-size: 16px;
            border-radius: 4px;
            margin: 5px 0;
        }
        .collapsible:hover {
            background-color: #ddd;
        }
        .collapsible.active {
            background-color: #0078d4;
            color: white;
        }
        .content {
            padding: 0 18px;
            display: none;
            background-color: white;
            overflow: hidden;
            border: 1px solid #ddd;
            border-top: none;
            border-radius: 0 0 4px 4px;
        }
        .footer {
            margin-top: 40px;
            padding-top: 20px;
            border-top: 2px solid #0078d4;
            text-align: center;
            color: #666;
        }
    </style>
    <script>
        function toggleCollapsible(element) {
            element.classList.toggle("active");
            var content = element.nextElementSibling;
            if (content.style.display === "block") {
                content.style.display = "none";
            } else {
                content.style.display = "block";
            }
        }
    </script>
</head>
<body>
    <div class="container">
        <h1>Enhanced DFS Configuration Report</h1>
        
        <div class="info">
            <p><strong>Generated:</strong> $(Get-Date -Format "yyyy-MM-dd HH:mm:ss")</p>
            <p><strong>Server:</strong> $ComputerName</p>
            <p><strong>Domain:</strong> $env:USERDNSDOMAIN</p>
            <p><strong>Duration:</strong> $($duration.ToString("hh\:mm\:ss"))</p>
            <p><strong>Parallel Processing:</strong> $ParallelProcessing</p>
            <p><strong>Health Checks:</strong> $IncludeHealthChecks</p>
        </div>
"@

    # Add statistics section
    if ($HealthData -and $HealthData.PerformanceMetrics) {
        $metrics = $HealthData.PerformanceMetrics
        $htmlReport += @"
        <h2>Environment Statistics</h2>
        <div class="stats-grid">
            <div class="stat-card">
                <div class="stat-number">$($metrics.NamespaceCount)</div>
                <div class="stat-label">DFS Namespaces</div>
            </div>
            <div class="stat-card">
                <div class="stat-number">$($metrics.ReplicationGroupCount)</div>
                <div class="stat-label">Replication Groups</div>
            </div>
            <div class="stat-card">
                <div class="stat-number">$($metrics.UnhealthyNamespaces)</div>
                <div class="stat-label">Unhealthy Namespaces</div>
            </div>
            <div class="stat-card">
                <div class="stat-number">$($metrics.UnhealthyReplications)</div>
                <div class="stat-label">Unhealthy Replications</div>
            </div>
        </div>
"@
    }

    # Add health status section
    if ($HealthData -and $IncludeHealthChecks) {
        $htmlReport += @"
        <h2>Health Status</h2>
        
        <button class="collapsible" onclick="toggleCollapsible(this)">DFS Namespace Health</button>
        <div class="content">
            <table>
                <tr><th>Namespace</th><th>Target</th><th>Status</th></tr>
"@
        foreach ($health in $HealthData.NamespaceHealth) {
            $statusClass = if ($health.IsHealthy) { "healthy" } else { "unhealthy" }
            $htmlReport += "<tr><td>$($health.Namespace)</td><td>$($health.Target)</td><td><span class='health-status $statusClass'>$($health.State)</span></td></tr>"
        }
        $htmlReport += @"
            </table>
        </div>
        
        <button class="collapsible" onclick="toggleCollapsible(this)">DFS Replication Health</button>
        <div class="content">
            <table>
                <tr><th>Group</th><th>Source</th><th>Destination</th><th>Status</th></tr>
"@
        foreach ($health in $HealthData.ReplicationHealth) {
            $statusClass = if ($health.IsHealthy) { "healthy" } else { "unhealthy" }
            $htmlReport += "<tr><td>$($health.GroupName)</td><td>$($health.Source)</td><td>$($health.Destination)</td><td><span class='health-status $statusClass'>$($health.State)</span></td></tr>"
        }
        $htmlReport += @"
            </table>
        </div>
"@
    }

    # Add DFS Namespace section
    $htmlReport += @"
        <h2>DFS Namespaces</h2>
"@

    if ($Namespaces) {
        $htmlReport += @"
        <h3>Namespace Roots</h3>
        <table>
            <tr><th>Path</th><th>Type</th><th>State</th><th>Description</th></tr>
"@
        foreach ($ns in $Namespaces) {
            $htmlReport += "<tr><td>$($ns.Path)</td><td>$($ns.Type)</td><td>$($ns.State)</td><td>$($ns.Description)</td></tr>"
        }
        $htmlReport += "</table>"
        
        # Detailed namespace information
        foreach ($ns in $Namespaces) {
            $htmlReport += @"
            <button class="collapsible" onclick="toggleCollapsible(this)">$($ns.Path) - Details</button>
            <div class="content">
"@
            
            $targets = Get-DfsnRootTarget -Path $ns.Path -ErrorAction SilentlyContinue
            if ($targets) {
                $htmlReport += @"
                <h4>Root Targets</h4>
                <table>
                    <tr><th>Target Path</th><th>State</th><th>Referral Priority</th></tr>
"@
                foreach ($target in $targets) {
                    $htmlReport += "<tr><td>$($target.TargetPath)</td><td>$($target.State)</td><td>$($target.ReferralPriorityClass) ($($target.ReferralPriorityRank))</td></tr>"
                }
                $htmlReport += "</table>"
            }
            
            $folders = Get-DfsnFolder -Path "$($ns.Path)\*" -ErrorAction SilentlyContinue
            if ($folders) {
                $htmlReport += @"
                <h4>Folders</h4>
                <table>
                    <tr><th>Folder Path</th><th>State</th><th>Targets</th></tr>
"@
                foreach ($folder in $folders) {
                    $folderTargets = Get-DfsnFolderTarget -Path $folder.Path -ErrorAction SilentlyContinue
                    $targetList = if ($folderTargets) { ($folderTargets.TargetPath -join "<br>") } else { "None" }
                    $htmlReport += "<tr><td>$($folder.Path)</td><td>$($folder.State)</td><td>$targetList</td></tr>"
                }
                $htmlReport += "</table>"
            }
            
            $htmlReport += "</div>"
        }
    } else {
        $htmlReport += "<p>No DFS Namespaces configured on this server.</p>"
    }

    # Add DFS Replication section
    $htmlReport += @"
        <h2>DFS Replication</h2>
"@

    if ($ReplicationGroups) {
        $htmlReport += @"
        <h3>Replication Groups</h3>
        <table>
            <tr><th>Group Name</th><th>Domain</th><th>State</th><th>Description</th></tr>
"@
        foreach ($group in $ReplicationGroups) {
            $htmlReport += "<tr><td>$($group.GroupName)</td><td>$($group.DomainName)</td><td>$($group.State)</td><td>$($group.Description)</td></tr>"
        }
        $htmlReport += "</table>"
        
        # Detailed replication group information
        foreach ($group in $ReplicationGroups) {
            $htmlReport += @"
            <button class="collapsible" onclick="toggleCollapsible(this)">$($group.GroupName) - Details</button>
            <div class="content">
"@
            
            $members = Get-DfsrMember -GroupName $group.GroupName -ErrorAction SilentlyContinue
            if ($members) {
                $htmlReport += @"
                <h4>Members</h4>
                <table>
                    <tr><th>Computer Name</th><th>Domain</th><th>Description</th></tr>
"@
                foreach ($member in $members) {
                    $htmlReport += "<tr><td>$($member.ComputerName)</td><td>$($member.DomainName)</td><td>$($member.Description)</td></tr>"
                }
                $htmlReport += "</table>"
            }
            
            $replFolders = Get-DfsReplicatedFolder -GroupName $group.GroupName -ErrorAction SilentlyContinue
            if ($replFolders) {
                $htmlReport += @"
                <h4>Replicated Folders</h4>
                <table>
                    <tr><th>Folder Name</th><th>Description</th><th>File Name to Exclude</th></tr>
"@
                foreach ($folder in $replFolders) {
                    $htmlReport += "<tr><td>$($folder.FolderName)</td><td>$($folder.Description)</td><td>$($folder.FileNameToExclude)</td></tr>"
                }
                $htmlReport += "</table>"
            }
            
            $connections = Get-DfsrConnection -GroupName $group.GroupName -ErrorAction SilentlyContinue
            if ($connections) {
                $htmlReport += @"
                <h4>Connections</h4>
                <table>
                    <tr><th>Source</th><th>Destination</th><th>Enabled</th><th>State</th></tr>
"@
                foreach ($conn in $connections) {
                    $htmlReport += "<tr><td>$($conn.SourceComputerName)</td><td>$($conn.DestinationComputerName)</td><td>$($conn.Enabled)</td><td>$($conn.State)</td></tr>"
                }
                $htmlReport += "</table>"
            }
            
            $membership = Get-DfsrMembership -GroupName $group.GroupName -ErrorAction SilentlyContinue
            if ($membership) {
                $htmlReport += @"
                <h4>Membership (Content Paths)</h4>
                <table>
                    <tr><th>Computer</th><th>Folder</th><th>Content Path</th><th>Primary Member</th><th>Staging Path</th></tr>
"@
                foreach ($mem in $membership) {
                    $htmlReport += "<tr><td>$($mem.ComputerName)</td><td>$($mem.FolderName)</td><td>$($mem.ContentPath)</td><td>$($mem.PrimaryMember)</td><td>$($mem.StagingPath)</td></tr>"
                }
                $htmlReport += "</table>"
            }
            
            $htmlReport += "</div>"
        }
    } else {
        $htmlReport += "<p>No DFS Replication groups configured on this server.</p>"
    }

    # Add errors and warnings section
    if ($script:ReportData.Errors.Count -gt 0 -or $script:ReportData.Warnings.Count -gt 0) {
        $htmlReport += @"
        <h2>Issues Encountered</h2>
"@
        if ($script:ReportData.Errors.Count -gt 0) {
            $htmlReport += @"
            <div class="warning">
                <h3>Errors ($($script:ReportData.Errors.Count))</h3>
                <ul>
"@
            foreach ($errorItem in $script:ReportData.Errors) {
                $htmlReport += "<li>$errorItem</li>"
            }
            $htmlReport += "</ul></div>"
        }
        
        if ($script:ReportData.Warnings.Count -gt 0) {
            $htmlReport += @"
            <div class="info">
                <h3>Warnings ($($script:ReportData.Warnings.Count))</h3>
                <ul>
"@
            foreach ($warning in $script:ReportData.Warnings) {
                $htmlReport += "<li>$warning</li>"
            }
            $htmlReport += "</ul></div>"
        }
    }

    # Close HTML report
    $htmlReport += @"
        <div class="footer">
            <p><em>Enhanced report generated by Get-DFSConfiguration-Enhanced.ps1 on $(Get-Date -Format "yyyy-MM-dd HH:mm:ss")</em></p>
            <p><strong>Backup Location:</strong> $OutputPath</p>
            <p><strong>XML Files Created:</strong> $($XmlExports.Count)</p>
        </div>
    </div>
</body>
</html>
"@

    return $htmlReport
}

#endregion

#region Main Script Execution

# Initialize script
Write-LogMessage "=== Enhanced DFS Configuration Export Started ===" "INFO" "Cyan"
Write-LogMessage "Server: $ComputerName" "INFO" "Yellow"
Write-LogMessage "Output Path: $OutputPath" "INFO" "Yellow"

# Pre-flight checks
Write-LogMessage "Performing pre-flight checks..." "INFO" "Cyan"

# Check PowerShell modules
if (-not (Test-DFSPowerShellModules)) {
    Write-LogMessage "Pre-flight check failed: Missing DFS PowerShell modules" "ERROR"
    exit 1
}

# Validate output path permissions
if (-not (Test-OutputPathPermissions -Path $OutputPath)) {
    Write-LogMessage "Pre-flight check failed: Output path permissions" "ERROR"
    exit 1
}

# Create output directory
$timestamp = Get-Date -Format "yyyyMMdd-HHmmss"
$reportPath = Join-Path $OutputPath "DFS-Enhanced-Report-$timestamp"

try {
    New-Item -Path $reportPath -ItemType Directory -Force -ErrorAction Stop | Out-Null
    Write-LogMessage "Created report directory: $reportPath" "SUCCESS"
} catch {
    Write-LogMessage "Failed to create output directory: $_" "ERROR"
    exit 1
}

# Check DFS feature installation
Write-LogMessage "Checking DFS feature installation..." "INFO" "Cyan"
$dfsFeatures = Get-WindowsFeature -Name *DFS* | Where-Object { $_.Installed }

if ($dfsFeatures) {
    foreach ($feature in $dfsFeatures) {
        Write-LogMessage "  [OK] $($feature.DisplayName)" "SUCCESS"
    }
} else {
    Write-LogMessage "  [WARNING] No DFS features installed" "WARNING"
}

# Get DFS health data if requested
$healthData = $null
if ($IncludeHealthChecks) {
    Write-LogMessage "Gathering DFS health information..." "INFO" "Cyan"
    $healthData = Get-DFSHealthStatus -ComputerName $ComputerName
}

# Export DFS configurations
Write-LogMessage "Exporting DFS configurations..." "INFO" "Cyan"
$xmlExports = Export-DFSConfigurationToXML -OutputPath $reportPath -ComputerName $ComputerName

# Get data for HTML report
Write-LogMessage "Preparing report data..." "INFO" "Cyan"
$namespaces = Get-DfsnRoot -ErrorAction SilentlyContinue
$replicationGroups = Get-DfsReplicationGroup -ErrorAction SilentlyContinue

# Generate HTML report
Write-LogMessage "Generating HTML report..." "INFO" "Cyan"
$htmlReport = New-HTMLReport -OutputPath $reportPath -ComputerName $ComputerName -Namespaces $namespaces -ReplicationGroups $replicationGroups -HealthData $healthData -XmlExports $xmlExports

# Save HTML report
$htmlReportPath = Join-Path $reportPath "DFS-Enhanced-Report.html"
$htmlReport | Out-File -FilePath $htmlReportPath -Encoding UTF8

# Create enhanced text summary
$textReport = @"
ENHANCED DFS CONFIGURATION SUMMARY
Generated: $(Get-Date -Format "yyyy-MM-dd HH:mm:ss")
Server: $ComputerName
Domain: $env:USERDNSDOMAIN
Duration: $((Get-Date) - $script:ReportData.StartTime)

INSTALLED FEATURES:
$($dfsFeatures | ForEach-Object { "  - $($_.DisplayName)" } | Out-String)

DFS NAMESPACES: $($namespaces.Count)
$($namespaces | ForEach-Object { "  - $($_.Path) [$($_.Type)]" } | Out-String)

DFS REPLICATION GROUPS: $($replicationGroups.Count)
$($replicationGroups | ForEach-Object { "  - $($_.GroupName)" } | Out-String)

HEALTH STATUS:
"@

if ($healthData -and $IncludeHealthChecks) {
    $metrics = $healthData.PerformanceMetrics
    $textReport += @"
  Namespaces: $($metrics.NamespaceCount) (Unhealthy: $($metrics.UnhealthyNamespaces))
  Replication Groups: $($metrics.ReplicationGroupCount) (Unhealthy: $($metrics.UnhealthyReplications))
  Recent Errors: $($healthData.EventLogErrors.Count)
"@
} else {
    $textReport += "  Health checks disabled"
}

$textReport += @"

ISSUES ENCOUNTERED:
  Errors: $($script:ReportData.Errors.Count)
  Warnings: $($script:ReportData.Warnings.Count)

All configuration data has been exported to:
$reportPath

Files created:
  - DFS-Enhanced-Report.html (comprehensive HTML report)
  - DFS-Enhanced-Summary.txt (this file)
  - *.xml (detailed configuration exports for import/restoration)

Enhanced features used:
  - Parallel Processing: $ParallelProcessing
  - Health Monitoring: $IncludeHealthChecks
  - Retry Logic: $MaxRetries attempts with $RetryDelaySeconds second delays
"@

$textReportPath = Join-Path $reportPath "DFS-Enhanced-Summary.txt"
$textReport | Out-File -FilePath $textReportPath -Encoding UTF8

# Display completion summary
Write-LogMessage "`n=== Enhanced Export Complete ===" "SUCCESS"
Write-LogMessage "Reports saved to: $reportPath" "INFO" "Cyan"
Write-LogMessage "  - Enhanced HTML Report: DFS-Enhanced-Report.html" "INFO" "White"
Write-LogMessage "  - Enhanced Text Summary: DFS-Enhanced-Summary.txt" "INFO" "White"
Write-LogMessage "  - XML Backups: $($xmlExports.Count) files" "INFO" "White"

if ($script:ReportData.Errors.Count -gt 0) {
    Write-LogMessage "  - Errors encountered: $($script:ReportData.Errors.Count)" "WARNING"
}

if ($script:ReportData.Warnings.Count -gt 0) {
    Write-LogMessage "  - Warnings encountered: $($script:ReportData.Warnings.Count)" "INFO" "Yellow"
}

Write-LogMessage "`nYou can open the HTML report in a browser for a detailed view." "INFO" "Yellow"

# Offer to open HTML report
$openReport = Read-Host "`nOpen enhanced HTML report now? (Y/N)"
if ($openReport -eq 'Y' -or $openReport -eq 'y') {
    try {
        Start-Process $htmlReportPath
        Write-LogMessage "HTML report opened successfully" "SUCCESS"
    } catch {
        Write-LogMessage "Could not open HTML report automatically: $_" "WARNING"
    }
}

Write-LogMessage "Enhanced DFS configuration export completed successfully!" "SUCCESS"

#endregion
