function Get-ComputerManufacturer {
    <#
        .SYNOPSIS
            Gets computer manufacturer name
        .DESCRIPTION
            Gets computer manufacturer name
        .EXAMPLE
            C:\PS> Get-ComputerManufacturer
        .LINK
            https://github.com/FredrikWall/PowerShell/

        .NOTES
            Author:  Fredrik Wall
            Email:   wall.fredrik@gmail.com
            Blog:    www.poweradmin.se
            Created: 12/27/2021
            Updated: Not recorded
            Version: 1.0

            Changelog:
            No previous changes recorded.

    #>
    $ComputerManufacturer = (Get-CimInstance -ClassName Win32_ComputerSystem).Manufacturer
    Return $ComputerManufacturer
}