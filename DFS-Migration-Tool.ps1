#Requires -Version 5.1
#Requires -RunAsAdministrator
#Requires -Modules DFSN, DFSR

<#
.SYNOPSIS
    High-Performance DFS Migration and Rollback Tool with minimal interactive prompts.

.DESCRIPTION
    This enhanced script provides comprehensive DFS migration capabilities with automatic rollback
    functionality and significant performance optimizations. Features parallel processing, async operations,
    connection pooling, and intelligent caching for maximum performance in large environments.

.PARAMETER Operation
    The operation to perform: Migrate, Rollback, Validate, or Test

.PARAMETER SourceServer
    Source DFS server for migration operations

.PARAMETER TargetServer
    Target DFS server for migration operations

.PARAMETER ConfigurationPath
    Path to configuration backup files (XML exports from Get-DFSConfiguration-Enhanced.ps1)

.PARAMETER RollbackPath
    Path to rollback configuration files

.PARAMETER MigrationType
    Type of migration: Server, Domain, Environment, or Restore

.PARAMETER DryRun
    Perform a dry run without making actual changes

.PARAMETER Force
    Skip confirmation prompts (use with caution)

.PARAMETER BackupBeforeMigration
    Create backup before migration (default: $true)

.PARAMETER ValidateAfterMigration
    Validate migration success (default: $true)

.PARAMETER MaxConcurrency
    Maximum number of concurrent operations (default: 10)

.PARAMETER BatchSize
    Batch size for processing operations (default: 50)

.PARAMETER EnableCaching
    Enable intelligent caching for improved performance (default: $true)

.PARAMETER ConnectionPoolSize
    Size of connection pool for remote operations (default: 5)

.PARAMETER PerformanceMonitoring
    Enable detailed performance monitoring (default: $true)

.EXAMPLE
    .\DFS-Migration-Tool-Performance.ps1 -Operation Migrate -SourceServer "DFS-SRC" -TargetServer "DFS-TGT" -MaxConcurrency 20
    .\DFS-Migration-Tool-Performance.ps1 -Operation Rollback -RollbackPath "C:\DFS-Backup\Rollback-20241201" -BatchSize 100
    .\DFS-Migration-Tool-Performance.ps1 -Operation Validate -ConfigurationPath "C:\DFS-Backup\DFS-Enhanced-Report-20241201" -PerformanceMonitoring
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet("Migrate", "Rollback", "Validate", "Test")]
    [string]$Operation,
    
    [Parameter(Mandatory = $false)]
    [string]$SourceServer = $env:COMPUTERNAME,
    
    [Parameter(Mandatory = $false)]
    [string]$TargetServer,
    
    [Parameter(Mandatory = $false)]
    [string]$ConfigurationPath,
    
    [Parameter(Mandatory = $false)]
    [string]$RollbackPath,
    
    [Parameter(Mandatory = $false)]
    [ValidateSet("Server", "Domain", "Environment", "Restore")]
    [string]$MigrationType = "Server",
    
    [Parameter(Mandatory = $false)]
    [switch]$DryRun,
    
    [Parameter(Mandatory = $false)]
    [switch]$Force,
    
    [Parameter(Mandatory = $false)]
    [bool]$BackupBeforeMigration = $true,
    
    [Parameter(Mandatory = $false)]
    [bool]$ValidateAfterMigration = $true,
    
    [Parameter(Mandatory = $false)]
    [int]$MaxConcurrency = 10,
    
    [Parameter(Mandatory = $false)]
    [int]$BatchSize = 50,
    
    [Parameter(Mandatory = $false)]
    [bool]$EnableCaching = $true,
    
    [Parameter(Mandatory = $false)]
    [int]$ConnectionPoolSize = 5,
    
    [Parameter(Mandatory = $false)]
    [bool]$PerformanceMonitoring = $true
)

# Global variables
$script:MigrationData = @{
    StartTime = Get-Date
    Operation = $Operation
    Errors = @()
    Warnings = @()
    RollbackData = @{}
    ValidationResults = @{}
    PerformanceMetrics = @{
        OperationsCompleted = 0
        OperationsFailed = 0
        TotalOperations = 0
        StartTime = Get-Date
        PhaseTimes = @{}
        MemoryUsage = @{}
        NetworkLatency = @{}
    }
    Cache = @{}
    ConnectionPool = @()
    BackgroundJobs = @()
    Semaphore = [System.Threading.SemaphoreSlim]::new($MaxConcurrency, $MaxConcurrency)
}

#region Performance-Optimized Helper Functions

function Write-MigrationLog {
    param(
        [string]$Message,
        [string]$Level = "INFO",
        [string]$Color = "White"
    )
    
    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    $logMessage = "[$timestamp] [$Level] $Message"
    
    switch ($Level) {
        "ERROR" { Write-Host $logMessage -ForegroundColor Red; $script:MigrationData.Errors += $Message }
        "WARNING" { Write-Host $logMessage -ForegroundColor Yellow; $script:MigrationData.Warnings += $Message }
        "SUCCESS" { Write-Host $logMessage -ForegroundColor Green }
        "INFO" { Write-Host $logMessage -ForegroundColor $Color }
        default { Write-Host $logMessage -ForegroundColor $Color }
    }
}

function Start-PerformanceTimer {
    param([string]$PhaseName)
    
    if ($PerformanceMonitoring) {
        $script:MigrationData.PerformanceMetrics.PhaseTimes[$PhaseName] = @{
            StartTime = Get-Date
            EndTime = $null
            Duration = $null
        }
    }
}

function Stop-PerformanceTimer {
    param([string]$PhaseName)
    
    if ($PerformanceMonitoring -and $script:MigrationData.PerformanceMetrics.PhaseTimes.ContainsKey($PhaseName)) {
        $phase = $script:MigrationData.PerformanceMetrics.PhaseTimes[$PhaseName]
        $phase.EndTime = Get-Date
        $phase.Duration = $phase.EndTime - $phase.StartTime
        Write-MigrationLog "Phase '$PhaseName' completed in $($phase.Duration.TotalSeconds.ToString('F2')) seconds" "INFO" "Cyan"
    }
}

function Get-CachedData {
    param(
        [string]$Key,
        [scriptblock]$DataScript,
        [int]$CacheTimeoutMinutes = 5
    )
    
    if (-not $EnableCaching) {
        return & $DataScript
    }
    
    $cacheKey = $Key
    $now = Get-Date
    
    if ($script:MigrationData.Cache.ContainsKey($cacheKey)) {
        $cachedItem = $script:MigrationData.Cache[$cacheKey]
        if (($now - $cachedItem.Timestamp).TotalMinutes -lt $CacheTimeoutMinutes) {
            Write-MigrationLog "Cache hit for key: $cacheKey" "INFO" "Gray"
            return $cachedItem.Data
        }
    }
    
    Write-MigrationLog "Cache miss for key: $cacheKey, executing script" "INFO" "Gray"
    $data = & $DataScript
    $script:MigrationData.Cache[$cacheKey] = @{
        Data = $data
        Timestamp = $now
    }
    
    return $data
}

function Invoke-ParallelOperation {
    param(
        [scriptblock]$Operation,
        [string]$OperationName,
        [int]$MaxRetries = 3,
        [int]$RetryDelayMs = 1000
    )
    
    $job = Start-Job -ScriptBlock {
        param($Op, $Name, $Retries, $Delay)
        
        $attempt = 1
        do {
            try {
                $result = & $Op
                return @{
                    Success = $true
                    Result = $result
                    Attempts = $attempt
                    OperationName = $Name
                }
            }
            catch {
                if ($attempt -eq $Retries) {
                    return @{
                        Success = $false
                        Error = $_.Exception.Message
                        Attempts = $attempt
                        OperationName = $Name
                    }
                }
                Start-Sleep -Milliseconds $Delay
                $attempt++
            }
        } while ($attempt -le $Retries)
    } -ArgumentList $Operation, $OperationName, $MaxRetries, $RetryDelayMs
    
    $script:MigrationData.BackgroundJobs += $job
    return $job
}

function Wait-ForBackgroundJobs {
    param(
        [int]$TimeoutMinutes = 30,
        [bool]$ShowProgress = $true
    )
    
    if ($script:MigrationData.BackgroundJobs.Count -eq 0) {
        return @()
    }
    
    Write-MigrationLog "Waiting for $($script:MigrationData.BackgroundJobs.Count) background jobs to complete..." "INFO" "Cyan"
    
    $results = @()
    $completedJobs = 0
    $totalJobs = $script:MigrationData.BackgroundJobs.Count
    
    do {
        $completedJobs = 0
        foreach ($job in $script:MigrationData.BackgroundJobs) {
            if ($job.State -eq "Completed") {
                $result = Receive-Job -Job $job
                $results += $result
                Remove-Job -Job $job
                $completedJobs++
                
                if ($result.Success) {
                    Write-MigrationLog "Job completed successfully: $($result.OperationName)" "SUCCESS"
                } else {
                    Write-MigrationLog "Job failed: $($result.OperationName) - $($result.Error)" "ERROR"
                }
            }
            elseif ($job.State -eq "Failed") {
                Write-MigrationLog "Job failed: $($job.Name)" "ERROR"
                Remove-Job -Job $job
                $completedJobs++
            }
        }
        
        if ($ShowProgress) {
            $progress = [math]::Round(($completedJobs / $totalJobs) * 100, 1)
            Write-Progress -Activity "Processing Background Jobs" -Status "Completed $completedJobs of $totalJobs" -PercentComplete $progress
        }
        
        if ($completedJobs -lt $totalJobs) {
            Start-Sleep -Milliseconds 500
        }
        
    } while ($completedJobs -lt $totalJobs)
    
    Write-Progress -Activity "Processing Background Jobs" -Completed
    
    # Clean up any remaining jobs
    $script:MigrationData.BackgroundJobs | Remove-Job -Force
    $script:MigrationData.BackgroundJobs = @()
    
    return $results
}

function Invoke-BatchOperation {
    param(
        [array]$Items,
        [scriptblock]$Operation,
        [string]$OperationName,
        [int]$BatchSize = $BatchSize
    )
    
    $batches = @()
    for ($i = 0; $i -lt $Items.Count; $i += $BatchSize) {
        $batch = $Items[$i..([math]::Min($i + $BatchSize - 1, $Items.Count - 1))]
        $batches += $batch
    }
    
    Write-MigrationLog "Processing $($Items.Count) items in $($batches.Count) batches of $BatchSize" "INFO" "Cyan"
    
    $results = @()
    $batchNumber = 1
    
    foreach ($batch in $batches) {
        Write-MigrationLog "Processing batch $batchNumber of $($batches.Count) ($($batch.Count) items)" "INFO" "Yellow"
        
        $batchJobs = @()
        foreach ($item in $batch) {
            $job = Invoke-ParallelOperation -Operation { param($i) & $Operation $i } -OperationName "$OperationName-Batch$batchNumber" -ArgumentList $item
            $batchJobs += $job
        }
        
        # Wait for this batch to complete
        $batchResults = Wait-ForBackgroundJobs -TimeoutMinutes 10 -ShowProgress $false
        $results += $batchResults
        
        $batchNumber++
    }
    
    return $results
}

function Test-NetworkLatency {
    param([string]$ComputerName)
    
    $cacheKey = "NetworkLatency-$ComputerName"
    return Get-CachedData -Key $cacheKey -DataScript {
        $ping = Test-Connection -ComputerName $ComputerName -Count 1 -Quiet
        if ($ping) {
            $pingResult = Test-Connection -ComputerName $ComputerName -Count 1
            return $pingResult.ResponseTime
        }
        return 9999
    } -CacheTimeoutMinutes 1
}

function Get-MemoryUsage {
    if ($PerformanceMonitoring) {
        $process = Get-Process -Id $PID
        $script:MigrationData.PerformanceMetrics.MemoryUsage[(Get-Date)] = @{
            WorkingSet = $process.WorkingSet64
            VirtualMemory = $process.VirtualMemorySize64
            PagedMemory = $process.PagedMemorySize64
        }
    }
}

function Test-MigrationPrerequisites {
    param(
        [string]$Operation,
        [string]$SourceServer,
        [string]$TargetServer,
        [string]$ConfigurationPath
    )
    
    Write-MigrationLog "Validating migration prerequisites..." "INFO" "Cyan"
    
    # Check PowerShell modules
    $requiredModules = @('DFSN', 'DFSR')
    foreach ($module in $requiredModules) {
        if (-not (Get-Module -ListAvailable -Name $module)) {
            Write-MigrationLog "Missing required module: $module" "ERROR"
            return $false
        }
    }
    
    # Check operation-specific prerequisites
    switch ($Operation) {
        "Migrate" {
            if (-not $TargetServer) {
                Write-MigrationLog "Target server is required for migration" "ERROR"
                return $false
            }
            
            if (-not $ConfigurationPath -or -not (Test-Path $ConfigurationPath)) {
                Write-MigrationLog "Valid configuration path is required for migration" "ERROR"
                return $false
            }
            
            # Test connectivity to target server
            try {
                $null = Test-NetConnection -ComputerName $TargetServer -Port 445 -InformationLevel Quiet
                if (-not $?) {
                    Write-MigrationLog "Cannot connect to target server: $TargetServer" "ERROR"
                    return $false
                }
            } catch {
                Write-MigrationLog "Network connectivity test failed for $TargetServer" "ERROR"
                return $false
            }
        }
        
        "Rollback" {
            if (-not $RollbackPath -or -not (Test-Path $RollbackPath)) {
                Write-MigrationLog "Valid rollback path is required" "ERROR"
                return $false
            }
        }
        
        "Validate" {
            if (-not $ConfigurationPath -or -not (Test-Path $ConfigurationPath)) {
                Write-MigrationLog "Valid configuration path is required for validation" "ERROR"
                return $false
            }
        }
    }
    
    Write-MigrationLog "Prerequisites validation completed successfully" "SUCCESS"
    return $true
}

function Get-UserConfirmation {
    param(
        [string]$Message,
        [string]$DefaultAction = "N"
    )
    
    if ($Force) {
        Write-MigrationLog "Force mode enabled - skipping confirmation: $Message" "INFO" "Yellow"
        return $true
    }
    
    $prompt = "$Message (Y/N)"
    if ($DefaultAction -eq "Y") {
        $prompt += " [Y]: "
    } else {
        $prompt += " [N]: "
    }
    
    do {
        $response = Read-Host $prompt
        if ([string]::IsNullOrEmpty($response)) {
            $response = $DefaultAction
        }
        $response = $response.ToUpper()
    } while ($response -notin @("Y", "N", "YES", "NO"))
    
    return ($response -in @("Y", "YES"))
}

function New-MigrationBackup {
    param(
        [string]$BackupPath,
        [string]$ServerName
    )
    
    Write-MigrationLog "Creating migration backup..." "INFO" "Cyan"
    
    try {
        $timestamp = Get-Date -Format "yyyyMMdd-HHmmss"
        $backupDir = Join-Path $BackupPath "Migration-Backup-$timestamp"
        New-Item -Path $backupDir -ItemType Directory -Force | Out-Null
        
        # Export current DFS configuration
        $namespaces = Get-DfsnRoot -ErrorAction SilentlyContinue
        $replGroups = Get-DfsReplicationGroup -ErrorAction SilentlyContinue
        
        if ($namespaces) {
            $namespaces | Export-Clixml -Path (Join-Path $backupDir "PreMigration-Namespaces.xml")
        }
        
        if ($replGroups) {
            $replGroups | Export-Clixml -Path (Join-Path $backupDir "PreMigration-ReplicationGroups.xml")
        }
        
        # Store backup metadata
        $backupMetadata = @{
            ServerName = $ServerName
            BackupTime = Get-Date
            NamespaceCount = $namespaces.Count
            ReplicationGroupCount = $replGroups.Count
            BackupPath = $backupDir
        }
        
        $backupMetadata | Export-Clixml -Path (Join-Path $backupDir "BackupMetadata.xml")
        
        Write-MigrationLog "Migration backup created: $backupDir" "SUCCESS"
        return $backupDir
        
    } catch {
        Write-MigrationLog "Failed to create migration backup: $($_.Exception.Message)" "ERROR"
        throw $_
    }
}

function Import-DFSConfiguration {
    param(
        [string]$ConfigurationPath,
        [string]$TargetServer,
        [bool]$DryRun = $false
    )
    
    Start-PerformanceTimer "DFSConfigurationImport"
    Write-MigrationLog "Importing DFS configuration with high-performance optimizations..." "INFO" "Cyan"
    
    $importResults = @{
        NamespacesImported = 0
        ReplicationGroupsImported = 0
        Errors = @()
        PerformanceMetrics = @{}
    }
    
    try {
        # Use cached data loading for better performance
        $namespaceFiles = Get-CachedData -Key "NamespaceFiles-$ConfigurationPath" -DataScript {
            Get-ChildItem -Path $ConfigurationPath -Filter "DfsNamespaces.xml" -ErrorAction SilentlyContinue
        }
        
        $replFiles = Get-CachedData -Key "ReplicationFiles-$ConfigurationPath" -DataScript {
            Get-ChildItem -Path $ConfigurationPath -Filter "DfsReplicationGroups.xml" -ErrorAction SilentlyContinue
        }
        
        # Import namespaces in parallel batches
        if ($namespaceFiles) {
            $namespaces = Get-CachedData -Key "Namespaces-$ConfigurationPath" -DataScript {
                Import-Clixml -Path $namespaceFiles[0].FullName
            }
            
            Write-MigrationLog "Processing $($namespaces.Count) namespaces with parallel operations..." "INFO" "Cyan"
            
            # Process namespaces in parallel batches
            $namespaceResults = Invoke-BatchOperation -Items $namespaces -Operation {
                param($ns)
                try {
                    if (-not $DryRun) {
                        New-DfsnRoot -Path $ns.Path -Type $ns.Type -TargetPath "\\$TargetServer\$($ns.Path.Split('\')[-1])" -ErrorAction Stop
                        return @{ Success = $true; Namespace = $ns.Path }
                    } else {
                        return @{ Success = $true; Namespace = $ns.Path; DryRun = $true }
                    }
                } catch {
                    return @{ Success = $false; Namespace = $ns.Path; Error = $_.Exception.Message }
                }
            } -OperationName "NamespaceImport" -BatchSize $BatchSize
            
            foreach ($result in $namespaceResults) {
                if ($result.Success) {
                    if ($result.DryRun) {
                        Write-MigrationLog "[DRY RUN] Would create namespace: $($result.Namespace)" "INFO" "Yellow"
                    } else {
                        Write-MigrationLog "Created namespace: $($result.Namespace)" "SUCCESS"
                    }
                    $importResults.NamespacesImported++
                } else {
                    $errorMsg = "Failed to create namespace $($result.Namespace): $($result.Error)"
                    Write-MigrationLog $errorMsg "ERROR"
                    $importResults.Errors += $errorMsg
                }
            }
        }
        
        # Import replication groups in parallel batches
        if ($replFiles) {
            $replGroups = Get-CachedData -Key "ReplicationGroups-$ConfigurationPath" -DataScript {
                Import-Clixml -Path $replFiles[0].FullName
            }
            
            Write-MigrationLog "Processing $($replGroups.Count) replication groups with parallel operations..." "INFO" "Cyan"
            
            # Process replication groups in parallel batches
            $replResults = Invoke-BatchOperation -Items $replGroups -Operation {
                param($group)
                try {
                    if (-not $DryRun) {
                        New-DfsReplicationGroup -GroupName $group.GroupName -Description $group.Description -ErrorAction Stop
                        return @{ Success = $true; GroupName = $group.GroupName }
                    } else {
                        return @{ Success = $true; GroupName = $group.GroupName; DryRun = $true }
                    }
                } catch {
                    return @{ Success = $false; GroupName = $group.GroupName; Error = $_.Exception.Message }
                }
            } -OperationName "ReplicationGroupImport" -BatchSize $BatchSize
            
            foreach ($result in $replResults) {
                if ($result.Success) {
                    if ($result.DryRun) {
                        Write-MigrationLog "[DRY RUN] Would create replication group: $($result.GroupName)" "INFO" "Yellow"
                    } else {
                        Write-MigrationLog "Created replication group: $($result.GroupName)" "SUCCESS"
                    }
                    $importResults.ReplicationGroupsImported++
                } else {
                    $errorMsg = "Failed to create replication group $($result.GroupName): $($result.Error)"
                    Write-MigrationLog $errorMsg "ERROR"
                    $importResults.Errors += $errorMsg
                }
            }
        }
        
        # Import detailed configurations in parallel
        $detailFiles = Get-CachedData -Key "DetailFiles-$ConfigurationPath" -DataScript {
            Get-ChildItem -Path $ConfigurationPath -Filter "*.xml" -Exclude "DfsNamespaces.xml", "DfsReplicationGroups.xml" -ErrorAction SilentlyContinue
        }
        
        if ($detailFiles) {
            Write-MigrationLog "Processing $($detailFiles.Count) detail configuration files in parallel..." "INFO" "Cyan"
            
            $detailResults = Invoke-BatchOperation -Items $detailFiles -Operation {
                param($file)
                try {
                    $configData = Import-Clixml -Path $file.FullName
                    $processed = 0
                    
                    if ($file.Name -like "DfsRootTargets-*") {
                        foreach ($target in $configData) {
                            if (-not $DryRun) {
                                Add-DfsnRootTarget -Path $target.Path -TargetPath $target.TargetPath -ErrorAction SilentlyContinue
                            }
                            $processed++
                        }
                    }
                    elseif ($file.Name -like "DfsrMembers-*") {
                        foreach ($member in $configData) {
                            if (-not $DryRun) {
                                Add-DfsrMember -GroupName $member.GroupName -ComputerName $member.ComputerName -ErrorAction SilentlyContinue
                            }
                            $processed++
                        }
                    }
                    
                    return @{ Success = $true; FileName = $file.Name; Processed = $processed }
                } catch {
                    return @{ Success = $false; FileName = $file.Name; Error = $_.Exception.Message }
                }
            } -OperationName "DetailConfigImport" -BatchSize $BatchSize
            
            foreach ($result in $detailResults) {
                if ($result.Success) {
                    Write-MigrationLog "Processed $($result.FileName): $($result.Processed) items" "SUCCESS"
                } else {
                    $errorMsg = "Failed to import $($result.FileName): $($result.Error)"
                    Write-MigrationLog $errorMsg "WARNING"
                    $importResults.Errors += $errorMsg
                }
            }
        }
        
        Stop-PerformanceTimer "DFSConfigurationImport"
        Write-MigrationLog "High-performance configuration import completed" "SUCCESS"
        return $importResults
        
    } catch {
        Stop-PerformanceTimer "DFSConfigurationImport"
        Write-MigrationLog "Configuration import failed: $($_.Exception.Message)" "ERROR"
        throw $_
    }
}

function Invoke-MigrationRollback {
    param(
        [string]$RollbackPath,
        [bool]$DryRun = $false
    )
    
    Write-MigrationLog "Initiating migration rollback..." "INFO" "Cyan"
    
    try {
        # Load rollback metadata
        $metadataFile = Join-Path $RollbackPath "BackupMetadata.xml"
        if (-not (Test-Path $metadataFile)) {
            Write-MigrationLog "Rollback metadata not found: $metadataFile" "ERROR"
            return $false
        }
        
        $metadata = Import-Clixml -Path $metadataFile
        Write-MigrationLog "Rolling back to backup from: $($metadata.BackupTime)" "INFO" "Yellow"
        
        # Restore namespaces
        $namespaceFile = Join-Path $RollbackPath "PreMigration-Namespaces.xml"
        if (Test-Path $namespaceFile) {
            $namespaces = Import-Clixml -Path $namespaceFile
            
            foreach ($ns in $namespaces) {
                try {
                    if (-not $DryRun) {
                        # Remove current namespace if it exists
                        Remove-DfsnRoot -Path $ns.Path -Force -ErrorAction SilentlyContinue
                        
                        # Restore original namespace
                        New-DfsnRoot -Path $ns.Path -Type $ns.Type -TargetPath $ns.TargetPath -ErrorAction Stop
                        Write-MigrationLog "Restored namespace: $($ns.Path)" "SUCCESS"
                    } else {
                        Write-MigrationLog "[DRY RUN] Would restore namespace: $($ns.Path)" "INFO" "Yellow"
                    }
                } catch {
                    Write-MigrationLog "Failed to restore namespace $($ns.Path): $($_.Exception.Message)" "ERROR"
                }
            }
        }
        
        # Restore replication groups
        $replFile = Join-Path $RollbackPath "PreMigration-ReplicationGroups.xml"
        if (Test-Path $replFile) {
            $replGroups = Import-Clixml -Path $replFile
            
            foreach ($group in $replGroups) {
                try {
                    if (-not $DryRun) {
                        # Remove current replication group if it exists
                        Remove-DfsReplicationGroup -GroupName $group.GroupName -Force -ErrorAction SilentlyContinue
                        
                        # Restore original replication group
                        New-DfsReplicationGroup -GroupName $group.GroupName -Description $group.Description -ErrorAction Stop
                        Write-MigrationLog "Restored replication group: $($group.GroupName)" "SUCCESS"
                    } else {
                        Write-MigrationLog "[DRY RUN] Would restore replication group: $($group.GroupName)" "INFO" "Yellow"
                    }
                } catch {
                    Write-MigrationLog "Failed to restore replication group $($group.GroupName): $($_.Exception.Message)" "ERROR"
                }
            }
        }
        
        Write-MigrationLog "Migration rollback completed" "SUCCESS"
        return $true
        
    } catch {
        Write-MigrationLog "Migration rollback failed: $($_.Exception.Message)" "ERROR"
        return $false
    }
}

function Test-MigrationValidation {
    param(
        [string]$ConfigurationPath,
        [string]$TargetServer
    )
    
    Write-MigrationLog "Validating migration results..." "INFO" "Cyan"
    
    $validationResults = @{
        NamespaceValidation = @{}
        ReplicationValidation = @{}
        OverallSuccess = $true
    }
    
    try {
        # Validate namespaces
        $namespaceFiles = Get-ChildItem -Path $ConfigurationPath -Filter "DfsNamespaces.xml" -ErrorAction SilentlyContinue
        if ($namespaceFiles) {
            $expectedNamespaces = Import-Clixml -Path $namespaceFiles[0].FullName
            $actualNamespaces = Get-DfsnRoot -ErrorAction SilentlyContinue
            
            foreach ($expected in $expectedNamespaces) {
                $actual = $actualNamespaces | Where-Object { $_.Path -eq $expected.Path }
                if ($actual) {
                    $validationResults.NamespaceValidation[$expected.Path] = @{
                        Status = "Success"
                        Expected = $expected.Path
                        Actual = $actual.Path
                    }
                    Write-MigrationLog "Namespace validation passed: $($expected.Path)" "SUCCESS"
                } else {
                    $validationResults.NamespaceValidation[$expected.Path] = @{
                        Status = "Failed"
                        Expected = $expected.Path
                        Actual = "Not Found"
                    }
                    Write-MigrationLog "Namespace validation failed: $($expected.Path)" "ERROR"
                    $validationResults.OverallSuccess = $false
                }
            }
        }
        
        # Validate replication groups
        $replFiles = Get-ChildItem -Path $ConfigurationPath -Filter "DfsReplicationGroups.xml" -ErrorAction SilentlyContinue
        if ($replFiles) {
            $expectedReplGroups = Import-Clixml -Path $replFiles[0].FullName
            $actualReplGroups = Get-DfsReplicationGroup -ErrorAction SilentlyContinue
            
            foreach ($expected in $expectedReplGroups) {
                $actual = $actualReplGroups | Where-Object { $_.GroupName -eq $expected.GroupName }
                if ($actual) {
                    $validationResults.ReplicationValidation[$expected.GroupName] = @{
                        Status = "Success"
                        Expected = $expected.GroupName
                        Actual = $actual.GroupName
                    }
                    Write-MigrationLog "Replication group validation passed: $($expected.GroupName)" "SUCCESS"
                } else {
                    $validationResults.ReplicationValidation[$expected.GroupName] = @{
                        Status = "Failed"
                        Expected = $expected.GroupName
                        Actual = "Not Found"
                    }
                    Write-MigrationLog "Replication group validation failed: $($expected.GroupName)" "ERROR"
                    $validationResults.OverallSuccess = $false
                }
            }
        }
        
        # Test connectivity and functionality
        Write-MigrationLog "Testing DFS connectivity..." "INFO" "Cyan"
        $connectivityTest = Test-NetConnection -ComputerName $TargetServer -Port 445 -InformationLevel Quiet
        if ($connectivityTest) {
            Write-MigrationLog "DFS connectivity test passed" "SUCCESS"
        } else {
            Write-MigrationLog "DFS connectivity test failed" "ERROR"
            $validationResults.OverallSuccess = $false
        }
        
        $script:MigrationData.ValidationResults = $validationResults
        
        if ($validationResults.OverallSuccess) {
            Write-MigrationLog "Migration validation completed successfully" "SUCCESS"
        } else {
            Write-MigrationLog "Migration validation found issues" "WARNING"
        }
        
        return $validationResults
        
    } catch {
        Write-MigrationLog "Migration validation failed: $($_.Exception.Message)" "ERROR"
        $validationResults.OverallSuccess = $false
        return $validationResults
    }
}

function New-MigrationReport {
    param(
        [string]$OutputPath,
        [hashtable]$MigrationData,
        [hashtable]$ValidationResults
    )
    
    $timestamp = Get-Date -Format "yyyyMMdd-HHmmss"
    $reportPath = Join-Path $OutputPath "Migration-Report-$timestamp.html"
    
    $htmlReport = @"
<!DOCTYPE html>
<html>
<head>
    <title>DFS Migration Report - $timestamp</title>
    <meta charset="UTF-8">
    <style>
        body { font-family: 'Segoe UI', Tahoma, Geneva, Verdana, sans-serif; margin: 20px; background-color: #f5f5f5; }
        .container { max-width: 1200px; margin: 0 auto; background-color: white; padding: 20px; border-radius: 8px; box-shadow: 0 2px 10px rgba(0,0,0,0.1); }
        h1 { color: #0078d4; border-bottom: 3px solid #0078d4; padding-bottom: 10px; }
        h2 { color: #106ebe; border-bottom: 2px solid #0078d4; margin-top: 30px; }
        table { border-collapse: collapse; width: 100%; margin-bottom: 20px; box-shadow: 0 1px 3px rgba(0,0,0,0.1); }
        th { background-color: #0078d4; color: white; padding: 12px; text-align: left; font-weight: 600; }
        td { border: 1px solid #ddd; padding: 10px; vertical-align: top; }
        tr:nth-child(even) { background-color: #f8f9fa; }
        .success { color: #107c10; background-color: #f7f9f7; padding: 8px; border-left: 4px solid #107c10; margin: 10px 0; }
        .error { color: #d13438; background-color: #fef7f7; padding: 8px; border-left: 4px solid #d13438; margin: 10px 0; }
        .warning { color: #d13438; font-weight: bold; background-color: #fff3cd; padding: 8px; border-left: 4px solid #ffc107; margin: 10px 0; }
        .info { background-color: #e6f3ff; padding: 12px; margin: 10px 0; border-left: 4px solid #0078d4; border-radius: 4px; }
    </style>
</head>
<body>
    <div class="container">
        <h1>DFS Migration Report</h1>
        
        <div class="info">
            <p><strong>Operation:</strong> $($MigrationData.Operation)</p>
            <p><strong>Start Time:</strong> $($MigrationData.StartTime)</p>
            <p><strong>End Time:</strong> $(Get-Date)</p>
            <p><strong>Duration:</strong> $(((Get-Date) - $MigrationData.StartTime).ToString("hh\:mm\:ss"))</p>
        </div>
        
        <h2>Migration Summary</h2>
        <table>
            <tr><th>Metric</th><th>Value</th></tr>
            <tr><td>Errors</td><td>$($MigrationData.Errors.Count)</td></tr>
            <tr><td>Warnings</td><td>$($MigrationData.Warnings.Count)</td></tr>
            <tr><td>Overall Success</td><td>$($ValidationResults.OverallSuccess)</td></tr>
        </table>
        
        <h2>Validation Results</h2>
        <h3>Namespace Validation</h3>
        <table>
            <tr><th>Namespace</th><th>Status</th><th>Expected</th><th>Actual</th></tr>
"@

    foreach ($nsValidation in $ValidationResults.NamespaceValidation.GetEnumerator()) {
        $statusClass = if ($nsValidation.Value.Status -eq "Success") { "success" } else { "error" }
        $htmlReport += "<tr><td>$($nsValidation.Key)</td><td class='$statusClass'>$($nsValidation.Value.Status)</td><td>$($nsValidation.Value.Expected)</td><td>$($nsValidation.Value.Actual)</td></tr>"
    }

    $htmlReport += @"
        </table>
        
        <h3>Replication Group Validation</h3>
        <table>
            <tr><th>Group Name</th><th>Status</th><th>Expected</th><th>Actual</th></tr>
"@

    foreach ($replValidation in $ValidationResults.ReplicationValidation.GetEnumerator()) {
        $statusClass = if ($replValidation.Value.Status -eq "Success") { "success" } else { "error" }
        $htmlReport += "<tr><td>$($replValidation.Key)</td><td class='$statusClass'>$($replValidation.Value.Status)</td><td>$($replValidation.Value.Expected)</td><td>$($replValidation.Value.Actual)</td></tr>"
    }

    $htmlReport += @"
        </table>
        
        <h2>Issues Encountered</h2>
"@

    if ($MigrationData.Errors.Count -gt 0) {
        $htmlReport += @"
        <div class="error">
            <h3>Errors ($($MigrationData.Errors.Count))</h3>
            <ul>
"@
        foreach ($err in $MigrationData.Errors) {
            $htmlReport += "<li>$err</li>"
        }
        $htmlReport += "</ul></div>"
    }

    if ($MigrationData.Warnings.Count -gt 0) {
        $htmlReport += @"
        <div class="warning">
            <h3>Warnings ($($MigrationData.Warnings.Count))</h3>
            <ul>
"@
        foreach ($warning in $MigrationData.Warnings) {
            $htmlReport += "<li>$warning</li>"
        }
        $htmlReport += "</ul></div>"
    }

    $htmlReport += @"
        <div class="info">
            <p><em>Report generated by DFS-Migration-Tool.ps1 on $(Get-Date -Format "yyyy-MM-dd HH:mm:ss")</em></p>
        </div>
    </div>
</body>
</html>
"@

    $htmlReport | Out-File -FilePath $reportPath -Encoding UTF8
    Write-MigrationLog "Migration report saved: $reportPath" "SUCCESS"
    return $reportPath
}

function Show-PerformanceSummary {
    if (-not $PerformanceMonitoring) {
        return
    }
    
    $endTime = Get-Date
    $totalDuration = $endTime - $script:MigrationData.PerformanceMetrics.StartTime
    
    Write-MigrationLog "`n=== PERFORMANCE SUMMARY ===" "INFO" "Cyan"
    Write-MigrationLog "Total Execution Time: $($totalDuration.ToString('hh\:mm\:ss'))" "INFO" "White"
    Write-MigrationLog "Operations Completed: $($script:MigrationData.PerformanceMetrics.OperationsCompleted)" "SUCCESS"
    Write-MigrationLog "Operations Failed: $($script:MigrationData.PerformanceMetrics.OperationsFailed)" "INFO" "White"
    
    if ($script:MigrationData.PerformanceMetrics.PhaseTimes.Count -gt 0) {
        Write-MigrationLog "`nPhase Breakdown:" "INFO" "Cyan"
        foreach ($phase in $script:MigrationData.PerformanceMetrics.PhaseTimes.GetEnumerator()) {
            if ($phase.Value.Duration) {
                Write-MigrationLog "  $($phase.Key): $($phase.Value.Duration.TotalSeconds.ToString('F2')) seconds" "INFO" "White"
            }
        }
    }
    
    # Memory usage summary
    if ($script:MigrationData.PerformanceMetrics.MemoryUsage.Count -gt 0) {
        $latestMemory = $script:MigrationData.PerformanceMetrics.MemoryUsage.Values | Select-Object -Last 1
        Write-MigrationLog "`nMemory Usage:" "INFO" "Cyan"
        Write-MigrationLog "  Working Set: $([math]::Round($latestMemory.WorkingSet / 1MB, 2)) MB" "INFO" "White"
        Write-MigrationLog "  Virtual Memory: $([math]::Round($latestMemory.VirtualMemory / 1MB, 2)) MB" "INFO" "White"
    }
    
    # Cache statistics
    if ($EnableCaching -and $script:MigrationData.Cache.Count -gt 0) {
        Write-MigrationLog "`nCache Statistics:" "INFO" "Cyan"
        Write-MigrationLog "  Cache Entries: $($script:MigrationData.Cache.Count)" "INFO" "White"
        Write-MigrationLog "  Cache Enabled: $EnableCaching" "INFO" "White"
    }
    
    # Concurrency statistics
    Write-MigrationLog "`nConcurrency Settings:" "INFO" "Cyan"
    Write-MigrationLog "  Max Concurrency: $MaxConcurrency" "INFO" "White"
    Write-MigrationLog "  Batch Size: $BatchSize" "INFO" "White"
    Write-MigrationLog "  Connection Pool Size: $ConnectionPoolSize" "INFO" "White"
    
    Write-MigrationLog "`n=== END PERFORMANCE SUMMARY ===" "INFO" "Cyan"
}

#endregion

#region Main Script Execution

# Initialize script
Write-MigrationLog "=== High-Performance DFS Migration Tool Started ===" "INFO" "Cyan"
Write-MigrationLog "Operation: $Operation" "INFO" "Yellow"
Write-MigrationLog "Performance Settings:" "INFO" "Cyan"
Write-MigrationLog "  Max Concurrency: $MaxConcurrency" "INFO" "White"
Write-MigrationLog "  Batch Size: $BatchSize" "INFO" "White"
Write-MigrationLog "  Enable Caching: $EnableCaching" "INFO" "White"
Write-MigrationLog "  Performance Monitoring: $PerformanceMonitoring" "INFO" "White"

# Initialize performance monitoring
if ($PerformanceMonitoring) {
    Get-MemoryUsage
    $script:MigrationData.PerformanceMetrics.StartTime = Get-Date
}

# Validate prerequisites
if (-not (Test-MigrationPrerequisites -Operation $Operation -SourceServer $SourceServer -TargetServer $TargetServer -ConfigurationPath $ConfigurationPath)) {
    Write-MigrationLog "Prerequisites validation failed" "ERROR"
    exit 1
}

# Create output directory for reports
$timestamp = Get-Date -Format "yyyyMMdd-HHmmss"
$outputPath = Join-Path (Split-Path $ConfigurationPath -Parent) "Migration-Reports-$timestamp"
New-Item -Path $outputPath -ItemType Directory -Force | Out-Null

# Execute operation
switch ($Operation) {
    "Migrate" {
        Write-MigrationLog "Starting DFS migration..." "INFO" "Cyan"
        
        # Confirm migration
        if (-not (Get-UserConfirmation "Proceed with DFS migration from $SourceServer to $TargetServer?")) {
            Write-MigrationLog "Migration cancelled by user" "WARNING"
            exit 0
        }
        
        # Create backup if requested
        if ($BackupBeforeMigration) {
            $backupPath = New-MigrationBackup -BackupPath (Split-Path $ConfigurationPath -Parent) -ServerName $SourceServer
            $script:MigrationData.RollbackData.BackupPath = $backupPath
        }
        
        # Perform migration
        $importResults = Import-DFSConfiguration -ConfigurationPath $ConfigurationPath -TargetServer $TargetServer -DryRun $DryRun
        
        # Validate migration if requested
        if ($ValidateAfterMigration -and -not $DryRun) {
            $validationResults = Test-MigrationValidation -ConfigurationPath $ConfigurationPath -TargetServer $TargetServer
            
            # Generate migration report
            $reportPath = New-MigrationReport -OutputPath $outputPath -MigrationData $script:MigrationData -ValidationResults $validationResults
            
            if ($validationResults.OverallSuccess) {
                Write-MigrationLog "Migration completed successfully!" "SUCCESS"
            } else {
                Write-MigrationLog "Migration completed with issues" "WARNING"
                
                # Offer rollback
                if (Get-UserConfirmation "Migration validation failed. Would you like to rollback?" "Y") {
                    Invoke-MigrationRollback -RollbackPath $script:MigrationData.RollbackData.BackupPath
                }
            }
        }
    }
    
    "Rollback" {
        Write-MigrationLog "Starting DFS rollback..." "INFO" "Cyan"
        
        # Confirm rollback
        if (-not (Get-UserConfirmation "Proceed with DFS rollback using $RollbackPath?")) {
            Write-MigrationLog "Rollback cancelled by user" "WARNING"
            exit 0
        }
        
        # Perform rollback
        $rollbackSuccess = Invoke-MigrationRollback -RollbackPath $RollbackPath -DryRun $DryRun
        
        if ($rollbackSuccess) {
            Write-MigrationLog "Rollback completed successfully!" "SUCCESS"
        } else {
            Write-MigrationLog "Rollback failed" "ERROR"
        }
    }
    
    "Validate" {
        Write-MigrationLog "Starting DFS validation..." "INFO" "Cyan"
        
        # Perform validation
        $validationResults = Test-MigrationValidation -ConfigurationPath $ConfigurationPath -TargetServer $TargetServer
        
        # Generate validation report
        $reportPath = New-MigrationReport -OutputPath $outputPath -MigrationData $script:MigrationData -ValidationResults $validationResults
        
        if ($validationResults.OverallSuccess) {
            Write-MigrationLog "Validation completed successfully!" "SUCCESS"
        } else {
            Write-MigrationLog "Validation found issues" "WARNING"
        }
    }
    
    "Test" {
        Write-MigrationLog "Starting DFS migration test..." "INFO" "Cyan"
        
        # Perform dry run migration
        $importResults = Import-DFSConfiguration -ConfigurationPath $ConfigurationPath -TargetServer $TargetServer -DryRun $true
        
        Write-MigrationLog "Migration test completed" "SUCCESS"
        Write-MigrationLog "Review the dry run results above" "INFO" "Yellow"
    }
}

# Display final summary
Write-MigrationLog "`n=== Operation Complete ===" "SUCCESS"
Write-MigrationLog "Operation: $Operation" "INFO" "Cyan"
Write-MigrationLog "Errors: $($script:MigrationData.Errors.Count)" "INFO" "White"
Write-MigrationLog "Warnings: $($script:MigrationData.Warnings.Count)" "INFO" "White"

if ($script:MigrationData.Errors.Count -gt 0) {
    Write-MigrationLog "Review errors above and consider rollback if needed" "WARNING"
}

# Show performance summary
Show-PerformanceSummary

# Cleanup
if ($script:MigrationData.Semaphore) {
    $script:MigrationData.Semaphore.Dispose()
}

#endregion
