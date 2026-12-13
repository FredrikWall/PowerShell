function Get-ComputerModel {
    <#
    .SYNOPSIS
        Gets computer model name
    .DESCRIPTION
        Gets computer model name
    .EXAMPLE
        C:\PS> Get-ComputerModel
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
    if ((Get-CimInstance -ClassName Win32_ComputerSystem).Manufacturer -eq "LENOVO") {
        $ComputerModel = (Get-CimInstance -ClassName Win32_ComputerSystemProduct).Version
    }
    else {
        $ComputerModel = (Get-CimInstance -ClassName Win32_ComputerSystem).Model
    }
    Return $ComputerModel
}