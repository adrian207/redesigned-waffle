# vSphere Environment Inventory Script (PowerCLI Version)
# This script uses PowerCLI instead of REST API as a workaround for REST API 503 issues
# Requirements: PowerShell 5.1+ and VMware.PowerCLI module

param(
    [Parameter(Mandatory=$true)]
    [string]$vCenterServer,
    
    [Parameter(Mandatory=$false)]
    [string]$OutputPath = ".\vSphere-Inventory-$(Get-Date -Format 'yyyy-MM-dd-HHmm')",
    
    [Parameter(Mandatory=$false)]
    [PSCredential]$Credential,
    
    [Parameter(Mandatory=$false)]
    [switch]$IgnoreCertificateErrors
)

# Check if PowerCLI is installed
try {
    Import-Module VMware.PowerCLI -ErrorAction Stop
    Write-Host "PowerCLI module loaded successfully" -ForegroundColor Green
} catch {
    Write-Error "VMware PowerCLI module not found. Install it with: Install-Module -Name VMware.PowerCLI -Scope CurrentUser"
    exit 1
}

# Suppress certificate warnings if requested
if ($IgnoreCertificateErrors) {
    Set-PowerCLIConfiguration -InvalidCertificateAction Ignore -Confirm:$false | Out-Null
}

# Suppress deprecation warnings
Set-PowerCLIConfiguration -DisplayDeprecationWarnings $false -Confirm:$false | Out-Null

# Function to generate HTML report
function Generate-HTMLReport {
    param(
        [array]$InventoryData,
        [string]$OutputPath
    )
    
    $htmlPath = "$OutputPath.html"
    
    # Calculate totals
    $totalVMs = $InventoryData.Count
    $totalCPUs = ($InventoryData | Measure-Object 'Number of CPUs' -Sum).Sum
    $totalRAM = ($InventoryData | Measure-Object 'RAM (GB)' -Sum).Sum
    $totalStorage = ($InventoryData | Measure-Object 'Total Storage Capacity (GB)' -Sum).Sum
    
    # Generate HTML content
    $html = @"
<!DOCTYPE html>
<html>
<head>
    <title>vSphere VM Inventory Report</title>
    <style>
        body { font-family: Arial, sans-serif; margin: 20px; background-color: #f5f5f5; }
        .header { background-color: #2c3e50; color: white; padding: 20px; border-radius: 5px; margin-bottom: 20px; }
        .summary { background-color: #ecf0f1; padding: 15px; border-radius: 5px; margin-bottom: 20px; }
        .summary h3 { margin-top: 0; color: #2c3e50; }
        .summary-item { display: inline-block; margin-right: 30px; font-weight: bold; }
        table { width: 100%; border-collapse: collapse; background-color: white; border-radius: 5px; overflow: hidden; box-shadow: 0 2px 5px rgba(0,0,0,0.1); }
        th { background-color: #34495e; color: white; padding: 12px; text-align: left; font-weight: bold; }
        td { padding: 10px; border-bottom: 1px solid #ddd; }
        tr:nth-child(even) { background-color: #f8f9fa; }
        tr:hover { background-color: #e8f4f8; }
        .power-on { color: #27ae60; font-weight: bold; }
        .power-off { color: #e74c3c; font-weight: bold; }
        .footer { text-align: center; margin-top: 20px; color: #7f8c8d; font-size: 12px; }
    </style>
</head>
<body>
    <div class="header">
        <h1>vSphere VM Inventory Report</h1>
        <p>Generated on: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')</p>
        <p>vCenter Server: $vCenterServer</p>
    </div>
    
    <div class="summary">
        <h3>Summary</h3>
        <div class="summary-item">Total VMs: $totalVMs</div>
        <div class="summary-item">Total CPUs: $totalCPUs</div>
        <div class="summary-item">Total RAM: $([math]::Round($totalRAM, 2)) GB</div>
        <div class="summary-item">Total Storage: $([math]::Round($totalStorage, 2)) GB</div>
    </div>
    
    <table>
        <thead>
            <tr>
                <th>Server Name</th>
                <th>CPUs</th>
                <th>RAM (GB)</th>
                <th>Disks</th>
                <th>Storage (GB)</th>
                <th>Power State</th>
                <th>Guest OS</th>
                <th>Tools Status</th>
                <th>Tools Version</th>
                <th>Host</th>
                <th>Cluster</th>
                <th>Datastores</th>
                <th>IP Addresses</th>
            </tr>
        </thead>
        <tbody>
"@

    foreach ($item in $InventoryData) {
        $powerClass = if ($item.'Power State' -eq 'PoweredOn') { 'power-on' } elseif ($item.'Power State' -eq 'PoweredOff') { 'power-off' } else { '' }
        
        $html += @"
            <tr>
                <td>$($item.'Server Name')</td>
                <td>$($item.'Number of CPUs')</td>
                <td>$($item.'RAM (GB)')</td>
                <td>$($item.'Number of Disks')</td>
                <td>$($item.'Total Storage Capacity (GB)')</td>
                <td class="$powerClass">$($item.'Power State')</td>
                <td>$($item.'Guest OS')</td>
                <td>$($item.'VMware Tools Status')</td>
                <td>$($item.'VMware Tools Version')</td>
                <td>$($item.'Host')</td>
                <td>$($item.'Cluster')</td>
                <td>$($item.'Datastore(s)')</td>
                <td>$($item.'IPv4 Addresses')</td>
            </tr>
"@
    }
    
    $html += @"
        </tbody>
    </table>
    
    <div class="footer">
        <p>Report generated by vSphere PowerCLI Inventory Script</p>
    </div>
</body>
</html>
"@
    
    $html | Out-File -FilePath $htmlPath -Encoding UTF8
    Write-Host "HTML report generated: $htmlPath" -ForegroundColor Green
}

# Main script execution
try {
    Write-Host "`nvSphere PowerCLI Inventory Script" -ForegroundColor Green
    Write-Host "===================================" -ForegroundColor Green
    
    # Connect to vCenter
    Write-Host "Connecting to vCenter Server: $vCenterServer" -ForegroundColor Yellow
    
    if ($Credential) {
        $connection = Connect-VIServer -Server $vCenterServer -Credential $Credential -ErrorAction Stop
    } else {
        $connection = Connect-VIServer -Server $vCenterServer -ErrorAction Stop
    }
    
    Write-Host "Successfully connected to vCenter" -ForegroundColor Green
    
    # Get all VMs
    Write-Host "Retrieving VM inventory..." -ForegroundColor Yellow
    $vms = Get-VM | Sort-Object Name
    
    $totalVMs = $vms.Count
    $currentVM = 0
    
    Write-Host "Found $totalVMs VMs to process" -ForegroundColor Green
    
    # Initialize array to store inventory data
    $inventoryData = @()
    $startTime = Get-Date
    
    foreach ($vm in $vms) {
        $currentVM++
        Write-Progress -Activity "Processing VMs" -Status "Processing $($vm.Name)" -PercentComplete (($currentVM / $totalVMs) * 100)
        
        try {
            # Get VM guest information
            $vmGuest = $vm.Guest
            
            # Get VM view for additional details
            $vmView = $vm | Get-View
            
            # Get host information
            $vmHost = $vm.VMHost
            
            # Get cluster information
            $cluster = Get-Cluster -VM $vm -ErrorAction SilentlyContinue
            
            # Get datastore information
            $datastores = $vm | Get-Datastore
            
            # Process disk information
            $hardDisks = $vm | Get-HardDisk
            $totalStorageGB = ($hardDisks | Measure-Object -Property CapacityGB -Sum).Sum
            
            # Get IP addresses (filter out link-local)
            $ipAddresses = $vmGuest.IPAddress | Where-Object { 
                $_ -match '^\d+\.\d+\.\d+\.\d+$' -and $_ -notmatch '^169\.254\.'
            }
            
            # Create inventory object
            $inventoryItem = [PSCustomObject]@{
                'Server Name' = $vm.Name
                'Number of CPUs' = $vm.NumCpu
                'RAM (GB)' = [math]::Round($vm.MemoryGB, 2)
                'Number of Disks' = $hardDisks.Count
                'Total Storage Capacity (GB)' = [math]::Round($totalStorageGB, 2)
                'Disk Details' = ($hardDisks | ForEach-Object { "$($_.Name): $([math]::Round($_.CapacityGB, 2))GB" }) -join "; "
                'IPv4 Addresses' = if ($ipAddresses) { ($ipAddresses -join "; ") } else { "N/A" }
                'Power State' = $vm.PowerState
                'Guest OS' = $vm.Guest.OSFullName
                'VMware Tools Status' = $vm.Guest.ExtensionData.ToolsStatus
                'VMware Tools Version' = $vm.Guest.ToolsVersion
                'Host' = $vmHost.Name
                'Cluster' = if ($cluster) { $cluster.Name } else { "N/A" }
                'Datastore(s)' = ($datastores.Name -join "; ")
                'Notes' = $vm.Notes
                'Folder' = $vm.Folder.Name
                'Resource Pool' = $vm.ResourcePool.Name
            }
            
            $inventoryData += $inventoryItem
            
        } catch {
            Write-Warning "Error processing VM $($vm.Name): $($_.Exception.Message)"
        }
    }
    
    Write-Progress -Activity "Processing VMs" -Completed
    
    $endTime = Get-Date
    $duration = $endTime - $startTime
    
    # Export to CSV
    $csvPath = "$OutputPath.csv"
    Write-Host "Exporting inventory to CSV: $csvPath" -ForegroundColor Yellow
    $inventoryData | Export-Csv -Path $csvPath -NoTypeInformation -Encoding UTF8
    
    # Generate HTML report
    Write-Host "Generating HTML report..." -ForegroundColor Yellow
    Generate-HTMLReport -InventoryData $inventoryData -OutputPath $OutputPath
    
    # Display summary
    Write-Host "`n==================================================" -ForegroundColor Green
    Write-Host "Inventory Summary" -ForegroundColor Green
    Write-Host "==================================================" -ForegroundColor Green
    Write-Host "Total VMs processed: $totalVMs" -ForegroundColor White
    Write-Host "Total CPUs: $(($inventoryData | Measure-Object 'Number of CPUs' -Sum).Sum)" -ForegroundColor White
    Write-Host "Total RAM (GB): $([math]::Round(($inventoryData | Measure-Object 'RAM (GB)' -Sum).Sum, 2))" -ForegroundColor White
    Write-Host "Total Storage (GB): $([math]::Round(($inventoryData | Measure-Object 'Total Storage Capacity (GB)' -Sum).Sum, 2))" -ForegroundColor White
    Write-Host "`nExecution time: $($duration.Minutes)m $($duration.Seconds)s" -ForegroundColor White
    Write-Host "`nOutput Files:" -ForegroundColor Cyan
    Write-Host "CSV file: $csvPath" -ForegroundColor White
    Write-Host "HTML file: $OutputPath.html" -ForegroundColor White
    Write-Host "`n==================================================" -ForegroundColor Green
    Write-Host "Inventory export completed successfully!" -ForegroundColor Green
    Write-Host "==================================================" -ForegroundColor Green
    
} catch {
    Write-Error "Script execution failed: $($_.Exception.Message)"
    Write-Host "`nError Details:" -ForegroundColor Red
    Write-Host $_.Exception.Message -ForegroundColor Red
    Write-Host $_.ScriptStackTrace -ForegroundColor Red
    exit 1
} finally {
    # Disconnect from vCenter
    if ($connection) {
        Disconnect-VIServer -Server $vCenterServer -Confirm:$false -ErrorAction SilentlyContinue
        Write-Host "Disconnected from vCenter" -ForegroundColor Yellow
    }
}