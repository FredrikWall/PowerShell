#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Collect troubleshooting information into a ZIP archive.
.DESCRIPTION
    Inventories machine-wide and per-user applications from uninstall registry
    keys, including profiles that are not currently loaded, and collects user
    profile, Wi-Fi, Windows Update, computer, Office, device driver and firewall
    information, plus computer and user Group Policy results. Returns the archive.
.PARAMETER OutputDirectory
    Existing directory in which to create the ZIP archive. Defaults to the
    current directory.
.PARAMETER PolicyUser
    User whose Group Policy results should be collected, such as DOMAIN\User.
    Defaults to the account running this script.
.EXAMPLE
    .\Start-Troubleshooting.ps1 -OutputDirectory C:\Reports
.EXAMPLE
    .\Start-Troubleshooting.ps1 -OutputDirectory C:\Reports -PolicyUser 'CONTOSO\User'
#>
[CmdletBinding()]
param (
    [string]$OutputDirectory = (Get-Location).Path,
    [ValidateNotNullOrEmpty()][string]$PolicyUser
)

if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) {
    throw 'This script requires Windows.'
}
if ([Environment]::Is64BitOperatingSystem -and -not [Environment]::Is64BitProcess) {
    throw 'Run this script in 64-bit PowerShell to access both registry views.'
}

. "$PSScriptRoot\Private\TroubleshootingFunctions.ps1"
New-TroubleshootingArchive -OutputDirectory $OutputDirectory -PolicyUser $PolicyUser
