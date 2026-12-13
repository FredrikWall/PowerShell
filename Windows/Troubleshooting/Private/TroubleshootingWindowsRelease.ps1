function Get-TroubleshootingWindowsRelease {
    param (
        [string]$ProductName,
        $BuildNumber,
        $UBR,
        [ValidateSet('sv', 'en')][string]$Language = 'sv',
        [switch]$Offline
    )

    $result = [ordered]@{
        Status = 'Unavailable'
        Label = $null
        ReleaseDate = $null
        Source = $null
        Error = $null
    }

    if ($Offline) {
        $result.Status = 'Offline'
        return [PSCustomObject]$result
    }
    if ([string]$BuildNumber -notmatch '^\d+$' -or [string]$UBR -notmatch '^\d+$') {
        $result.Error = if ($Language -eq 'en') { 'Build number or UBR is missing.' } else { 'Buildnummer eller UBR saknas.' }
        return [PSCustomObject]$result
    }

    $url = if ($ProductName -match '(?i)Windows Server') {
        'https://learn.microsoft.com/en-us/windows/release-health/windows-server-release-info'
    }
    elseif ($ProductName -match '(?i)Windows 11\b') {
        'https://learn.microsoft.com/en-us/windows/release-health/windows11-release-information'
    }
    elseif ($ProductName -match '(?i)Windows 10\b') {
        'https://learn.microsoft.com/en-us/windows/release-health/release-information'
    }
    else {
        $result.Status = 'Unsupported'
        $result.Error = if ($Language -eq 'en') { 'This Windows version is not supported for lookup.' } else { 'Windows-versionen stöds inte för uppslag.' }
        return [PSCustomObject]$result
    }
    $result.Source = $url

    try {
        $response = Invoke-WebRequest -Uri $url -UseBasicParsing -TimeoutSec 20 -ErrorAction Stop
        $expectedBuild = "$BuildNumber.$UBR"
        $releaseMatches = [System.Collections.Generic.List[object]]::new()
        $historyTables = 0
        foreach ($table in [regex]::Matches($response.Content, '(?is)<table\b[^>]*>.*?</table>')) {
            $headers = @([regex]::Matches($table.Value, '(?is)<th\b[^>]*>(.*?)</th>') | ForEach-Object {
                [System.Net.WebUtility]::HtmlDecode(($_.Groups[1].Value -replace '<[^>]*>', '')).Trim()
            })
            $typeIndex = [array]::IndexOf($headers, 'Update type')
            $dateIndex = [array]::IndexOf($headers, 'Availability date')
            $buildIndex = [array]::IndexOf($headers, 'Build')
            $kbIndex = [array]::IndexOf($headers, 'KB article')
            if ($typeIndex -lt 0 -or $dateIndex -lt 0 -or $buildIndex -lt 0 -or $kbIndex -lt 0) { continue }
            $historyTables++
            foreach ($row in [regex]::Matches($table.Value, '(?is)<tr\b[^>]*>.*?</tr>')) {
                $cells = @([regex]::Matches($row.Value, '(?is)<td\b[^>]*>(.*?)</td>') | ForEach-Object {
                    [System.Net.WebUtility]::HtmlDecode(($_.Groups[1].Value -replace '<[^>]*>', '')).Trim()
                })
                if ($cells.Count -ne $headers.Count -or $cells[$buildIndex] -ne $expectedBuild) { continue }
                $date = [datetime]::MinValue
                if (-not [datetime]::TryParseExact($cells[$dateIndex], 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$date)) { continue }
                if ($cells[$kbIndex] -notmatch '^KB\d+$' -or $cells[$typeIndex] -notmatch '^(\d{4})[.-](\d{2})\s+.+$') { continue }
                if ([int]$Matches[1] -ne $date.Year -or [int]$Matches[2] -ne $date.Month) { continue }
                $type = $cells[$typeIndex] -replace '^(\d{4})\.(\d{2})', '$1-$2'
                $releaseMatches.Add([PSCustomObject]@{ Date = $date; KB = $cells[$kbIndex]; Type = $type })
            }
        }
        if ($historyTables -eq 0) {
            if ($Language -eq 'en') { throw 'No known release history tables were found on the Microsoft page.' }
            throw 'Inga kända historiktabeller hittades på Microsofts sida.'
        }
        $unique = @($releaseMatches | Sort-Object Date, KB, Type -Unique)
        if ($unique.Count -eq 0) {
            $result.Status = 'NotFound'
            $result.Error = if ($Language -eq 'en') { "No exact match for build $expectedBuild in Microsoft's published history." } else { "Ingen exakt matchning för build $expectedBuild i Microsofts publicerade historik." }
        }
        elseif ($unique.Count -gt 1) {
            $result.Error = if ($Language -eq 'en') { "Multiple conflicting matches for build $expectedBuild." } else { "Flera motstridiga matchningar för build $expectedBuild." }
        }
        else {
            $item = $unique[0]
            $culture = if ($Language -eq 'en') { 'en-US' } else { 'sv-SE' }
            $month = $item.Date.ToString('MMMM yyyy', [Globalization.CultureInfo]::GetCultureInfo($culture))
            $result.Status = 'Available'
            $result.Label = "$month ($($item.KB), $($item.Type))"
            $result.ReleaseDate = $item.Date.ToString('yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)
        }
    }
    catch {
        $result.Error = if ($Language -eq 'en') { "Lookup failed: $($_.Exception.Message)" } else { "Uppslag misslyckades: $($_.Exception.Message)" }
    }
    [PSCustomObject]$result
}
