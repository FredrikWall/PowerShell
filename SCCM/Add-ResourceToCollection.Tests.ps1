BeforeAll {
    . "$PSScriptRoot\Add-ResourceToCollection.ps1"
    if (-not ('SccmTestDirectMembershipRule' -as [type])) {
        Add-Type -TypeDefinition @'
public class SccmTestDirectMembershipRule
{
    public string ResourceClassName { get; set; }
    public uint ResourceID { get; set; }
    public string RuleName { get; set; }
}
'@
    }
}

Describe 'Add-ResourceToCollection in Windows PowerShell' -Skip:($PSVersionTable.PSEdition -ne 'Desktop' -or $PSVersionTable.PSVersion -lt [version]'5.1') {
    BeforeEach {
        $script:resource = [PSCustomObject]@{ Name = 'PC001'; ResourceID = 123 }
        $script:collection = [PSCustomObject]@{
            Name = 'Test Devices'
            CollectionID = 'ABC00001'
            CollectionType = 2
            AddCalls = 0
            RefreshCalls = 0
            AddReturnValue = 0
            RefreshReturnValue = 0
            LastRule = $null
        }

        $script:collection | Add-Member -MemberType ScriptMethod -Name AddMembershipRule -Value {
            param($Rule)
            $this.AddCalls++
            $this.LastRule = $Rule
            [PSCustomObject]@{ ReturnValue = $this.AddReturnValue }
        }
        $script:collection | Add-Member -MemberType ScriptMethod -Name RequestRefresh -Value {
            $this.RefreshCalls++
            [PSCustomObject]@{ ReturnValue = $this.RefreshReturnValue }
        }
        $script:ruleClass = [PSCustomObject]@{}
        $script:ruleClass | Add-Member -MemberType ScriptMethod -Name CreateInstance -Value {
            [SccmTestDirectMembershipRule]::new()
        }
        $script:resources = @($script:resource)
        $script:collections = @($script:collection)
        Mock Get-WmiObject {
            switch ($Class) {
                'SMS_R_System' { $script:resources }
                'SMS_Collection' { $script:collections }
                'SMS_CollectionRuleDirect' { $script:ruleClass }
            }
        }
        $script:parameters = @{
            SiteCode = 'ABC'
            SiteServer = 'cmserver.contoso.com'
            CollectionName = 'Test Devices'
            ResourceName = 'PC001'
        }
    }

    It 'adds a direct rule, requests refresh, and returns the selected identifiers' {
        $result = Add-ResourceToCollection @script:parameters

        $script:collection.AddCalls | Should -Be 1
        $script:collection.RefreshCalls | Should -Be 1
        $script:collection.LastRule.ResourceClassName | Should -Be 'SMS_R_System'
        $script:collection.LastRule.ResourceID | Should -Be 123
        $script:collection.LastRule.RuleName | Should -Be 'PC001'
        $result.CollectionID | Should -Be 'ABC00001'
        $result.ResourceID | Should -Be 123
    }

    It 'does not create a rule or request refresh with WhatIf' {
        $result = Add-ResourceToCollection @script:parameters -WhatIf

        $result | Should -BeNullOrEmpty
        $script:collection.AddCalls | Should -Be 0
        $script:collection.RefreshCalls | Should -Be 0
        Should -Invoke Get-WmiObject -Times 0 -Exactly -ParameterFilter { $Class -eq 'SMS_CollectionRuleDirect' }
    }

    It 'rejects missing and ambiguous matches before modifying anything' -TestCases @(
        @{ ResourceCount = 0; CollectionCount = 1 }
        @{ ResourceCount = 2; CollectionCount = 1 }
        @{ ResourceCount = 1; CollectionCount = 0 }
        @{ ResourceCount = 1; CollectionCount = 2 }
    ) {
        param($ResourceCount, $CollectionCount)
        $script:resources = @(for ($i = 0; $i -lt $ResourceCount; $i++) { $script:resource })
        $script:collections = @(for ($i = 0; $i -lt $CollectionCount; $i++) { $script:collection })

        { Add-ResourceToCollection @script:parameters } | Should -Throw '*Expected one*'
        $script:collection.AddCalls | Should -Be 0
    }

    It 'rejects user collections' {
        $script:collection.CollectionType = 1

        { Add-ResourceToCollection @script:parameters } | Should -Throw '*not a device collection*'
        $script:collection.AddCalls | Should -Be 0
    }

    It 'escapes quotes and backslashes in WQL name filters' {
        $script:parameters.ResourceName = "PC\O'Brien"
        $script:parameters.CollectionName = "Team\O'Brien"

        $null = Add-ResourceToCollection @script:parameters -WhatIf

        Should -Invoke Get-WmiObject -Times 1 -Exactly -ParameterFilter {
            $Class -eq 'SMS_R_System' -and $Filter -ceq "Name = 'PC\\O\'Brien'"
        }
        Should -Invoke Get-WmiObject -Times 1 -Exactly -ParameterFilter {
            $Class -eq 'SMS_Collection' -and $Filter -ceq "Name = 'Team\\O\'Brien'"
        }
    }

    It 'reports a failed rule addition and does not request refresh' {
        $script:collection.AddReturnValue = 5

        { Add-ResourceToCollection @script:parameters } | Should -Throw '*Provider return value: 5*'
        $script:collection.RefreshCalls | Should -Be 0
    }

    It 'reports when the rule was added but the refresh request failed' {
        $script:collection.RefreshReturnValue = 7

        { Add-ResourceToCollection @script:parameters } | Should -Throw '*rule was added*refresh*7*'
        $script:collection.AddCalls | Should -Be 1
    }
}

Describe 'Add-ResourceToCollection in PowerShell Core' -Skip:($PSVersionTable.PSEdition -eq 'Desktop') {
    It 'reports that Windows PowerShell is required before accessing WMI' {
        {
            Add-ResourceToCollection -SiteCode 'ABC' -SiteServer 'cmserver.contoso.com' `
                -CollectionName 'Test Devices' -ResourceName 'PC001'
        } | Should -Throw '*requires Windows PowerShell 5.1*'
    }
}
