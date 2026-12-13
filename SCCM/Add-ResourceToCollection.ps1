function Add-ResourceToCollection {
    <#
    .SYNOPSIS
        Adds a device to a Configuration Manager device collection.

    .DESCRIPTION
        Looks up a device and a device collection by name using the Configuration
        Manager SMS Provider, adds a direct membership rule, and requests a
        collection refresh. Collection evaluation is asynchronous, so the device
        may not appear in the collection immediately.

        Requires Windows PowerShell 5.1, access to the SMS Provider on SiteServer,
        and permission to read the device and modify the collection. Names must
        identify exactly one device and one collection.

    .PARAMETER SiteCode
        Configuration Manager site code.

    .PARAMETER SiteServer
        Server hosting the SMS Provider for the specified site.

    .PARAMETER CollectionName
        Exact name of the device collection.

    .PARAMETER ResourceName
        Exact name of the device resource.

    .EXAMPLE
        Add-ResourceToCollection -SiteCode 'ABC' -SiteServer 'cmserver.contoso.com' -CollectionName 'Test Devices' -ResourceName 'PC001'
        Adds PC001 to the Test Devices collection.

    .EXAMPLE
        Add-ResourceToCollection -SiteCode 'ABC' -SiteServer 'cmserver.contoso.com' -CollectionName 'Test Devices' -ResourceName 'PC001' -WhatIf
        Checks the device and collection and previews the change without adding a rule.

    .INPUTS
        None. You cannot pipe objects to Add-ResourceToCollection.

    .OUTPUTS
        PSCustomObject with SiteCode, SiteServer, CollectionName, CollectionID,
        ResourceName, and ResourceID after the rule and refresh request succeed.

    .NOTES
        Author:  Fredrik Wall
        Email:   wall.fredrik@gmail.com
        Blog:    www.poweradmin.se
        Created: 2014-03-25
        Updated: 2026-12-13
        Version: 1.1

        Changelog:
        2026-12-13 - Added help, validation, WhatIf, and direct rule handling.
        Earlier changes were not recorded.

    .LINK
        https://github.com/FredrikWall/PowerShell/
    #>
    [CmdletBinding(SupportsShouldProcess = $true)]
    param (
        [Parameter(Mandatory = $true, HelpMessage = 'Enter the site code')]
        [ValidateNotNullOrEmpty()]
        [ValidatePattern('\S')]
        [string]$SiteCode,

        [Parameter(Mandatory = $true, HelpMessage = 'Enter the SMS Provider server name')]
        [ValidateNotNullOrEmpty()]
        [ValidatePattern('\S')]
        [string]$SiteServer,

        [Parameter(Mandatory = $true, HelpMessage = 'Enter the collection name')]
        [ValidateNotNullOrEmpty()]
        [ValidatePattern('\S')]
        [string]$CollectionName,

        [Parameter(Mandatory = $true, HelpMessage = 'Enter the device name')]
        [ValidateNotNullOrEmpty()]
        [ValidatePattern('\S')]
        [string]$ResourceName
    )

    if ($PSVersionTable.PSEdition -ne 'Desktop' -or $PSVersionTable.PSVersion -lt [version]'5.1') {
        throw 'Add-ResourceToCollection requires Windows PowerShell 5.1.'
    }

    $namespace = "Root\SMS\Site_$SiteCode"
    $resourceFilter = $ResourceName.Replace('\', '\\').Replace("'", "\'")
    $collectionFilter = $CollectionName.Replace('\', '\\').Replace("'", "\'")

    $resources = @(Get-WmiObject -Namespace $namespace -Class SMS_R_System -ComputerName $SiteServer -Filter "Name = '$resourceFilter'" -ErrorAction Stop)
    if ($resources.Count -ne 1) {
        throw "Expected one device named '$ResourceName'; found $($resources.Count)."
    }

    $collections = @(Get-WmiObject -Namespace $namespace -Class SMS_Collection -ComputerName $SiteServer -Filter "Name = '$collectionFilter'" -ErrorAction Stop)
    if ($collections.Count -ne 1) {
        throw "Expected one collection named '$CollectionName'; found $($collections.Count)."
    }

    $resource = $resources[0]
    $collection = $collections[0]
    if ($collection.CollectionType -ne 2) {
        throw "Collection '$CollectionName' is not a device collection."
    }

    if ($PSCmdlet.ShouldProcess("$ResourceName in $CollectionName", 'Add direct membership rule and request refresh')) {
        $ruleClass = Get-WmiObject -Namespace $namespace -Class SMS_CollectionRuleDirect -ComputerName $SiteServer -List -ErrorAction Stop
        $rule = $ruleClass.CreateInstance()
        $rule.ResourceClassName = 'SMS_R_System'
        $rule.ResourceID = $resource.ResourceID
        $rule.RuleName = $resource.Name

        $addResult = $collection.AddMembershipRule($rule.PSObject.BaseObject)
        if ($addResult.ReturnValue -ne 0) {
            throw "Failed to add a membership rule to '$CollectionName'. Provider return value: $($addResult.ReturnValue)."
        }

        try {
            $refreshResult = $collection.RequestRefresh()
        }
        catch {
            throw "The rule was added to '$CollectionName', but requesting a refresh failed: $($_.Exception.Message)"
        }
        if ($refreshResult.ReturnValue -ne 0) {
            throw "The rule was added to '$CollectionName', but requesting a refresh failed. Provider return value: $($refreshResult.ReturnValue)."
        }

        [PSCustomObject]@{
            SiteCode       = $SiteCode
            SiteServer     = $SiteServer
            CollectionName = $collection.Name
            CollectionID   = $collection.CollectionID
            ResourceName   = $resource.Name
            ResourceID     = $resource.ResourceID
        }
    }
}
