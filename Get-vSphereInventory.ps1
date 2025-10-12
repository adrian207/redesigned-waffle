<#
.SYNOPSIS
    Collects comprehensive vSphere VM inventory with datastore and disk usage information.

.DESCRIPTION
    This PowerShell script connects to vSphere environments and collects detailed information about:
    - All VMs with their configurations and power states
    - Datastores attached to each VM
    - Total storage capacity and utilization for each datastore
    - Individual VM disk usage and storage consumption
    - VM-to-datastore relationships and storage allocation

    The script generates comprehensive reports in HTML and CSV formats with detailed logging.

.PARAMETER vCenterServer
    The vCenter Server hostname or IP address to connect to.

.PARAMETER Credential
    PSCredential object for vCenter authentication. If not provided, will prompt for credentials.

.PARAMETER OutputPath
    Directory path where reports will be saved. Defaults to current directory.

.PARAMETER ReportFormats
    Array of report formats to generate. Valid values: 'CSV', 'HTML'. Default: 'CSV', 'HTML'.

.PARAMETER VMFilter
    Filter VMs by name pattern (supports wildcards). Example: "WEB*", "*DB*".

.PARAMETER DatastoreFilter
    Filter datastores by name pattern (supports wildcards). Example: "PROD*", "*SSD*".

.PARAMETER LogLevel
    Logging verbosity level. Valid values: 'Minimal', 'Normal', 'Detailed'. Default: 'Normal'.

.PARAMETER MinimalMode
    Use minimal mode to avoid call depth overflow issues.

.EXAMPLE
    .\Get-vSphereVMInventory.ps1 -vCenterServer "vcenter.company.com"
    Connects to vCenter and generates CSV and HTML reports in the current directory.

.EXAMPLE
    .\Get-vSphereVMInventory.ps1 -vCenterServer "vcenter.company.com" -OutputPath "C:\Reports" -VMFilter "PROD*"
    Connects to vCenter, filters for VMs starting with "PROD", and generates reports in C:\Reports.

.EXAMPLE
    .\Get-vSphereVMInventory.ps1 -vCenterServer "vcenter.company.com" -MinimalMode
    Connects to vCenter and uses minimal mode to avoid call depth overflow issues.

.NOTES
    Author: vSphere VM Inventory Collection Script (Enhanced Edition)
    Version: 2.0
    Requires: VCF.PowerCLI or VMware.PowerCLI module
    Last Updated: $(Get-Date -Format "yyyy-MM-dd")

    PREREQUISITES:
    - VCF.PowerCLI or VMware.PowerCLI module must be installed
    - Appropriate vCenter permissions for inventory collection
    - Network connectivity to vCenter Server
    - PowerShell 5.1 or later

    PERMISSIONS REQUIRED:
    - System.View on vCenter Server
    - System.Read on Datastore objects
    - System.Read on VirtualMachine objects
    - System.Read on VirtualDisk objects
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory = $true, HelpMessage = "vCenter Server hostname or IP address")]
    [string]$vCenterServer,
    
    [Parameter(HelpMessage = "PSCredential object for vCenter authentication")]
    [System.Management.Automation.PSCredential]$Credential,
    
    [Parameter(HelpMessage = "Directory path where reports will be saved")]
    [string]$OutputPath = (Get-Location).Path,
    
    [Parameter(HelpMessage = "Array of report formats to generate")]
    [ValidateSet('CSV', 'HTML')]
    [string[]]$ReportFormats = @('CSV', 'HTML'),
    
    [Parameter(HelpMessage = "Filter VMs by name pattern (supports wildcards)")]
    [string]$VMFilter,
    
    [Parameter(HelpMessage = "Filter datastores by name pattern (supports wildcards)")]
    [string]$DatastoreFilter,
    
    [Parameter(HelpMessage = "Logging verbosity level")]
    [ValidateSet('Minimal', 'Normal', 'Detailed')]
    [string]$LogLevel = 'Normal',
    
    [Parameter(HelpMessage = "Use minimal mode to avoid call depth overflow issues")]
    [switch]$MinimalMode
)

#region SCRIPT INITIALIZATION

# Set error action preference
$ErrorActionPreference = 'Continue'

# Initialize script variables
$script:StartTime = Get-Date
$script:LogEntries = @()
$script:VMData = @()
$script:DatastoreData = @()
$script:VMDiskData = @()
$script:VMToDatastoreData = @()

# Create output directory if it doesn't exist
if (-not (Test-Path $OutputPath)) {
    New-Item -Path $OutputPath -ItemType Directory -Force | Out-Null
}

# Generate timestamp for file naming
$timestamp = Get-Date -Format "yyyyMMdd_HHmmss"
$logFile = Join-Path $OutputPath "vSphere_VM_Inventory_Log_$timestamp.log"

#endregion SCRIPT INITIALIZATION

#region LOGGING FUNCTIONS

function Write-Log {
    param(
        [string]$Message,
        [ValidateSet('INFO', 'WARNING', 'ERROR', 'SUCCESS')]
        [string]$Level = 'INFO',
        [switch]$NoConsole
    )
    
    $logEntry = @{
        Timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
        Level = $Level
        Message = $Message
    }
    
    $script:LogEntries += $logEntry
    
    # Write to console based on log level
    if (-not $NoConsole) {
        $color = switch ($Level) {
            'INFO' { 'White' }
            'WARNING' { 'Yellow' }
            'ERROR' { 'Red' }
            'SUCCESS' { 'Green' }
        }
        
        if ($LogLevel -eq 'Minimal' -and $Level -eq 'INFO') {
            return
        }
        
        Write-Host "[$($logEntry.Timestamp)] [$Level] $Message" -ForegroundColor $color
    }
    
    # Write to log file
    try {
        Add-Content -Path $logFile -Value "[$($logEntry.Timestamp)] [$Level] $Message" -ErrorAction SilentlyContinue
    } catch {
        # Log file write failed, continue execution
    }
}

function Write-ScriptProgress {
    param(
        [string]$Activity,
        [string]$Status,
        [int]$PercentComplete
    )
    
    if ($LogLevel -ne 'Minimal') {
        Write-Progress -Activity $Activity -Status $Status -PercentComplete $PercentComplete
    }
}

#endregion LOGGING FUNCTIONS

#region VCENTER CONNECTION FUNCTIONS

function Test-PowerCLIModule {
    try {
        # Check for VCF.PowerCLI first (newer module)
        $module = Get-Module -Name VCF.PowerCLI -ListAvailable
        if ($module) {
            Import-Module VCF.PowerCLI -Force -ErrorAction Stop
            Set-PowerCLIConfiguration -InvalidCertificateAction Ignore -DisplayDeprecationWarnings $false -Confirm:$false -ErrorAction SilentlyContinue | Out-Null
            Write-Log "VCF.PowerCLI module loaded successfully" -Level 'SUCCESS'
            return $true
        }
        
        # Fallback to VMware.PowerCLI for backward compatibility
        $module = Get-Module -Name VMware.PowerCLI -ListAvailable
        if ($module) {
            Write-Log "VCF.PowerCLI module not found, using VMware.PowerCLI module" -Level 'WARNING'
            Import-Module VMware.PowerCLI -Force -ErrorAction Stop
            Set-PowerCLIConfiguration -InvalidCertificateAction Ignore -DisplayDeprecationWarnings $false -Confirm:$false -ErrorAction SilentlyContinue | Out-Null
            Write-Log "VMware.PowerCLI module loaded successfully" -Level 'SUCCESS'
            return $true
        }
        
        Write-Log "Neither VCF.PowerCLI nor VMware.PowerCLI module found. Please install using: Install-Module -Name VMware.PowerCLI" -Level 'ERROR'
        return $false
    } catch {
        Write-Log "Failed to load PowerCLI module: $($_.Exception.Message)" -Level 'ERROR'
        return $false
    }
}

function Connect-vCenterServer {
    param(
        [string]$Server,
        [System.Management.Automation.PSCredential]$Cred
    )
    
    try {
        Write-Log "Attempting to connect to vCenter Server: $Server"
        
        if ($Cred) {
            $connection = Connect-VIServer -Server $Server -Credential $Cred -ErrorAction Stop
        } else {
            $connection = Connect-VIServer -Server $Server -ErrorAction Stop
        }
        
        Write-Log "Successfully connected to vCenter Server: $Server" -Level 'SUCCESS'
        return $connection
    } catch {
        Write-Log "Failed to connect to vCenter Server: $($_.Exception.Message)" -Level 'ERROR'
        throw
    }
}

#endregion VCENTER CONNECTION FUNCTIONS

#region DATASTORE COLLECTION FUNCTIONS

function Get-DatastoreInventory {
    param(
        [string]$Filter
    )
    
    try {
        Write-Log "Starting datastore inventory collection"
        Write-ScriptProgress -Activity "Collecting Datastores" -Status "Querying datastores..." -PercentComplete 5
        
        # Get all datastores
        $datastores = Get-Datastore -ErrorAction Stop
        
        # Apply filter if specified
        if ($Filter) {
            $datastores = $datastores | Where-Object { $_.Name -like $Filter }
            Write-Log "Applied datastore filter: $Filter"
        }
        
        Write-Log "Found $($datastores.Count) datastore(s) to process"
        
        $datastoreCount = 0
        foreach ($datastore in $datastores) {
            $datastoreCount++
            $percentComplete = 5 + (($datastoreCount / $datastores.Count) * 20)
            Write-ScriptProgress -Activity "Collecting Datastores" -Status "Processing $($datastore.Name)..." -PercentComplete $percentComplete
            
            try {
                Write-Log "Processing datastore: $($datastore.Name)" -Level 'INFO'
                
                # Get datastore details with safe property access
                $datastoreInfo = [PSCustomObject]@{
                    Name = $datastore.Name
                    Type = $datastore.Type
                    FileSystemVersion = $datastore.FileSystemVersion
                    CapacityGB = [Math]::Round($datastore.CapacityGB, 2)
                    FreeSpaceGB = [Math]::Round($datastore.FreeSpaceGB, 2)
                    UsedSpaceGB = [Math]::Round($datastore.CapacityGB - $datastore.FreeSpaceGB, 2)
                    UtilizationPercent = [Math]::Round((($datastore.CapacityGB - $datastore.FreeSpaceGB) / $datastore.CapacityGB) * 100, 2)
                    State = $datastore.State
                    Accessible = $datastore.Accessible
                    MaintenanceMode = $null
                    MultipleHostAccess = $null
                    Hosts = @()
                    VMs = @()
                }
                
                # Safely access ExtensionData properties
                if (-not $MinimalMode) {
                    try {
                        if ($datastore.ExtensionData -and $datastore.ExtensionData.Summary) {
                            $datastoreInfo.MaintenanceMode = $datastore.ExtensionData.Summary.MaintenanceMode
                            $datastoreInfo.MultipleHostAccess = $datastore.ExtensionData.Summary.MultipleHostAccess
                        }
                    } catch {
                        Write-Log "Failed to access ExtensionData for datastore $($datastore.Name): $($_.Exception.Message)" -Level 'WARNING'
                    }
                }
                
                # Get connected hosts
                if (-not $MinimalMode) {
                    try {
                        $connectedHosts = $datastore | Get-VMHost -ErrorAction SilentlyContinue
                        if ($connectedHosts) {
                            $hostNames = @()
                            foreach ($host in $connectedHosts) {
                                try {
                                    $hostNames += $host.Name
                                } catch {
                                    Write-Log "Failed to get host name for datastore $($datastore.Name)" -Level 'WARNING'
                                }
                            }
                            $datastoreInfo.Hosts = $hostNames
                        }
                    } catch {
                        Write-Log "Failed to get connected hosts for datastore $($datastore.Name)" -Level 'WARNING'
                    }
                    
                    # Get connected VMs
                    try {
                        $connectedVMs = $datastore | Get-VM -ErrorAction SilentlyContinue
                        if ($connectedVMs) {
                            $vmNames = @()
                            foreach ($vm in $connectedVMs) {
                                try {
                                    $vmNames += $vm.Name
                                } catch {
                                    Write-Log "Failed to get VM name for datastore $($datastore.Name)" -Level 'WARNING'
                                }
                            }
                            $datastoreInfo.VMs = $vmNames
                        }
                    } catch {
                        Write-Log "Failed to get connected VMs for datastore $($datastore.Name)" -Level 'WARNING'
                    }
                }
                
                $script:DatastoreData += $datastoreInfo
                Write-Log "Successfully processed datastore: $($datastore.Name)" -Level 'SUCCESS'
                
            } catch {
                Write-Log "Failed to process datastore $($datastore.Name): $($_.Exception.Message)" -Level 'ERROR'
            }
        }
        
        Write-ScriptProgress -Activity "Collecting Datastores" -Status "Completed" -PercentComplete 25
        Write-Log "Datastore inventory collection completed. Processed $($script:DatastoreData.Count) datastore(s)" -Level 'SUCCESS'
        
    } catch {
        Write-Log "Failed to collect datastore inventory: $($_.Exception.Message)" -Level 'ERROR'
        throw
    }
}

#endregion DATASTORE COLLECTION FUNCTIONS

#region VM COLLECTION FUNCTIONS

function Get-VMInventory {
    param(
        [string]$Filter
    )
    
    try {
        Write-Log "Starting VM inventory collection"
        Write-ScriptProgress -Activity "Collecting VMs" -Status "Querying VMs..." -PercentComplete 25
        
        # Get all VMs
        $vms = Get-VM -ErrorAction Stop
        
        # Apply filter if specified
        if ($Filter) {
            $vms = $vms | Where-Object { $_.Name -like $Filter }
            Write-Log "Applied VM filter: $Filter"
        }
        
        Write-Log "Found $($vms.Count) VM(s) to process"
        
        $vmCount = 0
        foreach ($vm in $vms) {
            $vmCount++
            $percentComplete = 25 + (($vmCount / $vms.Count) * 50)
            Write-ScriptProgress -Activity "Collecting VMs" -Status "Processing $($vm.Name)..." -PercentComplete $percentComplete
            
            try {
                Write-Log "Processing VM: $($vm.Name)" -Level 'INFO'
                
                # Get VM details with safe property access
                $vmInfo = [PSCustomObject]@{
                    Name = $vm.Name
                    PowerState = $vm.PowerState
                    GuestOS = $null
                    GuestState = $null
                    ToolsStatus = $null
                    ToolsVersion = $null
                    NumCPU = $vm.NumCpu
                    MemoryGB = [Math]::Round($vm.MemoryGB, 2)
                    ProvisionedSpaceGB = [Math]::Round($vm.ProvisionedSpaceGB, 2)
                    UsedSpaceGB = [Math]::Round($vm.UsedSpaceGB, 2)
                    Folder = $null
                    ResourcePool = $null
                    Host = $null
                    Datastores = @()
                    IPAddress = $null
                    HostName = $null
                    Annotation = $vm.Notes
                    Version = $vm.Version
                    HardwareVersion = $vm.HardwareVersion
                    TotalDiskCount = 0
                    TotalDiskSizeGB = 0
                }
                
                # Safely access Guest properties
                if (-not $MinimalMode) {
                    try {
                        if ($vm.Guest) {
                            $vmInfo.GuestOS = $vm.Guest.OSFullName
                            $vmInfo.GuestState = $vm.Guest.State
                            $vmInfo.IPAddress = ($vm.Guest.IPAddress | Where-Object { $_ -match '^\d+\.\d+\.\d+\.\d+$' }) -join ', '
                            $vmInfo.HostName = $vm.Guest.HostName
                        }
                    } catch {
                        Write-Log "Failed to access Guest properties for VM $($vm.Name)" -Level 'WARNING'
                    }
                    
                    # Safely access ExtensionData properties
                    try {
                        if ($vm.ExtensionData -and $vm.ExtensionData.Guest) {
                            $vmInfo.ToolsStatus = $vm.ExtensionData.Guest.ToolsStatus
                            $vmInfo.ToolsVersion = $vm.ExtensionData.Guest.ToolsVersion
                        }
                    } catch {
                        Write-Log "Failed to access ExtensionData Guest properties for VM $($vm.Name)" -Level 'WARNING'
                    }
                }
                
                # Safely access object references
                try {
                    if ($vm.Folder) { $vmInfo.Folder = $vm.Folder.Name }
                } catch { }
                
                try {
                    if ($vm.ResourcePool) { $vmInfo.ResourcePool = $vm.ResourcePool.Name }
                } catch { }
                
                try {
                    if ($vm.VMHost) { $vmInfo.Host = $vm.VMHost.Name }
                } catch { }
                
                # Get VM datastores
                if (-not $MinimalMode) {
                    try {
                        $vmDatastores = $vm | Get-Datastore -ErrorAction SilentlyContinue
                        if ($vmDatastores) {
                            $datastoreNames = @()
                            foreach ($ds in $vmDatastores) {
                                try {
                                    $datastoreNames += $ds.Name
                                } catch { }
                            }
                            $vmInfo.Datastores = $datastoreNames
                        }
                    } catch { }
                }
                
                # Get VM disk information
                try {
                    $vmDisks = $vm | Get-HardDisk -ErrorAction SilentlyContinue
                    if ($vmDisks) {
                        $vmInfo.TotalDiskCount = $vmDisks.Count
                        $totalDiskSize = 0
                        
                        foreach ($disk in $vmDisks) {
                            try {
                                $diskCapacity = [Math]::Round($disk.CapacityGB, 2)
                                $totalDiskSize += $diskCapacity
                                
                                $diskPath = $disk.Filename
                                $datastoreName = "Unknown"
                                if ($diskPath -and $diskPath.Contains(']')) {
                                    $datastoreName = $diskPath.Split(']')[0].TrimStart('[')
                                }
                                
                                $diskInfo = [PSCustomObject]@{
                                    VMName = $vm.Name
                                    DiskName = $disk.Name
                                    DiskPath = $diskPath
                                    DatastoreName = $datastoreName
                                    CapacityGB = $diskCapacity
                                    StorageFormat = $disk.StorageFormat
                                    DiskType = $disk.DiskType
                                    Persistence = $disk.Persistence
                                    Controller = if ($disk.Parent) { $disk.Parent.Name } else { "Unknown" }
                                    UnitNumber = if ($disk.ExtensionData) { $disk.ExtensionData.UnitNumber } else { 0 }
                                    Key = if ($disk.ExtensionData) { $disk.ExtensionData.Key } else { 0 }
                                }
                                
                                $script:VMDiskData += $diskInfo
                                
                                # Create VM-to-Datastore relationship
                                $vmToDatastoreInfo = [PSCustomObject]@{
                                    VMName = $vm.Name
                                    DatastoreName = $datastoreName
                                    DiskName = $disk.Name
                                    DiskSizeGB = $diskCapacity
                                    DiskPath = $diskPath
                                    VMTotalProvisionedGB = $vmInfo.ProvisionedSpaceGB
                                    VMTotalUsedGB = $vmInfo.UsedSpaceGB
                                    VMPowerState = $vm.PowerState
                                    VMHost = $vmInfo.Host
                                }
                                
                                $script:VMToDatastoreData += $vmToDatastoreInfo
                                
                            } catch {
                                Write-Log "Failed to process disk for VM $($vm.Name): $($_.Exception.Message)" -Level 'WARNING'
                            }
                        }
                        
                        $vmInfo.TotalDiskSizeGB = [Math]::Round($totalDiskSize, 2)
                    }
                } catch {
                    Write-Log "Failed to get disk information for VM $($vm.Name): $($_.Exception.Message)" -Level 'WARNING'
                }
                
                $script:VMData += $vmInfo
                Write-Log "Successfully processed VM: $($vm.Name)" -Level 'SUCCESS'
                
            } catch {
                Write-Log "Failed to process VM $($vm.Name): $($_.Exception.Message)" -Level 'ERROR'
            }
        }
        
        Write-ScriptProgress -Activity "Collecting VMs" -Status "Completed" -PercentComplete 75
        Write-Log "VM inventory collection completed. Processed $($script:VMData.Count) VM(s)" -Level 'SUCCESS'
        
    } catch {
        Write-Log "Failed to collect VM inventory: $($_.Exception.Message)" -Level 'ERROR'
        throw
    }
}

#endregion VM COLLECTION FUNCTIONS

#region REPORT GENERATION FUNCTIONS

function Export-CSVReport {
    param(
        [string]$Path
    )
    
    try {
        Write-Log "Generating CSV reports"
        
        # Export VM data
        $vmFile = Join-Path $Path "vSphere_VM_Inventory_$timestamp.csv"
        $script:VMData | Export-Csv -Path $vmFile -NoTypeInformation -Encoding UTF8
        Write-Log "VM CSV report saved: $vmFile" -Level 'SUCCESS'
        
        # Export datastore data
        $datastoreFile = Join-Path $Path "vSphere_Datastore_Inventory_$timestamp.csv"
        $script:DatastoreData | Export-Csv -Path $datastoreFile -NoTypeInformation -Encoding UTF8
        Write-Log "Datastore CSV report saved: $datastoreFile" -Level 'SUCCESS'
        
        # Export VM disk data
        $vmDiskFile = Join-Path $Path "vSphere_VM_Disks_$timestamp.csv"
        $script:VMDiskData | Export-Csv -Path $vmDiskFile -NoTypeInformation -Encoding UTF8
        Write-Log "VM Disk CSV report saved: $vmDiskFile" -Level 'SUCCESS'
        
        # Export VM-to-Datastore relationship data
        $vmToDatastoreFile = Join-Path $Path "vSphere_VM_Datastore_Relationships_$timestamp.csv"
        $script:VMToDatastoreData | Export-Csv -Path $vmToDatastoreFile -NoTypeInformation -Encoding UTF8
        Write-Log "VM-Datastore Relationship CSV report saved: $vmToDatastoreFile" -Level 'SUCCESS'
        
    } catch {
        Write-Log "Failed to generate CSV reports: $($_.Exception.Message)" -Level 'ERROR'
    }
}

function Export-EnhancedHTMLReport {
    param(
        [string]$Path
    )
    
    try {
        Write-Log "Generating enhanced HTML report"
        
        $htmlFile = Join-Path $Path "vSphere_VM_Inventory_Report_$timestamp.html"
        
        # Calculate summary statistics
        $totalVMs = $script:VMData.Count
        $totalDatastores = $script:DatastoreData.Count
        $totalVMDiskSize = ($script:VMDiskData | Measure-Object -Property CapacityGB -Sum).Sum
        $totalDatastoreCapacity = ($script:DatastoreData | Measure-Object -Property CapacityGB -Sum).Sum
        $totalDatastoreUsed = ($script:DatastoreData | Measure-Object -Property UsedSpaceGB -Sum).Sum
        $totalDatastoreFree = ($script:DatastoreData | Measure-Object -Property FreeSpaceGB -Sum).Sum
        $avgDatastoreUtilization = if ($totalDatastores -gt 0) { 
            [Math]::Round(($script:DatastoreData | Measure-Object -Property UtilizationPercent -Average).Average, 2) 
        } else { 0 }
        
        # Calculate VM statistics
        $poweredOnVMs = ($script:VMData | Where-Object { $_.PowerState -eq 'PoweredOn' }).Count
        $poweredOffVMs = ($script:VMData | Where-Object { $_.PowerState -eq 'PoweredOff' }).Count
        $totalCPUs = ($script:VMData | Measure-Object -Property NumCPU -Sum).Sum
        $totalMemoryGB = ($script:VMData | Measure-Object -Property MemoryGB -Sum).Sum
        
        # Identify datastores over 80% utilization
        $highUtilizationDatastores = $script:DatastoreData | Where-Object { $_.UtilizationPercent -gt 80 }
        
        # Identify VMs without VMware Tools or with outdated tools
        $vmsWithoutTools = $script:VMData | Where-Object { $_.ToolsStatus -notin @('guestToolsRunning', 'guestToolsCurrent') }
        
        # Top 10 largest VMs by provisioned space
        $top10LargestVMs = $script:VMData | Sort-Object ProvisionedSpaceGB -Descending | Select-Object -First 10
        
        # Top 10 datastores by capacity
        $top10LargestDatastores = $script:DatastoreData | Sort-Object CapacityGB -Descending | Select-Object -First 10
        
        # Create HTML content with enhanced features
        $html = @"
<!DOCTYPE html>
<html>
<head>
    <title>vSphere VM Inventory Report - Enhanced</title>
    <meta charset="UTF-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0">
    <style>
        * { box-sizing: border-box; }
        body { 
            font-family: 'Segoe UI', Tahoma, Geneva, Verdana, sans-serif; 
            margin: 0;
            padding: 20px; 
            background: linear-gradient(135deg, #667eea 0%, #764ba2 100%);
            min-height: 100vh;
        }
        .container {
            max-width: 1400px;
            margin: 0 auto;
            background-color: white;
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
        .header h1 { margin: 0 0 15px 0; font-size: 32px; }
        .header-info { font-size: 14px; opacity: 0.9; }
        
        .navigation {
            background-color: #ecf0f1;
            padding: 15px;
            position: sticky;
            top: 0;
            z-index: 100;
            border-bottom: 2px solid #bdc3c7;
        }
        .nav-links {
            display: flex;
            flex-wrap: wrap;
            gap: 10px;
            justify-content: center;
        }
        .nav-links a {
            text-decoration: none;
            color: #2c3e50;
            padding: 8px 16px;
            background-color: white;
            border-radius: 5px;
            transition: all 0.3s;
            font-size: 14px;
        }
        .nav-links a:hover {
            background-color: #3498db;
            color: white;
            transform: translateY(-2px);
        }
        
        .content { padding: 30px; }
        
        .summary-dashboard {
            display: grid;
            grid-template-columns: repeat(auto-fit, minmax(200px, 1fr));
            gap: 20px;
            margin-bottom: 30px;
        }
        .summary-card {
            background: linear-gradient(135deg, #667eea 0%, #764ba2 100%);
            color: white;
            padding: 20px;
            border-radius: 10px;
            text-align: center;
            box-shadow: 0 4px 6px rgba(0,0,0,0.1);
            transition: transform 0.3s;
        }
        .summary-card:hover {
            transform: translateY(-5px);
            box-shadow: 0 6px 12px rgba(0,0,0,0.2);
        }
        .summary-value {
            font-size: 36px;
            font-weight: bold;
            margin: 10px 0;
        }
        .summary-label {
            font-size: 14px;
            opacity: 0.9;
            text-transform: uppercase;
            letter-spacing: 1px;
        }
        .summary-card.warning { background: linear-gradient(135deg, #f39c12 0%, #e67e22 100%); }
        .summary-card.success { background: linear-gradient(135deg, #2ecc71 0%, #27ae60 100%); }
        .summary-card.danger { background: linear-gradient(135deg, #e74c3c 0%, #c0392b 100%); }
        .summary-card.info { background: linear-gradient(135deg, #3498db 0%, #2980b9 100%); }
        
        .section {
            background-color: white;
            margin: 30px 0;
            padding: 25px;
            border-radius: 10px;
            box-shadow: 0 2px 10px rgba(0,0,0,0.1);
        }
        .section h2 {
            color: #2c3e50;
            border-bottom: 3px solid #3498db;
            padding-bottom: 10px;
            margin-top: 0;
            font-size: 24px;
        }
        .section h3 {
            color: #34495e;
            margin-top: 20px;
            font-size: 18px;
        }
        
        .alert {
            padding: 15px 20px;
            border-radius: 5px;
            margin: 15px 0;
            border-left: 5px solid;
        }
        .alert-warning {
            background-color: #fff3cd;
            border-color: #ffc107;
            color: #856404;
        }
        .alert-danger {
            background-color: #f8d7da;
            border-color: #dc3545;
            color: #721c24;
        }
        .alert-info {
            background-color: #d1ecf1;
            border-color: #17a2b8;
            color: #0c5460;
        }
        .alert-success {
            background-color: #d4edda;
            border-color: #28a745;
            color: #155724;
        }
        
        .table-container {
            overflow-x: auto;
            margin: 20px 0;
        }
        table {
            border-collapse: collapse;
            width: 100%;
            font-size: 14px;
        }
        th {
            background-color: #34495e;
            color: white;
            padding: 12px;
            text-align: left;
            font-weight: 600;
            position: sticky;
            top: 0;
            z-index: 10;
        }
        td {
            padding: 10px 12px;
            border-bottom: 1px solid #ecf0f1;
        }
        tr:hover {
            background-color: #f8f9fa;
        }
        tr:nth-child(even) {
            background-color: #fcfcfc;
        }
        
        .badge {
            display: inline-block;
            padding: 4px 10px;
            border-radius: 12px;
            font-size: 12px;
            font-weight: 600;
            text-transform: uppercase;
        }
        .badge-success { background-color: #d4edda; color: #155724; }
        .badge-warning { background-color: #fff3cd; color: #856404; }
        .badge-danger { background-color: #f8d7da; color: #721c24; }
        .badge-info { background-color: #d1ecf1; color: #0c5460; }
        .badge-secondary { background-color: #e2e3e5; color: #383d41; }
        
        .utilization-bar {
            height: 20px;
            background-color: #ecf0f1;
            border-radius: 10px;
            overflow: hidden;
            position: relative;
        }
        .utilization-fill {
            height: 100%;
            transition: width 0.3s;
            display: flex;
            align-items: center;
            justify-content: center;
            color: white;
            font-size: 11px;
            font-weight: bold;
        }
        .util-low { background: linear-gradient(90deg, #2ecc71, #27ae60); }
        .util-medium { background: linear-gradient(90deg, #f39c12, #e67e22); }
        .util-high { background: linear-gradient(90deg, #e74c3c, #c0392b); }
        
        .footer {
            text-align: center;
            padding: 20px;
            background-color: #ecf0f1;
            color: #7f8c8d;
            font-size: 12px;
        }
        
        .status-icon {
            display: inline-block;
            width: 10px;
            height: 10px;
            border-radius: 50%;
            margin-right: 5px;
        }
        .status-running { background-color: #2ecc71; }
        .status-stopped { background-color: #e74c3c; }
        .status-suspended { background-color: #f39c12; }
        
        .stat-grid {
            display: grid;
            grid-template-columns: repeat(auto-fit, minmax(150px, 1fr));
            gap: 15px;
            margin: 20px 0;
        }
        .stat-item {
            background-color: #f8f9fa;
            padding: 15px;
            border-radius: 8px;
            text-align: center;
            border-left: 4px solid #3498db;
        }
        .stat-number {
            font-size: 24px;
            font-weight: bold;
            color: #2c3e50;
        }
        .stat-label {
            font-size: 12px;
            color: #7f8c8d;
            margin-top: 5px;
        }
        
        @media print {
            .navigation { display: none; }
            .section { page-break-inside: avoid; }
        }
        
        @media (max-width: 768px) {
            .summary-dashboard { grid-template-columns: 1fr; }
            .content { padding: 15px; }
            table { font-size: 12px; }
            th, td { padding: 8px; }
        }
    </style>
</head>
<body>
    <div class="container">
        <div class="header">
            <h1>🖥️ vSphere VM Inventory Report</h1>
            <div class="header-info">
                <strong>vCenter Server:</strong> $vCenterServer<br>
                <strong>Generated:</strong> $(Get-Date -Format "yyyy-MM-dd HH:mm:ss")<br>
                <strong>Collection Duration:</strong> $((Get-Date) - $script:StartTime)
            </div>
        </div>
        
        <div class="navigation">
            <div class="nav-links">
                <a href="#summary">📊 Summary</a>
                <a href="#health">🏥 Health Status</a>
                <a href="#datastores">💾 Datastores</a>
                <a href="#vms">🖥️ Virtual Machines</a>
                <a href="#top-consumers">📈 Top Consumers</a>
                <a href="#vm-disks">💿 VM Disks</a>
                <a href="#relationships">🔗 Relationships</a>
                <a href="#log">📝 Collection Log</a>
            </div>
        </div>
        
        <div class="content">
            <!-- Executive Summary Dashboard -->
            <div id="summary" class="section">
                <h2>📊 Executive Summary</h2>
                <div class="summary-dashboard">
                    <div class="summary-card info">
                        <div class="summary-label">Total VMs</div>
                        <div class="summary-value">$totalVMs</div>
                    </div>
                    <div class="summary-card success">
                        <div class="summary-label">Powered On</div>
                        <div class="summary-value">$poweredOnVMs</div>
                    </div>
                    <div class="summary-card warning">
                        <div class="summary-label">Powered Off</div>
                        <div class="summary-value">$poweredOffVMs</div>
                    </div>
                    <div class="summary-card info">
                        <div class="summary-label">Total Datastores</div>
                        <div class="summary-value">$totalDatastores</div>
                    </div>
                    <div class="summary-card">
                        <div class="summary-label">Total Capacity</div>
                        <div class="summary-value">$([Math]::Round($totalDatastoreCapacity, 0)) GB</div>
                    </div>
                    <div class="summary-card warning">
                        <div class="summary-label">Used Space</div>
                        <div class="summary-value">$([Math]::Round($totalDatastoreUsed, 0)) GB</div>
                    </div>
                    <div class="summary-card success">
                        <div class="summary-label">Free Space</div>
                        <div class="summary-value">$([Math]::Round($totalDatastoreFree, 0)) GB</div>
                    </div>
                    <div class="summary-card info">
                        <div class="summary-label">Avg Utilization</div>
                        <div class="summary-value">$avgDatastoreUtilization%</div>
                    </div>
                </div>
                
                <div class="stat-grid">
                    <div class="stat-item">
                        <div class="stat-number">$totalCPUs</div>
                        <div class="stat-label">Total vCPUs</div>
                    </div>
                    <div class="stat-item">
                        <div class="stat-number">$([Math]::Round($totalMemoryGB, 0))</div>
                        <div class="stat-label">Total Memory (GB)</div>
                    </div>
                    <div class="stat-item">
                        <div class="stat-number">$([Math]::Round($totalVMDiskSize, 0))</div>
                        <div class="stat-label">Total VM Disks (GB)</div>
                    </div>
                    <div class="stat-item">
                        <div class="stat-number">$($script:VMDiskData.Count)</div>
                        <div class="stat-label">Total Disk Count</div>
                    </div>
                </div>
            </div>
            
            <!-- Health Status Section -->
            <div id="health" class="section">
                <h2>🏥 Health Status & Alerts</h2>
"@

        # Add alerts for high utilization datastores
        if ($highUtilizationDatastores.Count -gt 0) {
            $html += @"
                <div class="alert alert-danger">
                    <strong>⚠️ Warning:</strong> $($highUtilizationDatastores.Count) datastore(s) are over 80% capacity and may require attention.
                </div>
"@
        } else {
            $html += @"
                <div class="alert alert-success">
                    <strong>✓ Good:</strong> All datastores are below 80% capacity.
                </div>
"@
        }
        
        # Add alerts for VMs without tools
        if ($vmsWithoutTools.Count -gt 0) {
            $html += @"
                <div class="alert alert-warning">
                    <strong>⚠️ Notice:</strong> $($vmsWithoutTools.Count) VM(s) have VMware Tools issues (not running or outdated).
                </div>
"@
        } else {
            $html += @"
                <div class="alert alert-success">
                    <strong>✓ Good:</strong> All VMs have VMware Tools running and current.
                </div>
"@
        }
        
        $html += @"
            </div>
            
            <!-- Datastore Inventory Section -->
            <div id="datastores" class="section">
                <h2>💾 Datastore Inventory</h2>
                <div class="table-container">
                    <table>
                        <thead>
                            <tr>
                                <th>Name</th>
                                <th>Type</th>
                                <th>Capacity (GB)</th>
                                <th>Used (GB)</th>
                                <th>Free (GB)</th>
                                <th>Utilization</th>
                                <th>State</th>
                                <th>VMs</th>
                            </tr>
                        </thead>
                        <tbody>
"@

        foreach ($datastore in ($script:DatastoreData | Sort-Object UtilizationPercent -Descending)) {
            $utilClass = if ($datastore.UtilizationPercent -gt 80) { 'util-high' } 
                        elseif ($datastore.UtilizationPercent -gt 60) { 'util-medium' } 
                        else { 'util-low' }
            
            $stateBadge = if ($datastore.Accessible) { 
                '<span class="badge badge-success">Accessible</span>' 
            } else { 
                '<span class="badge badge-danger">Inaccessible</span>' 
            }
            
            $html += @"
                            <tr>
                                <td><strong>$($datastore.Name)</strong></td>
                                <td>$($datastore.Type)</td>
                                <td>$($datastore.CapacityGB)</td>
                                <td>$($datastore.UsedSpaceGB)</td>
                                <td>$($datastore.FreeSpaceGB)</td>
                                <td>
                                    <div class="utilization-bar">
                                        <div class="utilization-fill $utilClass" style="width: $($datastore.UtilizationPercent)%">
                                            $($datastore.UtilizationPercent)%
                                        </div>
                                    </div>
                                </td>
                                <td>$stateBadge</td>
                                <td>$($datastore.VMs.Count)</td>
                            </tr>
"@
        }
        
        $html += @"
                        </tbody>
                    </table>
                </div>
            </div>
            
            <!-- VM Inventory Section -->
            <div id="vms" class="section">
                <h2>🖥️ Virtual Machine Inventory</h2>
                <div class="table-container">
                    <table>
                        <thead>
                            <tr>
                                <th>Name</th>
                                <th>Power State</th>
                                <th>Guest OS</th>
                                <th>Tools</th>
                                <th>CPU</th>
                                <th>Memory (GB)</th>
                                <th>Provisioned (GB)</th>
                                <th>Used (GB)</th>
                                <th>Host</th>
                                <th>IP Address</th>
                            </tr>
                        </thead>
                        <tbody>
"@

        foreach ($vm in ($script:VMData | Sort-Object Name)) {
            $powerIcon = switch ($vm.PowerState) {
                'PoweredOn' { '<span class="status-icon status-running"></span>' }
                'PoweredOff' { '<span class="status-icon status-stopped"></span>' }
                default { '<span class="status-icon status-suspended"></span>' }
            }
            
            $toolsBadge = switch ($vm.ToolsStatus) {
                'guestToolsRunning' { '<span class="badge badge-success">Running</span>' }
                'guestToolsCurrent' { '<span class="badge badge-success">Current</span>' }
                'guestToolsNotRunning' { '<span class="badge badge-danger">Not Running</span>' }
                'guestToolsNeedUpgrade' { '<span class="badge badge-warning">Needs Upgrade</span>' }
                default { '<span class="badge badge-secondary">Unknown</span>' }
            }
            
            $html += @"
                            <tr>
                                <td><strong>$($vm.Name)</strong></td>
                                <td>$powerIcon $($vm.PowerState)</td>
                                <td>$($vm.GuestOS)</td>
                                <td>$toolsBadge</td>
                                <td>$($vm.NumCPU)</td>
                                <td>$($vm.MemoryGB)</td>
                                <td>$($vm.ProvisionedSpaceGB)</td>
                                <td>$($vm.UsedSpaceGB)</td>
                                <td>$($vm.Host)</td>
                                <td>$($vm.IPAddress)</td>
                            </tr>
"@
        }
        
        $html += @"
                        </tbody>
                    </table>
                </div>
            </div>
            
            <!-- Top Consumers Section -->
            <div id="top-consumers" class="section">
                <h2>📈 Top Resource Consumers</h2>
                
                <h3>Top 10 Largest VMs by Provisioned Space</h3>
                <div class="table-container">
                    <table>
                        <thead>
                            <tr>
                                <th>Rank</th>
                                <th>VM Name</th>
                                <th>Provisioned Space (GB)</th>
                                <th>Used Space (GB)</th>
                                <th>Power State</th>
                            </tr>
                        </thead>
                        <tbody>
"@

        $rank = 1
        foreach ($vm in $top10LargestVMs) {
            $html += @"
                            <tr>
                                <td><strong>#$rank</strong></td>
                                <td>$($vm.Name)</td>
                                <td>$($vm.ProvisionedSpaceGB)</td>
                                <td>$($vm.UsedSpaceGB)</td>
                                <td>$($vm.PowerState)</td>
                            </tr>
"@
            $rank++
        }
        
        $html += @"
                        </tbody>
                    </table>
                </div>
                
                <h3>Top 10 Largest Datastores</h3>
                <div class="table-container">
                    <table>
                        <thead>
                            <tr>
                                <th>Rank</th>
                                <th>Datastore Name</th>
                                <th>Capacity (GB)</th>
                                <th>Used (GB)</th>
                                <th>Free (GB)</th>
                                <th>Utilization %</th>
                            </tr>
                        </thead>
                        <tbody>
"@

        $rank = 1
        foreach ($ds in $top10LargestDatastores) {
            $html += @"
                            <tr>
                                <td><strong>#$rank</strong></td>
                                <td>$($ds.Name)</td>
                                <td>$($ds.CapacityGB)</td>
                                <td>$($ds.UsedSpaceGB)</td>
                                <td>$($ds.FreeSpaceGB)</td>
                                <td>$($ds.UtilizationPercent)%</td>
                            </tr>
"@
            $rank++
        }
        
        $html += @"
                        </tbody>
                    </table>
                </div>
            </div>
            
            <!-- VM Disk Details Section -->
            <div id="vm-disks" class="section">
                <h2>💿 VM Disk Details</h2>
                <div class="table-container">
                    <table>
                        <thead>
                            <tr>
                                <th>VM Name</th>
                                <th>Disk Name</th>
                                <th>Datastore</th>
                                <th>Size (GB)</th>
                                <th>Format</th>
                                <th>Type</th>
                                <th>Controller</th>
                            </tr>
                        </thead>
                        <tbody>
"@

        foreach ($disk in ($script:VMDiskData | Sort-Object VMName, DiskName)) {
            $html += @"
                            <tr>
                                <td>$($disk.VMName)</td>
                                <td>$($disk.DiskName)</td>
                                <td>$($disk.DatastoreName)</td>
                                <td>$($disk.CapacityGB)</td>
                                <td>$($disk.StorageFormat)</td>
                                <td>$($disk.DiskType)</td>
                                <td>$($disk.Controller)</td>
                            </tr>
"@
        }
        
        $html += @"
                        </tbody>
                    </table>
                </div>
            </div>
            
            <!-- VM-Datastore Relationships Section -->
            <div id="relationships" class="section">
                <h2>🔗 VM-Datastore Relationships</h2>
                <div class="table-container">
                    <table>
                        <thead>
                            <tr>
                                <th>VM Name</th>
                                <th>Datastore</th>
                                <th>Disk Name</th>
                                <th>Disk Size (GB)</th>
                                <th>VM Total Provisioned (GB)</th>
                                <th>Host</th>
                            </tr>
                        </thead>
                        <tbody>
"@

        foreach ($rel in ($script:VMToDatastoreData | Sort-Object VMName, DatastoreName)) {
            $html += @"
                            <tr>
                                <td>$($rel.VMName)</td>
                                <td>$($rel.DatastoreName)</td>
                                <td>$($rel.DiskName)</td>
                                <td>$($rel.DiskSizeGB)</td>
                                <td>$($rel.VMTotalProvisionedGB)</td>
                                <td>$($rel.VMHost)</td>
                            </tr>
"@
        }
        
        $html += @"
                        </tbody>
                    </table>
                </div>
            </div>
            
            <!-- Collection Log Section -->
            <div id="log" class="section">
                <h2>📝 Collection Log</h2>
                <div class="table-container">
                    <table>
                        <thead>
                            <tr>
                                <th>Timestamp</th>
                                <th>Level</th>
                                <th>Message</th>
                            </tr>
                        </thead>
                        <tbody>
"@

        foreach ($logEntry in $script:LogEntries) {
            $badgeClass = switch ($logEntry.Level) {
                'ERROR' { 'badge-danger' }
                'WARNING' { 'badge-warning' }
                'SUCCESS' { 'badge-success' }
                default { 'badge-info' }
            }
            
            $html += @"
                            <tr>
                                <td>$($logEntry.Timestamp)</td>
                                <td><span class="badge $badgeClass">$($logEntry.Level)</span></td>
                                <td>$($logEntry.Message)</td>
                            </tr>
"@
        }
        
        $html += @"
                        </tbody>
                    </table>
                </div>
            </div>
        </div>
        
        <div class="footer">
            <p><strong>vSphere VM Inventory Collection Script - Enhanced Edition</strong></p>
            <p>Report generated on $(Get-Date -Format "yyyy-MM-dd HH:mm:ss") | Total execution time: $((Get-Date) - $script:StartTime)</p>
            <p>© $(Get-Date -Format "yyyy") | For internal use only</p>
        </div>
    </div>
</body>
</html>
"@

        $html | Out-File -FilePath $htmlFile -Encoding UTF8
        Write-Log "Enhanced HTML report saved: $htmlFile" -Level 'SUCCESS'
        
        # Open report in default browser
        try {
            Start-Process $htmlFile
            Write-Log "Opening report in default browser" -Level 'INFO'
        } catch {
            Write-Log "Could not open report automatically: $($_.Exception.Message)" -Level 'WARNING'
        }
        
    } catch {
        Write-Log "Failed to generate enhanced HTML report: $($_.Exception.Message)" -Level 'ERROR'
    }
}

#endregion REPORT GENERATION FUNCTIONS

#region MAIN SCRIPT EXECUTION

try {
    # Display script header
    Write-Host ""
    Write-Host "============================================================" -ForegroundColor Green
    Write-Host "   vSphere VM Inventory Collection Script - Enhanced" -ForegroundColor Green
    Write-Host "============================================================" -ForegroundColor Green
    Write-Host "Started: $(Get-Date -Format "yyyy-MM-dd HH:mm:ss")" -ForegroundColor Yellow
    Write-Host "vCenter Server: $vCenterServer" -ForegroundColor Cyan
    Write-Host "Output Path: $OutputPath" -ForegroundColor Cyan
    Write-Host "Report Formats: $($ReportFormats -join ', ')" -ForegroundColor Cyan
    if ($MinimalMode) {
        Write-Host "Minimal Mode: Enabled (avoids call depth overflow)" -ForegroundColor Yellow
    }
    Write-Host "============================================================" -ForegroundColor Green
    Write-Host ""
    
    Write-Log "Script execution started" -Level 'INFO'
    
    # Check PowerCLI module
    if (-not (Test-PowerCLIModule)) {
        throw "PowerCLI module is required but not available"
    }
    
    # Connect to vCenter
    $connection = Connect-vCenterServer -Server $vCenterServer -Cred $Credential
    
    # Collect datastore inventory
    Get-DatastoreInventory -Filter $DatastoreFilter
    
    # Collect VM inventory
    Get-VMInventory -Filter $VMFilter
    
    # Generate reports
    Write-ScriptProgress -Activity "Generating Reports" -Status "Creating reports..." -PercentComplete 90
    
    foreach ($format in $ReportFormats) {
        switch ($format) {
            'CSV' { Export-CSVReport -Path $OutputPath }
            'HTML' { Export-EnhancedHTMLReport -Path $OutputPath }
        }
    }
    
    Write-ScriptProgress -Activity "Generating Reports" -Status "Completed" -PercentComplete 100
    
    # Display summary
    Write-Host ""
    Write-Host "============================================================" -ForegroundColor Green
    Write-Host "   Collection Summary" -ForegroundColor Green
    Write-Host "============================================================" -ForegroundColor Green
    Write-Host "VMs Processed: $($script:VMData.Count)" -ForegroundColor Cyan
    Write-Host "Datastores Processed: $($script:DatastoreData.Count)" -ForegroundColor Cyan
    Write-Host "VM Disks Processed: $($script:VMDiskData.Count)" -ForegroundColor Cyan
    Write-Host "VM-Datastore Relationships: $($script:VMToDatastoreData.Count)" -ForegroundColor Cyan
    Write-Host "Execution Time: $((Get-Date) - $script:StartTime)" -ForegroundColor Yellow
    Write-Host "============================================================" -ForegroundColor Green
    Write-Host ""
    
    Write-Log "Script execution completed successfully" -Level 'SUCCESS'
    
} catch {
    Write-Log "Script execution failed: $($_.Exception.Message)" -Level 'ERROR'
    Write-Host ""
    Write-Host "============================================================" -ForegroundColor Red
    Write-Host "Script execution failed. Check the log file for details:" -ForegroundColor Red
    Write-Host "$logFile" -ForegroundColor Yellow
    Write-Host "============================================================" -ForegroundColor Red
    Write-Host ""
    exit 1
} finally {
    # Disconnect from vCenter
    try {
        if ($connection) {
            Disconnect-VIServer -Server $connection -Confirm:$false -ErrorAction SilentlyContinue
            Write-Log "Disconnected from vCenter Server" -Level 'INFO'
        }
    } catch {
        Write-Log "Failed to disconnect from vCenter Server: $($_.Exception.Message)" -Level 'WARNING'
    }
    
    # Clear progress
    Write-Progress -Activity "vSphere VM Inventory Collection" -Status "Completed" -Completed
}

#endregion MAIN SCRIPT EXECUTION