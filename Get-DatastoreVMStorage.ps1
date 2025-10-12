<#
.SYNOPSIS
    Analyzes datastore capacity and VM storage allocation/usage.

.DESCRIPTION
    This script connects to vCenter Server and provides detailed analysis of:
    - Datastore total capacity, used space, and free space
    - All VMs attached to each datastore
    - Storage allocated (provisioned) to each VM
    - Actual storage used by each VM
    - Aggregated statistics per datastore
    
    Generates console output, CSV, and HTML reports.

.PARAMETER vCenterServer
    The vCenter Server hostname or IP address to connect to.

.PARAMETER Credential
    PSCredential object for vCenter authentication. If not provided, will prompt for credentials.

.PARAMETER OutputPath
    Directory path where reports will be saved. Defaults to current directory.

.PARAMETER DatastoreFilter
    Filter datastores by name pattern (supports wildcards). Example: "PROD*", "*SSD*".

.PARAMETER ExportFormat
    Export format(s) for the report. Valid values: 'Console', 'CSV', 'HTML'. Default: All three.

.EXAMPLE
    .\Get-DatastoreVMStorage.ps1 -vCenterServer "vcenter.company.com"
    Connects to vCenter and displays datastore storage analysis.

.EXAMPLE
    .\Get-DatastoreVMStorage.ps1 -vCenterServer "vcenter.company.com" -DatastoreFilter "PROD*"
    Analyzes only datastores starting with "PROD".

.EXAMPLE
    .\Get-DatastoreVMStorage.ps1 -vCenterServer "vcenter.company.com" -OutputPath "C:\Reports"
    Saves reports to C:\Reports directory.

.NOTES
    Author: Datastore VM Storage Analysis Script
    Version: 1.0
    Requires: VCF.PowerCLI module and PowerShell 7.5.3+
    
    PREREQUISITES:
    - VCF.PowerCLI module installed
    - vCenter access permissions
    - PowerShell 7.5.3 or later
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory = $true, HelpMessage = "vCenter Server hostname or IP address")]
    [string]$vCenterServer,
    
    [Parameter(HelpMessage = "PSCredential object for vCenter authentication")]
    [System.Management.Automation.PSCredential]$Credential,
    
    [Parameter(HelpMessage = "Directory path where reports will be saved")]
    [string]$OutputPath = (Get-Location).Path,
    
    [Parameter(HelpMessage = "Filter datastores by name pattern (supports wildcards)")]
    [string]$DatastoreFilter = "*",
    
    [Parameter(HelpMessage = "Export format(s) for the report")]
    [ValidateSet('Console', 'CSV', 'HTML', 'All')]
    [string[]]$ExportFormat = @('All')
)

#region INITIALIZATION

# Check PowerShell version
if ($PSVersionTable.PSVersion.Major -lt 7) {
    Write-Error "This script requires PowerShell 7.0 or later. Current version: $($PSVersionTable.PSVersion)"
    exit 1
}

Write-Host "PowerShell Version: $($PSVersionTable.PSVersion)" -ForegroundColor Cyan

# Initialize variables
$script:StartTime = Get-Date
$script:DatastoreAnalysis = @()
$script:DetailedVMStorage = @()

# Create output directory if needed
if (-not (Test-Path $OutputPath)) {
    New-Item -Path $OutputPath -ItemType Directory -Force | Out-Null
}

# Generate timestamp for file naming
$timestamp = Get-Date -Format "yyyyMMdd_HHmmss"

# If 'All' is specified, use all formats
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

function Test-PowerCLIModule {
    try {
        Write-ColorOutput "Checking for PowerCLI module..." -Color Cyan
        
        # Check if any PowerCLI core module is already loaded
        $loadedCoreModule = Get-Module -Name VMware.VimAutomation.Core
        if ($loadedCoreModule) {
            Write-ColorOutput "✓ PowerCLI is already loaded in this session (Version: $($loadedCoreModule.Version))" -Color Green
            Set-PowerCLIConfiguration -InvalidCertificateAction Ignore -DisplayDeprecationWarnings $false -Confirm:$false -Scope Session -ErrorAction SilentlyContinue | Out-Null
            return $true
        }
        
        # Try to load VCF.PowerCLI
        $module = Get-Module -Name VCF.PowerCLI -ListAvailable
        if ($module) {
            Write-ColorOutput "Found VCF.PowerCLI (Version: $($module.Version)) - Loading..." -Color Cyan
            Import-Module VCF.PowerCLI -ErrorAction Stop
            Set-PowerCLIConfiguration -InvalidCertificateAction Ignore -DisplayDeprecationWarnings $false -Confirm:$false -Scope Session -ErrorAction SilentlyContinue | Out-Null
            Write-ColorOutput "✓ VCF.PowerCLI module loaded successfully" -Color Green
            return $true
        }
        
        # Fallback to VMware.PowerCLI
        $module = Get-Module -Name VMware.PowerCLI -ListAvailable
        if ($module) {
            Write-ColorOutput "Found VMware.PowerCLI (Version: $($module.Version)) - Loading..." -Color Yellow
            Import-Module VMware.PowerCLI -ErrorAction Stop
            Set-PowerCLIConfiguration -InvalidCertificateAction Ignore -DisplayDeprecationWarnings $false -Confirm:$false -Scope Session -ErrorAction SilentlyContinue | Out-Null
            Write-ColorOutput "✓ VMware.PowerCLI module loaded successfully" -Color Green
            return $true
        }
        
        Write-ColorOutput "✗ Neither VCF.PowerCLI nor VMware.PowerCLI found. Please install: Install-Module -Name VMware.PowerCLI" -Color Red
        return $false
        
    } catch {
        Write-ColorOutput "✗ Failed to load PowerCLI module: $($_.Exception.Message)" -Color Red
        return $false
    }
}

function Connect-vCenterServerSafe {
    param(
        [string]$Server,
        [System.Management.Automation.PSCredential]$Cred
    )
    
    try {
        Write-ColorOutput "`nConnecting to vCenter Server: $Server" -Color Cyan
        
        if ($Cred) {
            $connection = Connect-VIServer -Server $Server -Credential $Cred -ErrorAction Stop
        } else {
            $connection = Connect-VIServer -Server $Server -ErrorAction Stop
        }
        
        Write-ColorOutput "✓ Successfully connected to vCenter Server: $($connection.Name)" -Color Green
        Write-ColorOutput "  Version: $($connection.Version) | Build: $($connection.Build)" -Color Gray
        return $connection
        
    } catch {
        Write-ColorOutput "✗ Failed to connect to vCenter Server: $($_.Exception.Message)" -Color Red
        throw
    }
}

function Get-DatastoreVMStorageAnalysis {
    param(
        [string]$Filter
    )
    
    try {
        Write-ColorOutput "`n========================================" -Color Cyan
        Write-ColorOutput "Starting Datastore Storage Analysis" -Color Cyan
        Write-ColorOutput "========================================`n" -Color Cyan
        
        # Get all datastores
        Write-ColorOutput "Retrieving datastores..." -Color Yellow
        $datastores = Get-Datastore -Name $Filter -ErrorAction Stop
        
        Write-ColorOutput "✓ Found $($datastores.Count) datastore(s) matching filter: $Filter`n" -Color Green
        
        $datastoreCount = 0
        
        foreach ($datastore in $datastores) {
            $datastoreCount++
            Write-Progress -Activity "Analyzing Datastores" `
                          -Status "Processing $($datastore.Name) ($datastoreCount of $($datastores.Count))" `
                          -PercentComplete (($datastoreCount / $datastores.Count) * 100)
            
            Write-ColorOutput "[$datastoreCount/$($datastores.Count)] Analyzing datastore: " -Color Cyan -NoNewline
            Write-ColorOutput $datastore.Name -Color White
            
            # Get datastore capacity info
            $capacityGB = [Math]::Round($datastore.CapacityGB, 2)
            $freeSpaceGB = [Math]::Round($datastore.FreeSpaceGB, 2)
            $usedSpaceGB = [Math]::Round($capacityGB - $freeSpaceGB, 2)
            $utilizationPercent = [Math]::Round(($usedSpaceGB / $capacityGB) * 100, 2)
            
            # Get VMs on this datastore
            Write-ColorOutput "  → Retrieving VMs on datastore..." -Color Gray
            $vms = Get-VM -Datastore $datastore -ErrorAction SilentlyContinue
            
            if ($vms) {
                Write-ColorOutput "  → Found $($vms.Count) VM(s)" -Color Gray
                
                # Initialize totals for this datastore
                $totalVMProvisioned = 0
                $totalVMUsed = 0
                
                # Process each VM
                foreach ($vm in $vms) {
                    try {
                        $vmProvisionedGB = [Math]::Round($vm.ProvisionedSpaceGB, 2)
                        $vmUsedGB = [Math]::Round($vm.UsedSpaceGB, 2)
                        
                        # Get VM disks on this specific datastore
                        $vmDisks = $vm | Get-HardDisk -ErrorAction SilentlyContinue
                        $disksOnThisDatastore = @()
                        $diskSizeOnThisDS = 0
                        
                        foreach ($disk in $vmDisks) {
                            if ($disk.Filename -match "\[$($datastore.Name)\]") {
                                $disksOnThisDatastore += $disk.Name
                                $diskSizeOnThisDS += [Math]::Round($disk.CapacityGB, 2)
                            }
                        }
                        
                        $totalVMProvisioned += $vmProvisionedGB
                        $totalVMUsed += $vmUsedGB
                        
                        # Store detailed VM storage info
                        $vmStorageDetail = [PSCustomObject]@{
                            Datastore = $datastore.Name
                            VMName = $vm.Name
                            PowerState = $vm.PowerState
                            ProvisionedGB = $vmProvisionedGB
                            UsedGB = $vmUsedGB
                            UnusedGB = [Math]::Round($vmProvisionedGB - $vmUsedGB, 2)
                            DiskCount = $disksOnThisDatastore.Count
                            DisksOnDatastore = ($disksOnThisDatastore -join ', ')
                            DiskSizeOnDatastoreGB = [Math]::Round($diskSizeOnThisDS, 2)
                            GuestOS = $vm.Guest.OSFullName
                            NumCPU = $vm.NumCpu
                            MemoryGB = [Math]::Round($vm.MemoryGB, 2)
                            VMHost = $vm.VMHost.Name
                        }
                        
                        $script:DetailedVMStorage += $vmStorageDetail
                        
                    } catch {
                        Write-ColorOutput "    ⚠ Warning: Could not process VM $($vm.Name): $($_.Exception.Message)" -Color Yellow
                    }
                }
                
                Write-ColorOutput "  → Total VM Provisioned: $([Math]::Round($totalVMProvisioned, 2)) GB" -Color Gray
                Write-ColorOutput "  → Total VM Used: $([Math]::Round($totalVMUsed, 2)) GB" -Color Gray
                
            } else {
                Write-ColorOutput "  → No VMs found on this datastore" -Color Gray
                $totalVMProvisioned = 0
                $totalVMUsed = 0
            }
            
            # Create datastore summary object
            $datastoreSummary = [PSCustomObject]@{
                DatastoreName = $datastore.Name
                Type = $datastore.Type
                TotalCapacityGB = $capacityGB
                UsedSpaceGB = $usedSpaceGB
                FreeSpaceGB = $freeSpaceGB
                UtilizationPercent = $utilizationPercent
                VMCount = if ($vms) { $vms.Count } else { 0 }
                TotalVMProvisionedGB = [Math]::Round($totalVMProvisioned, 2)
                TotalVMUsedGB = [Math]::Round($totalVMUsed, 2)
                UnallocatedSpaceGB = [Math]::Round($freeSpaceGB, 2)
                Accessible = $datastore.Accessible
                State = $datastore.State
            }
            
            $script:DatastoreAnalysis += $datastoreSummary
            Write-ColorOutput "  ✓ Completed analysis for $($datastore.Name)`n" -Color Green
        }
        
        Write-Progress -Activity "Analyzing Datastores" -Completed
        Write-ColorOutput "========================================" -Color Green
        Write-ColorOutput "Analysis Complete!" -Color Green
        Write-ColorOutput "========================================`n" -Color Green
        
    } catch {
        Write-ColorOutput "✗ Error during datastore analysis: $($_.Exception.Message)" -Color Red
        throw
    }
}

function Export-ConsoleReport {
    Write-ColorOutput "`n╔════════════════════════════════════════════════════════════════╗" -Color Cyan
    Write-ColorOutput "║          DATASTORE STORAGE ANALYSIS SUMMARY                    ║" -Color Cyan
    Write-ColorOutput "╚════════════════════════════════════════════════════════════════╝`n" -Color Cyan
    
    foreach ($ds in ($script:DatastoreAnalysis | Sort-Object UtilizationPercent -Descending)) {
        $utilizationColor = if ($ds.UtilizationPercent -gt 80) { 'Red' }
                           elseif ($ds.UtilizationPercent -gt 60) { 'Yellow' }
                           else { 'Green' }
        
        Write-ColorOutput "┌─────────────────────────────────────────────────────────────────" -Color Cyan
        Write-ColorOutput "│ Datastore: " -Color Cyan -NoNewline
        Write-ColorOutput $ds.DatastoreName -Color White
        Write-ColorOutput "├─────────────────────────────────────────────────────────────────" -Color Cyan
        Write-ColorOutput "│ Type: $($ds.Type) | State: $($ds.State)" -Color Gray
        Write-ColorOutput "│" -Color Cyan
        Write-ColorOutput "│ CAPACITY INFORMATION:" -Color Yellow
        Write-ColorOutput "│   Total Capacity    : $($ds.TotalCapacityGB) GB" -Color White
        Write-ColorOutput "│   Used Space        : $($ds.UsedSpaceGB) GB" -Color White
        Write-ColorOutput "│   Free Space        : $($ds.FreeSpaceGB) GB" -Color White
        Write-ColorOutput "│   Utilization       : " -Color White -NoNewline
        Write-ColorOutput "$($ds.UtilizationPercent)%" -Color $utilizationColor
        Write-ColorOutput "│" -Color Cyan
        Write-ColorOutput "│ VM STORAGE ALLOCATION:" -Color Yellow
        Write-ColorOutput "│   VMs Attached      : $($ds.VMCount)" -Color White
        Write-ColorOutput "│   VM Provisioned    : $($ds.TotalVMProvisionedGB) GB" -Color White
        Write-ColorOutput "│   VM Actually Used  : $($ds.TotalVMUsedGB) GB" -Color White
        
        if ($ds.VMCount -gt 0) {
            Write-ColorOutput "│" -Color Cyan
            Write-ColorOutput "│ ATTACHED VMs:" -Color Yellow
            
            $vmsOnDatastore = $script:DetailedVMStorage | Where-Object { $_.Datastore -eq $ds.DatastoreName } | Sort-Object UsedGB -Descending
            
            foreach ($vm in $vmsOnDatastore) {
                $powerStateColor = if ($vm.PowerState -eq 'PoweredOn') { 'Green' } else { 'Gray' }
                Write-ColorOutput "│   • " -Color Cyan -NoNewline
                Write-ColorOutput "$($vm.VMName)" -Color White -NoNewline
                Write-ColorOutput " [$($vm.PowerState)]" -Color $powerStateColor
                Write-ColorOutput "│     Provisioned: $($vm.ProvisionedGB) GB | Used: $($vm.UsedGB) GB | Unused: $($vm.UnusedGB) GB" -Color Gray
            }
        }
        
        Write-ColorOutput "└─────────────────────────────────────────────────────────────────`n" -Color Cyan
    }
    
    # Overall Summary
    $totalCapacity = ($script:DatastoreAnalysis | Measure-Object -Property TotalCapacityGB -Sum).Sum
    $totalUsed = ($script:DatastoreAnalysis | Measure-Object -Property UsedSpaceGB -Sum).Sum
    $totalFree = ($script:DatastoreAnalysis | Measure-Object -Property FreeSpaceGB -Sum).Sum
    $totalVMs = ($script:DatastoreAnalysis | Measure-Object -Property VMCount -Sum).Sum
    $totalVMProvisioned = ($script:DatastoreAnalysis | Measure-Object -Property TotalVMProvisionedGB -Sum).Sum
    $totalVMUsed = ($script:DatastoreAnalysis | Measure-Object -Property TotalVMUsedGB -Sum).Sum
    
    Write-ColorOutput "╔════════════════════════════════════════════════════════════════╗" -Color Green
    Write-ColorOutput "║                    OVERALL SUMMARY                             ║" -Color Green
    Write-ColorOutput "╠════════════════════════════════════════════════════════════════╣" -Color Green
    Write-ColorOutput "║ Total Datastores    : $($script:DatastoreAnalysis.Count)" -Color White
    Write-ColorOutput "║ Total Capacity      : $([Math]::Round($totalCapacity, 2)) GB" -Color White
    Write-ColorOutput "║ Total Used          : $([Math]::Round($totalUsed, 2)) GB" -Color White
    Write-ColorOutput "║ Total Free          : $([Math]::Round($totalFree, 2)) GB" -Color White
    Write-ColorOutput "║ Total VMs           : $totalVMs" -Color White
    Write-ColorOutput "║ Total VM Provisioned: $([Math]::Round($totalVMProvisioned, 2)) GB" -Color White
    Write-ColorOutput "║ Total VM Used       : $([Math]::Round($totalVMUsed, 2)) GB" -Color White
    Write-ColorOutput "╚════════════════════════════════════════════════════════════════╝`n" -Color Green
}

function Export-CSVReports {
    param([string]$Path)
    
    try {
        Write-ColorOutput "Exporting CSV reports..." -Color Yellow
        
        # Export datastore summary
        $datastoreSummaryFile = Join-Path $Path "Datastore_Storage_Summary_$timestamp.csv"
        $script:DatastoreAnalysis | Export-Csv -Path $datastoreSummaryFile -NoTypeInformation -Encoding UTF8
        Write-ColorOutput "✓ Datastore summary saved: $datastoreSummaryFile" -Color Green
        
        # Export detailed VM storage
        $vmStorageFile = Join-Path $Path "Datastore_VM_Storage_Details_$timestamp.csv"
        $script:DetailedVMStorage | Export-Csv -Path $vmStorageFile -NoTypeInformation -Encoding UTF8
        Write-ColorOutput "✓ VM storage details saved: $vmStorageFile" -Color Green
        
    } catch {
        Write-ColorOutput "✗ Failed to export CSV reports: $($_.Exception.Message)" -Color Red
    }
}

function Export-HTMLReport {
    param([string]$Path)
    
    try {
        Write-ColorOutput "Generating HTML report..." -Color Yellow
        
        $htmlFile = Join-Path $Path "Datastore_Storage_Analysis_$timestamp.html"
        
        # Calculate totals
        $totalCapacity = ($script:DatastoreAnalysis | Measure-Object -Property TotalCapacityGB -Sum).Sum
        $totalUsed = ($script:DatastoreAnalysis | Measure-Object -Property UsedSpaceGB -Sum).Sum
        $totalFree = ($script:DatastoreAnalysis | Measure-Object -Property FreeSpaceGB -Sum).Sum
        $totalVMs = ($script:DatastoreAnalysis | Measure-Object -Property VMCount -Sum).Sum
        $totalVMProvisioned = ($script:DatastoreAnalysis | Measure-Object -Property TotalVMProvisionedGB -Sum).Sum
        $totalVMUsed = ($script:DatastoreAnalysis | Measure-Object -Property TotalVMUsedGB -Sum).Sum
        $avgUtilization = [Math]::Round(($script:DatastoreAnalysis | Measure-Object -Property UtilizationPercent -Average).Average, 2)
        
        $html = @"
<!DOCTYPE html>
<html>
<head>
    <title>Datastore VM Storage Analysis</title>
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
            box-shadow: 0 4px 6px rgba(0,0,0,0.1);
        }
        .summary-value { font-size: 36px; font-weight: bold; margin: 10px 0; }
        .summary-label { font-size: 14px; opacity: 0.9; text-transform: uppercase; }
        .content { padding: 30px; }
        .datastore-section {
            background: white;
            margin: 20px 0;
            padding: 20px;
            border-radius: 10px;
            border-left: 5px solid #3498db;
            box-shadow: 0 2px 5px rgba(0,0,0,0.1);
        }
        .datastore-header {
            display: flex;
            justify-content: space-between;
            align-items: center;
            margin-bottom: 15px;
            padding-bottom: 10px;
            border-bottom: 2px solid #ecf0f1;
        }
        .datastore-name { font-size: 24px; font-weight: bold; color: #2c3e50; }
        .datastore-type { color: #7f8c8d; font-size: 14px; }
        .stats-grid {
            display: grid;
            grid-template-columns: repeat(auto-fit, minmax(200px, 1fr));
            gap: 15px;
            margin: 15px 0;
        }
        .stat-box {
            background: #f8f9fa;
            padding: 15px;
            border-radius: 8px;
            border-left: 4px solid #3498db;
        }
        .stat-label { font-size: 12px; color: #7f8c8d; margin-bottom: 5px; }
        .stat-value { font-size: 24px; font-weight: bold; color: #2c3e50; }
        .utilization-bar {
            height: 25px;
            background: #ecf0f1;
            border-radius: 12px;
            overflow: hidden;
            margin: 10px 0;
        }
        .utilization-fill {
            height: 100%;
            display: flex;
            align-items: center;
            justify-content: center;
            color: white;
            font-weight: bold;
            font-size: 14px;
            transition: width 0.3s;
        }
        .util-low { background: linear-gradient(90deg, #2ecc71, #27ae60); }
        .util-medium { background: linear-gradient(90deg, #f39c12, #e67e22); }
        .util-high { background: linear-gradient(90deg, #e74c3c, #c0392b); }
        table {
            width: 100%;
            border-collapse: collapse;
            margin: 15px 0;
            font-size: 14px;
        }
        th {
            background: #34495e;
            color: white;
            padding: 12px;
            text-align: left;
        }
        td {
            padding: 10px 12px;
            border-bottom: 1px solid #ecf0f1;
        }
        tr:hover { background: #f8f9fa; }
        .badge {
            display: inline-block;
            padding: 4px 10px;
            border-radius: 12px;
            font-size: 11px;
            font-weight: 600;
        }
        .badge-on { background: #d4edda; color: #155724; }
        .badge-off { background: #f8d7da; color: #721c24; }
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
            <h1>💾 Datastore VM Storage Analysis</h1>
            <div class="header-info">
                <strong>vCenter:</strong> $vCenterServer<br>
                <strong>Generated:</strong> $(Get-Date -Format "yyyy-MM-dd HH:mm:ss")<br>
                <strong>Analysis Duration:</strong> $((Get-Date) - $script:StartTime)
            </div>
        </div>
        
        <div class="summary-grid">
            <div class="summary-card">
                <div class="summary-label">Total Datastores</div>
                <div class="summary-value">$($script:DatastoreAnalysis.Count)</div>
            </div>
            <div class="summary-card">
                <div class="summary-label">Total Capacity</div>
                <div class="summary-value">$([Math]::Round($totalCapacity, 0)) GB</div>
            </div>
            <div class="summary-card">
                <div class="summary-label">Total Used</div>
                <div class="summary-value">$([Math]::Round($totalUsed, 0)) GB</div>
            </div>
            <div class="summary-card">
                <div class="summary-label">Total Free</div>
                <div class="summary-value">$([Math]::Round($totalFree, 0)) GB</div>
            </div>
            <div class="summary-card">
                <div class="summary-label">Avg Utilization</div>
                <div class="summary-value">$avgUtilization%</div>
            </div>
            <div class="summary-card">
                <div class="summary-label">Total VMs</div>
                <div class="summary-value">$totalVMs</div>
            </div>
            <div class="summary-card">
                <div class="summary-label">VM Provisioned</div>
                <div class="summary-value">$([Math]::Round($totalVMProvisioned, 0)) GB</div>
            </div>
            <div class="summary-card">
                <div class="summary-label">VM Used</div>
                <div class="summary-value">$([Math]::Round($totalVMUsed, 0)) GB</div>
            </div>
        </div>
        
        <div class="content">
"@

        foreach ($ds in ($script:DatastoreAnalysis | Sort-Object UtilizationPercent -Descending)) {
            $utilClass = if ($ds.UtilizationPercent -gt 80) { 'util-high' }
                        elseif ($ds.UtilizationPercent -gt 60) { 'util-medium' }
                        else { 'util-low' }
            
            $html += @"
            <div class="datastore-section">
                <div class="datastore-header">
                    <div>
                        <div class="datastore-name">$($ds.DatastoreName)</div>
                        <div class="datastore-type">$($ds.Type) | $($ds.State)</div>
                    </div>
                </div>
                
                <div class="utilization-bar">
                    <div class="utilization-fill $utilClass" style="width: $($ds.UtilizationPercent)%">
                        $($ds.UtilizationPercent)% Utilized
                    </div>
                </div>
                
                <div class="stats-grid">
                    <div class="stat-box">
                        <div class="stat-label">Total Capacity</div>
                        <div class="stat-value">$($ds.TotalCapacityGB) GB</div>
                    </div>
                    <div class="stat-box">
                        <div class="stat-label">Used Space</div>
                        <div class="stat-value">$($ds.UsedSpaceGB) GB</div>
                    </div>
                    <div class="stat-box">
                        <div class="stat-label">Free Space</div>
                        <div class="stat-value">$($ds.FreeSpaceGB) GB</div>
                    </div>
                    <div class="stat-box">
                        <div class="stat-label">VMs Attached</div>
                        <div class="stat-value">$($ds.VMCount)</div>
                    </div>
                    <div class="stat-box">
                        <div class="stat-label">VM Provisioned</div>
                        <div class="stat-value">$($ds.TotalVMProvisionedGB) GB</div>
                    </div>
                    <div class="stat-box">
                        <div class="stat-label">VM Actually Used</div>
                        <div class="stat-value">$($ds.TotalVMUsedGB) GB</div>
                    </div>
                </div>
"@

            if ($ds.VMCount -gt 0) {
                $vmsOnDS = $script:DetailedVMStorage | Where-Object { $_.Datastore -eq $ds.DatastoreName } | Sort-Object UsedGB -Descending
                
                $html += @"
                <h3 style="margin: 20px 0 10px 0; color: #2c3e50;">Attached Virtual Machines</h3>
                <table>
                    <thead>
                        <tr>
                            <th>VM Name</th>
                            <th>Power State</th>
                            <th>Provisioned (GB)</th>
                            <th>Used (GB)</th>
                            <th>Unused (GB)</th>
                            <th>Disk Size on DS (GB)</th>
                            <th>Host</th>
                        </tr>
                    </thead>
                    <tbody>
"@
                
                foreach ($vm in $vmsOnDS) {
                    $powerBadge = if ($vm.PowerState -eq 'PoweredOn') {
                        '<span class="badge badge-on">Powered On</span>'
                    } else {
                        '<span class="badge badge-off">Powered Off</span>'
                    }
                    
                    $html += @"
                        <tr>
                            <td><strong>$($vm.VMName)</strong></td>
                            <td>$powerBadge</td>
                            <td>$($vm.ProvisionedGB)</td>
                            <td>$($vm.UsedGB)</td>
                            <td>$($vm.UnusedGB)</td>
                            <td>$($vm.DiskSizeOnDatastoreGB)</td>
                            <td>$($vm.VMHost)</td>
                        </tr>
"@
                }
                
                $html += @"
                    </tbody>
                </table>
"@
            }
            
            $html += @"
            </div>
"@
        }
        
        $html += @"
        </div>
        
        <div class="footer">
            <p><strong>Datastore VM Storage Analysis Script</strong></p>
            <p>Generated on $(Get-Date -Format "yyyy-MM-dd HH:mm:ss") | Execution time: $((Get-Date) - $script:StartTime)</p>
        </div>
    </div>
</body>
</html>
"@

        $html | Out-File -FilePath $htmlFile -Encoding UTF8
        Write-ColorOutput "✓ HTML report saved: $htmlFile" -Color Green
        
        # Open in browser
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
    Write-Host "  DATASTORE VM STORAGE ANALYSIS SCRIPT" -ForegroundColor Cyan
    Write-Host "================================================================" -ForegroundColor Cyan
    Write-Host ""
    
    # Check PowerCLI
    if (-not (Test-PowerCLIModule)) {
        throw "PowerCLI module is required but not available"
    }
    
    # Connect to vCenter
    $connection = Connect-vCenterServerSafe -Server $vCenterServer -Cred $Credential
    
    # Perform analysis
    Get-DatastoreVMStorageAnalysis -Filter $DatastoreFilter
    
    # Export reports based on format selection
    if ($ExportFormat -contains 'Console') {
        Export-ConsoleReport
    }
    
    if ($ExportFormat -contains 'CSV') {
        Export-CSVReports -Path $OutputPath
    }
    
    if ($ExportFormat -contains 'HTML') {
        Export-HTMLReport -Path $OutputPath
    }
    
    # Summary
    Write-ColorOutput "`n================================================================" -Color Green
    Write-ColorOutput "  EXECUTION COMPLETE" -Color Green
    Write-ColorOutput "================================================================" -Color Green
    Write-ColorOutput "Total Execution Time: $((Get-Date) - $script:StartTime)" -Color Yellow
    Write-ColorOutput "Reports saved to: $OutputPath" -Color Cyan
    Write-ColorOutput "================================================================`n" -Color Green
    
} catch {
    Write-ColorOutput "`n✗ Script execution failed: $($_.Exception.Message)" -Color Red
    Write-ColorOutput "Stack Trace:" -Color Red
    Write-ColorOutput $_.ScriptStackTrace -Color Red
    exit 1
    
} finally {
    # Disconnect from vCenter
    if ($connection) {
        try {
            Disconnect-VIServer -Server $connection -Confirm:$false -ErrorAction SilentlyContinue
            Write-ColorOutput "✓ Disconnected from vCenter Server" -Color Gray
        } catch {
            # Ignore disconnect errors
        }
    }
}

#endregion MAIN EXECUTION