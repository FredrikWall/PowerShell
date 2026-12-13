. "$PSScriptRoot\TroubleshootingNetworkUpdates.ps1"
. "$PSScriptRoot\TroubleshootingDrivers.ps1"
. "$PSScriptRoot\TroubleshootingGroupPolicy.ps1"
. "$PSScriptRoot\TroubleshootingOfficeFirewall.ps1"

function Get-TroubleshootingCommon {
    $collectedAt = [DateTime]::UtcNow
    $errors = [System.Collections.Generic.List[string]]::new()
    $computerSystem = $null
    $os = $null
    $versionInfo = $null
    $adapters = @()
    $addresses = @()
    $ipAvailable = $false
    $antivirus = @()
    $antivirusStatus = 'Available'
    $bios = $null
    $processors = @()
    $videoControllers = @()
    $disks = @()

    try {
        $computerSystem = Get-CimInstance -ClassName Win32_ComputerSystem -ErrorAction Stop
        if ($null -eq $computerSystem) { throw 'Computer system information is unavailable.' }
    }
    catch {
        $errors.Add("Computer system: $($_.Exception.Message)")
    }

    try {
        $os = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop
        if ($null -eq $os) { throw 'Operating system information is unavailable.' }
    }
    catch {
        $errors.Add("Operating system: $($_.Exception.Message)")
    }

    try {
        $versionInfo = Get-TroubleshootingRegistryValues -Path 'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -Names @(
            'DisplayVersion', 'ReleaseId', 'EditionID', 'CurrentBuildNumber', 'UBR'
        )
    }
    catch {
        $errors.Add("Windows version: $($_.Exception.Message)")
    }

    try {
        $adapters = @(Get-NetAdapter -IncludeHidden -ErrorAction Stop | Where-Object Status -eq 'Up')
    }
    catch {
        $errors.Add("Network adapters: $($_.Exception.Message)")
    }

    try {
        $addresses = @(Get-NetIPAddress -ErrorAction Stop)
        $ipAvailable = $true
    }
    catch {
        $errors.Add("IP addresses: $($_.Exception.Message)")
    }

    try {
        $antivirus = @(Get-CimInstance -Namespace 'root\SecurityCenter2' -ClassName AntiVirusProduct -ErrorAction Stop)
    }
    catch {
        $antivirusStatus = 'Unavailable'
        $errors.Add("Antivirus: $($_.Exception.Message)")
    }

    try {
        $bios = Get-CimInstance -ClassName Win32_BIOS -ErrorAction Stop
        if ($null -eq $bios) { throw 'BIOS information is unavailable.' }
    }
    catch {
        $errors.Add("BIOS: $($_.Exception.Message)")
    }

    try {
        $processors = @(Get-CimInstance -ClassName Win32_Processor -ErrorAction Stop)
    }
    catch {
        $errors.Add("Processors: $($_.Exception.Message)")
    }

    try {
        $videoControllers = @(Get-CimInstance -ClassName Win32_VideoController -ErrorAction Stop)
    }
    catch {
        $errors.Add("Video controllers: $($_.Exception.Message)")
    }

    try {
        $disks = @(Get-CimInstance -ClassName Win32_LogicalDisk -Filter 'DriveType=3' -ErrorAction Stop)
    }
    catch {
        $errors.Add("Storage: $($_.Exception.Message)")
    }

    $networkAdapters = @(foreach ($adapter in $adapters) {
        [PSCustomObject]@{
            Name = $adapter.Name
            InterfaceIndex = $adapter.ifIndex
            MacAddress = $adapter.MacAddress
            IpAddresses = @($addresses | Where-Object InterfaceIndex -eq $adapter.ifIndex | ForEach-Object { $_.IPAddress })
        }
    })

    $lastBoot = if ($os -and $os.LastBootUpTime) { $os.LastBootUpTime.ToUniversalTime() } else { $null }
    [PSCustomObject]@{
        SchemaVersion = 1
        ComputerName = $env:COMPUTERNAME
        CollectedAtUtc = $collectedAt.ToString('o')
        PartOfDomain = if ($computerSystem) { [bool]$computerSystem.PartOfDomain } else { $null }
        Domain = if ($computerSystem -and $computerSystem.PartOfDomain) { $computerSystem.Domain } else { $null }
        Workgroup = if ($computerSystem -and -not $computerSystem.PartOfDomain) { $computerSystem.Domain } else { $null }
        NetworkAdapters = $networkAdapters
        IpAddressStatus = if ($ipAvailable) { 'Available' } else { 'Unavailable' }
        OperatingSystem = [PSCustomObject]@{
            Name = if ($os) { $os.Caption } else { $null }
            Version = if ($os) { $os.Version } else { $null }
            DisplayVersion = if ($versionInfo.DisplayVersion) { $versionInfo.DisplayVersion } else { $versionInfo.ReleaseId }
            Edition = $versionInfo.EditionID
            BuildNumber = $versionInfo.CurrentBuildNumber
            UBR = $versionInfo.UBR
            Architecture = if ($os) { $os.OSArchitecture } else { $null }
            LastBootUpTimeUtc = if ($lastBoot) { $lastBoot.ToString('o') } else { $null }
            UptimeSeconds = if ($lastBoot) { [long][Math]::Floor(($collectedAt - $lastBoot).TotalSeconds) } else { $null }
        }
        Security = [PSCustomObject]@{
            AntivirusLookupStatus = $antivirusStatus
            AntivirusProducts = @(foreach ($product in $antivirus) {
                $definitionStatus = if ($null -eq $product.productState) { 'Unknown' } else {
                    switch ([int]$product.productState -band 0xff) {
                        0 { 'UpToDate' }
                        16 { 'OutOfDate' }
                        default { 'Unknown' }
                    }
                }
                [PSCustomObject]@{
                    Name = $product.displayName
                    DefinitionStatus = $definitionStatus
                }
            })
        }
        Office = Get-TroubleshootingOffice
        Hardware = [PSCustomObject]@{
            Manufacturer = if ($computerSystem) { $computerSystem.Manufacturer } else { $null }
            Model = if ($computerSystem) { $computerSystem.Model } else { $null }
            SerialNumber = if ($bios) { $bios.SerialNumber } else { $null }
            BiosManufacturer = if ($bios) { $bios.Manufacturer } else { $null }
            BiosVersion = if ($bios) { $bios.SMBIOSBIOSVersion } else { $null }
            Processors = @(foreach ($processor in $processors) {
                [PSCustomObject]@{ Name = $processor.Name; Cores = $processor.NumberOfCores; LogicalProcessors = $processor.NumberOfLogicalProcessors }
            })
            TotalMemoryBytes = if ($computerSystem) { $computerSystem.TotalPhysicalMemory } else { $null }
            FreeMemoryBytes = if ($os -and $null -ne $os.FreePhysicalMemory) { [long]$os.FreePhysicalMemory * 1KB } else { $null }
            VideoControllers = @(foreach ($video in $videoControllers) {
                [PSCustomObject]@{ Name = $video.Name }
            })
            Storage = @(foreach ($disk in $disks) {
                [PSCustomObject]@{
                    Drive = $disk.DeviceID
                    SizeBytes = $disk.Size
                    FreeBytes = $disk.FreeSpace
                    SizeGiB = if ($null -ne $disk.Size) { [math]::Round($disk.Size / 1GB, 2) } else { $null }
                    FreeGiB = if ($null -ne $disk.FreeSpace) { [math]::Round($disk.FreeSpace / 1GB, 2) } else { $null }
                }
            })
        }
        Errors = @($errors.ToArray())
    }
}

function Get-RegistryKeyIfPresent {
    param ([Parameter(Mandatory)][string]$Path)

    try {
        $key = Get-Item -LiteralPath $Path -ErrorAction Stop
        try {
            return $true
        }
        finally {
            if ($key -is [Microsoft.Win32.RegistryKey]) {
                $key.Close()
            }
        }
    }
    catch [System.Management.Automation.ItemNotFoundException] {
        return $false
    }
}

function Get-RegistrySubkeys {
    param ([Parameter(Mandatory)][string]$Path)

    Get-ChildItem -LiteralPath $Path -ErrorAction Stop | ForEach-Object {
        try {
            [PSCustomObject]@{ PSPath = $_.PSPath; PSChildName = $_.PSChildName }
        }
        finally {
            if ($_ -is [Microsoft.Win32.RegistryKey]) {
                $_.Close()
            }
        }
    }
}

function Resolve-TroubleshootingUserName {
    param ([Parameter(Mandatory)][string]$UserSid)

    try {
        $securityIdentifier = [System.Security.Principal.SecurityIdentifier]::new($UserSid)
        return $securityIdentifier.Translate([System.Security.Principal.NTAccount]).Value
    }
    catch [System.Security.Principal.IdentityNotMappedException] {
        return $null
    }
    catch [System.Management.Automation.MethodInvocationException] {
        return $null
    }
}

function Get-TroubleshootingProfileSize {
    param ([Parameter(Mandatory)][string]$Path)

    $sizeBytes = [long]0
    $fileCount = 0
    $directoryCount = 0
    $errorCount = 0

    if (-not (Test-Path -LiteralPath $Path -PathType Container)) {
        return [PSCustomObject]@{
            ProfileSizeBytes = 0
            ProfileSizeMB = 0
            SizeStatus = 'Missing'
            FileCount = 0
            DirectoryCount = 0
            SizeErrorCount = 0
        }
    }

    $directories = [System.Collections.Generic.Stack[string]]::new()
    $directories.Push($Path)
    while ($directories.Count -gt 0) {
        $directory = $directories.Pop()
        $directoryCount++

        try {
            foreach ($file in [System.IO.Directory]::EnumerateFiles($directory)) {
                $fileCount++
                try {
                    $sizeBytes += (Get-Item -LiteralPath $file -Force -ErrorAction Stop).Length
                }
                catch {
                    $errorCount++
                }
            }
        }
        catch {
            $errorCount++
        }

        try {
            foreach ($child in [System.IO.Directory]::EnumerateDirectories($directory)) {
                try {
                    $attributes = [System.IO.File]::GetAttributes($child)
                    if (($attributes -band [System.IO.FileAttributes]::ReparsePoint) -eq 0) {
                        $directories.Push($child)
                    }
                }
                catch {
                    $errorCount++
                }
            }
        }
        catch {
            $errorCount++
        }
    }

    [PSCustomObject]@{
        ProfileSizeBytes = $sizeBytes
        ProfileSizeMB = [math]::Round($sizeBytes / 1MB, 2)
        SizeStatus = if ($errorCount -eq 0) { 'Complete' } else { 'Partial' }
        FileCount = $fileCount
        DirectoryCount = $directoryCount
        SizeErrorCount = $errorCount
    }
}

function Get-TroubleshootingLogons {
    param ([Parameter(Mandatory)][AllowEmptyCollection()][hashtable]$ProfilesBySid)

    $logonsBySid = @{}
    $status = 'Available'
    $filter = "*[System[(EventID=4624)] and EventData[Data[@Name='LogonType']='2' or Data[@Name='LogonType']='10' or Data[@Name='LogonType']='11' or Data[@Name='LogonType']='12']]"

    try {
        Get-WinEvent -LogName Security -FilterXPath $filter -ErrorAction Stop | ForEach-Object {
            $event = $_
            $sid = $null
            $logonType = $null
            $xml = [xml]$event.ToXml()
            foreach ($data in $xml.Event.EventData.Data) {
                if ($data.Name -eq 'TargetUserSid') { $sid = $data.'#text' }
                elseif ($data.Name -eq 'LogonType') { $logonType = $data.'#text' }
            }

            if ($sid -and $ProfilesBySid.ContainsKey($sid) -and $logonType -in @('2', '10', '11', '12')) {
                if (-not $event.TimeCreated) {
                    throw "Security event 4624 for ${sid} has no timestamp."
                }
                $time = $event.TimeCreated.ToUniversalTime()
                if (-not $logonsBySid.ContainsKey($sid) -or $time -gt $logonsBySid[$sid].Time) {
                    $logonsBySid[$sid] = [PSCustomObject]@{ Time = $time; Type = [int]$logonType }
                }
            }
        }
    }
    catch {
        if ($_.FullyQualifiedErrorId -notlike 'NoMatchingEventsFound,*') {
            $logonsBySid = @{}
            $status = "Unavailable: $($_.Exception.Message)"
        }
    }

    [PSCustomObject]@{ Status = $status; LogonsBySid = $logonsBySid }
}

function Get-TroubleshootingProfiles {
    $profileList = 'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList'
    $profilesBySid = @{}
    $accountLookupStatus = 'Available'
    $accountsBySid = @{}

    try {
        foreach ($account in @(Get-CimInstance -ClassName Win32_UserAccount -ErrorAction Stop)) {
            $sid = [string]$account.SID
            if ($sid) {
                $accountsBySid[$sid] = [PSCustomObject]@{
                    Domain = $account.Domain
                    AccountName = $account.Name
                    FullName = $account.FullName
                    Description = $account.Description
                    Disabled = [bool]$account.Disabled
                    AccountLockedOut = [bool]$account.Lockout
                    PasswordRequired = [bool]$account.PasswordRequired
                    PasswordChangeable = [bool]$account.PasswordChangeable
                    LocalAccount = [bool]$account.LocalAccount
                    AccountStatus = $account.Status
                }
            }
        }
    }
    catch {
        $accountLookupStatus = "Unavailable: $($_.Exception.Message)"
    }

    foreach ($profile in Get-RegistrySubkeys -Path $profileList) {
        $sid = $profile.PSChildName
        if ($sid -notmatch '^S-1-(?:\d+-)+\d+$') {
            continue
        }

        $profileInfo = Get-ItemProperty -LiteralPath $profile.PSPath -ErrorAction Stop
        $profilePath = $null
        if ($profileInfo.ProfileImagePath) {
            $profilePath = [Environment]::ExpandEnvironmentVariables([string]$profileInfo.ProfileImagePath)
        }

        $userName = Resolve-TroubleshootingUserName -UserSid $sid
        $account = $accountsBySid[$sid]
        if (-not $userName -and $account) {
            $userName = if ($account.Domain) { "$($account.Domain)\$($account.AccountName)" } else { $account.AccountName }
        }
        if (-not $userName -and $profilePath) {
            $userName = Split-Path -Leaf -Path $profilePath
        }

        $accountType = 'Unknown'
        if ($sid -in @('S-1-5-18', 'S-1-5-19', 'S-1-5-20')) {
            $accountType = 'System'
        }
        elseif ($sid -match '^S-1-5-21-') {
            if ($account -and $account.LocalAccount) { $accountType = 'Local' }
            elseif ($userName -match '^AzureAD\\') { $accountType = 'Microsoft Entra/Azure AD' }
            elseif ($userName -match '^MicrosoftAccount\\') { $accountType = 'Microsoft Account' }
            elseif ($account) { $accountType = 'Domain' }
            elseif ($profilePath -and (Split-Path -Leaf $profilePath) -match '\.azuread') { $accountType = 'Microsoft Entra/Azure AD' }
            else { $accountType = 'Local or domain' }
        }
        elseif ($sid -match '^S-1-5-') {
            $accountType = 'Built-in or well-known'
        }

        $profileExists = $false
        $size = [PSCustomObject]@{}
        if ($profilePath) {
            $profileExists = Test-Path -LiteralPath $profilePath -PathType Container
            $size = Get-TroubleshootingProfileSize -Path $profilePath
        }
        else {
            $size = [PSCustomObject]@{
                ProfileSizeBytes = 0
                ProfileSizeMB = 0
                SizeStatus = 'No profile path'
                FileCount = 0
                DirectoryCount = 0
                SizeErrorCount = 0
            }
        }

        $profilesBySid[$sid] = [PSCustomObject]@{
            SID = $sid
            UserName = $userName
            AccountType = $accountType
            Domain = if ($account) { $account.Domain } else { $null }
            FullName = if ($account) { $account.FullName } else { $null }
            Description = if ($account) { $account.Description } else { $null }
            Disabled = if ($account) { $account.Disabled } else { $null }
            AccountLockedOut = if ($account) { $account.AccountLockedOut } else { $null }
            PasswordRequired = if ($account) { $account.PasswordRequired } else { $null }
            PasswordChangeable = if ($account) { $account.PasswordChangeable } else { $null }
            LocalAccount = if ($account) { $account.LocalAccount } else { $null }
            AccountStatus = if ($account) { $account.AccountStatus } else { $null }
            ProfilePath = $profilePath
            ProfileExists = $profileExists
            ProfileLoaded = [bool](Get-RegistryKeyIfPresent -Path "Registry::HKEY_USERS\$sid")
            ProfileSizeBytes = $size.ProfileSizeBytes
            ProfileSizeMB = $size.ProfileSizeMB
            SizeStatus = $size.SizeStatus
            FileCount = $size.FileCount
            DirectoryCount = $size.DirectoryCount
            SizeErrorCount = $size.SizeErrorCount
            ProfileState = $profileInfo.State
            ProfileStateFlags = $profileInfo.Flags
            ProfileLoadCount = $profileInfo.RefCount
            CentralProfile = $profileInfo.CentralProfile
            HasFullProfile = $profileInfo.FullProfile
        }
    }

    foreach ($sid in $accountsBySid.Keys) {
        if ($profilesBySid.ContainsKey($sid)) {
            continue
        }

        $account = $accountsBySid[$sid]
        $userName = if ($account.Domain) { "$($account.Domain)\$($account.AccountName)" } else { $account.AccountName }
        $profilesBySid[$sid] = [PSCustomObject]@{
            SID = $sid
            UserName = $userName
            AccountType = if ($account.LocalAccount) { 'Local' } else { 'Domain' }
            Domain = $account.Domain
            FullName = $account.FullName
            Description = $account.Description
            Disabled = $account.Disabled
            AccountLockedOut = $account.AccountLockedOut
            PasswordRequired = $account.PasswordRequired
            PasswordChangeable = $account.PasswordChangeable
            LocalAccount = $account.LocalAccount
            AccountStatus = $account.AccountStatus
            ProfilePath = $null
            ProfileExists = $false
            ProfileLoaded = [bool](Get-RegistryKeyIfPresent -Path "Registry::HKEY_USERS\$sid")
            ProfileSizeBytes = 0
            ProfileSizeMB = 0
            SizeStatus = 'Not applicable'
            FileCount = 0
            DirectoryCount = 0
            SizeErrorCount = 0
            ProfileState = $null
            ProfileStateFlags = $null
            ProfileLoadCount = $null
            CentralProfile = $null
            HasFullProfile = $null
        }
    }

    $logons = Get-TroubleshootingLogons -ProfilesBySid $profilesBySid
    foreach ($sid in $profilesBySid.Keys) {
        $logon = $logons.LogonsBySid[$sid]
        $profilesBySid[$sid] | Add-Member -NotePropertyName LastLogonUtc -NotePropertyValue $(if ($logon) { $logon.Time.ToString('o') } else { $null })
        $profilesBySid[$sid] | Add-Member -NotePropertyName LastLogonType -NotePropertyValue $(if ($logon) { $logon.Type } else { $null })
    }

    [PSCustomObject]@{
        SchemaVersion = 1
        ComputerName = $env:COMPUTERNAME
        CollectedAtUtc = [DateTime]::UtcNow.ToString('o')
        AccountLookupStatus = $accountLookupStatus
        LastLogonLookupStatus = $logons.Status
        Profiles = @($profilesBySid.Values)
    }
}

function Get-UninstallRegistryEntries {
    param (
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$Scope,
        [string]$UserSid,
        [string]$UserName,
        [string]$RegistryRoot = $Path
    )

    if ($Path -notmatch '^Registry::HKEY_(LOCAL_MACHINE|USERS|CURRENT_USER)\\(.+)$') {
        throw "Unsupported registry path: $Path"
    }
    $hive = switch ($Matches[1]) {
        'LOCAL_MACHINE' { [Microsoft.Win32.RegistryHive]::LocalMachine }
        'USERS' { [Microsoft.Win32.RegistryHive]::Users }
        'CURRENT_USER' { [Microsoft.Win32.RegistryHive]::CurrentUser }
    }
    $subkeyPath = $Matches[2]
    $baseKey = [Microsoft.Win32.RegistryKey]::OpenBaseKey($hive, [Microsoft.Win32.RegistryView]::Default)
    try {
        $uninstallKey = $baseKey.OpenSubKey($subkeyPath)
        if ($null -eq $uninstallKey) {
            return
        }
        try {
            foreach ($name in $uninstallKey.GetSubKeyNames()) {
                $entry = $uninstallKey.OpenSubKey($name)
                if ($null -eq $entry) {
                    throw "Registry key disappeared while reading: $Path\$name"
                }
                try {
                    $displayName = $entry.GetValue('DisplayName')
                    if (-not $displayName) {
                        continue
                    }

                    [PSCustomObject]@{
                        DisplayName    = $displayName
                        DisplayVersion = $entry.GetValue('DisplayVersion')
                        Publisher      = $entry.GetValue('Publisher')
                        InstallDate    = $entry.GetValue('InstallDate')
                        Scope          = $Scope
                        UserSid        = $UserSid
                        UserName       = $UserName
                        RegistryPath   = "$RegistryRoot\$name"
                    }
                }
                finally {
                    $entry.Dispose()
                }
            }
        }
        finally {
            $uninstallKey.Dispose()
        }
    }
    finally {
        $baseKey.Dispose()
    }
}

function Get-TroubleshootingApplications {
    $uninstallKey = 'Software\Microsoft\Windows\CurrentVersion\Uninstall'
    $uninstallKey32 = 'Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall'

    Get-UninstallRegistryEntries -Path "Registry::HKEY_LOCAL_MACHINE\$uninstallKey" -Scope 'Computer'
    if ([Environment]::Is64BitOperatingSystem) {
        Get-UninstallRegistryEntries -Path "Registry::HKEY_LOCAL_MACHINE\$uninstallKey32" -Scope 'Computer'
    }

    $profileList = 'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList'
    foreach ($profile in Get-RegistrySubkeys -Path $profileList) {
        $sid = $profile.PSChildName
        if ($sid -notmatch '^S-1-(?:\d+-)+\d+$' -or $sid -in @('S-1-5-18', 'S-1-5-19', 'S-1-5-20')) {
            continue
        }

        $userName = Resolve-TroubleshootingUserName -UserSid $sid
        $userRoot = "Registry::HKEY_USERS\$sid"
        $loadedByScript = $false
        if (-not (Get-RegistryKeyIfPresent -Path $userRoot)) {
            $profileInfo = Get-ItemProperty -LiteralPath $profile.PSPath -ErrorAction Stop
            if (-not $profileInfo.ProfileImagePath) {
                throw "ProfileImagePath is missing for profile $sid."
            }

            $profilePath = [Environment]::ExpandEnvironmentVariables($profileInfo.ProfileImagePath)
            if (-not $userName) {
                $userName = Split-Path -Leaf -Path $profilePath
            }
            $hivePath = Join-Path -Path $profilePath -ChildPath 'NTUSER.DAT'
            $mountName = "Troubleshooting_$([guid]::NewGuid().ToString('N'))"
            $regOutput = & reg.exe load "HKU\$mountName" $hivePath 2>&1
            if ($LASTEXITCODE -ne 0) {
                Write-Warning "Skipping profile ${sid}: could not load registry hive: $($regOutput -join ' ')"
                continue
            }
            $loadedByScript = $true
            $userRoot = "Registry::HKEY_USERS\$mountName"
        }

        try {
            Get-UninstallRegistryEntries -Path "$userRoot\$uninstallKey" -Scope 'User' -UserSid $sid -UserName $userName -RegistryRoot "HKEY_USERS\$sid\$uninstallKey"
            if ([Environment]::Is64BitOperatingSystem) {
                Get-UninstallRegistryEntries -Path "$userRoot\$uninstallKey32" -Scope 'User' -UserSid $sid -UserName $userName -RegistryRoot "HKEY_USERS\$sid\$uninstallKey32"
            }
        }
        finally {
            if ($loadedByScript) {
                $regOutput = & reg.exe unload "HKU\$mountName" 2>&1
                if ($LASTEXITCODE -ne 0) {
                    Write-Warning "Could not unload registry hive HKU\$mountName for profile ${sid}: $($regOutput -join ' ')"
                }
            }
        }
    }
}

function New-TroubleshootingArchive {
    param (
        [Parameter(Mandatory)][string]$OutputDirectory,
        [string]$PolicyUser
    )

    $outputFolder = Get-Item -LiteralPath $OutputDirectory -ErrorAction Stop
    if (-not $outputFolder.PSIsContainer) {
        throw "OutputDirectory must be an existing directory: $OutputDirectory"
    }

    $id = [guid]::NewGuid().ToString('N')
    $archivePath = Join-Path $outputFolder.FullName "Troubleshooting_$($env:COMPUTERNAME)_$id.zip"
    $tempDirectory = Join-Path ([System.IO.Path]::GetTempPath()) "Troubleshooting_$id"
    $applicationsPath = Join-Path $tempDirectory 'Applications.json'
    $profilesPath = Join-Path $tempDirectory 'Profiles.json'
    $wifiPath = Join-Path $tempDirectory 'Wifi.json'
    $updatesPath = Join-Path $tempDirectory 'WindowsUpdates.json'
    $commonPath = Join-Path $tempDirectory 'Common.json'
    $driversPath = Join-Path $tempDirectory 'Drivers.json'
    $firewallPath = Join-Path $tempDirectory 'Firewall.json'
    $groupPolicyPath = Join-Path $tempDirectory 'GroupPolicy.json'
    $computerPolicyPath = Join-Path $tempDirectory 'GroupPolicyComputer.html'
    $userPolicyPath = Join-Path $tempDirectory 'GroupPolicyUser.html'
    $tempArchivePath = Join-Path $tempDirectory 'report.zip'

    try {
        Write-Progress -Activity 'Collecting troubleshooting information' -Status 'Applications (1/9)'
        $applications = @(Get-TroubleshootingApplications)
        Write-Progress -Activity 'Collecting troubleshooting information' -Status 'User profiles and profile sizes (2/9)'
        $profiles = Get-TroubleshootingProfiles
        Write-Progress -Activity 'Collecting troubleshooting information' -Status 'Wi-Fi (3/9)'
        $wifi = Get-TroubleshootingWifi
        Write-Progress -Activity 'Collecting troubleshooting information' -Status 'Windows Update (4/9)'
        $updates = Get-TroubleshootingWindowsUpdates
        Write-Progress -Activity 'Collecting troubleshooting information' -Status 'Computer information (5/9)'
        $common = Get-TroubleshootingCommon
        Write-Progress -Activity 'Collecting troubleshooting information' -Status 'Devices and drivers (6/9)'
        $drivers = Get-TroubleshootingDrivers
        Write-Progress -Activity 'Collecting troubleshooting information' -Status 'Firewall (7/9)'
        $firewall = Get-TroubleshootingFirewall
        Write-Progress -Activity 'Collecting troubleshooting information' -Status 'Group Policy (8/9)'
        $null = New-Item -ItemType Directory -Path $tempDirectory -ErrorAction Stop
        $groupPolicy = Get-TroubleshootingGroupPolicy -Directory $tempDirectory -PolicyUser $PolicyUser
        Write-Progress -Activity 'Collecting troubleshooting information' -Status 'Creating ZIP archive (9/9)'
        $applicationsReport = [PSCustomObject]@{
            SchemaVersion  = 1
            ComputerName   = $env:COMPUTERNAME
            CollectedAtUtc = [DateTime]::UtcNow.ToString('o')
            Applications   = $applications
        }

        $applicationsReport | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $applicationsPath -Encoding UTF8 -ErrorAction Stop
        $profiles | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $profilesPath -Encoding UTF8 -ErrorAction Stop
        $wifi | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $wifiPath -Encoding UTF8 -ErrorAction Stop
        $updates | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $updatesPath -Encoding UTF8 -ErrorAction Stop
        $common | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $commonPath -Encoding UTF8 -ErrorAction Stop
        $drivers | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $driversPath -Encoding UTF8 -ErrorAction Stop
        $firewall | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $firewallPath -Encoding UTF8 -ErrorAction Stop
        $groupPolicy | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $groupPolicyPath -Encoding UTF8 -ErrorAction Stop
        $archiveFiles = @($applicationsPath, $profilesPath, $wifiPath, $updatesPath, $commonPath, $driversPath, $firewallPath, $groupPolicyPath)
        if ($groupPolicy.Computer.Status -eq 'Available') { $archiveFiles += $computerPolicyPath }
        if ($groupPolicy.User.Status -eq 'Available') { $archiveFiles += $userPolicyPath }
        Compress-Archive -LiteralPath $archiveFiles -DestinationPath $tempArchivePath -ErrorAction Stop
        Move-Item -LiteralPath $tempArchivePath -Destination $archivePath -ErrorAction Stop
        Get-Item -LiteralPath $archivePath -ErrorAction Stop
    }
    finally {
        Write-Progress -Activity 'Collecting troubleshooting information' -Completed
        if (Test-Path -LiteralPath $applicationsPath) {
            Remove-Item -LiteralPath $applicationsPath -ErrorAction Stop
        }
        if (Test-Path -LiteralPath $profilesPath) {
            Remove-Item -LiteralPath $profilesPath -ErrorAction Stop
        }
        if (Test-Path -LiteralPath $wifiPath) {
            Remove-Item -LiteralPath $wifiPath -ErrorAction Stop
        }
        if (Test-Path -LiteralPath $updatesPath) {
            Remove-Item -LiteralPath $updatesPath -ErrorAction Stop
        }
        if (Test-Path -LiteralPath $commonPath) {
            Remove-Item -LiteralPath $commonPath -ErrorAction Stop
        }
        if (Test-Path -LiteralPath $driversPath) {
            Remove-Item -LiteralPath $driversPath -ErrorAction Stop
        }
        if (Test-Path -LiteralPath $firewallPath) {
            Remove-Item -LiteralPath $firewallPath -ErrorAction Stop
        }
        if (Test-Path -LiteralPath $groupPolicyPath) {
            Remove-Item -LiteralPath $groupPolicyPath -ErrorAction Stop
        }
        if (Test-Path -LiteralPath $computerPolicyPath) {
            Remove-Item -LiteralPath $computerPolicyPath -ErrorAction Stop
        }
        if (Test-Path -LiteralPath $userPolicyPath) {
            Remove-Item -LiteralPath $userPolicyPath -ErrorAction Stop
        }
        if (Test-Path -LiteralPath $tempArchivePath) {
            Remove-Item -LiteralPath $tempArchivePath -ErrorAction Stop
        }
        if (Test-Path -LiteralPath $tempDirectory) {
            Remove-Item -LiteralPath $tempDirectory -ErrorAction Stop
        }
    }
}
