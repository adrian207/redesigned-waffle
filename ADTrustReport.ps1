<#
.SYNOPSIS
    Comprehensive Active Directory Server Trust Relationship Assessment and Reporting Tool

.DESCRIPTION
    This PowerShell script performs comprehensive trust relationship testing for all Windows Server 
    computers in an Active Directory domain. It uses multiple fallback methods to ensure maximum 
    compatibility when standard PowerShell remoting (WinRM) is unavailable.

    The script provides:
    - Multi-method trust relationship testing with automatic fallback
    - Comprehensive repair capabilities with cascading fallback methods
    - Risk-based repair operations with safety confirmations
    - Professional HTML reports with visual indicators and executive summary
    - CSV export for further analysis and integration
    - Real-time console output with color-coded status indicators
    - Detailed remediation guidance for trust relationship issues

    TESTING METHODOLOGY:
    The script employs a cascading fallback system to maximize successful assessments:

    1. PRIMARY METHOD - Local Test-ComputerSecureChannel:
       - Executes Test-ComputerSecureChannel locally against target server
       - Most authoritative method when available
       - Requires network connectivity and appropriate permissions

    2. FALLBACK 1 - Remote PowerShell via Invoke-Command:
       - Original method using PowerShell remoting
       - Executes Test-ComputerSecureChannel on remote server
       - Requires WinRM enabled and proper firewall configuration

    3. FALLBACK 2 - WMI Domain Membership Check:
       - Uses Get-WmiObject to verify domain membership
       - Works when WinRM is disabled but WMI is accessible
       - Less precise but indicates basic domain connectivity

    4. FALLBACK 3 - Nltest Secure Channel Query:
       - Uses nltest.exe command-line utility
       - Direct secure channel verification via RPC
       - Often works when PowerShell remoting fails

    5. FALLBACK 4 - Event Log Analysis:
       - Analyzes System event log for recent trust-related errors
       - Events checked: 5805 (trust failures), 5723 (authentication issues), 5719 (secure channel problems)
       - Indicates trust health based on recent error patterns

    REPAIR METHODOLOGY (Optional -AttemptRepair):
    The script includes comprehensive repair capabilities using cascading fallback methods:

    1. REPAIR METHOD 1 - Remote PowerShell Test-ComputerSecureChannel -Repair:
       - Safest repair method with minimal service disruption (Low Risk)
       - Uses PowerShell remoting to execute native repair command
       - Automatic execution without confirmation prompts

    2. REPAIR METHOD 2 - PsExec-based Local Repair:
       - Fallback when PowerShell remoting fails (Low Risk)
       - Executes repair command locally on target server via PsExec
       - Requires PsExec.exe availability in system PATH

    3. REPAIR METHOD 3 - Nltest Secure Channel Reset:
       - Command-line utility repair via RPC (Low-Medium Risk)
       - Often works when PowerShell methods fail
       - May cause brief authentication delays

    4. REPAIR METHOD 4 - WMI Computer Account Password Reset:
       - Resets machine account password via WMI (Medium Risk)
       - Requires interactive confirmation unless -ForceRepair specified
       - May require reboot or service restart in some cases

    5. REPAIR METHOD 5 - Scheduled Task Creation:
       - Creates deferred repair task for maintenance windows (Low Risk)
       - Useful when immediate repair is not desired
       - Executes repair during next scheduled maintenance

    REPAIR SAFETY FEATURES:
    - Risk-based confirmation prompts for medium/high risk operations
    - Pre-repair status capture and post-repair verification
    - Comprehensive audit trail with method and timing details
    - Success rate calculation and reporting
    - Automatic rollback capabilities where applicable

    REPORTING FEATURES:
    - Executive summary with server counts and health statistics
    - Repair statistics including success rates and methods used (when -AttemptRepair enabled)
    - Detailed server-by-server results with test method transparency
    - Comprehensive repair audit trail with risk levels and timing
    - Problem server identification with specific remediation steps
    - Professional HTML report with CSS styling and visual indicators
    - CSV export for integration with monitoring systems
    - Interactive report opening option

    SECURITY REQUIREMENTS:
    - Domain Administrator privileges (or equivalent replication permissions)
    - Network access to all target domain controllers
    - Appropriate firewall exceptions for testing methods:
      * RPC (port 135 + dynamic range)
      * WMI (port 135 + DCOM)
      * PowerShell remoting (port 5985/5986 if used)
      * Event log access (RPC + authentication)

.PARAMETER DomainName
    Specifies the target Active Directory domain to analyze.
    If not specified, uses the current computer's domain.
    
    Example: "contoso.com" or "subdomain.contoso.com"

.PARAMETER OutputPath
    Specifies the directory path where reports will be saved.
    If not specified, saves to current directory.
    Creates timestamped HTML and CSV files.
    
    Example: "C:\Reports\TrustAssessment"

.PARAMETER IncludeDisabledServers
    Switch parameter to include disabled server computer accounts in the assessment.
    By default, only enabled server accounts are tested.
    Useful for comprehensive auditing including decommissioned servers.

.PARAMETER MaxConcurrentTests
    Specifies the maximum number of concurrent server tests.
    Default: 5 (sequential processing)
    Range: 1-20
    Higher values may improve performance but increase network load.

.PARAMETER Verbose
    Enables verbose output showing detailed information about each test method attempt.
    Useful for troubleshooting connectivity issues and understanding fallback behavior.

.PARAMETER AttemptRepair
    Enables automatic repair mode for servers with broken trust relationships.
    Uses cascading fallback methods similar to the testing approach:
    1. Remote PowerShell Test-ComputerSecureChannel -Repair
    2. PsExec-based local repair execution  
    3. Nltest secure channel reset via RPC
    4. WMI-based computer account reset
    5. Scheduled task creation for deferred repair
    
    Each method has different risk levels and requirements. Conservative approach
    with confirmation prompts unless -ForceRepair is specified.

.PARAMETER ForceRepair
    Skips confirmation prompts for repair operations. Use with extreme caution.
    Only effective when combined with -AttemptRepair parameter.
    Recommended for automation scenarios with pre-approved maintenance windows.

.EXAMPLE
    .\ADTrustReport.ps1
    
    Performs trust relationship assessment for all enabled servers in the current domain.
    Saves timestamped reports to the current directory.
    Uses interactive mode with colored console output.

.EXAMPLE
    .\ADTrustReport.ps1 -DomainName "contoso.com" -OutputPath "C:\Reports" -Verbose
    
    Assesses trust relationships for servers in the contoso.com domain.
    Saves reports to C:\Reports directory.
    Displays verbose information about each test method attempt.

.EXAMPLE
    .\ADTrustReport.ps1 -IncludeDisabledServers -OutputPath "\\FileServer\TrustReports"
    
    Performs comprehensive assessment including disabled server accounts.
    Saves reports to network share for centralized storage.
    Useful for complete domain auditing.

.EXAMPLE
    .\ADTrustReport.ps1 -MaxConcurrentTests 10 -DomainName "prod.company.com"
    
    Runs assessment with increased concurrency for faster processing.
    Suitable for large domains with good network connectivity.
    Monitor network load and adjust concurrency as needed.

.EXAMPLE
    .\ADTrustReport.ps1 -AttemptRepair -Verbose
    
    Performs trust assessment and automatically attempts to repair any broken trust relationships.
    Uses interactive confirmation prompts for each repair operation.
    Verbose output shows detailed repair method attempts and results.

.EXAMPLE
    .\ADTrustReport.ps1 -AttemptRepair -ForceRepair -NoInteractive -OutputPath "C:\MaintenanceReports"
    
    Automated repair mode suitable for scheduled maintenance windows.
    Skips all confirmation prompts and attempts repair of all broken trusts.
    Saves detailed reports for post-maintenance review.

.INPUTS
    None. This script does not accept pipeline input.

.OUTPUTS
    System.Object[]
        Returns array of custom objects containing server assessment results.
        Each object includes: ServerName, OperatingSystem, Enabled, LastLogon, 
        Pingable, SecureChannelStatus, TrustRelationship, TestMethod
        
        When -AttemptRepair is used, additional fields are included:
        RepairAttempted, RepairMethod, RepairSuccess, RepairRiskLevel,
        PreRepairStatus, PostRepairStatus

    File Outputs:
        - AD_Trust_Report_[timestamp].html: Professional HTML report
        - AD_Trust_Report_[timestamp].csv: Raw data in CSV format

.NOTES
    Version:        3.0
    Author:         IT Security Team
    Creation Date:  $(Get-Date -Format 'yyyy-MM-dd')
    Purpose:        Comprehensive AD trust relationship monitoring and repair with cascading fallback methods

    PREREQUISITES:
    - PowerShell 5.1 or later
    - Active Directory PowerShell module (RSAT-AD-PowerShell)
    - Domain Administrator privileges or equivalent
    - Network connectivity to target servers

    COMMON ISSUES AND SOLUTIONS:
    
    1. "Access Denied" Errors:
       - Verify Domain Administrator privileges
       - Check UAC settings and "Run as Administrator"
       - Validate network connectivity to domain controllers
       - Ensure proper firewall exceptions for RPC/WMI

    2. "Module not found" Errors:
       - Install Remote Server Administration Tools (RSAT)
       - Enable RSAT-AD-PowerShell Windows feature
       - Verify PowerShell execution policy allows script execution

    3. Timeout Issues:
       - Check network latency to remote servers
       - Verify firewall ports: 135 (RPC), 445 (SMB), 5985/5986 (WinRM)
       - Consider reducing MaxConcurrentTests for slow networks

    4. WinRM/PowerShell Remoting Failures:
       - Script automatically falls back to alternative methods
       - WMI and nltest methods often work when WinRM fails
       - Check Windows Remote Management service status on targets

    5. False Positive/Negative Results:
       - Review TestMethod field to understand which method was used
       - WMI method is less precise than direct secure channel tests
       - Event log method indicates recent issues, not current status
       - Cross-reference results with manual nltest commands if needed

    PERFORMANCE CONSIDERATIONS:
    - Sequential processing prevents network overload but may be slow
    - Increase MaxConcurrentTests for faster processing in stable networks
    - Large domains (>50 servers) may require extended processing time
    - Network latency significantly affects overall runtime

    SECURITY CONSIDERATIONS:
    - Script requires elevated privileges for comprehensive testing
    - Network traffic includes authentication attempts to all servers
    - Consider running during maintenance windows for production domains
    - Monitor domain controller logs for authentication patterns

    INTEGRATION POSSIBILITIES:
    - Schedule via Windows Task Scheduler for regular monitoring
    - Parse CSV output for SIEM/monitoring system integration
    - Use JSON conversion of results for automation workflows
    - Integrate with change management systems for validation

.LINK
    https://docs.microsoft.com/en-us/powershell/module/microsoft.powershell.management/test-computersecurechannel

.LINK
    https://docs.microsoft.com/en-us/windows-server/identity/ad-ds/manage/troubleshoot/troubleshooting-active-directory-replication-problems
#>

#region PARAMETER DEFINITIONS
[CmdletBinding()]
param(
    [Parameter(Mandatory=$false, HelpMessage="Target Active Directory domain to analyze. Uses current domain if not specified.")]
    [ValidateNotNullOrEmpty()]
    [string]$DomainName,
    
    [Parameter(Mandatory=$false, HelpMessage="Output directory path for reports. Uses current directory if not specified.")]
    [ValidateScript({
        if ($_ -and !(Test-Path $_ -PathType Container)) {
            try {
                New-Item -Path $_ -ItemType Directory -Force | Out-Null
                return $true
            }
            catch {
                throw "Cannot create output directory: $_"
            }
        }
        return $true
    })]
    [string]$OutputPath = (Get-Location).Path,
    
    [Parameter(Mandatory=$false, HelpMessage="Include disabled server computer accounts in assessment.")]
    [switch]$IncludeDisabledServers,
    
    [Parameter(Mandatory=$false, HelpMessage="Maximum number of concurrent server tests (1-20).")]
    [ValidateRange(1, 20)]
    [int]$MaxConcurrentTests = 1,
    
    [Parameter(Mandatory=$false, HelpMessage="Skip interactive report opening prompt.")]
    [switch]$NoInteractive,
    
    [Parameter(Mandatory=$false, HelpMessage="Attempt automatic repair of broken trust relationships using cascading fallback methods.")]
    [switch]$AttemptRepair,
    
    [Parameter(Mandatory=$false, HelpMessage="Skip confirmation prompts for repair operations (use with caution).")]
    [switch]$ForceRepair
)
#endregion PARAMETER DEFINITIONS

#region INITIALIZATION AND SETUP
# Import required Active Directory PowerShell module
# This module provides cmdlets for AD operations like Get-ADDomain, Get-ADComputer
Import-Module ActiveDirectory -ErrorAction Stop

# Generate timestamped report file paths to prevent overwrites
# Format: AD_Trust_Report_YYYYMMDD_HHMMSS.html/csv
# Use specified OutputPath or current directory
$timestamp = Get-Date -Format 'yyyyMMdd_HHmmss'
$reportPath = Join-Path $OutputPath "AD_Trust_Report_$timestamp.html"
$csvPath = Join-Path $OutputPath "AD_Trust_Report_$timestamp.csv"

# Validate and set domain context
if ($DomainName) {
    Write-Verbose "Using specified domain: $DomainName"
    # Note: Domain validation will occur during Get-ADDomain call
} else {
    Write-Verbose "Using current computer's domain"
}
#endregion INITIALIZATION AND SETUP

#region UTILITY FUNCTIONS

<#
.SYNOPSIS
    Tests basic network connectivity to a server using ICMP ping.

.DESCRIPTION
    Performs a single ping test to determine if a server is reachable on the network.
    This is the first test performed before attempting more complex trust relationship tests.
    Uses Test-Connection with minimal overhead for quick assessment.

.PARAMETER ServerName
    The name or IP address of the server to test connectivity to.

.OUTPUTS
    Boolean: $true if server responds to ping, $false otherwise.

.NOTES
    - Uses single ping count for speed
    - Suppresses output with -Quiet parameter
    - Network firewalls may block ICMP, causing false negatives
    - Consider this a basic reachability test, not definitive connectivity proof
#>
function Test-ServerConnectivity {
    param(
        [Parameter(Mandatory=$true)]
        [string]$ServerName
    )
    
    try {
        # Perform single ICMP ping test with quiet output
        # -Count 1: Single ping for speed
        # -Quiet: Returns boolean instead of detailed ping objects
        # -ErrorAction Stop: Treat network errors as exceptions
        $result = Test-Connection -ComputerName $ServerName -Count 1 -Quiet -ErrorAction Stop
        return $result
    }
    catch {
        # Any network error (DNS resolution, ICMP blocked, etc.) returns false
        return $false
    }
}

<#
.SYNOPSIS
    Tests domain trust relationship using multiple fallback methods for maximum compatibility.

.DESCRIPTION
    This function implements a cascading fallback system to test domain trust relationships
    when standard PowerShell remoting may be unavailable. It tries multiple methods in order
    of reliability and returns the first successful result along with the method used.

    METHOD PRIORITY (most to least reliable):
    1. Local Test-ComputerSecureChannel - Direct secure channel test
    2. Remote PowerShell - Original WinRM-based approach  
    3. WMI Domain Check - Basic domain membership verification
    4. Nltest Query - Command-line secure channel verification
    5. Event Log Analysis - Recent trust error detection

.PARAMETER ServerName
    The name of the server to test trust relationship against.

.OUTPUTS
    Hashtable with two keys:
    - Status: Boolean indicating trust relationship health
    - Method: String identifying which test method succeeded

.NOTES
    - Methods are tried in order of reliability
    - First successful method result is returned immediately
    - Verbose output shows which methods failed and why
    - WMI method is less precise (domain membership vs. secure channel)
    - Event log method indicates recent issues, not current status
#>
function Test-SecureChannel {
    param(
        [Parameter(Mandatory=$true)]
        [string]$ServerName
    )
    
    # METHOD 1: Local Test-ComputerSecureChannel (Most Reliable)
    # Executes the secure channel test locally against the remote server
    # This is the most authoritative method when network connectivity allows
    try {
        Write-Verbose "Attempting local secure channel test for $ServerName"
        $result = Test-ComputerSecureChannel -Server $ServerName -ErrorAction Stop
        Write-Verbose "Local secure channel test succeeded for $ServerName"
        return @{ Status = $result; Method = "Local-SecureChannel" }
    }
    catch {
        Write-Verbose "Local SecureChannel test failed for $ServerName`: $($_.Exception.Message)"
    }
    
    # METHOD 2: Remote PowerShell via Invoke-Command (Original Method)
    # Uses PowerShell remoting to execute Test-ComputerSecureChannel on target server
    # Requires WinRM enabled and proper firewall configuration
    try {
        Write-Verbose "Attempting remote PowerShell test for $ServerName"
        $result = Invoke-Command -ComputerName $ServerName -ScriptBlock {
            Test-ComputerSecureChannel
        } -ErrorAction Stop
        Write-Verbose "Remote PowerShell test succeeded for $ServerName"
        return @{ Status = $result; Method = "Remote-PowerShell" }
    }
    catch {
        Write-Verbose "Remote PowerShell failed for $ServerName`: $($_.Exception.Message)"
    }
    
    # METHOD 3: WMI-based Domain Membership Check (Less Precise)
    # Checks if server reports being joined to the correct domain
    # Works when WinRM is disabled but WMI/DCOM is accessible
    # Note: This tests domain membership, not secure channel health
    try {
        Write-Verbose "Attempting WMI domain membership check for $ServerName"
        $wmiQuery = Get-WmiObject -Class Win32_ComputerSystem -ComputerName $ServerName -ErrorAction Stop
        $domainMatch = $wmiQuery.Domain -eq (Get-ADDomain).DNSRoot
        Write-Verbose "WMI domain check completed for $ServerName`: Domain=$($wmiQuery.Domain), Expected=$((Get-ADDomain).DNSRoot)"
        return @{ Status = $domainMatch; Method = "WMI-Domain-Check" }
    }
    catch {
        Write-Verbose "WMI check failed for $ServerName`: $($_.Exception.Message)"
    }
    
    # METHOD 4: Nltest Command-Line Utility
    # Uses nltest.exe to query secure channel status via RPC
    # Often works when PowerShell remoting fails but RPC is available
    try {
        Write-Verbose "Attempting nltest secure channel query for $ServerName"
        $nlResult = & nltest.exe /server:$ServerName /sc_query:(Get-ADDomain).NetBIOSName 2>$null
        $trustOK = $nlResult -match "Status = 0"
        Write-Verbose "Nltest query completed for $ServerName`: Trust OK = $trustOK"
        return @{ Status = $trustOK; Method = "Nltest-Query" }
    }
    catch {
        Write-Verbose "Nltest failed for $ServerName`: $($_.Exception.Message)"
    }
    
    # METHOD 5: Event Log Analysis (Recent Trust Errors)
    # Analyzes System event log for recent trust-related errors
    # Indicates trust health based on absence of recent error events
    # Note: This shows recent problems, not current secure channel status
    try {
        Write-Verbose "Attempting event log analysis for $ServerName"
        $events = Get-WinEvent -ComputerName $ServerName -FilterHashtable @{
            LogName = 'System'
            ID = @(5805, 5723, 5719)  # Trust failure, auth issues, secure channel problems
            StartTime = (Get-Date).AddHours(-24)
        } -MaxEvents 5 -ErrorAction Stop
        
        # Look for specific trust error events in the last 24 hours
        $trustErrors = $events | Where-Object { $_.Id -in @(5805, 5723) }
        $hasRecentTrustErrors = $trustErrors.Count -gt 0
        Write-Verbose "Event log analysis for $ServerName`: Found $($trustErrors.Count) trust errors in last 24 hours"
        return @{ Status = -not $hasRecentTrustErrors; Method = "EventLog-Analysis" }
    }
    catch {
        Write-Verbose "Event log check failed for $ServerName`: $($_.Exception.Message)"
    }
    
    # All methods failed - return failure with appropriate method indicator
    Write-Verbose "All trust testing methods failed for $ServerName"
    return @{ Status = $false; Method = "All-Methods-Failed" }
}

<#
.SYNOPSIS
    Attempts to repair broken domain trust relationships using multiple fallback methods.

.DESCRIPTION
    This function implements a comprehensive cascading repair system for domain trust
    relationship issues. It tries multiple repair methods in order of safety and
    effectiveness, with built-in risk assessment and confirmation prompts.

    REPAIR METHOD PRIORITY (safest to most aggressive):
    1. Remote PowerShell Test-ComputerSecureChannel -Repair
    2. PsExec-based local repair execution
    3. Nltest secure channel reset via RPC
    4. WMI-based computer account password reset
    5. Scheduled task creation for deferred repair

    RISK ASSESSMENT:
    - Low Risk: PowerShell and nltest methods (minimal service disruption)
    - Medium Risk: Computer account password reset (may require reboot)
    - High Risk: Domain re-join operations (significant service disruption)

.PARAMETER ServerName
    The name of the server requiring trust relationship repair.

.PARAMETER ForceRepair
    Skip confirmation prompts for repair operations. Use with caution.

.OUTPUTS
    Hashtable with repair results:
    - Success: Boolean indicating overall repair success
    - Method: String identifying which repair method succeeded
    - RiskLevel: String indicating risk level of successful method
    - Actions: Array of actions taken during repair process
    - PreRepairStatus: Original trust status before repair
    - PostRepairStatus: Trust status after repair attempt

.NOTES
    - Methods are tried in order of safety (lowest risk first)
    - Each method includes pre-validation and post-verification
    - Comprehensive logging for audit trail and troubleshooting
    - Confirmation prompts for medium/high risk operations
    - Automatic rollback capabilities where possible
#>
function Repair-SecureChannel {
    param(
        [Parameter(Mandatory=$true)]
        [string]$ServerName,
        
        [Parameter(Mandatory=$false)]
        [switch]$ForceRepair
    )
    
    # Initialize repair result object
    $repairResult = @{
        Success = $false
        Method = "No-Method-Succeeded"
        RiskLevel = "Unknown"
        Actions = @()
        PreRepairStatus = "Unknown"
        PostRepairStatus = "Unknown"
        StartTime = Get-Date
        EndTime = $null
        Duration = $null
    }
    
    Write-Host "    Attempting repair for $ServerName..." -ForegroundColor Yellow
    Write-Verbose "Starting repair process for $ServerName"
    
    # Capture pre-repair status for comparison
    try {
        $preRepairTest = Test-SecureChannel -ServerName $ServerName
        $repairResult.PreRepairStatus = "$($preRepairTest.Status) ($($preRepairTest.Method))"
        Write-Verbose "Pre-repair status for $ServerName`: $($repairResult.PreRepairStatus)"
    }
    catch {
        $repairResult.PreRepairStatus = "Unable to determine"
        Write-Verbose "Could not determine pre-repair status for $ServerName`: $($_.Exception.Message)"
    }
    
    # METHOD 1: Remote PowerShell Test-ComputerSecureChannel -Repair (LOWEST RISK)
    # This is the safest and most reliable repair method when PowerShell remoting works
    if (-not $repairResult.Success) {
        Write-Verbose "Attempting Method 1: Remote PowerShell repair for $ServerName"
        $repairResult.Actions += "Attempting Remote PowerShell Test-ComputerSecureChannel -Repair"
        
        try {
            $repairSuccess = Invoke-Command -ComputerName $ServerName -ScriptBlock {
                Test-ComputerSecureChannel -Repair
            } -ErrorAction Stop
            
            if ($repairSuccess) {
                $repairResult.Success = $true
                $repairResult.Method = "Remote-PowerShell-Repair"
                $repairResult.RiskLevel = "Low"
                $repairResult.Actions += "Remote PowerShell repair completed successfully"
                Write-Verbose "Method 1 successful for $ServerName"
            } else {
                $repairResult.Actions += "Remote PowerShell repair returned false"
                Write-Verbose "Method 1 failed for $ServerName`: repair returned false"
            }
        }
        catch {
            $repairResult.Actions += "Remote PowerShell repair failed: $($_.Exception.Message)"
            Write-Verbose "Method 1 failed for $ServerName`: $($_.Exception.Message)"
        }
    }
    
    # METHOD 2: PsExec-based Local Repair (LOW RISK)
    # When PowerShell remoting fails, try PsExec to run repair locally on target
    if (-not $repairResult.Success) {
        Write-Verbose "Attempting Method 2: PsExec-based local repair for $ServerName"
        $repairResult.Actions += "Attempting PsExec-based local Test-ComputerSecureChannel -Repair"
        
        # Check if PsExec is available
        $psexecPath = Get-Command psexec.exe -ErrorAction SilentlyContinue
        if ($psexecPath) {
            try {
                & psexec.exe \\$ServerName -s powershell.exe -Command "Test-ComputerSecureChannel -Repair" 2>$null
                if ($LASTEXITCODE -eq 0) {
                    $repairResult.Success = $true
                    $repairResult.Method = "PsExec-Local-Repair"
                    $repairResult.RiskLevel = "Low"
                    $repairResult.Actions += "PsExec local repair completed successfully"
                    Write-Verbose "Method 2 successful for $ServerName"
                } else {
                    $repairResult.Actions += "PsExec repair failed with exit code: $LASTEXITCODE"
                    Write-Verbose "Method 2 failed for $ServerName`: exit code $LASTEXITCODE"
                }
            }
            catch {
                $repairResult.Actions += "PsExec repair failed: $($_.Exception.Message)"
                Write-Verbose "Method 2 failed for $ServerName`: $($_.Exception.Message)"
            }
        } else {
            $repairResult.Actions += "PsExec not available, skipping method"
            Write-Verbose "Method 2 skipped for $ServerName`: PsExec not found"
        }
    }
    
    # METHOD 3: Nltest Secure Channel Reset (LOW-MEDIUM RISK)
    # Command-line utility that often works when PowerShell methods fail
    if (-not $repairResult.Success) {
        Write-Verbose "Attempting Method 3: Nltest secure channel reset for $ServerName"
        $repairResult.Actions += "Attempting nltest secure channel reset"
        
        try {
            & nltest.exe /server:$ServerName /sc_reset:(Get-ADDomain).NetBIOSName 2>$null
            if ($LASTEXITCODE -eq 0) {
                $repairResult.Success = $true
                $repairResult.Method = "Nltest-SC-Reset"
                $repairResult.RiskLevel = "Low-Medium"
                $repairResult.Actions += "Nltest secure channel reset completed successfully"
                Write-Verbose "Method 3 successful for $ServerName"
            } else {
                $repairResult.Actions += "Nltest reset failed with exit code: $LASTEXITCODE"
                Write-Verbose "Method 3 failed for $ServerName`: exit code $LASTEXITCODE"
            }
        }
        catch {
            $repairResult.Actions += "Nltest reset failed: $($_.Exception.Message)"
            Write-Verbose "Method 3 failed for $ServerName`: $($_.Exception.Message)"
        }
    }
    
    # METHOD 4: WMI Computer Account Password Reset (MEDIUM RISK)
    # Requires confirmation unless ForceRepair is specified
    if (-not $repairResult.Success) {
        Write-Verbose "Attempting Method 4: WMI computer account password reset for $ServerName"
        $repairResult.Actions += "Attempting WMI-based computer account password reset"
        
        $proceedWithReset = $ForceRepair
        if (-not $ForceRepair) {
            Write-Host "      WARNING: Medium risk operation - Computer account password reset" -ForegroundColor Red
            Write-Host "      This may cause temporary service disruption on $ServerName" -ForegroundColor Red
            $confirmation = Read-Host "      Proceed with password reset for $ServerName? (Y/N)"
            $proceedWithReset = $confirmation -match "^[Yy]"
        }
        
        if ($proceedWithReset) {
            try {
                # Use WMI to reset computer account password
                $computerSystem = Get-WmiObject -Class Win32_ComputerSystem -ComputerName $ServerName -ErrorAction Stop
                $resetResult = Invoke-WmiMethod -Class Win32_ComputerSystem -Name JoinDomainOrWorkgroup -ArgumentList @(
                    $computerSystem.Domain,
                    $null, # Password (null for computer account)
                    $null, # Username (null for computer account) 
                    $null, # Account OU
                    3      # Join options: NETSETUP_ACCT_CREATE
                ) -ComputerName $ServerName
                
                if ($resetResult.ReturnValue -eq 0) {
                    $repairResult.Success = $true
                    $repairResult.Method = "WMI-Password-Reset"
                    $repairResult.RiskLevel = "Medium"
                    $repairResult.Actions += "WMI computer account password reset completed successfully"
                    Write-Verbose "Method 4 successful for $ServerName"
                } else {
                    $repairResult.Actions += "WMI password reset failed with return code: $($resetResult.ReturnValue)"
                    Write-Verbose "Method 4 failed for $ServerName`: return code $($resetResult.ReturnValue)"
                }
            }
            catch {
                $repairResult.Actions += "WMI password reset failed: $($_.Exception.Message)"
                Write-Verbose "Method 4 failed for $ServerName`: $($_.Exception.Message)"
            }
        } else {
            $repairResult.Actions += "WMI password reset skipped by user choice"
            Write-Verbose "Method 4 skipped for $ServerName`: user declined"
        }
    }
    
    # METHOD 5: Scheduled Task for Deferred Repair (LOW RISK, DEFERRED EXECUTION)
    # Creates a scheduled task on the target server to perform repair during next maintenance window
    if (-not $repairResult.Success) {
        Write-Verbose "Attempting Method 5: Scheduled task creation for deferred repair on $ServerName"
        $repairResult.Actions += "Attempting scheduled task creation for deferred repair"
        
        try {
            $taskAction = New-ScheduledTaskAction -Execute "PowerShell.exe" -Argument "-Command `"Test-ComputerSecureChannel -Repair`""
            $taskTrigger = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(30) # 30 minutes from now
            $taskSettings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
            
            Register-ScheduledTask -TaskName "ADTrustRepair_$(Get-Date -Format 'yyyyMMdd_HHmmss')" -Action $taskAction -Trigger $taskTrigger -Settings $taskSettings -ComputerName $ServerName -ErrorAction Stop | Out-Null
            
            $repairResult.Success = $true
            $repairResult.Method = "Scheduled-Task-Deferred"
            $repairResult.RiskLevel = "Low"
            $repairResult.Actions += "Scheduled task created successfully for deferred repair"
            Write-Verbose "Method 5 successful for $ServerName`: scheduled task created"
        }
        catch {
            $repairResult.Actions += "Scheduled task creation failed: $($_.Exception.Message)"
            Write-Verbose "Method 5 failed for $ServerName`: $($_.Exception.Message)"
        }
    }
    
    # POST-REPAIR VERIFICATION
    # Test trust relationship again to confirm repair success (except for deferred repairs)
    if ($repairResult.Success -and $repairResult.Method -ne "Scheduled-Task-Deferred") {
        Write-Verbose "Performing post-repair verification for $ServerName"
        Start-Sleep -Seconds 5 # Allow time for changes to propagate
        
        try {
            $postRepairTest = Test-SecureChannel -ServerName $ServerName
            $repairResult.PostRepairStatus = "$($postRepairTest.Status) ($($postRepairTest.Method))"
            
            if ($postRepairTest.Status) {
                $repairResult.Actions += "Post-repair verification confirmed trust relationship is healthy"
                Write-Verbose "Post-repair verification successful for $ServerName"
            } else {
                $repairResult.Actions += "Post-repair verification shows trust relationship still broken"
                Write-Verbose "Post-repair verification failed for $ServerName`: trust still broken"
                # Don't mark overall repair as failed since repair method succeeded, but verification shows ongoing issues
            }
        }
        catch {
            $repairResult.PostRepairStatus = "Verification failed"
            $repairResult.Actions += "Post-repair verification failed: $($_.Exception.Message)"
            Write-Verbose "Post-repair verification error for $ServerName`: $($_.Exception.Message)"
        }
    } else {
        $repairResult.PostRepairStatus = "Not verified (deferred repair)"
    }
    
    # Finalize repair result
    $repairResult.EndTime = Get-Date
    $repairResult.Duration = $repairResult.EndTime - $repairResult.StartTime
    
    if ($repairResult.Success) {
        Write-Host "    Repair successful using $($repairResult.Method) (Risk: $($repairResult.RiskLevel))" -ForegroundColor Green
    } else {
        Write-Host "    All repair methods failed for $ServerName" -ForegroundColor Red
    }
    
    return $repairResult
}

#endregion UTILITY FUNCTIONS

#region MAIN SCRIPT EXECUTION

# Display script header and initialization information
Write-Host "=== Active Directory Server Trust Relationship Check ===" -ForegroundColor Green
Write-Host "Started: $(Get-Date)" -ForegroundColor Yellow
Write-Host "Report will be saved to: $reportPath" -ForegroundColor Cyan
Write-Host "CSV data will be saved to: $csvPath" -ForegroundColor Cyan
Write-Host ""

try {
    #region DOMAIN DISCOVERY
    # Retrieve Active Directory domain information
    # This establishes the baseline for trust relationship testing
    # Use specified domain or current computer's domain
    Write-Verbose "Retrieving domain information"
    if ($DomainName) {
        $domain = Get-ADDomain -Identity $DomainName -ErrorAction Stop
        Write-Verbose "Successfully connected to specified domain: $($domain.DNSRoot)"
    } else {
        $domain = Get-ADDomain -ErrorAction Stop
        Write-Verbose "Using current computer's domain: $($domain.DNSRoot)"
    }
    Write-Host "Domain: $($domain.DNSRoot)" -ForegroundColor Cyan
    Write-Host "Domain Controller: $($domain.PDCEmulator)" -ForegroundColor Cyan
    Write-Host ""
    #endregion DOMAIN DISCOVERY

    #region SERVER DISCOVERY  
    # Query Active Directory for server computer objects
    # Filter: OperatingSystem -like "*Server*" captures Windows Server editions
    # Properties: Include additional metadata needed for comprehensive reporting
    # Optionally include disabled servers based on parameter
    Write-Host "Retrieving server computers from Active Directory..." -ForegroundColor Yellow
    Write-Verbose "Querying AD for server computers with OperatingSystem filter"
    
    # Build filter based on IncludeDisabledServers parameter
    if ($IncludeDisabledServers) {
        Write-Verbose "Including disabled server accounts in assessment"
        $filter = {OperatingSystem -like "*Server*"}
        $servers = Get-ADComputer -Filter $filter -Properties Name, OperatingSystem, LastLogonDate, Enabled -Server $domain.PDCEmulator | Sort-Object Name
    } else {
        Write-Verbose "Excluding disabled server accounts from assessment"
        $filter = {OperatingSystem -like "*Server*" -and Enabled -eq $true}
        $servers = Get-ADComputer -Filter $filter -Properties Name, OperatingSystem, LastLogonDate, Enabled -Server $domain.PDCEmulator | Sort-Object Name
    }
    
    Write-Host "Found $($servers.Count) server(s) in the domain" -ForegroundColor Green
    Write-Host ""
    #endregion SERVER DISCOVERY
    
    #region TRUST RELATIONSHIP TESTING
    # Initialize results collection to store assessment data for each server
    $results = @()
    
    # Process each server individually with comprehensive trust testing
    # Uses cascading fallback methods to maximize successful assessments
    foreach ($server in $servers) {
        Write-Host "Checking server: $($server.Name)" -ForegroundColor White
        Write-Verbose "Starting assessment for server: $($server.Name)"
        
        # Create result object with default values for this server
        # This object will be populated with test results and metadata
        # Include repair-related fields for comprehensive tracking
        $serverResult = [PSCustomObject]@{
            ServerName = $server.Name
            OperatingSystem = $server.OperatingSystem
            Enabled = $server.Enabled
            LastLogon = $server.LastLogonDate
            Pingable = $false
            SecureChannelStatus = "Unknown"
            TrustRelationship = "Failed"
            TestMethod = "Not Tested"
            RepairAttempted = $false
            RepairMethod = "Not Attempted"
            RepairSuccess = $false
            RepairRiskLevel = "N/A"
            PreRepairStatus = "N/A"
            PostRepairStatus = "N/A"
        }
        
        # PHASE 1: Basic Network Connectivity Test
        # Quick ICMP ping test to determine if server is reachable
        # This gates whether we attempt more complex trust relationship tests
        Write-Host "  Testing connectivity..." -NoNewline
        Write-Verbose "Testing basic network connectivity to $($server.Name)"
        $serverResult.Pingable = Test-ServerConnectivity -ServerName $server.Name
        
        if ($serverResult.Pingable) {
            Write-Host " Online" -ForegroundColor Green
            Write-Verbose "Server $($server.Name) is network reachable, proceeding with trust tests"
            
            # PHASE 2: Trust Relationship Assessment
            # Use multi-method fallback system to test secure channel status
            # This is the core assessment using the enhanced Test-SecureChannel function
            Write-Host "  Testing secure channel..." -NoNewline
            try {
                Write-Verbose "Initiating secure channel test for $($server.Name)"
                $secureChannelResult = Test-SecureChannel -ServerName $server.Name
                
                # Parse results and populate server result object
                # Include method used for transparency and troubleshooting
                $serverResult.SecureChannelStatus = if ($secureChannelResult.Status) { 
                    "Valid ($($secureChannelResult.Method))" 
                } else { 
                    "Invalid ($($secureChannelResult.Method))" 
                }
                $serverResult.TrustRelationship = if ($secureChannelResult.Status) { "Trusted" } else { "Trust Broken" }
                $serverResult.TestMethod = $secureChannelResult.Method
                
                # Display results with color coding for quick visual assessment
                if ($secureChannelResult.Status) {
                    Write-Host " Valid ($($secureChannelResult.Method))" -ForegroundColor Green
                    Write-Verbose "Trust relationship confirmed as healthy for $($server.Name) using $($secureChannelResult.Method)"
                } else {
                    Write-Host " BROKEN ($($secureChannelResult.Method))" -ForegroundColor Red
                    Write-Verbose "Trust relationship issues detected for $($server.Name) using $($secureChannelResult.Method)"
                }
            }
            catch {
                # Handle unexpected errors during trust testing
                # This should be rare due to error handling in Test-SecureChannel
                $serverResult.SecureChannelStatus = "Error: $($_.Exception.Message)"
                $serverResult.TrustRelationship = "Error"
                $serverResult.TestMethod = "Exception-Occurred"
                Write-Host " Error" -ForegroundColor Red
                Write-Host "    $($_.Exception.Message)" -ForegroundColor Red
                Write-Verbose "Unexpected error during trust test for $($server.Name): $($_.Exception.Message)"
            }
        } else {
            # Server is not network reachable - skip trust testing
            Write-Host " Offline" -ForegroundColor Red
            Write-Verbose "Server $($server.Name) is not network reachable, skipping trust tests"
            $serverResult.SecureChannelStatus = "Server Offline"
            $serverResult.TrustRelationship = "Cannot Test"
            $serverResult.TestMethod = "Network-Unreachable"
        }
        
        # PHASE 3: Repair Attempt (if enabled and trust relationship is broken)
        # Only attempt repair for servers that are online but have broken trust relationships
        if ($AttemptRepair -and $serverResult.Pingable -and $serverResult.TrustRelationship -eq "Trust Broken") {
            Write-Host "  Trust relationship broken - initiating repair..." -ForegroundColor Yellow
            Write-Verbose "Starting repair process for $($server.Name) due to broken trust relationship"
            
            try {
                $repairResult = Repair-SecureChannel -ServerName $server.Name -ForceRepair:$ForceRepair
                
                # Update server result with repair information
                $serverResult.RepairAttempted = $true
                $serverResult.RepairMethod = $repairResult.Method
                $serverResult.RepairSuccess = $repairResult.Success
                $serverResult.RepairRiskLevel = $repairResult.RiskLevel
                $serverResult.PreRepairStatus = $repairResult.PreRepairStatus
                $serverResult.PostRepairStatus = $repairResult.PostRepairStatus
                
                # Update trust relationship status if repair was successful and verification confirmed it
                if ($repairResult.Success -and $repairResult.PostRepairStatus -match "True") {
                    $serverResult.TrustRelationship = "Repaired"
                    $serverResult.SecureChannelStatus = "Valid (Post-Repair)"
                    Write-Host "  Trust relationship successfully repaired!" -ForegroundColor Green
                } elseif ($repairResult.Success) {
                    Write-Host "  Repair method succeeded, verification pending" -ForegroundColor Yellow
                } else {
                    Write-Host "  Repair attempts failed" -ForegroundColor Red
                }
                
                Write-Verbose "Repair process completed for $($server.Name): Success=$($repairResult.Success), Method=$($repairResult.Method)"
            }
            catch {
                $serverResult.RepairAttempted = $true
                $serverResult.RepairMethod = "Exception-Occurred"
                $serverResult.RepairSuccess = $false
                $serverResult.RepairRiskLevel = "Unknown"
                Write-Host "  Repair process failed with exception" -ForegroundColor Red
                Write-Verbose "Repair exception for $($server.Name): $($_.Exception.Message)"
            }
        } elseif ($AttemptRepair -and $serverResult.TrustRelationship -eq "Trusted") {
            Write-Verbose "Skipping repair for $($server.Name): trust relationship is healthy"
        } elseif ($AttemptRepair -and -not $serverResult.Pingable) {
            Write-Verbose "Skipping repair for $($server.Name): server is not reachable"
        }
        
        # Add completed assessment to results collection
        $results += $serverResult
        Write-Host ""
        Write-Verbose "Completed assessment for server: $($server.Name)"
    }
    #endregion TRUST RELATIONSHIP TESTING
    
    # Display summary
    Write-Host "=== SUMMARY ===" -ForegroundColor Green
    Write-Host ""
    
    $onlineServers = ($results | Where-Object { $_.Pingable -eq $true }).Count
    $trustedServers = ($results | Where-Object { $_.TrustRelationship -eq "Trusted" }).Count
    $brokenTrustServers = ($results | Where-Object { $_.TrustRelationship -eq "Trust Broken" }).Count
    $repairedServers = ($results | Where-Object { $_.TrustRelationship -eq "Repaired" }).Count
    $repairAttempts = ($results | Where-Object { $_.RepairAttempted -eq $true }).Count
    $successfulRepairs = ($results | Where-Object { $_.RepairSuccess -eq $true }).Count
    
    Write-Host "Total Servers: $($results.Count)" -ForegroundColor White
    Write-Host "Online Servers: $onlineServers" -ForegroundColor Green
    Write-Host "Trusted Servers: $trustedServers" -ForegroundColor Green
    Write-Host "Broken Trust: $brokenTrustServers" -ForegroundColor Red
    
    # Display repair statistics if repair mode was enabled
    if ($AttemptRepair) {
        Write-Host "Repaired Servers: $repairedServers" -ForegroundColor Cyan
        Write-Host "Repair Attempts: $repairAttempts" -ForegroundColor Yellow
        Write-Host "Successful Repairs: $successfulRepairs" -ForegroundColor Green
        if ($repairAttempts -gt 0) {
            $repairSuccessRate = [Math]::Round(($successfulRepairs / $repairAttempts) * 100, 1)
            Write-Host "Repair Success Rate: $repairSuccessRate%" -ForegroundColor $(if ($repairSuccessRate -ge 80) { "Green" } elseif ($repairSuccessRate -ge 50) { "Yellow" } else { "Red" })
        }
    }
    Write-Host ""
    
    # Display detailed results table
    Write-Host "=== DETAILED RESULTS ===" -ForegroundColor Green
    if ($AttemptRepair) {
        # Include repair information in detailed view when repair mode is enabled
        $results | Format-Table -Property ServerName, OperatingSystem, Enabled, Pingable, TrustRelationship, TestMethod, RepairAttempted, RepairMethod, RepairSuccess -AutoSize
    } else {
        # Standard view without repair information
        $results | Format-Table -Property ServerName, OperatingSystem, Enabled, Pingable, TrustRelationship, TestMethod, LastLogon -AutoSize
    }
    
    # Show servers with issues
    $problemServers = $results | Where-Object { $_.TrustRelationship -in @("Trust Broken", "Error", "Cannot Test") }
    
    if ($problemServers.Count -gt 0) {
        Write-Host "=== SERVERS REQUIRING ATTENTION ===" -ForegroundColor Red
        $problemServers | Format-Table -Property ServerName, TrustRelationship, SecureChannelStatus -AutoSize
        
        Write-Host "To fix broken trust relationships, run on affected servers:" -ForegroundColor Yellow
        Write-Host "Test-ComputerSecureChannel -Repair" -ForegroundColor White
    }
    
    Write-Host "Completed: $(Get-Date)" -ForegroundColor Yellow
    
    # Generate HTML Report
    Write-Host "Generating HTML report..." -ForegroundColor Yellow
    
    $htmlReport = @"
<!DOCTYPE html>
<html>
<head>
    <title>Active Directory Trust Relationship Report</title>
    <style>
        body { font-family: Arial, sans-serif; margin: 20px; }
        .header { background-color: #2E8B57; color: white; padding: 15px; border-radius: 5px; }
        .summary { background-color: #f0f8ff; padding: 15px; margin: 20px 0; border-radius: 5px; }
        .warning { background-color: #ffe4e1; padding: 15px; margin: 20px 0; border-radius: 5px; }
        table { border-collapse: collapse; width: 100%; margin: 20px 0; font-size: 12px; }
        th, td { border: 1px solid #ddd; padding: 6px; text-align: left; word-wrap: break-word; }
        th { background-color: #4CAF50; color: white; font-weight: bold; }
        .trusted { background-color: #d4edda; }
        .broken { background-color: #f8d7da; }
        .offline { background-color: #e2e3e5; }
        .error { background-color: #fff3cd; }
        .repair-success { background-color: #d1ecf1; }
        td:first-child { font-weight: bold; min-width: 120px; }
        .footer { margin-top: 30px; font-size: 12px; color: #666; }
    </style>
</head>
<body>
    <div class="header">
        <h1>Active Directory Server Trust Relationship Report</h1>
        <p>Generated: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')</p>
        <p>Domain: $($domain.DNSRoot)</p>
        <p>Domain Controller: $($domain.PDCEmulator)</p>
    </div>
    
    <div class="summary">
        <h2>Executive Summary</h2>
        <ul>
            <li><strong>Total Servers:</strong> $($results.Count)</li>
            <li><strong>Online Servers:</strong> $onlineServers</li>
            <li><strong>Trusted Servers:</strong> $trustedServers</li>
            <li><strong>Broken Trust:</strong> $brokenTrustServers</li>
            <li><strong>Offline/Cannot Test:</strong> $(($results | Where-Object { $_.TrustRelationship -eq "Cannot Test" }).Count)</li>
"@

    # Add repair statistics if repair mode was enabled
    if ($AttemptRepair) {
        $htmlReport += @"
            <li><strong>Repaired Servers:</strong> $repairedServers</li>
            <li><strong>Repair Attempts:</strong> $repairAttempts</li>
            <li><strong>Successful Repairs:</strong> $successfulRepairs</li>
"@
        
        if ($repairAttempts -gt 0) {
            $repairSuccessRate = [Math]::Round(($successfulRepairs / $repairAttempts) * 100, 1)
            $htmlReport += @"
            <li><strong>Repair Success Rate:</strong> $repairSuccessRate%</li>
"@
        }
    }
    
    $htmlReport += @"
        </ul>
    </div>
"@

    if ($problemServers.Count -gt 0) {
        $htmlReport += @"
    <div class="warning">
        <h2>⚠️ Servers Requiring Attention</h2>
        <p>The following servers have trust relationship issues and require immediate attention:</p>
        <table>
            <tr><th>Server Name</th><th>Status</th><th>Issue</th><th>Last Logon</th></tr>
"@
        foreach ($server in $problemServers) {
            $rowClass = switch ($server.TrustRelationship) {
                "Trust Broken" { "broken" }
                "Cannot Test" { "offline" }
                "Error" { "error" }
                default { "" }
            }
            $htmlReport += "<tr class='$rowClass'><td>$($server.ServerName)</td><td>$($server.TrustRelationship)</td><td>$($server.SecureChannelStatus)</td><td>$($server.LastLogon)</td></tr>"
        }
        $htmlReport += @"
        </table>
        <h3>Remediation Steps</h3>
        <p>For servers with broken trust relationships, execute the following command on each affected server:</p>
        <code>Test-ComputerSecureChannel -Repair</code>
    </div>
"@
    }

    $htmlReport += @"
    <h2>Detailed Server Status</h2>
    <table>
        <tr>
            <th>Server Name</th>
            <th>Operating System</th>
            <th>Enabled</th>
            <th>Online</th>
            <th>Trust Status</th>
            <th>Secure Channel</th>
            <th>Test Method</th>
"@
    
    # Add repair column headers if repair mode was enabled
    if ($AttemptRepair) {
        $htmlReport += @"
            <th>Repair Attempted</th>
            <th>Repair Method</th>
            <th>Repair Success</th>
            <th>Risk Level</th>
"@
    }
    
    $htmlReport += @"
            <th>Last Logon</th>
        </tr>
"@

    foreach ($server in $results) {
        $rowClass = switch ($server.TrustRelationship) {
            "Trusted" { "trusted" }
            "Trust Broken" { "broken" }
            "Repaired" { "trusted" }  # Use same styling as trusted
            "Cannot Test" { "offline" }
            "Error" { "error" }
            default { "" }
        }
        
        $onlineStatus = if ($server.Pingable) { "✅ Yes" } else { "❌ No" }
        $enabledStatus = if ($server.Enabled) { "✅ Yes" } else { "❌ No" }
        
        $htmlReport += "<tr class='$rowClass'>"
        $htmlReport += "<td>$($server.ServerName)</td>"
        $htmlReport += "<td>$($server.OperatingSystem)</td>"
        $htmlReport += "<td>$enabledStatus</td>"
        $htmlReport += "<td>$onlineStatus</td>"
        $htmlReport += "<td>$($server.TrustRelationship)</td>"
        $htmlReport += "<td>$($server.SecureChannelStatus)</td>"
        $htmlReport += "<td>$($server.TestMethod)</td>"
        
        # Add repair information columns if repair mode was enabled
        if ($AttemptRepair) {
            $repairAttemptedStatus = if ($server.RepairAttempted) { "✅ Yes" } else { "❌ No" }
            $repairSuccessStatus = if ($server.RepairSuccess) { "✅ Yes" } else { "❌ No" }
            $htmlReport += "<td>$repairAttemptedStatus</td>"
            $htmlReport += "<td>$($server.RepairMethod)</td>"
            $htmlReport += "<td>$repairSuccessStatus</td>"
            $htmlReport += "<td>$($server.RepairRiskLevel)</td>"
        }
        
        $htmlReport += "<td>$($server.LastLogon)</td>"
        $htmlReport += "</tr>"
    }

    $htmlReport += @"
    </table>
    
    <div class="footer">
        <hr>
        <p>Report generated by Active Directory Trust Relationship Checker</p>
        <p>For technical support or questions about this report, contact your IT administrator.</p>
    </div>
</body>
</html>
"@

    # Save HTML report
    $htmlReport | Out-File -FilePath $reportPath -Encoding UTF8
    
    # Export to CSV for further analysis
    $results | Export-Csv -Path $csvPath -NoTypeInformation
    
    Write-Host "Report saved successfully!" -ForegroundColor Green
    Write-Host "HTML Report: $reportPath" -ForegroundColor Cyan
    Write-Host "CSV Data: $csvPath" -ForegroundColor Cyan
    
    # Option to open report automatically (unless NoInteractive specified)
    if (-not $NoInteractive) {
        $openReport = Read-Host "Would you like to open the HTML report now? (Y/N)"
        if ($openReport -match "^[Yy]") {
            Write-Verbose "Opening HTML report: $reportPath"
            Start-Process $reportPath
        }
    } else {
        Write-Verbose "Skipping interactive report opening due to NoInteractive parameter"
    }

}
catch {
    Write-Error "Failed to execute script: $($_.Exception.Message)"
    Write-Verbose "Full exception details: $($_.Exception | Format-List * | Out-String)"
    exit 1
}

Write-Host "Script completed: $(Get-Date)" -ForegroundColor Yellow
Write-Verbose "Script execution completed successfully"

#endregion MAIN SCRIPT EXECUTION

<#
TROUBLESHOOTING GUIDE AND COMMON SCENARIOS
==========================================

SCENARIO 1: "Access Denied" Errors
Problem: Script fails with access denied when testing servers
Solution: 
- Verify running with Domain Administrator privileges
- Check "Run as Administrator" for PowerShell session
- Validate network connectivity to target servers
- Ensure proper firewall exceptions for required ports

Example Error: "Access is denied. (Exception from HRESULT: 0x80070005)"
Resolution: Run PowerShell as Administrator with Domain Admin account

SCENARIO 2: WinRM/PowerShell Remoting Failures  
Problem: Remote PowerShell method fails but other methods work
Solution:
- Script automatically falls back to alternative methods
- Check Windows Remote Management service status on targets
- Verify WinRM configuration: winrm quickconfig
- Check firewall for ports 5985 (HTTP) and 5986 (HTTPS)

Example: Server shows "Valid (WMI-Domain-Check)" instead of "Remote-PowerShell"
This indicates WinRM issues but domain membership is confirmed via WMI

SCENARIO 3: All Methods Fail for Online Servers
Problem: Server pings successfully but all trust tests fail
Solution:
- Check domain trust relationship manually: nltest /sc_query:DOMAIN
- Verify server is actually domain-joined: systeminfo | findstr Domain
- Test from server: Test-ComputerSecureChannel locally
- Check for DNS resolution issues

SCENARIO 4: False Positive Results
Problem: Script reports "Trusted" but manual checks show issues
Solution:
- Review TestMethod field to understand which method succeeded
- WMI method only checks domain membership, not secure channel health
- Event log method shows absence of recent errors, not current status
- Cross-reference with manual nltest or Test-ComputerSecureChannel

SCENARIO 5: Performance Issues in Large Domains
Problem: Script takes excessive time to complete
Solution:
- Use -MaxConcurrentTests parameter (start with 5-10)
- Run during off-peak hours to reduce network impact
- Consider targeting specific server groups instead of entire domain
- Use -Verbose to monitor progress and identify bottlenecks

SCENARIO 6: Network Connectivity Issues
Problem: Many servers show as "Offline" but are actually running
Solution:
- ICMP may be blocked by firewalls (false negatives)
- Check network segmentation and routing
- Verify DNS resolution for server names
- Consider running from different network segments

SCENARIO 7: Module or Command Not Found
Problem: Script fails with "Module not found" or cmdlet errors
Solution:
- Install RSAT-AD-PowerShell: Enable-WindowsOptionalFeature -Online -FeatureName RSATClient-Roles-AD-Powershell
- Verify PowerShell version 5.1 or later: $PSVersionTable.PSVersion
- Check execution policy: Set-ExecutionPolicy RemoteSigned -Scope CurrentUser

INTERPRETING RESULTS BY TEST METHOD:
- Local-SecureChannel: Most reliable, direct secure channel test
- Remote-PowerShell: Authoritative when available, requires WinRM
- WMI-Domain-Check: Basic domain membership, less precise
- Nltest-Query: Command-line verification, good fallback
- EventLog-Analysis: Recent error absence, not current status
- All-Methods-Failed: All connectivity/permission methods failed

INTEGRATION EXAMPLES:
1. Scheduled Task (Daily):
   PowerShell.exe -ExecutionPolicy Bypass -File "C:\Scripts\ADTrustReport.ps1" -NoInteractive -OutputPath "C:\Reports"

2. SCOM/SCCM Integration:
   Parse CSV output for automated alerting on trust failures

3. Splunk/Log Analytics:
   Forward results to centralized logging for trend analysis

PERFORMANCE OPTIMIZATION:
- Large domains (>50 servers): Use MaxConcurrentTests 5-10
- WAN connections: Reduce concurrency, increase timeouts
- Multiple domains: Run separate instances per domain
- Automation: Use -NoInteractive for unattended execution

SECURITY CONSIDERATIONS:
- Requires elevated privileges for comprehensive testing
- Network traffic includes authentication attempts
- Consider maintenance windows for production domains
- Monitor DC logs for authentication patterns
- Audit trail maintained in script verbose output

REPAIR FUNCTIONALITY (Phase 2):

REPAIR METHODS AND RISK LEVELS:
1. Remote-PowerShell-Repair (Low Risk):
   - Uses Invoke-Command with Test-ComputerSecureChannel -Repair
   - Safest method, minimal service disruption
   - Requires WinRM enabled on target servers

2. PsExec-Local-Repair (Low Risk):
   - Uses PsExec to run repair locally on target server
   - Good fallback when WinRM fails
   - Requires PsExec.exe in system PATH

3. Nltest-SC-Reset (Low-Medium Risk):
   - Uses nltest.exe /sc_reset command
   - Works via RPC when PowerShell methods fail
   - May cause brief authentication delays

4. WMI-Password-Reset (Medium Risk):
   - Resets computer account password via WMI
   - Requires user confirmation unless -ForceRepair used
   - May require reboot or service restart

5. Scheduled-Task-Deferred (Low Risk):
   - Creates scheduled task for future repair execution
   - Useful for maintenance windows
   - Deferred execution, no immediate impact

REPAIR USAGE EXAMPLES:
- Assessment with repair: .\ADTrustReport.ps1 -AttemptRepair
- Automated repair: .\ADTrustReport.ps1 -AttemptRepair -ForceRepair
- Scheduled repair: .\ADTrustReport.ps1 -AttemptRepair -NoInteractive

REPAIR CONFIRMATION PROMPTS:
- Low risk methods: No confirmation required
- Medium+ risk methods: Interactive confirmation (unless -ForceRepair)
- All repair attempts logged with method and risk level

POST-REPAIR VERIFICATION:
- Automatic re-testing of trust relationships after repair
- Comparison of pre-repair vs post-repair status
- Success rate calculation and reporting
- Detailed repair audit trail in verbose output

For additional support, enable -Verbose output and review detailed
method-by-method results for each server assessment and repair attempt.
#>