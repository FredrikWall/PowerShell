# MobiControl

Scripts for working with SOTI MobiControl.

## Restart-MobiControlService.ps1

Restarts the `MCDPSRV` MobiControl Deployment Service on the local computer.
Run it on a machine with that service installed, using an account permitted
to restart the service. Restarting it interrupts the service temporarily.

```powershell
.\Restart-MobiControlService.ps1
Get-Help .\Restart-MobiControlService.ps1 -Full
```
