function Get-UninstallString {
    <#
    .SYNOPSIS
        Get uninstall string(s) from the local computer
    
    .DESCRIPTION
        Retrieves uninstall information from the Windows registry for installed applications.
        Searches both machine-wide 64-bit and 32-bit registry locations and the current
        user's uninstall registry location. Results are sorted by display name.
        UninstallString is typically not a silent uninstall command.
        On 64-bit Windows, run this function in 64-bit PowerShell to access both views.
    
    .PARAMETER ApplicationName
        A regular expression to match against the application name.
        If not specified, returns uninstall strings for all installed applications.
    
    .EXAMPLE
        Get-UninstallString
        Displays all uninstall strings for applications on the local computer
    
    .EXAMPLE
        Get-UninstallString -ApplicationName Chrome
        Displays the uninstall string for Chrome if installed on the local computer
    
    .EXAMPLE
        Get-UninstallString -ApplicationName "^Microsoft"
        Displays uninstall strings for applications whose names start with Microsoft

    .EXAMPLE
        Get-UninstallString | Where-Object -Property RegistrySource -eq "Current User"
        Displays uninstall strings for applications installed for Current User
    
    .INPUTS
        None. You cannot pipe objects to Get-UninstallString.
    
    .OUTPUTS
        PSCustomObject with DisplayName, RegistrySource, UninstallString, DisplayVersion,
        Publisher, and QuietUninstallString properties. RegistrySource describes the
        registry location, not necessarily the application's architecture.
    
    .NOTES
        Author:  Fredrik Wall
        Email:   wall.fredrik@gmail.com
        Blog:    www.poweradmin.se
        Created: 2015-08-01
        Updated: 2026-12-13
        Version: 1.3

        Changelog:
        1.3 (2026-12-13) - Report the registry source for each entry
        1.2 (2026-12-13) - Combined sorting, current-user installations, and additional information
        1.1 (2025-12-31) - Updated comment-based help to modern format
        1.0 (2015-08-01) - Initial version

    .LINK
		https://github.com/FredrikWall/PowerShell/
    #>
    [Cmdletbinding()]
    param (
        [Parameter(Mandatory = $false)]
        $ApplicationName
    )

    if ([Environment]::Is64BitOperatingSystem -and -not [Environment]::Is64BitProcess) {
        throw 'Run Get-UninstallString in 64-bit PowerShell to access both registry views.'
    }

    $locations = @(
        @{
            Path = 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall'
            Source = if ([Environment]::Is64BitOperatingSystem) { 'Computer (64-bit)' } else { 'Computer (32-bit)' }
        }
        if ([Environment]::Is64BitOperatingSystem) {
            @{
                Path = 'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall'
                Source = 'Computer (32-bit)'
            }
        }
        @{
            Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall'
            Source = 'Current user'
        }
    )

    $results = foreach ($location in $locations) {
        Get-ChildItem -Path $location.Path |
            Get-ItemProperty |
            Where-Object {
                $null -ne $_.DisplayName -and
                (-not $ApplicationName -or $_.DisplayName -match $ApplicationName)
            } |
            Select-Object DisplayName, @{ Name = 'RegistrySource'; Expression = { $location.Source } },
                UninstallString, DisplayVersion, Publisher, QuietUninstallString
    }

    $results | Sort-Object -Property DisplayName
}