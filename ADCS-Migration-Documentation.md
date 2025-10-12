# ADCS Migration to Windows 2025 - Complete Guide

## Overview

This documentation provides comprehensive instructions for migrating Active Directory Certificate Services (ADCS) from an existing Windows Server to a new Windows Server 2025 host. The migration process involves two main scripts:

1. **ADCS-Backup-Configuration.ps1** - Captures all ADCS configuration and data
2. **ADCS-Migrate-To-Windows2025.ps1** - Restores ADCS on the new Windows 2025 host

## Prerequisites

### Source Server Requirements
- Windows Server with ADCS installed and configured
- Administrative privileges
- PowerShell 5.1 or later
- Sufficient disk space for backup (varies by configuration size)

### Target Server Requirements
- Windows Server 2025 (or compatible version)
- Administrative privileges
- PowerShell 5.1 or later
- Network connectivity to domain
- Sufficient disk space for ADCS installation

### Network Requirements
- Domain connectivity
- DNS resolution
- Appropriate firewall rules for certificate services

## Migration Process

### Phase 1: Backup Configuration

#### Step 1: Prepare Source Server
1. Ensure ADCS is running and functional
2. Document current CA configuration (CA name, policies, etc.)
3. Verify all certificate templates are accessible
4. Check IIS configuration if using web enrollment
5. **For Intermediate CAs**: Ensure parent CA certificate is accessible

#### Step 2: Run Backup Script
```powershell
# Basic backup (recommended)
.\ADCS-Backup-Configuration.ps1

# Custom backup location
.\ADCS-Backup-Configuration.ps1 -BackupPath "C:\ADCS-Backup"

# Selective backup (exclude certificates)
.\ADCS-Backup-Configuration.ps1 -IncludeCertificates:$false

# Full backup with all options
.\ADCS-Backup-Configuration.ps1 -BackupPath "D:\ADCS-Backup-$(Get-Date -Format 'yyyyMMdd')" -IncludeCertificates -IncludeRegistry -IncludeIIS
```

#### Step 3: Verify Backup
1. Check backup directory structure
2. Review backup manifest (`BackupManifest.json`)
3. Verify log file for any errors
4. Test backup integrity
5. **For Intermediate CAs**: Verify parent CA certificate is included in backup

### Phase 2: Prepare Target Server

#### Step 1: System Preparation
1. Install Windows Server 2025
2. Join to domain (if applicable)
3. Configure network settings
4. Install Windows Updates
5. Configure firewall rules for ADCS ports

#### Step 2: Copy Backup Files
1. Copy entire backup directory to target server
2. Verify all files are accessible
3. Check permissions on backup files

### Phase 3: Migration

#### Step 1: Run Migration Script
```powershell
# Basic migration
.\ADCS-Migrate-To-Windows2025.ps1 -BackupPath "C:\ADCS-Backup-20241201-143022"

# Migration with custom CA name
.\ADCS-Migrate-To-Windows2025.ps1 -BackupPath "C:\ADCS-Backup" -NewCAName "NEW-CA-ROOT"

# Selective migration
.\ADCS-Migrate-To-Windows2025.ps1 -BackupPath "C:\ADCS-Backup" -SkipIIS -SkipRegistry

# Force migration (if ADCS already installed)
.\ADCS-Migrate-To-Windows2025.ps1 -BackupPath "C:\ADCS-Backup" -Force
```

#### Step 2: Post-Migration Configuration
1. Verify ADCS services are running
2. Test certificate enrollment
3. Configure CRL distribution points
4. Update DNS records if needed
5. Configure backup procedures
6. **For Intermediate CAs**: Verify certificate chain and parent CA connectivity

## Backup Components

The backup script captures the following components:

### Certificate Templates
- Template definitions from Active Directory
- Template permissions and settings
- Template versioning information

### CA Configuration
- CRL configuration and distribution points
- Policy modules and settings
- Exit modules and configurations
- CA certificate and chain

### Certificates
- CA certificate
- Issued certificate database
- Certificate store contents
- Certificate revocation lists

### Registry Settings
- ADCS service configuration
- Cryptographic service provider settings
- Policy configurations
- Group Policy settings

### IIS Configuration
- Web enrollment configuration
- Certificate enrollment web service
- Application host configuration
- Web.config files

### File System
- ADCS installation files
- Certificate enrollment files
- Log files and configuration data

## Migration Parameters

### ADCS-Backup-Configuration.ps1 Parameters

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `BackupPath` | String | `.\ADCS-Backup-{timestamp}` | Path where backup files will be stored |
| `IncludeCertificates` | Switch | `$true` | Include certificate files in backup |
| `IncludeRegistry` | Switch | `$true` | Include registry settings in backup |
| `IncludeIIS` | Switch | `$true` | Include IIS configuration in backup |

### ADCS-Migrate-To-Windows2025.ps1 Parameters

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `BackupPath` | String | Required | Path to the ADCS backup directory |
| `NewCAName` | String | Original | Name for the new Certificate Authority |
| `NewCAServer` | String | Current computer | Server name for the new CA |
| `SkipIIS` | Switch | `$false` | Skip IIS configuration restoration |
| `SkipRegistry` | Switch | `$false` | Skip registry settings restoration |
| `SkipCertificates` | Switch | `$false` | Skip certificate restoration |
| `Force` | Switch | `$false` | Force installation even if ADCS exists |

## Intermediate CA Specific Considerations

### Root vs Intermediate CA Detection

The scripts automatically detect whether you're migrating a Root CA or Intermediate CA based on the certificate's self-signed status:

- **Root CA**: Self-signed certificate (Subject = Issuer)
- **Intermediate CA**: Issued by another CA (Subject ≠ Issuer)

### Intermediate CA Migration Process

#### Additional Prerequisites for Intermediate CAs
1. **Parent CA Certificate**: Must be available and installed on target server
2. **Certificate Chain**: Full chain from intermediate to root must be valid
3. **Network Connectivity**: Access to parent CA for CRL and enrollment

#### Backup Enhancements for Intermediate CAs
The backup script automatically:
- Detects CA type (Root vs Intermediate)
- Captures parent CA certificate if available locally
- Creates detailed certificate chain information
- Backs up cross-certificates if present
- Generates instructions for manual parent CA retrieval if needed

#### Migration Enhancements for Intermediate CAs
The migration script automatically:
- Validates parent CA certificate availability
- Installs parent CA certificate from backup if present
- Validates certificate chain integrity
- Provides specific guidance for missing parent CA certificates

### Parent CA Certificate Handling

#### Automatic Installation
If the parent CA certificate is found in the backup:
```powershell
# The migration script automatically installs it
.\ADCS-Migrate-To-Windows2025.ps1 -BackupPath "C:\ADCS-Backup"
```

#### Manual Installation Required
If the parent CA certificate is not in the backup:
1. Obtain parent CA certificate from the issuing authority
2. Install in Local Machine Trusted Root Certificate Authorities store
3. Verify certificate chain before proceeding with migration

#### Certificate Chain Validation
The script validates the certificate chain using:
- X.509 certificate chain building
- Parent CA certificate verification
- Chain integrity checking

### Intermediate CA Specific Backup Structure
```
ADCS-Backup-YYYYMMDD-HHMMSS/
├── Certificates/
│   ├── CertificateChain/
│   │   ├── CA-Certificate.cer          # Intermediate CA certificate
│   │   ├── Parent-CA-Certificate.cer   # Parent CA certificate (if found)
│   │   ├── ChainInfo.json              # Certificate chain details
│   │   └── ParentCAInfo.json           # Instructions if parent CA missing
│   └── CrossCertificates/
│       └── CrossCertificates.xml       # Cross-certificates (if any)
└── BackupManifest.json                 # Contains CA type and requirements
```

### Migration Validation for Intermediate CAs

#### Pre-Migration Checks
- Parent CA certificate availability
- Certificate chain validity
- Network connectivity to parent CA
- CRL distribution point accessibility

#### Post-Migration Validation
- Certificate chain verification
- Parent CA connectivity test
- CRL publication verification
- Certificate enrollment testing

### Common Intermediate CA Issues

#### Parent CA Certificate Missing
**Error**: "Parent CA certificate not found in local certificate stores"
**Solution**: Install parent CA certificate in Trusted Root store

#### Certificate Chain Validation Failed
**Error**: "Certificate chain validation failed"
**Solution**: Verify parent CA certificate is properly installed and valid

#### CRL Distribution Issues
**Error**: CRL not accessible
**Solution**: Update CRL distribution points to reflect new server location

## Troubleshooting

### Common Issues

#### Backup Issues

**Issue**: "ADCS is not installed on this system"
- **Solution**: Verify ADCS is properly installed and running on source server

**Issue**: "Access denied" errors during backup
- **Solution**: Run script as Administrator and verify permissions

**Issue**: Large backup size
- **Solution**: Use selective backup options to exclude unnecessary components

#### Migration Issues

**Issue**: "Backup manifest not found"
- **Solution**: Verify backup path is correct and contains valid backup files

**Issue**: "Windows version incompatible"
- **Solution**: Ensure target server is Windows Server 2025 or compatible version

**Issue**: "Certificate templates not restored"
- **Solution**: Manually recreate templates or check domain connectivity

**Issue**: "IIS configuration failed"
- **Solution**: Install IIS features manually before running migration script

### Log Files

Both scripts create detailed log files:
- **Backup**: `ADCS-Backup.log` in backup directory
- **Migration**: `ADCS-Migration.log` in backup directory

### Validation Steps

After migration, perform these validation steps:

1. **Service Status**
   ```powershell
   Get-Service -Name CertSvc
   Get-Service -Name W3SVC
   ```

2. **Certificate Enrollment Test**
   ```powershell
   Test-Path "http://localhost/certsrv"
   ```

3. **Template Availability**
   ```powershell
   Get-CATemplate
   ```

4. **CRL Access**
   ```powershell
   Get-CACrlConfiguration
   ```

## Security Considerations

### Backup Security
- Store backup files in secure location
- Encrypt backup files if containing sensitive data
- Limit access to backup files
- Consider backup retention policies

### Migration Security
- Run migration in isolated environment for testing
- Verify all certificates after migration
- Update security policies as needed
- Monitor for unauthorized access

### Post-Migration Security
- Update certificate templates permissions
- Configure proper CRL distribution
- Implement certificate monitoring
- Set up automated backups

## Best Practices

### Before Migration
1. Document current configuration thoroughly
2. Test backup and restore process in lab environment
3. Plan for downtime and communication with users
4. Prepare rollback procedures

### During Migration
1. Follow migration steps in order
2. Monitor log files for errors
3. Test functionality after each major step
4. Keep original server available for rollback

### After Migration
1. Perform comprehensive testing
2. Update documentation and procedures
3. Train staff on new configuration
4. Implement monitoring and alerting
5. Schedule regular backups

## Support and Maintenance

### Regular Tasks
- Monitor certificate expiration dates
- Update CRL distribution points
- Backup CA database regularly
- Review and update certificate templates

### Monitoring
- Set up alerts for certificate expiration
- Monitor CRL publication
- Track certificate enrollment failures
- Monitor CA database growth

### Updates
- Keep Windows Server updated
- Apply ADCS security updates
- Review and update certificate policies
- Test disaster recovery procedures

## Additional Resources

### Microsoft Documentation
- [Active Directory Certificate Services Overview](https://docs.microsoft.com/en-us/windows-server/identity/ad-cs/)
- [Certificate Templates](https://docs.microsoft.com/en-us/windows-server/identity/ad-cs/plan/plan-certificate-templates)
- [CRL Distribution Points](https://docs.microsoft.com/en-us/windows-server/identity/ad-cs/plan/plan-certificate-revocation)

### PowerShell Commands
- `Get-CATemplate` - List certificate templates
- `Get-CACrlConfiguration` - View CRL configuration
- `Get-CACertificate` - View CA certificates
- `Install-CACertificate` - Install CA certificate

## Conclusion

This migration process provides a comprehensive approach to moving ADCS to Windows Server 2025. Follow the steps carefully, test thoroughly, and maintain proper documentation throughout the process. For additional support, consult Microsoft documentation or contact your system administrator.

---

**Version**: 1.0  
**Last Updated**: December 2024  
**Compatibility**: Windows Server 2025, PowerShell 5.1+
