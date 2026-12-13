# Windows scripts and functions

Utilities for Windows configuration, computer information, and maintenance.
Most files define a function; dot-source the file before calling it:

```powershell
# From the repository root
. .\Windows\Get-ComputerManufacturer.ps1
Get-ComputerManufacturer
Get-Help Get-ComputerManufacturer -Full
```

Some scripts also execute example commands when dot-sourced. Review a script
before loading it. GUI tools and maintenance scripts should be run on Windows.

## Files

| File | Purpose |
| --- | --- |
| `Disable-ShowHiddenFiles.ps1` / `Enable-ShowHiddenFiles.ps1` | Change the Explorer setting for hidden files. |
| `Disable-ShowKnownFileExtension.ps1` / `Enable-ShowKnownFileExtension.ps1` | Change the Explorer setting for known file extensions. |
| `Get-ComputerInformation.ps1` | Open a WPF computer-information tool. |
| `Get-ComputerManufacturer.ps1` | Get the manufacturer using CIM. |
| `Get-ComputerModel.ps1` | Get the model using CIM, with special handling for Lenovo. |
| `Get-ComputerSerialNumber.ps1` | Get the computer's serial number. |
| `Get-PingStatus.ps1` | Test whether a computer responds to a ping. |
| `Invoke-CleanTemp.ps1` | Remove temporary files; supports `-AllUsers`, `-Force`, and `-WhatIf`. |
| `Invoke-PnPReScan.ps1` | Rescan Plug and Play devices. |
| `New-ShortCut.ps1` | Define `New-Shortcut` for creating Windows shortcuts. |

## Examples

```powershell
# Open the computer information tool
.\Windows\Get-ComputerInformation.ps1

# Preview temporary-file cleanup in an elevated PowerShell session
. .\Windows\Invoke-CleanTemp.ps1
Invoke-CleanTemp -WhatIf

# Rescan devices; the script requests elevation if necessary
.\Windows\Invoke-PnPReScan.ps1

# Create a shortcut on the current user's desktop
. .\Windows\New-ShortCut.ps1
New-Shortcut -Source "$env:WINDIR\System32\notepad.exe" `
    -Destination "$env:USERPROFILE\Desktop\Notepad.lnk"
```

`Invoke-CleanTemp -Force` can close applications, and `-AllUsers` targets
additional user profiles. Review its help and test with `-WhatIf` before use.

## Screenshots

![Computer manufacturer](Pictures/Get-ComputerManufacturer01.png)
![Computer model](Pictures/Get-ComputerModel01.png)
![Temporary-file cleanup](Pictures/Invoke-CleanTemp.png)
![Plug and Play rescan](Pictures/Invoke-PnPReScan02.png)
![Shortcut creation](Pictures/New-Shortcut01.png)
