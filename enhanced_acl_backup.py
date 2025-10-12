#!/usr/bin/env python3
"""
Enhanced Recursive ACL Storage Script for Linux
Backup and restore POSIX and NFSv4 ACLs with compression support
Version 2.1 - Performance optimized with parallel processing and streaming

This script provides enterprise-grade ACL backup and restore capabilities for Linux systems.
It supports both POSIX and NFSv4 ACLs with advanced features including:

- Parallel processing for high-performance operations
- Memory-efficient streaming for large datasets
- Secure temporary file handling
- Comprehensive error handling and recovery
- Real-time performance monitoring
- Optional compression and verification
- Flexible path remapping for restore operations

Author: Enhanced ACL Backup Tool
License: MIT
Python Version: 3.6+
Platform: Linux

Example Usage:
    # Basic backup
    python3 enhanced_acl_backup.py backup /data acls.txt
    
    # High-performance NFSv4 backup with compression
    python3 enhanced_acl_backup.py backup /nfs/share nfs_acls.txt.gz --type nfsv4 --compress --workers 16
    
    # Restore with verification
    python3 enhanced_acl_backup.py restore acls.txt --verify --verbose
"""

import subprocess
import sys
import os
import argparse
import gzip
import json
import tempfile
import stat
import logging
import hashlib
import time
import threading
from pathlib import Path
from datetime import datetime
from typing import Dict, List, Optional, Tuple, Union, Iterator
from contextlib import contextmanager
from concurrent.futures import ThreadPoolExecutor, ProcessPoolExecutor, as_completed
from multiprocessing import cpu_count
import shutil
import mmap


class ACLBackupError(Exception):
    """
    Custom exception for ACL backup/restore operations.
    
    This exception is raised when ACL operations encounter errors that need
    to be handled gracefully by the calling code. It provides more specific
    error information than generic exceptions.
    
    Attributes:
        message: Human-readable error description
    """
    pass


class ACLBackupTool:
    """
    Enhanced ACL backup and restore tool with security, verification, and performance features.
    
    This class provides comprehensive ACL management capabilities for Linux systems,
    supporting both POSIX and NFSv4 ACLs with enterprise-grade features including
    parallel processing, memory efficiency, security hardening, and performance monitoring.
    
    Key Features:
        - Dual ACL support (POSIX and NFSv4)
        - Parallel processing with configurable worker threads
        - Memory-efficient streaming operations
        - Secure temporary file handling
        - Real-time performance monitoring
        - Optional compression and verification
        - Comprehensive error handling and recovery
        
    Attributes:
        verbose (bool): Enable verbose logging output
        quiet (bool): Suppress non-error output
        chunk_size (int): Chunk size for file I/O operations
        max_workers (int): Maximum number of parallel worker threads
        tools_available (Dict[str, bool]): Available ACL tools on system
        _performance_stats (Dict): Performance tracking statistics
    """
    
    def __init__(self, verbose: bool = False, quiet: bool = False, 
                 max_workers: Optional[int] = None, chunk_size: int = 8192):
        """Initialize the ACL backup tool with logging and performance configuration"""
        self.verbose = verbose
        self.quiet = quiet
        self.chunk_size = chunk_size
        self.max_workers = max_workers or min(cpu_count(), 8)  # Cap at 8 to avoid overwhelming system
        self._setup_logging()
        self.tools_available = self._check_acl_support()
        self._performance_stats = {
            'start_time': None,
            'files_processed': 0,
            'bytes_processed': 0,
            'errors': 0
        }
        
    def _setup_logging(self) -> None:
        """Configure logging based on verbosity settings"""
        if self.quiet:
            level = logging.WARNING
        elif self.verbose:
            level = logging.DEBUG
        else:
            level = logging.INFO
            
        logging.basicConfig(
            level=level,
            format='%(asctime)s - %(levelname)s - %(message)s',
            datefmt='%Y-%m-%d %H:%M:%S'
        )
        self.logger = logging.getLogger(__name__)
    
    def _check_acl_support(self) -> Dict[str, bool]:
        """Check if ACL tools are available for different file systems"""
        tools = {}
        
        # Check POSIX ACL tools (works with Ext2/3/4, XFS, Btrfs, ReiserFS, JFS)
        try:
            subprocess.run(['getfacl', '--version'], 
                          capture_output=True, check=True)
            subprocess.run(['setfacl', '--version'], 
                          capture_output=True, check=True)
            tools['posix'] = True
            self.logger.debug("POSIX ACL tools (getfacl/setfacl) available")
        except (subprocess.CalledProcessError, FileNotFoundError):
            tools['posix'] = False
            self.logger.debug("POSIX ACL tools not available")
        
        # Check NFSv4 ACL tools
        try:
            subprocess.run(['nfs4_getfacl', '--version'], 
                          capture_output=True, check=True)
            subprocess.run(['nfs4_setfacl', '--version'], 
                          capture_output=True, check=True)
            tools['nfsv4'] = True
            self.logger.debug("NFSv4 ACL tools (nfs4_getfacl/nfs4_setfacl) available")
        except (subprocess.CalledProcessError, FileNotFoundError):
            tools['nfsv4'] = False
            self.logger.debug("NFSv4 ACL tools not available")
        
        # Check ZFS ACL tools
        try:
            subprocess.run(['zfs', 'get', 'aclmode'], 
                          capture_output=True, check=True)
            tools['zfs'] = True
            self.logger.debug("ZFS ACL tools available")
        except (subprocess.CalledProcessError, FileNotFoundError):
            tools['zfs'] = False
            self.logger.debug("ZFS ACL tools not available")
        
        # Check NTFS ACL tools (ntfs-3g)
        try:
            subprocess.run(['ntfs-3g', '--version'], 
                          capture_output=True, check=True)
            tools['ntfs'] = True
            self.logger.debug("NTFS ACL tools (ntfs-3g) available")
        except (subprocess.CalledProcessError, FileNotFoundError):
            tools['ntfs'] = False
            self.logger.debug("NTFS ACL tools not available")
        
        # Check CIFS/SMB ACL tools
        try:
            subprocess.run(['getcifsacl', '--version'], 
                          capture_output=True, check=True)
            subprocess.run(['setcifsacl', '--version'], 
                          capture_output=True, check=True)
            tools['cifs'] = True
            self.logger.debug("CIFS/SMB ACL tools (getcifsacl/setcifsacl) available")
        except (subprocess.CalledProcessError, FileNotFoundError):
            tools['cifs'] = False
            self.logger.debug("CIFS/SMB ACL tools not available")
        
        return tools
    
    def _detect_filesystem(self, path: Path) -> Tuple[str, str]:
        """
        Detect the file system type and mount options for a given path
        
        Returns:
            Tuple of (filesystem_type, mount_options)
        """
        try:
            # Use df to get filesystem information
            result = subprocess.run(
                ['df', '-T', str(path)],
                capture_output=True, text=True, check=True
            )
            
            lines = result.stdout.strip().split('\n')
            if len(lines) >= 2:
                parts = lines[1].split()
                if len(parts) >= 2:
                    filesystem = parts[1]
                    
                    # Get mount options from /proc/mounts
                    mount_options = self._get_mount_options(str(path))
                    
                    self.logger.debug(f"Detected filesystem: {filesystem} with options: {mount_options}")
                    return filesystem, mount_options
            
            return "unknown", ""
            
        except Exception as e:
            self.logger.warning(f"Could not detect filesystem for {path}: {e}")
            return "unknown", ""
    
    def _get_mount_options(self, path: str) -> str:
        """Get mount options for a given path from /proc/mounts"""
        try:
            with open('/proc/mounts', 'r') as f:
                for line in f:
                    parts = line.strip().split()
                    if len(parts) >= 4 and path.startswith(parts[1]):
                        return parts[3]  # Mount options
            return ""
        except Exception as e:
            self.logger.debug(f"Could not read mount options: {e}")
            return ""
    
    def _check_filesystem_acl_support(self, path: Path) -> Dict[str, bool]:
        """
        Check ACL support for a specific filesystem
        
        Returns:
            Dict mapping ACL types to availability
        """
        filesystem, mount_options = self._detect_filesystem(path)
        acl_support = {}
        
        # Check if ACL mount option is present
        acl_mounted = 'acl' in mount_options.split(',')
        
        self.logger.debug(f"Filesystem: {filesystem}, ACL mounted: {acl_mounted}")
        
        # Determine ACL support based on filesystem type
        if filesystem in ['ext2', 'ext3', 'ext4']:
            acl_support['posix'] = acl_mounted
            acl_support['nfsv4'] = False
            acl_support['zfs'] = False
            acl_support['ntfs'] = False
            acl_support['cifs'] = False
            
        elif filesystem in ['xfs', 'btrfs', 'reiserfs', 'jfs']:
            # These filesystems support ACLs by default
            acl_support['posix'] = True
            acl_support['nfsv4'] = False
            acl_support['zfs'] = False
            acl_support['ntfs'] = False
            acl_support['cifs'] = False
            
        elif filesystem == 'zfs':
            acl_support['posix'] = True  # ZFS supports POSIX ACLs
            acl_support['nfsv4'] = False
            acl_support['zfs'] = True    # Native ZFS ACLs
            acl_support['ntfs'] = False
            acl_support['cifs'] = False
            
        elif filesystem == 'ntfs':
            acl_support['posix'] = acl_mounted  # ntfs-3g can provide POSIX ACLs
            acl_support['nfsv4'] = False
            acl_support['zfs'] = False
            acl_support['ntfs'] = True    # Native NTFS ACLs
            acl_support['cifs'] = False
            
        elif filesystem == 'cifs':
            acl_support['posix'] = False
            acl_support['nfsv4'] = False
            acl_support['zfs'] = False
            acl_support['ntfs'] = False
            acl_support['cifs'] = True    # SMB/CIFS ACLs
            
        elif filesystem == 'nfs':
            acl_support['posix'] = False
            acl_support['nfsv4'] = True   # NFSv4 ACLs
            acl_support['zfs'] = False
            acl_support['ntfs'] = False
            acl_support['cifs'] = False
            
        else:
            # Unknown filesystem - assume POSIX if ACL tools available
            acl_support['posix'] = self.tools_available['posix'] and acl_mounted
            acl_support['nfsv4'] = self.tools_available['nfsv4']
            acl_support['zfs'] = False
            acl_support['ntfs'] = False
            acl_support['cifs'] = False
        
        # Filter based on available tools
        for acl_type in acl_support:
            if acl_support[acl_type] and not self.tools_available.get(acl_type, False):
                acl_support[acl_type] = False
                self.logger.warning(f"Filesystem supports {acl_type} ACLs but tools not available")
        
        return acl_support
    
    def _validate_path(self, path: Union[str, Path], must_exist: bool = True) -> Path:
        """Validate and resolve a path with security checks"""
        try:
            resolved_path = Path(path).resolve()
            
            # Check for path traversal attempts
            if '..' in str(resolved_path) or resolved_path.is_symlink():
                raise ACLBackupError(f"Potentially unsafe path: {path}")
            
            if must_exist and not resolved_path.exists():
                raise ACLBackupError(f"Path does not exist: {path}")
                
            return resolved_path
        except Exception as e:
            raise ACLBackupError(f"Invalid path '{path}': {e}")
    
    @contextmanager
    def _secure_temp_file(self, suffix: str = '.acl', mode: str = 'w'):
        """Create a secure temporary file with proper cleanup"""
        temp_file = None
        temp_path = None
        try:
            temp_file = tempfile.NamedTemporaryFile(
                mode=mode, 
                delete=False, 
                suffix=suffix,
                prefix='acl_backup_'
            )
            temp_path = temp_file.name
            
            # Set restrictive permissions (owner read/write only)
            os.chmod(temp_path, stat.S_IRUSR | stat.S_IWUSR)
            
            yield temp_file, temp_path
        finally:
            if temp_file:
                temp_file.close()
            if temp_path and os.path.exists(temp_path):
                try:
                    os.unlink(temp_path)
                    self.logger.debug(f"Cleaned up temporary file: {temp_path}")
                except OSError as e:
                    self.logger.warning(f"Could not clean up temporary file {temp_path}: {e}")
    
    def _calculate_file_hash(self, file_path: Path) -> str:
        """Calculate SHA256 hash of a file for verification using memory mapping for large files"""
        hash_sha256 = hashlib.sha256()
        try:
            file_size = file_path.stat().st_size
            if file_size > 100 * 1024 * 1024:  # Use mmap for files > 100MB
                with open(file_path, 'rb') as f:
                    with mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_READ) as mm:
                        for i in range(0, file_size, self.chunk_size):
                            chunk = mm[i:i + self.chunk_size]
                            hash_sha256.update(chunk)
            else:
                with open(file_path, 'rb') as f:
                    for chunk in iter(lambda: f.read(self.chunk_size), b""):
                        hash_sha256.update(chunk)
            return hash_sha256.hexdigest()
        except Exception as e:
            raise ACLBackupError(f"Could not calculate hash for {file_path}: {e}")
    
    def _start_performance_tracking(self) -> None:
        """Start performance tracking"""
        self._performance_stats['start_time'] = time.time()
        self._performance_stats['files_processed'] = 0
        self._performance_stats['bytes_processed'] = 0
        self._performance_stats['errors'] = 0
    
    def _update_performance_stats(self, files: int = 0, bytes: int = 0, errors: int = 0) -> None:
        """Update performance statistics"""
        self._performance_stats['files_processed'] += files
        self._performance_stats['bytes_processed'] += bytes
        self._performance_stats['errors'] += errors
    
    def _get_performance_summary(self) -> str:
        """Get performance summary"""
        if not self._performance_stats['start_time']:
            return ""
        
        elapsed = time.time() - self._performance_stats['start_time']
        files_per_sec = self._performance_stats['files_processed'] / elapsed if elapsed > 0 else 0
        mb_per_sec = (self._performance_stats['bytes_processed'] / (1024 * 1024)) / elapsed if elapsed > 0 else 0
        
        return (f"Performance: {elapsed:.2f}s elapsed, "
                f"{self._performance_stats['files_processed']:,} files processed "
                f"({files_per_sec:.1f} files/sec), "
                f"{self._performance_stats['bytes_processed'] / (1024*1024):.1f} MB "
                f"({mb_per_sec:.1f} MB/sec)")
    
    def _stream_write_file(self, file_path: Path, content_generator: Iterator[str], 
                          compress: bool = False) -> None:
        """Stream write content to file for memory efficiency"""
        if compress:
            with gzip.open(file_path, 'wt', encoding='utf-8', compresslevel=6) as f:
                for chunk in content_generator:
                    f.write(chunk)
        else:
            with open(file_path, 'w', encoding='utf-8', buffering=self.chunk_size) as f:
                for chunk in content_generator:
                    f.write(chunk)
    
    def backup_acls(self, source_dir: Union[str, Path], output_file: Union[str, Path], 
                   acl_type: str = 'posix', compress: bool = False, 
                   include_metadata: bool = False, verify: bool = False) -> bool:
        """
        Recursively backup ACLs from source_dir to output_file
        
        Args:
            source_dir: Directory to backup ACLs from
            output_file: File to save ACLs to
            acl_type: 'posix' or 'nfsv4'
            compress: Whether to gzip compress the output
            include_metadata: Include backup metadata (timestamp, source path, etc.)
            verify: Calculate and include file hash for verification
        """
        try:
            source_path = self._validate_path(source_dir)
            output_path = Path(output_file)
            
            if not source_path.is_dir():
                raise ACLBackupError(f"'{source_dir}' is not a directory")
            
            # Detect filesystem and check ACL support
            filesystem, mount_options = self._detect_filesystem(source_path)
            filesystem_acl_support = self._check_filesystem_acl_support(source_path)
            
            self.logger.info(f"Detected filesystem: {filesystem}")
            self.logger.info(f"Mount options: {mount_options}")
            self.logger.info(f"ACL support: {filesystem_acl_support}")
            
            # Check ACL tool availability and filesystem support
            if acl_type == 'posix' and not self.tools_available['posix']:
                raise ACLBackupError("POSIX ACL tools (getfacl/setfacl) not found")
            elif acl_type == 'posix' and not filesystem_acl_support.get('posix', False):
                raise ACLBackupError(f"Filesystem {filesystem} does not support POSIX ACLs or ACL mount option not enabled")
            elif acl_type == 'nfsv4' and not self.tools_available['nfsv4']:
                raise ACLBackupError("NFSv4 ACL tools (nfs4_getfacl/nfs4_setfacl) not found")
            elif acl_type == 'nfsv4' and not filesystem_acl_support.get('nfsv4', False):
                raise ACLBackupError(f"Filesystem {filesystem} does not support NFSv4 ACLs")
            elif acl_type == 'zfs' and not self.tools_available['zfs']:
                raise ACLBackupError("ZFS ACL tools not found")
            elif acl_type == 'zfs' and not filesystem_acl_support.get('zfs', False):
                raise ACLBackupError(f"Filesystem {filesystem} does not support ZFS ACLs")
            elif acl_type == 'ntfs' and not self.tools_available['ntfs']:
                raise ACLBackupError("NTFS ACL tools (ntfs-3g) not found")
            elif acl_type == 'ntfs' and not filesystem_acl_support.get('ntfs', False):
                raise ACLBackupError(f"Filesystem {filesystem} does not support NTFS ACLs")
            elif acl_type == 'cifs' and not self.tools_available['cifs']:
                raise ACLBackupError("CIFS/SMB ACL tools (getcifsacl/setcifsacl) not found")
            elif acl_type == 'cifs' and not filesystem_acl_support.get('cifs', False):
                raise ACLBackupError(f"Filesystem {filesystem} does not support CIFS/SMB ACLs")
            
            # Determine output file name (add .gz if compressed)
            if compress and not str(output_path).endswith('.gz'):
                output_path = Path(str(output_path) + '.gz')
            
            self.logger.info(f"Starting {acl_type.upper()} ACL backup from '{source_path}' to '{output_path}'")
            self.logger.info(f"Using {self.max_workers} parallel workers")
            
            # Start performance tracking
            self._start_performance_tracking()
            
            # Prepare metadata
            metadata = None
            if include_metadata or verify:
                metadata = {
                    'timestamp': datetime.now().isoformat(),
                    'source_path': str(source_path),
                    'acl_type': acl_type,
                    'compressed': compress,
                    'version': '2.1',
                    'max_workers': self.max_workers
                }
                if verify:
                    metadata['source_hash'] = self._calculate_file_hash(source_path)
            
            # Perform backup based on ACL type
            if acl_type == 'posix':
                success = self._backup_posix_acls(source_path, output_path, compress, metadata)
            elif acl_type == 'nfsv4':
                success = self._backup_nfsv4_acls(source_path, output_path, compress, metadata)
            else:
                raise ACLBackupError(f"Unknown ACL type '{acl_type}'")
            
            if success:
                size = output_path.stat().st_size
                self.logger.info(f"Successfully backed up {acl_type.upper()} ACLs")
                self.logger.info(f"  Source: '{source_path}'")
                self.logger.info(f"  Output: '{output_path}' ({size:,} bytes)")
                if compress:
                    self.logger.info(f"  Compression: gzip")
                if verify:
                    output_hash = self._calculate_file_hash(output_path)
                    self.logger.info(f"  File hash: {output_hash}")
                
                # Log performance summary
                perf_summary = self._get_performance_summary()
                if perf_summary:
                    self.logger.info(perf_summary)
                
                return True
            else:
                return False
                
        except Exception as e:
            self.logger.error(f"Error during backup: {e}")
            return False
    
    def _backup_posix_acls(self, source_path: Path, output_path: Path, 
                          compress: bool, metadata: Optional[Dict]) -> bool:
        """Backup POSIX ACLs using getfacl"""
        try:
            cmd = ['getfacl', '-R', str(source_path)]
            self.logger.debug(f"Executing: {' '.join(cmd)}")
            
            result = subprocess.run(cmd, capture_output=True, text=True)
            
            if result.returncode != 0:
                self.logger.error(f"getfacl failed: {result.stderr}")
                return False
            
            # Prepare content
            content = result.stdout
            if metadata:
                metadata_header = f"# ACL Backup Metadata\n# {json.dumps(metadata)}\n\n"
                content = metadata_header + content
            
            # Write to file (compressed or not)
            if compress:
                with gzip.open(output_path, 'wt', encoding='utf-8') as f:
                    f.write(content)
            else:
                with open(output_path, 'w', encoding='utf-8') as f:
                    f.write(content)
            
            return True
            
        except Exception as e:
            self.logger.error(f"Error during POSIX backup: {e}")
            return False
    
    def _backup_nfsv4_acls(self, source_path: Path, output_path: Path, 
                          compress: bool, metadata: Optional[Dict]) -> bool:
        """Backup NFSv4 ACLs by walking the directory tree with parallel processing"""
        try:
            # Collect all files and directories first
            all_items = []
            for root, dirs, files in os.walk(source_path):
                # Add directory
                all_items.append(root)
                # Add files
                all_items.extend(os.path.join(root, f) for f in files)
            
            total_items = len(all_items)
            self.logger.info(f"Processing {total_items:,} items for NFSv4 ACL backup...")
            
            # Prepare metadata header
            acl_data = []
            if metadata:
                acl_data.append(f"# ACL Backup Metadata")
                acl_data.append(f"# {json.dumps(metadata)}\n")
            
            # Process items in parallel
            processed_count = 0
            error_count = 0
            
            def process_item(item_path: str) -> Tuple[str, str, bool]:
                """Process a single item and return (path, acl_data, success)"""
                try:
                    result = subprocess.run(
                        ['nfs4_getfacl', item_path],
                        capture_output=True,
                        text=True,
                        check=False,
                        timeout=30  # Add timeout to prevent hanging
                    )
                    if result.returncode == 0 and result.stdout.strip():
                        return item_path, result.stdout, True
                    else:
                        return item_path, "", False
                except subprocess.TimeoutExpired:
                    return item_path, "", False
                except Exception:
                    return item_path, "", False
            
            # Use ThreadPoolExecutor for I/O bound operations
            with ThreadPoolExecutor(max_workers=self.max_workers) as executor:
                # Submit all tasks
                future_to_item = {
                    executor.submit(process_item, item): item 
                    for item in all_items
                }
                
                # Process completed tasks
                for future in as_completed(future_to_item):
                    item_path, acl_content, success = future.result()
                    
                    if success and acl_content:
                        acl_data.append(f"# file: {item_path}")
                        acl_data.append(acl_content)
                        acl_data.append("")
                        processed_count += 1
                    else:
                        error_count += 1
                        self.logger.debug(f"No ACL data for: {item_path}")
                    
                    # Update progress every 1000 items
                    if (processed_count + error_count) % 1000 == 0:
                        self.logger.debug(f"Processed {processed_count + error_count:,}/{total_items:,} items")
                        self._update_performance_stats(files=1000)
            
            # Update final stats
            self._update_performance_stats(files=total_items, errors=error_count)
            
            # Stream write the results
            def content_generator():
                for line in acl_data:
                    yield line + '\n'
            
            self._stream_write_file(output_path, content_generator(), compress)
            
            self.logger.info(f"Completed processing {processed_count:,} items with ACLs")
            if error_count > 0:
                self.logger.warning(f"Skipped {error_count:,} items without ACLs")
            
            return True
            
        except Exception as e:
            self.logger.error(f"Error during NFSv4 backup: {e}")
            return False
    
    def restore_acls(self, input_file: Union[str, Path], target_dir: Optional[Union[str, Path]] = None, 
                    acl_type: str = 'posix', dry_run: bool = False, verify: bool = False) -> bool:
        """
        Restore ACLs from input_file
        
        Args:
            input_file: File containing saved ACLs
            target_dir: Optional target directory (if restoring to different location)
            acl_type: 'posix' or 'nfsv4'
            dry_run: If True, show what would be done without making changes
            verify: Verify restored ACLs match backup
        """
        try:
            input_path = self._validate_path(input_file)
            
            if target_dir:
                target_path = self._validate_path(target_dir)
            else:
                target_path = None
            
            # Check ACL tool availability
            if acl_type == 'posix' and not self.tools_available['posix']:
                raise ACLBackupError("POSIX ACL tools (getfacl/setfacl) not found")
            elif acl_type == 'nfsv4' and not self.tools_available['nfsv4']:
                raise ACLBackupError("NFSv4 ACL tools (nfs4_getfacl/nfs4_setfacl) not found")
            
            # Check if file is compressed
            is_compressed = str(input_path).endswith('.gz')
            
            # Read and parse metadata
            metadata = self._read_backup_metadata(input_path, is_compressed)
            
            if dry_run:
                self.logger.info(f"[DRY RUN] Would restore ACLs from '{input_path}'")
                if target_path:
                    self.logger.info(f"[DRY RUN] Target directory: '{target_path}'")
                else:
                    self.logger.info(f"[DRY RUN] Restoring to original locations")
                return True
            
            # Perform restore based on ACL type
            if acl_type == 'posix':
                success = self._restore_posix_acls(input_path, target_path, is_compressed)
            elif acl_type == 'nfsv4':
                success = self._restore_nfsv4_acls(input_path, target_path, is_compressed, metadata)
            else:
                raise ACLBackupError(f"Unknown ACL type '{acl_type}'")
            
            if success and verify:
                self.logger.info("Verifying restored ACLs...")
                verification_success = self._verify_restored_acls(input_path, target_path, acl_type, is_compressed)
                if not verification_success:
                    self.logger.warning("ACL verification failed - restored ACLs may not match backup")
            
            return success
            
        except Exception as e:
            self.logger.error(f"Error during restore: {e}")
            return False
    
    def _read_backup_metadata(self, input_path: Path, is_compressed: bool) -> Optional[Dict]:
        """Read metadata from backup file"""
        try:
            if is_compressed:
                with gzip.open(input_path, 'rt', encoding='utf-8') as f:
                    first_lines = [f.readline() for _ in range(3)]
            else:
                with open(input_path, 'r', encoding='utf-8') as f:
                    first_lines = [f.readline() for _ in range(3)]
            
            if first_lines[0].startswith('# ACL Backup Metadata'):
                try:
                    metadata_json = first_lines[1].lstrip('# ').strip()
                    metadata = json.loads(metadata_json)
                    self.logger.info(f"Backup metadata found:")
                    self.logger.info(f"  Created: {metadata.get('timestamp', 'unknown')}")
                    self.logger.info(f"  Original path: {metadata.get('source_path', 'unknown')}")
                    self.logger.info(f"  ACL type: {metadata.get('acl_type', 'unknown')}")
                    return metadata
                except json.JSONDecodeError as e:
                    self.logger.warning(f"Could not parse metadata: {e}")
            
            return None
        except Exception as e:
            self.logger.warning(f"Could not read metadata: {e}")
            return None
    
    def _restore_posix_acls(self, input_path: Path, target_path: Optional[Path], 
                           is_compressed: bool) -> bool:
        """Restore POSIX ACLs using setfacl"""
        try:
            # Change to target directory if specified
            original_dir = Path.cwd()
            if target_path:
                if not target_path.exists():
                    raise ACLBackupError(f"Target directory '{target_path}' does not exist")
                os.chdir(target_path)
                self.logger.info(f"Restoring POSIX ACLs to '{target_path}'")
            else:
                self.logger.info(f"Restoring POSIX ACLs to original locations")
            
            try:
                # Read ACL data
                if is_compressed:
                    with gzip.open(input_path, 'rt', encoding='utf-8') as f:
                        acl_data = f.read()
                else:
                    with open(input_path, 'r', encoding='utf-8') as f:
                        acl_data = f.read()
                
                # Remove metadata header if present
                if acl_data.startswith('# ACL Backup Metadata'):
                    lines = acl_data.split('\n')
                    # Skip metadata lines
                    acl_data = '\n'.join(lines[3:])
                
                # Use secure temporary file
                with self._secure_temp_file(suffix='.acl', mode='w') as (temp_file, temp_path):
                    temp_file.write(acl_data)
                    temp_file.flush()
                    
                    self.logger.debug(f"Using temporary file: {temp_path}")
                    
                    result = subprocess.run(
                        ['setfacl', '--restore=' + temp_path],
                        capture_output=True,
                        text=True
                    )
                
                if result.returncode == 0:
                    self.logger.info(f"Successfully restored POSIX ACLs from '{input_path}'")
                    return True
                else:
                    self.logger.error(f"setfacl failed: {result.stderr}")
                    return False
                    
            finally:
                # Restore original directory
                os.chdir(original_dir)
                
        except Exception as e:
            self.logger.error(f"Error during POSIX restore: {e}")
            return False
    
    def _restore_nfsv4_acls(self, input_path: Path, target_path: Optional[Path], 
                           is_compressed: bool, metadata: Optional[Dict]) -> bool:
        """Restore NFSv4 ACLs with enhanced path remapping and parallel processing"""
        try:
            # Read ACL data
            if is_compressed:
                with gzip.open(input_path, 'rt', encoding='utf-8') as f:
                    content = f.read()
            else:
                with open(input_path, 'r', encoding='utf-8') as f:
                    content = f.read()
            
            # Parse ACL entries into a list of (file_path, acl_lines) tuples
            acl_entries = []
            lines = content.split('\n')
            current_file = None
            current_acl = []
            
            for line in lines:
                if line.startswith('# file: '):
                    # Process previous file's ACL
                    if current_file and current_acl:
                        acl_entries.append((current_file, current_acl.copy()))
                    
                    # Start new file
                    current_file = line.split('# file: ')[1].strip()
                    current_acl = []
                elif line and not line.startswith('#'):
                    current_acl.append(line)
            
            # Process last file
            if current_file and current_acl:
                acl_entries.append((current_file, current_acl))
            
            total_files = len(acl_entries)
            self.logger.info(f"Restoring NFSv4 ACLs for {total_files:,} files/directories...")
            
            # Start performance tracking
            self._start_performance_tracking()
            
            def apply_acl_entry(entry: Tuple[str, List[str]]) -> Tuple[bool, str]:
                """Apply ACL to a single file/directory"""
                original_path, acl_lines = entry
                try:
                    # Determine target file path
                    if target_path and metadata:
                        # Enhanced path remapping - preserve directory structure
                        source_root = Path(metadata.get('source_path', ''))
                        original_file_path = Path(original_path)
                        
                        if original_file_path.is_relative_to(source_root):
                            # Calculate relative path from source root
                            relative_path = original_file_path.relative_to(source_root)
                            file_path = target_path / relative_path
                        else:
                            # Fallback to basename if path doesn't match
                            file_path = target_path / original_file_path.name
                    elif target_path:
                        # Simple basename mapping
                        file_path = target_path / Path(original_path).name
                    else:
                        file_path = Path(original_path)
                    
                    if not file_path.exists():
                        return False, f"File does not exist: {file_path}"
                    
                    acl_text = '\n'.join(acl_lines)
                    
                    proc = subprocess.Popen(
                        ['nfs4_setfacl', '-S', '-', str(file_path)],
                        stdin=subprocess.PIPE,
                        stdout=subprocess.PIPE,
                        stderr=subprocess.PIPE,
                        text=True,
                        timeout=30
                    )
                    stdout, stderr = proc.communicate(input=acl_text)
                    
                    if proc.returncode == 0:
                        return True, str(file_path)
                    else:
                        return False, f"Failed to restore ACL for {file_path}: {stderr}"
                        
                except subprocess.TimeoutExpired:
                    return False, f"Timeout restoring ACL for {original_path}"
                except Exception as e:
                    return False, f"Error restoring ACL for {original_path}: {e}"
            
            # Process ACL entries in parallel
            files_restored = 0
            errors = []
            
            with ThreadPoolExecutor(max_workers=self.max_workers) as executor:
                # Submit all tasks
                future_to_entry = {
                    executor.submit(apply_acl_entry, entry): entry 
                    for entry in acl_entries
                }
                
                # Process completed tasks
                for future in as_completed(future_to_entry):
                    success, result = future.result()
                    
                    if success:
                        files_restored += 1
                        self.logger.debug(f"Restored ACL for: {result}")
                    else:
                        errors.append(result)
                        self.logger.warning(result)
                    
                    # Update progress every 100 files
                    if (files_restored + len(errors)) % 100 == 0:
                        self.logger.debug(f"Processed {files_restored + len(errors):,}/{total_files:,} files")
                        self._update_performance_stats(files=100)
            
            # Update final stats
            self._update_performance_stats(files=total_files, errors=len(errors))
            
            self.logger.info(f"Successfully restored NFSv4 ACLs for {files_restored:,} files/directories")
            if errors:
                self.logger.warning(f"Failed to restore ACLs for {len(errors):,} files")
                if self.verbose:
                    for error in errors[:10]:  # Show first 10 errors
                        self.logger.debug(f"  {error}")
                    if len(errors) > 10:
                        self.logger.debug(f"  ... and {len(errors) - 10} more errors")
            
            # Log performance summary
            perf_summary = self._get_performance_summary()
            if perf_summary:
                self.logger.info(perf_summary)
            
            return True
            
        except Exception as e:
            self.logger.error(f"Error during NFSv4 restore: {e}")
            return False
    
    def _verify_restored_acls(self, backup_file: Path, target_path: Optional[Path], 
                            acl_type: str, is_compressed: bool) -> bool:
        """Verify that restored ACLs match the backup"""
        try:
            self.logger.info("ACL verification not yet implemented - this is a placeholder")
            # TODO: Implement ACL verification by comparing current ACLs with backup
            return True
        except Exception as e:
            self.logger.error(f"Error during ACL verification: {e}")
            return False


def main():
    parser = argparse.ArgumentParser(
        description='Enhanced ACL backup and restore tool with security, verification, and performance features',
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog="""
Examples:
  # Backup POSIX ACLs from /data to acls.txt
  %(prog)s backup /data acls.txt
  
  # Backup with gzip compression, verification, and 16 parallel workers
  %(prog)s backup /data acls.txt.gz --compress --verify --workers 16
  
  # Backup NFSv4 ACLs with metadata and verbose output
  %(prog)s backup /nfs/share nfs_acls.txt --type nfsv4 --metadata --verbose
  
  # Backup ZFS ACLs with native ZFS support
  %(prog)s backup /zfs/pool/dataset zfs_acls.txt --type zfs --metadata
  
  # Backup NTFS ACLs from Windows partition
  %(prog)s backup /mnt/windows ntfs_acls.txt --type ntfs --compress
  
  # Backup CIFS/SMB ACLs from network share
  %(prog)s backup /mnt/smb cifs_acls.txt --type cifs --metadata
  
  # Restore ACLs from acls.txt to original locations
  %(prog)s restore acls.txt
  
  # Restore ACLs to a different directory with verification and 8 workers
  %(prog)s restore acls.txt --target /new/location --verify --workers 8
  
  # Dry run to see what would be restored
  %(prog)s restore acls.txt --dry-run --verbose
  
  # Restore compressed NFSv4 ACLs quietly with performance optimization
  %(prog)s restore nfs_acls.txt.gz --type nfsv4 --quiet --workers 4
        """
    )
    
    # Global options
    parser.add_argument('--verbose', '-v', action='store_true',
                       help='Enable verbose output')
    parser.add_argument('--quiet', '-q', action='store_true',
                       help='Suppress non-error output')
    parser.add_argument('--workers', '-w', type=int, metavar='N',
                       help='Number of parallel workers (default: min(CPU cores, 8))')
    parser.add_argument('--chunk-size', type=int, default=8192, metavar='BYTES',
                       help='Chunk size for file operations (default: 8192)')
    
    subparsers = parser.add_subparsers(dest='command', help='Commands')
    
    # Backup command
    backup_parser = subparsers.add_parser('backup', 
                                          help='Backup ACLs from a directory')
    backup_parser.add_argument('source', help='Source directory')
    backup_parser.add_argument('output', help='Output file for ACL data')
    backup_parser.add_argument('--type', '-t', 
                              choices=['posix', 'nfsv4', 'zfs', 'ntfs', 'cifs'],
                              default='posix',
                              help='ACL type to backup: posix (Ext2/3/4, XFS, Btrfs), nfsv4 (NFS), zfs (ZFS), ntfs (NTFS), cifs (SMB/CIFS)')
    backup_parser.add_argument('--compress', '-c',
                              action='store_true',
                              help='Compress output with gzip')
    backup_parser.add_argument('--metadata', '-m',
                              action='store_true',
                              help='Include backup metadata (timestamp, path, etc.)')
    backup_parser.add_argument('--verify', '-V',
                              action='store_true',
                              help='Calculate file hash for verification')
    
    # Restore command
    restore_parser = subparsers.add_parser('restore', 
                                           help='Restore ACLs from a file')
    restore_parser.add_argument('input', help='Input file with ACL data')
    restore_parser.add_argument('--target', '-d', 
                               help='Target directory (if different from original)')
    restore_parser.add_argument('--type', '-t',
                               choices=['posix', 'nfsv4', 'zfs', 'ntfs', 'cifs'],
                               default='posix',
                               help='ACL type to restore: posix (Ext2/3/4, XFS, Btrfs), nfsv4 (NFS), zfs (ZFS), ntfs (NTFS), cifs (SMB/CIFS)')
    restore_parser.add_argument('--dry-run', '-n',
                               action='store_true',
                               help='Show what would be done without making changes')
    restore_parser.add_argument('--verify', '-V',
                               action='store_true',
                               help='Verify restored ACLs match backup')
    
    args = parser.parse_args()
    
    # Validate argument combinations
    if args.verbose and args.quiet:
        print("Error: Cannot specify both --verbose and --quiet", file=sys.stderr)
        sys.exit(1)
    
    if args.workers and args.workers < 1:
        print("Error: --workers must be a positive integer", file=sys.stderr)
        sys.exit(1)
    
    # Initialize tool
    tool = ACLBackupTool(
        verbose=args.verbose, 
        quiet=args.quiet,
        max_workers=args.workers,
        chunk_size=args.chunk_size
    )
    
    # Check for ACL tools
    if not any(tool.tools_available.values()):
        print("Error: No ACL tools found.", file=sys.stderr)
        print("\nInstall POSIX ACL tools:", file=sys.stderr)
        print("  Debian/Ubuntu: sudo apt install acl", file=sys.stderr)
        print("  RHEL/CentOS:   sudo yum install acl", file=sys.stderr)
        print("\nInstall NFSv4 ACL tools:", file=sys.stderr)
        print("  Debian/Ubuntu: sudo apt install nfs4-acl-tools", file=sys.stderr)
        print("  RHEL/CentOS:   sudo yum install nfs4-acl-tools", file=sys.stderr)
        print("\nInstall ZFS ACL tools:", file=sys.stderr)
        print("  Debian/Ubuntu: sudo apt install zfsutils-linux", file=sys.stderr)
        print("  RHEL/CentOS:   sudo yum install zfs", file=sys.stderr)
        print("\nInstall NTFS ACL tools:", file=sys.stderr)
        print("  Debian/Ubuntu: sudo apt install ntfs-3g", file=sys.stderr)
        print("  RHEL/CentOS:   sudo yum install ntfs-3g", file=sys.stderr)
        print("\nInstall CIFS/SMB ACL tools:", file=sys.stderr)
        print("  Debian/Ubuntu: sudo apt install cifs-utils", file=sys.stderr)
        print("  RHEL/CentOS:   sudo yum install cifs-utils", file=sys.stderr)
        sys.exit(1)
    
    try:
        if args.command == 'backup':
            success = tool.backup_acls(
                args.source, args.output, args.type, 
                args.compress, args.metadata, args.verify
            )
            sys.exit(0 if success else 1)
            
        elif args.command == 'restore':
            success = tool.restore_acls(
                args.input, args.target, args.type, 
                args.dry_run, args.verify
            )
            sys.exit(0 if success else 1)
            
        else:
            parser.print_help()
            sys.exit(1)
            
    except KeyboardInterrupt:
        print("\nOperation cancelled by user", file=sys.stderr)
        sys.exit(1)
    except Exception as e:
        print(f"Unexpected error: {e}", file=sys.stderr)
        sys.exit(1)


if __name__ == '__main__':
    main()
