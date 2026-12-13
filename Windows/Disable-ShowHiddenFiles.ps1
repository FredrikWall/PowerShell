function Disable-ShowHiddenFiles {
<#
    .SYNOPSIS
        Disabels Show Hidden Files, Folders and Drives in Windows
    .DESCRIPTION
        Disabels Show Hidden Files, Folders and Drives in Windows on the current user
    .EXAMPLE
        C:\PS> Disable-ShowHiddenFiles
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
    Set-ItemProperty -Path HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced -Name Hidden -Value "2"
}