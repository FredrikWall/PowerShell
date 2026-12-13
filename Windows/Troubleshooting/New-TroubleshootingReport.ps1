<#
.SYNOPSIS
    Create a readable HTML or Excel summary of a troubleshooting archive.
.PARAMETER ArchivePath
    Path to a ZIP file created by Start-Troubleshooting.ps1.
.PARAMETER OutputPath
    Output file or existing directory. Defaults to the ZIP path with an
    extension matching the selected format. Existing files are not overwritten.
.PARAMETER Format
    Html (default) or Excel. Excel requires the Microsoft Excel desktop application.
.PARAMETER Language
    Report language: sv (default) or en. Collected source data is not translated.
.PARAMETER Offline
    Do not look up Windows or Office releases online.
.EXAMPLE
    .\New-TroubleshootingReport.ps1 -ArchivePath C:\Reports\Troubleshooting_PC.zip
#>
[CmdletBinding()]
param (
    [Parameter(Mandatory)][string]$ArchivePath,
    [string]$OutputPath,
    [ValidateSet('Html', 'Excel')][string]$Format = 'Html',
    [ValidateSet('sv', 'en')][string]$Language = 'sv',
    [switch]$Offline
)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\Private\TroubleshootingWindowsRelease.ps1"
. "$PSScriptRoot\Private\TroubleshootingOfficeRelease.ps1"
$translations = if ($Language -eq 'en') { Import-PowerShellDataFile -LiteralPath "$PSScriptRoot\Private\TroubleshootingEnglish.psd1" } else { $null }
$jsonSupportsDateKind = (Get-Command ConvertFrom-Json).Parameters.ContainsKey('DateKind')

function Get-ReportLabel {
    param ([string]$Text)
    if ($Language -eq 'sv') { return $Text }
    if (-not $translations.ContainsKey($Text)) { throw "Missing English report translation: $Text" }
    return $translations[$Text]
}

function Format-ReportTimestamp {
    param ($Value)
    if ($Value -is [datetime] -or $Value -is [datetimeoffset]) {
        return $Value.ToString('yyyy-MM-dd HH:mm', [Globalization.CultureInfo]::InvariantCulture)
    }
    if ($Value -is [string]) {
        $match = [regex]::Match($Value, '^(\d{4}-\d{2}-\d{2})[T ](\d{2}:\d{2})(?::\d{2}(?:\.\d{1,7})?)?(?:\s*(?:Z|[+-]\d{2}:\d{2}))?$')
        $parsed = [datetimeoffset]::MinValue
        if ($match.Success -and [datetimeoffset]::TryParse($Value, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::AllowWhiteSpaces, [ref]$parsed)) {
            return "$($match.Groups[1].Value) $($match.Groups[2].Value)"
        }
    }
    return $Value
}

function Format-ReportUptime {
    param ($Seconds)
    if ($null -eq $Seconds) { return $null }

    $totalSeconds = [long]0
    if (-not [long]::TryParse([string]$Seconds, [ref]$totalSeconds) -or $totalSeconds -lt 0) {
        return (Get-ReportLabel 'Ogiltig drifttid: {0} sekunder') -f $Seconds
    }

    $days = [long][decimal]::Truncate([decimal]$totalSeconds / 86400)
    $hours = [int][decimal]::Truncate([decimal]($totalSeconds % 86400) / 3600)
    $minutes = [int][decimal]::Truncate([decimal]($totalSeconds % 3600) / 60)
    $dayUnit = if ($days -eq 1) { Get-ReportLabel 'dag' } else { Get-ReportLabel 'dagar' }
    $hourUnit = if ($hours -eq 1) { Get-ReportLabel 'timme' } else { Get-ReportLabel 'timmar' }
    $minuteUnit = if ($minutes -eq 1) { Get-ReportLabel 'minut' } else { Get-ReportLabel 'minuter' }
    return "$days $dayUnit, $hours $hourUnit, $minutes $minuteUnit"
}

function ConvertTo-ReportText {
    param ($Value)
    if ($null -eq $Value -or ($Value -is [string] -and [string]::IsNullOrWhiteSpace($Value))) {
        return Get-ReportLabel 'Ej tillgängligt'
    }
    if ($Value -is [bool]) {
        if ($Value) { return Get-ReportLabel 'Ja' }
        return Get-ReportLabel 'Nej'
    }
    if ($Value -is [array]) {
        if ($Value.Count -eq 0) { return Get-ReportLabel 'Inga uppgifter' }
        return (($Value | ForEach-Object { ConvertTo-ReportText $_ }) -join ', ')
    }
    if ($Value -is [datetime]) { return $Value.ToString('o') }
    return [string]$Value
}

function ConvertTo-ReportHtml {
    param ($Value)
    [System.Net.WebUtility]::HtmlEncode((ConvertTo-ReportText $Value))
}

function New-ReportTable {
    param ([object[]]$Rows, [System.Collections.IDictionary]$Columns, [string]$ExcelTitle, $ExcelTitleArg)
    $excelRows = $null
    if ($Format -eq 'Excel') { $excelRows = [System.Collections.Generic.List[object]]::new() }
    $headers = @($Columns.Keys | ForEach-Object { Get-ReportLabel $_ })
    if ($Format -eq 'Excel') {
        $localizedExcelTitle = Get-ReportLabel $ExcelTitle
        if ($PSBoundParameters.ContainsKey('ExcelTitleArg')) { $localizedExcelTitle = $localizedExcelTitle -f $ExcelTitleArg }
        $filterable = $excelSection -in @('Program', 'Profiler') -or ($excelSection -eq 'Drivrutiner' -and $ExcelTitle -eq 'Alla enheter') -or ($excelSection -eq 'Brandvägg' -and $ExcelTitle -eq 'Brandväggsregler')
    }
    if ($Rows.Count -eq 0) {
        if ($Format -eq 'Excel') {
            $excelTables[$excelSection].Add([PSCustomObject]@{ Title = $localizedExcelTitle; Headers = $headers; Rows = $excelRows; Filterable = $filterable })
        }
        return '<p class="muted">' + (ConvertTo-ReportHtml (Get-ReportLabel 'Inga poster att visa.')) + '</p>'
    }
    $html = [System.Text.StringBuilder]::new()
    [void]$html.Append('<div class="table-wrap"><table><thead><tr>')
    foreach ($column in $headers) {
        [void]$html.Append("<th>$(ConvertTo-ReportHtml $column)</th>")
    }
    [void]$html.Append('</tr></thead><tbody>')
    foreach ($row in $Rows) {
        [void]$html.Append('<tr>')
        $excelValues = $null
        if ($Format -eq 'Excel') { $excelValues = [System.Collections.Generic.List[object]]::new() }
        foreach ($getter in $Columns.Values) {
            $value = & $getter $row
            [void]$html.Append("<td>$(ConvertTo-ReportHtml $value)</td>")
            if ($Format -eq 'Excel') {
                if ($null -ne $value -and $value -isnot [bool] -and
                    ($value -is [decimal] -or ($value.GetType().IsPrimitive -and $value -isnot [char])) -and
                    [double]$value -gt -1e15 -and [double]$value -lt 1e15) {
                    $excelValues.Add([double]$value)
                }
                else { $excelValues.Add((ConvertTo-ReportText $value)) }
            }
        }
        if ($Format -eq 'Excel') { $excelRows.Add($excelValues.ToArray()) }
        [void]$html.Append('</tr>')
    }
    [void]$html.Append('</tbody></table></div>')
    if ($Format -eq 'Excel') {
        $excelTables[$excelSection].Add([PSCustomObject]@{ Title = $localizedExcelTitle; Headers = $headers; Rows = $excelRows; Filterable = $filterable })
    }
    $html.ToString()
}

function New-ReportDetails {
    param ([string]$Title, [string]$Content, $TitleArg)
    $localizedTitle = Get-ReportLabel $Title
    if ($PSBoundParameters.ContainsKey('TitleArg')) { $localizedTitle = $localizedTitle -f $TitleArg }
    return "<details><summary>$(ConvertTo-ReportHtml $localizedTitle)</summary>$Content</details>"
}

function New-ReportSection {
    param ([string]$Id, [string]$Title, [string]$Content)
    return "<section id=`"$Id`"><h2>$(ConvertTo-ReportHtml (Get-ReportLabel $Title))</h2>$Content</section>"
}

function Get-ReportEntry {
    param ($Archive, [string]$Name, [string]$ArrayProperty)
    $entries = @($Archive.Entries | Where-Object { $_.FullName -ieq $Name })
    if ($entries.Count -eq 0) {
        return [PSCustomObject]@{ Data = $null; Error = ((Get-ReportLabel 'Filen {0} saknas i arkivet.') -f $Name) }
    }
    if ($entries.Count -ne 1) {
        return [PSCustomObject]@{ Data = $null; Error = ((Get-ReportLabel 'Filen {0} förekommer flera gånger i arkivet.') -f $Name) }
    }
    try {
        if ($entries[0].Length -gt 64MB) { throw (Get-ReportLabel 'Filen överskrider gränsen 64 MiB.') }
        $reader = [System.IO.StreamReader]::new($entries[0].Open(), [System.Text.Encoding]::UTF8, $true)
        try { $json = $reader.ReadToEnd() }
        finally { $reader.Dispose() }
        if ($jsonSupportsDateKind) {
            $data = ConvertFrom-Json -InputObject $json -DateKind String -ErrorAction Stop
        }
        else {
            $data = ConvertFrom-Json -InputObject $json -ErrorAction Stop
        }
        if ($null -eq $data -or $data -is [array] -or $data.SchemaVersion -ne 1) {
            throw (Get-ReportLabel 'Felaktigt eller ej stött rapportformat/schema.')
        }
        if ($ArrayProperty -and $data.$ArrayProperty -isnot [array]) {
            throw ((Get-ReportLabel 'Förväntad lista {0} saknas eller är felaktig.') -f $ArrayProperty)
        }
        return [PSCustomObject]@{ Data = $data; Error = $null }
    }
    catch {
        return [PSCustomObject]@{ Data = $null; Error = ((Get-ReportLabel 'Kunde inte läsa {0}: {1}') -f $Name, $_.Exception.Message) }
    }
}

function Get-ReportErrors {
    param ($Data)
    $messages = @($Data.Errors | Where-Object { $_ })
    if ($messages.Count -eq 0) { return '' }
    $items = ($messages | ForEach-Object { '<li>' + (ConvertTo-ReportHtml $_) + '</li>' }) -join ''
    return "<div class=`"warning`"><strong>$(ConvertTo-ReportHtml (Get-ReportLabel 'Insamlingsfel'))</strong><ul>$items</ul></div>"
}

function Format-ReportGiB {
    param ($Bytes)
    if ($null -eq $Bytes) { return $null }
    return '{0:N2} GiB' -f ([double]$Bytes / 1GB)
}

Add-Type -AssemblyName System.IO.Compression -ErrorAction Stop
Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction Stop
$zipFile = Get-Item -LiteralPath $ArchivePath -ErrorAction Stop
if ($zipFile.PSIsContainer) { throw (Get-ReportLabel 'ArchivePath måste vara en ZIP-fil.') }
$outputExtension = if ($Format -eq 'Excel') { '.xlsx' } else { '.html' }
if (-not $OutputPath) { $OutputPath = [System.IO.Path]::ChangeExtension($zipFile.FullName, $outputExtension) }
$outputFullPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputPath)
if (Test-Path -LiteralPath $outputFullPath -PathType Container) {
    $outputName = [System.IO.Path]::ChangeExtension($zipFile.Name, $outputExtension)
    $outputFullPath = Join-Path -Path $outputFullPath -ChildPath $outputName
}
elseif ($OutputPath.EndsWith([string][System.IO.Path]::DirectorySeparatorChar)) {
    throw ((Get-ReportLabel 'OutputPath anger en mapp som inte finns: {0}') -f $OutputPath)
}
if ($Format -eq 'Excel' -and [System.IO.Path]::GetExtension($outputFullPath) -ine '.xlsx') {
    throw (Get-ReportLabel 'Excel-rapportens filnamn måste ha filändelsen .xlsx.')
}
if ($Format -eq 'Excel' -and (Test-Path -LiteralPath $outputFullPath)) {
    throw ((Get-ReportLabel 'Utfilen finns redan: {0}') -f $outputFullPath)
}

$archive = [System.IO.Compression.ZipFile]::OpenRead($zipFile.FullName)
try {
    $reports = @{
        Common = Get-ReportEntry $archive 'Common.json'
        Applications = Get-ReportEntry $archive 'Applications.json' 'Applications'
        Profiles = Get-ReportEntry $archive 'Profiles.json' 'Profiles'
        Wifi = Get-ReportEntry $archive 'Wifi.json' 'Interfaces'
        Updates = Get-ReportEntry $archive 'WindowsUpdates.json' 'RecentHistory'
        Drivers = Get-ReportEntry $archive 'Drivers.json' 'Devices'
        Firewall = Get-ReportEntry $archive 'Firewall.json' 'Rules'
        Policy = Get-ReportEntry $archive 'GroupPolicy.json'
    }
    $policyFiles = @{
        Computer = @($archive.Entries | Where-Object { $_.FullName -ieq 'GroupPolicyComputer.html' }).Count -eq 1
        User = @($archive.Entries | Where-Object { $_.FullName -ieq 'GroupPolicyUser.html' }).Count -eq 1
    }
}
finally { $archive.Dispose() }

$sections = [System.Collections.Generic.List[string]]::new()
$attention = [System.Collections.Generic.List[string]]::new()
$excelTables = [ordered]@{}
if ($Format -eq 'Excel') {
    foreach ($name in @('Dator', 'Program', 'Profiler', 'Wi-Fi', 'Windows Update', 'Drivrutiner', 'Brandvägg', 'Grupprinciper')) {
        $excelTables[$name] = [System.Collections.Generic.List[object]]::new()
    }
}
foreach ($key in @('Common', 'Applications', 'Profiles', 'Wifi', 'Updates', 'Drivers', 'Firewall', 'Policy')) {
    if ($reports[$key].Error) { $attention.Add($reports[$key].Error) }
}

$common = $reports.Common.Data
$releaseVersion = $common.OperatingSystem
if (($null -eq $releaseVersion.BuildNumber -or $null -eq $releaseVersion.UBR) -and $reports.Updates.Data.WindowsVersion) {
    $releaseVersion = $reports.Updates.Data.WindowsVersion
}
$releaseBuild = if ($null -ne $releaseVersion.BuildNumber) { $releaseVersion.BuildNumber } else { $releaseVersion.CurrentBuildNumber }
$releaseName = if ($common.OperatingSystem.Name) { $common.OperatingSystem.Name } else { $reports.Updates.Data.WindowsVersion.ProductName }
$release = Get-TroubleshootingWindowsRelease -ProductName $releaseName -BuildNumber $releaseBuild -UBR $releaseVersion.UBR -Offline:$Offline -Language $Language
$releaseDisplay = if ($release.Status -eq 'Available') { $release.Label } elseif ($release.Status -eq 'Offline') { Get-ReportLabel 'Ej kontrollerad (offline)' } else { $release.Error }
$excelSection = 'Dator'
if ($common) {
    $os = $common.OperatingSystem
    $hw = $common.Hardware
    $collectionTime = [datetimeoffset]::MinValue
    $releaseDate = [datetime]::MinValue
    if ($release.Status -eq 'Available' -and
        [datetime]::TryParseExact($release.ReleaseDate, 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$releaseDate) -and
        [datetimeoffset]::TryParse([string]$common.CollectedAtUtc, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::AssumeUniversal, [ref]$collectionTime) -and
        $releaseDate -le $collectionTime.UtcDateTime.Date) {
        $collectedUtc = $collectionTime.UtcDateTime
        $ageMonths = ($collectedUtc.Year - $releaseDate.Year) * 12 + $collectedUtc.Month - $releaseDate.Month
        if ($ageMonths -ge 2) {
            $attention.Add(((Get-ReportLabel 'Windows-uppdateringen {0} är minst två kalendermånader gammal vid insamlingen (publiceringsmånad).') -f $release.Label))
        }
    }
    else {
        $attention.Add((Get-ReportLabel 'Windows-uppdateringens ålder kan inte bedömas från tillgängliga uppgifter.'))
    }

    $uptimeSeconds = [long]0
    if ($null -eq $os.UptimeSeconds -or -not [long]::TryParse([string]$os.UptimeSeconds, [ref]$uptimeSeconds) -or $uptimeSeconds -lt 0) {
        $attention.Add((Get-ReportLabel 'Drifttiden kan inte bedömas från tillgängliga uppgifter.'))
    }
    elseif ($uptimeSeconds -gt 7 * 86400) {
        $attention.Add(((Get-ReportLabel 'Drifttiden är längre än 7 dagar: {0} (sekunder visas inte).') -f (Format-ReportUptime $uptimeSeconds)))
    }

    $disks = @($hw.Storage | Where-Object { $_ })
    if ($disks.Count -eq 0) {
        $attention.Add((Get-ReportLabel 'Ledigt lagringsutrymme kan inte bedömas: inga enheter finns i rapporten.'))
    }
    foreach ($disk in $disks) {
        $size = [uint64]0
        $free = [uint64]0
        if (-not [uint64]::TryParse([string]$disk.SizeBytes, [ref]$size) -or
            -not [uint64]::TryParse([string]$disk.FreeBytes, [ref]$free) -or
            $size -eq 0 -or $free -gt $size) {
            $attention.Add(((Get-ReportLabel 'Ledigt utrymme för {0} kan inte bedömas från tillgängliga uppgifter.') -f (ConvertTo-ReportText $disk.Drive)))
        }
        elseif ([decimal]$free * 5 -lt [decimal]$size) {
            $percentage = [decimal]::Floor(([decimal]$free / [decimal]$size) * 10000) / 100
            $attention.Add(((Get-ReportLabel 'Lagring {0} har {1} % ledigt, under 20 %.') -f (ConvertTo-ReportText $disk.Drive), $percentage))
        }
    }

    $content = New-ReportTable -Rows @(
        [PSCustomObject]@{ Field = 'Dator'; Value = $common.ComputerName }
        [PSCustomObject]@{ Field = 'Insamlad UTC'; Value = Format-ReportTimestamp $common.CollectedAtUtc }
        [PSCustomObject]@{ Field = 'Domän / arbetsgrupp'; Value = if ($common.PartOfDomain -eq $true) { $common.Domain } elseif ($common.PartOfDomain -eq $false) { $common.Workgroup } else { $null } }
        [PSCustomObject]@{ Field = 'Operativsystem'; Value = $os.Name }
        [PSCustomObject]@{ Field = 'Version / utgåva'; Value = (@($os.Version, $os.DisplayVersion, $os.Edition) | Where-Object { $_ }) -join ' / ' }
        [PSCustomObject]@{ Field = 'Build / UBR'; Value = (@($os.BuildNumber, $os.UBR) | Where-Object { $null -ne $_ }) -join ' / ' }
        [PSCustomObject]@{ Field = 'Windows-utgåvans uppdateringsmånad'; Value = $releaseDisplay }
        [PSCustomObject]@{ Field = 'Arkitektur'; Value = $os.Architecture }
        [PSCustomObject]@{ Field = 'Senaste uppstart UTC'; Value = Format-ReportTimestamp $os.LastBootUpTimeUtc }
        [PSCustomObject]@{ Field = 'Drifttid'; Value = Format-ReportUptime $os.UptimeSeconds }
        [PSCustomObject]@{ Field = 'Tillverkare / modell'; Value = (@($hw.Manufacturer, $hw.Model) | Where-Object { $_ }) -join ' / ' }
        [PSCustomObject]@{ Field = 'Serienummer'; Value = $hw.SerialNumber }
        [PSCustomObject]@{ Field = 'BIOS'; Value = (@($hw.BiosManufacturer, $hw.BiosVersion) | Where-Object { $_ }) -join ' / ' }
        [PSCustomObject]@{ Field = 'RAM totalt / ledigt'; Value = "$(ConvertTo-ReportText (Format-ReportGiB $hw.TotalMemoryBytes)) / $(ConvertTo-ReportText (Format-ReportGiB $hw.FreeMemoryBytes))" }
        [PSCustomObject]@{ Field = 'Processor'; Value = @($hw.Processors | ForEach-Object { $_.Name }) }
        [PSCustomObject]@{ Field = 'Grafik'; Value = @($hw.VideoControllers | ForEach-Object { $_.Name }) }
    ) -Columns ([ordered]@{ 'Uppgift' = { param($r) Get-ReportLabel $r.Field }; 'Värde' = { param($r) $r.Value } }) -ExcelTitle 'Datorinformation'
    $content += '<h3>' + (Get-ReportLabel 'Lagring') + '</h3>' + (New-ReportTable -Rows @($hw.Storage | Where-Object { $_ }) -Columns ([ordered]@{
        'Enhet' = { param($r) $r.Drive }; 'Totalt GiB' = { param($r) $r.SizeGiB }; 'Ledigt GiB' = { param($r) $r.FreeGiB }
    }) -ExcelTitle 'Lagring')
    $content += '<h3>' + (Get-ReportLabel 'Nätverkskort') + '</h3>' + (New-ReportTable -Rows @($common.NetworkAdapters | Where-Object { $_ }) -Columns ([ordered]@{
        'Namn' = { param($r) $r.Name }; 'MAC' = { param($r) $r.MacAddress }; 'IP-adresser' = { param($r) $r.IpAddresses }
    }) -ExcelTitle 'Nätverkskort')
    $content += '<h3>Antivirus</h3><p>' + (Get-ReportLabel 'Insamling:') + ' ' + (ConvertTo-ReportHtml $common.Security.AntivirusLookupStatus) + '</p>'
    $content += New-ReportTable -Rows @($common.Security.AntivirusProducts | Where-Object { $_ }) -Columns ([ordered]@{
        'Produkt' = { param($r) $r.Name }; 'Definitionsstatus' = { param($r) $r.DefinitionStatus }
    }) -ExcelTitle 'Antivirus'
    $officeStatus = switch ($common.Office.LookupStatus) {
        'Detected' { Get-ReportLabel 'Click-to-Run hittades' }
        'NotDetected' { Get-ReportLabel 'Click-to-Run hittades inte' }
        'Unavailable' { Get-ReportLabel 'Office-uppslag misslyckades' }
        default { $common.Office.LookupStatus }
    }
    $officeRelease = Get-TroubleshootingOfficeRelease -Build $common.Office.Version -Offline:$Offline
    $officeVersion = switch ($officeRelease.Status) {
        'Available' { $officeRelease.Version }
        'Offline' { Get-ReportLabel 'Ej kontrollerad (offline)' }
        'InvalidBuild' { Get-ReportLabel 'Office-byggnumret har ett okänt format.' }
        'InvalidHistory' { Get-ReportLabel 'Microsofts Office-versionshistorik kunde inte tolkas.' }
        'NotFound' { Get-ReportLabel 'Ingen exakt matchning i Microsofts Office-versionshistorik.' }
        'Ambiguous' { Get-ReportLabel 'Motstridiga versioner i Microsofts Office-versionshistorik.' }
        'Failed' { (Get-ReportLabel 'Office-versionsuppslag misslyckades: {0}') -f $officeRelease.Error }
        default { $null }
    }
    $content += '<h3>Office</h3>' + (New-ReportTable -Rows @(
        [PSCustomObject]@{ Field = 'Office-insamling'; Value = $officeStatus }
        [PSCustomObject]@{ Field = 'Office-produkter'; Value = $common.Office.Products }
        [PSCustomObject]@{ Field = 'Office-version (Microsoft 365 Apps)'; Value = $officeVersion }
        [PSCustomObject]@{ Field = 'Office-byggnummer'; Value = $common.Office.Version }
        [PSCustomObject]@{ Field = 'Arkitektur'; Value = $common.Office.Platform }
        [PSCustomObject]@{ Field = 'Rapporterad uppdateringskanal'; Value = $common.Office.UpdateChannel }
        [PSCustomObject]@{ Field = 'Kanalvärde'; Value = $common.Office.UpdateChannelRaw }
        [PSCustomObject]@{ Field = 'CDNBaseUrl'; Value = $common.Office.CDNBaseUrl }
        [PSCustomObject]@{ Field = 'Fel'; Value = $common.Office.Error }
    ) -Columns ([ordered]@{ 'Uppgift' = { param($r) Get-ReportLabel $r.Field }; 'Värde' = { param($r) $r.Value } }) -ExcelTitle 'Office')
    $content += '<p class="muted">' + (Get-ReportLabel 'Office-kontrollen avser Click-to-Run och kan inte utesluta äldre installationer. Kanalen är registervärdet och kan skilja sig från installerad version under ett kanalbyte.') + '</p>'
    if ($officeRelease.Source) {
        $content += '<p class="muted">' + (Get-ReportLabel 'Office-versionen baseras på exakt byggnummer i Microsoft 365 Apps versionshistorik. Källa:') + ' <a href="' + (ConvertTo-ReportHtml $officeRelease.Source) + '">' + (Get-ReportLabel 'Microsofts Office-versionshistorik') + '</a>.</p>'
    }
    if ($common.Office.Error) { $attention.Add(((Get-ReportLabel 'Office: {0}') -f $common.Office.Error)) }
    $content += Get-ReportErrors $common
    if ($release.Source) {
        $content += '<p class="muted">' + (Get-ReportLabel 'Uppdateringsmånad avser publiceringsmånad, inte installationsdatum. Källa:') + ' <a href="' + (ConvertTo-ReportHtml $release.Source) + '">' + (Get-ReportLabel 'Microsofts versionshistorik') + '</a>.</p>'
    }
    foreach ($errorMessage in @($common.Errors | Where-Object { $_ })) { $attention.Add(((Get-ReportLabel 'Dator: {0}') -f $errorMessage)) }
    if ($common.Security.AntivirusLookupStatus -ne 'Available') { $attention.Add(((Get-ReportLabel 'Antivirusinsamling: {0}.') -f (ConvertTo-ReportText $common.Security.AntivirusLookupStatus))) }
    if ($common.IpAddressStatus -ne 'Available') { $attention.Add(((Get-ReportLabel 'IP-adressinsamling: {0}.') -f (ConvertTo-ReportText $common.IpAddressStatus))) }
    foreach ($av in @($common.Security.AntivirusProducts | Where-Object { $_.DefinitionStatus -eq 'OutOfDate' })) {
        $attention.Add(((Get-ReportLabel 'Antivirusdefinitioner rapporteras inaktuella: {0}') -f $av.Name))
    }
}
else { $content = '<p class="warning">' + (ConvertTo-ReportHtml $reports.Common.Error) + '</p>' }
$sections.Add((New-ReportSection 'computer' 'Dator, operativsystem och säkerhet' $content))

$apps = $reports.Applications.Data
$excelSection = 'Program'
if ($apps) {
    $content = (Get-ReportLabel '<p>Registrerade programposter: <strong>{0}</strong>. Samma program kan förekomma flera gånger.</p>') -f $apps.Applications.Count
    $sortCulture = if ($Language -eq 'en') { 'en-US' } else { 'sv-SE' }
    $table = New-ReportTable -Rows @($apps.Applications | Sort-Object -Property DisplayName -Culture $sortCulture) -Columns ([ordered]@{
        'Namn' = { param($r) $r.DisplayName }; 'Version' = { param($r) $r.DisplayVersion }; 'Utgivare' = { param($r) $r.Publisher }
        'Omfattning' = { param($r) $r.Scope }; 'Användare' = { param($r) $r.UserName }; 'Installationsdatum' = { param($r) $r.InstallDate }
    }) -ExcelTitle 'Program'
    $content += New-ReportDetails 'Visa alla programposter ({0})' $table -TitleArg $apps.Applications.Count
}
else { $content = '<p class="warning">' + (ConvertTo-ReportHtml $reports.Applications.Error) + '</p>' }
$sections.Add((New-ReportSection 'applications' 'Program' $content))

$profiles = $reports.Profiles.Data
$excelSection = 'Profiler'
if ($profiles) {
    $content = (Get-ReportLabel '<p>Konton och profiler: <strong>{0}</strong>. Kontouppslag: {1}. Inloggningsuppslag: {2}.</p>') -f $profiles.Profiles.Count, (ConvertTo-ReportHtml $profiles.AccountLookupStatus), (ConvertTo-ReportHtml $profiles.LastLogonLookupStatus)
    $content += '<p class="muted">' + (Get-ReportLabel 'Senaste inloggning avser interaktiva händelser som finns kvar i säkerhetsloggen. Saknat datum betyder inte att kontot aldrig använts.') + '</p>'
    foreach ($status in @($profiles.AccountLookupStatus, $profiles.LastLogonLookupStatus)) {
        if ($status -ne 'Available') { $attention.Add(((Get-ReportLabel 'Profiluppslag: {0}.') -f (ConvertTo-ReportText $status))) }
    }
    $table = New-ReportTable -Rows @($profiles.Profiles) -Columns ([ordered]@{
        'Konto' = { param($r) $r.UserName }; 'SID' = { param($r) $r.SID }; 'Typ' = { param($r) $r.AccountType }
        'Inaktiverat' = { param($r) $r.Disabled }; 'Låst' = { param($r) $r.AccountLockedOut }
        'Senaste inloggning UTC' = { param($r) Format-ReportTimestamp $r.LastLogonUtc }; 'Inloggningstyp' = { param($r) $r.LastLogonType }
        'Profil' = { param($r) $r.ProfilePath }; 'Storlek MB' = { param($r) $r.ProfileSizeMB }; 'Storleksstatus' = { param($r) $r.SizeStatus }
    }) -ExcelTitle 'Konton och profiler'
    $content += New-ReportDetails 'Visa konton och profiler ({0})' $table -TitleArg $profiles.Profiles.Count
}
else { $content = '<p class="warning">' + (ConvertTo-ReportHtml $reports.Profiles.Error) + '</p>' }
$sections.Add((New-ReportSection 'profiles' 'Konton och profiler' $content))

$wifi = $reports.Wifi.Data
$excelSection = 'Wi-Fi'
if ($wifi) {
    $content = ((Get-ReportLabel '<p>Wi-Fi-gränssnitt: <strong>{0}</strong>.</p>') -f $wifi.Interfaces.Count) + (Get-ReportErrors $wifi)
    foreach ($message in @($wifi.Errors | Where-Object { $_ })) { $attention.Add("Wi-Fi: $message") }
    foreach ($interface in $wifi.Interfaces) {
        if ($interface.Error) { $attention.Add("Wi-Fi $($interface.InterfaceName): $($interface.Error)") }
        foreach ($savedProfile in @($interface.Profiles | Where-Object { $_.Error })) {
            $attention.Add(((Get-ReportLabel 'Wi-Fi-profil {0}: {1}') -f $savedProfile.Name, $savedProfile.Error))
        }
        $content += '<h3>' + (ConvertTo-ReportHtml $interface.InterfaceName) + '</h3>'
        $content += New-ReportTable -Rows @([PSCustomObject]@{
            State = $interface.State; Ssid = $interface.ConnectedSsid; Signal = $interface.SignalPercent
            IP = $interface.IpAddresses; Gateway = $interface.Gateways; DNS = $interface.DnsServers; Error = $interface.Error
        }) -Columns ([ordered]@{
            'Status' = { param($r) $r.State }; 'SSID' = { param($r) $r.Ssid }; 'Signal %' = { param($r) $r.Signal }
            'IP' = { param($r) $r.IP }; 'Gateway' = { param($r) $r.Gateway }; 'DNS' = { param($r) $r.DNS }; 'Fel' = { param($r) $r.Error }
        }) -ExcelTitle 'Gränssnitt: {0}' -ExcelTitleArg $interface.InterfaceName
        $table = New-ReportTable -Rows @($interface.Profiles | Where-Object { $_ }) -Columns ([ordered]@{
            'Namn' = { param($r) $r.Name }; 'Anslutningsläge' = { param($r) $r.ConnectionMode }
            'Autentisering' = { param($r) $r.Authentication }; 'Kryptering' = { param($r) $r.Encryption }; 'Fel' = { param($r) $r.Error }
        }) -ExcelTitle 'Sparade nätverk: {0}' -ExcelTitleArg $interface.InterfaceName
        $content += New-ReportDetails 'Visa sparade nätverk' $table
    }
}
else { $content = '<p class="warning">' + (ConvertTo-ReportHtml $reports.Wifi.Error) + '</p>' }
$sections.Add((New-ReportSection 'wifi' 'Wi-Fi' $content))

$updates = $reports.Updates.Data
$excelSection = 'Windows Update'
if ($updates) {
    $failed = @($updates.RecentHistory | Where-Object { $_.Result -in @('Failed', 'SucceededWithErrors', 'Aborted') })
    $content = (Get-ReportLabel '<p>Senaste registrerade uppdateringsförsök: <strong>{0}</strong>, varav {1} med fel eller avbrutna.</p>') -f $updates.RecentHistory.Count, $failed.Count
    $content += (Get-ReportLabel '<p>Omstartsindikatorer – Windows Update: {0}; komponentservice: {1}.</p>') -f (ConvertTo-ReportHtml $updates.RebootIndicators.WindowsUpdate), (ConvertTo-ReportHtml $updates.RebootIndicators.ComponentBasedServicing)
    $content += '<p class="muted">' + (Get-ReportLabel 'Historiken visar försök och högst 50 poster, inte alla tillgängliga uppdateringar. Omstartsindikatorerna är inte en fullständig kontroll.') + '</p>'
    if ($updates.RebootIndicators.WindowsUpdate -eq $true -or $updates.RebootIndicators.ComponentBasedServicing -eq $true) { $attention.Add((Get-ReportLabel 'Windows Update eller komponentservice rapporterar väntande omstart.')) }
    if ($failed.Count -gt 0) { $attention.Add(((Get-ReportLabel '{0} uppdateringsförsök i historiken har fel eller har avbrutits.') -f $failed.Count)) }
    foreach ($message in @($updates.Errors | Where-Object { $_ })) { $attention.Add("Windows Update: $message") }
    $content += Get-ReportErrors $updates
    $searchTime = if ($updates.AutomaticResults.LastSearchSuccessUtc) { $updates.AutomaticResults.LastSearchSuccessUtc } else { $updates.LastSuccess.Detect.LastSuccessTime }
    $installTime = if ($updates.AutomaticResults.LastInstallationSuccessUtc) { $updates.AutomaticResults.LastInstallationSuccessUtc } else { $updates.LastSuccess.Install.LastSuccessTime }
    $searchSource = if ($updates.AutomaticResults.LastSearchSuccessUtc) { 'Automatic Updates (UTC)' } elseif ($updates.LastSuccess.Detect.LastSuccessTime) { Get-ReportLabel 'Äldre registervärde' } else { $null }
    $installSource = if ($updates.AutomaticResults.LastInstallationSuccessUtc) { 'Automatic Updates (UTC)' } elseif ($updates.LastSuccess.Install.LastSuccessTime) { Get-ReportLabel 'Äldre registervärde' } else { $null }
    if ($updates.AutomaticResults.LastSearchSuccessUtc -and $updates.AutomaticResults.LastSearchSuccessLocal) {
        $searchTime = "$(Format-ReportTimestamp $updates.AutomaticResults.LastSearchSuccessLocal) (UTC: $(Format-ReportTimestamp $updates.AutomaticResults.LastSearchSuccessUtc))"
        $searchSource = Get-ReportLabel 'Automatic Updates (lokal tid och UTC)'
    }
    if ($updates.AutomaticResults.LastInstallationSuccessUtc -and $updates.AutomaticResults.LastInstallationSuccessLocal) {
        $installTime = "$(Format-ReportTimestamp $updates.AutomaticResults.LastInstallationSuccessLocal) (UTC: $(Format-ReportTimestamp $updates.AutomaticResults.LastInstallationSuccessUtc))"
        $installSource = Get-ReportLabel 'Automatic Updates (lokal tid och UTC)'
    }
    $content += '<h3>' + (Get-ReportLabel 'Senast lyckade åtgärder') + '</h3>' + (New-ReportTable -Rows @(
        [PSCustomObject]@{ Action = (Get-ReportLabel 'Sökning'); Time = $searchTime; Source = $searchSource }
        if (-not [string]::IsNullOrWhiteSpace([string]$updates.LastSuccess.Download.LastSuccessTime)) {
            [PSCustomObject]@{ Action = (Get-ReportLabel 'Nedladdning'); Time = $updates.LastSuccess.Download.LastSuccessTime; Source = Get-ReportLabel 'Äldre registervärde' }
        }
        [PSCustomObject]@{ Action = 'Installation'; Time = $installTime; Source = $installSource }
    ) -Columns ([ordered]@{
        'Åtgärd' = { param($r) $r.Action }; 'Tid' = { param($r) Format-ReportTimestamp $r.Time }; 'Källa' = { param($r) $r.Source }
    }) -ExcelTitle 'Senast lyckade åtgärder')
    $content += '<p class="muted">' + (Get-ReportLabel 'Lokal tid avser datorn där uppgifterna samlades in. Automatic Updates-tider uppdateras av Windows automatiska uppdateringsfunktion och kan skilja sig från Windows-inställningarnas tid. Äldre arkiv kan behöva samlas in igen.') + '</p>'
    $content += '<h3>' + (Get-ReportLabel 'Tjänster') + '</h3>' + (New-ReportTable -Rows @($updates.Services | Where-Object { $_ }) -Columns ([ordered]@{
        'Tjänst' = { param($r) $r.Name }; 'Status' = { param($r) $r.State }; 'Startläge' = { param($r) $r.StartMode }
    }) -ExcelTitle 'Tjänster')
    $table = New-ReportTable -Rows @($updates.RecentHistory) -Columns ([ordered]@{
        'Datum' = { param($r) Format-ReportTimestamp $r.Date }; 'Titel' = { param($r) $r.Title }; 'Åtgärd' = { param($r) $r.Operation }
        'Resultat' = { param($r) $r.Result }; 'HResult' = { param($r) $r.HResult }
    }) -ExcelTitle 'Uppdateringshistorik'
    $content += New-ReportDetails 'Visa uppdateringshistorik' $table
}
else { $content = '<p class="warning">' + (ConvertTo-ReportHtml $reports.Updates.Error) + '</p>' }
$sections.Add((New-ReportSection 'updates' 'Windows Update' $content))

$drivers = $reports.Drivers.Data
$excelSection = 'Drivrutiner'
if ($drivers) {
    $problemDevices = @($drivers.Devices | Where-Object { $null -ne $_.ProblemCode -and $_.ProblemCode -ne 0 })
    $missing = @($drivers.Devices | Where-Object { $_.MissingDriver -eq $true })
    $deviceCount = if ($drivers.DeviceLookupStatus -eq 'Available') { $drivers.Devices.Count } else { Get-ReportLabel 'Ej tillgängligt' }
    $problemCount = if ($drivers.DeviceLookupStatus -eq 'Available') { $problemDevices.Count } else { Get-ReportLabel 'Ej tillgängligt' }
    $missingCount = if ($drivers.DeviceLookupStatus -eq 'Available') { $missing.Count } else { Get-ReportLabel 'Ej tillgängligt' }
    $content = (Get-ReportLabel '<p>Enheter: <strong>{0}</strong>; problemkod: <strong>{1}</strong>; saknad drivrutin (kod 28): <strong>{2}</strong>.</p>') -f $deviceCount, $problemCount, $missingCount
    $content += (Get-ReportLabel '<p>Enhetsinsamling: {0}; drivrutinsinsamling: {1}.</p>') -f (ConvertTo-ReportHtml $drivers.DeviceLookupStatus), (ConvertTo-ReportHtml $drivers.DriverLookupStatus)
    $content += '<p class="muted">' + (Get-ReportLabel 'Ett gammalt drivrutinsdatum betyder inte att en uppdatering behövs. Andra problemkoder än 28 innebär inte nödvändigtvis saknad drivrutin.') + '</p>'
    if ($drivers.DeviceLookupStatus -eq 'Available' -and $missing.Count -gt 0) { $attention.Add(((Get-ReportLabel '{0} enheter rapporterar saknad drivrutin (kod 28).') -f $missing.Count)) }
    if ($drivers.DeviceLookupStatus -eq 'Available' -and $problemDevices.Count -gt 0) { $attention.Add(((Get-ReportLabel '{0} enheter har en problemkod, inklusive eventuella inaktiverade enheter.') -f $problemDevices.Count)) }
    if ($drivers.DeviceLookupStatus -ne 'Available') { $attention.Add(((Get-ReportLabel 'Enhetsinsamling: {0}.') -f (ConvertTo-ReportText $drivers.DeviceLookupStatus))) }
    if ($drivers.DriverLookupStatus -ne 'Available') { $attention.Add(((Get-ReportLabel 'Drivrutinsinsamling: {0}.') -f (ConvertTo-ReportText $drivers.DriverLookupStatus))) }
    foreach ($message in @($drivers.Errors | Where-Object { $_ })) { $attention.Add(((Get-ReportLabel 'Drivrutiner: {0}') -f $message)) }
    $content += Get-ReportErrors $drivers
    $columns = [ordered]@{
        'Enhet' = { param($r) $r.Name }; 'Instans-ID' = { param($r) $r.InstanceId }; 'Status' = { param($r) $r.Status }
        'Problemkod' = { param($r) $r.ProblemCode }; 'Problem' = { param($r) $r.ProblemDescription }
        'Drivrutinsuppgifter' = { param($r) $r.DriverDetailsStatus }
        'Leverantör' = { param($r) @($r.Drivers | ForEach-Object { $_.Provider }) }
        'Version' = { param($r) @($r.Drivers | ForEach-Object { $_.Version }) }
        'Datum' = { param($r) @($r.Drivers | ForEach-Object { $_.Date }) }
        'Ålder dagar' = { param($r) @($r.Drivers | ForEach-Object { $_.AgeDays }) }
    }
    $content += '<h3>' + (Get-ReportLabel 'Enheter med problemkod') + '</h3>' + (New-ReportTable -Rows $problemDevices -Columns $columns -ExcelTitle 'Enheter med problemkod')
    $content += New-ReportDetails 'Visa alla enheter' (New-ReportTable -Rows @($drivers.Devices) -Columns $columns -ExcelTitle 'Alla enheter')
}
else { $content = '<p class="warning">' + (ConvertTo-ReportHtml $reports.Drivers.Error) + '</p>' }
$sections.Add((New-ReportSection 'drivers' 'Enheter och drivrutiner' $content))

$firewall = $reports.Firewall.Data
$excelSection = 'Brandvägg'
if ($firewall) {
    $content = '<p class="muted">' + (Get-ReportLabel 'Aktiva värden är sammanslagna; källan för en enskild profilinställning kan inte fastställas här. RSOP visar grupprinciper, inte nödvändigtvis MDM. Tom RSOP bevisar inte lokala inställningar.') + '</p>'
    $content += '<p class="muted">' + (Get-ReportLabel 'Reglerna avser ActiveStore. Portar, adresser, program och tjänster ingår inte; regler som inte ingår i ActiveStore visas inte.') + '</p>'
    $content += New-ReportTable -Rows @($firewall.Stores) -Columns ([ordered]@{
        'Lager' = { param($r) $r.Store }; 'Status' = { param($r) $r.Status }; 'Fel' = { param($r) $r.Error }
    }) -ExcelTitle 'Brandväggslager'
    $profileRows = @(foreach ($store in $firewall.Stores) {
        foreach ($profile in $store.Profiles) {
            foreach ($property in @('Enabled', 'DefaultInboundAction', 'DefaultOutboundAction', 'AllowInboundRules', 'AllowLocalFirewallRules', 'AllowLocalIPsecRules', 'AllowUserApps', 'AllowUserPorts', 'NotifyOnListen', 'EnableStealthModeForIPsec', 'LogFileName', 'LogMaxSizeKilobytes', 'LogAllowed', 'LogBlocked', 'LogIgnored')) {
                [PSCustomObject]@{ Store = $store.Store; Profile = $profile.Name; Setting = $property; Value = $profile.$property }
            }
        }
    })
    $content += '<h3>' + (Get-ReportLabel 'Profilinställningar') + '</h3>' + (New-ReportTable -Rows $profileRows -Columns ([ordered]@{
        'Lager' = { param($r) $r.Store }; 'Profil' = { param($r) $r.Profile }
        'Inställning' = { param($r) $r.Setting }; 'Värde' = { param($r) $r.Value }
    }) -ExcelTitle 'Profilinställningar')
    $content += '<p>' + (Get-ReportLabel 'Regelinsamling:') + ' ' + (ConvertTo-ReportHtml $firewall.RuleLookupStatus) + '</p>'
    $ruleTable = New-ReportTable -Rows @($firewall.Rules) -Columns ([ordered]@{
        'Namn' = { param($r) $r.DisplayName }; 'ID' = { param($r) $r.Name }; 'Grupp' = { param($r) $r.DisplayGroup }
        'Beskrivning' = { param($r) $r.Description }; 'Aktiverad' = { param($r) $r.Enabled }
        'Profil' = { param($r) $r.Profile }; 'Riktning' = { param($r) $r.Direction }; 'Åtgärd' = { param($r) $r.Action }
        'Status' = { param($r) $r.Status }; 'Källtyp' = { param($r) $r.PolicyStoreSourceType }; 'Källa' = { param($r) $r.PolicyStoreSource }
    }) -ExcelTitle 'Brandväggsregler'
    $content += New-ReportDetails 'Visa brandväggsregler' $ruleTable
    $content += Get-ReportErrors $firewall
    foreach ($message in @($firewall.Errors | Where-Object { $_ })) { $attention.Add(((Get-ReportLabel 'Brandvägg: {0}') -f $message)) }
    if ($firewall.RuleLookupStatus -ne 'Available') { $attention.Add(((Get-ReportLabel 'Brandvägg: {0}') -f (ConvertTo-ReportText $firewall.RuleLookupStatus))) }
}
else { $content = '<p class="warning">' + (ConvertTo-ReportHtml $reports.Firewall.Error) + '</p>' }
$sections.Add((New-ReportSection 'firewall' 'Brandvägg' $content))

$policy = $reports.Policy.Data
if ($policy) {
    $content = (Get-ReportLabel '<p>Vald användare: {0}.</p>') -f (ConvertTo-ReportHtml $policy.PolicyUser)
    foreach ($scope in @('Computer', 'User')) {
        $part = $policy.$scope
        $label = if ($scope -eq 'Computer') { Get-ReportLabel 'Dator' } else { Get-ReportLabel 'Användare' }
        $content += '<p><strong>' + $label + ':</strong> ' + (ConvertTo-ReportHtml $part.Status)
        if ($part.Error) {
            $content += ' – ' + (ConvertTo-ReportHtml $part.Error)
            $attention.Add(((Get-ReportLabel 'Grupprincip {0}: {1}') -f $label, $part.Error))
        }
        elseif ($part.Status -eq 'Available' -and $policyFiles[$scope]) {
            $content += (Get-ReportLabel ' – öppna {0} ur ZIP-filen för tillämpade och filtrerade GPO:er och inställningar.') -f (ConvertTo-ReportHtml $part.Report)
        }
        elseif ($part.Status -eq 'Available') {
            $content += Get-ReportLabel ' – HTML-rapporten saknas eller förekommer flera gånger i ZIP-filen.'
            $attention.Add(((Get-ReportLabel 'Grupprincip {0}: HTML-rapporten saknas eller förekommer flera gånger.') -f $label))
        }
        else { $attention.Add(((Get-ReportLabel 'Grupprincip {0}: status {1}.') -f $label, (ConvertTo-ReportText $part.Status))) }
        $content += '</p>'
    }
    $content += '<p class="muted">' + (Get-ReportLabel 'Resultatet visar senast registrerad principbearbetning. MDM-principer ingår inte nödvändigtvis.') + '</p>'
}
else { $content = '<p class="warning">' + (ConvertTo-ReportHtml $reports.Policy.Error) + '</p>' }
$sections.Add((New-ReportSection 'policy' 'Grupprinciper' $content))

$attentionHtml = if ($attention.Count) {
    '<ul>' + (($attention | ForEach-Object { '<li>' + (ConvertTo-ReportHtml $_) + '</li>' }) -join '') + '</ul>'
}
else { '<p>' + (Get-ReportLabel 'Inga markerade avvikelser i de insamlade uppgifterna. Detta är inte en fullständig hälsokontroll.') + '</p>' }
$titleName = if ($common.ComputerName) { $common.ComputerName } elseif ($apps.ComputerName) { $apps.ComputerName } else { Get-ReportLabel 'Okänd dator' }
if ($Format -eq 'Excel') {
    if ($policy) {
        $excelSection = 'Grupprinciper'
        $policyRows = @(foreach ($scope in @('Computer', 'User')) {
            $part = $policy.$scope
            [PSCustomObject]@{
                Scope = if ($scope -eq 'Computer') { Get-ReportLabel 'Dator' } else { Get-ReportLabel 'Användare' }
                Status = $part.Status
                Error = $part.Error
                Report = $part.Report
                FileStatus = if ($policyFiles[$scope]) { Get-ReportLabel 'Finns i ZIP' } else { Get-ReportLabel 'Saknas eller förekommer flera gånger i ZIP' }
            }
        })
        $null = New-ReportTable -Rows $policyRows -Columns ([ordered]@{
            'Omfattning' = { param($r) $r.Scope }; 'Status' = { param($r) $r.Status }
            'Fel' = { param($r) $r.Error }; 'Rapport' = { param($r) $r.Report }; 'Filstatus' = { param($r) $r.FileStatus }
        }) -ExcelTitle 'Grupprinciprapporter'
    }

    $excelSheets = [ordered]@{}
    $overviewNotes = [System.Collections.Generic.List[string]]::new()
    $overviewNotes.Add(((Get-ReportLabel 'Dator: {0}') -f $titleName))
    $overviewNotes.Add(((Get-ReportLabel 'Källa: {0}') -f $zipFile.Name))
    if ($attention.Count -eq 0) {
        $overviewNotes.Add((Get-ReportLabel 'Inga markerade avvikelser i de insamlade uppgifterna. Detta är inte en fullständig hälsokontroll.'))
    }
    else { foreach ($message in $attention) { $overviewNotes.Add($message) } }
    $excelSheets[(Get-ReportLabel 'Översikt')] = [PSCustomObject]@{ Notes = $overviewNotes; Tables = @() }

    $sectionKeys = [ordered]@{
        'Dator' = 'Common'; 'Program' = 'Applications'; 'Profiler' = 'Profiles'; 'Wi-Fi' = 'Wifi'
        'Windows Update' = 'Updates'; 'Drivrutiner' = 'Drivers'; 'Brandvägg' = 'Firewall'; 'Grupprinciper' = 'Policy'
    }
    foreach ($name in $sectionKeys.Keys) {
        $notes = [System.Collections.Generic.List[string]]::new()
        $report = $reports[$sectionKeys[$name]]
        if ($report.Error) { $notes.Add($report.Error) }
        foreach ($message in @($report.Data.Errors | Where-Object { $_ })) { $notes.Add(((Get-ReportLabel 'Insamlingsfel: {0}') -f $message)) }
        switch ($name) {
            'Dator' {
                if ($common) {
                    $notes.Add(((Get-ReportLabel 'Antivirusinsamling: {0}.') -f (ConvertTo-ReportText $common.Security.AntivirusLookupStatus)))
                    $notes.Add(((Get-ReportLabel 'IP-adressinsamling: {0}.') -f (ConvertTo-ReportText $common.IpAddressStatus)))
                    $notes.Add((Get-ReportLabel 'Uppdateringsmånad avser publiceringsmånad, inte installationsdatum.'))
                    if ($release.Source) { $notes.Add(((Get-ReportLabel 'Källa för uppdateringsmånad: {0}') -f $release.Source)) }
                    $notes.Add((Get-ReportLabel 'Office-kontrollen avser Click-to-Run och kan inte utesluta äldre installationer. Kanalen är registervärdet och kan skilja sig från installerad version under ett kanalbyte.'))
                    if ($officeRelease.Source) { $notes.Add(((Get-ReportLabel 'Källa för Office-version: {0}') -f $officeRelease.Source)) }
                }
            }
            'Program' { if ($apps) { $notes.Add(((Get-ReportLabel 'Registrerade programposter: {0}. Samma program kan förekomma flera gånger.') -f $apps.Applications.Count)) } }
            'Profiler' {
                if ($profiles) {
                    $notes.Add(((Get-ReportLabel 'Kontouppslag: {0}. Inloggningsuppslag: {1}.') -f (ConvertTo-ReportText $profiles.AccountLookupStatus), (ConvertTo-ReportText $profiles.LastLogonLookupStatus)))
                    $notes.Add((Get-ReportLabel 'Senaste inloggning avser interaktiva händelser som finns kvar i säkerhetsloggen. Saknat datum betyder inte att kontot aldrig använts.'))
                }
            }
            'Wi-Fi' { if ($wifi) { $notes.Add(((Get-ReportLabel 'Wi-Fi-gränssnitt: {0}.') -f $wifi.Interfaces.Count)) } }
            'Windows Update' {
                if ($updates) {
                    $notes.Add(((Get-ReportLabel 'Omstartsindikatorer – Windows Update: {0}; komponentservice: {1}.') -f (ConvertTo-ReportText $updates.RebootIndicators.WindowsUpdate), (ConvertTo-ReportText $updates.RebootIndicators.ComponentBasedServicing)))
                    $notes.Add((Get-ReportLabel 'Historiken visar försök och högst 50 poster, inte alla tillgängliga uppdateringar. Omstartsindikatorerna är inte en fullständig kontroll.'))
                    $notes.Add((Get-ReportLabel 'Lokal tid avser datorn där uppgifterna samlades in. Automatic Updates-tider kan skilja sig från Windows-inställningarnas tid.'))
                }
            }
            'Drivrutiner' {
                if ($drivers) {
                    $notes.Add(((Get-ReportLabel 'Enhetsinsamling: {0}; drivrutinsinsamling: {1}.') -f (ConvertTo-ReportText $drivers.DeviceLookupStatus), (ConvertTo-ReportText $drivers.DriverLookupStatus)))
                    $notes.Add((Get-ReportLabel 'Ett gammalt drivrutinsdatum betyder inte att en uppdatering behövs. Andra problemkoder än 28 innebär inte nödvändigtvis saknad drivrutin.'))
                }
            }
            'Brandvägg' {
                if ($firewall) {
                    $notes.Add((Get-ReportLabel 'Aktiva värden är sammanslagna; källan för en enskild profilinställning kan inte fastställas här. RSOP visar grupprinciper, inte nödvändigtvis MDM. Tom RSOP bevisar inte lokala inställningar.'))
                    $notes.Add((Get-ReportLabel 'Reglerna avser ActiveStore. Portar, adresser, program och tjänster ingår inte; regler som inte ingår i ActiveStore visas inte.'))
                    $notes.Add(((Get-ReportLabel 'Regelinsamling: {0}') -f (ConvertTo-ReportText $firewall.RuleLookupStatus)))
                }
            }
            'Grupprinciper' {
                if ($policy) {
                    $notes.Add(((Get-ReportLabel 'Vald användare: {0}.') -f (ConvertTo-ReportText $policy.PolicyUser)))
                    $notes.Add((Get-ReportLabel 'Öppna grupprincipernas HTML-filer i ZIP-filen för tillämpade och filtrerade GPO:er och inställningar.'))
                    $notes.Add((Get-ReportLabel 'Resultatet visar senast registrerad principbearbetning. MDM-principer ingår inte nödvändigtvis.'))
                }
            }
        }
        $excelSheets[(Get-ReportLabel $name)] = [PSCustomObject]@{ Notes = $notes; Tables = $excelTables[$name] }
    }
    . "$PSScriptRoot\Private\TroubleshootingExcel.ps1"
    Export-TroubleshootingExcel -Path $outputFullPath -Sheets $excelSheets
    Get-Item -LiteralPath $outputFullPath -ErrorAction Stop
    return
}
$html = (
    '<!doctype html>',
    "<html lang=`"$Language`"><head><meta charset=`"utf-8`"><meta name=`"viewport`" content=`"width=device-width, initial-scale=1`">",
    "<title>$(Get-ReportLabel 'Felsökningsrapport') – $(ConvertTo-ReportHtml $titleName)</title>",
    '<style>',
    ':root{font-family:Segoe UI,Arial,sans-serif;color:#17233a;background:#f3f6fa}body{margin:0}header{background:#173655;color:white;padding:2rem max(1.5rem,calc((100% - 1200px)/2))}header h1{margin:0 0 .4rem}main{max-width:1200px;margin:auto;padding:1.5rem}nav{display:flex;flex-wrap:wrap;gap:.6rem;margin-bottom:1.5rem}nav a{background:#fff;color:#174e77;text-decoration:none;padding:.55rem .8rem;border-radius:.4rem;border:1px solid #d5dfeb}section{background:white;border:1px solid #dce5ef;border-radius:.6rem;padding:1.25rem 1.5rem;margin:1rem 0;box-shadow:0 2px 6px #152b4010}h2{margin-top:0;color:#173655}h3{margin-bottom:.5rem}p,li{line-height:1.5}.muted{color:#59697a}.warning{background:#fff5da;border-left:4px solid #d28a16;padding:.8rem 1rem}.table-wrap{overflow-x:auto}table{border-collapse:collapse;width:100%;font-size:.92rem}th,td{text-align:left;vertical-align:top;padding:.55rem;border-bottom:1px solid #e5ebf1;overflow-wrap:anywhere}th{background:#eef3f8}details{margin:1rem 0}summary{cursor:pointer;color:#175a88;font-weight:600}footer{color:#59697a;font-size:.85rem;margin:1.5rem 0}@media print{nav{display:none}details{display:block}section{break-inside:avoid}body{background:white}}',
    "</style></head><body><header><h1>$(Get-ReportLabel 'Felsökningsrapport')</h1><div>$(ConvertTo-ReportHtml $titleName) · $(Get-ReportLabel 'Källa:') $(ConvertTo-ReportHtml $zipFile.Name)</div></header>",
    "<main><nav><a href=`"#overview`">$(Get-ReportLabel 'Översikt')</a><a href=`"#computer`">$(Get-ReportLabel 'Dator')</a><a href=`"#applications`">$(Get-ReportLabel 'Program')</a><a href=`"#profiles`">$(Get-ReportLabel 'Profiler')</a><a href=`"#wifi`">Wi-Fi</a><a href=`"#updates`">$(Get-ReportLabel 'Uppdateringar')</a><a href=`"#drivers`">$(Get-ReportLabel 'Drivrutiner')</a><a href=`"#firewall`">$(Get-ReportLabel 'Brandvägg')</a><a href=`"#policy`">$(Get-ReportLabel 'Grupprinciper')</a></nav>",
    "<section id=`"overview`"><h2>$(Get-ReportLabel 'Att uppmärksamma')</h2>$attentionHtml</section>",
    ($sections -join "`n"),
    "<footer>$(Get-ReportLabel 'Sammanfattningen bygger enbart på rapporterna i arkivet. Saknade uppgifter är inte bevis för att problem saknas. Hantera rapporten som känslig information.')</footer></main></body></html>"
) -join "`n"

$stream = [System.IO.File]::Open($outputFullPath, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
try {
    $writer = [System.IO.StreamWriter]::new($stream, [System.Text.UTF8Encoding]::new($false))
    try { $writer.Write($html) }
    finally { $writer.Dispose() }
}
finally { $stream.Dispose() }
Get-Item -LiteralPath $outputFullPath -ErrorAction Stop
