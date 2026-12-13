function Invoke-TroubleshootingGpResult {
    param (
        [Parameter(Mandatory)][ValidateSet('Computer', 'User')][string]$Scope,
        [Parameter(Mandatory)][string]$Path,
        [string]$PolicyUser
    )

    $arguments = @('/scope', $Scope)
    if ($Scope -eq 'User') {
        $arguments += @('/user', $PolicyUser)
    }
    $arguments += @('/h', $Path)

    $gpresult = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') {
        "$env:SystemRoot\SysWOW64\gpresult.exe"
    }
    else {
        "$env:SystemRoot\System32\gpresult.exe"
    }
    $ErrorActionPreference = 'Continue'
    $output = @(& $gpresult @arguments 2>&1)
    [PSCustomObject]@{ ExitCode = $LASTEXITCODE; Output = ($output -join "`n") }
}

function Get-TroubleshootingGroupPolicy {
    param (
        [Parameter(Mandatory)][string]$Directory,
        [string]$PolicyUser
    )

    if (-not $PolicyUser) {
        $PolicyUser = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
    }

    $results = @{}
    foreach ($scope in @('Computer', 'User')) {
        $fileName = "GroupPolicy${scope}.html"
        $path = Join-Path $Directory $fileName
        $errorMessage = $null
        try {
            $execution = Invoke-TroubleshootingGpResult -Scope $scope -Path $path -PolicyUser $PolicyUser
            if ($execution.ExitCode -ne 0) {
                throw "gpresult exited with code $($execution.ExitCode): $($execution.Output)"
            }
            if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
                throw 'gpresult did not create its report.'
            }
        }
        catch {
            $errorMessage = $_.Exception.Message
        }

        $results[$scope] = [PSCustomObject]@{
            Status = if ($errorMessage) { 'Unavailable' } else { 'Available' }
            Report = if ($errorMessage) { $null } else { $fileName }
            Error = $errorMessage
        }
    }

    [PSCustomObject]@{
        SchemaVersion = 1
        ComputerName = $env:COMPUTERNAME
        CollectedAtUtc = [DateTime]::UtcNow.ToString('o')
        PolicyUser = $PolicyUser
        Computer = $results.Computer
        User = $results.User
    }
}
