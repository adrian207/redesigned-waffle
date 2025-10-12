# Import required module
Import-Module ActiveDirectory

$localCredential = Get-Credential

@(Get-AdComputer -Filter *).ForEach({
    $output = @{ ComputerName = $_.Name }
    
    if (-not (Test-Connection -ComputerName $_.Name -Quiet -Count 1)) { 
        $output.Status = 'Offline'
    } else {
        try {
            $trustStatus = Invoke-Command -ComputerName $_.Name -ScriptBlock { 
                Test-ComputerSecureChannel 
            } -Credential $localCredential -ErrorAction Stop
            $output.Status = $trustStatus
        }
        catch {
            $output.Status = "Error: $($_.Exception.Message)"
        }
    }
    
    [pscustomobject]$output
})