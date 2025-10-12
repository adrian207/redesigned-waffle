# ADCS Migration - Quick Reference Guide

## Quick Commands

### Backup ADCS Configuration
```powershell
# Standard backup
.\ADCS-Backup-Configuration.ps1

# Custom location
.\ADCS-Backup-Configuration.ps1 -BackupPath "C:\ADCS-Backup"

# Minimal backup (no certificates)
.\ADCS-Backup-Configuration.ps1 -IncludeCertificates:$false
```

### Migrate to Windows 2025
```powershell
# Standard migration
.\ADCS-Migrate-To-Windows2025.ps1 -BackupPath "C:\ADCS-Backup-20241201-143022"

# Custom CA name
.\ADCS-Migrate-To-Windows2025.ps1 -BackupPath "C:\ADCS-Backup" -NewCAName "NEW-CA"

# Skip components
.\ADCS-Migrate-To-Windows2025.ps1 -BackupPath "C:\ADCS-Backup" -SkipIIS -SkipRegistry
```

## Validation Commands

### Check ADCS Status
```powershell
# Service status
Get-Service -Name CertSvc
Get-Service -Name W3SVC

# CA configuration
Get-CATemplate
Get-CACrlConfiguration
Get-CACertificate

# Web enrollment test
Test-NetConnection -ComputerName localhost -Port 80
```

### Verify Migration
```powershell
# Check backup manifest
Get-Content "C:\ADCS-Backup\BackupManifest.json" | ConvertFrom-Json

# Check CA type and requirements
$manifest = Get-Content "C:\ADCS-Backup\BackupManifest.json" | ConvertFrom-Json
Write-Host "CA Type: $($manifest.CAInformation.Type)"
Write-Host "Parent CA Required: $($manifest.MigrationNotes.ParentCARequired)"

# Check migration summary
Get-Content "C:\ADCS-Backup\MigrationSummary.json" | ConvertFrom-Json

# Verify log files
Get-Content "C:\ADCS-Backup\ADCS-Backup.log" | Select-Object -Last 20
Get-Content "C:\ADCS-Backup\ADCS-Migration.log" | Select-Object -Last 20
```

### Intermediate CA Specific Commands
```powershell
# Check certificate chain
Get-Content "C:\ADCS-Backup\Certificates\CertificateChain\ChainInfo.json" | ConvertFrom-Json

# Verify parent CA certificate
Test-Path "C:\ADCS-Backup\Certificates\CertificateChain\Parent-CA-Certificate.cer"

# Check parent CA instructions (if manual installation needed)
Get-Content "C:\ADCS-Backup\Certificates\CertificateChain\ParentCAInfo.json" | ConvertFrom-Json

# Validate certificate chain in certificate store
$chain = New-Object System.Security.Cryptography.X509Certificates.X509Chain
$cert = Get-ChildItem -Path "Cert:\LocalMachine\My" | Where-Object {$_.Subject -like "*CA*"}
$chain.Build($cert)
$chain.ChainElements | ForEach-Object { $_.Certificate.Subject }
```

## File Structure

### Backup Directory Structure
```
ADCS-Backup-YYYYMMDD-HHMMSS/
├── BackupManifest.json
├── ADCS-Backup.log
├── CertificateTemplates/
│   ├── CertificateTemplates.xml
│   └── RegistryTemplates.xml
├── CAConfiguration/
│   ├── CRLConfiguration.xml
│   ├── CRLDistributionPoints.xml
│   ├── PolicyModules.xml
│   └── ExitModules.xml
├── Certificates/
│   ├── CertificateChain/
│   │   ├── CA-Certificate.cer
│   │   ├── Parent-CA-Certificate.cer (if intermediate CA)
│   │   ├── ChainInfo.json
│   │   └── ParentCAInfo.json (if parent CA missing)
│   ├── CrossCertificates/ (if intermediate CA)
│   │   └── CrossCertificates.xml
│   ├── IssuedCertificates.xml
│   ├── CertificateStore.xml
│   └── DatabaseCertificates.xml
├── Registry/
│   ├── CertSvc.reg
│   ├── Services.reg
│   └── EnterpriseCertificates.reg
├── IIS/
│   ├── applicationHost.config
│   └── web.config files
└── FileSystem/
    └── certsrv/ (directory contents)
```

## Common Issues & Solutions

| Issue | Solution |
|-------|----------|
| "ADCS not installed" | Install ADCS features first |
| "Access denied" | Run as Administrator |
| "Backup manifest missing" | Check backup path validity |
| "IIS configuration failed" | Install IIS features manually |
| "Certificate templates not restored" | Check domain connectivity |
| "Large backup size" | Use selective backup options |
| "Parent CA certificate missing" | Install parent CA certificate manually |
| "Certificate chain validation failed" | Verify parent CA installation |
| "Intermediate CA migration failed" | Check parent CA connectivity |

## Ports and Services

### Required Ports
- **80/443**: HTTP/HTTPS (web enrollment)
- **389/636**: LDAP/LDAPS (directory services)
- **88**: Kerberos (authentication)

### Required Services
- **CertSvc**: Certificate Services
- **W3SVC**: World Wide Web Publishing Service
- **IISADMIN**: IIS Admin Service

## Pre-Migration Checklist

- [ ] Document current CA configuration
- [ ] Verify ADCS is running on source
- [ ] Check disk space for backup
- [ ] Prepare target Windows 2025 server
- [ ] Plan migration downtime window
- [ ] Prepare rollback procedures

## Post-Migration Checklist

- [ ] Verify ADCS services are running
- [ ] Test certificate enrollment
- [ ] Check web enrollment functionality
- [ ] Validate CRL distribution
- [ ] Update DNS records if needed
- [ ] Configure monitoring and alerts
- [ ] Update documentation

## Emergency Commands

### Stop ADCS
```powershell
Stop-Service -Name CertSvc
Stop-Service -Name W3SVC
```

### Start ADCS
```powershell
Start-Service -Name W3SVC
Start-Service -Name CertSvc
```

### Check Logs
```powershell
# Event logs
Get-EventLog -LogName Application -Source "CertSvc" -Newest 10
Get-EventLog -LogName System -Source "Service Control Manager" -Newest 10

# Script logs
Get-Content "C:\ADCS-Backup\ADCS-Backup.log" | Select-Object -Last 50
Get-Content "C:\ADCS-Backup\ADCS-Migration.log" | Select-Object -Last 50
```

### Manual Service Configuration
```powershell
# Set services to automatic start
Set-Service -Name CertSvc -StartupType Automatic
Set-Service -Name W3SVC -StartupType Automatic
Set-Service -Name IISADMIN -StartupType Automatic
```

## Support Information

- **Scripts Version**: 1.0
- **Compatibility**: Windows Server 2025, PowerShell 5.1+
- **Documentation**: ADCS-Migration-Documentation.md
- **Log Files**: Located in backup directory

---

*For detailed information, refer to the complete documentation file.*
