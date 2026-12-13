<#
.SYNOPSIS
    Displays the number of direct members in an Active Directory group.

.DESCRIPTION
    Opens a WPF tool that lists groups in the current Active Directory domain.
    Selecting a group counts its direct members using LDAP. Nested groups count
    as one member; their own members are not included. Membership via a user's
    primary group is not included in the LDAP member attribute. Groups with the
    same name are distinguished by their distinguished names.

    The tool uses paged group searches and ranged member retrieval for large
    groups. It does not require the ActiveDirectory PowerShell module.

.PARAMETER Language
    Language used in the tool. Use 'en' for English (the default) or 'sv' for
    Swedish. You can also change the default value of $Language in the script.

.EXAMPLE
    .\Measure-ADGroupMembers.ps1
    Opens the group member counting tool in English.

.EXAMPLE
    $Language = 'sv'
    .\Measure-ADGroupMembers.ps1 -Language $Language
    Opens the tool in Swedish.

.EXAMPLE
    Get-Help .\Measure-ADGroupMembers.ps1 -Full
    Displays the complete help.

.INPUTS
    None. This script does not accept pipeline input.

.OUTPUTS
    None. The member count is displayed in the WPF window.

.NOTES
    Author:  Fredrik Wall
    Email:   wall.fredrik@gmail.com
    Blog:    www.poweradmin.se
    Created: 2012-0620
    Updated: 2026-12-13
    Version: 2.0

    Requirements:
    - Windows with WPF and Windows PowerShell 5.1 or PowerShell 7
    - Access to the current Active Directory domain and its group membership
    - An STA PowerShell session

    Changelog:
    2026-12-13 - Added English and Swedish language support.
    2026-12-13 - Rebuilt as a WPF tool with paged searches and ranged member retrieval.
    2012-02-16 - Last recorded update to the original Windows Forms tool.

.LINK
    https://github.com/FredrikWall/PowerShell/
#>

[CmdletBinding()]
param (
    [ValidateSet('en', 'sv')]
    [string]$Language = 'en'
)

$strings = (@{
    en = @{
        Title = 'AD Group Member Tool'
        Subtitle = 'Count direct members of an Active Directory group'
        SelectGroup = 'Select a group'
        SearchGroup = 'Search by group name or select a group from the list'
        Refresh = 'Refresh'
        CountHeader = 'Number of direct members'
        NestedGroups = 'Nested groups count as one member.'
        CountAgain = 'Count again'
        Copy = 'Copy'
        Clear = 'Clear'
        Close = 'Close'
        Ready = 'Ready'
        Counting = 'Counting members...'
        CountComplete = 'Done: direct members have been counted.'
        CountFailed = 'Could not count the group members.'
        CountErrorTitle = 'Could not read the group'
        LoadingGroups = 'Loading groups...'
        GroupsLoaded = 'Groups loaded: {0}. Select a group.'
        LoadFailed = 'Could not load groups.'
        LoadErrorTitle = 'Could not read Active Directory'
        SelectBeforeCopy = 'Select a group before copying the result.'
        CopyComplete = 'The result has been copied.'
        CopyFailed = 'Could not copy the result.'
        CopyErrorTitle = 'Clipboard error'
        CopyGroup = 'Group'
        CopyDistinguishedName = 'Distinguished Name'
        CopyMembers = 'Direct members'
        StaRequired = 'This tool requires a PowerShell session running in STA mode.'
        MissingGroupProperties = 'A group was returned without a name or distinguished name.'
        GroupNotFound = 'Group not found: {0}'
        MultipleRanges = 'The directory returned multiple member ranges in one response.'
        MissingRange = 'The directory did not return the next member range.'
        UnexpectedRange = 'Unexpected member range returned by the directory: {0}'
        InvalidRange = 'Invalid member range returned by the directory: {0}'
    }
    sv = @{
        Title = 'AD-gruppmedlemsverktyg'
        Subtitle = 'Räkna direkta medlemmar i en Active Directory-grupp'
        SelectGroup = 'Välj en grupp'
        SearchGroup = 'Sök efter gruppnamn eller välj en grupp i listan'
        Refresh = 'Uppdatera'
        CountHeader = 'Antal direkta medlemmar'
        NestedGroups = 'Nästlade grupper räknas som en medlem.'
        CountAgain = 'Räkna igen'
        Copy = 'Kopiera'
        Clear = 'Rensa'
        Close = 'Stäng'
        Ready = 'Redo'
        Counting = 'Räknar medlemmar...'
        CountComplete = 'Klart: direkta medlemmar har räknats.'
        CountFailed = 'Det gick inte att räkna gruppens medlemmar.'
        CountErrorTitle = 'Kunde inte läsa gruppen'
        LoadingGroups = 'Hämtar grupper...'
        GroupsLoaded = 'Grupper hämtade: {0}. Välj en grupp.'
        LoadFailed = 'Det gick inte att hämta grupper.'
        LoadErrorTitle = 'Kunde inte läsa Active Directory'
        SelectBeforeCopy = 'Välj en grupp innan resultatet kopieras.'
        CopyComplete = 'Resultatet har kopierats.'
        CopyFailed = 'Det gick inte att kopiera resultatet.'
        CopyErrorTitle = 'Urklippsfel'
        CopyGroup = 'Grupp'
        CopyDistinguishedName = 'Distinguished Name'
        CopyMembers = 'Direkta medlemmar'
        StaRequired = 'Verktyget kräver en PowerShell-session som körs i STA-läge.'
        MissingGroupProperties = 'En grupp returnerades utan namn eller distinguished name.'
        GroupNotFound = 'Gruppen hittades inte: {0}'
        MultipleRanges = 'Katalogen returnerade flera medlemsintervall i samma svar.'
        MissingRange = 'Katalogen returnerade inte nästa medlemsintervall.'
        UnexpectedRange = 'Katalogen returnerade ett oväntat medlemsintervall: {0}'
        InvalidRange = 'Katalogen returnerade ett ogiltigt medlemsintervall: {0}'
    }
})[$Language]

if ([System.Threading.Thread]::CurrentThread.ApartmentState -ne 'STA') {
    throw $strings.StaRequired
}

Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase
Add-Type -AssemblyName System.DirectoryServices

function Get-AvailableADGroup {
    <#
    .SYNOPSIS
        Lists groups in the current Active Directory domain.

    .NOTES
        Author:  Fredrik Wall
        Email:   wall.fredrik@gmail.com
        Blog:    www.poweradmin.se
        Created: Not recorded
        Updated: 2026-12-13
        Version: Not recorded

        Changelog:
        2026-12-13 - Added a paged LDAP group search for the WPF tool.

    .LINK
        https://github.com/FredrikWall/PowerShell/
    #>
    [CmdletBinding()]
    param ()

    $root = $null
    $searcher = $null
    $results = $null
    try {
        $root = New-Object -TypeName System.DirectoryServices.DirectoryEntry
        $searcher = New-Object -TypeName System.DirectoryServices.DirectorySearcher -ArgumentList (, $root)
        $searcher.Filter = '(objectClass=group)'
        $searcher.PageSize = 1000
        [void]$searcher.PropertiesToLoad.Add('name')
        [void]$searcher.PropertiesToLoad.Add('distinguishedName')
        $results = $searcher.FindAll()

        $groups = foreach ($result in $results) {
            if (-not $result.Properties.Contains('name') -or -not $result.Properties.Contains('distinguishedName')) {
                throw $strings.MissingGroupProperties
            }
            $name = [string]$result.Properties['name'][0]
            $distinguishedName = [string]$result.Properties['distinguishedName'][0]
            [PSCustomObject]@{
                Name = $name
                DistinguishedName = $distinguishedName
                DisplayName = "$name - $distinguishedName"
            }
        }
        $groups | Sort-Object Name, DistinguishedName
    }
    finally {
        if ($null -ne $results) { $results.Dispose() }
        if ($null -ne $searcher) { $searcher.Dispose() }
        if ($null -ne $root) { $root.psbase.Dispose() }
    }
}

function Measure-DirectADGroupMember {
    <#
    .SYNOPSIS
        Counts direct members of a group using LDAP range retrieval.

    .PARAMETER DistinguishedName
        Distinguished name of the group to count.

    .OUTPUTS
        System.Int32. The number of direct members.

    .NOTES
        Author:  Fredrik Wall
        Email:   wall.fredrik@gmail.com
        Blog:    www.poweradmin.se
        Created: Not recorded
        Updated: 2026-12-13
        Version: Not recorded

        Changelog:
        2026-12-13 - Added ranged retrieval for direct group membership.

    .LINK
        https://github.com/FredrikWall/PowerShell/
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory = $true)]
        [ValidateNotNullOrEmpty()]
        [string]$DistinguishedName
    )

    $entry = $null
    $searcher = $null
    try {
        $entry = New-Object -TypeName System.DirectoryServices.DirectoryEntry -ArgumentList "LDAP://$DistinguishedName"
        $searcher = New-Object -TypeName System.DirectoryServices.DirectorySearcher -ArgumentList (, $entry)
        $searcher.SearchScope = [System.DirectoryServices.SearchScope]::Base
        $searcher.Filter = '(objectClass=group)'
        $start = 0
        $count = 0

        while ($true) {
            $searcher.PropertiesToLoad.Clear()
            [void]$searcher.PropertiesToLoad.Add("member;range=$start-*")
            $result = $searcher.FindOne()
            if ($null -eq $result) {
                throw ($strings.GroupNotFound -f $DistinguishedName)
            }

            $rangeNames = @($result.Properties.PropertyNames | Where-Object { $_ -like 'member;range=*' })
            if ($rangeNames.Count -gt 1) {
                throw $strings.MultipleRanges
            }
            if ($rangeNames.Count -eq 0) {
                if ($start -eq 0) {
                    if ($result.Properties.Contains('member')) {
                        return @($result.Properties['member']).Count
                    }
                    return 0
                }
                throw $strings.MissingRange
            }

            $rangeName = $rangeNames[0]
            if ($rangeName -notmatch '^member;range=(\d+)-(\d+|\*)$' -or [int]$Matches[1] -ne $start) {
                throw ($strings.UnexpectedRange -f $rangeName)
            }
            $rangeEnd = $Matches[2]
            $count += @($result.Properties[$rangeName]).Count
            if ($rangeEnd -eq '*') {
                return $count
            }
            if ([int]$rangeEnd -lt $start) {
                throw ($strings.InvalidRange -f $rangeName)
            }
            $start = [int]$rangeEnd + 1
        }
    }
    finally {
        if ($null -ne $searcher) { $searcher.Dispose() }
        if ($null -ne $entry) { $entry.psbase.Dispose() }
    }
}

[xml]$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Height="570" Width="720"
        MinHeight="540" MinWidth="600" WindowStartupLocation="CenterScreen"
        ResizeMode="CanResize" Background="#F5F5F5">
    <Window.Resources>
        <Style x:Key="ModernButton" TargetType="Button">
            <Setter Property="Background" Value="#0078D4"/>
            <Setter Property="Foreground" Value="White"/>
            <Setter Property="FontSize" Value="14"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="Padding" Value="15,8"/>
            <Setter Property="BorderThickness" Value="0"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border Background="{TemplateBinding Background}" CornerRadius="4" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
            <Style.Triggers>
                <Trigger Property="IsMouseOver" Value="True">
                    <Setter Property="Background" Value="#005A9E"/>
                </Trigger>
                <Trigger Property="IsPressed" Value="True">
                    <Setter Property="Background" Value="#004578"/>
                </Trigger>
            </Style.Triggers>
        </Style>
        <Style x:Key="RefreshButton" TargetType="Button" BasedOn="{StaticResource ModernButton}">
            <Setter Property="Background" Value="#28A745"/>
            <Style.Triggers>
                <Trigger Property="IsMouseOver" Value="True">
                    <Setter Property="Background" Value="#218838"/>
                </Trigger>
                <Trigger Property="IsPressed" Value="True">
                    <Setter Property="Background" Value="#1E7E34"/>
                </Trigger>
            </Style.Triggers>
        </Style>
        <Style x:Key="ClearButton" TargetType="Button" BasedOn="{StaticResource ModernButton}">
            <Setter Property="Background" Value="#FFC107"/>
            <Setter Property="Foreground" Value="#212529"/>
            <Style.Triggers>
                <Trigger Property="IsMouseOver" Value="True">
                    <Setter Property="Background" Value="#E0A800"/>
                </Trigger>
                <Trigger Property="IsPressed" Value="True">
                    <Setter Property="Background" Value="#C69500"/>
                </Trigger>
            </Style.Triggers>
        </Style>
        <Style TargetType="GroupBox">
            <Setter Property="Margin" Value="0,0,0,15"/>
            <Setter Property="Padding" Value="10"/>
            <Setter Property="BorderBrush" Value="#CED4DA"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Background" Value="White"/>
        </Style>
    </Window.Resources>

    <Grid Margin="20">
        <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>

        <Border Grid.Row="0" Background="#0078D4" CornerRadius="6" Padding="15,10" Margin="0,0,0,20">
            <StackPanel>
                <TextBlock x:Name="TitleText" FontSize="20" FontWeight="Bold" Foreground="White"/>
                <TextBlock x:Name="SubtitleText" FontSize="12" Foreground="#E3F2FD" Margin="0,5,0,0"/>
            </StackPanel>
        </Border>

        <StackPanel Grid.Row="1">
            <GroupBox x:Name="GroupSelectionBox">
                <Grid>
                    <Grid.ColumnDefinitions>
                        <ColumnDefinition Width="*"/>
                        <ColumnDefinition Width="Auto"/>
                    </Grid.ColumnDefinitions>
                    <ComboBox x:Name="GroupComboBox" Grid.Column="0" Height="36" FontSize="13"
                              IsEditable="True" IsTextSearchEnabled="True" DisplayMemberPath="DisplayName"/>
                    <Button x:Name="RefreshButton" Grid.Column="1" Style="{StaticResource RefreshButton}"
                            Margin="10,0,0,0" Width="115"/>
                </Grid>
            </GroupBox>

            <GroupBox x:Name="CountBox">
                <StackPanel>
                    <TextBlock x:Name="SelectedGroupText" FontSize="13" MaxHeight="52"
                               Foreground="#495057" TextWrapping="Wrap" TextTrimming="CharacterEllipsis" Margin="0,5,0,0"/>
                    <TextBlock x:Name="CountText" Text="-" FontSize="48" FontWeight="Bold"
                               Foreground="#212529" HorizontalAlignment="Center" Margin="0,12,0,12"/>
                    <TextBlock x:Name="NestedGroupsText" FontSize="12"
                               Foreground="#495057" HorizontalAlignment="Center" Margin="0,0,0,5"/>
                </StackPanel>
            </GroupBox>
        </StackPanel>

        <StackPanel Grid.Row="2" Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,5,0,0">
            <Button x:Name="CountButton" Style="{StaticResource ModernButton}" Width="125" Margin="0,0,10,0"/>
            <Button x:Name="CopyButton" Style="{StaticResource ModernButton}" Width="100" Margin="0,0,10,0"/>
            <Button x:Name="ClearButton" Style="{StaticResource ClearButton}" Width="90" Margin="0,0,10,0"/>
            <Button x:Name="CloseButton" Style="{StaticResource ModernButton}" Width="90"/>
        </StackPanel>

        <Border Grid.Row="3" Background="#212529" CornerRadius="4" Padding="10,8" Margin="0,15,0,0">
            <TextBlock x:Name="StatusTextBlock" Foreground="White" FontSize="12" TextTrimming="CharacterEllipsis"/>
        </Border>
    </Grid>
</Window>
'@

$reader = New-Object System.Xml.XmlNodeReader $xaml
$window = [Windows.Markup.XamlReader]::Load($reader)
$groupComboBox = $window.FindName('GroupComboBox')
$selectedGroupText = $window.FindName('SelectedGroupText')
$countText = $window.FindName('CountText')
$statusTextBlock = $window.FindName('StatusTextBlock')
$refreshButton = $window.FindName('RefreshButton')
$countButton = $window.FindName('CountButton')
$copyButton = $window.FindName('CopyButton')
$clearButton = $window.FindName('ClearButton')
$closeButton = $window.FindName('CloseButton')
$window.Title = $strings.Title
$window.FindName('TitleText').Text = $strings.Title
$window.FindName('SubtitleText').Text = $strings.Subtitle
$window.FindName('GroupSelectionBox').Header = $strings.SelectGroup
$groupComboBox.ToolTip = $strings.SearchGroup
$refreshButton.Content = $strings.Refresh
$window.FindName('CountBox').Header = $strings.CountHeader
$selectedGroupText.Text = $strings.SelectGroup
$window.FindName('NestedGroupsText').Text = $strings.NestedGroups
$countButton.Content = $strings.CountAgain
$copyButton.Content = $strings.Copy
$clearButton.Content = $strings.Clear
$closeButton.Content = $strings.Close
$statusTextBlock.Text = $strings.Ready
$lastCount = $null

$updateCount = {
    $script:lastCount = $null
    $countText.Text = '-'
    $group = $groupComboBox.SelectedItem
    if ($null -eq $group) {
        $selectedGroupText.Text = $strings.SelectGroup
        return
    }

    $selectedGroupText.Text = $group.DisplayName
    try {
        $statusTextBlock.Text = $strings.Counting
        $window.Cursor = [System.Windows.Input.Cursors]::Wait
        $script:lastCount = Measure-DirectADGroupMember -DistinguishedName $group.DistinguishedName
        $countText.Text = [string]$script:lastCount
        $statusTextBlock.Text = $strings.CountComplete
    }
    catch {
        $statusTextBlock.Text = $strings.CountFailed
        [System.Windows.MessageBox]::Show(
            $_.Exception.Message,
            $strings.CountErrorTitle,
            [System.Windows.MessageBoxButton]::OK,
            [System.Windows.MessageBoxImage]::Error
        ) | Out-Null
    }
    finally {
        $window.Cursor = [System.Windows.Input.Cursors]::Arrow
    }
}

$loadGroups = {
    $groupComboBox.ItemsSource = $null
    $groupComboBox.Text = ''
    $selectedGroupText.Text = $strings.SelectGroup
    $countText.Text = '-'
    $script:lastCount = $null
    try {
        $statusTextBlock.Text = $strings.LoadingGroups
        $window.Cursor = [System.Windows.Input.Cursors]::Wait
        $groups = @(Get-AvailableADGroup)
        $groupComboBox.ItemsSource = $groups
        $statusTextBlock.Text = $strings.GroupsLoaded -f $groups.Count
    }
    catch {
        $statusTextBlock.Text = $strings.LoadFailed
        [System.Windows.MessageBox]::Show(
            $_.Exception.Message,
            $strings.LoadErrorTitle,
            [System.Windows.MessageBoxButton]::OK,
            [System.Windows.MessageBoxImage]::Error
        ) | Out-Null
    }
    finally {
        $window.Cursor = [System.Windows.Input.Cursors]::Arrow
    }
}

$groupComboBox.Add_SelectionChanged($updateCount)
$refreshButton.Add_Click($loadGroups)
$countButton.Add_Click({ & $updateCount })
$copyButton.Add_Click({
    if ($null -eq $script:lastCount -or $null -eq $groupComboBox.SelectedItem) {
        $statusTextBlock.Text = $strings.SelectBeforeCopy
        return
    }
    try {
        $group = $groupComboBox.SelectedItem
        [System.Windows.Clipboard]::SetText("$($strings.CopyGroup): $($group.Name)`r`n$($strings.CopyDistinguishedName): $($group.DistinguishedName)`r`n$($strings.CopyMembers): $script:lastCount")
        $statusTextBlock.Text = $strings.CopyComplete
    }
    catch {
        $statusTextBlock.Text = $strings.CopyFailed
        [System.Windows.MessageBox]::Show(
            $_.Exception.Message,
            $strings.CopyErrorTitle,
            [System.Windows.MessageBoxButton]::OK,
            [System.Windows.MessageBoxImage]::Error
        ) | Out-Null
    }
})
$clearButton.Add_Click({
    $groupComboBox.SelectedItem = $null
    $groupComboBox.Text = ''
    $selectedGroupText.Text = $strings.SelectGroup
    $countText.Text = '-'
    $script:lastCount = $null
    $statusTextBlock.Text = $strings.Ready
})
$closeButton.Add_Click({ $window.Close() })
$window.Add_ContentRendered({ & $loadGroups })
$window.ShowDialog() | Out-Null
