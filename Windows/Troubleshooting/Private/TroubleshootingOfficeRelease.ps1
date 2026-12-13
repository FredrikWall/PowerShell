function Get-TroubleshootingOfficeRelease {
    param ([string]$Build, [switch]$Offline)

    $result = [ordered]@{ Status = 'Unavailable'; Version = $null; Source = $null; Error = $null }
    if (-not $Build) { return [PSCustomObject]$result }
    if ($Offline) {
        $result.Status = 'Offline'
        return [PSCustomObject]$result
    }
    if ($Build -notmatch '^16\.0\.(\d+)\.(\d+)$') {
        $result.Status = 'InvalidBuild'
        return [PSCustomObject]$result
    }

    $expectedBuild = "$($Matches[1]).$($Matches[2])"
    $result.Source = 'https://learn.microsoft.com/en-us/officeupdates/update-history-microsoft365-apps-by-date'
    try {
        $response = Invoke-WebRequest -Uri $result.Source -UseBasicParsing -TimeoutSec 20 -ErrorAction Stop
        $versions = [System.Collections.Generic.List[string]]::new()
        $historyTables = 0
        foreach ($table in [regex]::Matches($response.Content, '(?is)<table\b[^>]*>.*?</table>')) {
            $headers = @([regex]::Matches($table.Value, '(?is)<th\b[^>]*>(.*?)</th>') | ForEach-Object {
                [System.Net.WebUtility]::HtmlDecode(($_.Groups[1].Value -replace '<[^>]*>', '')).Trim()
            })
            if ($headers -notcontains 'Year' -or $headers -notcontains 'Release Date' -or $headers -notcontains 'Current Channel') { continue }
            $historyTables++
            foreach ($link in [regex]::Matches($table.Value, '(?is)<a\b[^>]*>(.*?)</a>')) {
                $text = [System.Net.WebUtility]::HtmlDecode(($link.Groups[1].Value -replace '<[^>]*>', '')).Trim()
                if ($text -match '^Version\s+(\d{4})\s+\(Build\s+(\d+\.\d+)\)$' -and $Matches[2] -eq $expectedBuild) {
                    $versions.Add($Matches[1])
                }
            }
        }
        if ($historyTables -eq 0) { $result.Status = 'InvalidHistory' }
        else {
            $unique = @($versions | Sort-Object -Unique)
            if ($unique.Count -eq 0) { $result.Status = 'NotFound' }
            elseif ($unique.Count -gt 1) { $result.Status = 'Ambiguous' }
            else {
                $result.Status = 'Available'
                $result.Version = $unique[0]
            }
        }
    }
    catch {
        $result.Status = 'Failed'
        $result.Error = $_.Exception.Message
    }
    return [PSCustomObject]$result
}
