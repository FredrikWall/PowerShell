Function New-LDAPOU
{
<#
	.SYNOPSIS
		Creates an Active Directory OU object
	
	.DESCRIPTION
		Creates an Active Directory OU object using LDAP.
        Created with just the basic stuff.
	
    .PARAMETER GroupOU
		The name of the OU
        
    .PARAMETER OUPath
        The distinguishedName of the OU where the new OU should be created in.
        
    .EXAMPLE
        New-LDAPOU -OUName "OU01" -OUPath "OU=Test,OU=LabOU,DC=poweradmin,DC=se"
        
    .EXAMPLE
        New-LDAPOU "OU01" "OU=Test,OU=LabOU,DC=poweradmin,DC=se"
        
	.NOTES
	    Author:  Fredrik Wall
	    Email:   wall.fredrik@gmail.com
	    Blog:    www.poweradmin.se
	    Created: 2012-01-15
	    Updated: 2016-03-13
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
		$OUName,
		[Parameter(Position = 2, Mandatory = $true)]
		$OUPath
	)
	
	try
	{
        $myOU = new-Object DirectoryServices.DirectoryEntry "LDAP://$OUPath"
		$newOU = $myOU.Create("organizationalUnit","ou=$OUName")
		$newOU.SetInfo()
	}
	catch
	{
		Write-Warning "$OUName `n$_"
	}
}