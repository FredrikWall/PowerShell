BeforeAll {
    Add-Type -AssemblyName System.DirectoryServices
    $tokens = $null
    $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile(
        "$PSScriptRoot\Measure-ADGroupMembers.ps1", [ref]$tokens, [ref]$errors
    )
    if ($errors.Count) {
        throw "Failed to parse the tool: $($errors[0].Message)"
    }
    $localization = $ast.EndBlock.Statements | Where-Object {
        $_ -is [System.Management.Automation.Language.AssignmentStatementAst] -and $_.Left.Extent.Text -eq '$strings'
    }
    if ($null -eq $localization) { throw 'Missing localization strings.' }
    $Language = 'en'
    Invoke-Expression $localization.Extent.Text
    foreach ($name in @('Get-AvailableADGroup', 'Measure-DirectADGroupMember')) {
        $function = $ast.Find({
            param($node)
            $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name
        }, $true)
        if ($null -eq $function) { throw "Missing function: $name" }
        Invoke-Expression $function.Extent.Text
    }
    if (-not ('TestADGroupSearchResults' -as [type])) {
        Add-Type -TypeDefinition @'
public class TestADGroupSearchResults : System.Collections.ArrayList
{
    public bool Disposed { get; private set; }
    public void Dispose() { Disposed = true; }
}
public class TestADDirectoryEntry
{
    public bool Disposed { get; private set; }
    public void Dispose() { Disposed = true; }
}
'@
    }
}

Describe 'Active Directory group queries' {
    BeforeEach {
        $script:entry = [TestADDirectoryEntry]::new()
        $script:searcher = [PSCustomObject]@{
            Filter = ''
            SearchScope = $null
            PageSize = 0
            PropertiesToLoad = [System.Collections.Generic.List[string]]::new()
            Requests = [System.Collections.Generic.List[string]]::new()
            Pages = @()
            PageIndex = 0
            Results = [TestADGroupSearchResults]::new()
            Disposed = $false
        }

        $script:searcher | Add-Member -MemberType ScriptMethod -Name Dispose -Value { $this.Disposed = $true }
        $script:searcher | Add-Member -MemberType ScriptMethod -Name FindOne -Value {
            [void]$this.Requests.Add($this.PropertiesToLoad[0])
            if ($this.PageIndex -ge $this.Pages.Count) { throw 'Unexpected additional range request.' }
            $page = $this.Pages[$this.PageIndex]
            $this.PageIndex++
            return $page
        }
        $script:searcher | Add-Member -MemberType ScriptMethod -Name FindAll -Value { return ,$this.Results }
        Mock New-Object -ParameterFilter { $TypeName -eq 'System.DirectoryServices.DirectoryEntry' } -MockWith {
            $script:entry
        }
        Mock New-Object -ParameterFilter { $TypeName -eq 'System.DirectoryServices.DirectorySearcher' } -MockWith {
            $script:searcher
        }
    }

    It 'lists groups with duplicate names separately and uses a paged search' {
        [void]$script:searcher.Results.Add([PSCustomObject]@{
            Properties = @{ name = @('Same'); distinguishedName = @('CN=Same,OU=Two,DC=example,DC=com') }
        })
        [void]$script:searcher.Results.Add([PSCustomObject]@{
            Properties = @{ name = @('Same'); distinguishedName = @('CN=Same,OU=One,DC=example,DC=com') }
        })

        $groups = @(Get-AvailableADGroup)

        $groups.Count | Should -Be 2
        $groups[0].DistinguishedName | Should -Be 'CN=Same,OU=One,DC=example,DC=com'
        $groups[1].DisplayName | Should -Be 'Same - CN=Same,OU=Two,DC=example,DC=com'
        $script:searcher.PageSize | Should -Be 1000
        $script:searcher.Results.Disposed | Should -BeTrue
        $script:searcher.Disposed | Should -BeTrue
        $script:entry.Disposed | Should -BeTrue
    }

    It 'preserves a search error when the directory entry has not been bound' {
        $script:entry = [System.DirectoryServices.DirectoryEntry]::new()
        $script:searcher | Add-Member -Force -MemberType ScriptMethod -Name FindAll -Value {
            throw 'Simulated search failure'
        }

        { Get-AvailableADGroup } | Should -Throw '*Simulated search failure*'
        $script:searcher.Disposed | Should -BeTrue
    }

    It 'returns zero for a group without a member attribute' {
        $script:searcher.Pages = @([PSCustomObject]@{ Properties = @{ PropertyNames = @() } })

        Measure-DirectADGroupMember -DistinguishedName 'CN=Empty,DC=example,DC=com' | Should -Be 0
        $script:searcher.Disposed | Should -BeTrue
        $script:entry.Disposed | Should -BeTrue
    }

    It 'counts a non-ranged member attribute' {
        $script:searcher.Pages = @([PSCustomObject]@{
            Properties = @{ PropertyNames = @('member'); member = @('CN=One', 'CN=Two') }
        })

        Measure-DirectADGroupMember -DistinguishedName 'CN=Group,DC=example,DC=com' | Should -Be 2
    }

    It 'retrieves every range for a large group' {
        $script:searcher.Pages = @(
            [PSCustomObject]@{ Properties = @{ PropertyNames = @('member;range=0-1499'); 'member;range=0-1499' = @(1..1500) } }
            [PSCustomObject]@{ Properties = @{ PropertyNames = @('member;range=1500-*'); 'member;range=1500-*' = @(1501..2001) } }
        )

        Measure-DirectADGroupMember -DistinguishedName 'CN=Large,DC=example,DC=com' | Should -Be 2001
        $script:searcher.Requests -join ',' | Should -Be 'member;range=0-*,member;range=1500-*'
    }

    It 'reports an incomplete range instead of returning a partial count' {
        $script:searcher.Pages = @(
            [PSCustomObject]@{ Properties = @{ PropertyNames = @('member;range=0-1'); 'member;range=0-1' = @(1, 2) } }
            [PSCustomObject]@{ Properties = @{ PropertyNames = @() } }
        )

        { Measure-DirectADGroupMember -DistinguishedName 'CN=Group,DC=example,DC=com' } |
            Should -Throw '*did not return the next member range*'
        $script:searcher.Disposed | Should -BeTrue
        $script:entry.Disposed | Should -BeTrue
    }

    It 'reports a malformed range instead of returning zero' {
        $script:searcher.Pages = @([PSCustomObject]@{
            Properties = @{ PropertyNames = @('member;range=invalid'); 'member;range=invalid' = @(1) }
        })

        { Measure-DirectADGroupMember -DistinguishedName 'CN=Group,DC=example,DC=com' } |
            Should -Throw '*Unexpected member range*'
    }

    It 'reports when the group no longer exists' {
        $script:searcher.Pages = @($null)

        { Measure-DirectADGroupMember -DistinguishedName 'CN=Missing,DC=example,DC=com' } |
            Should -Throw '*Group not found*'
    }

    It 'reports a missing group in Swedish when Swedish is selected' {
        $Language = 'sv'
        Invoke-Expression $localization.Extent.Text
        $script:searcher.Pages = @($null)

        { Measure-DirectADGroupMember -DistinguishedName 'CN=Missing,DC=example,DC=com' } |
            Should -Throw '*Gruppen hittades inte*'
    }
}

Describe 'Language selection' {
    It 'provides all text keys in both languages' {
        $Language = 'en'
        Invoke-Expression $localization.Extent.Text
        $english = $strings
        $Language = 'sv'
        Invoke-Expression $localization.Extent.Text
        $swedish = $strings

        @(Compare-Object @($english.Keys | Sort-Object) @($swedish.Keys | Sort-Object)).Count | Should -Be 0
        foreach ($key in $english.Keys) {
            $english[$key] | Should -Not -BeNullOrEmpty
            $swedish[$key] | Should -Not -BeNullOrEmpty
        }
    }

    It 'rejects unsupported language codes before launching the window' {
        $runner = [ScriptBlock]::Create([IO.File]::ReadAllText("$PSScriptRoot\Measure-ADGroupMembers.ps1"))
        { & $runner -Language 'de' } | Should -Throw '*Language*'
    }
}

Describe 'Localized WPF window' -Skip:([Threading.Thread]::CurrentThread.ApartmentState -ne 'STA' -or -not [Environment]::UserInteractive) {
    BeforeAll {
        $source = [IO.File]::ReadAllText("$PSScriptRoot\Measure-ADGroupMembers.ps1")
        $fakeQueries = @'
function Get-AvailableADGroup {
    [PSCustomObject]@{ Name = 'Test'; DistinguishedName = 'CN=Test,DC=example,DC=com'; DisplayName = 'Test - CN=Test,DC=example,DC=com' }
}
function Measure-DirectADGroupMember {
    param([string]$DistinguishedName)
    return 42
}

'@
        $xamlStart = '[xml]$xaml = @'''
        if (-not $source.Contains($xamlStart)) { throw 'Could not find the WPF definition.' }
        $source = $source.Replace($xamlStart, $fakeQueries + $xamlStart)
        $testWindow = @'
$window.WindowStartupLocation = 'Manual'
$window.Left = -32000
$window.Top = -32000
$window.ShowInTaskbar = $false
$window.ShowActivated = $false
$script:localizationResult = @{}
$timer = [System.Windows.Threading.DispatcherTimer]::new()
$timer.Interval = [TimeSpan]::FromSeconds(15)
$timer.Add_Tick({
    $timer.Stop()
    $script:localizationResult.Error = 'WPF test timed out.'
    $window.Close()
})
$timer.Start()
$window.Add_ContentRendered({
    try {
        $script:localizationResult.Title = $window.Title
        $script:localizationResult.Header = $window.FindName('GroupSelectionBox').Header
        $script:localizationResult.Refresh = $refreshButton.Content
        $script:localizationResult.Loaded = $statusTextBlock.Text
        $groupComboBox.SelectedIndex = 0
        $script:localizationResult.Count = $countText.Text
        $script:localizationResult.Counted = $statusTextBlock.Text
        $clearButton.RaiseEvent([System.Windows.RoutedEventArgs]::new([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))
        $script:localizationResult.Cleared = $statusTextBlock.Text
        $copyButton.RaiseEvent([System.Windows.RoutedEventArgs]::new([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))
        $script:localizationResult.CopyWarning = $statusTextBlock.Text
    }
    catch {
        $script:localizationResult.Error = $_.Exception.ToString()
    }
    finally {
        $timer.Stop()
        $window.Close()
    }
})
$window.ShowDialog() | Out-Null
$script:localizationResult
'@
        $launch = '$window.ShowDialog() | Out-Null'
        if (-not $source.Contains($launch)) { throw 'Could not find the window launch.' }
        $runner = [ScriptBlock]::Create($source.Replace($launch, $testWindow))
    }

    It 'shows the expected text and status messages for <Name>' -TestCases @(
        @{
            Name = 'default English'; Language = ''; Title = 'AD Group Member Tool'; Header = 'Select a group'
            Refresh = 'Refresh'; Loaded = 'Groups loaded: 1. Select a group.'
            Counted = 'Done: direct members have been counted.'; Cleared = 'Ready'
            CopyWarning = 'Select a group before copying the result.'
        }
        @{
            Name = 'Swedish'; Language = 'sv'; Title = 'AD-gruppmedlemsverktyg'; Header = 'Välj en grupp'
            Refresh = 'Uppdatera'; Loaded = 'Grupper hämtade: 1. Välj en grupp.'
            Counted = 'Klart: direkta medlemmar har räknats.'; Cleared = 'Redo'
            CopyWarning = 'Välj en grupp innan resultatet kopieras.'
        }
    ) {
        param($Language, $Title, $Header, $Refresh, $Loaded, $Counted, $Cleared, $CopyWarning)
        $arguments = @{}
        if ($Language) { $arguments.Language = $Language }
        $result = & $runner @arguments

        $result.Error | Should -BeNullOrEmpty
        $result.Title | Should -Be $Title
        $result.Header | Should -Be $Header
        $result.Refresh | Should -Be $Refresh
        $result.Loaded | Should -Be $Loaded
        $result.Count | Should -Be '42'
        $result.Counted | Should -Be $Counted
        $result.Cleared | Should -Be $Cleared
        $result.CopyWarning | Should -Be $CopyWarning
    }
}
