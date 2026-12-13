function Get-TroubleshootingDrivers {
    $collectedAt = [DateTime]::UtcNow
    $errors = [System.Collections.Generic.List[string]]::new()
    $deviceStatus = 'Available'
    $driverStatus = 'Available'
    $devices = @()
    $drivers = @()

    try {
        $devices = @(Get-PnpDevice -PresentOnly -ErrorAction Stop)
    }
    catch {
        $deviceStatus = 'Unavailable'
        $errors.Add("Devices: $($_.Exception.Message)")
    }

    try {
        $drivers = @(Get-CimInstance -ClassName Win32_PnPSignedDriver -ErrorAction Stop)
    }
    catch {
        $driverStatus = 'Unavailable'
        $errors.Add("Drivers: $($_.Exception.Message)")
    }

    $driversById = @{}
    foreach ($driver in $drivers) {
        if ($driver.DeviceID) {
            if (-not $driversById.ContainsKey($driver.DeviceID)) {
                $driversById[$driver.DeviceID] = [System.Collections.Generic.List[object]]::new()
            }
            $driversById[$driver.DeviceID].Add($driver)
        }
    }

    $deviceReports = @(foreach ($device in $devices) {
        $matchingDrivers = if ($device.InstanceId -and $driversById.ContainsKey($device.InstanceId)) {
            @($driversById[$device.InstanceId].ToArray())
        }
        else { @() }
        [PSCustomObject]@{
            Name = $device.FriendlyName
            InstanceId = $device.InstanceId
            HardwareIds = @($device.HardwareID | Where-Object { $_ })
            Class = $device.Class
            Status = $device.Status
            ProblemCode = $device.ConfigManagerErrorCode
            ProblemDescription = $device.ProblemDescription
            MissingDriver = if ($null -ne $device.ConfigManagerErrorCode) { $device.ConfigManagerErrorCode -eq 28 } else { $null }
            DriverDetailsStatus = if ($driverStatus -ne 'Available') { 'Unavailable' } elseif ($matchingDrivers.Count -eq 0) { 'NotReported' } else { 'Available' }
            Drivers = @(foreach ($driver in $matchingDrivers) {
                $driverDate = if ($driver.DriverDate) { $driver.DriverDate.ToUniversalTime().Date } else { $null }
                [PSCustomObject]@{
                    Provider = $driver.DriverProviderName
                    Version = $driver.DriverVersion
                    Date = if ($driverDate) { $driverDate.ToString('yyyy-MM-dd') } else { $null }
                    AgeDays = if ($driverDate) { [int]($collectedAt.Date - $driverDate).TotalDays } else { $null }
                    InfName = $driver.InfName
                    IsSigned = $driver.IsSigned
                    Signer = $driver.Signer
                }
            })
        }
    })

    [PSCustomObject]@{
        SchemaVersion = 1
        ComputerName = $env:COMPUTERNAME
        CollectedAtUtc = $collectedAt.ToString('o')
        DeviceLookupStatus = $deviceStatus
        DriverLookupStatus = $driverStatus
        Devices = $deviceReports
        Errors = @($errors.ToArray())
    }
}
