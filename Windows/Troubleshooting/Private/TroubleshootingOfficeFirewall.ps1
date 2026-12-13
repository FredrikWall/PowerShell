function Get-TroubleshootingOffice {
    $values = $null
    $errorMessage = $null
    try {
        $values = Get-TroubleshootingRegistryValues -Path 'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Office\ClickToRun\Configuration' -Names @(
            'ProductReleaseIds', 'VersionToReport', 'ClientVersionToReport', 'Platform', 'UpdateChannel', 'CDNBaseUrl'
        )
    }
    catch {
        $errorMessage = $_.Exception.Message
    }

    $channels = @{
        '492350f6-3a01-4f97-b9c0-c7c6ddf67d60' = 'Current Channel'
        '64256afe-f5d9-4f86-8936-8840a6a4f5be' = 'Current Channel (Preview)'
        '55336b82-a18d-4dd6-b5f6-9e5095c314a6' = 'Monthly Enterprise Channel'
        '7ffbc6bf-bc32-4f92-8982-f9dd17fd3114' = 'Semi-Annual Enterprise Channel'
        'b8f9b850-328d-4355-9145-c59439a0c4cf' = 'Semi-Annual Enterprise Channel (Preview)'
        '5440fd1f-7ecb-4221-8110-145efaa6372f' = 'Beta Channel'
    }
    $channel = $null
    if ($values.UpdateChannel -match '^https?://officecdn\.microsoft\.com/pr/([0-9a-f-]{36})/?$') {
        $channel = $channels[$Matches[1].ToLowerInvariant()]
    }
    [PSCustomObject]@{
        LookupStatus = if ($errorMessage) { 'Unavailable' } elseif ($values.ProductReleaseIds) { 'Detected' } else { 'NotDetected' }
        Products = $values.ProductReleaseIds
        Version = if ($values.VersionToReport) { $values.VersionToReport } else { $values.ClientVersionToReport }
        Platform = $values.Platform
        UpdateChannel = $channel
        UpdateChannelRaw = $values.UpdateChannel
        CDNBaseUrl = $values.CDNBaseUrl
        Error = $errorMessage
    }
}

function Get-TroubleshootingFirewall {
    $stores = @(foreach ($name in @('ActiveStore', 'PersistentStore', 'RSOP')) {
        $profiles = @()
        $errorMessage = $null
        try {
            $profiles = @(Get-NetFirewallProfile -PolicyStore $name -ErrorAction Stop | ForEach-Object {
                [PSCustomObject]@{
                    Name = $_.Name
                    Enabled = [string]$_.Enabled
                    DefaultInboundAction = [string]$_.DefaultInboundAction
                    DefaultOutboundAction = [string]$_.DefaultOutboundAction
                    AllowInboundRules = [string]$_.AllowInboundRules
                    AllowLocalFirewallRules = [string]$_.AllowLocalFirewallRules
                    AllowLocalIPsecRules = [string]$_.AllowLocalIPsecRules
                    AllowUserApps = [string]$_.AllowUserApps
                    AllowUserPorts = [string]$_.AllowUserPorts
                    NotifyOnListen = [string]$_.NotifyOnListen
                    EnableStealthModeForIPsec = [string]$_.EnableStealthModeForIPsec
                    LogFileName = $_.LogFileName
                    LogMaxSizeKilobytes = $_.LogMaxSizeKilobytes
                    LogAllowed = [string]$_.LogAllowed
                    LogBlocked = [string]$_.LogBlocked
                    LogIgnored = [string]$_.LogIgnored
                }
            })
        }
        catch { $errorMessage = $_.Exception.Message }
        [PSCustomObject]@{
            Store = $name
            Status = if ($errorMessage) { 'Unavailable' } elseif ($profiles.Count -eq 0) { 'NoData' } else { 'Available' }
            Error = $errorMessage
            Profiles = $profiles
        }
    })
    $rules = @()
    $ruleError = $null
    try {
        $rules = @(Get-NetFirewallRule -PolicyStore ActiveStore -TracePolicyStore -ErrorAction Stop | ForEach-Object {
            [PSCustomObject]@{
                Name = $_.Name
                DisplayName = $_.DisplayName
                Description = $_.Description
                DisplayGroup = $_.DisplayGroup
                Enabled = [string]$_.Enabled
                Profile = [string]$_.Profile
                Direction = [string]$_.Direction
                Action = [string]$_.Action
                Status = $_.Status
                PolicyStoreSource = $_.PolicyStoreSource
                PolicyStoreSourceType = [string]$_.PolicyStoreSourceType
            }
        })
    }
    catch { $ruleError = $_.Exception.Message }
    [PSCustomObject]@{
        SchemaVersion = 1
        ComputerName = $env:COMPUTERNAME
        CollectedAtUtc = [DateTime]::UtcNow.ToString('o')
        Stores = $stores
        RuleLookupStatus = if ($ruleError) { 'Unavailable' } else { 'Available' }
        Rules = $rules
        Errors = @(@($stores | Where-Object Error | ForEach-Object { "$($_.Store): $($_.Error)" }) + $(if ($ruleError) { "Rules: $ruleError" }))
    }
}
