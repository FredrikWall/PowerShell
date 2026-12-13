function Release-TroubleshootingExcelObject {
    param ($Object)
    if ($null -ne $Object -and [Runtime.InteropServices.Marshal]::IsComObject($Object)) {
        [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($Object)
    }
}

function Get-TroubleshootingExcelColumn {
    param ([int]$Number)
    $name = ''
    while ($Number -gt 0) {
        $Number--
        $name = [char](65 + ($Number % 26)) + $name
        $Number = [int][Math]::Floor($Number / 26)
    }
    return $name
}

function Set-TroubleshootingExcelCells {
    param ($Sheet, [int]$FirstRow, [object[]]$Rows, [int]$ColumnCount)
    if ($Rows.Count -eq 0) { return }
    $lastRow = $FirstRow + $Rows.Count - 1
    if ($lastRow -gt 1048576 -or $ColumnCount -gt 16384) {
        throw (Get-ReportLabel 'Excel-bladets maximala storlek har överskridits.')
    }
    $values = New-Object 'object[,]' $Rows.Count, $ColumnCount
    for ($i = 0; $i -lt $Rows.Count; $i++) {
        for ($j = 0; $j -lt $ColumnCount; $j++) {
            $value = $Rows[$i][$j]
            if ($value -is [string] -and $value.Length -gt 32767) { throw (Get-ReportLabel 'Excel-cellens maximala längd har överskridits (32767 tecken).') }
            $values[$i, $j] = $value
        }
    }
    $lastColumn = Get-TroubleshootingExcelColumn $ColumnCount
    $range = $null
    try {
        $range = $Sheet.Range("A${FirstRow}:${lastColumn}${lastRow}")
        $range.NumberFormat = '@'
        $range.Value2 = $values
    }
    finally { Release-TroubleshootingExcelObject $range }
}

function Set-TroubleshootingExcelHeading {
    param ($Sheet, [int]$Row, [int]$ColumnCount, [bool]$Header)
    $lastColumn = Get-TroubleshootingExcelColumn $ColumnCount
    $range = $null
    $font = $null
    $interior = $null
    try {
        $range = $Sheet.Range("A${Row}:${lastColumn}${Row}")
        $font = $range.Font
        $font.Bold = $true
        if ($Header) {
            $font.Color = 0xFFFFFF
            $interior = $range.Interior
            $interior.Color = 0x553617
        }
    }
    finally {
        Release-TroubleshootingExcelObject $interior
        Release-TroubleshootingExcelObject $font
        Release-TroubleshootingExcelObject $range
    }
}

function Export-TroubleshootingExcel {
    param ([string]$Path, [System.Collections.IDictionary]$Sheets)
    $directory = [System.IO.Path]::GetDirectoryName($Path)
    $temporaryPath = Join-Path $directory ('.troubleshooting-' + [guid]::NewGuid().ToString('N') + '.xlsx')
    $temporaryCreated = $false
    $excel = $null
    $books = $null
    $book = $null
    $worksheets = $null
    try {
        $reservation = [System.IO.File]::Open($temporaryPath, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
        $temporaryCreated = $true
        $reservation.Dispose()
        try { $excel = New-Object -ComObject Excel.Application -ErrorAction Stop }
        catch { throw ((Get-ReportLabel 'Microsoft Excel kunde inte startas: {0}') -f $_.Exception.Message) }
        $excel.Visible = $false
        $excel.DisplayAlerts = $false
        $excel.EnableEvents = $false
        $books = $excel.Workbooks
        $book = $books.Add(-4167)
        $worksheets = $book.Worksheets
        $names = @($Sheets.Keys)

        for ($index = $names.Count - 1; $index -ge 0; $index--) {
            $sheet = $null
            $usedRange = $null
            $usedColumns = $null
            $allColumns = $null
            try {
                if ($index -eq $names.Count - 1) { $sheet = $worksheets.Item(1) }
                else { $sheet = $worksheets.Add() }
                $name = $names[$index]
                $sheet.Name = $name
                $section = $Sheets[$name]
                $row = 1
                $maxColumns = 1
                Set-TroubleshootingExcelCells -Sheet $sheet -FirstRow $row -Rows (, [string[]]@($name)) -ColumnCount 1
                Set-TroubleshootingExcelHeading -Sheet $sheet -Row $row -ColumnCount 1 -Header $false
                $row++
                foreach ($note in $section.Notes) {
                    Set-TroubleshootingExcelCells -Sheet $sheet -FirstRow $row -Rows (, [string[]]@($note)) -ColumnCount 1
                    $row++
                }
                foreach ($table in $section.Tables) {
                    $row++
                    Set-TroubleshootingExcelCells -Sheet $sheet -FirstRow $row -Rows (, [string[]]@($table.Title)) -ColumnCount 1
                    Set-TroubleshootingExcelHeading -Sheet $sheet -Row $row -ColumnCount 1 -Header $false
                    $row++
                    $headerRow = $row
                    $columnCount = $table.Headers.Count
                    if ($columnCount -gt $maxColumns) { $maxColumns = $columnCount }
                    Set-TroubleshootingExcelCells -Sheet $sheet -FirstRow $row -Rows (, [string[]]$table.Headers) -ColumnCount $columnCount
                    Set-TroubleshootingExcelHeading -Sheet $sheet -Row $row -ColumnCount $columnCount -Header $true
                    $row++
                    for ($offset = 0; $offset -lt $table.Rows.Count; $offset += 500) {
                        $count = [Math]::Min(500, $table.Rows.Count - $offset)
                        $batch = $table.Rows.GetRange($offset, $count).ToArray()
                        Set-TroubleshootingExcelCells -Sheet $sheet -FirstRow $row -Rows $batch -ColumnCount $columnCount
                        $row += $count
                    }
                    if ($table.Rows.Count -gt 0 -and $table.Filterable) {
                        $filterRange = $null
                        try {
                            $lastColumn = Get-TroubleshootingExcelColumn $columnCount
                            $lastRow = $row - 1
                            $filterRange = $sheet.Range("A${headerRow}:${lastColumn}${lastRow}")
                            [void]$filterRange.AutoFilter()
                        }
                        finally { Release-TroubleshootingExcelObject $filterRange }
                    }
                }
                $usedRange = $sheet.UsedRange
                $usedColumns = $usedRange.Columns
                [void]$usedColumns.AutoFit()
                $allColumns = $sheet.Columns
                for ($columnIndex = 1; $columnIndex -le $maxColumns; $columnIndex++) {
                    $column = $null
                    try {
                        $column = $allColumns.Item($columnIndex)
                        if ($column.ColumnWidth -gt 60) { $column.ColumnWidth = 60 }
                    }
                    finally { Release-TroubleshootingExcelObject $column }
                }
            }
            finally {
                Release-TroubleshootingExcelObject $allColumns
                Release-TroubleshootingExcelObject $usedColumns
                Release-TroubleshootingExcelObject $usedRange
                Release-TroubleshootingExcelObject $sheet
            }
        }
        $book.SaveAs($temporaryPath, 51)
        $book.Close($false)
        Release-TroubleshootingExcelObject $worksheets
        $worksheets = $null
        Release-TroubleshootingExcelObject $book
        $book = $null
        Release-TroubleshootingExcelObject $books
        $books = $null
        $excel.Quit()
        Release-TroubleshootingExcelObject $excel
        $excel = $null
        [System.IO.File]::Move($temporaryPath, $Path)
        $temporaryCreated = $false
    }
    finally {
        try {
            try { Release-TroubleshootingExcelObject $worksheets }
            finally {
                try {
                    if ($null -ne $book) {
                        try { $book.Close($false) }
                        finally { Release-TroubleshootingExcelObject $book }
                    }
                }
                finally { Release-TroubleshootingExcelObject $books }
            }
        }
        finally {
            try {
                if ($null -ne $excel) {
                    try { $excel.Quit() }
                    finally { Release-TroubleshootingExcelObject $excel }
                }
            }
            finally {
                if ($temporaryCreated -and [System.IO.File]::Exists($temporaryPath)) {
                    [System.IO.File]::Delete($temporaryPath)
                }
            }
        }
    }
}
