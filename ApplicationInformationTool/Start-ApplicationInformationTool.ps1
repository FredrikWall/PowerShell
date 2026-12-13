<#
.SYNOPSIS
    Opens the unified EXE and MSI Application Information Tool.

.DESCRIPTION
    A standalone Windows Presentation Foundation (WPF) application for reading
    metadata from executable (.exe) files and Windows Installer (.msi)
    packages. The selected file is read without being executed or installed.

    EXE metadata is read from the file's version resource and includes Product
    Name, Product Version, Company Name, and Language. MSI metadata is read
    from the Property table in read-only mode and includes Product Name,
    Product Version, Manufacturer, Product Code, and Product Language.

    Browse opens a file picker and extracts information automatically.
    Get Information refreshes the results, Copy to Clipboard copies a
    timestamped report, and Clear resets the form. Missing values are shown
    as N/A. The WPF interface and both metadata readers are embedded in this
    single script file.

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
    Updated: Not recorded
    Version: 1.0

    Requirements: Windows PowerShell 5.1 or later and WPF. Windows Installer
    is required to read MSI packages.

    Keyboard shortcuts:
    Ctrl+O - Browse for a file
    Ctrl+G - Get information
    Ctrl+C - Copy the report when focus is outside a text box
    Esc    - Clear the form

    Changelog:
    No previous changes recorded.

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
        Reads Product Name, Product Version, Company Name, and Language from
        the EXE file version resource. The executable is not run.

    .PARAMETER Path
        Path to an existing .exe file.

    .EXAMPLE
        Get-ExeApplicationInformation -Path 'C:\Setup\Example.exe'

    .OUTPUTS
        PSCustomObject with ProductName, ProductVersion, CompanyName, and Language.
    .LINK
        https://github.com/FredrikWall/PowerShell/

    .NOTES
        Author:  Fredrik Wall
        Email:   wall.fredrik@gmail.com
        Blog:    www.poweradmin.se
        Created: Not recorded
        Updated: Not recorded
        Version: Not recorded

        Changelog:
        No previous changes recorded.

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
        $versionInfo = [System.Diagnostics.FileVersionInfo]::GetVersionInfo(
            (Get-Item -LiteralPath $Path -ErrorAction Stop).FullName
        )
        return [PSCustomObject]@{
            ProductName    = $versionInfo.ProductName
            ProductVersion = $versionInfo.ProductVersion
            CompanyName    = $versionInfo.CompanyName
            Language       = $versionInfo.Language
        }
    }
    catch {
        throw "Failed to read EXE application information from '$Path': $($_.Exception.Message)"
    }
}

function Get-MsiApplicationInformation {
    <#
    .SYNOPSIS
        Reads metadata from a Windows Installer package.

    .DESCRIPTION
        Opens the MSI database in read-only mode and reads ProductName,
        ProductVersion, Manufacturer, ProductCode, and ProductLanguage from
        the Property table. The package is not installed.

    .PARAMETER Path
        Path to an existing .msi file.

    .EXAMPLE
        Get-MsiApplicationInformation -Path 'C:\Packages\Example.msi'

    .OUTPUTS
        PSCustomObject with ProductName, ProductVersion, Manufacturer,
        ProductCode, and ProductLanguage.
    .LINK
        https://github.com/FredrikWall/PowerShell/

    .NOTES
        Author:  Fredrik Wall
        Email:   wall.fredrik@gmail.com
        Blog:    www.poweradmin.se
        Created: Not recorded
        Updated: Not recorded
        Version: Not recorded

        Changelog:
        No previous changes recorded.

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
    $view = $null
    $record = $null
    try {
        $installer = New-Object -ComObject WindowsInstaller.Installer
        $database = $installer.OpenDatabase((Get-Item -LiteralPath $Path -ErrorAction Stop).FullName, 0)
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
        }
    }
    catch {
        throw "Failed to read MSI application information from '$Path': $($_.Exception.Message)"
    }
    finally {
        foreach ($comObject in @($record, $view, $database, $installer)) {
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
        Height="690"
        Width="720"
        MinHeight="620"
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
            <Setter Property="Padding" Value="10,8"/>
            <Setter Property="FontSize" Value="13"/>
            <Setter Property="VerticalContentAlignment" Value="Center"/>
            <Setter Property="IsReadOnly" Value="True"/>
        </Style>
        <Style TargetType="GroupBox">
            <Setter Property="Margin" Value="0,0,0,15"/>
            <Setter Property="Padding" Value="10"/>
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

    <Grid Margin="20">
        <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>

        <Border Grid.Row="0" Background="#0078D4" CornerRadius="6" Padding="15,10" Margin="0,0,0,20">
            <StackPanel>
                <TextBlock Text="Application Information Tool" FontSize="20" FontWeight="Bold" Foreground="White"/>
                <TextBlock Text="Extract metadata from EXE and MSI packages" FontSize="12" Foreground="#E3F2FD" Margin="0,5,0,0"/>
            </StackPanel>
        </Border>

        <StackPanel Grid.Row="1">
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
                    <Grid.RowDefinitions>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="Auto"/>
                    </Grid.RowDefinitions>
                    <Label Grid.Row="0" Content="Product Name:" Margin="0,4"/>
                    <TextBox x:Name="ProductNameTextBox" Grid.Row="1" Style="{StaticResource ReadOnlyTextBox}" Margin="0,0,0,8"/>
                    <Label Grid.Row="2" Content="Product Version:" Margin="0,4"/>
                    <TextBox x:Name="ProductVersionTextBox" Grid.Row="3" Style="{StaticResource ReadOnlyTextBox}" Margin="0,0,0,8"/>
                    <Label x:Name="CompanyLabel" Grid.Row="4" Content="Company / Manufacturer:" Margin="0,4"/>
                    <TextBox x:Name="CompanyTextBox" Grid.Row="5" Style="{StaticResource ReadOnlyTextBox}" Margin="0,0,0,8"/>
                    <Label x:Name="ProductCodeLabel" Grid.Row="6" Content="Product Code:" Margin="0,4"/>
                    <TextBox x:Name="ProductCodeTextBox" Grid.Row="7" Style="{StaticResource ReadOnlyTextBox}" Margin="0,0,0,8"/>
                    <Label x:Name="LanguageLabel" Grid.Row="8" Content="Language:" Margin="0,4"/>
                    <TextBox x:Name="LanguageTextBox" Grid.Row="9" Style="{StaticResource ReadOnlyTextBox}"/>
                </Grid>
            </GroupBox>
        </StackPanel>

        <Grid Grid.Row="2" Margin="0,5,0,0">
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

        <Border Grid.Row="3" Background="#212529" CornerRadius="4" Padding="10,8" Margin="0,15,0,0">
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
