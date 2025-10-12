# Enhanced ACL Backup Tool - Quick Reference

## 🚀 Quick Start

### Basic Commands
```bash
# Backup POSIX ACLs
./enhanced_acl_backup.py backup /data acls.txt

# Backup NFSv4 ACLs with compression
./enhanced_acl_backup.py backup /nfs/share nfs_acls.txt.gz --type nfsv4 --compress

# Restore ACLs
./enhanced_acl_backup.py restore acls.txt

# Dry run (preview without changes)
./enhanced_acl_backup.py restore acls.txt --dry-run
```

## ⚡ Performance Commands

### High-Performance Operations
```bash
# Maximum performance backup (16 workers)
./enhanced_acl_backup.py backup /data acls.txt --workers 16 --verbose

# Network storage optimized
./enhanced_acl_backup.py backup /nfs/share acls.txt --workers 4 --chunk-size 65536

# Memory-constrained system
./enhanced_acl_backup.py backup /data acls.txt --workers 2 --chunk-size 4096
```

### Production Operations
```bash
# Production backup with all features
./enhanced_acl_backup.py backup /data acls.txt.gz --compress --metadata --verify --workers 8

# Production restore with verification
./enhanced_acl_backup.py restore acls.txt.gz --verify --workers 8 --verbose
```

## 🔧 Common Options

### Global Options
| Option | Description | Example |
|--------|-------------|---------|
| `--verbose, -v` | Enable verbose output | `--verbose` |
| `--quiet, -q` | Suppress non-error output | `--quiet` |
| `--workers, -w N` | Number of parallel workers | `--workers 8` |
| `--chunk-size BYTES` | Chunk size for I/O | `--chunk-size 16384` |

### Backup Options
| Option | Description | Example |
|--------|-------------|---------|
| `--type, -t {posix,nfsv4}` | ACL type | `--type nfsv4` |
| `--compress, -c` | Compress output | `--compress` |
| `--metadata, -m` | Include metadata | `--metadata` |
| `--verify, -V` | Calculate file hash | `--verify` |

### Restore Options
| Option | Description | Example |
|--------|-------------|---------|
| `--target, -d DIR` | Target directory | `--target /new/location` |
| `--dry-run, -n` | Preview operation | `--dry-run` |
| `--verify, -V` | Verify restored ACLs | `--verify` |

## 📊 Performance Tuning Guide

### Worker Configuration
- **CPU-bound**: `workers = CPU cores`
- **I/O-bound**: `workers = 2-4x CPU cores`
- **Network storage**: `workers = 4-8`
- **Local SSD**: `workers = 8-16`

### Chunk Size Optimization
- **Small files**: `4096-8192` bytes
- **Large files**: `16384-32768` bytes
- **Network storage**: `32768-65536` bytes
- **High-performance**: `65536-131072` bytes

### System-Specific Configurations

#### High-Performance Server
```bash
./enhanced_acl_backup.py backup /data acls.txt --workers 16 --chunk-size 32768 --verbose
```

#### Network Storage (NFS/SMB)
```bash
./enhanced_acl_backup.py backup /nfs/share acls.txt --workers 4 --chunk-size 65536
```

#### Memory-Constrained System
```bash
./enhanced_acl_backup.py backup /data acls.txt --workers 2 --chunk-size 4096 --quiet
```

#### Large Dataset (>1M files)
```bash
./enhanced_acl_backup.py backup /massive/dataset acls.txt.gz --workers 8 --compress --metadata
```

## 🐛 Troubleshooting Quick Fixes

### Common Issues

#### "No ACL tools found"
```bash
# Install required packages
sudo apt install acl nfs4-acl-tools  # Debian/Ubuntu
sudo yum install acl nfs4-acl-tools   # RHEL/CentOS
```

#### "Permission denied"
```bash
# Run with appropriate privileges
sudo ./enhanced_acl_backup.py backup /protected/data acls.txt
```

#### "Timeout" errors
```bash
# Reduce workers and enable verbose mode
./enhanced_acl_backup.py restore acls.txt --workers 2 --verbose
```

#### Memory issues
```bash
# Reduce workers and chunk size
./enhanced_acl_backup.py backup /large/dataset acls.txt --workers 2 --chunk-size 4096
```

## 📈 Performance Monitoring

### Expected Performance (100K files)
- **NFSv4 Backup**: 500-800 files/sec with 8+ workers
- **POSIX Backup**: 700-800 files/sec (less worker dependency)
- **Memory Usage**: <500MB for typical operations
- **I/O Throughput**: 1-10 MB/sec depending on storage

### Performance Indicators
- **Good**: >500 files/sec for NFSv4, >700 files/sec for POSIX
- **Acceptable**: 200-500 files/sec for NFSv4, >500 files/sec for POSIX
- **Poor**: <200 files/sec (check system resources)

## 🔒 Security Best Practices

### File Permissions
```bash
# Secure backup files
chmod 600 acls.txt.gz
chown root:root acls.txt.gz
```

### Network Operations
```bash
# Use secure networks for remote operations
# Consider encryption for sensitive data
./enhanced_acl_backup.py backup /sensitive/data acls.txt --compress --metadata
```

### Automated Operations
```bash
# Use dedicated service accounts
sudo -u acl-backup ./enhanced_acl_backup.py backup /data acls.txt
```

## 📝 Common Use Cases

### Daily Backup Script
```bash
#!/bin/bash
DATE=$(date +%Y%m%d)
./enhanced_acl_backup.py backup /data "/backups/acls_$DATE.txt.gz" \
    --compress --metadata --verify --workers 8
```

### Migration Script
```bash
#!/bin/bash
# Backup from old location
./enhanced_acl_backup.py backup /old/data old_acls.txt --metadata

# Restore to new location
./enhanced_acl_backup.py restore old_acls.txt --target /new/data --verify
```

### Verification Script
```bash
#!/bin/bash
# Create backup
./enhanced_acl_backup.py backup /data acls.txt --verify

# Restore and verify
./enhanced_acl_backup.py restore acls.txt --verify --dry-run
```

## 🆘 Emergency Procedures

### Recovery from Failed Restore
```bash
# Check what was restored
./enhanced_acl_backup.py restore acls.txt --dry-run --verbose

# Restore specific files only
# (Manual process - edit backup file to include only needed files)
```

### Performance Issues
```bash
# Check system resources
top
iostat -x 1
df -h

# Reduce load
./enhanced_acl_backup.py backup /data acls.txt --workers 1 --quiet
```

### Corrupted Backup Files
```bash
# Verify backup integrity
file acls.txt.gz
gzip -t acls.txt.gz

# Try uncompressed version
gunzip acls.txt.gz
./enhanced_acl_backup.py restore acls.txt --dry-run
```

---

**Quick Reference Version**: 2.1  
**Last Updated**: January 2024  
**For detailed documentation**: See README.md and PROJECT_SUMMARY.md
