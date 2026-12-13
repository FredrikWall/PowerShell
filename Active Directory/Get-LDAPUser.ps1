Function Get-LDAPUser
{
	<# 
	    .SYNOPSIS
            Get Active Directory user information
            
	    .DESCRIPTION
            Get Active Directory user information using LDAP
             
        .PARAMETER UserName
		The name of the user that you want to get information about
        
	    .EXAMPLE
            Get-LDAPUser -UserName User01
            
	    .EXAMPLE
            "USER01" | Get-LDAPUser
            
	    .EXAMPLE
            "USER01","USER02" | Get-LDAPUser
            
	    .EXAMPLE
            ("USER01" | Get-LDAPUser).Path
            
	    .EXAMPLE
            "USER01" | Get-LDAPUser | gm
            
	    .NOTES
	        Author:  Fredrik Wall
	        Email:   wall.fredrik@gmail.com
	        Blog:    www.poweradmin.se
	        Created: 2012-02-01
	        Updated: 2016-03-07
	        Version: 2.1

	        Changelog:
	        2.1 - Added pipeline support
	        1.0 - Initial version

		.LINK
            https://github.com/FredrikWall/PowerShell/
            
	#>
    
    [CmdletBinding()]
	Param ([Parameter(Position = 1, Mandatory = $true, ValueFromPipeline = $true)]
		$UserName)
	Process
	{
		foreach ($myUser in $UserName)
		{
			
			$myActiveDomain = new-object DirectoryServices.DirectoryEntry
			$myDomain = $myActiveDomain.distinguishedName
			$mySearcher = [System.DirectoryServices.DirectorySearcher]"[ADSI]LDAP://$myDomain"
			$mySearcher.filter = "(&(objectClass=user)(sAMAccountName=$UserName))"
			
			try
			{
				$mySearcher = $mySearcher.findone().getDirectoryEntry()
				$myDistName = $mySearcher.distinguishedName
				[ADSI]"LDAP://$myDistName"
			}
			catch
			{
				Write-Warning "$_"
			}
		}
	}
}
