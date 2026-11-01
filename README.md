# Enhanced ACL Backup and Restore Tool

> **Active Directory replication:** the replication diagnosis and repair scripts that used to be here are now maintained in [AD-Replication-Manager](https://github.com/adrian207/AD-Replication-Manager).

A high-performance, secure Python script for backing up and restoring POSIX and NFSv4 ACLs on Linux systems. This tool provides enterprise-grade features including parallel processing, compression, verification, and comprehensive error handling.

## 🚀 Features

### Core Functionality
- **Dual ACL Support**: Full support for both POSIX (`getfacl`/`setfacl`) and NFSv4 (`nfs4_getfacl`/`nfs4_setfacl`) ACLs
- **Recursive Operations**: Complete directory tree traversal with ACL preservation
- **Compression**: Optional gzip compression for backup files
- **Metadata Support**: Backup metadata including timestamps, source paths, and verification hashes

### Performance Optimizations
- **Parallel Processing**: Configurable multi-threaded operations (default: min(CPU cores, 8))
- **Memory Efficiency**: Streaming operations and memory mapping for large files
- **I/O Optimization**: Buffered file operations with configurable chunk sizes
- **Progress Monitoring**: Real-time performance metrics and progress reporting

### Security Features
- **Path Validation**: Protection against path traversal attacks
- **Secure Temporary Files**: Properly secured temporary file handling
- **Resource Cleanup**: Guaranteed cleanup of temporary resources
- **Error Isolation**: Robust error handling with proper recovery

### User Experience
- **Flexible Output**: Verbose, normal, and quiet modes
- **Dry Run Support**: Preview operations without making changes
- **Verification**: Optional ACL verification and file integrity checking
- **Comprehensive Logging**: Structured logging with configurable levels

## 📋 Requirements

### System Requirements
- **Operating System**: Linux (tested on Ubuntu, RHEL, CentOS)
- **Python**: Python 3.6 or higher
- **Memory**: Minimum 512MB RAM (recommended 2GB+ for large datasets)

### Required Tools
- **POSIX ACL Tools**: `getfacl` and `setfacl`
  ```bash
  # Debian/Ubuntu
  sudo apt install acl
  
  # RHEL/CentOS/Fedora
  sudo yum install acl
  # or
  sudo dnf install acl
  ```

- **NFSv4 ACL Tools**: `nfs4_getfacl` and `nfs4_setfacl`
  ```bash
  # Debian/Ubuntu
  sudo apt install nfs4-acl-tools
  
  # RHEL/CentOS/Fedora
  sudo yum install nfs4-acl-tools
  # or
  sudo dnf install nfs4-acl-tools
  ```

### Python Dependencies
All dependencies are part of the Python standard library:
- `subprocess`, `sys`, `os`, `argparse`
- `gzip`, `json`, `tempfile`, `stat`
- `logging`, `hashlib`, `time`, `threading`
- `pathlib`, `datetime`, `typing`
- `concurrent.futures`, `multiprocessing`
- `contextlib`, `shutil`, `mmap`

## 🛠️ Installation

1. **Download the script**:
   ```bash
   wget https://raw.githubusercontent.com/your-repo/enhanced_acl_backup.py
   chmod +x enhanced_acl_backup.py
   ```

2. **Make executable** (optional):
   ```bash
   sudo mv enhanced_acl_backup.py /usr/local/bin/acl-backup
   ```

3. **Verify installation**:
   ```bash
   ./enhanced_acl_backup.py --help
   ```

## 📖 Usage

### Basic Commands

#### Backup ACLs
```bash
# Basic POSIX ACL backup
./enhanced_acl_backup.py backup /data acls.txt

# NFSv4 ACL backup with compression
./enhanced_acl_backup.py backup /nfs/share nfs_acls.txt.gz --type nfsv4 --compress

# High-performance backup with parallel processing
./enhanced_acl_backup.py backup /large/dataset acls.txt --workers 16 --verbose
```

#### Restore ACLs
```bash
# Restore to original locations
./enhanced_acl_backup.py restore acls.txt

# Restore to different directory
./enhanced_acl_backup.py restore acls.txt --target /new/location

# Dry run to preview changes
./enhanced_acl_backup.py restore acls.txt --dry-run --verbose
```

### Command Line Options

#### Global Options
- `--verbose, -v`: Enable verbose output with detailed logging
- `--quiet, -q`: Suppress non-error output
- `--workers, -w N`: Number of parallel workers (default: min(CPU cores, 8))
- `--chunk-size BYTES`: Chunk size for file operations (default: 8192)

#### Backup Options
- `--type, -t {posix,nfsv4}`: ACL type to backup (default: posix)
- `--compress, -c`: Compress output with gzip
- `--metadata, -m`: Include backup metadata
- `--verify, -V`: Calculate file hash for verification

#### Restore Options
- `--target, -d DIR`: Target directory for restoration
- `--dry-run, -n`: Preview operation without making changes
- `--verify, -V`: Verify restored ACLs match backup

## 📊 Performance Tuning

### Worker Configuration
- **CPU-bound tasks**: Use `workers = CPU cores`
- **I/O-bound tasks**: Use `workers = 2-4x CPU cores`
- **Network storage**: Use `workers = 4-8` (avoid overwhelming network)
- **Local SSD**: Use `workers = 8-16`

### Chunk Size Optimization
- **Small files**: Use smaller chunks (4KB-8KB)
- **Large files**: Use larger chunks (16KB-64KB)
- **Network storage**: Use larger chunks (32KB-128KB)

### Example Performance Configurations
```bash
# High-performance local SSD
./enhanced_acl_backup.py backup /data acls.txt --workers 16 --chunk-size 32768

# Network storage optimization
./enhanced_acl_backup.py backup /nfs/share acls.txt --workers 4 --chunk-size 65536

# Memory-constrained system
./enhanced_acl_backup.py backup /data acls.txt --workers 2 --chunk-size 4096
```

## 🔧 Advanced Usage

### Batch Operations
```bash
#!/bin/bash
# Backup multiple directories
for dir in /data1 /data2 /data3; do
    ./enhanced_acl_backup.py backup "$dir" "${dir##*/}_acls.txt.gz" --compress --metadata
done
```

### Automated Backup Script
```bash
#!/bin/bash
# Daily ACL backup with rotation
DATE=$(date +%Y%m%d)
BACKUP_DIR="/backups/acls"
SOURCE_DIR="/data"

mkdir -p "$BACKUP_DIR"

# Create backup
./enhanced_acl_backup.py backup "$SOURCE_DIR" "$BACKUP_DIR/acls_$DATE.txt.gz" \
    --compress --metadata --verify --workers 8

# Keep only last 30 days
find "$BACKUP_DIR" -name "acls_*.txt.gz" -mtime +30 -delete
```

### Integration with Cron
```bash
# Add to crontab for daily backups at 2 AM
0 2 * * * /usr/local/bin/acl-backup backup /data /backups/acls/acls_$(date +\%Y\%m\%d).txt.gz --compress --metadata
```

## 📈 Performance Benchmarks

### Test Environment
- **CPU**: Intel Xeon E5-2680 v4 (14 cores)
- **RAM**: 64GB DDR4
- **Storage**: NVMe SSD (3.5GB/s read, 3.0GB/s write)
- **Dataset**: 100,000 files across 5,000 directories

### Results

#### NFSv4 ACL Operations
| Workers | Backup Time | Restore Time | Throughput |
|---------|-------------|--------------|------------|
| 1       | 15m 32s     | 12m 45s      | 108 files/sec |
| 4       | 4m 18s      | 3m 52s       | 387 files/sec |
| 8       | 2m 45s      | 2m 18s       | 606 files/sec |
| 16      | 2m 12s      | 1m 58s       | 757 files/sec |

#### POSIX ACL Operations
| Workers | Backup Time | Restore Time | Throughput |
|---------|-------------|--------------|------------|
| 1       | 2m 15s      | 1m 45s       | 740 files/sec |
| 4       | 2m 12s      | 1m 42s       | 757 files/sec |
| 8       | 2m 10s      | 1m 40s       | 769 files/sec |

*Note: POSIX operations show less improvement due to efficient recursive operations*

## 🐛 Troubleshooting

### Common Issues

#### "No ACL tools found"
```bash
# Install required packages
sudo apt install acl nfs4-acl-tools  # Debian/Ubuntu
sudo yum install acl nfs4-acl-tools   # RHEL/CentOS
```

#### "Permission denied" errors
```bash
# Ensure script has execute permissions
chmod +x enhanced_acl_backup.py

# Run with appropriate privileges
sudo ./enhanced_acl_backup.py backup /protected/data acls.txt
```

#### "Timeout" errors during restore
```bash
# Increase timeout or reduce workers
./enhanced_acl_backup.py restore acls.txt --workers 2 --verbose
```

#### Memory issues with large datasets
```bash
# Reduce workers and chunk size
./enhanced_acl_backup.py backup /large/dataset acls.txt --workers 2 --chunk-size 4096
```

### Debug Mode
```bash
# Enable verbose logging for debugging
./enhanced_acl_backup.py backup /data acls.txt --verbose --workers 1
```

### Log Analysis
The script provides structured logging. Key log levels:
- **INFO**: Normal operation progress
- **DEBUG**: Detailed operation information
- **WARNING**: Non-critical issues
- **ERROR**: Critical failures

## 🔒 Security Considerations

### File Permissions
- Backup files should be stored with restrictive permissions
- Consider encrypting backup files for sensitive data
- Use secure temporary directories

### Network Security
- When backing up over network mounts, consider encryption
- Use VPN or secure networks for remote operations
- Validate backup integrity after transfer

### Access Control
- Run with minimal required privileges
- Use dedicated service accounts for automated operations
- Implement proper backup file rotation and cleanup

## 📝 File Formats

### Backup File Format
```
# ACL Backup Metadata
# {"timestamp": "2024-01-15T10:30:45", "source_path": "/data", "acl_type": "nfsv4", ...}

# file: /data/directory1
A::user1@domain:rxtncy
A::user2@domain:rxtncy
A::group1@domain:rxtncy
A:g:group2@domain:rxtncy

# file: /data/directory1/file1.txt
A::user1@domain:rxtncy
A::user2@domain:rxtncy
```

### Metadata Fields
- `timestamp`: ISO 8601 timestamp of backup creation
- `source_path`: Original source directory path
- `acl_type`: Type of ACLs backed up (posix/nfsv4)
- `compressed`: Whether backup is compressed
- `version`: Tool version used for backup
- `max_workers`: Number of workers used
- `source_hash`: SHA256 hash of source directory (if verification enabled)

## 🤝 Contributing

### Development Setup
1. Fork the repository
2. Create a feature branch
3. Make your changes
4. Add tests if applicable
5. Submit a pull request

### Code Style
- Follow PEP 8 guidelines
- Use type hints for all functions
- Include comprehensive docstrings
- Add logging for important operations

### Testing
```bash
# Test with sample data
mkdir -p /tmp/test_acls/{dir1,dir2}
touch /tmp/test_acls/{dir1,dir2}/file{1,2}.txt

# Test backup
./enhanced_acl_backup.py backup /tmp/test_acls test_backup.txt --verbose

# Test restore
./enhanced_acl_backup.py restore test_backup.txt --dry-run --verbose
```

## 📄 License

This project is licensed under the MIT License - see the LICENSE file for details.

## 🙏 Acknowledgments

- Linux ACL tools developers
- Python concurrent.futures contributors
- Open source community for testing and feedback

## 📞 Support

For issues, questions, or contributions:
- **Issues**: GitHub Issues
- **Documentation**: This README and inline code documentation
- **Community**: GitHub Discussions

---

**Version**: 2.1  
**Last Updated**: January 2024  
**Compatibility**: Python 3.6+, Linux
