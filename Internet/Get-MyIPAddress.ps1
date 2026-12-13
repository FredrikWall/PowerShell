function Get-MyIPAddress {
<#
    .SYNOPSIS
        Get you Internet IP Address

    .DESCRIPTION
        Get you Internet IP Address from IPify API.
        
    .EXAMPLE
        Get-MyIPAddress
        
    .LINK
        https://github.com/FredrikWall/PowerShell/

    .NOTES
        Author:  Fredrik Wall
        Email:   wall.fredrik@gmail.com
        Blog:    www.poweradmin.se
        Created: 2020-02-21
        Updated: 2025-12-27
        Version: 1.1

        Changelog:
        1.1 - Updated API endpoint to support IPv6 addresses.
        1.0 - Initial version

#>

    $MyIPAddress = Invoke-RestMethod "https://api64.ipify.org?format=json" | Select-Object -ExpandProperty ip

    Return $MyIPAddress
}