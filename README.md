# PowerShell Functions & Scripts

A collection of PowerShell functions, scripts, GUI tools, and examples for
system administration, application packaging, and test data generation.

## Explore the repository

### Functions and scripts

| Area | What's inside |
| --- | --- |
| [Active Directory](Active%20Directory/) | LDAP functions for querying and creating computers, groups, OUs, and users. Includes a separate AD lab setup. |
| [Applications](Applications/) | EXE and MSI metadata, installed applications, uninstall commands, and downloads. |
| [Internet](Internet/) | Public IP address lookup. |
| [Mobicontrol](Mobicontrol/) | MobiControl Deployment Service restart script. |
| [Names](Names/) | Name formatting and random test-name generation using `names.json`. |
| [SCCM](SCCM/) | Configuration Manager device collection management. |
| [Windows](Windows/) | Windows settings, computer information, temporary-file cleanup, and device rescans. |

### GUI tools

| Tool | Purpose |
| --- | --- |
| [Application Information Tool](ApplicationInformationTool/) | Read EXE and MSI metadata in a combined interface. |
| [EXE Application Information Tool](EXE%20Application%20Information%20Tool/) | Inspect EXE version information. |
| [MSI Information Tool](MSI%20Information%20Tool/) | Inspect Windows Installer package properties. |
| [Computer Information Tool](Windows/Get-ComputerInformation.ps1) | Display local computer, hardware, and security information. |
| [AD Group Member Tool](Active%20Directory/Measure-ADGroupMembers.ps1) | Count direct members of an Active Directory group. |

### Examples and resources

| Area | What's inside |
| --- | --- |
| [Fundamentals](Fundamentals/) | PowerShell examples, configuration templates, and reference material. |
| [PSAppDeployToolkit](PSAppDeployToolkit/) | A packaging template, VS Code snippets, and a cheat sheet. |

## Quick start

Run the following examples from the repository root.

### Load and use a function
```powershell
# Load a function
. .\Applications\Get-ExeAppInformation.ps1

# Use the function
Get-ExeAppInformation -Path "C:\Program Files\App\app.exe"

# View the function's help
Get-Help Get-ExeAppInformation -Full
```

### Launch a GUI tool
```powershell
# Launch the combined EXE and MSI tool
.\ApplicationInformationTool\Start-ApplicationInformationTool.ps1

# Launch EXE Information Tool
& '.\EXE Application Information Tool\ExeApplicationInformation.ps1'

# Launch MSI Information Tool
& '.\MSI Information Tool\MSIApplicationInformation.ps1'

# Launch Computer Information Tool
.\Windows\Get-ComputerInformation.ps1
```

### Generate test names
```powershell
# Load name generation functions
. .\Names\Get-GivenName.ps1
. .\Names\Get-SurName.ps1

# Generate random names
Get-GivenName -Country Sweden
Get-Surname -Country USA
```

## Documentation

See each folder's README for its available documentation. Functions can also be inspected with `Get-Help` after dot-sourcing their script.

## Requirements

- **PowerShell**: Windows PowerShell 5.1 or PowerShell 7; requirements vary by script
- **OS**: Most scripts target Windows
- **GUI Tools**: Windows with WPF support
- **Permissions**: Some functions require administrative privileges

Requirements vary by script. Review the code and test in a non-production
environment before use.

## Contributing

Contributions, issues, and feature requests are welcome! When using this code:
- Please provide attribution
- Keep original comments and author information intact
- Share improvements back to the community

## License

See the [LICENSE](LICENSE) file for license information.

## Contact

**Fredrik Wall**
- Email: wall.fredrik@gmail.com
- Blog: [www.poweradmin.se](https://www.poweradmin.se)
- GitHub: [github.com/FredrikWall](https://github.com/FredrikWall)
