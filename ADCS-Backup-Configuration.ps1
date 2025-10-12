#Requires -Version 5.1
#Requires -RunAsAdministrator

<#
.SYNOPSIS
    ADCS Configuration Backup Script
    Captures all ADCS configuration, certificates, templates, and settings for migration to Windows 2025

.DESCRIPTION
    This script creates a comprehensive backup of the Active Directory Certificate Services configuration
    including certificates, certificate templates, policy settings, registry configurations, and IIS settings.
    The backup can be used to restore ADCS on a new Windows 2025 host.

.PARAMETER BackupPath
    Path where the backup files will be stored. Defaults to ".\ADCS-Backup-$(Get-Date -Format 'yyyyMMdd-HHmmss')"

.PARAMETER IncludeCertificates
    Switch to include certificate files in the backup. Default is $true

.PARAMETER IncludeRegistry
    Switch to include registry settings in the backup. Default is $true

.PARAMETER IncludeIIS
    Switch to include IIS configuration in the backup. Default is $true

.EXAMPLE
    .\ADCS-Backup-Configuration.ps1
    
.EXAMPLE
    .\ADCS-Backup-Configuration.ps1 -BackupPath "C:\ADCS-Backup" -IncludeCertificates:$false

.NOTES
    Author: System Administrator
    Version: 1.0
    Requires: Windows PowerShell 5.1 or later, Administrative privileges
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory = $false)]
    [string]$BackupPath = ".\ADCS-Backup-$(Get-Date -Format 'yyyyMMdd-HHmmss')",

    [Parameter(Mandatory = $false)]
    [switch]$IncludeCertificates,

    [Parameter(Mandatory = $false)]
    [switch]$IncludeRegistry,

    [Parameter(Mandatory = $false)]
    [switch]$IncludeIIS
)

# Set default values for switch parameters to maintain backward compatibility
if (-not $PSBoundParameters.ContainsKey('IncludeCertificates')) { $IncludeCertificates = $true }
if (-not $PSBoundParameters.ContainsKey('IncludeRegistry')) { $IncludeRegistry = $true }
if (-not $PSBoundParameters.ContainsKey('IncludeIIS')) { $IncludeIIS = $true }

# Set error action preference
$ErrorActionPreference = "Stop"

# Function to write timestamped log entries
function Write-Log {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Message,
        
        [Parameter(Mandatory = $false)]
        [ValidateSet("INFO", "WARNING", "ERROR", "SUCCESS")]
        [string]$Level = "INFO"
    )
    
    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    $logMessage = "[$timestamp] [$Level] $Message"
    
    switch ($Level) {
        "INFO" { Write-Host $logMessage -ForegroundColor White }
        "WARNING" { Write-Host $logMessage -ForegroundColor Yellow }
        "ERROR" { Write-Host $logMessage -ForegroundColor Red }
        "SUCCESS" { Write-Host $logMessage -ForegroundColor Green }
    }
    
    # Also write to log file if it exists
    if ($script:LogFile) {
        Add-Content -Path $script:LogFile -Value $logMessage
    }
}

# Function to test ADCS installation
function Test-ADCSInstallation {
    Write-Log "Checking ADCS installation status..."
    
    try {
        $adcsInstalled = Get-WindowsFeature -Name ADCS-* | Where-Object { $_.InstallState -eq "Installed" }
        if ($adcsInstalled) {
            Write-Log "ADCS is installed with the following components:" -Level "SUCCESS"
            $adcsInstalled | ForEach-Object { Write-Log "  - $($_.Name)" }
            return $true
        } else {
            Write-Log "ADCS is not installed on this system" -Level "ERROR"
            return $false
        }
    }
    catch {
        Write-Log "Error checking ADCS installation: $($_.Exception.Message)" -Level "ERROR"
        return $false
    }
}

# Function to backup certificate templates
function Backup-CertificateTemplates {
    param([string]$BackupDir)
    
    Write-Log "Backing up certificate templates..."
    
    try {
        $templatesDir = Join-Path $BackupDir "CertificateTemplates"
        New-Item -ItemType Directory -Path $templatesDir -Force | Out-Null
        
        # Export certificate templates from AD
        $templates = Get-CATemplate -ErrorAction SilentlyContinue
        if ($templates) {
            $templates | Export-Clixml -Path (Join-Path $templatesDir "CertificateTemplates.xml")
            Write-Log "Exported $($templates.Count) certificate templates" -Level "SUCCESS"
        } else {
            Write-Log "No certificate templates found or unable to access AD" -Level "WARNING"
        }
        
        # Also try to get templates from registry
        $regTemplates = Get-ItemProperty -Path "HKLM:\SOFTWARE\Microsoft\Cryptography\Services" -ErrorAction SilentlyContinue
        if ($regTemplates) {
            $regTemplates | Export-Clixml -Path (Join-Path $templatesDir "RegistryTemplates.xml")
        }
    }
    catch {
        Write-Log "Error backing up certificate templates: $($_.Exception.Message)" -Level "ERROR"
    }
}

# Function to backup CA configuration
function Backup-CAConfiguration {
    param([string]$BackupDir)
    
    Write-Log "Backing up CA configuration..."
    
    try {
        $configDir = Join-Path $BackupDir "CAConfiguration"
        New-Item -ItemType Directory -Path $configDir -Force | Out-Null
        
        # Get CA configuration
        $caConfig = Get-CACrlConfiguration -ErrorAction SilentlyContinue
        if ($caConfig) {
            $caConfig | Export-Clixml -Path (Join-Path $configDir "CRLConfiguration.xml")
        }
        
        # Get CA settings
        $caSettings = Get-CACrlDistributionPoint -ErrorAction SilentlyContinue
        if ($caSettings) {
            $caSettings | Export-Clixml -Path (Join-Path $configDir "CRLDistributionPoints.xml")
        }
        
        # Get CA policy modules
        $policyModules = Get-CAPolicyModule -ErrorAction SilentlyContinue
        if ($policyModules) {
            $policyModules | Export-Clixml -Path (Join-Path $configDir "PolicyModules.xml")
        }
        
        # Get CA exit modules
        $exitModules = Get-CAExitModule -ErrorAction SilentlyContinue
        if ($exitModules) {
            $exitModules | Export-Clixml -Path (Join-Path $configDir "ExitModules.xml")
        }
        
        Write-Log "CA configuration backed up successfully" -Level "SUCCESS"
    }
    catch {
        Write-Log "Error backing up CA configuration: $($_.Exception.Message)" -Level "ERROR"
    }
}

# Function to backup CA key and database (Microsoft supported method)
function Backup-CAKeyAndDatabase {
    param([string]$BackupDir)
    
    Write-Log "Backing up CA private key and database (Microsoft supported method)..."
    
    try {
        $keyBackupDir = Join-Path $BackupDir "CAKeyBackup"
        $dbBackupDir = Join-Path $BackupDir "CADatabaseBackup"
        
        New-Item -ItemType Directory -Path $keyBackupDir -Force | Out-Null
        New-Item -ItemType Directory -Path $dbBackupDir -Force | Out-Null
        
        # Backup CA private key and certificate using certutil
        Write-Log "Backing up CA private key and certificate..."
        try {
            $keyBackupResult = & certutil -backupKey $keyBackupDir 2>&1
            if ($LASTEXITCODE -eq 0) {
                Write-Log "CA private key and certificate backed up successfully" -Level "SUCCESS"
                Write-Log "Key backup location: $keyBackupDir" -Level "SUCCESS"
            } else {
                Write-Log "Failed to backup CA key: $keyBackupResult" -Level "ERROR"
                return $false
            }
        }
        catch {
            Write-Log "Error backing up CA key: $($_.Exception.Message)" -Level "ERROR"
            return $false
        }
        
        # Backup CA database and logs using certutil
        Write-Log "Backing up CA database and logs..."
        try {
            $dbBackupResult = & certutil -backupDB $dbBackupDir 2>&1
            if ($LASTEXITCODE -eq 0) {
                Write-Log "CA database and logs backed up successfully" -Level "SUCCESS"
                Write-Log "Database backup location: $dbBackupDir" -Level "SUCCESS"
            } else {
                Write-Log "Failed to backup CA database: $dbBackupResult" -Level "ERROR"
                return $false
            }
        }
        catch {
            Write-Log "Error backing up CA database: $($_.Exception.Message)" -Level "ERROR"
            return $false
        }
        
        # Export CA certificate for verification
        Write-Log "Exporting CA certificate for verification..."
        try {
            $caCertPath = Join-Path $BackupDir "CA-Certificate.cer"
            $certExportResult = & certutil -ca.cert $caCertPath 2>&1
            if ($LASTEXITCODE -eq 0) {
                Write-Log "CA certificate exported to: $caCertPath" -Level "SUCCESS"
            } else {
                Write-Log "Warning: Could not export CA certificate: $certExportResult" -Level "WARNING"
            }
        }
        catch {
            Write-Log "Warning: Error exporting CA certificate: $($_.Exception.Message)" -Level "WARNING"
        }
        
        return $true
    }
    catch {
        Write-Log "Error in CA key and database backup: $($_.Exception.Message)" -Level "ERROR"
        return $false
    }
}

# Function to backup certificates
function Backup-Certificates {
    param([string]$BackupDir)
    
    if (-not $IncludeCertificates) {
        Write-Log "Skipping certificate backup as requested" -Level "INFO"
        return
    }
    
    Write-Log "Backing up certificates..."
    
    try {
        $certsDir = Join-Path $BackupDir "Certificates"
        New-Item -ItemType Directory -Path $certsDir -Force | Out-Null
        
        # Backup CA certificate
        $caCert = Get-CACertificate -ErrorAction SilentlyContinue
        if ($caCert) {
            $caCertPath = Join-Path $certsDir "CA-Certificate.cer"
            $caCert | Out-File -FilePath $caCertPath -Encoding ASCII
            Write-Log "CA certificate backed up to $caCertPath" -Level "SUCCESS"
        }
        
        # Backup issued certificates (last 1000)
        $issuedCerts = Get-CACertificate -RequestStatus 3 -ErrorAction SilentlyContinue | Select-Object -First 1000
        if ($issuedCerts) {
            $issuedCerts | Export-Clixml -Path (Join-Path $certsDir "IssuedCertificates.xml")
            Write-Log "Backed up information for $($issuedCerts.Count) issued certificates" -Level "SUCCESS"
        }
        
        # Backup certificate store
        $certStore = Get-ChildItem -Path "Cert:\LocalMachine\My" -ErrorAction SilentlyContinue
        if ($certStore) {
            $certStore | Export-Clixml -Path (Join-Path $certsDir "CertificateStore.xml")
        }
        
        # Backup from CA database
        try {
            $dbCerts = Get-CACertificate -RequestStatus All -ErrorAction SilentlyContinue
            if ($dbCerts) {
                $dbCerts | Export-Clixml -Path (Join-Path $certsDir "DatabaseCertificates.xml")
                Write-Log "Backed up CA database certificate information" -Level "SUCCESS"
            }
        }
        catch {
            Write-Log "Could not access CA database: $($_.Exception.Message)" -Level "WARNING"
        }
    }
    catch {
        Write-Log "Error backing up certificates: $($_.Exception.Message)" -Level "ERROR"
    }
}

# Function to backup registry settings
function Backup-RegistrySettings {
    param([string]$BackupDir)
    
    if (-not $IncludeRegistry) {
        Write-Log "Skipping registry backup as requested" -Level "INFO"
        return
    }
    
    Write-Log "Backing up registry settings..."
    
    try {
        $registryDir = Join-Path $BackupDir "Registry"
        New-Item -ItemType Directory -Path $registryDir -Force | Out-Null
        
        # ADCS registry keys
        $adcsKeys = @(
            "HKLM:\SYSTEM\CurrentControlSet\Services\CertSvc",
            "HKLM:\SOFTWARE\Microsoft\Cryptography\Services",
            "HKLM:\SOFTWARE\Microsoft\EnterpriseCertificates",
            "HKLM:\SOFTWARE\Policies\Microsoft\Cryptography",
            "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Group Policy\History"
        )
        
        foreach ($key in $adcsKeys) {
            if (Test-Path $key) {
                $keyName = Split-Path $key -Leaf
                $regFile = Join-Path $registryDir "$keyName.reg"
                
                try {
                    reg export $key.Replace("HKLM:\", "HKEY_LOCAL_MACHINE\") $regFile /y | Out-Null
                    Write-Log "Exported registry key: $keyName" -Level "SUCCESS"
                }
                catch {
                    Write-Log "Could not export registry key $keyName : $($_.Exception.Message)" -Level "WARNING"
                }
            }
        }
    }
    catch {
        Write-Log "Error backing up registry settings: $($_.Exception.Message)" -Level "ERROR"
    }
}

# Function to backup IIS configuration
function Backup-IISConfiguration {
    param([string]$BackupDir)
    
    if (-not $IncludeIIS) {
        Write-Log "Skipping IIS backup as requested" -Level "INFO"
        return
    }
    
    Write-Log "Backing up IIS configuration..."
    
    try {
        # Check if IIS is installed
        $iisFeature = Get-WindowsFeature -Name IIS-WebServer -ErrorAction SilentlyContinue
        if ($iisFeature -and $iisFeature.InstallState -eq "Installed") {
            $iisDir = Join-Path $BackupDir "IIS"
            New-Item -ItemType Directory -Path $iisDir -Force | Out-Null
            
            # Export IIS configuration
            $appHostConfig = "$env:SystemRoot\System32\inetsrv\config\applicationHost.config"
            if (Test-Path $appHostConfig) {
                Copy-Item $appHostConfig (Join-Path $iisDir "applicationHost.config")
                Write-Log "IIS applicationHost.config backed up" -Level "SUCCESS"
            }
            
            # Export web.config files for ADCS
            $webConfigs = Get-ChildItem -Path "C:\Windows\System32\certsrv\*" -Filter "web.config" -Recurse -ErrorAction SilentlyContinue
            foreach ($config in $webConfigs) {
                $relativePath = $config.FullName.Replace("C:\Windows\System32\certsrv\", "")
                $destPath = Join-Path $iisDir $relativePath
                $destDir = Split-Path $destPath -Parent
                if (-not (Test-Path $destDir)) {
                    New-Item -ItemType Directory -Path $destDir -Force | Out-Null
                }
                Copy-Item $config.FullName $destPath
            }
            
            Write-Log "IIS configuration backed up" -Level "SUCCESS"
        } else {
            Write-Log "IIS is not installed, skipping IIS configuration backup" -Level "INFO"
        }
    }
    catch {
        Write-Log "Error backing up IIS configuration: $($_.Exception.Message)" -Level "ERROR"
    }
}

# Function to backup file system
function Backup-FileSystem {
    param([string]$BackupDir)
    
    Write-Log "Backing up ADCS file system components..."
    
    try {
        $filesystemDir = Join-Path $BackupDir "FileSystem"
        New-Item -ItemType Directory -Path $filesystemDir -Force | Out-Null
        
        # Backup ADCS directories
        $adcsDirectories = @(
            "C:\Windows\System32\certsrv",
            "C:\CAConfig" # Common CA config location
        )
        
        foreach ($dir in $adcsDirectories) {
            if (Test-Path $dir) {
                $dirName = Split-Path $dir -Leaf
                $destDir = Join-Path $filesystemDir $dirName
                Copy-Item -Path $dir -Destination $destDir -Recurse -Force -ErrorAction SilentlyContinue
                Write-Log "Backed up directory: $dirName" -Level "SUCCESS"
            }
        }
        
        # Backup specific ADCS files
        $adcsFiles = @(
            "C:\Windows\System32\certsrv\certenroll\*.crt",
            "C:\Windows\System32\certsrv\*.log"
        )
        
        foreach ($pattern in $adcsFiles) {
            $files = Get-ChildItem -Path $pattern -ErrorAction SilentlyContinue
            if ($files) {
                foreach ($file in $files) {
                    $destFile = Join-Path $filesystemDir $file.Name
                    Copy-Item $file.FullName $destFile -Force -ErrorAction SilentlyContinue
                }
                Write-Log "Backed up files matching: $pattern" -Level "SUCCESS"
            }
        }
    }
    catch {
        Write-Log "Error backing up file system: $($_.Exception.Message)" -Level "ERROR"
    }
}

# Function to gather CA information
function Get-CAInformation {
    Write-Log "Gathering CA information..."
    
    try {
        $caInfo = @{}
        
        # Get CA configuration
        try {
            $caConfig = Get-CACertificate -ErrorAction SilentlyContinue
            if ($caConfig) {
                $caInfo.Subject = $caConfig.Subject
                $caInfo.Issuer = $caConfig.Issuer
                $caInfo.SerialNumber = $caConfig.SerialNumber
                $caInfo.ValidFrom = $caConfig.NotBefore
                $caInfo.ValidTo = $caConfig.NotAfter
                $caInfo.Thumbprint = $caConfig.Thumbprint
                
                # Determine CA type
                if ($caConfig.Subject -eq $caConfig.Issuer) {
                    $caInfo.Type = "Root"
                    Write-Log "Detected Root CA: $($caConfig.Subject)" -Level "SUCCESS"
                } else {
                    $caInfo.Type = "Intermediate"
                    Write-Log "Detected Intermediate CA: $($caConfig.Subject)" -Level "SUCCESS"
                    Write-Log "Parent CA: $($caConfig.Issuer)" -Level "INFO"
                }
            }
        }
        catch {
            Write-Log "Could not retrieve CA certificate information: $($_.Exception.Message)" -Level "WARNING"
        }
        
        # Get CA name and configuration
        try {
            $caName = (Get-ItemProperty -Path "HKLM:\SYSTEM\CurrentControlSet\Services\CertSvc\Configuration" -ErrorAction SilentlyContinue).Active
            if ($caName) {
                $caInfo.CAName = $caName
                Write-Log "CA Name: $caName" -Level "SUCCESS"
            }
        }
        catch {
            Write-Log "Could not retrieve CA name: $($_.Exception.Message)" -Level "WARNING"
        }
        
        # Get CA database location
        try {
            $caRegPath = "HKLM:\SYSTEM\CurrentControlSet\Services\CertSvc\Configuration\$caName"
            $dbLocation = (Get-ItemProperty -Path $caRegPath -ErrorAction SilentlyContinue).DBDirectory
            $logLocation = (Get-ItemProperty -Path $caRegPath -ErrorAction SilentlyContinue).LogDirectory
            
            if ($dbLocation) { $caInfo.DatabaseLocation = $dbLocation }
            if ($logLocation) { $caInfo.LogLocation = $logLocation }
        }
        catch {
            Write-Log "Could not retrieve CA database configuration: $($_.Exception.Message)" -Level "WARNING"
        }
        
        # Get AIA and CDP URLs
        try {
            $aiaUrls = Get-CAAuthorityInformationAccess -ErrorAction SilentlyContinue
            $cdpUrls = Get-CACrlDistributionPoint -ErrorAction SilentlyContinue
            
            if ($aiaUrls) { $caInfo.AIAUrls = $aiaUrls }
            if ($cdpUrls) { $caInfo.CDPUrls = $cdpUrls }
        }
        catch {
            Write-Log "Could not retrieve AIA/CDP URLs: $($_.Exception.Message)" -Level "WARNING"
        }
        
        return $caInfo
    }
    catch {
        Write-Log "Error gathering CA information: $($_.Exception.Message)" -Level "ERROR"
        return @{}
    }
}

# Function to create backup manifest
function New-BackupManifest {
    param([string]$BackupDir)
    
    Write-Log "Creating backup manifest..."
    
    try {
        # Gather CA information
        $caInfo = Get-CAInformation
        
        $manifest = @{
            BackupDate = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
            SourceServer = $env:COMPUTERNAME
            SourceDomain = $env:USERDOMAIN
            OperatingSystem = (Get-WmiObject -Class Win32_OperatingSystem).Caption
            ADCSVersion = (Get-ItemProperty -Path "HKLM:\SOFTWARE\Microsoft\Cryptography\Services" -ErrorAction SilentlyContinue).Version
            CAInformation = $caInfo
            BackupComponents = @{
                Certificates = $IncludeCertificates
                Registry = $IncludeRegistry
                IIS = $IncludeIIS
                FileSystem = $true
                CAKeyAndDatabase = $true
            }
            BackupPath = $BackupDir
            ScriptVersion = "2.0"
            MigrationCompliance = "Microsoft Supported"
        }
        
        $manifestPath = Join-Path $BackupDir "BackupManifest.json"
        $manifest | ConvertTo-Json -Depth 5 | Out-File -FilePath $manifestPath -Encoding UTF8
        Write-Log "Backup manifest created: $manifestPath" -Level "SUCCESS"
        
        # Display CA information summary
        if ($caInfo.Count -gt 0) {
            Write-Log "CA Information Summary:" -Level "INFO"
            Write-Log "  Type: $($caInfo.Type)" -Level "INFO"
            Write-Log "  Subject: $($caInfo.Subject)" -Level "INFO"
            if ($caInfo.Type -eq "Intermediate") {
                Write-Log "  Issuer: $($caInfo.Issuer)" -Level "INFO"
            }
            Write-Log "  CA Name: $($caInfo.CAName)" -Level "INFO"
        }
    }
    catch {
        Write-Log "Error creating backup manifest: $($_.Exception.Message)" -Level "ERROR"
    }
}

# Main execution
try {
    Write-Log "Starting ADCS Configuration Backup" -Level "INFO"
    Write-Log "Backup Path: $BackupPath" -Level "INFO"
    
    # Create log file
    $script:LogFile = Join-Path $BackupPath "ADCS-Backup.log"
    New-Item -ItemType Directory -Path $BackupPath -Force | Out-Null
    
    # Check if ADCS is installed
    if (-not (Test-ADCSInstallation)) {
        Write-Log "ADCS is not installed. Exiting." -Level "ERROR"
        exit 1
    }
    
    # Perform backup operations (Microsoft supported sequence)
    Write-Log "Starting Microsoft-compliant backup sequence..." -Level "INFO"
    
    # Critical: Backup CA key and database first (required for supported migration)
    if (-not (Backup-CAKeyAndDatabase -BackupDir $BackupPath)) {
        Write-Log "CA key and database backup failed - this is required for supported migration" -Level "ERROR"
        Write-Log "Please resolve the issue and run the backup again" -Level "ERROR"
        exit 1
    }
    
    # Additional backup operations
    Backup-CertificateTemplates -BackupDir $BackupPath
    Backup-CAConfiguration -BackupDir $BackupPath
    Backup-Certificates -BackupDir $BackupPath
    Backup-RegistrySettings -BackupDir $BackupPath
    Backup-IISConfiguration -BackupDir $BackupPath
    Backup-FileSystem -BackupDir $BackupPath
    New-BackupManifest -BackupDir $BackupPath
    
    Write-Log "ADCS Configuration Backup completed successfully!" -Level "SUCCESS"
    Write-Log "Backup location: $BackupPath" -Level "SUCCESS"
    Write-Log "Review the backup manifest and log file for details" -Level "INFO"
    
    # Display backup summary
    $backupSize = (Get-ChildItem -Path $BackupPath -Recurse | Measure-Object -Property Length -Sum).Sum
    $backupSizeMB = [math]::Round($backupSize / 1MB, 2)
    Write-Log "Total backup size: $backupSizeMB MB" -Level "INFO"
}
catch {
    Write-Log "Fatal error during backup: $($_.Exception.Message)" -Level "ERROR"
    Write-Log "Stack trace: $($_.ScriptStackTrace)" -Level "ERROR"
    exit 1
}
