Function New-LDAPComputer
{
<#
	.SYNOPSIS
		Creates an Active Directory computer object
	
	.DESCRIPTION
		Creates an Active Directory computer object using LDAP.
        The computer will be disabled. Created with just the basic stuff.
	
    .PARAMETER ComputerName
		The name of the computer
        
    .PARAMETER SAMAccountName
		The SAMAccount name
        
    .PARAMETER OUPath
        The distinguishedName of the OU where the computer should be created in.
        
    .EXAMPLE
        New-LDAPComputer -ComputerName "PC001" -SAMAccountName "PC001" -OUPath "OU=Test,OU=Computers,OU=LabOU,DC=poweradmin,DC=se"
        
    .EXAMPLE
        New-LDAPComputer "PC001" "PC001" "OU=Test,OU=Computers,OU=LabOU,DC=poweradmin,DC=se"
        
	.NOTES
	    Author:  Fredrik Wall
	    Email:   wall.fredrik@gmail.com
	    Blog:    www.poweradmin.se
	    Created: 2012-01-15
	    Updated: 2016-03-09
	    Version: 2.1

	    Changelog:
	    2.1 - Added error handling
	    1.0 - Initial version

	.LINK
		https://github.com/FredrikWall/PowerShell/

#>
	
	[CmdletBinding()]
	Param (
		[Parameter(Position = 1, Mandatory = $true)]
		$ComputerName,
		[Parameter(Position = 2, Mandatory = $true)]
		$SAMAccountName,
		[Parameter(Position = 3, Mandatory = $true)]
		$OUPath
	)
	
	try
	{
		$myOU = new-Object DirectoryServices.DirectoryEntry "LDAP://$OUPath"
		$newComputer = $myOU.psbase.children.add("cn=" + $ComputerName, "computer")
		$newComputer.psbase.commitchanges()
		
		$newComputer.samaccountname = $SAMAccountName
		$newComputer.psbase.commitchanges()
	}
	catch
	{
		Write-Warning "$ComputerName `n$_"
	}
}
