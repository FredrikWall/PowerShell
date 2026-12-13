<#
.SYNOPSIS
    Demonstrates extracting a personal identity number from a string.

.NOTES
    Author:  Fredrik Wall
    Email:   wall.fredrik@gmail.com
    Blog:    www.poweradmin.se
    Created: Not recorded
    Updated: Not recorded
    Version: Not recorded

    Changelog:
    No previous changes recorded.

.LINK
    https://github.com/FredrikWall/PowerShell/
#>

$PNum = "Fredrik 666666-6666 Nisse" | Select-String "((\d)(\d)(\d)(\d)(\d)(\d)-(\d)(\d)(\d)(\d))" | ForEach-Object { $_.Matches[0].Groups[0].Value }

if (!($Pnum)) {
    "Inte personnummer"
} else {
    "Personnummer"
}
