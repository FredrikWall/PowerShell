BeforeAll {
    Add-Type -AssemblyName System.IO.Compression
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $scriptPath = Join-Path $PSScriptRoot '..\New-TroubleshootingReport.ps1'

    function New-TestReportArchive {
        param ([string]$Path, [System.Collections.IDictionary]$Entries)
        $zip = [System.IO.Compression.ZipFile]::Open($Path, [System.IO.Compression.ZipArchiveMode]::Create)
        try {
            foreach ($name in $Entries.Keys) {
                $entry = $zip.CreateEntry($name)
                $writer = [System.IO.StreamWriter]::new($entry.Open(), [System.Text.UTF8Encoding]::new($false))
                try { $writer.Write([string]$Entries[$name]) }
                finally { $writer.Dispose() }
            }
        }
        finally { $zip.Dispose() }
    }

    function ConvertTo-TestJson {
        param ($Object)
        ConvertTo-Json -InputObject $Object -Depth 15 -Compress
    }
}

Describe 'New-TroubleshootingReport' {
    BeforeEach {
        $archivePath = Join-Path $TestDrive "$([guid]::NewGuid().ToString('N')).zip"
        $entries = [ordered]@{
            'Common.json' = ConvertTo-TestJson @{
                SchemaVersion = 1; ComputerName = '<script>alert(1)</script>'; CollectedAtUtc = '2026-01-01T10:00:00Z'
                PartOfDomain = $true; Domain = 'contoso.example'; Errors = @()
                OperatingSystem = @{ Name = 'Windows 11'; Version = '10.0'; DisplayVersion = '24H2'; Edition = 'Professional' }
                Hardware = @{ Manufacturer = 'Vendor'; Model = 'Model'; Storage = @(@{ Drive = 'C:'; SizeGiB = 100; FreeGiB = 25 }); Processors = @(); VideoControllers = @() }
                Security = @{ AntivirusLookupStatus = 'Available'; AntivirusProducts = @(@{ Name = 'AV'; DefinitionStatus = 'OutOfDate' }) }
                NetworkAdapters = @(@{ Name = 'Ethernet'; IpAddresses = @('192.0.2.1'); MacAddress = '00-11' })
                Office = @{ LookupStatus = 'Detected'; Products = 'O365ProPlusRetail'; Version = '16.0.1'; UpdateChannel = 'Monthly Enterprise Channel'; UpdateChannelRaw = 'http://example.test/channel' }
            }
            'Applications.json' = ConvertTo-TestJson @{ SchemaVersion = 1; Applications = @(@{ DisplayName = 'App & One'; Scope = 'Computer'; DisplayVersion = '2.0' }) }
            'Profiles.json' = ConvertTo-TestJson @{ SchemaVersion = 1; AccountLookupStatus = 'Available'; LastLogonLookupStatus = 'Available'; Profiles = @(@{ UserName = 'PC\Admin'; SID = 'S-1-5-21-1'; LastLogonUtc = '2026-01-02T00:00:00Z'; Disabled = $false }) }
            'Wifi.json' = ConvertTo-TestJson @{ SchemaVersion = 1; Errors = @(); Interfaces = @(@{ InterfaceName = 'Wi-Fi'; State = 'Connected'; ConnectedSsid = 'Office'; SignalPercent = 80; Profiles = @() }) }
            'WindowsUpdates.json' = ConvertTo-TestJson @{ SchemaVersion = 1; Errors = @(); RebootIndicators = @{ WindowsUpdate = $true; ComponentBasedServicing = $false }; LastSuccess = @{ Install = @{ LastSuccessTime = '2026-02-01' } }; Services = @(); RecentHistory = @(@{ Title = 'Update'; Result = 'Failed' }) }
            'Drivers.json' = ConvertTo-TestJson @{ SchemaVersion = 1; Errors = @(); DeviceLookupStatus = 'Available'; DriverLookupStatus = 'Available'; Devices = @(@{ Name = 'Device'; InstanceId = 'PCI\TEST'; ProblemCode = 28; MissingDriver = $true; Drivers = @(@{ Version = '1.2'; Date = '2020-01-01'; AgeDays = 2192 }) }) }
            'Firewall.json' = ConvertTo-TestJson @{ SchemaVersion = 1; Errors = @(); RuleLookupStatus = 'Available'; Stores = @(@{ Store = 'ActiveStore'; Status = 'Available'; Profiles = @(@{ Name = 'Domain'; Enabled = 'True' }) }, @{ Store = 'RSOP'; Status = 'NoData'; Profiles = @() }); Rules = @(@{ Name = 'rule1'; DisplayName = 'Rule & one'; PolicyStoreSourceType = 'GroupPolicy'; PolicyStoreSource = 'contoso\policy' }) }
            'GroupPolicy.json' = ConvertTo-TestJson @{ SchemaVersion = 1; PolicyUser = 'CONTOSO\User'; Computer = @{ Status = 'Available'; Report = 'GroupPolicyComputer.html' }; User = @{ Status = 'Unavailable'; Error = 'No policy data' } }
            'GroupPolicyComputer.html' = '<html>computer report</html>'
        }
    }

    It 'shows Office and firewall details in Swedish and English without changing the ZIP' -TestCases @(
        @{ Language = 'sv'; Heading = 'Brandvägg'; Channel = 'Rapporterad uppdateringskanal' }
        @{ Language = 'en'; Heading = 'Firewall'; Channel = 'Reported update channel' }
    ) {
        param ($Language, $Heading, $Channel)
        New-TestReportArchive -Path $archivePath -Entries $entries
        $hashBefore = (Get-FileHash -LiteralPath $archivePath).Hash
        $file = & $scriptPath -ArchivePath $archivePath -Offline -Language $Language
        $html = Get-Content -LiteralPath $file.FullName -Raw -Encoding UTF8
        $html | Should -Match $Heading
        $html | Should -Match $Channel
        $html | Should -Match 'Monthly Enterprise Channel'
        $html | Should -Match 'Rule &amp; one'
        $html | Should -Match 'GroupPolicy'
        $html | Should -Match 'contoso\\policy'
        $html | Should -Match 'NoData'
        (Get-FileHash -LiteralPath $archivePath).Hash | Should -Be $hashBefore
    }

    It 'reports missing firewall data from older archives rather than treating it as healthy' {
        $entries.Remove('Firewall.json')
        New-TestReportArchive -Path $archivePath -Entries $entries
        $file = & $scriptPath -ArchivePath $archivePath -Offline
        $html = [System.Net.WebUtility]::HtmlDecode((Get-Content -LiteralPath $file.FullName -Raw -Encoding UTF8))
        $html | Should -Match 'Firewall.json saknas'
    }

    It 'displays the exact Office version and original build from an existing ZIP' -TestCases @(
        @{ Language = 'sv'; Label = 'Office-version \(Microsoft 365 Apps\)' }
        @{ Language = 'en'; Label = 'Office version \(Microsoft 365 Apps\)' }
    ) {
        param ($Language, $Label)
        $common = $entries['Common.json'] | ConvertFrom-Json
        $common.Office.Version = '16.0.20625.20206'
        $entries['Common.json'] = ConvertTo-TestJson $common
        Mock Invoke-WebRequest {
            [PSCustomObject]@{ Content = '<table><tr><th>Year</th><th>Release Date</th><th>Current Channel</th></tr><tr><td>2026</td><td>December 8</td><td><a href="release">Version 2611 (Build 20625.20206)</a></td></tr></table>' }
        }
        New-TestReportArchive -Path $archivePath -Entries $entries
        $before = (Get-FileHash -LiteralPath $archivePath).Hash
        $file = & $scriptPath -ArchivePath $archivePath -Language $Language
        $html = [System.Net.WebUtility]::HtmlDecode((Get-Content -LiteralPath $file.FullName -Raw -Encoding UTF8))
        $html | Should -Match "$Label</td><td>2611</td>"
        $html | Should -Match '16\.0\.20625\.20206'
        $html | Should -Match 'update-history-microsoft365-apps-by-date'
        (Get-FileHash -LiteralPath $archivePath).Hash | Should -Be $before
    }

    It 'keeps the Office build and explains an unavailable version lookup' {
        $common = $entries['Common.json'] | ConvertFrom-Json
        $common.Office.Version = '16.0.20625.20206'
        $entries['Common.json'] = ConvertTo-TestJson $common
        Mock Invoke-WebRequest { throw 'Network unavailable' }
        New-TestReportArchive -Path $archivePath -Entries $entries
        $file = & $scriptPath -ArchivePath $archivePath -Language en
        $html = [System.Net.WebUtility]::HtmlDecode((Get-Content -LiteralPath $file.FullName -Raw -Encoding UTF8))
        $html | Should -Match 'Office version lookup failed: Network unavailable'
        $html | Should -Match '16\.0\.20625\.20206'
    }

    It 'summarizes each report, preserves source limitations and escapes HTML' {
        New-TestReportArchive -Path $archivePath -Entries $entries
        $file = & $scriptPath -ArchivePath $archivePath
        $file.FullName | Should -Be ([System.IO.Path]::ChangeExtension($archivePath, '.html'))
        $html = Get-Content -LiteralPath $file.FullName -Raw -Encoding UTF8
        $html | Should -Match '&lt;script&gt;alert\(1\)&lt;/script&gt;'
        $html | Should -Not -Match '<script>alert'
        $html | Should -Match 'App &amp; One'
        $html = [System.Net.WebUtility]::HtmlDecode($html)
        $html | Should -Match 'inaktuella: AV'
        $html | Should -Match 'saknad drivrutin \(kod 28\)'
        $html | Should -Match 'PCI\\TEST'
        $html | Should -Match '2020-01-01'
        $html | Should -Match 'PC\\Admin'
        $html | Should -Match '2026-01-02'
        $html | Should -Match 'Office'
        $html | Should -Match 'No policy data'
        $html | Should -Match 'GroupPolicyComputer.html'
        $html | Should -Match 'historiken har fel eller har avbrutits'
        $html | Should -Match 'väntande omstart'
        $html | Should -Match '2026-02-01'
    }

    It 'sorts application names in Swedish alphabetical order without removing duplicates' {
        $entries['Applications.json'] = ConvertTo-TestJson @{
            SchemaVersion = 1
            Applications = @(
                @{ DisplayName = 'Örn'; DisplayVersion = '1' }
                @{ DisplayName = 'zebra'; DisplayVersion = '2' }
                @{ DisplayName = 'Äpple'; DisplayVersion = '3' }
                @{ DisplayName = 'Alpha & Co'; DisplayVersion = '4' }
                @{ DisplayName = 'Åska'; DisplayVersion = '5' }
                @{ DisplayName = 'Alpha & Co'; DisplayVersion = '6' }
            )
        }
        New-TestReportArchive -Path $archivePath -Entries $entries
        $hashBefore = (Get-FileHash -LiteralPath $archivePath).Hash
        $file = & $scriptPath -ArchivePath $archivePath -Offline
        $html = Get-Content -LiteralPath $file.FullName -Raw -Encoding UTF8
        $section = [regex]::Match($html, '(?s)<section id="applications">.*?</section>').Value
        $names = @([regex]::Matches($section, '<tbody>.*?</tbody>')[0].Value | ForEach-Object {
            [regex]::Matches($_, '<tr><td>(.*?)</td>') | ForEach-Object { [System.Net.WebUtility]::HtmlDecode($_.Groups[1].Value) }
        })
        $names.Count | Should -Be 6
        $names -join '|' | Should -Be 'Alpha & Co|Alpha & Co|zebra|Åska|Äpple|Örn'
        $section | Should -Match 'Registrerade programposter: <strong>6</strong>'
        $section | Should -Match 'Alpha &amp; Co'
        (Get-FileHash -LiteralPath $archivePath).Hash | Should -Be $hashBefore
    }

    It 'marks missing, malformed and unsupported reports instead of claiming healthy results' {
        $entries.Remove('Wifi.json')
        $entries['Drivers.json'] = '{bad json'
        $entries['Profiles.json'] = '{"SchemaVersion":2,"Profiles":[]}'
        New-TestReportArchive -Path $archivePath -Entries $entries
        $file = & $scriptPath -ArchivePath $archivePath
        $html = [System.Net.WebUtility]::HtmlDecode((Get-Content -LiteralPath $file.FullName -Raw -Encoding UTF8))
        $html | Should -Match 'Wifi.json saknas'
        $html | Should -Match 'Kunde inte läsa Drivers.json'
        $html | Should -Match 'Kunde inte läsa Profiles.json'
        $html | Should -Not -Match 'Inga markerade avvikelser'
    }

    It 'reports inconsistent policy files and unavailable lookups' {
        $entries.Remove('GroupPolicyComputer.html')
        $entries['Drivers.json'] = ConvertTo-TestJson @{ SchemaVersion = 1; Devices = @(); DeviceLookupStatus = 'Unavailable'; DriverLookupStatus = 'Unavailable'; Errors = @('Access denied') }
        New-TestReportArchive -Path $archivePath -Entries $entries
        $file = & $scriptPath -ArchivePath $archivePath
        $html = [System.Net.WebUtility]::HtmlDecode((Get-Content -LiteralPath $file.FullName -Raw -Encoding UTF8))
        $html | Should -Match 'HTML-rapporten saknas'
        $html | Should -Match 'Drivrutiner: Access denied'
        $html | Should -Match 'Enhetsinsamling: Unavailable'
    }

    It 'shows the release lookup and prefers UTC Automatic Updates results over old registry values' {
        Mock Invoke-WebRequest {
            [PSCustomObject]@{ Content = '<table><tr><th>Update type</th><th>Availability date</th><th>Build</th><th>KB article</th></tr><tr><td>2026-11 B</td><td>2026-11-10</td><td>26200.9974</td><td>KB5132061</td></tr></table>' }
        }
        $common = $entries['Common.json'] | ConvertFrom-Json
        $common.OperatingSystem | Add-Member -NotePropertyName BuildNumber -NotePropertyValue '26200'
        $common.OperatingSystem | Add-Member -NotePropertyName UBR -NotePropertyValue 9974
        $entries['Common.json'] = ConvertTo-TestJson $common
        $update = $entries['WindowsUpdates.json'] | ConvertFrom-Json
        $update | Add-Member -NotePropertyName AutomaticResults -NotePropertyValue ([PSCustomObject]@{
            LastSearchSuccessUtc = '2026-12-13T20:10:26.0000000Z'
            LastSearchSuccessLocal = '2026-12-13 21:10:26 +01:00'
            LastInstallationSuccessUtc = '2026-12-13T19:58:52.0000000Z'
        })
        $entries['WindowsUpdates.json'] = ConvertTo-TestJson $update
        New-TestReportArchive -Path $archivePath -Entries $entries
        $file = & $scriptPath -ArchivePath $archivePath
        $text = [System.Net.WebUtility]::HtmlDecode((Get-Content -LiteralPath $file.FullName -Raw -Encoding UTF8))
        $text | Should -Match 'november 2026 \(KB5132061, 2026-11 B\)'
        $text | Should -Match '2026-12-13 20:10'
        $text | Should -Match '2026-12-13 21:10 \(UTC: 2026-12-13 20:10\)'
        $text | Should -Not -Match '2026-12-13T20:10:26'
        $text | Should -Match 'Automatic Updates \(lokal tid och UTC\)'
        $text | Should -Not -Match '2026-02-01'
    }

    It 'only shows a download row when a download timestamp is available in <Language>' -TestCases @(
        @{ Language = 'sv'; DownloadLabel = 'Nedladdning'; SearchLabel = 'Sökning'; SourceLabel = 'Äldre registervärde' }
        @{ Language = 'en'; DownloadLabel = 'Download'; SearchLabel = 'Search'; SourceLabel = 'Legacy registry value' }
    ) {
        param ($Language, $DownloadLabel, $SearchLabel, $SourceLabel)
        $updates = $entries['WindowsUpdates.json'] | ConvertFrom-Json
        $updates.LastSuccess | Add-Member -NotePropertyName Download -NotePropertyValue ([PSCustomObject]@{ LastSuccessTime = ' ' })
        $entries['WindowsUpdates.json'] = ConvertTo-TestJson $updates
        New-TestReportArchive -Path $archivePath -Entries $entries
        $file = & $scriptPath -ArchivePath $archivePath -Language $Language -Offline
        $text = [System.Net.WebUtility]::HtmlDecode((Get-Content -LiteralPath $file.FullName -Raw -Encoding UTF8))
        $text | Should -Not -Match "<td>$DownloadLabel</td>"
        $text | Should -Match "<td>$SearchLabel</td>"
        $text | Should -Match '<td>Installation</td>'

        $updates.LastSuccess.Download.LastSuccessTime = '2026-02-02T03:04:05Z'
        $entries['WindowsUpdates.json'] = ConvertTo-TestJson $updates
        $archiveWithDownload = Join-Path $TestDrive "$([guid]::NewGuid().ToString('N')).zip"
        New-TestReportArchive -Path $archiveWithDownload -Entries $entries
        $file = & $scriptPath -ArchivePath $archiveWithDownload -Language $Language -Offline
        $text = [System.Net.WebUtility]::HtmlDecode((Get-Content -LiteralPath $file.FullName -Raw -Encoding UTF8))
        $text | Should -Match "<td>$DownloadLabel</td><td>2026-02-02 03:04</td><td>$SourceLabel</td>"
    }

    It 'formats timestamps without changing offsets or date-like text in other fields' {
        $entries['Common.json'] = $entries['Common.json'] -replace '2026-01-01T10:00:00Z', '2026-01-01T10:00:39.1234567Z'
        $entries['WindowsUpdates.json'] = ConvertTo-TestJson @{
            SchemaVersion = 1; Errors = @(); RebootIndicators = @{}; Services = @(); LastSuccess = @{}
            RecentHistory = @(@{ Title = '2026-03-05T03:04:59Z'; Date = '2026-03-05T03:04:59.1234567+09:00'; Result = 'Succeeded' })
        }
        New-TestReportArchive -Path $archivePath -Entries $entries
        $hashBefore = (Get-FileHash -LiteralPath $archivePath).Hash
        $file = & $scriptPath -ArchivePath $archivePath -Offline
        $text = [System.Net.WebUtility]::HtmlDecode((Get-Content -LiteralPath $file.FullName -Raw -Encoding UTF8))
        $text | Should -Match '2026-01-01 10:00'
        $text | Should -Match '2026-01-02 00:00'
        $text | Should -Match '2026-03-05 03:04'
        $text | Should -Not -Match '2026-03-05T03:04:59\.1234567\+09:00'
        $text | Should -Match '2026-03-05T03:04:59Z'
        $text | Should -Match '2020-01-01'
        (Get-FileHash -LiteralPath $archivePath).Hash | Should -Be $hashBefore
    }

    It 'displays uptime in whole days, hours and minutes for <Case>' -TestCases @(
        @{ Case = 'multiple units'; Seconds = 183959; Expected = '2 dagar, 3 timmar, 5 minuter' }
        @{ Case = 'singular units'; Seconds = 90060; Expected = '1 dag, 1 timme, 1 minut' }
        @{ Case = 'less than one minute'; Seconds = 59; Expected = '0 dagar, 0 timmar, 0 minuter' }
        @{ Case = 'negative duration'; Seconds = -123; Expected = 'Ogiltig drifttid: -123 sekunder' }
        @{ Case = 'missing duration'; Seconds = $null; Expected = 'Ej tillgängligt' }
    ) {
        param ($Seconds, $Expected)
        $common = $entries['Common.json'] | ConvertFrom-Json
        $common.OperatingSystem | Add-Member -NotePropertyName UptimeSeconds -NotePropertyValue $Seconds
        $entries['Common.json'] = ConvertTo-TestJson $common
        New-TestReportArchive -Path $archivePath -Entries $entries
        $hashBefore = (Get-FileHash -LiteralPath $archivePath).Hash
        $file = & $scriptPath -ArchivePath $archivePath -Offline
        $text = [System.Net.WebUtility]::HtmlDecode((Get-Content -LiteralPath $file.FullName -Raw -Encoding UTF8))
        $text | Should -Match ('<td>Drifttid</td><td>' + [regex]::Escape($Expected) + '</td>')
        (Get-FileHash -LiteralPath $archivePath).Hash | Should -Be $hashBefore
    }

    It 'flags update age using calendar months at collection: <Case>' -TestCases @(
        @{ Case = 'two calendar months'; Release = '2026-10-31'; Collected = '2026-12-01T10:00:00Z'; Warn = $true; Assessable = $true }
        @{ Case = 'one calendar month'; Release = '2026-11-01'; Collected = '2026-12-31T10:00:00Z'; Warn = $false; Assessable = $true }
        @{ Case = 'across year boundary'; Release = '2025-11-30'; Collected = '2026-01-01T10:00:00Z'; Warn = $true; Assessable = $true }
        @{ Case = 'future release'; Release = '2026-12-31'; Collected = '2026-12-01T10:00:00Z'; Warn = $false; Assessable = $false }
        @{ Case = 'missing collection time'; Release = '2026-10-31'; Collected = ''; Warn = $false; Assessable = $false }
    ) {
        param ($Release, $Collected, $Warn, $Assessable)
        $fakeReleaseHtml = '<table><tr><th>Update type</th><th>Availability date</th><th>Build</th><th>KB article</th></tr><tr><td>' + $Release.Substring(0, 7) + ' B</td><td>' + $Release + '</td><td>26200.9974</td><td>KB123456</td></tr></table>'
        Mock Invoke-WebRequest -MockWith ([scriptblock]::Create("[PSCustomObject]@{ Content = '$fakeReleaseHtml' }"))
        $common = $entries['Common.json'] | ConvertFrom-Json
        $common.CollectedAtUtc = $Collected
        $common.OperatingSystem | Add-Member -NotePropertyName BuildNumber -NotePropertyValue '26200'
        $common.OperatingSystem | Add-Member -NotePropertyName UBR -NotePropertyValue 9974
        $entries['Common.json'] = ConvertTo-TestJson $common
        New-TestReportArchive -Path $archivePath -Entries $entries
        $file = & $scriptPath -ArchivePath $archivePath
        $text = [System.Net.WebUtility]::HtmlDecode((Get-Content -LiteralPath $file.FullName -Raw -Encoding UTF8))
        if ($Warn) { $text | Should -Match 'är minst två kalendermånader gammal vid insamlingen' }
        else { $text | Should -Not -Match 'är minst två kalendermånader gammal vid insamlingen' }
        if ($Assessable) { $text | Should -Not -Match 'Windows-uppdateringens ålder kan inte bedömas' }
        else { $text | Should -Match 'Windows-uppdateringens ålder kan inte bedömas' }
    }

    It 'flags uptime strictly above seven days: <Case>' -TestCases @(
        @{ Case = 'just below'; Seconds = 604799; Warn = $false }
        @{ Case = 'exactly seven days'; Seconds = 604800; Warn = $false }
        @{ Case = 'one second over'; Seconds = 604801; Warn = $true }
    ) {
        param ($Seconds, $Warn)
        $common = $entries['Common.json'] | ConvertFrom-Json
        $common.OperatingSystem | Add-Member -NotePropertyName UptimeSeconds -NotePropertyValue $Seconds
        $entries['Common.json'] = ConvertTo-TestJson $common
        New-TestReportArchive -Path $archivePath -Entries $entries
        $file = & $scriptPath -ArchivePath $archivePath -Offline
        $text = [System.Net.WebUtility]::HtmlDecode((Get-Content -LiteralPath $file.FullName -Raw -Encoding UTF8))
        if ($Warn) { $text | Should -Match 'Drifttiden är längre än 7 dagar' }
        else { $text | Should -Not -Match 'Drifttiden är längre än 7 dagar' }
    }

    It 'flags free disk space strictly below 20 percent: <Case>' -TestCases @(
        @{ Case = 'under threshold'; Free = 199999; Size = 1000000; Warn = $true }
        @{ Case = 'exact threshold'; Free = 200000; Size = 1000000; Warn = $false }
        @{ Case = 'above threshold'; Free = 200001; Size = 1000000; Warn = $false }
        @{ Case = 'zero free'; Free = 0; Size = 1000000; Warn = $true }
        @{ Case = 'large volume'; Free = 1000000000000000000; Size = 8000000000000000000; Warn = $true }
    ) {
        param ($Free, $Size, $Warn)
        $common = $entries['Common.json'] | ConvertFrom-Json
        $common.Hardware.Storage[0] | Add-Member -NotePropertyName SizeBytes -NotePropertyValue $Size
        $common.Hardware.Storage[0] | Add-Member -NotePropertyName FreeBytes -NotePropertyValue $Free
        $entries['Common.json'] = ConvertTo-TestJson $common
        New-TestReportArchive -Path $archivePath -Entries $entries
        $file = & $scriptPath -ArchivePath $archivePath -Offline
        $text = [System.Net.WebUtility]::HtmlDecode((Get-Content -LiteralPath $file.FullName -Raw -Encoding UTF8))
        if ($Warn) { $text | Should -Match 'Lagring C:.*under 20 %' }
        else { $text | Should -Not -Match 'Lagring C:.*under 20 %' }
        if ($Free -eq 199999 -and $Size -eq 1000000) { $text | Should -Match 'Lagring C: har 19[.,]99 % ledigt' }
    }

    It 'assesses each drive separately' {
        $common = $entries['Common.json'] | ConvertFrom-Json
        $common.Hardware.Storage = @(
            @{ Drive = 'C:'; SizeBytes = 1000; FreeBytes = 500 }
            @{ Drive = 'D:'; SizeBytes = 1000; FreeBytes = 199 }
        )
        $entries['Common.json'] = ConvertTo-TestJson $common
        New-TestReportArchive -Path $archivePath -Entries $entries
        $file = & $scriptPath -ArchivePath $archivePath -Offline
        $text = [System.Net.WebUtility]::HtmlDecode((Get-Content -LiteralPath $file.FullName -Raw -Encoding UTF8))
        $text | Should -Not -Match 'Lagring C:.*under 20 %'
        $text | Should -Match 'Lagring D:.*under 20 %'
    }

    It 'identifies data that cannot be assessed rather than implying it meets the thresholds' {
        $common = $entries['Common.json'] | ConvertFrom-Json
        $common.OperatingSystem | Add-Member -NotePropertyName UptimeSeconds -NotePropertyValue -1
        $common.Hardware.Storage[0] | Add-Member -NotePropertyName SizeBytes -NotePropertyValue 0
        $common.Hardware.Storage[0] | Add-Member -NotePropertyName FreeBytes -NotePropertyValue 0
        $entries['Common.json'] = ConvertTo-TestJson $common
        New-TestReportArchive -Path $archivePath -Entries $entries
        $file = & $scriptPath -ArchivePath $archivePath -Offline
        $text = [System.Net.WebUtility]::HtmlDecode((Get-Content -LiteralPath $file.FullName -Raw -Encoding UTF8))
        $text | Should -Match 'Windows-uppdateringens ålder kan inte bedömas'
        $text | Should -Match 'Drifttiden kan inte bedömas'
        $text | Should -Match 'Ledigt utrymme för C: kan inte bedömas'
        $text | Should -Not -Match 'Lagring C:.*under 20 %'
    }

    It 'reports when no storage devices are available for assessment' {
        $common = $entries['Common.json'] | ConvertFrom-Json
        $common.Hardware.Storage = @()
        $entries['Common.json'] = ConvertTo-TestJson $common
        New-TestReportArchive -Path $archivePath -Entries $entries
        $file = & $scriptPath -ArchivePath $archivePath -Offline
        $text = [System.Net.WebUtility]::HtmlDecode((Get-Content -LiteralPath $file.FullName -Raw -Encoding UTF8))
        $text | Should -Match 'Ledigt lagringsutrymme kan inte bedömas'
    }

    It 'generates an offline report without contacting Microsoft' {
        Mock Invoke-WebRequest { throw 'Unexpected network request' }
        $common = $entries['Common.json'] | ConvertFrom-Json
        $common.OperatingSystem | Add-Member -NotePropertyName BuildNumber -NotePropertyValue '26200'
        $common.OperatingSystem | Add-Member -NotePropertyName UBR -NotePropertyValue 9974
        $entries['Common.json'] = ConvertTo-TestJson $common
        New-TestReportArchive -Path $archivePath -Entries $entries
        Push-Location -LiteralPath $TestDrive
        try { $file = & $scriptPath -ArchivePath $archivePath -Offline }
        finally { Pop-Location }
        $text = [System.Net.WebUtility]::HtmlDecode((Get-Content -LiteralPath $file.FullName -Raw -Encoding UTF8))
        $text | Should -Match 'Ej kontrollerad \(offline\)'
        Should -Invoke Invoke-WebRequest -Times 0
    }

    It 'generates an English HTML report while preserving collected data' {
        Mock Invoke-WebRequest {
            [PSCustomObject]@{ Content = '<table><tr><th>Update type</th><th>Availability date</th><th>Build</th><th>KB article</th></tr><tr><td>2026-10 B</td><td>2026-10-13</td><td>26200.9974</td><td>KB123456</td></tr></table>' }
        }
        $common = $entries['Common.json'] | ConvertFrom-Json
        $common.CollectedAtUtc = '2026-12-01T10:00:00Z'
        $common.OperatingSystem | Add-Member -NotePropertyName BuildNumber -NotePropertyValue '26200'
        $common.OperatingSystem | Add-Member -NotePropertyName UBR -NotePropertyValue 9974
        $common.OperatingSystem | Add-Member -NotePropertyName UptimeSeconds -NotePropertyValue 604801
        $common.Hardware.Storage[0] | Add-Member -NotePropertyName SizeBytes -NotePropertyValue 1000
        $common.Hardware.Storage[0] | Add-Member -NotePropertyName FreeBytes -NotePropertyValue 100
        $entries['Common.json'] = ConvertTo-TestJson $common
        $entries['Applications.json'] = ConvertTo-TestJson @{ SchemaVersion = 1; Applications = @(@{ DisplayName = 'Dator'; DisplayVersion = '1.0' }) }
        New-TestReportArchive -Path $archivePath -Entries $entries
        $hashBefore = (Get-FileHash -LiteralPath $archivePath).Hash
        $file = & $scriptPath -ArchivePath $archivePath -Language en
        $html = Get-Content -LiteralPath $file.FullName -Raw -Encoding UTF8
        $html | Should -Match '<html lang="en">'
        $html | Should -Match '<h1>Troubleshooting report</h1>'
        $html | Should -Match 'Items to review'
        $html | Should -Match 'October 2026 \(KB123456, 2026-10 B\)'
        $html | Should -Match 'at least two calendar months old'
        $html | Should -Match 'Uptime is over 7 days: 7 days, 0 hours, 0 minutes'
        $html | Should -Match 'Storage C: has 10% free, below 20%'
        $html | Should -Match 'Computer, operating system and security'
        $html | Should -Match 'Accounts and profiles'
        $html | Should -Match 'Devices and drivers'
        $html | Should -Match 'Group Policy'
        $html | Should -Match '<td>Dator</td>'
        $html | Should -Not -Match '<script>alert\(1\)</script>'
        (Get-FileHash -LiteralPath $archivePath).Hash | Should -Be $hashBefore
    }

    It 'uses the same Swedish report for the default and explicit language' {
        New-TestReportArchive -Path $archivePath -Entries $entries
        $defaultPath = Join-Path $TestDrive 'default-sv.html'
        $explicitPath = Join-Path $TestDrive 'explicit-sv.html'
        $null = & $scriptPath -ArchivePath $archivePath -OutputPath $defaultPath -Offline
        $null = & $scriptPath -ArchivePath $archivePath -OutputPath $explicitPath -Language sv -Offline
        (Get-Content -LiteralPath $explicitPath -Raw -Encoding UTF8) | Should -Be (Get-Content -LiteralPath $defaultPath -Raw -Encoding UTF8)
    }

    It 'reports missing and invalid input in English' {
        $entries.Remove('Wifi.json')
        $entries['Drivers.json'] = '{bad json'
        New-TestReportArchive -Path $archivePath -Entries $entries
        $file = & $scriptPath -ArchivePath $archivePath -Language en -Offline
        $html = [System.Net.WebUtility]::HtmlDecode((Get-Content -LiteralPath $file.FullName -Raw -Encoding UTF8))
        $html | Should -Match 'The file Wifi.json is missing from the archive'
        $html | Should -Match 'Could not read Drivers.json'
        $html | Should -Match 'Not checked \(offline\)'
        $html | Should -Match 'Windows update age cannot be assessed'
    }

    It 'formats singular uptime units and untranslated source text in English' {
        $common = $entries['Common.json'] | ConvertFrom-Json
        $common.OperatingSystem | Add-Member -NotePropertyName UptimeSeconds -NotePropertyValue 90060
        $entries['Common.json'] = ConvertTo-TestJson $common
        $entries['Applications.json'] = ConvertTo-TestJson @{ SchemaVersion = 1; Applications = @(@{ DisplayName = 'Inga uppgifter'; DisplayVersion = '1' }) }
        New-TestReportArchive -Path $archivePath -Entries $entries
        $file = & $scriptPath -ArchivePath $archivePath -Language en -Offline
        $html = [System.Net.WebUtility]::HtmlDecode((Get-Content -LiteralPath $file.FullName -Raw -Encoding UTF8))
        $html | Should -Match '1 day, 1 hour, 1 minute'
        $html | Should -Match '<td>Inga uppgifter</td>'
    }

    It 'rejects unsupported report languages without creating output' {
        New-TestReportArchive -Path $archivePath -Entries $entries
        { & $scriptPath -ArchivePath $archivePath -Language fr -Offline } | Should -Throw
        Test-Path -LiteralPath ([System.IO.Path]::ChangeExtension($archivePath, '.html')) | Should -BeFalse
    }

    It 'creates a separate Excel workbook with the report sections and literal cell values' {
        if ($null -eq [type]::GetTypeFromProgID('Excel.Application')) {
            Set-ItResult -Skipped -Because 'Microsoft Excel is not installed.'
            return
        }
        $entries['Applications.json'] = ConvertTo-TestJson @{
            SchemaVersion = 1
            Applications = @(
                @{ DisplayName = 'zebra'; DisplayVersion = '001' }
                @{ DisplayName = '=1+1'; DisplayVersion = '2' }
                @{ DisplayName = 'Alpha'; DisplayVersion = '3' }
            ) + @(for ($i = 0; $i -lt 501; $i++) {
                @{ DisplayName = ('TestApp{0:000}' -f $i); DisplayVersion = '1' }
            })
        }
        $entries.Remove('Wifi.json')
        New-TestReportArchive -Path $archivePath -Entries $entries
        $hashBefore = (Get-FileHash -LiteralPath $archivePath).Hash
        $file = & $scriptPath -ArchivePath $archivePath -Format Excel -Offline
        $file.Extension | Should -Be '.xlsx'
        (Get-FileHash -LiteralPath $archivePath).Hash | Should -Be $hashBefore
        Test-Path -LiteralPath ([System.IO.Path]::ChangeExtension($archivePath, '.html')) | Should -BeFalse

        $excel = $null
        $books = $null
        $book = $null
        $sheets = $null
        try {
            $excel = New-Object -ComObject Excel.Application
            $excel.Visible = $false
            $excel.DisplayAlerts = $false
            $excel.EnableEvents = $false
            $books = $excel.Workbooks
            $book = $books.Open($file.FullName, 0, $true)
            $sheets = $book.Worksheets
            $names = for ($i = 1; $i -le $sheets.Count; $i++) {
                $sheet = $sheets.Item($i)
                try { $sheet.Name }
                finally { [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($sheet) }
            }
            $names -join '|' | Should -Be 'Översikt|Dator|Program|Profiler|Wi-Fi|Windows Update|Drivrutiner|Brandvägg|Grupprinciper'
            $sheet = $sheets.Item('Program')
            $range = $null
            $formulaCell = $null
            $cells = $null
            try {
                $range = $sheet.UsedRange
                $values = $range.Value2
                $applicationNames = for ($row = 1; $row -le $values.GetLength(0); $row++) {
                    if ($values[$row, 1] -in @('=1+1', 'Alpha', 'zebra')) { $values[$row, 1] }
                    if ($values[$row, 1] -eq '=1+1') { $formulaRow = $row }
                    if ($values[$row, 1] -eq 'zebra') { $values[$row, 2] | Should -Be '001' }
                }
                $applicationNames -join '|' | Should -Be '=1+1|Alpha|zebra'
                @($values | ForEach-Object { $_ }) | Should -Contain 'TestApp500'
                $cells = $sheet.Cells
                $formulaCell = $cells.Item($formulaRow, 1)
                $formulaCell.HasFormula | Should -BeFalse
                $sheet.AutoFilterMode | Should -BeTrue
            }
            finally {
                if ($formulaCell) { [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($formulaCell) }
                if ($cells) { [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($cells) }
                if ($range) { [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($range) }
                [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($sheet)
            }
            $sheet = $sheets.Item('Dator')
            $range = $null
            try {
                $range = $sheet.UsedRange
                $values = $range.Value2
                $diskRow = @(1..$values.GetLength(0) | Where-Object { $values[$_, 1] -eq 'C:' })[0]
                $diskRow | Should -Not -BeNullOrEmpty
                $values[$diskRow, 2] | Should -BeOfType ([double])
                $values[$diskRow, 2] | Should -Be 100
                @($values | ForEach-Object { $_ }) | Should -Contain 'Monthly Enterprise Channel'
            }
            finally {
                if ($range) { [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($range) }
                [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($sheet)
            }
            foreach ($check in @(
                @{ Name = 'Översikt'; Value = 'Filen Wifi.json saknas i arkivet.' }
                @{ Name = 'Profiler'; Value = 'PC\Admin' }
                @{ Name = 'Windows Update'; Value = 'Update' }
                @{ Name = 'Drivrutiner'; Value = 'Device' }
                @{ Name = 'Brandvägg'; Value = 'contoso\policy' }
                @{ Name = 'Grupprinciper'; Value = 'No policy data' }
            )) {
                $sheet = $sheets.Item($check.Name)
                $range = $null
                try {
                    $range = $sheet.UsedRange
                    $values = $range.Value2
                    $allValues = @($values | ForEach-Object { $_ })
                    $allValues | Should -Contain $check.Value
                    if ($check.Name -eq 'Windows Update') { $allValues | Should -Not -Contain 'Nedladdning' }
                }
                finally {
                    if ($range) { [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($range) }
                    [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($sheet)
                }
            }
            $sheet = $sheets.Item('Wi-Fi')
            $range = $null
            try {
                $range = $sheet.UsedRange
                $values = $range.Value2
                $values[2, 1] | Should -Match 'Wifi.json saknas'
            }
            finally {
                if ($range) { [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($range) }
                [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($sheet)
            }
        }
        finally {
            if ($sheets) { [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($sheets) }
            if ($book) { $book.Close($false); [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($book) }
            if ($books) { [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($books) }
            if ($excel) { $excel.Quit(); [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($excel) }
        }
    }

    It 'creates an English Excel workbook with translated tabs, tables and filters' {
        if ($null -eq [type]::GetTypeFromProgID('Excel.Application')) {
            Set-ItResult -Skipped -Because 'Microsoft Excel is not installed.'
            return
        }
        $common = $entries['Common.json'] | ConvertFrom-Json
        $common.Office.Version = '16.0.20625.20206'
        $entries['Common.json'] = ConvertTo-TestJson $common
        $updates = $entries['WindowsUpdates.json'] | ConvertFrom-Json
        $updates.LastSuccess | Add-Member -NotePropertyName Download -NotePropertyValue ([PSCustomObject]@{ LastSuccessTime = '2026-02-02T03:04:05Z' })
        $entries['WindowsUpdates.json'] = ConvertTo-TestJson $updates
        Mock Invoke-WebRequest {
            [PSCustomObject]@{ Content = '<table><tr><th>Year</th><th>Release Date</th><th>Current Channel</th></tr><tr><td>2026</td><td>December 8</td><td><a href="release">Version 2611 (Build 20625.20206)</a></td></tr></table>' }
        }
        New-TestReportArchive -Path $archivePath -Entries $entries
        $file = & $scriptPath -ArchivePath $archivePath -Format Excel -Language en
        $excel = $null
        $books = $null
        $book = $null
        $sheets = $null
        try {
            $excel = New-Object -ComObject Excel.Application
            $excel.Visible = $false
            $excel.DisplayAlerts = $false
            $excel.EnableEvents = $false
            $books = $excel.Workbooks
            $book = $books.Open($file.FullName, 0, $true)
            $sheets = $book.Worksheets
            $names = for ($i = 1; $i -le $sheets.Count; $i++) {
                $sheet = $sheets.Item($i)
                try { $sheet.Name }
                finally { [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($sheet) }
            }
            $names -join '|' | Should -Be 'Overview|Computer|Applications|Profiles|Wi-Fi|Windows Update|Drivers|Firewall|Group Policy'
            foreach ($check in @(
                @{ Name = 'Computer'; Value = '2611'; Filter = $false }
                @{ Name = 'Applications'; Value = 'Publisher'; Filter = $true }
                @{ Name = 'Profiles'; Value = 'Last sign-in UTC'; Filter = $true }
                @{ Name = 'Wi-Fi'; Value = 'Saved networks: Wi-Fi'; Filter = $false }
                @{ Name = 'Windows Update'; Value = 'Download'; Filter = $false }
                @{ Name = 'Drivers'; Value = 'All devices'; Filter = $true }
                @{ Name = 'Firewall'; Value = 'GroupPolicy'; Filter = $true }
                @{ Name = 'Group Policy'; Value = 'No policy data'; Filter = $false }
            )) {
                $sheet = $sheets.Item($check.Name)
                $range = $null
                try {
                    $range = $sheet.UsedRange
                    @($range.Value2 | ForEach-Object { $_ }) | Should -Contain $check.Value
                    $sheet.AutoFilterMode | Should -Be $check.Filter
                }
                finally {
                    if ($range) { [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($range) }
                    [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($sheet)
                }
            }
        }
        finally {
            if ($sheets) { [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($sheets) }
            if ($book) { $book.Close($false); [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($book) }
            if ($books) { [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($books) }
            if ($excel) { $excel.Quit(); [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($excel) }
        }
    }

    It 'does not overwrite an existing Excel file or accept another extension' {
        New-TestReportArchive -Path $archivePath -Entries $entries
        $output = Join-Path $TestDrive 'existing.xlsx'
        Set-Content -LiteralPath $output -Value 'keep me'
        { & $scriptPath -ArchivePath $archivePath -Format Excel -OutputPath $output -Offline } | Should -Throw
        Get-Content -LiteralPath $output | Should -Be 'keep me'
        { & $scriptPath -ArchivePath $archivePath -Format Excel -OutputPath (Join-Path $TestDrive 'wrong.html') -Offline } | Should -Throw '*.xlsx*'
    }

    It 'reports an Excel startup failure without leaving a partial output' {
        Mock New-Object { throw 'Excel unavailable' } -ParameterFilter { $ComObject -eq 'Excel.Application' }
        New-TestReportArchive -Path $archivePath -Entries $entries
        $output = Join-Path $TestDrive 'unavailable.xlsx'
        { & $scriptPath -ArchivePath $archivePath -Format Excel -OutputPath $output -Offline } | Should -Throw '*Excel unavailable*'
        Test-Path -LiteralPath $output | Should -BeFalse
        @(Get-ChildItem -LiteralPath $TestDrive -Filter '.troubleshooting-*.xlsx').Count | Should -Be 0
    }

    It 'reports Excel startup failures in English' {
        Mock New-Object { throw 'Excel unavailable' } -ParameterFilter { $ComObject -eq 'Excel.Application' }
        New-TestReportArchive -Path $archivePath -Entries $entries
        $output = Join-Path $TestDrive 'unavailable-en.xlsx'
        { & $scriptPath -ArchivePath $archivePath -Format Excel -Language en -OutputPath $output -Offline } | Should -Throw '*Microsoft Excel could not be started: Excel unavailable*'
        Test-Path -LiteralPath $output | Should -BeFalse
    }

    It 'refuses to overwrite existing files or the source archive' {
        New-TestReportArchive -Path $archivePath -Entries $entries
        $output = Join-Path $TestDrive 'existing.html'
        Set-Content -LiteralPath $output -Value 'keep me'
        { & $scriptPath -ArchivePath $archivePath -OutputPath $output } | Should -Throw
        Get-Content -LiteralPath $output | Should -Be 'keep me'
        { & $scriptPath -ArchivePath $archivePath -OutputPath $archivePath } | Should -Throw
        { [System.IO.Compression.ZipFile]::OpenRead($archivePath).Dispose() } | Should -Not -Throw
    }

    It 'uses the archive name when the output path is an existing directory' {
        New-TestReportArchive -Path $archivePath -Entries $entries
        $directory = Join-Path $TestDrive 'reports'
        $null = New-Item -ItemType Directory -Path $directory -Force
        $output = & $scriptPath -ArchivePath $archivePath -OutputPath "$directory\"
        $output.FullName | Should -Be (Join-Path $directory ([System.IO.Path]::ChangeExtension((Split-Path -Leaf $archivePath), '.html')))
        $output.PSIsContainer | Should -BeFalse
        { & $scriptPath -ArchivePath $archivePath -OutputPath $directory } | Should -Throw
    }

    It 'stops on an invalid output location without returning a success object' {
        New-TestReportArchive -Path $archivePath -Entries $entries
        $missingDirectory = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $output = @()
        $caught = $null
        try {
            $output = @(& $scriptPath -ArchivePath $archivePath -OutputPath (Join-Path $missingDirectory 'report.html') -ErrorAction Continue)
        }
        catch { $caught = $_ }
        $caught | Should -Not -BeNullOrEmpty
        $output.Count | Should -Be 0
        { & $scriptPath -ArchivePath $archivePath -OutputPath "$missingDirectory\" } | Should -Throw '*mapp som inte finns*'
    }

    It 'rejects malformed expected arrays and ignores nested paths' {
        $entries.Remove('Wifi.json')
        $entries['nested/Wifi.json'] = '{"SchemaVersion":1,"Interfaces":[]}'
        $entries['Applications.json'] = '{"SchemaVersion":1,"Applications":null}'
        New-TestReportArchive -Path $archivePath -Entries $entries
        $file = & $scriptPath -ArchivePath $archivePath
        $html = [System.Net.WebUtility]::HtmlDecode((Get-Content -LiteralPath $file.FullName -Raw -Encoding UTF8))
        $html | Should -Match 'Wifi.json saknas'
        $html | Should -Match 'Applications saknas eller är felaktig'
    }

    It 'marks duplicate report entries as ambiguous and does not modify the ZIP' {
        New-TestReportArchive -Path $archivePath -Entries $entries
        $zip = [System.IO.Compression.ZipFile]::Open($archivePath, [System.IO.Compression.ZipArchiveMode]::Update)
        try {
            $writer = [System.IO.StreamWriter]::new($zip.CreateEntry('Common.json').Open())
            try { $writer.Write('{"SchemaVersion":1}') }
            finally { $writer.Dispose() }
        }
        finally { $zip.Dispose() }
        $hashBefore = (Get-FileHash -LiteralPath $archivePath).Hash
        $output = Join-Path $TestDrive 'summary-custom.html'
        $null = & $scriptPath -ArchivePath $archivePath -OutputPath $output
        $text = [System.Net.WebUtility]::HtmlDecode((Get-Content -LiteralPath $output -Raw -Encoding UTF8))
        $text | Should -Match 'Common.json förekommer flera gånger'
        (Get-FileHash -LiteralPath $archivePath).Hash | Should -Be $hashBefore
    }
}
