BeforeAll {
    . "$PSScriptRoot\..\Private\TroubleshootingWindowsRelease.ps1"
    . "$PSScriptRoot\..\Private\TroubleshootingOfficeRelease.ps1"
}

Describe 'Get-TroubleshootingOfficeRelease' {
    BeforeEach {
        $script:officeHistory = '<table><tr><th>Year</th><th>Release Date</th><th>Current Channel</th></tr><tr><td>2026</td><td>December 8</td><td><a href="release">Version 2611 (Build 20625.20206)</a><a href="another">Version 2610 (Build 20527.20206)</a></td></tr></table>'
        Mock Invoke-WebRequest { [PSCustomObject]@{ Content = $script:officeHistory } }
    }

    It 'matches the complete Office build and accepts identical repeated entries' {
        $script:officeHistory += $script:officeHistory
        $result = Get-TroubleshootingOfficeRelease -Build '16.0.20625.20206'
        $result.Status | Should -Be 'Available'
        $result.Version | Should -Be '2611'
        Should -Invoke Invoke-WebRequest -Times 1 -ParameterFilter { $Uri -eq 'https://learn.microsoft.com/en-us/officeupdates/update-history-microsoft365-apps-by-date' }
    }

    It 'does not guess for missing revisions or conflicting versions' {
        (Get-TroubleshootingOfficeRelease -Build '16.0.20625.20207').Status | Should -Be 'NotFound'
        $script:officeHistory = $script:officeHistory.Replace('Version 2610 (Build 20527.20206)', 'Version 2610 (Build 20625.20206)')
        $result = Get-TroubleshootingOfficeRelease -Build '16.0.20625.20206'
        $result.Status | Should -Be 'Ambiguous'
        $result.Version | Should -BeNullOrEmpty
    }

    It 'reports changed layouts and network failures explicitly' {
        $script:officeHistory = '<html>changed layout</html>'
        (Get-TroubleshootingOfficeRelease -Build '16.0.20625.20206').Status | Should -Be 'InvalidHistory'
        Mock Invoke-WebRequest { throw 'Network unavailable' }
        $result = Get-TroubleshootingOfficeRelease -Build '16.0.20625.20206'
        $result.Status | Should -Be 'Failed'
        $result.Error | Should -Match 'Network unavailable'
    }

    It 'does not request the page offline or for missing or invalid builds' {
        (Get-TroubleshootingOfficeRelease -Build '16.0.20625.20206' -Offline).Status | Should -Be 'Offline'
        (Get-TroubleshootingOfficeRelease -Build '17.0.20625.20206').Status | Should -Be 'InvalidBuild'
        (Get-TroubleshootingOfficeRelease -Build '').Status | Should -Be 'Unavailable'
        Should -Invoke Invoke-WebRequest -Times 0
    }
}

Describe 'Get-TroubleshootingWindowsRelease' {
    BeforeEach {
        $script:releaseHtml = @'
<table><thead><tr><th>Servicing option</th><th>Update type</th><th>Availability date</th><th>Build</th><th>KB article</th></tr></thead><tbody>
<tr><td>General Availability Channel</td><td>2026-11 B</td><td>2026-11-10</td><td>26200.9974</td><td><a href="https://support.microsoft.com/help/5132061">KB5132061</a></td></tr>
<tr><td>General Availability Channel</td><td>2026-12 B</td><td>2026-12-08</td><td>26200.10248</td><td>KB5135566</td></tr>
</tbody></table>
'@
        Mock Invoke-WebRequest { [PSCustomObject]@{ Content = $script:releaseHtml } }
    }

    It 'matches the exact build and revision to the published month and KB' {
        $result = Get-TroubleshootingWindowsRelease -ProductName 'Windows 11 Pro' -BuildNumber 26200 -UBR 9974
        $result.Status | Should -Be 'Available'
        $result.Label | Should -Be 'november 2026 (KB5132061, 2026-11 B)'
        $result.ReleaseDate | Should -Be '2026-11-10'
        Should -Invoke Invoke-WebRequest -Times 1 -ParameterFilter { $Uri -eq 'https://learn.microsoft.com/en-us/windows/release-health/windows11-release-information' }
    }

    It 'formats the release month and unavailable lookups in English' {
        $result = Get-TroubleshootingWindowsRelease -ProductName 'Windows 11 Pro' -BuildNumber 26200 -UBR 9974 -Language en
        $result.Label | Should -Be 'November 2026 (KB5132061, 2026-11 B)'
        $result = Get-TroubleshootingWindowsRelease -ProductName 'Windows 11 Pro' -BuildNumber 26200 -UBR 1 -Language en
        $result.Status | Should -Be 'NotFound'
        $result.Error | Should -Match 'No exact match'
        Mock Invoke-WebRequest { throw 'Network unavailable' }
        $result = Get-TroubleshootingWindowsRelease -ProductName 'Windows 11 Pro' -BuildNumber 26200 -UBR 9974 -Language en
        $result.Error | Should -Match 'Lookup failed: Network unavailable'
    }

    It 'supports alternate Microsoft release tables and chooses the server page' {
        $script:releaseHtml = '<table><tr><th>Month</th><th>Update type</th><th>Type</th><th>Availability date</th><th>Build</th><th>KB article</th></tr><tr><td>January</td><td>2026.01 B</td><td>Baseline</td><td>2026-01-13</td><td>26100.32230</td><td>KB5073379</td></tr></table>'
        $result = Get-TroubleshootingWindowsRelease -ProductName 'Microsoft Windows Server 2025' -BuildNumber 26100 -UBR 32230
        $result.Label | Should -Be 'januari 2026 (KB5073379, 2026-01 B)'
        Should -Invoke Invoke-WebRequest -Times 1 -ParameterFilter { $Uri -eq 'https://learn.microsoft.com/en-us/windows/release-health/windows-server-release-info' }
    }

    It 'accepts identical releases repeated in different Microsoft table formats' {
        $script:releaseHtml += '<table><tr><th>Month</th><th>Update type</th><th>Availability date</th><th>Build</th><th>KB article</th></tr><tr><td>November</td><td>2026.11 B</td><td>2026-11-10</td><td>26200.9974</td><td>KB5132061</td></tr></table>'
        $result = Get-TroubleshootingWindowsRelease -ProductName 'Windows 11' -BuildNumber 26200 -UBR 9974
        $result.Label | Should -Be 'november 2026 (KB5132061, 2026-11 B)'
    }

    It 'does not guess when the exact revision is absent or conflicting' {
        $result = Get-TroubleshootingWindowsRelease -ProductName 'Windows 10 Pro' -BuildNumber 26200 -UBR 1
        $result.Status | Should -Be 'NotFound'
        $result.Label | Should -BeNullOrEmpty
        $result.ReleaseDate | Should -BeNullOrEmpty
        Should -Invoke Invoke-WebRequest -Times 1 -ParameterFilter { $Uri -eq 'https://learn.microsoft.com/en-us/windows/release-health/release-information' }
        $script:releaseHtml += '<table><tr><th>Update type</th><th>Availability date</th><th>Build</th><th>KB article</th></tr><tr><td>2026-11 D</td><td>2026-11-19</td><td>26200.9974</td><td>KB123456</td></tr></table>'
        $result = Get-TroubleshootingWindowsRelease -ProductName 'Windows 11' -BuildNumber 26200 -UBR 9974
        $result.Status | Should -Be 'Unavailable'
        $result.Error | Should -Match 'motstridiga'
        $result.ReleaseDate | Should -BeNullOrEmpty
    }

    It 'reports network or format failures without failing report generation' {
        Mock Invoke-WebRequest { throw 'Network unavailable' }
        $result = Get-TroubleshootingWindowsRelease -ProductName 'Windows 11' -BuildNumber 26200 -UBR 9974
        $result.Status | Should -Be 'Unavailable'
        $result.Error | Should -Match 'Network unavailable'
        Mock Invoke-WebRequest { [PSCustomObject]@{ Content = '<html>changed layout</html>' } }
        $result = Get-TroubleshootingWindowsRelease -ProductName 'Windows 11' -BuildNumber 26200 -UBR 9974
        $result.Status | Should -Be 'Unavailable'
        $result.Error | Should -Match 'historiktabeller'
    }

    It 'makes no request offline or when build and product are unknown' {
        (Get-TroubleshootingWindowsRelease -Offline -ProductName 'Windows 11' -BuildNumber 26200 -UBR 9974).Status | Should -Be 'Offline'
        (Get-TroubleshootingWindowsRelease -ProductName 'Windows 11' -BuildNumber 26200).Status | Should -Be 'Unavailable'
        (Get-TroubleshootingWindowsRelease -ProductName 'Other OS' -BuildNumber 26200 -UBR 9974).Status | Should -Be 'Unsupported'
        Should -Invoke Invoke-WebRequest -Times 0
    }
}
