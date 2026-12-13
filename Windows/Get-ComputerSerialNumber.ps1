function Get-ComputerSerialNumber {
    <#
        .SYNOPSIS
            Gets computer serial number
        .DESCRIPTION
            Gets computer serial number
        .EXAMPLE
            C:\PS> Get-ComputerSerialNumber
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
    $ComputerSerialNumber = (Get-CimInstance -ClassName Win32_Bios).SerialNumber
    Return $ComputerSerialNumber
}