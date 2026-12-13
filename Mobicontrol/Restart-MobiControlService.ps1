<#
	.SYNOPSIS
		This script will restart the MobiControl Deployment Service

	.DESCRIPTION
		This script will restart the MobiControl Deployment Service
	
	.LINK
	    https://github.com/FredrikWall/PowerShell/

	.NOTES
	    Author:  Fredrik Wall
	    Email:   wall.fredrik@gmail.com
	    Blog:    www.poweradmin.se
	    Created: 2018-10-13
	    Updated: Not recorded
	    Version: 1.0

	    Changelog:
	    No previous changes recorded.

#>	

# Restart MobiControl Deployment Service
Get-Service MCDPSRV | Restart-Service
