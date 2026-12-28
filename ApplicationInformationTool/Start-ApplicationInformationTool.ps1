<#
.SYNOPSIS
    Opens the unified EXE and MSI Application Information Tool.

.DESCRIPTION
    A standalone Windows Presentation Foundation (WPF) application for reading
    metadata from executable (.exe) files and Windows Installer (.msi)
    packages. The selected file is read without being executed or installed.

    For EXE files, the tool reads Product Name, Product Version, Company
    Name, and Language from the version resource, and Architecture from the
    PE header. For MSI packages, it reads Product Name, Product Version,
    Manufacturer, Product Code, and Product Language from the Property table,
    and Architecture from Summary Information, in read-only mode.

    Architecture describes the EXE file or MSI package platform. An EXE
    bootstrapper may install an application with a different architecture.
    Unrecognized or missing architecture information is shown as Unknown.

    Browse opens a file picker and extracts information automatically.
    Get Information refreshes the results, Copy to Clipboard copies a
    timestamped report including architecture, and Clear resets the form.
    Missing metadata values are shown as N/A. The compact interface can be
    scrolled when the window is too small to display all controls. The WPF
    interface and both metadata readers are embedded in this single script.

.EXAMPLE
    .\Start-ApplicationInformationTool.ps1

    Opens the unified EXE and MSI Application Information Tool.

.EXAMPLE
    powershell.exe -ExecutionPolicy Bypass -File ".\Start-ApplicationInformationTool.ps1"

    Starts the tool in Windows PowerShell when the current execution policy
    does not allow local scripts.

.EXAMPLE
    Get-Help .\Start-ApplicationInformationTool.ps1 -Full

    Displays the complete help for the tool.

.INPUTS
    None. This script does not accept pipeline input.

.OUTPUTS
    None. Application information is displayed in the WPF window.

.NOTES
    Author:  Fredrik Wall
    Email:   wall.fredrik@gmail.com
    Blog:    www.poweradmin.se
    Created: Not recorded
    Updated: 2026-12-28
    Version: 1.1

    Requirements: Windows PowerShell 5.1 or later and WPF. Windows Installer
    is required to read MSI packages.

    Keyboard shortcuts:
    Ctrl+O - Browse for a file
    Ctrl+G - Get information
    Ctrl+C - Copy the report when focus is outside a text box
    Esc    - Clear the form

    Changelog:
    1.1 (2026-12-28) - Added EXE and MSI architecture detection and clipboard
                       reporting; made the interface compact and scrollable.
    1.0              - Initial unified EXE and MSI information tool.

.LINK
    https://github.com/FredrikWall/PowerShell/
#>

[CmdletBinding()]
param ()

Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase

function Get-ExeApplicationInformation {
    <#
    .SYNOPSIS
        Reads metadata from an executable file.

    .DESCRIPTION
        Reads product details from the EXE file version resource and
        architecture from its PE header. Unknown is returned for unsupported
        or unrecognized headers. The executable is not run; a bootstrapper's
        architecture may differ from that of the application it installs.

    .PARAMETER Path
        Path to an existing .exe file.

    .EXAMPLE
        Get-ExeApplicationInformation -Path 'C:\Setup\Example.exe'

    .OUTPUTS
        PSCustomObject with ProductName, ProductVersion, CompanyName, Language,
        and Architecture.
    .LINK
        https://github.com/FredrikWall/PowerShell/

    .NOTES
        Author:  Fredrik Wall
        Email:   wall.fredrik@gmail.com
        Blog:    www.poweradmin.se
        Created: Not recorded
        Updated: 2026-12-28
        Version: 1.1

        Changelog:
        1.1 (2026-12-28) - Added architecture from the EXE PE header.

    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory = $true)]
        [ValidateNotNullOrEmpty()]
        [string]$Path
    )

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw "EXE file not found: $Path"
    }
    if ([System.IO.Path]::GetExtension($Path) -ine '.exe') {
        throw "Expected an EXE file: $Path"
    }

    try {
        $filePath = (Get-Item -LiteralPath $Path -ErrorAction Stop).FullName
        $versionInfo = [System.Diagnostics.FileVersionInfo]::GetVersionInfo($filePath)
        return [PSCustomObject]@{
            ProductName    = $versionInfo.ProductName
            ProductVersion = $versionInfo.ProductVersion
            CompanyName    = $versionInfo.CompanyName
            Language       = $versionInfo.Language
            Architecture   = Get-ExeArchitecture -Path $filePath
        }
    }
    catch {
        throw "Failed to read EXE application information from '$Path': $($_.Exception.Message)"
    }
}

function Get-ExeArchitecture {
    <#
    .SYNOPSIS
        Identifies the architecture of an EXE file from its PE header.

    .DESCRIPTION
        Reads the PE machine type without executing the file. Returns Unknown
        for an unrecognized, unsupported, or incomplete header. The EXE may
        be a bootstrapper for an application with a different architecture.

    .PARAMETER Path
        Path to the executable file.

    .OUTPUTS
        System.String. The architecture or Unknown.
    #>
    param (
        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    $stream = $null
    $reader = $null
    try {
        $stream = [System.IO.File]::OpenRead($Path)
        if ($stream.Length -lt 64) {
            return 'Unknown'
        }

        $reader = New-Object System.IO.BinaryReader($stream)
        if ($reader.ReadUInt16() -ne 0x5A4D) {
            return 'Unknown'
        }

        $stream.Position = 0x3C
        $peOffset = $reader.ReadInt32()
        if ($peOffset -lt 64 -or $peOffset -gt ($stream.Length - 6)) {
            return 'Unknown'
        }

        $stream.Position = $peOffset
        if ($reader.ReadUInt32() -ne 0x00004550) {
            return 'Unknown'
        }

        switch ($reader.ReadUInt16()) {
            0x014C { return '32-bit (x86)' }
            0x8664 { return '64-bit (x64)' }
            0x0200 { return '64-bit (Intel Itanium)' }
            0x01C0 { return '32-bit (ARM)' }
            0x01C4 { return '32-bit (ARM)' }
            0xAA64 { return '64-bit (ARM64)' }
            default { return 'Unknown' }
        }
    }
    finally {
        if ($null -ne $reader) {
            $reader.Dispose()
        }
        elseif ($null -ne $stream) {
            $stream.Dispose()
        }
    }
}

function Get-MsiApplicationInformation {
    <#
    .SYNOPSIS
        Reads metadata from a Windows Installer package.

    .DESCRIPTION
        Opens the MSI database in read-only mode and reads product details
        from the Property table and architecture from Summary Information.
        An unsupported or missing platform is returned as Unknown. The package
        is not installed.

    .PARAMETER Path
        Path to an existing .msi file.

    .EXAMPLE
        Get-MsiApplicationInformation -Path 'C:\Packages\Example.msi'

    .OUTPUTS
        PSCustomObject with ProductName, ProductVersion, Manufacturer,
        ProductCode, ProductLanguage, and Architecture.
    .LINK
        https://github.com/FredrikWall/PowerShell/

    .NOTES
        Author:  Fredrik Wall
        Email:   wall.fredrik@gmail.com
        Blog:    www.poweradmin.se
        Created: Not recorded
        Updated: 2026-12-28
        Version: 1.1

        Changelog:
        1.1 (2026-12-28) - Added architecture from Summary Information.

    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory = $true)]
        [ValidateNotNullOrEmpty()]
        [string]$Path
    )

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw "MSI file not found: $Path"
    }
    if ([System.IO.Path]::GetExtension($Path) -ine '.msi') {
        throw "Expected an MSI file: $Path"
    }

    $installer = $null
    $database = $null
    $summaryInformation = $null
    $view = $null
    $record = $null
    try {
        $installer = New-Object -ComObject WindowsInstaller.Installer
        $filePath = (Get-Item -LiteralPath $Path -ErrorAction Stop).FullName
        $database = $installer.OpenDatabase($filePath, 0)
        $summaryInformation = $installer.SummaryInformation($filePath, 0)
        $platform = ([string]$summaryInformation.Property(7) -split ';', 2)[0].Trim()
        $architecture = switch -Regex ($platform) {
            '^Intel$' { '32-bit (x86)'; break }
            '^x64$' { '64-bit (x64)'; break }
            '^Intel64$' { '64-bit (Intel Itanium)'; break }
            '^Arm$' { '32-bit (ARM)'; break }
            '^Arm64$' { '64-bit (ARM64)'; break }
            default { 'Unknown' }
        }

        $view = $database.OpenView('SELECT `Property`, `Value` FROM `Property`')
        $null = $view.Execute()

        $properties = @{}
        while ($null -ne ($record = $view.Fetch())) {
            $name = $record.StringData(1)
            if ($name) {
                $properties[$name] = $record.StringData(2)
            }
            [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($record)
            $record = $null
        }

        return [PSCustomObject]@{
            ProductName     = $properties['ProductName']
            ProductVersion  = $properties['ProductVersion']
            Manufacturer    = $properties['Manufacturer']
            ProductCode     = $properties['ProductCode']
            ProductLanguage = $properties['ProductLanguage']
            Architecture    = $architecture
        }
    }
    catch {
        throw "Failed to read MSI application information from '$Path': $($_.Exception.Message)"
    }
    finally {
        foreach ($comObject in @($record, $view, $summaryInformation, $database, $installer)) {
            if ($null -ne $comObject -and [System.Runtime.InteropServices.Marshal]::IsComObject($comObject)) {
                [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($comObject)
            }
        }
    }
}

[xml]$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Application Information Tool"
        Height="620"
        Width="720"
        MinHeight="560"
        MinWidth="600"
        WindowStartupLocation="CenterScreen"
        ResizeMode="CanResize"
        Background="#F5F5F5">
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
                        <Border Background="{TemplateBinding Background}"
                                CornerRadius="4"
                                Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center"
                                              VerticalAlignment="Center"/>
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
        <Style x:Key="BrowseButton" TargetType="Button" BasedOn="{StaticResource ModernButton}">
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
            <Style.Triggers>
                <Trigger Property="IsMouseOver" Value="True">
                    <Setter Property="Background" Value="#E0A800"/>
                </Trigger>
                <Trigger Property="IsPressed" Value="True">
                    <Setter Property="Background" Value="#C69500"/>
                </Trigger>
            </Style.Triggers>
        </Style>
        <Style x:Key="ReadOnlyTextBox" TargetType="TextBox">
            <Setter Property="Background" Value="White"/>
            <Setter Property="BorderBrush" Value="#CED4DA"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Padding" Value="10,6"/>
            <Setter Property="FontSize" Value="13"/>
            <Setter Property="VerticalContentAlignment" Value="Center"/>
            <Setter Property="IsReadOnly" Value="True"/>
        </Style>
        <Style TargetType="GroupBox">
            <Setter Property="Margin" Value="0,0,0,10"/>
            <Setter Property="Padding" Value="8"/>
            <Setter Property="BorderBrush" Value="#CED4DA"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Background" Value="White"/>
        </Style>
        <Style TargetType="Label">
            <Setter Property="FontSize" Value="13"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="Foreground" Value="#212529"/>
        </Style>
    </Window.Resources>

    <Grid Margin="15">
        <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
            <RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>

        <Border Grid.Row="0" Background="#0078D4" CornerRadius="6" Padding="15,10" Margin="0,0,0,12">
            <StackPanel>
                <TextBlock Text="Application Information Tool" FontSize="20" FontWeight="Bold" Foreground="White"/>
                <TextBlock Text="Extract metadata and architecture from EXE and MSI packages" FontSize="12" Foreground="#E3F2FD" Margin="0,5,0,0"/>
            </StackPanel>
        </Border>

        <ScrollViewer Grid.Row="1"
                      VerticalScrollBarVisibility="Auto"
                      HorizontalScrollBarVisibility="Disabled">
            <StackPanel>
                <GroupBox Header="Select Application File">
                    <Grid>
                        <Grid.ColumnDefinitions>
                            <ColumnDefinition Width="*"/>
                            <ColumnDefinition Width="Auto"/>
                        </Grid.ColumnDefinitions>
                        <TextBox x:Name="FilePathTextBox" Grid.Column="0" Style="{StaticResource ReadOnlyTextBox}" ToolTip="Path to an EXE or MSI file"/>
                        <Button x:Name="BrowseButton" Grid.Column="1" Content="Browse..." Style="{StaticResource BrowseButton}" Margin="10,0,0,0" Width="100"/>
                    </Grid>
                </GroupBox>

                <GroupBox Header="Application Information">
                    <Grid>
                        <Grid.ColumnDefinitions>
                            <ColumnDefinition Width="Auto"/>
                            <ColumnDefinition Width="*"/>
                        </Grid.ColumnDefinitions>
                        <Grid.RowDefinitions>
                            <RowDefinition Height="Auto"/>
                            <RowDefinition Height="Auto"/>
                            <RowDefinition Height="Auto"/>
                            <RowDefinition Height="Auto"/>
                            <RowDefinition Height="Auto"/>
                            <RowDefinition Height="Auto"/>
                        </Grid.RowDefinitions>
                        <Label Grid.Row="0" Content="Product Name:" Margin="0,2,12,2" VerticalAlignment="Center"/>
                        <TextBox x:Name="ProductNameTextBox" Grid.Row="0" Grid.Column="1" Style="{StaticResource ReadOnlyTextBox}" Margin="0,2"/>
                        <Label Grid.Row="1" Content="Product Version:" Margin="0,2,12,2" VerticalAlignment="Center"/>
                        <TextBox x:Name="ProductVersionTextBox" Grid.Row="1" Grid.Column="1" Style="{StaticResource ReadOnlyTextBox}" Margin="0,2"/>
                        <Label x:Name="CompanyLabel" Grid.Row="2" Content="Company / Manufacturer:" Margin="0,2,12,2" VerticalAlignment="Center"/>
                        <TextBox x:Name="CompanyTextBox" Grid.Row="2" Grid.Column="1" Style="{StaticResource ReadOnlyTextBox}" Margin="0,2"/>
                        <Label x:Name="ProductCodeLabel" Grid.Row="3" Content="Product Code:" Margin="0,2,12,2" VerticalAlignment="Center"/>
                        <TextBox x:Name="ProductCodeTextBox" Grid.Row="3" Grid.Column="1" Style="{StaticResource ReadOnlyTextBox}" Margin="0,2"/>
                        <Label x:Name="LanguageLabel" Grid.Row="4" Content="Language:" Margin="0,2,12,2" VerticalAlignment="Center"/>
                        <TextBox x:Name="LanguageTextBox" Grid.Row="4" Grid.Column="1" Style="{StaticResource ReadOnlyTextBox}" Margin="0,2"/>
                        <Label Grid.Row="5" Content="Architecture:" Margin="0,2,12,2" VerticalAlignment="Center"/>
                        <TextBox x:Name="ArchitectureTextBox" Grid.Row="5" Grid.Column="1" Style="{StaticResource ReadOnlyTextBox}" Margin="0,2"/>
                    </Grid>
                </GroupBox>

                <Grid Margin="0,5,0,0">
                    <Grid.ColumnDefinitions>
                        <ColumnDefinition Width="*"/>
                        <ColumnDefinition Width="Auto"/>
                        <ColumnDefinition Width="Auto"/>
                        <ColumnDefinition Width="Auto"/>
                    </Grid.ColumnDefinitions>
                    <Button x:Name="GetButton" Grid.Column="1" Content="Get Information" Style="{StaticResource ModernButton}" Width="145" Margin="0,0,10,0"/>
                    <Button x:Name="CopyButton" Grid.Column="2" Content="Copy to Clipboard" Style="{StaticResource ModernButton}" Width="150" Margin="0,0,10,0"/>
                    <Button x:Name="ClearButton" Grid.Column="3" Content="Clear" Style="{StaticResource ClearButton}" Width="90"/>
                </Grid>
            </StackPanel>
        </ScrollViewer>

        <Border Grid.Row="2" Background="#212529" CornerRadius="4" Padding="10,8" Margin="0,15,0,0">
            <TextBlock x:Name="StatusTextBlock" Text="Ready" Foreground="White" FontSize="12"/>
        </Border>
    </Grid>
</Window>
'@
$reader = New-Object System.Xml.XmlNodeReader $xaml
$window = [Windows.Markup.XamlReader]::Load($reader)

$filePathTextBox = $window.FindName('FilePathTextBox')
$productNameTextBox = $window.FindName('ProductNameTextBox')
$productVersionTextBox = $window.FindName('ProductVersionTextBox')
$companyLabel = $window.FindName('CompanyLabel')
$companyTextBox = $window.FindName('CompanyTextBox')
$productCodeLabel = $window.FindName('ProductCodeLabel')
$productCodeTextBox = $window.FindName('ProductCodeTextBox')
$languageLabel = $window.FindName('LanguageLabel')
$languageTextBox = $window.FindName('LanguageTextBox')
$architectureTextBox = $window.FindName('ArchitectureTextBox')
$browseButton = $window.FindName('BrowseButton')
$getButton = $window.FindName('GetButton')
$copyButton = $window.FindName('CopyButton')
$clearButton = $window.FindName('ClearButton')
$statusTextBlock = $window.FindName('StatusTextBlock')

function Set-InformationFields {
    <#
    .SYNOPSIS
        Displays application information in the form.

    .NOTES
        Author:  Fredrik Wall
        Email:   wall.fredrik@gmail.com
        Blog:    www.poweradmin.se
        Created: Not recorded
        Updated: Not recorded
        Version: Not recorded

        Changelog:
        No previous changes recorded.

    .LINK
        https://github.com/FredrikWall/PowerShell/
    #>

    param (
        [Parameter(Mandatory = $true)]
        [System.Collections.IDictionary]$Information
    )

    $productNameTextBox.Text = if ($Information.ProductName) { $Information.ProductName } else { 'N/A' }
    $productVersionTextBox.Text = if ($Information.ProductVersion) { $Information.ProductVersion } else { 'N/A' }
    $companyTextBox.Text = if ($Information.Company) { $Information.Company } else { 'N/A' }
    $productCodeTextBox.Text = if ($Information.ProductCode) { $Information.ProductCode } else { 'N/A' }
    $languageTextBox.Text = if ($Information.Language) { $Information.Language } else { 'N/A' }
    $architectureTextBox.Text = if ($Information.Architecture) { $Information.Architecture } else { 'N/A' }
}

function Clear-InformationFields {
    <#
    .SYNOPSIS
        Clears the application information fields.

    .NOTES
        Author:  Fredrik Wall
        Email:   wall.fredrik@gmail.com
        Blog:    www.poweradmin.se
        Created: Not recorded
        Updated: Not recorded
        Version: Not recorded

        Changelog:
        No previous changes recorded.

    .LINK
        https://github.com/FredrikWall/PowerShell/
    #>

    $productNameTextBox.Clear()
    $productVersionTextBox.Clear()
    $companyTextBox.Clear()
    $productCodeTextBox.Clear()
    $languageTextBox.Clear()
    $architectureTextBox.Clear()
}

function Get-SelectedApplicationInformation {
    <#
    .SYNOPSIS
        Reads information from the selected application file.

    .NOTES
        Author:  Fredrik Wall
        Email:   wall.fredrik@gmail.com
        Blog:    www.poweradmin.se
        Created: Not recorded
        Updated: Not recorded
        Version: Not recorded

        Changelog:
        No previous changes recorded.

    .LINK
        https://github.com/FredrikWall/PowerShell/
    #>

    $path = $filePathTextBox.Text
    if ([string]::IsNullOrWhiteSpace($path)) {
        throw 'Select an EXE or MSI file first.'
    }

    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        throw "The selected file does not exist: $path"
    }

    $extension = [System.IO.Path]::GetExtension($path)
    switch ($extension.ToLowerInvariant()) {
        '.exe' {
            $companyLabel.Content = 'Company Name:'
            $productCodeLabel.Visibility = 'Collapsed'
            $productCodeTextBox.Visibility = 'Collapsed'
            $languageLabel.Content = 'Language:'

            $information = Get-ExeApplicationInformation -Path $path
            return @{
                Type = 'EXE'
                ProductName = $information.ProductName
                ProductVersion = $information.ProductVersion
                Company = $information.CompanyName
                ProductCode = $null
                Language = $information.Language
                Architecture = $information.Architecture
            }
        }
        '.msi' {
            $companyLabel.Content = 'Manufacturer:'
            $productCodeLabel.Visibility = 'Visible'
            $productCodeTextBox.Visibility = 'Visible'
            $languageLabel.Content = 'Product Language:'

            $information = Get-MsiApplicationInformation -Path $path
            return @{
                Type = 'MSI'
                ProductName = $information.ProductName
                ProductVersion = $information.ProductVersion
                Company = $information.Manufacturer
                ProductCode = $information.ProductCode
                Language = $information.ProductLanguage
                Architecture = $information.Architecture
            }
        }
        default {
            throw 'Only .exe and .msi files are supported.'
        }
    }
}

$browseButton.Add_Click({
    $dialog = New-Object Microsoft.Win32.OpenFileDialog
    $dialog.Filter = 'Application packages (*.exe;*.msi)|*.exe;*.msi|Executable files (*.exe)|*.exe|Windows Installer packages (*.msi)|*.msi|All files (*.*)|*.*'
    $dialog.Title = 'Select an EXE or MSI file'
    $dialog.CheckFileExists = $true

    if ($dialog.ShowDialog()) {
        $filePathTextBox.Text = $dialog.FileName
        $getButton.RaiseEvent(
            (New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Button]::ClickEvent))
        )
    }
})

$getButton.Add_Click({
    Clear-InformationFields
    try {
        $statusTextBlock.Text = 'Reading application information...'
        $window.Cursor = [System.Windows.Input.Cursors]::Wait
        $information = Get-SelectedApplicationInformation
        Set-InformationFields -Information $information
        $statusTextBlock.Text = "$($information.Type) information extracted successfully."
    }
    catch {
        $statusTextBlock.Text = 'Unable to read application information.'
        [System.Windows.MessageBox]::Show(
            $_.Exception.Message,
            'Unable to read file',
            [System.Windows.MessageBoxButton]::OK,
            [System.Windows.MessageBoxImage]::Error
        ) | Out-Null
    }
    finally {
        $window.Cursor = [System.Windows.Input.Cursors]::Arrow
    }
})

$copyButton.Add_Click({
    if ([string]::IsNullOrWhiteSpace($productNameTextBox.Text)) {
        $statusTextBlock.Text = 'Read a file before copying its information.'
        return
    }

    try {
        $type = [System.IO.Path]::GetExtension($filePathTextBox.Text).TrimStart('.').ToUpperInvariant()
        $report = @"
$type Application Information
==============================
File Path:         $($filePathTextBox.Text)
Product Name:      $($productNameTextBox.Text)
Product Version:   $($productVersionTextBox.Text)
$($companyLabel.Content) $($companyTextBox.Text)
$(if ($productCodeTextBox.Visibility -eq 'Visible') { "Product Code:      $($productCodeTextBox.Text)`r`n" })$($languageLabel.Content) $($languageTextBox.Text)
Architecture:      $($architectureTextBox.Text)
==============================
Generated: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
"@
        [System.Windows.Clipboard]::SetText($report)
        $statusTextBlock.Text = 'Application information copied to the clipboard.'
    }
    catch {
        $statusTextBlock.Text = 'Unable to copy information to the clipboard.'
        [System.Windows.MessageBox]::Show(
            $_.Exception.Message,
            'Clipboard error',
            [System.Windows.MessageBoxButton]::OK,
            [System.Windows.MessageBoxImage]::Error
        ) | Out-Null
    }
})

$clearButton.Add_Click({
    $filePathTextBox.Clear()
    Clear-InformationFields
    $companyLabel.Content = 'Company / Manufacturer:'
    $productCodeLabel.Visibility = 'Visible'
    $productCodeTextBox.Visibility = 'Visible'
    $languageLabel.Content = 'Language:'
    $statusTextBlock.Text = 'Ready'
})

$window.Add_KeyDown({
    param ($sender, $eventArgs)

    if ($eventArgs.Key -eq 'O' -and $eventArgs.KeyboardDevice.Modifiers -eq 'Control') {
        $browseButton.RaiseEvent(
            (New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Button]::ClickEvent))
        )
        $eventArgs.Handled = $true
    }
    elseif ($eventArgs.Key -eq 'G' -and $eventArgs.KeyboardDevice.Modifiers -eq 'Control') {
        $getButton.RaiseEvent(
            (New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Button]::ClickEvent))
        )
        $eventArgs.Handled = $true
    }
    elseif ($eventArgs.Key -eq 'C' -and $eventArgs.KeyboardDevice.Modifiers -eq 'Control' -and
        $window.FocusManager.FocusedElement -isnot [System.Windows.Controls.TextBox]) {
        $copyButton.RaiseEvent(
            (New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Button]::ClickEvent))
        )
        $eventArgs.Handled = $true
    }
    elseif ($eventArgs.Key -eq 'Escape') {
        $clearButton.RaiseEvent(
            (New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Button]::ClickEvent))
        )
        $eventArgs.Handled = $true
    }
})

$statusTextBlock.Text = 'Ready | Ctrl+O: Browse | Ctrl+G: Get information | Esc: Clear'
$window.ShowDialog() | Out-Null
