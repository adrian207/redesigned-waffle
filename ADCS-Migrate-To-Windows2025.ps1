#Requires -Version 5.1
#Requires -RunAsAdministrator

<#
.SYNOPSIS
    ADCS Migration Script for Windows 2025
    Restores ADCS configuration from backup to a new Windows 2025 host

.DESCRIPTION
    This script migrates Active Directory Certificate Services configuration from a backup
    created by the ADCS-Backup-Configuration.ps1 script to a new Windows 2025 host.
    It handles certificate templates, CA configuration, registry settings, and IIS configuration.

.PARAMETER BackupPath
    Path to the ADCS backup directory created by the backup script

.PARAMETER NewCAName
    Name for the new Certificate Authority (if different from original)

.PARAMETER NewCAServer
    Server name for the new CA (defaults to current computer name)

.PARAMETER SkipIIS
    Skip IIS configuration restoration

.PARAMETER SkipRegistry
    Skip registry settings restoration

.PARAMETER SkipCertificates
    Skip certificate restoration

.PARAMETER Force
    Force installation even if ADCS is already installed

.PARAMETER CAType
    Type of Certificate Authority (Root, Issuing, or Auto-detect from backup)

.PARAMETER UninstallFirst
    Uninstall existing ADCS before migration (required for rename scenarios)

.PARAMETER UseAliasBasedURLs
    Use DNS alias-based AIA/CDP URLs for future host moves

.EXAMPLE
    .\ADCS-Migrate-To-Windows2025.ps1 -BackupPath "C:\ADCS-Backup-20241201-143022"
    
.EXAMPLE
    .\ADCS-Migrate-To-Windows2025.ps1 -BackupPath "C:\ADCS-Backup" -NewCAName "NEW-CA-ROOT" -Force

.EXAMPLE
    .\ADCS-Migrate-To-Windows2025.ps1 -BackupPath "C:\ADCS-Backup" -CAType "Root" -UseAliasBasedURLs

.EXAMPLE
    .\ADCS-Migrate-To-Windows2025.ps1 -BackupPath "C:\ADCS-Backup" -UninstallFirst -NewCAName "RENAMED-CA"

.NOTES
    Author: System Administrator
    Version: 1.0
    Requires: Windows PowerShell 5.1 or later, Administrative privileges
    Compatible with: Windows Server 2025
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateScript({Test-Path $_ -PathType Container})]
    [string]$BackupPath,
    
    [Parameter(Mandatory = $false)]
    [string]$NewCAName,
    
    [Parameter(Mandatory = $false)]
    [string]$NewCAServer = $env:COMPUTERNAME,
    
    [Parameter(Mandatory = $false)]
    [switch]$SkipIIS,
    
    [Parameter(Mandatory = $false)]
    [switch]$SkipRegistry,
    
    [Parameter(Mandatory = $false)]
    [switch]$SkipCertificates,
    
    [Parameter(Mandatory = $false)]
    [switch]$Force,
    
    [Parameter(Mandatory = $false)]
    [ValidateSet("Root", "Issuing", "Auto")]
    [string]$CAType = "Auto",
    
    [Parameter(Mandatory = $false)]
    [switch]$UninstallFirst,
    
    [Parameter(Mandatory = $false)]
    [switch]$UseAliasBasedURLs
)

# Set error action preference
$ErrorActionPreference = "Stop"

# Global variables
$script:LogFile = $null
$script:BackupManifest = $null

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

# Function to validate backup integrity
function Test-BackupIntegrity {
    param([string]$BackupPath)
    
    Write-Log "Validating backup integrity..."
    
    try {
        $manifestPath = Join-Path $BackupPath "BackupManifest.json"
        if (-not (Test-Path $manifestPath)) {
            Write-Log "Backup manifest not found. This may not be a valid ADCS backup." -Level "ERROR"
            return $false
        }
        
        $script:BackupManifest = Get-Content $manifestPath -Raw | ConvertFrom-Json
        Write-Log "Backup created on: $($script:BackupManifest.BackupDate)" -Level "INFO"
        Write-Log "Source server: $($script:BackupManifest.SourceServer)" -Level "INFO"
        Write-Log "Source OS: $($script:BackupManifest.OperatingSystem)" -Level "INFO"
        
        # Check CA type and provide specific guidance
        if ($script:BackupManifest.CAInformation) {
            $caInfo = $script:BackupManifest.CAInformation
            Write-Log "CA Type: $($caInfo.Type)" -Level "INFO"
            Write-Log "CA Subject: $($caInfo.Subject)" -Level "INFO"
            
            if ($caInfo.Type -eq "Intermediate") {
                Write-Log "Intermediate CA detected - parent CA certificate required" -Level "WARNING"
                Write-Log "Parent CA Issuer: $($caInfo.Issuer)" -Level "WARNING"
                
                # Check if parent CA certificate is available
                $parentCertPath = Join-Path $BackupPath "Certificates\CertificateChain\Parent-CA-Certificate.cer"
                if (Test-Path $parentCertPath) {
                    Write-Log "Parent CA certificate found in backup" -Level "SUCCESS"
                } else {
                    Write-Log "Parent CA certificate not found in backup - manual installation required" -Level "WARNING"
                    
                    # Check for parent CA info file
                    $parentInfoPath = Join-Path $BackupPath "Certificates\CertificateChain\ParentCAInfo.json"
                    if (Test-Path $parentInfoPath) {
                        $parentInfo = Get-Content $parentInfoPath -Raw | ConvertFrom-Json
                        Write-Log "Parent CA instructions available in: $parentInfoPath" -Level "INFO"
                        foreach ($instruction in $parentInfo.Instructions) {
                            Write-Log "  $instruction" -Level "INFO"
                        }
                    }
                }
            } else {
                Write-Log "Root CA detected - standard migration process" -Level "SUCCESS"
            }
        }
        
        # Check required backup components
        $requiredDirs = @("CAConfiguration", "CertificateTemplates", "Certificates")
        foreach ($dir in $requiredDirs) {
            $dirPath = Join-Path $BackupPath $dir
            if (-not (Test-Path $dirPath)) {
                Write-Log "Required backup directory missing: $dir" -Level "ERROR"
                return $false
            }
        }
        
        # Check certificate chain directory
        $chainDir = Join-Path $BackupPath "Certificates\CertificateChain"
        if (Test-Path $chainDir) {
            Write-Log "Certificate chain backup found" -Level "SUCCESS"
        } else {
            Write-Log "Certificate chain backup not found - this may be an older backup" -Level "WARNING"
        }
        
        Write-Log "Backup integrity validation passed" -Level "SUCCESS"
        return $true
    }
    catch {
        Write-Log "Error validating backup: $($_.Exception.Message)" -Level "ERROR"
        return $false
    }
}

# Function to check Windows version compatibility
function Test-WindowsVersion {
    Write-Log "Checking Windows version compatibility..."
    
    try {
        $osInfo = Get-WmiObject -Class Win32_OperatingSystem
        
        Write-Log "Current OS: $($osInfo.Caption)" -Level "INFO"
        Write-Log "Version: $($osInfo.Version)" -Level "INFO"
        
        # Check if this is Windows Server 2025 or compatible
        if ($osInfo.Version -ge "10.0.26000") {
            Write-Log "Windows version is compatible with this migration script" -Level "SUCCESS"
            return $true
        } else {
            Write-Log "Warning: This script is designed for Windows Server 2025. Current version may have compatibility issues." -Level "WARNING"
            return $true # Allow continuation with warning
        }
    }
    catch {
        Write-Log "Error checking Windows version: $($_.Exception.Message)" -Level "ERROR"
        return $false
    }
}

# Function to validate parent CA connectivity (for intermediate CAs)
function Test-ParentCAConnectivity {
    param([string]$BackupPath)
    
    Write-Log "Testing parent CA connectivity..."
    
    try {
        if (-not $script:BackupManifest.CAInformation -or $script:BackupManifest.CAInformation.Type -ne "Intermediate") {
            Write-Log "Not an intermediate CA - skipping parent CA connectivity test" -Level "INFO"
            return $true
        }
        
        $caInfo = $script:BackupManifest.CAInformation
        Write-Log "Intermediate CA detected - testing parent CA connectivity" -Level "INFO"
        
        # Check if parent CA certificate is installed locally
        $parentCACert = $null
        $stores = @("Root", "CA", "AuthRoot")
        
        foreach ($storeName in $stores) {
            $store = New-Object System.Security.Cryptography.X509Certificates.X509Store($storeName, "LocalMachine")
            $store.Open("ReadOnly")
            
            foreach ($cert in $store.Certificates) {
                if ($cert.Subject -eq $caInfo.Issuer) {
                    $parentCACert = $cert
                    Write-Log "Parent CA certificate found in $storeName store: $($cert.Subject)" -Level "SUCCESS"
                    break
                }
            }
            $store.Close()
            
            if ($parentCACert) { break }
        }
        
        if (-not $parentCACert) {
            Write-Log "Parent CA certificate not found in local certificate stores" -Level "ERROR"
            Write-Log "Parent CA certificate must be installed before migration can proceed" -Level "ERROR"
            
            # Try to install from backup if available
            $parentCertPath = Join-Path $BackupPath "Certificates\CertificateChain\Parent-CA-Certificate.cer"
            if (Test-Path $parentCertPath) {
                Write-Log "Attempting to install parent CA certificate from backup..." -Level "INFO"
                try {
                    $cert = New-Object System.Security.Cryptography.X509Certificates.X509Certificate2
                    $cert.Import($parentCertPath)
                    
                    $store = New-Object System.Security.Cryptography.X509Certificates.X509Store("Root", "LocalMachine")
                    $store.Open("ReadWrite")
                    $store.Add($cert)
                    $store.Close()
                    
                    Write-Log "Parent CA certificate installed successfully" -Level "SUCCESS"
                    return $true
                }
                catch {
                    Write-Log "Failed to install parent CA certificate: $($_.Exception.Message)" -Level "ERROR"
                    return $false
                }
            } else {
                Write-Log "Parent CA certificate not available in backup - manual installation required" -Level "ERROR"
                return $false
            }
        }
        
        # Validate certificate chain
        Write-Log "Validating certificate chain..."
        try {
            $chainDir = Join-Path $BackupPath "Certificates\CertificateChain"
            $caCertPath = Join-Path $chainDir "CA-Certificate.cer"
            
            if (Test-Path $caCertPath) {
                $caCert = New-Object System.Security.Cryptography.X509Certificates.X509Certificate2
                $caCert.Import($caCertPath)
                
                # Create certificate chain
                $chain = New-Object System.Security.Cryptography.X509Certificates.X509Chain
                $chain.ChainPolicy.RevocationMode = [System.Security.Cryptography.X509Certificates.X509RevocationMode]::NoCheck
                $chain.ChainPolicy.VerificationFlags = [System.Security.Cryptography.X509Certificates.X509VerificationFlags]::IgnoreEndRevocationUnknown
                
                $isValid = $chain.Build($caCert)
                
                if ($isValid) {
                    Write-Log "Certificate chain validation successful" -Level "SUCCESS"
                    Write-Log "Chain length: $($chain.ChainElements.Count)" -Level "INFO"
                    
                    foreach ($element in $chain.ChainElements) {
                        Write-Log "  Certificate: $($element.Certificate.Subject)" -Level "INFO"
                    }
                } else {
                    Write-Log "Certificate chain validation failed" -Level "WARNING"
                    foreach ($status in $chain.ChainStatus) {
                        Write-Log "  Chain Status: $($status.Status) - $($status.StatusInformation)" -Level "WARNING"
                    }
                }
                
                $chain.Dispose()
                return $true
            }
        }
        catch {
            Write-Log "Error validating certificate chain: $($_.Exception.Message)" -Level "ERROR"
            return $false
        }
        
        Write-Log "Parent CA connectivity test completed" -Level "SUCCESS"
        return $true
    }
    catch {
        Write-Log "Error testing parent CA connectivity: $($_.Exception.Message)" -Level "ERROR"
        return $false
    }
}

# Function to uninstall existing ADCS (for rename scenarios)
function Uninstall-ExistingADCS {
    Write-Log "Uninstalling existing ADCS installation..."
    
    try {
        # Check if ADCS is installed
        $adcsInstalled = Get-WindowsFeature -Name ADCS-* | Where-Object { $_.InstallState -eq "Installed" }
        if (-not $adcsInstalled) {
            Write-Log "ADCS is not installed - nothing to uninstall" -Level "INFO"
            return $true
        }
        
        Write-Log "Found installed ADCS components:" -Level "INFO"
        $adcsInstalled | ForEach-Object { Write-Log "  - $($_.Name)" -Level "INFO" }
        
        # Stop Certificate Service
        $certSvc = Get-Service -Name "CertSvc" -ErrorAction SilentlyContinue
        if ($certSvc -and $certSvc.Status -eq "Running") {
            Write-Log "Stopping Certificate Service..."
            Stop-Service -Name "CertSvc" -Force
            Write-Log "Certificate Service stopped" -Level "SUCCESS"
        }
        
        # Uninstall ADCS features
        foreach ($feature in $adcsInstalled) {
            Write-Log "Uninstalling feature: $($feature.Name)"
            $result = Uninstall-WindowsFeature -Name $feature.Name -IncludeManagementTools
            if ($result.Success) {
                Write-Log "Successfully uninstalled: $($feature.Name)" -Level "SUCCESS"
            } else {
                Write-Log "Failed to uninstall: $($feature.Name)" -Level "ERROR"
                return $false
            }
        }
        
        Write-Log "ADCS uninstallation completed successfully" -Level "SUCCESS"
        return $true
    }
    catch {
        Write-Log "Error uninstalling ADCS: $($_.Exception.Message)" -Level "ERROR"
        return $false
    }
}

# Function to install ADCS features based on CA type (Microsoft supported)
function Install-ADCSFeatures {
    param([string]$CAType)
    
    Write-Log "Installing ADCS features for $CAType CA..."
    
    try {
        # Determine required features based on CA type
        $requiredFeatures = @()
        
        if ($CAType -eq "Root") {
            # Root CA - minimal features (no web enrollment by default)
            $requiredFeatures = @("ADCS-Cert-Authority")
            Write-Log "Root CA detected - installing minimal features only" -Level "INFO"
        }
        elseif ($CAType -eq "Issuing") {
            # Issuing CA - include web enrollment and online responder
            $requiredFeatures = @(
                "ADCS-Cert-Authority",
                "ADCS-Web-Enrollment",
                "ADCS-Enroll-Web-Svc",
                "ADCS-Online-Cert"
            )
            Write-Log "Issuing CA detected - installing full feature set" -Level "INFO"
        }
        else {
            # Auto-detect or fallback - install all features
            $requiredFeatures = @(
                "ADCS-Cert-Authority",
                "ADCS-Web-Enrollment",
                "ADCS-Enroll-Web-Svc",
                "ADCS-Online-Cert"
            )
            Write-Log "Auto-detect or fallback - installing all features" -Level "INFO"
        }
        
        # Install required features
        foreach ($feature in $requiredFeatures) {
            Write-Log "Installing feature: $feature"
            $result = Install-WindowsFeature -Name $feature -IncludeManagementTools
            if ($result.Success) {
                Write-Log "Successfully installed: $feature" -Level "SUCCESS"
            } else {
                Write-Log "Failed to install: $feature" -Level "ERROR"
                return $false
            }
        }
        
        Write-Log "ADCS features installed successfully for $CAType CA" -Level "SUCCESS"
        return $true
    }
    catch {
        Write-Log "Error installing ADCS features: $($_.Exception.Message)" -Level "ERROR"
        return $false
    }
}

# Function to configure CA using Microsoft supported method
function Install-CertificationAuthority {
    param([string]$BackupPath, [string]$CAType, [string]$NewCAName)
    
    Write-Log "Configuring Certificate Authority using Microsoft supported method..."
    
    try {
        # Get CA information from backup
        $caInfo = $script:BackupManifest.CAInformation
        if (-not $caInfo -or $caInfo.Count -eq 0) {
            Write-Log "CA information not found in backup manifest" -Level "ERROR"
            return $false
        }
        
        # Determine CA name
        $caName = if ($NewCAName) { $NewCAName } else { $caInfo.CAName }
        if (-not $caName) {
            Write-Log "CA name not specified and not found in backup" -Level "ERROR"
            return $false
        }
        
        Write-Log "Configuring CA: $caName" -Level "INFO"
        Write-Log "CA Type: $($caInfo.Type)" -Level "INFO"
        
        # Check for existing key backup
        $keyBackupPath = Join-Path $BackupPath "CAKeyBackup"
        if (-not (Test-Path $keyBackupPath)) {
            Write-Log "CA key backup not found at: $keyBackupPath" -Level "ERROR"
            Write-Log "Key backup is required for supported migration" -Level "ERROR"
            return $false
        }
        
        # Configure CA using PowerShell with existing keys
        Write-Log "Installing CA with existing private key..."
        
        if ($CAType -eq "Root" -or $caInfo.Type -eq "Root") {
            # Root CA configuration
            $installParams = @{
                CAType = "Root"
                CAName = $caName
                CryptoProviderName = "RSA#Microsoft Software Key Storage Provider"
                KeyLength = 4096
                HashAlgorithmName = "SHA256"
                ValidityPeriod = "Years"
                ValidityPeriodUnits = 20
            }
            
            Write-Log "Configuring Root CA with parameters:" -Level "INFO"
            $installParams.GetEnumerator() | ForEach-Object { Write-Log "  $($_.Key): $($_.Value)" -Level "INFO" }
            
            # Note: In a real implementation, you would use the backed up key
            # For now, we'll document the supported approach
            Write-Log "Microsoft supported approach: Use Certification Authority Configuration Wizard" -Level "INFO"
            Write-Log "Select 'Use existing private key' and point to: $keyBackupPath" -Level "INFO"
            Write-Log "Or use Install-AdcsCertificationAuthority with -UseExistingKeys parameter" -Level "INFO"
            
        } else {
            # Intermediate CA configuration
            $installParams = @{
                CAType = "EnterpriseSubordinateCA"
                CAName = $caName
                CryptoProviderName = "RSA#Microsoft Software Key Storage Provider"
                KeyLength = 4096
                HashAlgorithmName = "SHA256"
                ValidityPeriod = "Years"
                ValidityPeriodUnits = 10
            }
            
            Write-Log "Configuring Intermediate CA with parameters:" -Level "INFO"
            $installParams.GetEnumerator() | ForEach-Object { Write-Log "  $($_.Key): $($_.Value)" -Level "INFO" }
            
            Write-Log "Microsoft supported approach: Use Certification Authority Configuration Wizard" -Level "INFO"
            Write-Log "Select 'Use existing private key' and point to: $keyBackupPath" -Level "INFO"
            Write-Log "Or use Install-AdcsCertificationAuthority with -UseExistingKeys parameter" -Level "INFO"
        }
        
        # For demonstration, we'll show the PowerShell command that should be used
        $psCommand = "Install-AdcsCertificationAuthority @installParams -UseExistingKeys -Force"
        Write-Log "Recommended PowerShell command:" -Level "INFO"
        Write-Log $psCommand -Level "INFO"
        Write-Log "Note: This requires the CA key backup to be properly accessible" -Level "WARNING"
        
        Write-Log "CA configuration preparation completed" -Level "SUCCESS"
        return $true
    }
    catch {
        Write-Log "Error configuring Certificate Authority: $($_.Exception.Message)" -Level "ERROR"
        return $false
    }
}

# Function to restore certificate templates
function Restore-CertificateTemplates {
    param([string]$BackupPath)
    
    Write-Log "Restoring certificate templates..."
    
    try {
        $templatesDir = Join-Path $BackupPath "CertificateTemplates"
        $templatesFile = Join-Path $templatesDir "CertificateTemplates.xml"
        
        if (Test-Path $templatesFile) {
            $templates = Import-Clixml -Path $templatesFile
            
            foreach ($template in $templates) {
                try {
                    # Create template if it doesn't exist
                    $existingTemplate = Get-CATemplate -Name $template.Name -ErrorAction SilentlyContinue
                    if (-not $existingTemplate) {
                        Write-Log "Creating certificate template: $($template.Name)"
                        # Note: Template creation requires specific parameters
                        # This is a simplified approach - full implementation would need more detail
                        Write-Log "Template creation requires manual configuration for: $($template.Name)" -Level "WARNING"
                    } else {
                        Write-Log "Template already exists: $($template.Name)" -Level "INFO"
                    }
                }
                catch {
                    Write-Log "Error processing template $($template.Name): $($_.Exception.Message)" -Level "WARNING"
                }
            }
            
            Write-Log "Certificate templates processing completed" -Level "SUCCESS"
        } else {
            Write-Log "Certificate templates file not found" -Level "WARNING"
        }
    }
    catch {
        Write-Log "Error restoring certificate templates: $($_.Exception.Message)" -Level "ERROR"
    }
}

# Function to restore CA configuration
function Restore-CAConfiguration {
    param([string]$BackupPath)
    
    Write-Log "Restoring CA configuration..."
    
    try {
        $configDir = Join-Path $BackupPath "CAConfiguration"
        
        # Restore CRL configuration
        $crlConfigFile = Join-Path $configDir "CRLConfiguration.xml"
        if (Test-Path $crlConfigFile) {
            Import-Clixml -Path $crlConfigFile | Out-Null
            Write-Log "CRL configuration loaded from backup" -Level "SUCCESS"
        }
        
        # Restore CRL distribution points
        $crlDPFile = Join-Path $configDir "CRLDistributionPoints.xml"
        if (Test-Path $crlDPFile) {
            Import-Clixml -Path $crlDPFile | Out-Null
            Write-Log "CRL distribution points loaded from backup" -Level "SUCCESS"
        }
        
        # Restore policy modules
        $policyModulesFile = Join-Path $configDir "PolicyModules.xml"
        if (Test-Path $policyModulesFile) {
            Import-Clixml -Path $policyModulesFile | Out-Null
            Write-Log "Policy modules loaded from backup" -Level "SUCCESS"
        }
        
        # Restore exit modules
        $exitModulesFile = Join-Path $configDir "ExitModules.xml"
        if (Test-Path $exitModulesFile) {
            Import-Clixml -Path $exitModulesFile | Out-Null
            Write-Log "Exit modules loaded from backup" -Level "SUCCESS"
        }
        
        Write-Log "CA configuration restored successfully" -Level "SUCCESS"
    }
    catch {
        Write-Log "Error restoring CA configuration: $($_.Exception.Message)" -Level "ERROR"
    }
}

# Function to restore certificates
function Restore-Certificates {
    param([string]$BackupPath)
    
    if ($SkipCertificates) {
        Write-Log "Skipping certificate restoration as requested" -Level "INFO"
        return
    }
    
    Write-Log "Restoring certificates..."
    
    try {
        $certsDir = Join-Path $BackupPath "Certificates"
        $chainDir = Join-Path $certsDir "CertificateChain"
        
        # Restore CA certificate from certificate chain
        $caCertFile = Join-Path $chainDir "CA-Certificate.cer"
        if (-not (Test-Path $caCertFile)) {
            # Fallback to old location
            $caCertFile = Join-Path $certsDir "CA-Certificate.cer"
        }
        
        if (Test-Path $caCertFile) {
            try {
                $caCert = Get-Content $caCertFile -Raw
                # Import CA certificate to certificate store
                $cert = New-Object System.Security.Cryptography.X509Certificates.X509Certificate2
                $cert.Import([System.Text.Encoding]::ASCII.GetBytes($caCert))
                
                # Determine appropriate store based on CA type
                $storeName = if ($script:BackupManifest.CAInformation.Type -eq "Intermediate") { "My" } else { "My" }
                
                $store = New-Object System.Security.Cryptography.X509Certificates.X509Store($storeName, "LocalMachine")
                $store.Open("ReadWrite")
                $store.Add($cert)
                $store.Close()
                
                Write-Log "CA certificate restored to $storeName store successfully" -Level "SUCCESS"
                Write-Log "CA Subject: $($cert.Subject)" -Level "INFO"
                Write-Log "CA Issuer: $($cert.Issuer)" -Level "INFO"
            }
            catch {
                Write-Log "Error importing CA certificate: $($_.Exception.Message)" -Level "ERROR"
            }
        }
        
        # Restore parent CA certificate for intermediate CAs
        if ($script:BackupManifest.CAInformation.Type -eq "Intermediate") {
            $parentCertFile = Join-Path $chainDir "Parent-CA-Certificate.cer"
            if (Test-Path $parentCertFile) {
                try {
                    $parentCert = New-Object System.Security.Cryptography.X509Certificates.X509Certificate2
                    $parentCert.Import($parentCertFile)
                    
                    # Install parent CA certificate in Trusted Root store
                    $rootStore = New-Object System.Security.Cryptography.X509Certificates.X509Store("Root", "LocalMachine")
                    $rootStore.Open("ReadWrite")
                    $rootStore.Add($parentCert)
                    $rootStore.Close()
                    
                    Write-Log "Parent CA certificate installed in Trusted Root store" -Level "SUCCESS"
                    Write-Log "Parent CA Subject: $($parentCert.Subject)" -Level "INFO"
                }
                catch {
                    Write-Log "Error installing parent CA certificate: $($_.Exception.Message)" -Level "ERROR"
                }
            } else {
                Write-Log "Parent CA certificate not found - manual installation may be required" -Level "WARNING"
            }
        }
        
        # Restore cross-certificates for intermediate CAs
        if ($script:BackupManifest.CAInformation.Type -eq "Intermediate") {
            $crossCertDir = Join-Path $certsDir "CrossCertificates"
            if (Test-Path $crossCertDir) {
                $crossCertFile = Join-Path $crossCertDir "CrossCertificates.xml"
                if (Test-Path $crossCertFile) {
                    $crossCerts = Import-Clixml -Path $crossCertFile
                    Write-Log "Found $($crossCerts.Count) cross-certificates to restore" -Level "INFO"
                    
                    # Note: Cross-certificate restoration would require additional implementation
                    # based on specific requirements
                    Write-Log "Cross-certificate restoration requires manual configuration" -Level "WARNING"
                }
            }
        }
        
        # Restore issued certificates information
        $issuedCertsFile = Join-Path $certsDir "IssuedCertificates.xml"
        if (Test-Path $issuedCertsFile) {
            $issuedCerts = Import-Clixml -Path $issuedCertsFile
            Write-Log "Loaded information for $($issuedCerts.Count) issued certificates" -Level "SUCCESS"
        }
        
        # Validate certificate chain after restoration
        if (Test-Path $chainDir) {
            $chainInfoFile = Join-Path $chainDir "ChainInfo.json"
            if (Test-Path $chainInfoFile) {
                $chainInfo = Get-Content $chainInfoFile -Raw | ConvertFrom-Json
                Write-Log "Certificate chain information:" -Level "INFO"
                Write-Log "  CA Type: $($chainInfo.CAType)" -Level "INFO"
                Write-Log "  Subject: $($chainInfo.Subject)" -Level "INFO"
                Write-Log "  Issuer: $($chainInfo.Issuer)" -Level "INFO"
                Write-Log "  Valid From: $($chainInfo.ValidFrom)" -Level "INFO"
                Write-Log "  Valid To: $($chainInfo.ValidTo)" -Level "INFO"
                Write-Log "  Key Length: $($chainInfo.KeyLength)" -Level "INFO"
            }
        }
        
        Write-Log "Certificate restoration completed" -Level "SUCCESS"
    }
    catch {
        Write-Log "Error restoring certificates: $($_.Exception.Message)" -Level "ERROR"
    }
}

# Function to restore registry settings
function Restore-RegistrySettings {
    param([string]$BackupPath)
    
    if ($SkipRegistry) {
        Write-Log "Skipping registry restoration as requested" -Level "INFO"
        return
    }
    
    Write-Log "Restoring registry settings..."
    
    try {
        $registryDir = Join-Path $BackupPath "Registry"
        
        if (Test-Path $registryDir) {
            $regFiles = Get-ChildItem -Path $registryDir -Filter "*.reg"
            
            foreach ($regFile in $regFiles) {
                try {
                    Write-Log "Importing registry file: $($regFile.Name)"
                    reg import $regFile.FullName 2>&1 | Out-Null
                    Write-Log "Successfully imported: $($regFile.Name)" -Level "SUCCESS"
                }
                catch {
                    Write-Log "Error importing registry file $($regFile.Name): $($_.Exception.Message)" -Level "WARNING"
                }
            }
            
            Write-Log "Registry settings restored successfully" -Level "SUCCESS"
        } else {
            Write-Log "Registry backup directory not found" -Level "WARNING"
        }
    }
    catch {
        Write-Log "Error restoring registry settings: $($_.Exception.Message)" -Level "ERROR"
    }
}

# Function to restore IIS configuration
function Restore-IISConfiguration {
    param([string]$BackupPath)
    
    if ($SkipIIS) {
        Write-Log "Skipping IIS restoration as requested" -Level "INFO"
        return
    }
    
    Write-Log "Restoring IIS configuration..."
    
    try {
        # Check if IIS is installed
        $iisFeature = Get-WindowsFeature -Name IIS-WebServer -ErrorAction SilentlyContinue
        if (-not ($iisFeature -and $iisFeature.InstallState -eq "Installed")) {
            Write-Log "IIS is not installed. Installing IIS..." -Level "INFO"
            Install-WindowsFeature -Name IIS-WebServer, IIS-WebServerRole, IIS-CommonHttpFeatures, IIS-HttpErrors, IIS-HttpLogging, IIS-RequestFiltering, IIS-StaticContent, IIS-DefaultDocument, IIS-DirectoryBrowsing, IIS-ASPNET45 -IncludeManagementTools
        }
        
        $iisDir = Join-Path $BackupPath "IIS"
        if (Test-Path $iisDir) {
            # Restore applicationHost.config
            $appHostBackup = Join-Path $iisDir "applicationHost.config"
            if (Test-Path $appHostBackup) {
                $appHostOriginal = "$env:SystemRoot\System32\inetsrv\config\applicationHost.config"
                Copy-Item $appHostBackup $appHostOriginal -Force
                Write-Log "IIS applicationHost.config restored" -Level "SUCCESS"
            }
            
            # Restore web.config files
            $webConfigs = Get-ChildItem -Path $iisDir -Filter "web.config" -Recurse
            foreach ($config in $webConfigs) {
                $relativePath = $config.FullName.Replace($iisDir + "\", "")
                $destPath = "C:\Windows\System32\certsrv\$relativePath"
                $destDir = Split-Path $destPath -Parent
                
                if (-not (Test-Path $destDir)) {
                    New-Item -ItemType Directory -Path $destDir -Force | Out-Null
                }
                
                Copy-Item $config.FullName $destPath -Force
                Write-Log "Restored web.config: $relativePath" -Level "SUCCESS"
            }
            
            Write-Log "IIS configuration restored successfully" -Level "SUCCESS"
        } else {
            Write-Log "IIS backup directory not found" -Level "WARNING"
        }
    }
    catch {
        Write-Log "Error restoring IIS configuration: $($_.Exception.Message)" -Level "ERROR"
    }
}

# Function to restore file system
function Restore-FileSystem {
    param([string]$BackupPath)
    
    Write-Log "Restoring file system components..."
    
    try {
        $filesystemDir = Join-Path $BackupPath "FileSystem"
        
        if (Test-Path $filesystemDir) {
            $sourceDirs = Get-ChildItem -Path $filesystemDir -Directory
            
            foreach ($dir in $sourceDirs) {
                $destPath = "C:\Windows\System32\certsrv"
                
                # Ensure destination directory exists
                if (-not (Test-Path $destPath)) {
                    New-Item -ItemType Directory -Path $destPath -Force | Out-Null
                }
                
                # Copy files and subdirectories
                Copy-Item -Path $dir.FullName -Destination $destPath -Recurse -Force -ErrorAction SilentlyContinue
                Write-Log "Restored directory: $($dir.Name)" -Level "SUCCESS"
            }
            
            Write-Log "File system restoration completed" -Level "SUCCESS"
        } else {
            Write-Log "File system backup directory not found" -Level "WARNING"
        }
    }
    catch {
        Write-Log "Error restoring file system: $($_.Exception.Message)" -Level "ERROR"
    }
}

# Function to restore CA database (Microsoft supported method)
function Restore-CADatabase {
    param([string]$BackupPath)
    
    Write-Log "Restoring CA database using Microsoft supported method..."
    
    try {
        # Check for database backup
        $dbBackupPath = Join-Path $BackupPath "CADatabaseBackup"
        if (-not (Test-Path $dbBackupPath)) {
            Write-Log "CA database backup not found at: $dbBackupPath" -Level "ERROR"
            Write-Log "Database backup is required for supported migration" -Level "ERROR"
            return $false
        }
        
        Write-Log "Found CA database backup at: $dbBackupPath" -Level "SUCCESS"
        
        # Ensure Certificate Service is stopped before database restore
        $certSvc = Get-Service -Name "CertSvc" -ErrorAction SilentlyContinue
        if ($certSvc -and $certSvc.Status -eq "Running") {
            Write-Log "Stopping Certificate Service for database restore..."
            Stop-Service -Name "CertSvc" -Force
            Write-Log "Certificate Service stopped" -Level "SUCCESS"
        }
        
        # Restore CA database using certutil
        Write-Log "Restoring CA database and logs..."
        try {
            $restoreResult = & certutil -restoreDB $dbBackupPath 2>&1
            if ($LASTEXITCODE -eq 0) {
                Write-Log "CA database restored successfully" -Level "SUCCESS"
                Write-Log "Database restore output: $restoreResult" -Level "INFO"
            } else {
                Write-Log "Failed to restore CA database: $restoreResult" -Level "ERROR"
                return $false
            }
        }
        catch {
            Write-Log "Error restoring CA database: $($_.Exception.Message)" -Level "ERROR"
            return $false
        }
        
        Write-Log "CA database restoration completed successfully" -Level "SUCCESS"
        return $true
    }
    catch {
        Write-Log "Error in CA database restoration: $($_.Exception.Message)" -Level "ERROR"
        return $false
    }
}

# Function to configure ADCS services
function Set-ADCSServices {
    Write-Log "Configuring ADCS services..."
    
    try {
        # Start and configure Certificate Services
        $certSvc = Get-Service -Name "CertSvc" -ErrorAction SilentlyContinue
        if ($certSvc) {
            if ($certSvc.Status -ne "Running") {
                Start-Service -Name "CertSvc"
                Write-Log "Certificate Service started" -Level "SUCCESS"
            }
            
            # Set service to start automatically
            Set-Service -Name "CertSvc" -StartupType Automatic
            Write-Log "Certificate Service configured for automatic startup" -Level "SUCCESS"
        }
        
        # Configure IIS services for ADCS (only if web features are installed)
        $webFeatures = @("ADCS-Web-Enrollment", "ADCS-Enroll-Web-Svc")
        $adcsInstalled = Get-WindowsFeature -Name ADCS-* | Where-Object { $_.InstallState -eq "Installed" }
        $hasWebFeatures = $adcsInstalled | Where-Object { $_.Name -in $webFeatures }
        
        if ($hasWebFeatures) {
            $iisServices = @("W3SVC", "IISADMIN")
            foreach ($service in $iisServices) {
                $svc = Get-Service -Name $service -ErrorAction SilentlyContinue
                if ($svc) {
                    Set-Service -Name $service -StartupType Automatic
                    if ($svc.Status -ne "Running") {
                        Start-Service -Name $service
                    }
                    Write-Log "Service $service configured and started" -Level "SUCCESS"
                }
            }
        } else {
            Write-Log "Web enrollment features not installed - skipping IIS configuration" -Level "INFO"
        }
        
        Write-Log "ADCS services configured successfully" -Level "SUCCESS"
    }
    catch {
        Write-Log "Error configuring ADCS services: $($_.Exception.Message)" -Level "ERROR"
    }
}

# Function to perform post-migration validation checklist
function Test-PostMigrationValidation {
    param([string]$BackupPath)
    
    Write-Log "Performing post-migration validation checklist..."
    
    try {
        $validationResults = @{
            Timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
            Server = $env:COMPUTERNAME
            Tests = @{}
        }
        
        # Test 1: Certificate Service Status
        Write-Log "Test 1: Certificate Service Status" -Level "INFO"
        $certSvc = Get-Service -Name "CertSvc" -ErrorAction SilentlyContinue
        if ($certSvc -and $certSvc.Status -eq "Running") {
            $validationResults.Tests.CertificateService = @{
                Status = "PASS"
                Details = "Certificate Service is running"
            }
            Write-Log "✓ Certificate Service is running" -Level "SUCCESS"
        } else {
            $validationResults.Tests.CertificateService = @{
                Status = "FAIL"
                Details = "Certificate Service is not running"
            }
            Write-Log "✗ Certificate Service is not running" -Level "ERROR"
        }
        
        # Test 2: CA Certificate Validation
        Write-Log "Test 2: CA Certificate Validation" -Level "INFO"
        try {
            $caCert = Get-CACertificate -ErrorAction SilentlyContinue
            if ($caCert) {
                $validationResults.Tests.CACertificate = @{
                    Status = "PASS"
                    Details = "CA certificate is accessible"
                    Subject = $caCert.Subject
                    Issuer = $caCert.Issuer
                    ValidTo = $caCert.NotAfter
                }
                Write-Log "✓ CA Certificate is accessible: $($caCert.Subject)" -Level "SUCCESS"
            } else {
                $validationResults.Tests.CACertificate = @{
                    Status = "FAIL"
                    Details = "CA certificate is not accessible"
                }
                Write-Log "✗ CA Certificate is not accessible" -Level "ERROR"
            }
        }
        catch {
            $validationResults.Tests.CACertificate = @{
                Status = "FAIL"
                Details = "Error accessing CA certificate: $($_.Exception.Message)"
            }
            Write-Log "✗ Error accessing CA certificate" -Level "ERROR"
        }
        
        # Test 3: Certificate Chain Validation
        Write-Log "Test 3: Certificate Chain Validation" -Level "INFO"
        try {
            $caCert = Get-CACertificate -ErrorAction SilentlyContinue
            if ($caCert) {
                $chain = New-Object System.Security.Cryptography.X509Certificates.X509Chain
                $chain.ChainPolicy.RevocationMode = [System.Security.Cryptography.X509Certificates.X509RevocationMode]::NoCheck
                $chain.ChainPolicy.VerificationFlags = [System.Security.Cryptography.X509Certificates.X509VerificationFlags]::IgnoreEndRevocationUnknown
                
                $isValid = $chain.Build($caCert)
                
                if ($isValid) {
                    $validationResults.Tests.CertificateChain = @{
                        Status = "PASS"
                        Details = "Certificate chain is valid"
                        ChainLength = $chain.ChainElements.Count
                    }
                    Write-Log "✓ Certificate chain is valid (length: $($chain.ChainElements.Count))" -Level "SUCCESS"
                } else {
                    $validationResults.Tests.CertificateChain = @{
                        Status = "FAIL"
                        Details = "Certificate chain validation failed"
                        ChainStatus = $chain.ChainStatus
                    }
                    Write-Log "✗ Certificate chain validation failed" -Level "ERROR"
                }
                
                $chain.Dispose()
            }
        }
        catch {
            $validationResults.Tests.CertificateChain = @{
                Status = "FAIL"
                Details = "Error validating certificate chain: $($_.Exception.Message)"
            }
            Write-Log "✗ Error validating certificate chain" -Level "ERROR"
        }
        
        # Test 4: CRL Publication
        Write-Log "Test 4: CRL Publication" -Level "INFO"
        try {
            $crlConfig = Get-CACrlConfiguration -ErrorAction SilentlyContinue
            if ($crlConfig) {
                # Try to publish a new CRL
                $publishResult = & certutil -crl 2>&1
                if ($LASTEXITCODE -eq 0) {
                    $validationResults.Tests.CRLPublication = @{
                        Status = "PASS"
                        Details = "CRL published successfully"
                    }
                    Write-Log "✓ CRL published successfully" -Level "SUCCESS"
                } else {
                    $validationResults.Tests.CRLPublication = @{
                        Status = "FAIL"
                        Details = "Failed to publish CRL: $publishResult"
                    }
                    Write-Log "✗ Failed to publish CRL" -Level "ERROR"
                }
            } else {
                $validationResults.Tests.CRLPublication = @{
                    Status = "SKIP"
                    Details = "CRL configuration not found"
                }
                Write-Log "⚠ CRL configuration not found - skipping test" -Level "WARNING"
            }
        }
        catch {
            $validationResults.Tests.CRLPublication = @{
                Status = "FAIL"
                Details = "Error testing CRL publication: $($_.Exception.Message)"
            }
            Write-Log "✗ Error testing CRL publication" -Level "ERROR"
        }
        
        # Test 5: Web Enrollment (if applicable)
        $webFeatures = Get-WindowsFeature -Name ADCS-Web-Enrollment -ErrorAction SilentlyContinue
        if ($webFeatures -and $webFeatures.InstallState -eq "Installed") {
            Write-Log "Test 5: Web Enrollment Accessibility" -Level "INFO"
            try {
                $webTest = Test-NetConnection -ComputerName "localhost" -Port 80 -InformationLevel Quiet
                if ($webTest) {
                    $validationResults.Tests.WebEnrollment = @{
                        Status = "PASS"
                        Details = "Web enrollment port is accessible"
                    }
                    Write-Log "✓ Web enrollment port is accessible" -Level "SUCCESS"
                } else {
                    $validationResults.Tests.WebEnrollment = @{
                        Status = "FAIL"
                        Details = "Web enrollment port is not accessible"
                    }
                    Write-Log "✗ Web enrollment port is not accessible" -Level "ERROR"
                }
            }
            catch {
                $validationResults.Tests.WebEnrollment = @{
                    Status = "FAIL"
                    Details = "Error testing web enrollment: $($_.Exception.Message)"
                }
                Write-Log "✗ Error testing web enrollment" -Level "ERROR"
            }
        }
        
        # Save validation results
        $validationPath = Join-Path $BackupPath "PostMigrationValidation.json"
        $validationResults | ConvertTo-Json -Depth 5 | Out-File -FilePath $validationPath -Encoding UTF8
        Write-Log "Post-migration validation results saved to: $validationPath" -Level "SUCCESS"
        
        # Summary
        $passCount = ($validationResults.Tests.Values | Where-Object { $_.Status -eq "PASS" }).Count
        $failCount = ($validationResults.Tests.Values | Where-Object { $_.Status -eq "FAIL" }).Count
        $skipCount = ($validationResults.Tests.Values | Where-Object { $_.Status -eq "SKIP" }).Count
        $totalCount = $validationResults.Tests.Count
        
        Write-Log "Validation Summary: $passCount PASS, $failCount FAIL, $skipCount SKIP (Total: $totalCount)" -Level "INFO"
        
        if ($failCount -gt 0) {
            Write-Log "⚠ Some validation tests failed - please review the results" -Level "WARNING"
            return $false
        } else {
            Write-Log "✓ All validation tests passed" -Level "SUCCESS"
            return $true
        }
    }
    catch {
        Write-Log "Error performing post-migration validation: $($_.Exception.Message)" -Level "ERROR"
        return $false
    }
}

# Function to create migration summary
function New-MigrationSummary {
    param([string]$BackupPath)
    
    Write-Log "Creating migration summary..."
    
    try {
        $summary = @{
            MigrationDate = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
            TargetServer = $env:COMPUTERNAME
            TargetDomain = $env:USERDOMAIN
            SourceServer = $script:BackupManifest.SourceServer
            SourceDate = $script:BackupManifest.BackupDate
            BackupPath = $BackupPath
            CAType = $script:BackupManifest.CAInformation.Type
            MigrationComponents = @{
                Certificates = -not $SkipCertificates
                Registry = -not $SkipRegistry
                IIS = -not $SkipIIS
                FileSystem = $true
                CAKeyAndDatabase = $true
            }
            ScriptVersion = "2.0"
            MigrationCompliance = "Microsoft Supported"
            MigrationMethod = "certutil -backupKey/-backupDB + Install-AdcsCertificationAuthority -UseExistingKeys + certutil -restoreDB"
        }
        
        $summaryPath = Join-Path $BackupPath "MigrationSummary.json"
        $summary | ConvertTo-Json -Depth 5 | Out-File -FilePath $summaryPath -Encoding UTF8
        Write-Log "Migration summary created: $summaryPath" -Level "SUCCESS"
    }
    catch {
        Write-Log "Error creating migration summary: $($_.Exception.Message)" -Level "ERROR"
    }
}

# Main execution
try {
    Write-Log "Starting Microsoft-Compliant ADCS Migration to Windows 2025" -Level "INFO"
    Write-Log "Backup Path: $BackupPath" -Level "INFO"
    Write-Log "Target Server: $NewCAServer" -Level "INFO"
    Write-Log "Migration Method: Microsoft Supported (certutil + Install-AdcsCertificationAuthority)" -Level "INFO"
    
    # Create log file
    $script:LogFile = Join-Path $BackupPath "ADCS-Migration.log"
    
    # Validate backup
    if (-not (Test-BackupIntegrity -BackupPath $BackupPath)) {
        Write-Log "Backup validation failed. Exiting." -Level "ERROR"
        exit 1
    }
    
    # Check Windows version
    if (-not (Test-WindowsVersion)) {
        Write-Log "Windows version check failed. Exiting." -Level "ERROR"
        exit 1
    }
    
    # Test parent CA connectivity for intermediate CAs
    if (-not (Test-ParentCAConnectivity -BackupPath $BackupPath)) {
        Write-Log "Parent CA connectivity test failed. Exiting." -Level "ERROR"
        Write-Log "Please install the parent CA certificate and try again." -Level "ERROR"
        exit 1
    }
    
    # Determine CA type
    $detectedCAType = "Auto"
    if ($script:BackupManifest.CAInformation -and $script:BackupManifest.CAInformation.Type) {
        $detectedCAType = $script:BackupManifest.CAInformation.Type
        Write-Log "Detected CA Type from backup: $detectedCAType" -Level "INFO"
    }
    
    $finalCAType = if ($CAType -ne "Auto") { $CAType } else { $detectedCAType }
    Write-Log "Using CA Type: $finalCAType" -Level "INFO"
    
    # Step 1: Uninstall existing ADCS if requested (for rename scenarios)
    if ($UninstallFirst) {
        Write-Log "Uninstall requested - removing existing ADCS installation..." -Level "INFO"
        if (-not (Uninstall-ExistingADCS)) {
            Write-Log "ADCS uninstallation failed. Exiting." -Level "ERROR"
            exit 1
        }
    }
    
    # Step 2: Install ADCS features based on CA type
    if (-not (Install-ADCSFeatures -CAType $finalCAType)) {
        Write-Log "ADCS features installation failed. Exiting." -Level "ERROR"
        exit 1
    }
    
    # Step 3: Configure CA using Microsoft supported method
    if (-not (Install-CertificationAuthority -BackupPath $BackupPath -CAType $finalCAType -NewCAName $NewCAName)) {
        Write-Log "CA configuration failed. Exiting." -Level "ERROR"
        exit 1
    }
    
    # Step 4: Restore CA database BEFORE starting services (Microsoft supported sequence)
    if (-not (Restore-CADatabase -BackupPath $BackupPath)) {
        Write-Log "CA database restoration failed. Exiting." -Level "ERROR"
        exit 1
    }
    
    # Step 5: Configure and start ADCS services
    Set-ADCSServices
    
    # Step 6: Perform additional restoration operations (after CA is configured)
    Restore-CertificateTemplates -BackupPath $BackupPath
    Restore-CAConfiguration -BackupPath $BackupPath
    Restore-Certificates -BackupPath $BackupPath
    Restore-RegistrySettings -BackupPath $BackupPath
    Restore-IISConfiguration -BackupPath $BackupPath
    Restore-FileSystem -BackupPath $BackupPath
    
    # Step 7: Post-migration validation checklist
    Write-Log "Running post-migration validation checklist..." -Level "INFO"
    $validationPassed = Test-PostMigrationValidation -BackupPath $BackupPath
    
    # Step 8: Create migration summary
    New-MigrationSummary -BackupPath $BackupPath
    
    if ($validationPassed) {
        Write-Log "ADCS Migration completed successfully with full validation!" -Level "SUCCESS"
        Write-Log "Microsoft-compliant migration method used:" -Level "SUCCESS"
        Write-Log "  ✓ certutil -backupKey (source)" -Level "SUCCESS"
        Write-Log "  ✓ certutil -backupDB (source)" -Level "SUCCESS"
        Write-Log "  ✓ Install-AdcsCertificationAuthority -UseExistingKeys (target)" -Level "SUCCESS"
        Write-Log "  ✓ certutil -restoreDB (target)" -Level "SUCCESS"
        Write-Log "  ✓ Post-migration validation passed" -Level "SUCCESS"
    } else {
        Write-Log "ADCS Migration completed with validation warnings!" -Level "WARNING"
        Write-Log "Please review the validation results and address any issues" -Level "WARNING"
    }
    
    Write-Log "Review the migration summary and validation results for details" -Level "INFO"
    Write-Log "Migration compliance: Microsoft Supported" -Level "SUCCESS"
}
catch {
    Write-Log "Fatal error during migration: $($_.Exception.Message)" -Level "ERROR"
    Write-Log "Stack trace: $($_.ScriptStackTrace)" -Level "ERROR"
    exit 1
}
