BeforeAll {
    . "$PSScriptRoot\Get-UninstallString.ps1"
}

Describe 'Get-UninstallString' {
    BeforeEach {
        Mock Get-ChildItem {
            foreach ($registryPath in $Path) {
                switch ($registryPath) {
                    'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall' { '64-bit' }
                    'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall' { '32-bit' }
                    'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall' { 'current-user' }
                }
            }
        }
        Mock Get-ItemProperty {
            process {
                switch ($Path) {
                    '64-bit' {
                        [PSCustomObject]@{
                            DisplayName = 'Zulu'
                            UninstallString = 'uninstall-zulu'
                        }
                    }
                    '32-bit' {
                        [PSCustomObject]@{
                            DisplayName = 'Alpha'
                            UninstallString = 'uninstall-alpha'
                            DisplayVersion = '1.2'
                            Publisher = 'Example'
                            QuietUninstallString = 'quiet-alpha'
                        }
                    }
                    'current-user' {
                        [PSCustomObject]@{
                            DisplayName = 'Beta'
                            UninstallString = 'uninstall-beta'
                        }
                        [PSCustomObject]@{ UninstallString = 'unnamed' }
                    }
                }
            }
        }
    }

    It 'sorts named applications from all locations together and returns their details' {
        $result = @(Get-UninstallString)

        $result.Count | Should -Be 3
        $result.DisplayName -join ',' | Should -Be 'Alpha,Beta,Zulu'
        $result.RegistrySource -join ',' | Should -Be 'Computer (32-bit),Current user,Computer (64-bit)'
        $result[0].UninstallString | Should -Be 'uninstall-alpha'
        $result[0].DisplayVersion | Should -Be '1.2'
        $result[0].Publisher | Should -Be 'Example'
        $result[0].QuietUninstallString | Should -Be 'quiet-alpha'
        $result[1].QuietUninstallString | Should -BeNullOrEmpty
    }

    It 'filters with a regular expression across all locations before sorting' {
        $result = @(Get-UninstallString -ApplicationName '^(Alpha|Beta)$')

        $result.Count | Should -Be 2
        $result.DisplayName -join ',' | Should -Be 'Alpha,Beta'
        $result.RegistrySource -join ',' | Should -Be 'Computer (32-bit),Current user'
    }
}
