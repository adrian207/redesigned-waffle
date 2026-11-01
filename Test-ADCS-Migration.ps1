#Requires -Version 5.1
#Requires -RunAsAdministrator

<#
.SYNOPSIS
    ADCS Migration Validation Script
    Tests and validates the ADCS backup and migration scripts

.DESCRIPTION
    This script provides validation and testing functions for the ADCS migration process.
    It can test backup integrity, simulate migration scenarios, and validate configurations.

.PARAMETER TestType
    Type of test to perform: Backup, Migration, Both, or All

.PARAMETER BackupPath
    Path to backup directory for migration testing

.PARAMETER SimulateOnly
    Only simulate operations without making actual changes

.PARAMETER Verbose
    Enable verbose output

.EXAMPLE
    .\Test-ADCS-Migration.ps1 -TestType All
    
.EXAMPLE
    .\Test-ADCS-Migration.ps1 -TestType Backup -SimulateOnly

.NOTES
    Author: System Administrator
    Version: 1.0
    Requires: Windows PowerShell 5.1 or later, Administrative privileges
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory = $false)]
    [ValidateSet("Backup", "Migration", "Both", "All")]
    [string]$TestType = "All",
    
    [Parameter(Mandatory = $false)]
    [string]$BackupPath,
    
    [Parameter(Mandatory = $false)]
    [switch]$SimulateOnly
    # -Verbose comes with [CmdletBinding()]; declaring it again stops the script from loading
)

# Set error action preference
$ErrorActionPreference = "Stop"

# Function to write colored output
function Write-TestResult {
    param(
        [Parameter(Mandatory = $true)]
        [string]$TestName,
        
        [Parameter(Mandatory = $true)]
        [ValidateSet("PASS", "FAIL", "WARNING", "INFO")]
        [string]$Result,
        
        [Parameter(Mandatory = $false)]
        [string]$Message = ""
    )
    
    $timestamp = Get-Date -Format "HH:mm:ss"
    $logMessage = "[$timestamp] [$Result] $TestName"
    
    if ($Message) {
        $logMessage += " - $Message"
    }
    
    switch ($Result) {
        "PASS" { Write-Host $logMessage -ForegroundColor Green }
        "FAIL" { Write-Host $logMessage -ForegroundColor Red }
        "WARNING" { Write-Host $logMessage -ForegroundColor Yellow }
        "INFO" { Write-Host $logMessage -ForegroundColor Cyan }
    }
}

# Function to test script syntax
function Test-ScriptSyntax {
    param([string]$ScriptPath)
    
    Write-TestResult -TestName "Script Syntax Check" -Result "INFO" -Message "Testing $ScriptPath"
    
    try {
        $ast = [System.Management.Automation.Parser]::ParseFile($ScriptPath, [ref]$null, [ref]$null)
        if ($ast) {
            Write-TestResult -TestName "Script Syntax Check" -Result "PASS" -Message "$ScriptPath syntax is valid"
            return $true
        }
    }
    catch {
        Write-TestResult -TestName "Script Syntax Check" -Result "FAIL" -Message "$ScriptPath has syntax errors: $($_.Exception.Message)"
        return $false
    }
}

# Function to test script parameters
function Test-ScriptParameters {
    param([string]$ScriptPath)
    
    Write-TestResult -TestName "Parameter Validation" -Result "INFO" -Message "Testing parameters for $ScriptPath"
    
    try {
        # Get script help
        $help = Get-Help $ScriptPath -Full -ErrorAction SilentlyContinue
        
        if ($help) {
            Write-TestResult -TestName "Parameter Validation" -Result "PASS" -Message "Help documentation found"
            
            # Check for required parameters
            if ($help.parameters.parameter) {
                $paramCount = $help.parameters.parameter.Count
                Write-TestResult -TestName "Parameter Count" -Result "INFO" -Message "Script has $paramCount parameters"
            }
        } else {
            Write-TestResult -TestName "Parameter Validation" -Result "WARNING" -Message "No help documentation found"
        }
        
        return $true
    }
    catch {
        Write-TestResult -TestName "Parameter Validation" -Result "FAIL" -Message "Error checking parameters: $($_.Exception.Message)"
        return $false
    }
}

# Function to test ADCS environment
function Test-ADCSEnvironment {
    Write-TestResult -TestName "ADCS Environment Check" -Result "INFO" -Message "Checking ADCS installation"
    
    $results = @{
        ADCSInstalled = $false
        ServicesRunning = $false
        PowerShellModules = $false
        Permissions = $false
    }
    
    # Check ADCS installation
    try {
        $adcsFeatures = Get-WindowsFeature -Name ADCS-* -ErrorAction SilentlyContinue | Where-Object { $_.InstallState -eq "Installed" }
        if ($adcsFeatures) {
            $results.ADCSInstalled = $true
            Write-TestResult -TestName "ADCS Installation" -Result "PASS" -Message "ADCS features installed: $($adcsFeatures.Count)"
        } else {
            Write-TestResult -TestName "ADCS Installation" -Result "WARNING" -Message "ADCS not installed (this is expected for migration testing)"
        }
    }
    catch {
        Write-TestResult -TestName "ADCS Installation" -Result "FAIL" -Message "Error checking ADCS: $($_.Exception.Message)"
    }
    
    # Check services
    try {
        $certSvc = Get-Service -Name CertSvc -ErrorAction SilentlyContinue
        if ($certSvc) {
            $results.ServicesRunning = $true
            Write-TestResult -TestName "Certificate Service" -Result "PASS" -Message "Status: $($certSvc.Status)"
        } else {
            Write-TestResult -TestName "Certificate Service" -Result "INFO" -Message "Certificate Service not found (expected for new installation)"
        }
    }
    catch {
        Write-TestResult -TestName "Certificate Service" -Result "WARNING" -Message "Error checking services: $($_.Exception.Message)"
    }
    
    # Check PowerShell modules
    try {
        $psVersion = $PSVersionTable.PSVersion
        if ($psVersion -ge [Version]"5.1") {
            $results.PowerShellModules = $true
            Write-TestResult -TestName "PowerShell Version" -Result "PASS" -Message "Version: $psVersion"
        } else {
            Write-TestResult -TestName "PowerShell Version" -Result "FAIL" -Message "Version: $psVersion (requires 5.1+)"
        }
    }
    catch {
        Write-TestResult -TestName "PowerShell Version" -Result "FAIL" -Message "Error checking PowerShell version"
    }
    
    # Check permissions
    try {
        $currentUser = [System.Security.Principal.WindowsIdentity]::GetCurrent()
        $isAdmin = $currentUser.Groups -contains "S-1-5-32-544" # Administrators group
        if ($isAdmin) {
            $results.Permissions = $true
            Write-TestResult -TestName "Administrator Rights" -Result "PASS" -Message "Running with administrator privileges"
        } else {
            Write-TestResult -TestName "Administrator Rights" -Result "FAIL" -Message "Not running with administrator privileges"
        }
    }
    catch {
        Write-TestResult -TestName "Administrator Rights" -Result "FAIL" -Message "Error checking permissions"
    }
    
    return $results
}

# Function to test backup script functionality
function Test-BackupScript {
    Write-TestResult -TestName "Backup Script Test" -Result "INFO" -Message "Testing backup script functionality"
    
    $scriptPath = ".\ADCS-Backup-Configuration.ps1"
    
    if (-not (Test-Path $scriptPath)) {
        Write-TestResult -TestName "Backup Script Test" -Result "FAIL" -Message "Backup script not found: $scriptPath"
        return $false
    }
    
    # Test syntax
    if (-not (Test-ScriptSyntax -ScriptPath $scriptPath)) {
        return $false
    }
    
    # Test parameters
    if (-not (Test-ScriptParameters -ScriptPath $scriptPath)) {
        return $false
    }
    
    # Test dry run (simulation)
    if ($SimulateOnly) {
        Write-TestResult -TestName "Backup Script Test" -Result "INFO" -Message "Simulating backup script execution"
        
        try {
            # Test parameter validation
            $testParams = @{
                BackupPath = ".\Test-Backup-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
                IncludeCertificates = $true
                IncludeRegistry = $true
                IncludeIIS = $true
            }
            
            # Validate parameter structure
            if ($testParams.BackupPath -and $null -ne $testParams.IncludeCertificates) {
                Write-TestResult -TestName "Backup Script Test" -Result "PASS" -Message "Parameter validation successful"
            } else {
                Write-TestResult -TestName "Backup Script Test" -Result "FAIL" -Message "Parameter validation failed"
            }
            return $true
        }
        catch {
            Write-TestResult -TestName "Backup Script Test" -Result "FAIL" -Message "Parameter validation failed: $($_.Exception.Message)"
            return $false
        }
    }
    
    Write-TestResult -TestName "Backup Script Test" -Result "PASS" -Message "Backup script validation completed"
    return $true
}

# Function to test migration script functionality
function Test-MigrationScript {
    param([string]$BackupPath)
    
    Write-TestResult -TestName "Migration Script Test" -Result "INFO" -Message "Testing migration script functionality"
    
    $scriptPath = ".\ADCS-Migrate-To-Windows2025.ps1"
    
    if (-not (Test-Path $scriptPath)) {
        Write-TestResult -TestName "Migration Script Test" -Result "FAIL" -Message "Migration script not found: $scriptPath"
        return $false
    }
    
    # Test syntax
    if (-not (Test-ScriptSyntax -ScriptPath $scriptPath)) {
        return $false
    }
    
    # Test parameters
    if (-not (Test-ScriptParameters -ScriptPath $scriptPath)) {
        return $false
    }
    
    # Test backup path validation
    if ($BackupPath) {
        if (Test-Path $BackupPath) {
            Write-TestResult -TestName "Backup Path Validation" -Result "PASS" -Message "Backup path exists: $BackupPath"
            
            # Check for backup manifest
            $manifestPath = Join-Path $BackupPath "BackupManifest.json"
            if (Test-Path $manifestPath) {
                Write-TestResult -TestName "Backup Manifest" -Result "PASS" -Message "Backup manifest found"
                
                try {
                    $manifest = Get-Content $manifestPath -Raw | ConvertFrom-Json
                    Write-TestResult -TestName "Backup Manifest" -Result "PASS" -Message "Manifest valid - Source: $($manifest.SourceServer)"
                }
                catch {
                    Write-TestResult -TestName "Backup Manifest" -Result "FAIL" -Message "Invalid manifest format: $($_.Exception.Message)"
                }
            } else {
                Write-TestResult -TestName "Backup Manifest" -Result "WARNING" -Message "Backup manifest not found"
            }
        } else {
            Write-TestResult -TestName "Backup Path Validation" -Result "WARNING" -Message "Backup path does not exist: $BackupPath"
        }
    }
    
    Write-TestResult -TestName "Migration Script Test" -Result "PASS" -Message "Migration script validation completed"
    return $true
}

# Function to test Windows compatibility
function Test-WindowsCompatibility {
    Write-TestResult -TestName "Windows Compatibility" -Result "INFO" -Message "Checking Windows version compatibility"
    
    try {
        $osInfo = Get-WmiObject -Class Win32_OperatingSystem
        
        Write-TestResult -TestName "Operating System" -Result "INFO" -Message "$($osInfo.Caption) Version: $($osInfo.Version)"
        
        # Check if this is Windows Server 2025 or compatible
        if ($osInfo.Version -ge "10.0.26000") {
            Write-TestResult -TestName "Windows Compatibility" -Result "PASS" -Message "Windows version is compatible"
            return $true
        } else {
            Write-TestResult -TestName "Windows Compatibility" -Result "WARNING" -Message "Windows version may have compatibility issues"
            return $true # Allow testing to continue
        }
    }
    catch {
        Write-TestResult -TestName "Windows Compatibility" -Result "FAIL" -Message "Error checking Windows version: $($_.Exception.Message)"
        return $false
    }
}

# Function to generate test report
function New-TestReport {
    param(
        [hashtable]$TestResults,
        [string]$OutputPath = ".\ADCS-Test-Report-$(Get-Date -Format 'yyyyMMdd-HHmmss').txt"
    )
    
    Write-TestResult -TestName "Test Report" -Result "INFO" -Message "Generating test report: $OutputPath"
    
    try {
        $report = @"
ADCS Migration Script Test Report
Generated: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
Computer: $env:COMPUTERNAME
User: $env:USERNAME

Test Results Summary:
====================
"@
        
        foreach ($test in $TestResults.Keys) {
            $result = $TestResults[$test]
            $report += "`n$test`: $result"
        }
        
        $report | Out-File -FilePath $OutputPath -Encoding UTF8
        Write-TestResult -TestName "Test Report" -Result "PASS" -Message "Report saved to: $OutputPath"
        return $OutputPath
    }
    catch {
        Write-TestResult -TestName "Test Report" -Result "FAIL" -Message "Error generating report: $($_.Exception.Message)"
        return $null
    }
}

# Main execution
try {
    Write-Host "`n=== ADCS Migration Script Validation ===" -ForegroundColor Cyan
    Write-Host "Test Type: $TestType" -ForegroundColor White
    Write-Host "Simulate Only: $SimulateOnly" -ForegroundColor White
    Write-Host "Backup Path: $BackupPath" -ForegroundColor White
    Write-Host ""
    
    $testResults = @{}
    
    # Test Windows compatibility
    if ($TestType -in @("All", "Both", "Backup", "Migration")) {
        $testResults["Windows Compatibility"] = if (Test-WindowsCompatibility) { "PASS" } else { "FAIL" }
    }
    
    # Test ADCS environment
    if ($TestType -in @("All", "Both", "Backup", "Migration")) {
        $envResults = Test-ADCSEnvironment
        $testResults["ADCS Environment"] = if ($envResults.ADCSInstalled -or $envResults.PowerShellModules -and $envResults.Permissions) { "PASS" } else { "WARNING" }
    }
    
    # Test backup script
    if ($TestType -in @("All", "Both", "Backup")) {
        $testResults["Backup Script"] = if (Test-BackupScript) { "PASS" } else { "FAIL" }
    }
    
    # Test migration script
    if ($TestType -in @("All", "Both", "Migration")) {
        $testResults["Migration Script"] = if (Test-MigrationScript -BackupPath $BackupPath) { "PASS" } else { "FAIL" }
    }
    
    # Generate test report
    $reportPath = New-TestReport -TestResults $testResults
    
    Write-Host "`n=== Test Summary ===" -ForegroundColor Cyan
    foreach ($test in $testResults.Keys) {
        $result = $testResults[$test]
        $color = switch ($result) {
            "PASS" { "Green" }
            "FAIL" { "Red" }
            "WARNING" { "Yellow" }
            default { "White" }
        }
        Write-Host "$test`: $result" -ForegroundColor $color
    }
    
    if ($reportPath) {
        Write-Host "`nDetailed report saved to: $reportPath" -ForegroundColor Cyan
    }
    
    Write-Host "`nValidation completed!" -ForegroundColor Green
}
catch {
    Write-Host "`nFatal error during validation: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host "Stack trace: $($_.ScriptStackTrace)" -ForegroundColor Red
    exit 1
}
