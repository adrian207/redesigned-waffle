#Requires -Version 5.1
#Requires -Modules ActiveDirectory
#Requires -RunAsAdministrator

<#
.SYNOPSIS
    Active Directory Replication Diagnosis, Repair, and Verification Tool
    
.DESCRIPTION
    Performs deep diagnosis of AD replication issues, attempts automatic repairs,
    and verifies the success of repair operations
    
.PARAMETER DomainName
    Domain name to check (defaults to Pokemon.internal)
    
.PARAMETER TargetDCs
    Specific domain controllers to focus on (comma-separated)
    
.PARAMETER AutoRepair
    Automatically attempt repairs without prompting
    
.PARAMETER OutputPath
    Path to save detailed reports
    
.EXAMPLE
    .\AD-ReplicationRepair.ps1 -DomainName "Pokemon.internal" -TargetDCs "SeaDC02,LonDC01" -AutoRepair
#>

[CmdletBinding()]
param(
    [string]$DomainName = "Pokemon.internal",
    [string[]]$TargetDCs = @(),
    [switch]$AutoRepair,
    [string]$OutputPath = ""
)

# Global variables
$Script:RepairLog = @()
$Script:DiagnosticResults = @{}
$Script:RepairResults = @{}

function Write-RepairLog {
    param(
        [string]$Message,
        [ValidateSet("INFO", "WARN", "ERROR", "SUCCESS")]$Level = "INFO"
    )
    
    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    $logMessage = "[$timestamp] [$Level] $Message"
    
    $color = switch ($Level) {
        "ERROR" { "Red" }
        "WARN" { "Yellow" }
        "SUCCESS" { "Green" }
        default { "White" }
    }
    
    Write-Host $logMessage -ForegroundColor $color
    $Script:RepairLog += $logMessage
}

function Get-ReplicationTopology {
    param([string]$DomainName)
    
    Write-RepairLog "Analyzing replication topology..." -Level "INFO"
    
    $topology = @{
        DomainControllers = @()
        ReplicationLinks = @()
        Sites = @()
        Subnets = @()
    }
    
    try {
        # Get all domain controllers
        $dcs = Get-ADDomainController -Filter * -Server $DomainName
        $topology.DomainControllers = $dcs | ForEach-Object {
            @{
                Name = $_.Name
                HostName = $_.HostName
                Site = $_.Site
                OperatingSystem = $_.OperatingSystem
                IsGlobalCatalog = $_.IsGlobalCatalog
                IsReadOnly = $_.IsReadOnly
            }
        }
        
        # Get replication sites
        $sites = Get-ADReplicationSite -Filter * -Server $DomainName
        $topology.Sites = $sites | ForEach-Object {
            @{
                Name = $_.Name
                Description = $_.Description
                Location = $_.Location
            }
        }
        
        # Get site links
        $siteLinks = Get-ADReplicationSiteLink -Filter * -Server $DomainName
        $topology.ReplicationLinks = $siteLinks | ForEach-Object {
            @{
                Name = $_.Name
                Cost = $_.Cost
                ReplicationFrequencyInMinutes = $_.ReplicationFrequencyInMinutes
                SitesIncluded = $_.SitesIncluded
            }
        }
        
        # Get subnets
        $subnets = Get-ADReplicationSubnet -Filter * -Server $DomainName
        $topology.Subnets = $subnets | ForEach-Object {
            @{
                Name = $_.Name
                Site = $_.Site
                Location = $_.Location
            }
        }
        
        Write-RepairLog "Found $($topology.DomainControllers.Count) DCs in $($topology.Sites.Count) sites" -Level "INFO"
        
    } catch {
        Write-RepairLog "Failed to analyze replication topology: $($_.Exception.Message)" -Level "ERROR"
    }
    
    return $topology
}

function Get-DetailedReplicationStatus {
    param([string[]]$DomainControllers)
    
    Write-RepairLog "Performing detailed replication analysis..." -Level "INFO"
    
    $replicationStatus = @{}
    
    foreach ($dc in $DomainControllers) {
        Write-RepairLog "Analyzing replication for $dc" -Level "INFO"
        
        $dcStatus = @{
            InboundReplication = @()
            OutboundReplication = @()
            ReplicationFailures = @()
            LastSyncTimes = @{}
            ReplicationQueues = @()
            USNInfo = @{}
        }
        
        try {
            # Get inbound replication partner metadata
            $inboundPartners = Get-ADReplicationPartnerMetadata -Target $dc -ErrorAction Stop
            foreach ($partner in $inboundPartners) {
                $partnerInfo = @{
                    Partner = $partner.Partner
                    Partition = $partner.Partition
                    LastReplicationAttempt = $partner.LastReplicationAttempt
                    LastReplicationSuccess = $partner.LastReplicationSuccess
                    LastReplicationResult = $partner.LastReplicationResult
                    LastChangeUsn = $partner.LastChangeUsn
                    UsnFilter = $partner.UsnFilter
                    ConsecutiveReplicationFailures = $partner.ConsecutiveReplicationFailures
                    LastReplicationResultText = Get-ReplicationErrorText -ErrorCode $partner.LastReplicationResult
                    TimeSinceLastSuccess = if ($partner.LastReplicationSuccess) { 
                        (Get-Date) - $partner.LastReplicationSuccess 
                    } else { 
                        $null 
                    }
                }
                $dcStatus.InboundReplication += $partnerInfo
            }
            
            # Get replication failures
            $failures = Get-ADReplicationFailure -Target $dc -ErrorAction SilentlyContinue
            if ($failures) {
                $dcStatus.ReplicationFailures = $failures | ForEach-Object {
                    @{
                        Server = $_.Server
                        Partner = $_.Partner
                        FailureType = $_.FailureType
                        FailureCount = $_.FailureCount
                        FirstFailureTime = $_.FirstFailureTime
                        LastError = $_.LastError
                        LastErrorText = Get-ReplicationErrorText -ErrorCode $_.LastError
                    }
                }
            }
            
            # Get USN information using repadmin
            try {
                $repadminOutput = & repadmin /showrepl $dc /csv | ConvertFrom-Csv
                if ($repadminOutput) {
                    $dcStatus.USNInfo = @{
                        HighestCommittedUSN = ($repadminOutput | Measure-Object "USN" -Maximum).Maximum
                        ReplicationPartners = $repadminOutput.Count
                    }
                }
            } catch {
                Write-RepairLog "Could not retrieve USN information for $dc using repadmin" -Level "WARN"
            }
            
        } catch {
            Write-RepairLog "Failed to get detailed replication status for $dc : $($_.Exception.Message)" -Level "ERROR"
        }
        
        $replicationStatus[$dc] = $dcStatus
    }
    
    return $replicationStatus
}

function Get-ReplicationErrorText {
    param([int]$ErrorCode)
    
    $errorMappings = @{
        0 = "Success"
        5 = "Access Denied"
        8 = "Not enough memory"
        58 = "The specified server cannot perform the requested operation"
        1722 = "RPC server unavailable"
        1753 = "There are no more endpoints available from the endpoint mapper"
        1908 = "Could not find the domain controller for this domain"
        1909 = "Could not find the domain controller for this domain"
        2146893022 = "Target principal name is incorrect"
        -2146893022 = "Target principal name is incorrect"
        8439 = "The distinguished name specified for this replication operation is invalid"
        8453 = "Replication access was denied"
        8457 = "The source and destination of a cross-domain move are not in agreement"
        8464 = "The replication operation could not be completed due to a schema incompatibility"
        8465 = "The replication operation could not be completed due to a previous schema incompatibility"
        8524 = "The DSA operation is unable to proceed because of a DNS lookup failure"
        8606 = "Insufficient attributes were given to create an object"
        8614 = "The specified username is invalid"
    }
    
    if ($errorMappings.ContainsKey($ErrorCode)) {
        return $errorMappings[$ErrorCode]
    } else {
        return "Unknown error (code: $ErrorCode)"
    }
}

function Test-ReplicationConnectivity {
    param([string[]]$DomainControllers)
    
    Write-RepairLog "Testing inter-DC connectivity..." -Level "INFO"
    
    $connectivityResults = @{}
    
    foreach ($sourceDC in $DomainControllers) {
        $connectivityResults[$sourceDC] = @{}
        
        foreach ($targetDC in $DomainControllers) {
            if ($sourceDC -eq $targetDC) { continue }
            
            $connectivity = @{
                Ping = $false
                LDAP = $false
                Kerberos = $false
                RPC = $false
                DNS = $false
                SMB = $false
            }
            
            # Ping test
            try {
                $connectivity.Ping = Test-Connection -ComputerName $targetDC -Count 1 -Quiet -ErrorAction Stop
            } catch { $connectivity.Ping = $false }
            
            # Port tests
            $ports = @{
                LDAP = 389
                Kerberos = 88
                RPC = 135
                DNS = 53
                SMB = 445
            }
            
            foreach ($portTest in $ports.GetEnumerator()) {
                try {
                    $tcpClient = New-Object System.Net.Sockets.TcpClient
                    $result = $tcpClient.BeginConnect($targetDC, $portTest.Value, $null, $null)
                    $success = $result.AsyncWaitHandle.WaitOne(3000, $false)
                    if ($success) {
                        $tcpClient.EndConnect($result)
                        $connectivity[$portTest.Key] = $true
                    }
                    $tcpClient.Close()
                } catch {
                    $connectivity[$portTest.Key] = $false
                }
            }
            
            $connectivityResults[$sourceDC][$targetDC] = $connectivity
        }
    }
    
    return $connectivityResults
}

function Invoke-ReplicationRepair {
    param([string[]]$DomainControllers, [hashtable]$ReplicationStatus)
    
    Write-RepairLog "Starting replication repair operations..." -Level "INFO"
    
    $repairResults = @{}
    
    foreach ($dc in $DomainControllers) {
        Write-RepairLog "Attempting repairs for $dc" -Level "INFO"
        
        $dcRepairResults = @{
            RepairActions = @()
            Success = $true
            Errors = @()
        }
        
        $dcStatus = $ReplicationStatus[$dc]
        
        # Check for replication failures
        if ($dcStatus.ReplicationFailures.Count -gt 0) {
            Write-RepairLog "Found $($dcStatus.ReplicationFailures.Count) replication failures on $dc" -Level "WARN"
            
            foreach ($failure in $dcStatus.ReplicationFailures) {
                $repairAction = @{
                    Type = "ReplicationFailure"
                    Partner = $failure.Partner
                    Error = $failure.LastError
                    ErrorText = $failure.LastErrorText
                    RepairAttempts = @()
                    Success = $false
                }
                
                # Repair strategies based on error type
                switch ($failure.LastError) {
                    1722 { # RPC server unavailable
                        $repairAction.RepairAttempts += Repair-RPCConnectivity -SourceDC $dc -TargetDC $failure.Partner
                    }
                    8453 { # Replication access denied
                        $repairAction.RepairAttempts += Repair-ReplicationPermissions -SourceDC $dc -TargetDC $failure.Partner
                    }
                    8524 { # DNS lookup failure
                        $repairAction.RepairAttempts += Repair-DNSResolution -SourceDC $dc -TargetDC $failure.Partner
                    }
                    default {
                        $repairAction.RepairAttempts += Repair-GenericReplication -SourceDC $dc -TargetDC $failure.Partner
                    }
                }
                
                $repairAction.Success = ($repairAction.RepairAttempts | Where-Object { $_.Success }) -ne $null
                $dcRepairResults.RepairActions += $repairAction
            }
        }
        
        # Force replication sync for all partners
        Write-RepairLog "Forcing replication sync for all partners of $dc" -Level "INFO"
        $syncResult = Invoke-ForceReplicationSync -DomainController $dc
        $dcRepairResults.RepairActions += $syncResult
        
        # Check for stale connections and clean them up
        $cleanupResult = Invoke-ReplicationCleanup -DomainController $dc
        $dcRepairResults.RepairActions += $cleanupResult
        
        $dcRepairResults.Success = ($dcRepairResults.RepairActions | Where-Object { -not $_.Success }).Count -eq 0
        $repairResults[$dc] = $dcRepairResults
    }
    
    return $repairResults
}

function Repair-RPCConnectivity {
    param([string]$SourceDC, [string]$TargetDC)
    
    $repairResult = @{
        Type = "RPC Connectivity Repair"
        Description = "Attempting to resolve RPC connectivity issues"
        Actions = @()
        Success = $false
    }
    
    try {
        # Test RPC connectivity
        Write-RepairLog "Testing RPC connectivity from $SourceDC to $TargetDC" -Level "INFO"
        
        # Use rpcping to test RPC connectivity
        $rpcPingResult = & rpcping -u -t ncacn_ip_tcp -s $TargetDC -e 135 -a connect
        if ($LASTEXITCODE -eq 0) {
            $repairResult.Actions += "RPC connectivity test passed"
            $repairResult.Success = $true
        } else {
            $repairResult.Actions += "RPC connectivity test failed - attempting netsh reset"
            
            # Reset network stack on source DC
            try {
                Invoke-Command -ComputerName $SourceDC -ScriptBlock {
                    netsh int ip reset | Out-Null
                    netsh winsock reset | Out-Null
                } -ErrorAction Stop
                $repairResult.Actions += "Network stack reset completed on $SourceDC"
            } catch {
                $repairResult.Actions += "Failed to reset network stack on $SourceDC : $($_.Exception.Message)"
            }
        }
        
    } catch {
        $repairResult.Actions += "RPC repair failed: $($_.Exception.Message)"
    }
    
    return $repairResult
}

function Repair-ReplicationPermissions {
    param([string]$SourceDC, [string]$TargetDC)
    
    $repairResult = @{
        Type = "Replication Permissions Repair"
        Description = "Checking and repairing replication permissions"
        Actions = @()
        Success = $false
    }
    
    try {
        # Check if both DCs are in Enterprise Admins and Domain Controllers group
        Write-RepairLog "Checking replication permissions between $SourceDC and $TargetDC" -Level "INFO"
        
        # Use repadmin to check permissions
        $repadminResult = & repadmin /CheckPropSec $SourceDC $TargetDC
        if ($LASTEXITCODE -eq 0) {
            $repairResult.Actions += "Replication security check passed"
            $repairResult.Success = $true
        } else {
            $repairResult.Actions += "Replication security check failed - output: $($repadminResult -join ' ')"
            
            # Attempt to fix with repadmin
            $fixResult = & repadmin /FixUpSec $SourceDC
            $repairResult.Actions += "Attempted security fix: $($fixResult -join ' ')"
        }
        
    } catch {
        $repairResult.Actions += "Permission repair failed: $($_.Exception.Message)"
    }
    
    return $repairResult
}

function Repair-DNSResolution {
    param([string]$SourceDC, [string]$TargetDC)
    
    $repairResult = @{
        Type = "DNS Resolution Repair"
        Description = "Checking and repairing DNS resolution issues"
        Actions = @()
        Success = $false
    }
    
    try {
        # Test DNS resolution
        Write-RepairLog "Testing DNS resolution for $TargetDC from $SourceDC" -Level "INFO"
        
        $dnsTest = Resolve-DnsName -Name $TargetDC -Server $SourceDC -ErrorAction SilentlyContinue
        if ($dnsTest) {
            $repairResult.Actions += "DNS resolution successful"
            $repairResult.Success = $true
        } else {
            $repairResult.Actions += "DNS resolution failed - attempting to flush DNS cache"
            
            # Flush DNS cache on source DC
            try {
                Invoke-Command -ComputerName $SourceDC -ScriptBlock {
                    ipconfig /flushdns | Out-Null
                    Clear-DnsClientCache -ErrorAction SilentlyContinue
                } -ErrorAction Stop
                $repairResult.Actions += "DNS cache flushed on $SourceDC"
                
                # Test again
                Start-Sleep -Seconds 5
                $dnsTest2 = Resolve-DnsName -Name $TargetDC -Server $SourceDC -ErrorAction SilentlyContinue
                if ($dnsTest2) {
                    $repairResult.Success = $true
                    $repairResult.Actions += "DNS resolution successful after cache flush"
                }
                
            } catch {
                $repairResult.Actions += "Failed to flush DNS cache: $($_.Exception.Message)"
            }
        }
        
    } catch {
        $repairResult.Actions += "DNS repair failed: $($_.Exception.Message)"
    }
    
    return $repairResult
}

function Repair-GenericReplication {
    param([string]$SourceDC, [string]$TargetDC)
    
    $repairResult = @{
        Type = "Generic Replication Repair"
        Description = "Attempting generic replication repair"
        Actions = @()
        Success = $false
    }
    
    try {
        # Use repadmin to force synchronization
        Write-RepairLog "Forcing replication sync from $TargetDC to $SourceDC" -Level "INFO"
        
        $repadminSync = & repadmin /syncall /A /P /e $SourceDC
        $repairResult.Actions += "Repadmin sync output: $($repadminSync -join ' ')"
        
        if ($LASTEXITCODE -eq 0) {
            $repairResult.Success = $true
        }
        
    } catch {
        $repairResult.Actions += "Generic repair failed: $($_.Exception.Message)"
    }
    
    return $repairResult
}

function Invoke-ForceReplicationSync {
    param([string]$DomainController)
    
    $syncResult = @{
        Type = "Force Replication Sync"
        Description = "Forcing replication synchronization"
        Actions = @()
        Success = $false
    }
    
    try {
        Write-RepairLog "Forcing replication synchronization on $DomainController" -Level "INFO"
        
        # Get all replication partners
        $partners = Get-ADReplicationPartnerMetadata -Target $DomainController -ErrorAction Stop
        
        foreach ($partner in $partners) {
            try {
                # Use Sync-ADObject to force sync
                Sync-ADObject -Object $partner.Partition -Source $partner.Partner -Destination $DomainController -ErrorAction Stop
                $syncResult.Actions += "Successfully synced partition $($partner.Partition) from $($partner.Partner)"
            } catch {
                $syncResult.Actions += "Failed to sync partition $($partner.Partition) from $($partner.Partner): $($_.Exception.Message)"
            }
        }
        
        # Also use repadmin for comprehensive sync
        $repadminResult = & repadmin /syncall /A /P /e $DomainController
        $syncResult.Actions += "Repadmin syncall result: $($repadminResult -join ' ')"
        
        $syncResult.Success = $true
        
    } catch {
        $syncResult.Actions += "Force sync failed: $($_.Exception.Message)"
    }
    
    return $syncResult
}

function Invoke-ReplicationCleanup {
    param([string]$DomainController)
    
    $cleanupResult = @{
        Type = "Replication Cleanup"
        Description = "Cleaning up stale replication connections"
        Actions = @()
        Success = $false
    }
    
    try {
        Write-RepairLog "Cleaning up replication metadata on $DomainController" -Level "INFO"
        
        # Clean up replication metadata
        $repadminCleanup = & repadmin /removelingeringobjects $DomainController
        $cleanupResult.Actions += "Lingering objects cleanup: $($repadminCleanup -join ' ')"
        
        # Clean up stale connection objects
        $repadminPrune = & repadmin /prune $DomainController
        $cleanupResult.Actions += "Connection pruning: $($repadminPrune -join ' ')"
        
        $cleanupResult.Success = $true
        
    } catch {
        $cleanupResult.Actions += "Cleanup failed: $($_.Exception.Message)"
    }
    
    return $cleanupResult
}

function Test-RepairSuccess {
    param([string[]]$DomainControllers, [int]$WaitMinutes = 15)
    
    Write-RepairLog "Waiting $WaitMinutes minutes for replication to settle..." -Level "INFO"
    Start-Sleep -Seconds ($WaitMinutes * 60)
    
    Write-RepairLog "Testing repair success..." -Level "INFO"
    
    $postRepairStatus = Get-DetailedReplicationStatus -DomainControllers $DomainControllers
    
    $repairSuccess = @{
        OverallSuccess = $true
        DomainControllers = @{}
        Summary = @{
            TotalDCs = $DomainControllers.Count
            HealthyDCs = 0
            ImprovedDCs = 0
            StillFailingDCs = 0
        }
    }
    
    foreach ($dc in $DomainControllers) {
        $dcResult = @{
            ReplicationFailures = $postRepairStatus[$dc].ReplicationFailures.Count
            HealthStatus = "Unknown"
            Improvements = @()
        }
        
        if ($dcResult.ReplicationFailures -eq 0) {
            $dcResult.HealthStatus = "Healthy"
            $repairSuccess.Summary.HealthyDCs++
            $dcResult.Improvements += "All replication failures resolved"
        } else {
            $dcResult.HealthStatus = "Still has issues"
            $repairSuccess.Summary.StillFailingDCs++
            $repairSuccess.OverallSuccess = $false
            
            # Check if there was improvement
            $beforeFailures = $Script:DiagnosticResults[$dc].ReplicationFailures.Count
            if ($dcResult.ReplicationFailures -lt $beforeFailures) {
                $dcResult.Improvements += "Reduced failures from $beforeFailures to $($dcResult.ReplicationFailures)"
                $repairSuccess.Summary.ImprovedDCs++
            }
        }
        
        $repairSuccess.DomainControllers[$dc] = $dcResult
    }
    
    return $repairSuccess
}

function Export-RepairReport {
    param([hashtable]$DiagnosticResults, [hashtable]$RepairResults, [hashtable]$PostRepairResults)
    
    if ([string]::IsNullOrEmpty($OutputPath)) {
        $OutputPath = ".\AD-ReplicationRepair-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
    }
    
    New-Item -Path $OutputPath -ItemType Directory -Force | Out-Null
    
    # Export comprehensive report
    $report = @{
        Timestamp = Get-Date
        DiagnosticResults = $DiagnosticResults
        RepairResults = $RepairResults
        PostRepairResults = $PostRepairResults
        RepairLog = $Script:RepairLog
    }
    
    $report | ConvertTo-Json -Depth 10 | Out-File -FilePath "$OutputPath\RepairReport.json" -Encoding UTF8
    
    # Create summary HTML report
    Generate-RepairHTMLReport -ReportData $report -OutputPath "$OutputPath\RepairSummary.html"
    
    Write-RepairLog "Repair report exported to: $OutputPath" -Level "SUCCESS"
}

function Generate-RepairHTMLReport {
    param([hashtable]$ReportData, [string]$OutputPath)
    
    $html = @"
<!DOCTYPE html>
<html>
<head>
    <title>AD Replication Repair Report</title>
    <style>
        body { font-family: Arial, sans-serif; margin: 20px; }
        .header { background-color: #2c3e50; color: white; padding: 20px; border-radius: 5px; }
        .summary { background-color: #ecf0f1; padding: 15px; border-radius: 5px; margin: 20px 0; }
        .success { color: #27ae60; font-weight: bold; }
        .error { color: #e74c3c; font-weight: bold; }
        .warning { color: #f39c12; font-weight: bold; }
        .dc-section { border: 1px solid #bdc3c7; margin: 10px 0; border-radius: 5px; }
        .dc-header { background-color: #34495e; color: white; padding: 10px; }
        .repair-action { background-color: #f8f9fa; padding: 10px; margin: 5px 0; border-left: 3px solid #007bff; }
        table { border-collapse: collapse; width: 100%; margin: 10px 0; }
        th, td { border: 1px solid #bdc3c7; padding: 8px; text-align: left; }
        th { background-color: #ecf0f1; }
    </style>
</head>
<body>
    <div class="header">
        <h1>Active Directory Replication Repair Report</h1>
        <p>Generated: $($ReportData.Timestamp)</p>
    </div>
    
    <div class="summary">
        <h2>Repair Summary</h2>
"@

    if ($ReportData.PostRepairResults.OverallSuccess) {
        $html += '<p class="success">✓ Overall repair was SUCCESSFUL</p>'
    } else {
        $html += '<p class="error">✗ Overall repair had some failures</p>'
    }

    $html += @"
        <p>Healthy DCs: <span class="success">$($ReportData.PostRepairResults.Summary.HealthyDCs)</span></p>
        <p>Improved DCs: <span class="warning">$($ReportData.PostRepairResults.Summary.ImprovedDCs)</span></p>
        <p>Still failing DCs: <span class="error">$($ReportData.PostRepairResults.Summary.StillFailingDCs)</span></p>
    </div>
"@

    # Add detailed DC information
    foreach ($dc in $ReportData.RepairResults.Keys) {
        $dcRepair = $ReportData.RepairResults[$dc]
        $statusClass = if ($dcRepair.Success) { "success" } else { "error" }
        
        $html += @"
    <div class="dc-section">
        <div class="dc-header">
            <h3>$dc - Repair Status: <span class="$statusClass">$(if($dcRepair.Success) {'SUCCESS'} else {'FAILED'})</span></h3>
        </div>
        <div style="padding: 15px;">
            <h4>Repair Actions Performed:</h4>
"@
        
        foreach ($action in $dcRepair.RepairActions) {
            $actionClass = if ($action.Success) { "success" } else { "error" }
            $html += @"
            <div class="repair-action">
                <strong>$($action.Type)</strong> - <span class="$actionClass">$(if($action.Success) {'SUCCESS'} else {'FAILED'})</span>
                <p>$($action.Description)</p>
                <ul>
"@
            foreach ($actionDetail in $action.Actions) {
                $html += "<li>$actionDetail</li>"
            }
            $html += "</ul></div>"
        }
        
        $html += "</div></div>"
    }
    
    $html += "</body></html>"
    
    $html | Out-File -FilePath $OutputPath -Encoding UTF8
}

# Main execution
Write-Host "=== AD Replication Diagnosis and Repair Tool ===" -ForegroundColor Cyan
Write-Host "Domain: $DomainName" -ForegroundColor Cyan

# Import Active Directory module
try {
    Import-Module ActiveDirectory -ErrorAction Stop
} catch {
    Write-RepairLog "Failed to import Active Directory module. Please install RSAT tools." -Level "ERROR"
    exit 1
}

# Get domain controllers to work with
if ($TargetDCs.Count -eq 0) {
    try {
        $allDCs = Get-ADDomainController -Filter * -Server $DomainName | Select-Object -ExpandProperty HostName
        $TargetDCs = $allDCs
        Write-RepairLog "No specific DCs specified. Working with all $($TargetDCs.Count) domain controllers." -Level "INFO"
    } catch {
        Write-RepairLog "Failed to retrieve domain controllers: $($_.Exception.Message)" -Level "ERROR"
        exit 1
    }
}

Write-RepairLog "Target Domain Controllers: $($TargetDCs -join ', ')" -Level "INFO"

# Phase 1: Initial Diagnosis
Write-Host "`n=== PHASE 1: INITIAL DIAGNOSIS ===" -ForegroundColor Yellow

# Get replication topology
$topology = Get-ReplicationTopology -DomainName $DomainName

# Get detailed replication status
$Script:DiagnosticResults = Get-DetailedReplicationStatus -DomainControllers $TargetDCs

# Test connectivity
$connectivityResults = Test-ReplicationConnectivity -DomainControllers $TargetDCs

# Analyze results
$issuesFound = @()
foreach ($dc in $TargetDCs) {
    $dcStatus = $Script:DiagnosticResults[$dc]
    if ($dcStatus.ReplicationFailures.Count -gt 0) {
        $issuesFound += "$dc has $($dcStatus.ReplicationFailures.Count) replication failures"
        
        foreach ($failure in $dcStatus.ReplicationFailures) {
            Write-RepairLog "ISSUE: $dc -> $($failure.Partner): Error $($failure.LastError) ($($failure.LastErrorText))" -Level "ERROR"
        }
    }
    
    # Check for stale replication
    foreach ($partner in $dcStatus.InboundReplication) {
        if ($partner.TimeSinceLastSuccess -and $partner.TimeSinceLastSuccess.TotalHours -gt 24) {
            $issuesFound += "$dc hasn't replicated with $($partner.Partner) for $([math]::Round($partner.TimeSinceLastSuccess.TotalHours, 1)) hours"
            Write-RepairLog "ISSUE: $dc -> $($partner.Partner): Last successful replication $([math]::Round($partner.TimeSinceLastSuccess.TotalHours, 1)) hours ago" -Level "WARN"
        }
    }
}

if ($issuesFound.Count -eq 0) {
    Write-RepairLog "No replication issues detected. All domain controllers appear healthy." -Level "SUCCESS"
    exit 0
}

Write-RepairLog "Found $($issuesFound.Count) replication issues total" -Level "WARN"

# Phase 2: Repair Decision
Write-Host "`n=== PHASE 2: REPAIR DECISION ===" -ForegroundColor Yellow

if (-not $AutoRepair) {
    Write-Host "Issues found that can be repaired:" -ForegroundColor Yellow
    $issuesFound | ForEach-Object { Write-Host "  - $_" -ForegroundColor Red }
    
    do {
        $response = Read-Host "`nProceed with automatic repair? (Y/N)"
    } while ($response -notmatch "^[YNyn]$")
    
    if ($response -match "^[Nn]$") {
        Write-RepairLog "Repair cancelled by user. Diagnostic results available." -Level "INFO"
        Export-RepairReport -DiagnosticResults $Script:DiagnosticResults -RepairResults @{} -PostRepairResults @{}
        exit 0
    }
}

# Phase 3: Repair Operations
Write-Host "`n=== PHASE 3: REPAIR OPERATIONS ===" -ForegroundColor Yellow

$Script:RepairResults = Invoke-ReplicationRepair -DomainControllers $TargetDCs -ReplicationStatus $Script:DiagnosticResults

# Phase 4: Verification
Write-Host "`n=== PHASE 4: VERIFICATION ===" -ForegroundColor Yellow

$postRepairResults = Test-RepairSuccess -DomainControllers $TargetDCs

# Phase 5: Reporting
Write-Host "`n=== PHASE 5: FINAL REPORT ===" -ForegroundColor Yellow

Write-Host "`n=== REPAIR SUMMARY ===" -ForegroundColor Cyan
if ($postRepairResults.OverallSuccess) {
    Write-Host "✓ Overall repair was SUCCESSFUL!" -ForegroundColor Green
} else {
    Write-Host "✗ Overall repair had some issues" -ForegroundColor Red
}

Write-Host "Domain Controllers Status:" -ForegroundColor White
Write-Host "  Healthy DCs: $($postRepairResults.Summary.HealthyDCs)" -ForegroundColor Green
Write-Host "  Improved DCs: $($postRepairResults.Summary.ImprovedDCs)" -ForegroundColor Yellow
Write-Host "  Still failing DCs: $($postRepairResults.Summary.StillFailingDCs)" -ForegroundColor Red

foreach ($dc in $TargetDCs) {
    $dcResult = $postRepairResults.DomainControllers[$dc]
    $color = switch ($dcResult.HealthStatus) {
        "Healthy" { "Green" }
        "Still has issues" { "Red" }
        default { "Yellow" }
    }
    
    Write-Host "`n$dc - $($dcResult.HealthStatus)" -ForegroundColor $color
    if ($dcResult.ReplicationFailures -gt 0) {
        Write-Host "  Current failures: $($dcResult.ReplicationFailures)" -ForegroundColor Red
    }
    if ($dcResult.Improvements.Count -gt 0) {
        $dcResult.Improvements | ForEach-Object { 
            Write-Host "  Improvement: $_" -ForegroundColor Green 
        }
    }
}

# Export detailed report
Export-RepairReport -DiagnosticResults $Script:DiagnosticResults -RepairResults $Script:RepairResults -PostRepairResults $postRepairResults

Write-Host "`n=== ADDITIONAL RECOMMENDATIONS ===" -ForegroundColor Cyan

if ($postRepairResults.Summary.StillFailingDCs -gt 0) {
    Write-Host "For persistent issues, consider:" -ForegroundColor Yellow
    Write-Host "  1. Check Event Logs on failing DCs (Event IDs: 1311, 1388, 1925)" -ForegroundColor White
    Write-Host "  2. Verify time synchronization (w32tm /query /status)" -ForegroundColor White
    Write-Host "  3. Check DNS configuration and SRV records" -ForegroundColor White
    Write-Host "  4. Verify firewall settings and port connectivity" -ForegroundColor White
    Write-Host "  5. Consider demoting/promoting problematic DCs if issues persist" -ForegroundColor White
    Write-Host "  6. Run 'dcdiag /test:replications /v' for detailed diagnostics" -ForegroundColor White
}

Write-Host "`nReplication repair completed!" -ForegroundColor Green

# Additional diagnostic commands
Write-Host "`n=== ADDITIONAL DIAGNOSTIC COMMANDS ===" -ForegroundColor Cyan
Write-Host "Run these commands for deeper investigation:" -ForegroundColor White
Write-Host "  repadmin /showrepl * /csv > replication-status.csv" -ForegroundColor Gray
Write-Host "  repadmin /replsummary" -ForegroundColor Gray
Write-Host "  dcdiag /test:replications /v" -ForegroundColor Gray
Write-Host "  repadmin /queue" -ForegroundColor Gray