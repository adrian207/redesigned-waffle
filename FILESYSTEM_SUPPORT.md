# Enhanced ACL Backup Tool - File System Support

## 🌐 **Supported File Systems**

The Enhanced ACL Backup Tool now supports a comprehensive range of file systems with different ACL implementations. This document provides detailed information about each supported file system and its ACL capabilities.

## 📋 **File System Overview**

| File System | ACL Type | Tools Required | Mount Options | Notes |
|-------------|----------|----------------|---------------|-------|
| **Ext2/Ext3/Ext4** | POSIX | `getfacl`/`setfacl` | `acl` | Most common Linux FS |
| **XFS** | POSIX | `getfacl`/`setfacl` | Default | High-performance FS |
| **Btrfs** | POSIX | `getfacl`/`setfacl` | Default | Modern copy-on-write FS |
| **ReiserFS** | POSIX | `getfacl`/`setfacl` | Default | Efficient small files |
| **JFS** | POSIX | `getfacl`/`setfacl` | Default | IBM journaling FS |
| **ZFS** | POSIX + Native | `zfs` + `getfacl`/`setfacl` | Default | Advanced features |
| **NFS** | NFSv4 | `nfs4_getfacl`/`nfs4_setfacl` | Default | Network file system |
| **NTFS** | Windows NTFS | `ntfs-3g` + `getfacl`/`setfacl` | `acl` | Windows compatibility |
| **CIFS/SMB** | SMB ACLs | `getcifsacl`/`setcifsacl` | Default | Windows network shares |

## 🔧 **Installation Requirements**

### **POSIX ACL Support (Ext2/3/4, XFS, Btrfs, ReiserFS, JFS)**
```bash
# Debian/Ubuntu
sudo apt install acl

# RHEL/CentOS/Fedora
sudo yum install acl
# or
sudo dnf install acl
```

### **NFSv4 ACL Support**
```bash
# Debian/Ubuntu
sudo apt install nfs4-acl-tools

# RHEL/CentOS/Fedora
sudo yum install nfs4-acl-tools
# or
sudo dnf install nfs4-acl-tools
```

### **ZFS ACL Support**
```bash
# Debian/Ubuntu
sudo apt install zfsutils-linux

# RHEL/CentOS/Fedora
sudo yum install zfs
# or
sudo dnf install zfs
```

### **NTFS ACL Support**
```bash
# Debian/Ubuntu
sudo apt install ntfs-3g

# RHEL/CentOS/Fedora
sudo yum install ntfs-3g
# or
sudo dnf install ntfs-3g
```

### **CIFS/SMB ACL Support**
```bash
# Debian/Ubuntu
sudo apt install cifs-utils

# RHEL/CentOS/Fedora
sudo yum install cifs-utils
# or
sudo dnf install cifs-utils
```

## 🗂️ **File System Details**

### **1. Ext2/Ext3/Ext4 File Systems**

**Characteristics:**
- Most widely used Linux file systems
- POSIX ACL support requires `acl` mount option
- Excellent compatibility and stability

**ACL Features:**
- Standard POSIX ACLs (user, group, other, mask)
- Extended ACLs (named users and groups)
- ACL inheritance

**Usage:**
```bash
# Check if ACL support is enabled
mount | grep acl

# Enable ACL support if not mounted
sudo mount -o remount,acl /mount/point

# Backup Ext4 ACLs
./enhanced_acl_backup.py backup /ext4/data acls.txt --type posix

# Restore Ext4 ACLs
./enhanced_acl_backup.py restore acls.txt --type posix
```

**Mount Configuration:**
```bash
# /etc/fstab entry with ACL support
/dev/sda1 /data ext4 defaults,acl 0 2
```

### **2. XFS File System**

**Characteristics:**
- High-performance journaling file system
- ACL support enabled by default
- Excellent for large files and high I/O

**ACL Features:**
- Full POSIX ACL support
- No additional mount options required
- Excellent performance with ACLs

**Usage:**
```bash
# Backup XFS ACLs
./enhanced_acl_backup.py backup /xfs/data acls.txt --type posix --workers 16

# Restore XFS ACLs
./enhanced_acl_backup.py restore acls.txt --type posix --workers 8
```

### **3. Btrfs File System**

**Characteristics:**
- Modern copy-on-write file system
- Built-in snapshot and compression support
- ACL support enabled by default

**ACL Features:**
- Full POSIX ACL support
- Works with snapshots
- No additional configuration required

**Usage:**
```bash
# Backup Btrfs ACLs
./enhanced_acl_backup.py backup /btrfs/data acls.txt --type posix --metadata

# Restore Btrfs ACLs
./enhanced_acl_backup.py restore acls.txt --type posix --verify
```

### **4. ZFS File System**

**Characteristics:**
- Advanced file system with built-in volume management
- Supports both POSIX and native ZFS ACLs
- Excellent data integrity features

**ACL Features:**
- POSIX ACLs via `getfacl`/`setfacl`
- Native ZFS ACLs with advanced features
- ACL inheritance modes (passthrough, restricted, discard)
- ACL modes (passthrough, restricted, discard)

**Usage:**
```bash
# Check ZFS ACL settings
zfs get aclmode,aclinherit pool/dataset

# Set ZFS ACL mode
zfs set aclmode=passthrough pool/dataset
zfs set aclinherit=passthrough pool/dataset

# Backup ZFS ACLs (POSIX)
./enhanced_acl_backup.py backup /zfs/pool/dataset acls.txt --type posix --metadata

# Backup ZFS ACLs (Native - requires custom implementation)
./enhanced_acl_backup.py backup /zfs/pool/dataset zfs_acls.txt --type zfs --metadata
```

**ZFS ACL Configuration:**
```bash
# ACL Modes
zfs set aclmode=passthrough pool/dataset    # Preserve all ACLs
zfs set aclmode=restricted pool/dataset     # Restrict ACLs to basic permissions
zfs set aclmode=discard pool/dataset       # Discard ACLs

# ACL Inheritance
zfs set aclinherit=passthrough pool/dataset  # Inherit all ACLs
zfs set aclinherit=restricted pool/dataset   # Inherit restricted ACLs
zfs set aclinherit=discard pool/dataset      # Don't inherit ACLs
```

### **5. NFS File System**

**Characteristics:**
- Network file system protocol
- Supports NFSv4 ACLs
- Cross-platform compatibility

**ACL Features:**
- NFSv4 ACLs with rich permission model
- Windows-compatible ACLs
- Advanced inheritance and delegation

**Usage:**
```bash
# Backup NFS ACLs
./enhanced_acl_backup.py backup /nfs/share acls.txt --type nfsv4 --compress

# Restore NFS ACLs
./enhanced_acl_backup.py restore acls.txt --type nfsv4 --workers 4
```

**NFS Configuration:**
```bash
# Mount NFS with ACL support
mount -t nfs4 -o acl server:/share /mnt/nfs

# /etc/fstab entry
server:/share /mnt/nfs nfs4 acl,defaults 0 0
```

### **6. NTFS File System**

**Characteristics:**
- Windows NTFS file system via ntfs-3g
- Full Windows ACL compatibility
- Cross-platform Windows/Linux support

**ACL Features:**
- Windows-style ACLs (DACLs, SACLs)
- Security Identifiers (SIDs)
- Advanced inheritance and auditing

**Usage:**
```bash
# Mount NTFS with ACL support
sudo mount -t ntfs-3g -o acl /dev/sda1 /mnt/windows

# Backup NTFS ACLs
./enhanced_acl_backup.py backup /mnt/windows acls.txt --type ntfs --compress

# Restore NTFS ACLs
./enhanced_acl_backup.py restore acls.txt --type ntfs --verify
```

**NTFS Mount Configuration:**
```bash
# /etc/fstab entry with ACL support
/dev/sda1 /mnt/windows ntfs-3g acl,defaults 0 0
```

### **7. CIFS/SMB File System**

**Characteristics:**
- Windows network file sharing protocol
- SMB ACL support
- Cross-platform Windows/Linux compatibility

**ACL Features:**
- SMB ACLs compatible with Windows
- Network-based ACL management
- Advanced security features

**Usage:**
```bash
# Mount CIFS with ACL support
sudo mount -t cifs -o acl,username=user,password=pass //server/share /mnt/smb

# Backup CIFS ACLs
./enhanced_acl_backup.py backup /mnt/smb acls.txt --type cifs --metadata

# Restore CIFS ACLs
./enhanced_acl_backup.py restore acls.txt --type cifs --workers 2
```

**CIFS Mount Configuration:**
```bash
# /etc/fstab entry with ACL support
//server/share /mnt/smb cifs acl,username=user,password=pass,defaults 0 0
```

## 🔍 **File System Detection**

The tool automatically detects the file system type and checks ACL support:

```bash
# Example output showing filesystem detection
2024-01-15 10:30:45 - INFO - Detected filesystem: ext4
2024-01-15 10:30:45 - INFO - Mount options: rw,relatime,acl
2024-01-15 10:30:45 - INFO - ACL support: {'posix': True, 'nfsv4': False, 'zfs': False, 'ntfs': False, 'cifs': False}
```

## ⚠️ **Common Issues and Solutions**

### **ACL Mount Option Not Enabled**
```bash
# Error: Filesystem ext4 does not support POSIX ACLs or ACL mount option not enabled
# Solution: Remount with ACL support
sudo mount -o remount,acl /mount/point

# Or update /etc/fstab
/dev/sda1 /data ext4 defaults,acl 0 2
```

### **Missing ACL Tools**
```bash
# Error: POSIX ACL tools (getfacl/setfacl) not found
# Solution: Install ACL tools
sudo apt install acl  # Debian/Ubuntu
sudo yum install acl  # RHEL/CentOS
```

### **ZFS ACL Configuration**
```bash
# Error: ZFS ACL tools not found
# Solution: Install ZFS utilities
sudo apt install zfsutils-linux  # Debian/Ubuntu
sudo yum install zfs            # RHEL/CentOS

# Configure ZFS ACL settings
zfs set aclmode=passthrough pool/dataset
zfs set aclinherit=passthrough pool/dataset
```

### **NTFS ACL Support**
```bash
# Error: NTFS ACL tools (ntfs-3g) not found
# Solution: Install ntfs-3g
sudo apt install ntfs-3g  # Debian/Ubuntu
sudo yum install ntfs-3g  # RHEL/CentOS

# Mount with ACL support
sudo mount -t ntfs-3g -o acl /dev/sda1 /mnt/windows
```

## 📊 **Performance Considerations**

### **File System Performance Rankings**
1. **XFS**: Best performance for large files and high I/O
2. **Btrfs**: Good performance with advanced features
3. **Ext4**: Excellent general-purpose performance
4. **ZFS**: Good performance with advanced features
5. **NFS**: Network-dependent performance
6. **NTFS**: Good performance via ntfs-3g
7. **CIFS**: Network-dependent performance

### **Recommended Worker Counts by File System**
- **XFS**: 8-16 workers (excellent parallel performance)
- **Btrfs**: 4-8 workers (good parallel performance)
- **Ext4**: 4-8 workers (good parallel performance)
- **ZFS**: 4-8 workers (good parallel performance)
- **NFS**: 2-4 workers (network limited)
- **NTFS**: 2-4 workers (ntfs-3g limited)
- **CIFS**: 1-2 workers (network limited)

## 🔒 **Security Considerations**

### **File System Security Features**
- **POSIX ACLs**: Standard Unix security model
- **NFSv4 ACLs**: Rich permission model with delegation
- **ZFS ACLs**: Advanced inheritance and auditing
- **NTFS ACLs**: Windows-compatible security model
- **CIFS ACLs**: Network-based security model

### **Cross-Platform Compatibility**
- **POSIX → NTFS**: Limited compatibility (basic permissions)
- **NTFS → POSIX**: Limited compatibility (basic permissions)
- **NFSv4 → Windows**: Good compatibility
- **Windows → NFSv4**: Good compatibility

## 📚 **Additional Resources**

### **File System Documentation**
- [Ext4 Documentation](https://ext4.wiki.kernel.org/)
- [XFS Documentation](https://xfs.wiki.kernel.org/)
- [Btrfs Documentation](https://btrfs.wiki.kernel.org/)
- [ZFS Documentation](https://openzfs.org/wiki/)
- [NFS Documentation](https://nfs.sourceforge.net/)
- [NTFS-3G Documentation](https://ntfs-3g.org/)
- [CIFS Documentation](https://www.samba.org/cifs/)

### **ACL Documentation**
- [POSIX ACLs](https://www.gnu.org/software/coreutils/manual/html_node/Access-Control-Lists.html)
- [NFSv4 ACLs](https://tools.ietf.org/html/rfc5661)
- [ZFS ACLs](https://openzfs.org/wiki/Documentation/ZfsAcl)
- [Windows ACLs](https://docs.microsoft.com/en-us/windows/security/identity-protection/access-control/access-control-lists)

---

**File System Support Version**: 2.1  
**Last Updated**: January 2024  
**Compatibility**: Linux with various file systems
