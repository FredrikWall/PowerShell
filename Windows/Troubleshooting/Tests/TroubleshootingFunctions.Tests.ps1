BeforeAll {
    . "$PSScriptRoot\..\Private\TroubleshootingFunctions.ps1"
}

Describe 'Start-Troubleshooting entry point' {
    It 'loads its private helpers when started from another directory' {
        $principal = [Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
        if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
            Set-ItResult -Skipped -Because 'The collection script requires an elevated session.'
            return
        }
        if ([Environment]::Is64BitOperatingSystem -and -not [Environment]::Is64BitProcess) {
            Set-ItResult -Skipped -Because 'The collection script requires 64-bit PowerShell.'
            return
        }
        $scriptPath = Join-Path $PSScriptRoot '..\Start-Troubleshooting.ps1'
        $notDirectory = Join-Path $PSScriptRoot '..\README.md'
        Push-Location -LiteralPath $TestDrive
        try {
            { & $scriptPath -OutputDirectory $notDirectory } | Should -Throw '*OutputDirectory must be an existing directory*'
        }
        finally { Pop-Location }
    }
}

Describe 'Get-UninstallRegistryEntries' {
    BeforeEach {
        $testSubkey = "Software\TroubleshootingTest_$([guid]::NewGuid().ToString('N'))"
        $testPath = "Registry::HKEY_CURRENT_USER\$testSubkey"
        $testKey = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($testSubkey)
        try {
            $named = $testKey.CreateSubKey('one')
            try {
                $named.SetValue('DisplayName', 'Example')
                $named.SetValue('DisplayVersion', '1.0')
                $named.SetValue('Publisher', 'Vendor')
                $named.SetValue('InstallDate', '20260101')
            }
            finally { $named.Dispose() }
            $unnamed = $testKey.CreateSubKey('two')
            $unnamed.Dispose()
        }
        finally { $testKey.Dispose() }
    }

    AfterEach {
        [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKeyTree($testSubkey)
    }

    It 'returns named entries with the original user and logical registry path' {
        $result = @(Get-UninstallRegistryEntries -Path $testPath -Scope 'User' -UserSid 'S-1-5-21-1' -UserName 'CONTOSO\User1' -RegistryRoot 'HKEY_USERS\S-1-5-21-1\Uninstall')
        $result.Count | Should -Be 1
        $result[0].DisplayName | Should -Be 'Example'
        $result[0].DisplayVersion | Should -Be '1.0'
        $result[0].UserSid | Should -Be 'S-1-5-21-1'
        $result[0].UserName | Should -Be 'CONTOSO\User1'
        $result[0].RegistryPath | Should -Be 'HKEY_USERS\S-1-5-21-1\Uninstall\one'
    }

    It 'returns no entries when the uninstall key is absent' {
        @(Get-UninstallRegistryEntries -Path "$testPath\missing" -Scope 'Computer').Count | Should -Be 0
    }

    It 'rejects unsupported registry paths' {
        { Get-UninstallRegistryEntries -Path 'invalid' -Scope 'Computer' } | Should -Throw '*Unsupported registry path*'
    }
}

Describe 'Get-TroubleshootingApplications' {
    BeforeEach {
        Mock Get-ChildItem {
            [PSCustomObject]@{ PSChildName = 'S-1-5-18'; PSPath = 'system' }
            [PSCustomObject]@{ PSChildName = 'S-1-5-21-1'; PSPath = 'loaded' }
            [PSCustomObject]@{ PSChildName = 'S-1-5-21-2'; PSPath = 'offline' }
        }
        Mock Get-RegistryKeyIfPresent {
            if ($Path -eq 'Registry::HKEY_USERS\S-1-5-21-1') { return $true }
        }
        Mock Get-ItemProperty { [PSCustomObject]@{ ProfileImagePath = 'C:\Users\Offline' } }
        Mock Get-UninstallRegistryEntries {
            [PSCustomObject]@{ Scope = $Scope; UserSid = $UserSid; UserName = $UserName; Path = $Path; RegistryRoot = $RegistryRoot }
        }
        Mock Resolve-TroubleshootingUserName { 'CONTOSO\User' }
        Mock reg.exe { $global:LASTEXITCODE = 0 }
    }

    It 'reads loaded and offline profiles and unloads only the hive it loaded' {
        $result = @(Get-TroubleshootingApplications)
        @($result | Where-Object UserSid -eq 'S-1-5-21-1').Count | Should -BeGreaterThan 0
        $offline = @($result | Where-Object UserSid -eq 'S-1-5-21-2')
        $offline.Count | Should -BeGreaterThan 0
        $offline[0].Path | Should -Match '^Registry::HKEY_USERS\\Troubleshooting_'
        $offline[0].RegistryRoot | Should -Match '^HKEY_USERS\\S-1-5-21-2\\'
        Should -Invoke reg.exe -Times 1 -ParameterFilter { $args[0] -eq 'load' }
        Should -Invoke reg.exe -Times 1 -ParameterFilter { $args[0] -eq 'unload' }
        Should -Invoke Get-ItemProperty -Times 1
    }

    It 'skips a profile that cannot be loaded without attempting to unload it' {
        Mock reg.exe { $global:LASTEXITCODE = 1; 'load failed' }
        Mock Write-Warning {}
        Get-TroubleshootingApplications
        Should -Invoke Write-Warning -Times 1 -ParameterFilter {
            $Message -match 'Skipping profile.*could not load registry hive.*load failed'
        }
        Should -Invoke reg.exe -Times 0 -ParameterFilter { $args[0] -eq 'unload' }
    }

    It 'unloads the temporary hive when inventory fails' {
        Mock Get-UninstallRegistryEntries {
            if ($UserSid -eq 'S-1-5-21-2') { throw 'read failed' }
        }
        { Get-TroubleshootingApplications } | Should -Throw '*read failed*'
        Should -Invoke reg.exe -Times 1 -ParameterFilter { $args[0] -eq 'unload' }
    }

    It 'warns instead of stopping when unloading a profile fails' {
        Mock reg.exe {
            if ($args[0] -eq 'unload') { $global:LASTEXITCODE = 1; 'unload failed' }
            else { $global:LASTEXITCODE = 0 }
        }
        Mock Write-Warning {}
        Get-TroubleshootingApplications
        Should -Invoke Write-Warning -Times 1 -ParameterFilter {
            $Message -match 'Could not unload registry hive.*unload failed'
        }
    }
}

Describe 'Get-TroubleshootingProfiles last sign-in' {
    BeforeAll {
        function New-TestLogonEvent {
            param ([string]$Sid, [int]$Type, [string]$Time)

            $event = [PSCustomObject]@{
                TimeCreated = [DateTime]::Parse($Time).ToUniversalTime()
                EventXml = "<Event><EventData><Data Name='TargetUserSid'>$Sid</Data><Data Name='LogonType'>$Type</Data></EventData></Event>"
            }
            $event | Add-Member -MemberType ScriptMethod -Name ToXml -Value { $this.EventXml }
            $event
        }
    }

    BeforeEach {
        Mock Get-CimInstance {
            [PSCustomObject]@{ SID = 'S-1-5-21-2'; Domain = 'PC'; Name = 'Administrator'; LocalAccount = $true }
            [PSCustomObject]@{ SID = 'S-1-5-21-3'; Domain = 'PC'; Name = 'Unused'; LocalAccount = $true }
        }
        Mock Get-RegistrySubkeys { [PSCustomObject]@{ PSChildName = 'S-1-5-21-1'; PSPath = 'profile' } }
        Mock Get-ItemProperty { [PSCustomObject]@{ ProfileImagePath = 'C:\Users\User' } }
        Mock Resolve-TroubleshootingUserName { 'PC\User' }
        Mock Get-RegistryKeyIfPresent { $false }
        Mock Test-Path { $false }
        Mock Get-TroubleshootingProfileSize {
            [PSCustomObject]@{ ProfileSizeBytes = 0; ProfileSizeMB = 0; SizeStatus = 'Missing'; FileCount = 0; DirectoryCount = 0; SizeErrorCount = 0 }
        }
    }

    It 'records the newest interactive logon by SID for profiles and accounts without profiles' {
        Mock Get-WinEvent {
            New-TestLogonEvent 'S-1-5-21-1' 2 '2026-01-01T10:00:00Z'
            New-TestLogonEvent 'S-1-5-21-1' 3 '2026-01-05T10:00:00Z'
            New-TestLogonEvent 'S-1-5-21-1' 10 '2026-01-02T10:00:00Z'
            New-TestLogonEvent 'S-1-5-21-2' 11 '2026-01-03T10:00:00Z'
            New-TestLogonEvent 'S-1-5-21-2' 12 '2026-01-04T10:00:00Z'
            New-TestLogonEvent 'S-1-5-21-9' 2 '2026-01-06T10:00:00Z'
        }
        $result = Get-TroubleshootingProfiles
        $result.LastLogonLookupStatus | Should -Be 'Available'
        $profile = $result.Profiles | Where-Object SID -eq 'S-1-5-21-1'
        $profile.LastLogonUtc | Should -Be '2026-01-02T10:00:00.0000000Z'
        $profile.LastLogonType | Should -Be 10
        $admin = $result.Profiles | Where-Object SID -eq 'S-1-5-21-2'
        $admin.ProfilePath | Should -BeNullOrEmpty
        $admin.LastLogonUtc | Should -Be '2026-01-04T10:00:00.0000000Z'
        $admin.LastLogonType | Should -Be 12
        ($result.Profiles | Where-Object SID -eq 'S-1-5-21-3').LastLogonUtc | Should -BeNullOrEmpty
        $json = $result | ConvertTo-Json -Depth 5 | ConvertFrom-Json
        ($json.Profiles | Where-Object SID -eq 'S-1-5-21-2').LastLogonType | Should -Be 12
    }

    It 'reports no matching events without claiming an account never signed in' {
        Mock Get-WinEvent {
            throw [System.Management.Automation.ErrorRecord]::new(
                [Exception]::new('No events'), 'NoMatchingEventsFound,Microsoft.PowerShell.Commands.GetWinEventCommand',
                [System.Management.Automation.ErrorCategory]::ObjectNotFound, $null)
        }
        $result = Get-TroubleshootingProfiles
        $result.LastLogonLookupStatus | Should -Be 'Available'
        @($result.Profiles | Where-Object { $null -ne $_.LastLogonUtc }).Count | Should -Be 0
    }

    It 'reports a security log read failure instead of returning partial results' {
        Mock Get-WinEvent {
            New-TestLogonEvent 'S-1-5-21-2' 2 '2026-01-01T10:00:00Z'
            throw 'Access denied'
        }
        $result = Get-TroubleshootingProfiles
        $result.LastLogonLookupStatus | Should -Match 'Unavailable:.*Access denied'
        @($result.Profiles | Where-Object { $null -ne $_.LastLogonUtc }).Count | Should -Be 0
    }
}

Describe 'Get-TroubleshootingWlanInterfaces' {
    It 'loads the Wi-Fi source from the private directory' {
        if ('Troubleshooting.WifiReader' -as [type]) {
            Set-ItResult -Skipped -Because 'The Wi-Fi type was already loaded in this session.'
            return
        }
        $expectedPath = (Resolve-Path -LiteralPath "$PSScriptRoot\..\Private\TroubleshootingWifi.cs").Path
        Mock Add-Type { throw 'Stopped before compiling Wi-Fi source' }
        { Get-TroubleshootingWlanInterfaces } | Should -Throw '*Stopped before compiling Wi-Fi source*'
        Should -Invoke Add-Type -Times 1 -ParameterFilter { (Resolve-Path -LiteralPath $Path).Path -eq $expectedPath }
    }
}

Describe 'Get-TroubleshootingWifi' {
    It 'reports connected and saved networks with adapter IP configuration' {
        Mock Get-TroubleshootingWlanInterfaces {
            [PSCustomObject]@{
                Id = 'c89fb85d-d806-4a4a-b42f-c0d9cae54793'
                Description = 'Wi-Fi adapter'
                State = 'Connected'
                ConnectedProfile = 'Office'
                ConnectedSsid = 'Office'
                Bssid = '00:11:22:33:44:55'
                SignalPercent = 80
                ReceiveRateKbps = 1000
                TransmitRateKbps = 2000
                Error = $null
                Profiles = @([PSCustomObject]@{ Name = 'Office'; ConnectionMode = 'auto'; Authentication = 'WPA2PSK'; Encryption = 'AES' })
            }
        }
        Mock Get-TroubleshootingWifiIpConfiguration {
            [PSCustomObject]@{
                Name = 'Wi-Fi'
                IpStatus = 'Available'
                IpAddresses = @('192.0.2.1')
                Gateways = @('192.0.2.254')
                DnsServers = @('192.0.2.53')
            }
        }
        $result = Get-TroubleshootingWifi
        $result.Errors.Count | Should -Be 0
        $result.Interfaces.Count | Should -Be 1
        $result.Interfaces[0].ConnectedSsid | Should -Be 'Office'
        $result.Interfaces[0].InterfaceName | Should -Be 'Wi-Fi'
        $result.Interfaces[0].IpAddresses[0] | Should -Be '192.0.2.1'
        $result.Interfaces[0].Profiles[0].Authentication | Should -Be 'WPA2PSK'
        $result.Interfaces[0].Error | Should -BeNullOrEmpty
    }

    It 'records an unavailable WLAN service instead of an apparently successful empty result' {
        Mock Get-TroubleshootingWlanInterfaces { throw 'service unavailable' }
        $result = Get-TroubleshootingWifi
        $result.Interfaces.Count | Should -Be 0
        $result.Errors.Count | Should -Be 1
        $result.Errors[0] | Should -Match 'service unavailable'
    }

    It 'allows a machine with no Wi-Fi interfaces' {
        Mock Get-TroubleshootingWlanInterfaces {}
        $result = Get-TroubleshootingWifi
        $result.Interfaces.Count | Should -Be 0
        $result.Errors.Count | Should -Be 0
    }
}

Describe 'Windows Update reporting' {
    It 'selects only the requested registry values' {
        Mock Get-ItemProperty { [PSCustomObject]@{ AUOptions = 4; Unrelated = 'excluded' } }
        $result = Get-TroubleshootingRegistryValues -Path 'unused' -Names @('AUOptions', 'Missing')
        $result.AUOptions | Should -Be 4
        $result.PSObject.Properties.Name | Should -Not -Contain 'Unrelated'
        $result.PSObject.Properties.Name | Should -Not -Contain 'Missing'
    }

    It 'records update history and settings errors when the update API is unavailable' {
        Mock New-Object { throw 'update API unavailable' }
        Mock Get-CimInstance {
            if ($ClassName -eq 'Win32_OperatingSystem') { [PSCustomObject]@{ Caption = 'Microsoft Windows 11 Pro' } }
            else { [PSCustomObject]@{ Name = 'wuauserv'; State = 'Stopped'; StartMode = 'Manual' } }
        }
        Mock Get-TroubleshootingRegistryValues { [PSCustomObject]@{} }
        Mock Test-Path { $false }
        $result = Get-TroubleshootingWindowsUpdates
        $result.RecentHistory.Count | Should -Be 0
        $result.Errors.Count | Should -Be 3
        $result.Errors[0] | Should -Match 'Update history.*update API unavailable'
        $result.Errors[1] | Should -Match 'Automatic update settings.*update API unavailable'
        $result.Errors[2] | Should -Match 'Automatic update results.*unavailable'
    }

    It 'reports the most recent update attempt and limits history to 50 entries' {
        $entry = [PSCustomObject]@{
            Title = 'Security update'; Date = [datetime]'2026-01-02T03:04:05'; Operation = 1
            ResultCode = 4; HResult = -1; UpdateIdentity = [PSCustomObject]@{ UpdateID = 'id'; RevisionNumber = 2 }
        }
        $searcher = [PSCustomObject]@{ Entry = $entry }
        $searcher | Add-Member ScriptMethod GetTotalHistoryCount { 100 }
        $searcher | Add-Member ScriptMethod QueryHistory {
            param($start, $count)
            if ($start -ne 0 -or $count -ne 50) { throw 'Incorrect history bounds' }
            return @($this.Entry)
        }
        $session = [PSCustomObject]@{ Searcher = $searcher }
        $session | Add-Member ScriptMethod CreateUpdateSearcher { $this.Searcher }
        $fakeAutoUpdate = [PSCustomObject]@{
            Settings = [PSCustomObject]@{
                NotificationLevel = 4; ScheduledInstallationDay = 0; ScheduledInstallationTime = 3
            }
            Results = [PSCustomObject]@{
                LastSearchSuccessDate = [datetime]'2026-01-02T03:04:05'
                LastInstallationSuccessDate = [datetime]'2026-01-01T04:05:06'
            }
        }
        Mock New-Object {
            if ($ComObject -eq 'Microsoft.Update.Session') { $session } else { $fakeAutoUpdate }
        }
        Mock Get-CimInstance {
            if ($ClassName -eq 'Win32_OperatingSystem') { [PSCustomObject]@{ Caption = 'Microsoft Windows 11 Pro' } }
            else { [PSCustomObject]@{ Name = 'wuauserv'; State = 'Running'; StartMode = 'Manual' } }
        }
        Mock Get-TroubleshootingRegistryValues { [PSCustomObject]@{} }
        Mock Test-Path { $false }
        $result = Get-TroubleshootingWindowsUpdates
        $result.Errors.Count | Should -Be 0 -Because ($result.Errors -join '; ')
        $result.RecentHistory.Count | Should -Be 1
        $result.RecentHistory[0].Title | Should -Be 'Security update'
        $result.RecentHistory[0].Operation | Should -Be 'Installation'
        $result.RecentHistory[0].Result | Should -Be 'Failed'
        $result.AutomaticSettings.NotificationLevel | Should -Be 4
        $result.AutomaticResults.LastSearchSuccessUtc | Should -Be '2026-01-02T03:04:05.0000000Z'
        $result.AutomaticResults.LastInstallationSuccessUtc | Should -Be '2026-01-01T04:05:06.0000000Z'
        $expectedLocal = [DateTime]::SpecifyKind([datetime]'2026-01-02T03:04:05', [DateTimeKind]::Utc).ToLocalTime().ToString('yyyy-MM-dd HH:mm:ss zzz', [Globalization.CultureInfo]::InvariantCulture)
        $result.AutomaticResults.LastSearchSuccessLocal | Should -Be $expectedLocal
    }

    It 'reports the operating system caption instead of the misleading registry product name' -TestCases @(
        @{ Caption = 'Microsoft Windows 11 Pro'; Expected = 'Windows 11 Pro' }
        @{ Caption = 'Microsoft Windows 10 Enterprise'; Expected = 'Windows 10 Enterprise' }
        @{ Caption = 'Microsoft Windows Server 2025 Datacenter'; Expected = 'Windows Server 2025 Datacenter' }
    ) {
        param($Caption, $Expected)
        Mock New-Object { throw 'unavailable' }
        Mock Get-CimInstance {
            if ($ClassName -eq 'Win32_OperatingSystem') { [PSCustomObject]@{ Caption = $Caption } }
            else { [PSCustomObject]@{ Name = 'wuauserv'; State = 'Running'; StartMode = 'Manual' } }
        }
        Mock Get-TroubleshootingRegistryValues {
            [PSCustomObject]@{ ProductName = 'Windows 10 Pro'; DisplayVersion = '26H2'; CurrentBuildNumber = '26300'; UBR = 10253 }
        }
        Mock Test-Path { $false }
        $result = Get-TroubleshootingWindowsUpdates
        $result.WindowsVersion.ProductName | Should -Be $Expected
        $result.WindowsVersion.DisplayVersion | Should -Be '26H2'
        $result.WindowsVersion.CurrentBuildNumber | Should -Be '26300'
        $result.WindowsVersion.UBR | Should -Be 10253
    }

    It 'reports an unavailable product name instead of presenting the registry name as correct' {
        Mock New-Object { throw 'unavailable' }
        Mock Get-CimInstance {
            if ($ClassName -eq 'Win32_OperatingSystem') { throw 'CIM unavailable' }
            [PSCustomObject]@{ Name = 'wuauserv'; State = 'Running'; StartMode = 'Manual' }
        }
        Mock Get-TroubleshootingRegistryValues { [PSCustomObject]@{ DisplayVersion = '26H2' } }
        Mock Test-Path { $false }
        $result = Get-TroubleshootingWindowsUpdates
        $result.WindowsVersion.ProductName | Should -BeNullOrEmpty
        $result.WindowsVersion.DisplayVersion | Should -Be '26H2'
        $result.Errors -join ' ' | Should -Match 'Windows product name:.*CIM unavailable'
    }
}

Describe 'Get-TroubleshootingCommon' {
    BeforeEach {
        Mock Get-CimInstance {
            if ($ClassName -eq 'Win32_ComputerSystem') {
                [PSCustomObject]@{ PartOfDomain = $true; Domain = 'contoso.example'; Manufacturer = 'Vendor'; Model = 'Model'; TotalPhysicalMemory = 16GB }
            }
            elseif ($ClassName -eq 'Win32_OperatingSystem') {
                [PSCustomObject]@{
                    Caption = 'Microsoft Windows 11'; Version = '10.0.26100'; OSArchitecture = '64-bit'
                    LastBootUpTime = [DateTime]::SpecifyKind([DateTime]'2026-01-01T10:00:00', [DateTimeKind]::Utc)
                    FreePhysicalMemory = 4MB
                }
            }
            elseif ($ClassName -eq 'AntiVirusProduct') {
                [PSCustomObject]@{ displayName = 'First AV'; productState = 0x061100 }
                [PSCustomObject]@{ displayName = 'Second AV'; productState = 0x061110 }
                [PSCustomObject]@{ displayName = 'Unknown AV'; productState = $null }
            }
            elseif ($ClassName -eq 'Win32_BIOS') {
                [PSCustomObject]@{ SerialNumber = 'SERIAL'; Manufacturer = 'BIOS vendor'; SMBIOSBIOSVersion = '1.2' }
            }
            elseif ($ClassName -eq 'Win32_Processor') {
                [PSCustomObject]@{ Name = 'CPU'; NumberOfCores = 8; NumberOfLogicalProcessors = 16 }
            }
            elseif ($ClassName -eq 'Win32_VideoController') {
                [PSCustomObject]@{ Name = 'GPU 1' }
                [PSCustomObject]@{ Name = 'GPU 2' }
            }
            elseif ($ClassName -eq 'Win32_LogicalDisk') {
                [PSCustomObject]@{ DeviceID = 'C:'; Size = 100GB; FreeSpace = 25GB }
                [PSCustomObject]@{ DeviceID = 'D:'; Size = 50GB; FreeSpace = $null }
            }
        }
        Mock Get-TroubleshootingRegistryValues {
            [PSCustomObject]@{ DisplayVersion = '24H2'; ReleaseId = '2009'; EditionID = 'Professional'; CurrentBuildNumber = '26100'; UBR = 123 }
        }
        Mock Get-NetAdapter {
            [PSCustomObject]@{ Name = 'Ethernet'; ifIndex = 5; MacAddress = '00-11-22-33-44-55'; Status = 'Up' }
            [PSCustomObject]@{ Name = 'VPN'; ifIndex = 8; MacAddress = $null; Status = 'Up' }
            [PSCustomObject]@{ Name = 'Disconnected'; ifIndex = 9; Status = 'Disconnected' }
        }
        Mock Get-NetIPAddress {
            [PSCustomObject]@{ InterfaceIndex = 5; IPAddress = '192.0.2.1' }
            [PSCustomObject]@{ InterfaceIndex = 5; IPAddress = '2001:db8::1' }
            [PSCustomObject]@{ InterfaceIndex = 9; IPAddress = '192.0.2.2' }
        }
    }

    It 'reports domain, operating system and each active adapter with its own addresses' {
        $result = Get-TroubleshootingCommon
        $result.PartOfDomain | Should -BeTrue
        $result.Domain | Should -Be 'contoso.example'
        $result.Workgroup | Should -BeNullOrEmpty
        $result.OperatingSystem.Name | Should -Be 'Microsoft Windows 11'
        $result.OperatingSystem.Version | Should -Be '10.0.26100'
        $result.OperatingSystem.DisplayVersion | Should -Be '24H2'
        $result.OperatingSystem.Edition | Should -Be 'Professional'
        $result.OperatingSystem.BuildNumber | Should -Be '26100'
        $result.OperatingSystem.UBR | Should -Be 123
        $result.OperatingSystem.Architecture | Should -Be '64-bit'
        $result.OperatingSystem.LastBootUpTimeUtc | Should -Be '2026-01-01T10:00:00.0000000Z'
        $result.OperatingSystem.UptimeSeconds | Should -BeGreaterThan 0
        $result.IpAddressStatus | Should -Be 'Available'
        $result.NetworkAdapters.Count | Should -Be 2
        $ethernet = $result.NetworkAdapters | Where-Object Name -eq 'Ethernet'
        $ethernet.MacAddress | Should -Be '00-11-22-33-44-55'
        $ethernet.IpAddresses | Should -Contain '192.0.2.1'
        $ethernet.IpAddresses | Should -Contain '2001:db8::1'
        @($ethernet.IpAddresses).Count | Should -Be 2
        @(($result.NetworkAdapters | Where-Object Name -eq 'VPN').IpAddresses).Count | Should -Be 0
        $result.Errors.Count | Should -Be 0
    }

    It 'reports antivirus definitions and hardware without discarding multiple devices' {
        $result = Get-TroubleshootingCommon
        $result.Security.AntivirusLookupStatus | Should -Be 'Available'
        $result.Security.AntivirusProducts.Count | Should -Be 3
        $result.Security.AntivirusProducts[0].DefinitionStatus | Should -Be 'UpToDate'
        $result.Security.AntivirusProducts[1].DefinitionStatus | Should -Be 'OutOfDate'
        $result.Security.AntivirusProducts[2].DefinitionStatus | Should -Be 'Unknown'
        $result.Hardware.Manufacturer | Should -Be 'Vendor'
        $result.Hardware.Model | Should -Be 'Model'
        $result.Hardware.SerialNumber | Should -Be 'SERIAL'
        $result.Hardware.BiosVersion | Should -Be '1.2'
        $result.Hardware.Processors[0].Name | Should -Be 'CPU'
        $result.Hardware.Processors[0].Cores | Should -Be 8
        $result.Hardware.TotalMemoryBytes | Should -Be 16GB
        $result.Hardware.FreeMemoryBytes | Should -Be 4GB
        $result.Hardware.VideoControllers.Count | Should -Be 2
        $result.Hardware.Storage.Count | Should -Be 2
        $result.Hardware.Storage[0].Drive | Should -Be 'C:'
        $result.Hardware.Storage[0].SizeGiB | Should -Be 100
        $result.Hardware.Storage[0].FreeGiB | Should -Be 25
        $result.Hardware.Storage[1].FreeGiB | Should -BeNullOrEmpty
        Should -Invoke Get-CimInstance -Times 1 -ParameterFilter { $ClassName -eq 'Win32_LogicalDisk' -and $Filter -eq 'DriveType=3' }
    }

    It 'distinguishes a workgroup and falls back to the older release identifier' {
        Mock Get-CimInstance { [PSCustomObject]@{ PartOfDomain = $false; Domain = 'WORKGROUP' } } -ParameterFilter { $ClassName -eq 'Win32_ComputerSystem' }
        Mock Get-TroubleshootingRegistryValues { [PSCustomObject]@{ ReleaseId = '2009' } }
        $result = Get-TroubleshootingCommon
        $result.PartOfDomain | Should -BeFalse
        $result.Domain | Should -BeNullOrEmpty
        $result.Workgroup | Should -Be 'WORKGROUP'
        $result.OperatingSystem.DisplayVersion | Should -Be '2009'
    }

    It 'reports collection failures while retaining independently available information' {
        Mock Get-CimInstance { throw 'CIM unavailable' }
        Mock Get-NetIPAddress { throw 'IP unavailable' }
        Mock Get-TroubleshootingRegistryValues { throw 'Registry unavailable' }
        $result = Get-TroubleshootingCommon
        $result.PartOfDomain | Should -BeNullOrEmpty
        $result.OperatingSystem.Name | Should -BeNullOrEmpty
        $result.IpAddressStatus | Should -Be 'Unavailable'
        $result.NetworkAdapters.Count | Should -Be 2
        $result.Errors -join ' ' | Should -Match 'Computer system:.*CIM unavailable'
        $result.Errors -join ' ' | Should -Match 'Operating system:.*CIM unavailable'
        $result.Errors -join ' ' | Should -Match 'IP addresses:.*IP unavailable'
        $result.Errors -join ' ' | Should -Match 'Windows version:.*Registry unavailable'
        $result.Security.AntivirusLookupStatus | Should -Be 'Unavailable'
        $result.Errors -join ' ' | Should -Match 'Antivirus:.*CIM unavailable'
        $result.Errors -join ' ' | Should -Match 'BIOS:.*CIM unavailable'
        $result.Errors -join ' ' | Should -Match 'Processors:.*CIM unavailable'
        $result.Errors -join ' ' | Should -Match 'Video controllers:.*CIM unavailable'
        $result.Errors -join ' ' | Should -Match 'Storage:.*CIM unavailable'
        $result.Hardware.Storage.Count | Should -Be 0
    }

    It 'reports an adapter lookup failure and serializes an empty adapter array' {
        Mock Get-NetAdapter { throw 'Adapter unavailable' }
        Mock Get-NetIPAddress {}
        $result = Get-TroubleshootingCommon
        $result.Errors -join ' ' | Should -Match 'Network adapters:.*Adapter unavailable'
        $result.IpAddressStatus | Should -Be 'Available'
        $json = $result | ConvertTo-Json -Depth 8 | ConvertFrom-Json
        $json.NetworkAdapters -is [array] | Should -BeTrue
        $json.NetworkAdapters.Count | Should -Be 0
    }
}

Describe 'Office and firewall collection' {
    It 'maps the reported Office channel and retains the original registry value' {
        Mock Get-TroubleshootingRegistryValues {
            [PSCustomObject]@{ ProductReleaseIds = 'O365ProPlusRetail'; VersionToReport = '16.0.1234.5'; Platform = 'x64'; UpdateChannel = 'http://officecdn.microsoft.com/pr/55336b82-a18d-4dd6-b5f6-9e5095c314a6' }
        }
        $office = Get-TroubleshootingOffice
        $office.LookupStatus | Should -Be 'Detected'
        $office.Version | Should -Be '16.0.1234.5'
        $office.UpdateChannel | Should -Be 'Monthly Enterprise Channel'
        $office.UpdateChannelRaw | Should -Match '55336b82'
    }

    It 'does not guess absent or unknown Office channels or hide lookup errors' {
        Mock Get-TroubleshootingRegistryValues { [PSCustomObject]@{ ProductReleaseIds = 'Other'; UpdateChannel = 'https://example.test/unknown' } }
        $office = Get-TroubleshootingOffice
        $office.UpdateChannel | Should -BeNullOrEmpty
        $office.UpdateChannelRaw | Should -Be 'https://example.test/unknown'
        Mock Get-TroubleshootingRegistryValues { [PSCustomObject]@{} }
        (Get-TroubleshootingOffice).LookupStatus | Should -Be 'NotDetected'
        Mock Get-TroubleshootingRegistryValues { throw 'registry denied' }
        $office = Get-TroubleshootingOffice
        $office.LookupStatus | Should -Be 'Unavailable'
        $office.Error | Should -Match 'registry denied'
    }

    It 'keeps active, local and policy profiles separate and retains rule sources' {
        Mock Get-NetFirewallProfile {
            if ($PolicyStore -eq 'RSOP') { return }
            [PSCustomObject]@{ Name = 'Domain'; Enabled = if ($PolicyStore -eq 'ActiveStore') { 'True' } else { 'False' }; DefaultInboundAction = 'Block' }
        }
        Mock Get-NetFirewallRule {
            [PSCustomObject]@{ Name = 'local'; DisplayName = 'Local rule'; PolicyStoreSourceType = 'Local'; PolicyStoreSource = 'PersistentStore' }
            [PSCustomObject]@{ Name = 'gpo'; DisplayName = 'Policy rule'; PolicyStoreSourceType = 'GroupPolicy'; PolicyStoreSource = 'domain.example\policy' }
            [PSCustomObject]@{ Name = 'other'; PolicyStoreSourceType = 'MDM'; PolicyStoreSource = 'provider' }
        }
        $result = Get-TroubleshootingFirewall
        $result.Stores[0].Profiles[0].Enabled | Should -Be 'True'
        $result.Stores[1].Profiles[0].Enabled | Should -Be 'False'
        $result.Stores[2].Status | Should -Be 'NoData'
        $result.Rules.Count | Should -Be 3
        $result.Rules[1].PolicyStoreSource | Should -Be 'domain.example\policy'
        $result.Rules[2].PolicyStoreSourceType | Should -Be 'MDM'
        Should -Invoke Get-NetFirewallRule -ParameterFilter { $PolicyStore -eq 'ActiveStore' -and $TracePolicyStore }
    }

    It 'reports independent firewall lookup failures' {
        Mock Get-NetFirewallProfile {
            if ($PolicyStore -eq 'PersistentStore') { throw 'profile denied' }
            [PSCustomObject]@{ Name = 'Private'; Enabled = 'True' }
        }
        Mock Get-NetFirewallRule { throw 'rules denied' }
        $result = Get-TroubleshootingFirewall
        $result.Stores[0].Status | Should -Be 'Available'
        $result.Stores[1].Status | Should -Be 'Unavailable'
        $result.RuleLookupStatus | Should -Be 'Unavailable'
        $result.Errors -join ' ' | Should -Match 'profile denied'
        $result.Errors -join ' ' | Should -Match 'rules denied'
    }
}

Describe 'Get-TroubleshootingDrivers' {
    BeforeEach {
        Mock Get-PnpDevice {
            [PSCustomObject]@{ FriendlyName = 'Network'; InstanceId = 'PCI\A'; HardwareID = @('PCI\VEN_1234'); Class = 'Net'; Status = 'OK'; ConfigManagerErrorCode = 0 }
            [PSCustomObject]@{ FriendlyName = 'Unknown'; InstanceId = 'PCI\B'; HardwareID = @('PCI\VEN_5678'); Status = 'Error'; ConfigManagerErrorCode = 28; ProblemDescription = 'Drivers not installed' }
            [PSCustomObject]@{ FriendlyName = 'Disabled'; InstanceId = 'PCI\C'; Status = 'Error'; ConfigManagerErrorCode = 22 }
            [PSCustomObject]@{ FriendlyName = 'Unknown status'; InstanceId = 'PCI\D'; ConfigManagerErrorCode = $null }
        }
        Mock Get-CimInstance {
            [PSCustomObject]@{ DeviceID = 'pci\a'; DriverProviderName = 'Vendor'; DriverVersion = '1.2'; DriverDate = [DateTime]::SpecifyKind([DateTime]'2020-06-21T00:00:00', [DateTimeKind]::Utc); InfName = 'oem1.inf'; IsSigned = $true; Signer = 'Vendor' }
            [PSCustomObject]@{ DeviceID = 'PCI\C'; DriverProviderName = 'Other'; DriverDate = $null; IsSigned = $null }
            [PSCustomObject]@{ DeviceID = 'PCI\OTHER'; DriverProviderName = 'Unrelated' }
        }
    }

    It 'reports present devices, missing driver code, other problems and driver metadata' {
        $result = Get-TroubleshootingDrivers
        $result.DeviceLookupStatus | Should -Be 'Available'
        $result.DriverLookupStatus | Should -Be 'Available'
        $result.Devices.Count | Should -Be 4
        $network = $result.Devices | Where-Object InstanceId -eq 'PCI\A'
        $network.MissingDriver | Should -BeFalse
        $network.HardwareIds[0] | Should -Be 'PCI\VEN_1234'
        $network.DriverDetailsStatus | Should -Be 'Available'
        $network.Drivers[0].Provider | Should -Be 'Vendor'
        $network.Drivers[0].Version | Should -Be '1.2'
        $network.Drivers[0].Date | Should -Be '2020-06-21'
        $expectedAge = ([DateTime]::Parse($result.CollectedAtUtc).ToUniversalTime().Date - [DateTime]'2020-06-21').Days
        $network.Drivers[0].AgeDays | Should -Be $expectedAge
        $network.Drivers[0].IsSigned | Should -BeTrue
        $missing = $result.Devices | Where-Object InstanceId -eq 'PCI\B'
        $missing.MissingDriver | Should -BeTrue
        $missing.ProblemCode | Should -Be 28
        $missing.DriverDetailsStatus | Should -Be 'NotReported'
        $disabled = $result.Devices | Where-Object InstanceId -eq 'PCI\C'
        $disabled.MissingDriver | Should -BeFalse
        $disabled.Drivers[0].Date | Should -BeNullOrEmpty
        ($result.Devices | Where-Object InstanceId -eq 'PCI\D').MissingDriver | Should -BeNullOrEmpty
        $result.Errors.Count | Should -Be 0
        Should -Invoke Get-PnpDevice -Times 1 -ParameterFilter { $PresentOnly }
    }

    It 'retains device errors when driver lookup fails' {
        Mock Get-CimInstance { throw 'Driver lookup failed' }
        $result = Get-TroubleshootingDrivers
        $result.DriverLookupStatus | Should -Be 'Unavailable'
        $result.Errors -join ' ' | Should -Match 'Drivers:.*Driver lookup failed'
        ($result.Devices | Where-Object InstanceId -eq 'PCI\B').MissingDriver | Should -BeTrue
        ($result.Devices | Where-Object InstanceId -eq 'PCI\A').DriverDetailsStatus | Should -Be 'Unavailable'
    }

    It 'retains multiple matches and keeps future driver dates visible' {
        Mock Get-CimInstance {
            [PSCustomObject]@{ DeviceID = 'PCI\A'; DriverDate = [DateTime]::SpecifyKind([DateTime]'2999-01-01', [DateTimeKind]::Utc).ToLocalTime(); DriverVersion = '1' }
            [PSCustomObject]@{ DeviceID = 'PCI\A'; DriverDate = $null; DriverVersion = '2' }
        }
        $result = Get-TroubleshootingDrivers
        $drivers = ($result.Devices | Where-Object InstanceId -eq 'PCI\A').Drivers
        $drivers.Count | Should -Be 2
        $drivers[0].Date | Should -Be '2999-01-01'
        $drivers[0].AgeDays | Should -BeLessThan 0
        $drivers[1].Date | Should -BeNullOrEmpty
    }

    It 'reports device enumeration errors without presenting an apparently successful empty list' {
        Mock Get-PnpDevice { throw 'Device lookup failed' }
        $result = Get-TroubleshootingDrivers
        $result.DeviceLookupStatus | Should -Be 'Unavailable'
        $result.DriverLookupStatus | Should -Be 'Available'
        $result.Errors -join ' ' | Should -Match 'Devices:.*Device lookup failed'
        $json = $result | ConvertTo-Json -Depth 8 | ConvertFrom-Json
        $json.Devices -is [array] | Should -BeTrue
        $json.Devices.Count | Should -Be 0
    }
}

Describe 'Get-TroubleshootingGroupPolicy' {
    BeforeEach {
        $policyDir = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $null = New-Item -ItemType Directory -Path $policyDir
        Mock Invoke-TroubleshootingGpResult {
            Set-Content -LiteralPath $Path -Value "<html>$Scope</html>"
            [PSCustomObject]@{ ExitCode = 0; Output = '' }
        }
    }

    It 'collects separate reports for the specified user without selecting the support account' {
        $result = Get-TroubleshootingGroupPolicy -Directory $policyDir -PolicyUser 'CONTOSO\End User'
        $result.PolicyUser | Should -Be 'CONTOSO\End User'
        $result.Computer.Status | Should -Be 'Available'
        $result.User.Status | Should -Be 'Available'
        $result.Computer.Report | Should -Be 'GroupPolicyComputer.html'
        $result.User.Report | Should -Be 'GroupPolicyUser.html'
        Should -Invoke Invoke-TroubleshootingGpResult -Times 1 -ParameterFilter { $Scope -eq 'User' -and $PolicyUser -eq 'CONTOSO\End User' }
        Should -Invoke Invoke-TroubleshootingGpResult -Times 1 -ParameterFilter { $Scope -eq 'Computer' }
    }

    It 'uses the actual running account when no user is specified' {
        $result = Get-TroubleshootingGroupPolicy -Directory $policyDir
        $result.PolicyUser | Should -Be ([System.Security.Principal.WindowsIdentity]::GetCurrent().Name)
        Should -Invoke Invoke-TroubleshootingGpResult -Times 1 -ParameterFilter { $Scope -eq 'User' -and $PolicyUser -eq $result.PolicyUser }
    }

    It 'retains computer output and records user scope errors' {
        Mock Invoke-TroubleshootingGpResult {
            if ($Scope -eq 'User') {
                [PSCustomObject]@{ ExitCode = 1; Output = 'No policy data' }
            }
            else {
                Set-Content -LiteralPath $Path -Value '<html>computer</html>'
                [PSCustomObject]@{ ExitCode = 0; Output = '' }
            }
        }
        $result = Get-TroubleshootingGroupPolicy -Directory $policyDir -PolicyUser 'CONTOSO\Missing'
        $result.Computer.Status | Should -Be 'Available'
        $result.User.Status | Should -Be 'Unavailable'
        $result.User.Error | Should -Match 'code 1.*No policy data'
        $result.User.Report | Should -BeNullOrEmpty
    }

    It 'reports missing output and still collects the other scope' {
        Mock Invoke-TroubleshootingGpResult {
            if ($Scope -eq 'User') { Set-Content -LiteralPath $Path -Value '<html>user</html>' }
            [PSCustomObject]@{ ExitCode = 0; Output = '' }
        }
        $result = Get-TroubleshootingGroupPolicy -Directory $policyDir -PolicyUser 'CONTOSO\User'
        $result.Computer.Status | Should -Be 'Unavailable'
        $result.Computer.Error | Should -Match 'did not create'
        $result.User.Status | Should -Be 'Available'
    }
}

Describe 'New-TroubleshootingArchive' {
    BeforeEach {
        Mock Get-TroubleshootingFirewall { [PSCustomObject]@{ SchemaVersion = 1; Stores = @(); Rules = @(); Errors = @() } }
        Mock Get-TroubleshootingWifi { [PSCustomObject]@{ SchemaVersion = 1; Interfaces = @(); Errors = @() } }
        Mock Get-TroubleshootingWindowsUpdates { [PSCustomObject]@{ SchemaVersion = 1; RecentHistory = @(); Errors = @() } }
        Mock Get-TroubleshootingDrivers {
            [PSCustomObject]@{ SchemaVersion = 1; Devices = @([PSCustomObject]@{ ProblemCode = 28; MissingDriver = $true }); Errors = @() }
        }
        Mock Get-TroubleshootingGroupPolicy {
            Set-Content -LiteralPath (Join-Path $Directory 'GroupPolicyComputer.html') -Value '<html>computer</html>'
            [PSCustomObject]@{
                PolicyUser = $PolicyUser
                Computer = [PSCustomObject]@{ Status = 'Available'; Report = 'GroupPolicyComputer.html'; Error = $null }
                User = [PSCustomObject]@{ Status = 'Unavailable'; Report = $null; Error = 'No policy data' }
            }
        }
        Mock Get-TroubleshootingCommon {
            [PSCustomObject]@{
                SchemaVersion = 1
                Domain = 'contoso.example'
                NetworkAdapters = @()
                Security = [PSCustomObject]@{ AntivirusProducts = @([PSCustomObject]@{ Name = 'Example AV'; DefinitionStatus = 'UpToDate' }) }
                Hardware = [PSCustomObject]@{ Storage = @([PSCustomObject]@{ Drive = 'C:'; SizeGiB = 100; FreeGiB = 25 }) }
                Errors = @()
            }
        }
        Mock Write-Progress {}
    }

    It 'writes a ZIP with separate application, profile, Wi-Fi, update and common reports' {
        Mock Get-TroubleshootingApplications {
            [PSCustomObject]@{ DisplayName = 'Example'; Scope = 'User'; UserSid = 'S-1-5-21-1' }
        }
        Mock Get-TroubleshootingProfiles {
            [PSCustomObject]@{
                SchemaVersion = 1
                ComputerName = $env:COMPUTERNAME
                CollectedAtUtc = [DateTime]::UtcNow.ToString('o')
                AccountLookupStatus = 'Available'
                Profiles = @([PSCustomObject]@{
                    SID = 'S-1-5-21-1'
                    UserName = 'CONTOSO\User1'
                    AccountType = 'Domain'
                    ProfileSizeBytes = 1234
                    ProfileSizeMB = 0.01
                })
            }
        }
        $archive = New-TroubleshootingArchive -OutputDirectory $TestDrive -PolicyUser 'CONTOSO\EndUser'
        $archive.Extension | Should -Be '.zip'
        $expanded = Join-Path $TestDrive 'expanded'
        Expand-Archive -LiteralPath $archive.FullName -DestinationPath $expanded
        $applicationsReport = Get-Content -LiteralPath (Join-Path $expanded 'Applications.json') -Raw | ConvertFrom-Json
        $applicationsReport.SchemaVersion | Should -Be 1
        $applicationsReport.ComputerName | Should -Be $env:COMPUTERNAME
        $applicationsReport.CollectedAtUtc | Should -Not -BeNullOrEmpty
        $applicationsReport.Applications -is [array] | Should -BeTrue
        $applicationsReport.Applications.Count | Should -Be 1
        $applicationsReport.Applications[0].UserSid | Should -Be 'S-1-5-21-1'

        $profilesReport = Get-Content -LiteralPath (Join-Path $expanded 'Profiles.json') -Raw | ConvertFrom-Json
        $profilesReport.SchemaVersion | Should -Be 1
        $profilesReport.Profiles -is [array] | Should -BeTrue
        $profilesReport.Profiles.Count | Should -Be 1
        $profilesReport.Profiles[0].SID | Should -Be 'S-1-5-21-1'
        $profilesReport.Profiles[0].ProfileSizeBytes | Should -Be 1234
        $wifiReport = Get-Content -LiteralPath (Join-Path $expanded 'Wifi.json') -Raw | ConvertFrom-Json
        $wifiReport.Interfaces -is [array] | Should -BeTrue
        $updatesReport = Get-Content -LiteralPath (Join-Path $expanded 'WindowsUpdates.json') -Raw | ConvertFrom-Json
        $updatesReport.RecentHistory -is [array] | Should -BeTrue
        $commonReport = Get-Content -LiteralPath (Join-Path $expanded 'Common.json') -Raw | ConvertFrom-Json
        $commonReport.SchemaVersion | Should -Be 1
        $commonReport.Domain | Should -Be 'contoso.example'
        $commonReport.NetworkAdapters -is [array] | Should -BeTrue
        $commonReport.Security.AntivirusProducts[0].DefinitionStatus | Should -Be 'UpToDate'
        $commonReport.Hardware.Storage[0].FreeGiB | Should -Be 25
        $driverReport = Get-Content -LiteralPath (Join-Path $expanded 'Drivers.json') -Raw | ConvertFrom-Json
        $driverReport.Devices -is [array] | Should -BeTrue
        $driverReport.Devices[0].ProblemCode | Should -Be 28
        $driverReport.Devices[0].MissingDriver | Should -BeTrue
        $firewallReport = Get-Content -LiteralPath (Join-Path $expanded 'Firewall.json') -Raw | ConvertFrom-Json
        $firewallReport.Rules -is [array] | Should -BeTrue
        $policyReport = Get-Content -LiteralPath (Join-Path $expanded 'GroupPolicy.json') -Raw | ConvertFrom-Json
        $policyReport.PolicyUser | Should -Be 'CONTOSO\EndUser'
        $policyReport.Computer.Status | Should -Be 'Available'
        $policyReport.User.Status | Should -Be 'Unavailable'
        Test-Path -LiteralPath (Join-Path $expanded 'GroupPolicyComputer.html') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $expanded 'GroupPolicyUser.html') | Should -BeFalse
        Should -Invoke Get-TroubleshootingGroupPolicy -Times 1 -ParameterFilter { $PolicyUser -eq 'CONTOSO\EndUser' }
        foreach ($stage in @('Applications (1/9)', 'User profiles and profile sizes (2/9)', 'Wi-Fi (3/9)', 'Windows Update (4/9)', 'Computer information (5/9)', 'Devices and drivers (6/9)', 'Firewall (7/9)', 'Group Policy (8/9)', 'Creating ZIP archive (9/9)')) {
            Should -Invoke Write-Progress -Times 1 -Exactly -ParameterFilter { $Status -eq $stage -and -not $Completed }
        }
        Should -Invoke Write-Progress -Times 1 -Exactly -ParameterFilter { $Completed }
    }

    It 'does not create an archive when collection fails' {
        Mock Get-TroubleshootingApplications { throw 'collection failed' }
        $output = Join-Path $TestDrive 'failure'
        $null = New-Item -ItemType Directory -Path $output
        { New-TroubleshootingArchive -OutputDirectory $output } | Should -Throw '*collection failed*'
        @(Get-ChildItem -LiteralPath $output).Count | Should -Be 0
        Should -Invoke Write-Progress -Times 1 -Exactly -ParameterFilter { $Completed }
        Should -Invoke Write-Progress -Times 0 -ParameterFilter { $Status -eq 'User profiles and profile sizes (2/9)' }
    }

    It 'includes both policy reports when both scopes succeed' {
        Mock Get-TroubleshootingApplications {}
        Mock Get-TroubleshootingProfiles { [PSCustomObject]@{ Profiles = @() } }
        Mock Get-TroubleshootingGroupPolicy {
            Set-Content -LiteralPath (Join-Path $Directory 'GroupPolicyComputer.html') -Value 'computer'
            Set-Content -LiteralPath (Join-Path $Directory 'GroupPolicyUser.html') -Value 'user'
            [PSCustomObject]@{
                Computer = [PSCustomObject]@{ Status = 'Available' }
                User = [PSCustomObject]@{ Status = 'Available' }
            }
        }
        $archive = New-TroubleshootingArchive -OutputDirectory $TestDrive
        $expanded = Join-Path $TestDrive 'both-policy-scopes'
        Expand-Archive -LiteralPath $archive.FullName -DestinationPath $expanded
        Get-Content -LiteralPath (Join-Path $expanded 'GroupPolicyComputer.html') | Should -Be 'computer'
        Get-Content -LiteralPath (Join-Path $expanded 'GroupPolicyUser.html') | Should -Be 'user'
    }

    It 'keeps Applications as an array when no entries are found' {
        Mock Get-TroubleshootingApplications {}
        Mock Get-TroubleshootingProfiles {
            [PSCustomObject]@{
                SchemaVersion = 1
                AccountLookupStatus = 'Available'
                Profiles = @()
            }
        }
        $archive = New-TroubleshootingArchive -OutputDirectory $TestDrive
        $expanded = Join-Path $TestDrive 'empty'
        Expand-Archive -LiteralPath $archive.FullName -DestinationPath $expanded
        $report = Get-Content -LiteralPath (Join-Path $expanded 'Applications.json') -Raw | ConvertFrom-Json
        $report.Applications -is [array] | Should -BeTrue
        $report.Applications.Count | Should -Be 0
    }
}
