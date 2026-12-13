function Get-TroubleshootingWlanInterfaces {
    if (-not ('Troubleshooting.WifiReader' -as [type])) {
        $typePath = Join-Path $PSScriptRoot 'TroubleshootingWifi.cs'
        if ($PSVersionTable.PSEdition -eq 'Desktop') {
            Add-Type -Path $typePath -ReferencedAssemblies 'System.Xml.dll' -ErrorAction Stop
        }
        else {
            Add-Type -Path $typePath -ErrorAction Stop
        }
    }
    [Troubleshooting.WifiReader]::Read()
}

function Get-TroubleshootingWifiIpConfiguration {
    param ([Parameter(Mandatory)][string]$InterfaceId)

    $adapters = @(Get-NetAdapter -IncludeHidden -ErrorAction Stop |
        Where-Object { [guid]$_.InterfaceGuid -eq [guid]$InterfaceId })
    if ($adapters.Count -ne 1) {
        throw "Expected one network adapter for $InterfaceId, found $($adapters.Count)."
    }
    $adapter = $adapters[0]
    $ipAdapters = @([System.Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces() |
        Where-Object { [guid]$_.Id -eq [guid]$InterfaceId })
    if ($ipAdapters.Count -gt 1) {
        throw "Multiple IP interfaces found for $InterfaceId."
    }
    if ($ipAdapters.Count -eq 0) {
        return [PSCustomObject]@{
            Name = $adapter.Name
            IpStatus = 'Unavailable'
            IpAddresses = @()
            Gateways = @()
            DnsServers = @()
        }
    }
    $ip = $ipAdapters[0].GetIPProperties()
    [PSCustomObject]@{
        Name       = $adapter.Name
        IpStatus    = 'Available'
        IpAddresses = @($ip.UnicastAddresses | ForEach-Object { $_.Address.ToString() })
        Gateways    = @($ip.GatewayAddresses | ForEach-Object { $_.Address.ToString() })
        DnsServers  = @($ip.DnsAddresses | ForEach-Object { $_.ToString() })
    }
}

function Get-TroubleshootingWifi {
    $errors = [System.Collections.Generic.List[string]]::new()
    $interfaces = @()
    try {
        $interfaces = @(Get-TroubleshootingWlanInterfaces)
    }
    catch {
        $errors.Add("WLAN: $($_.Exception.Message)")
    }

    $adapters = @()
    foreach ($interface in $interfaces) {
        $ipAddresses = @()
        $gateways = @()
        $dnsServers = @()
        $interfaceError = $interface.Error
        $networkConfiguration = $null
        try {
            $networkConfiguration = Get-TroubleshootingWifiIpConfiguration -InterfaceId $interface.Id
            $ipAddresses = $networkConfiguration.IpAddresses
            $gateways = $networkConfiguration.Gateways
            $dnsServers = $networkConfiguration.DnsServers
        }
        catch {
            $interfaceError = (@($interfaceError, "Network configuration: $($_.Exception.Message)") | Where-Object { $_ }) -join '; '
        }

        $adapters += [PSCustomObject]@{
            InterfaceId      = $interface.Id
            InterfaceName    = if ($networkConfiguration) { $networkConfiguration.Name } else { $null }
            Description      = $interface.Description
            State            = $interface.State
            ConnectedProfile = $interface.ConnectedProfile
            ConnectedSsid    = $interface.ConnectedSsid
            Bssid            = $interface.Bssid
            SignalPercent    = $interface.SignalPercent
            ReceiveRateKbps  = $interface.ReceiveRateKbps
            TransmitRateKbps = $interface.TransmitRateKbps
            IpAddresses      = @($ipAddresses)
            IpStatus         = if ($networkConfiguration) { $networkConfiguration.IpStatus } else { 'Error' }
            Gateways         = @($gateways)
            DnsServers       = @($dnsServers)
            Profiles         = @($interface.Profiles)
            Error            = $interfaceError
        }
    }

    [PSCustomObject]@{
        SchemaVersion  = 1
        ComputerName   = $env:COMPUTERNAME
        CollectedAtUtc = [DateTime]::UtcNow.ToString('o')
        Errors         = @($errors.ToArray())
        Interfaces     = @($adapters)
    }
}

function Get-TroubleshootingRegistryValues {
    param ([string]$Path, [string[]]$Names)

    try {
        $item = Get-ItemProperty -LiteralPath $Path -ErrorAction Stop
    }
    catch [System.Management.Automation.ItemNotFoundException] {
        return [PSCustomObject]@{}
    }
    $values = [ordered]@{}
    foreach ($name in $Names) {
        $property = $item.PSObject.Properties[$name]
        if ($null -ne $property) {
            $values[$name] = $property.Value
        }
    }
    return [PSCustomObject]$values
}

function Get-TroubleshootingWindowsUpdates {
    $errors = [System.Collections.Generic.List[string]]::new()
    $history = @()
    $autoUpdateSettings = $null
    $autoUpdate = $null
    $automaticResults = $null
    $services = @()
    $policies = $null
    $resultDates = [ordered]@{}
    $reboot = [ordered]@{}
    $versionInfo = $null
    $productName = $null

    try {
        $session = New-Object -ComObject Microsoft.Update.Session -ErrorAction Stop
        $searcher = $session.CreateUpdateSearcher()
        $count = [Math]::Min(50, $searcher.GetTotalHistoryCount())
        if ($count -gt 0) {
            $history = @(foreach ($entry in $searcher.QueryHistory(0, $count)) {
                [PSCustomObject]@{
                    Title       = $entry.Title
                    Date        = $entry.Date.ToString('o')
                    Operation   = switch ([int]$entry.Operation) { 1 { 'Installation' } 2 { 'Uninstallation' } default { "Unknown ($($entry.Operation))" } }
                    Result      = switch ([int]$entry.ResultCode) { 0 { 'NotStarted' } 1 { 'InProgress' } 2 { 'Succeeded' } 3 { 'SucceededWithErrors' } 4 { 'Failed' } 5 { 'Aborted' } default { "Unknown ($($entry.ResultCode))" } }
                    HResult     = $entry.HResult
                    UpdateId    = $entry.UpdateIdentity.UpdateID
                    Revision    = $entry.UpdateIdentity.RevisionNumber
                }
            })
        }
    }
    catch {
        $errors.Add("Update history: $($_.Exception.Message)")
    }

    try {
        $autoUpdate = New-Object -ComObject Microsoft.Update.AutoUpdate -ErrorAction Stop
        $settings = $autoUpdate.Settings
        $autoUpdateSettings = [PSCustomObject]@{
            NotificationLevel         = [int]$settings.NotificationLevel
            ScheduledInstallationDay  = [int]$settings.ScheduledInstallationDay
            ScheduledInstallationTime = [int]$settings.ScheduledInstallationTime
        }
    }
    catch {
        $errors.Add("Automatic update settings: $($_.Exception.Message)")
    }

    try {
        if ($null -eq $autoUpdate) { throw 'Automatic Updates API is unavailable.' }
        $results = $autoUpdate.Results
        if ($null -eq $results) { throw 'Automatic Updates results are unavailable.' }
        $searchDate = $results.LastSearchSuccessDate
        $installationDate = $results.LastInstallationSuccessDate
        $searchUtc = if ($searchDate) { [DateTime]::SpecifyKind([datetime]$searchDate, [DateTimeKind]::Utc) } else { $null }
        $installationUtc = if ($installationDate) { [DateTime]::SpecifyKind([datetime]$installationDate, [DateTimeKind]::Utc) } else { $null }
        $automaticResults = [PSCustomObject]@{
            LastSearchSuccessUtc = if ($searchUtc) { $searchUtc.ToString('o') } else { $null }
            LastSearchSuccessLocal = if ($searchUtc) { $searchUtc.ToLocalTime().ToString('yyyy-MM-dd HH:mm:ss zzz', [Globalization.CultureInfo]::InvariantCulture) } else { $null }
            LastInstallationSuccessUtc = if ($installationUtc) { $installationUtc.ToString('o') } else { $null }
            LastInstallationSuccessLocal = if ($installationUtc) { $installationUtc.ToLocalTime().ToString('yyyy-MM-dd HH:mm:ss zzz', [Globalization.CultureInfo]::InvariantCulture) } else { $null }
        }
    }
    catch {
        $errors.Add("Automatic update results: $($_.Exception.Message)")
    }

    foreach ($name in @('wuauserv', 'UsoSvc')) {
        try {
            $service = Get-CimInstance -ClassName Win32_Service -Filter "Name='$name'" -ErrorAction Stop
            if ($null -eq $service) { throw "Service $name was not found." }
            $services += [PSCustomObject]@{ Name = $service.Name; State = $service.State; StartMode = $service.StartMode }
        }
        catch {
            $errors.Add("Service ${name}: $($_.Exception.Message)")
        }
    }

    try {
        $base = 'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'
        $policies = [PSCustomObject]@{
            WindowsUpdate = Get-TroubleshootingRegistryValues -Path $base -Names @(
                'WUServer', 'WUStatusServer', 'SetDisableUXWUAccess', 'DisableWindowsUpdateAccess',
                'TargetReleaseVersion', 'TargetReleaseVersionInfo', 'ProductVersion',
                'DeferFeatureUpdates', 'DeferFeatureUpdatesPeriodInDays', 'DeferQualityUpdates',
                'DeferQualityUpdatesPeriodInDays', 'PauseFeatureUpdatesStartTime', 'PauseQualityUpdatesStartTime',
                'SetActiveHours', 'ActiveHoursStart', 'ActiveHoursEnd'
            )
            AutomaticUpdates = Get-TroubleshootingRegistryValues -Path "$base\AU" -Names @(
                'NoAutoUpdate', 'AUOptions', 'ScheduledInstallDay', 'ScheduledInstallTime',
                'UseWUServer', 'NoAutoRebootWithLoggedOnUsers', 'AlwaysAutoRebootAtScheduledTime',
                'AllowMUUpdateService', 'DetectionFrequencyEnabled', 'DetectionFrequency'
            )
            UserExperience = Get-TroubleshootingRegistryValues -Path 'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings' -Names @(
                'PauseUpdatesStartTime', 'PauseUpdatesExpiryTime', 'PauseFeatureUpdatesStartTime',
                'PauseFeatureUpdatesEndTime', 'PauseQualityUpdatesStartTime', 'PauseQualityUpdatesEndTime',
                'ActiveHoursStart', 'ActiveHoursEnd', 'AllowAutoWindowsUpdateDownloadOverMeteredNetwork'
            )
        }
    }
    catch {
        $errors.Add("Update policies: $($_.Exception.Message)")
    }

    foreach ($action in @('Detect', 'Download', 'Install')) {
        try {
            $path = "Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\Results\$action"
            $resultDates[$action] = Get-TroubleshootingRegistryValues -Path $path -Names @('LastSuccessTime')
        }
        catch {
            $errors.Add("Last successful ${action}: $($_.Exception.Message)")
        }
    }

    foreach ($entry in @(
        @{ Name = 'WindowsUpdate'; Path = 'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired' }
        @{ Name = 'ComponentBasedServicing'; Path = 'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending' }
    )) {
        try {
            $reboot[$entry.Name] = [bool](Test-Path -LiteralPath $entry.Path -ErrorAction Stop)
        }
        catch {
            $reboot[$entry.Name] = $null
            $errors.Add("Reboot status $($entry.Name): $($_.Exception.Message)")
        }
    }

    try {
        $versionInfo = Get-TroubleshootingRegistryValues -Path 'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -Names @(
            'DisplayVersion', 'CurrentBuildNumber', 'UBR'
        )
    }
    catch {
        $errors.Add("Windows version: $($_.Exception.Message)")
    }

    try {
        $os = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop
        if ([string]::IsNullOrWhiteSpace($os.Caption)) {
            throw 'Windows operating system caption is unavailable.'
        }
        $productName = $os.Caption.Trim() -replace '^Microsoft\s+', ''
    }
    catch {
        $errors.Add("Windows product name: $($_.Exception.Message)")
    }

    $windowsVersion = [PSCustomObject]@{
        ProductName        = $productName
        DisplayVersion     = $versionInfo.DisplayVersion
        CurrentBuildNumber = $versionInfo.CurrentBuildNumber
        UBR                = $versionInfo.UBR
    }

    [PSCustomObject]@{
        SchemaVersion      = 1
        ComputerName       = $env:COMPUTERNAME
        CollectedAtUtc     = [DateTime]::UtcNow.ToString('o')
        WindowsVersion     = $windowsVersion
        Services           = @($services)
        AutomaticSettings  = $autoUpdateSettings
        AutomaticResults   = $automaticResults
        Policies           = $policies
        LastSuccess        = [PSCustomObject]$resultDates
        RebootIndicators   = [PSCustomObject]$reboot
        RecentHistory      = @($history)
        Errors             = @($errors.ToArray())
    }
}
