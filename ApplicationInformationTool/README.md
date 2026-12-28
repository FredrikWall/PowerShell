# Application Information Tool

A standalone Windows GUI for extracting metadata from Windows executable
(`.exe`) files and Windows Installer (`.msi`) packages. The WPF interface and
both metadata readers are included in one PowerShell script.

## Overview

The tool reads information directly from an EXE version resource and PE
header, or an MSI package's Property table and Summary Information. It does
not execute EXE files or install MSI packages. MSI databases are opened in
read-only mode.

## Features

- **Extract metadata** - Read common application details from EXE and MSI files
- **One-file application** - UI and extraction functions are embedded in the script
- **Modern WPF interface** - Shared interface for both package types
- **Copy to clipboard** - Copy the displayed details as a timestamped report
- **Keyboard shortcuts** - Browse, refresh, copy, or clear without the mouse
- **Automatic extraction** - Information is read when a file is selected
- **Scrollable results** - All fields remain accessible when the window is short
- **Safe reading** - Reads metadata without launching or installing the file

## Application Details

**File:** `Start-ApplicationInformationTool.ps1`

The application uses Windows Presentation Foundation (WPF) and includes:

- EXE and MSI selection from the same file picker
- Product name and version for both formats
- Company name and language for EXE files
- Manufacturer, product code, and product language for MSI packages
- 32-bit or 64-bit architecture for EXE and MSI files
- Status messages and readable error notifications
- Timestamped clipboard reports

**Requirements:**

- Windows
- Windows PowerShell 5.1 or later with WPF support
- Windows Installer for reading MSI packages

## Screenshot
![Application Information Tool - WPF Edition](Pictures/Screenshot%202026-12-28%20115030.png)
## How to Use

### Quick Start

1. **Run the application:**
   ```powershell
   .\Start-ApplicationInformationTool.ps1
   ```

2. **Select an EXE or MSI file:**
   - Click **Browse...** or press `Ctrl+O`
   - Choose an `.exe` or `.msi` file
   - The metadata is extracted automatically

3. **View the results:**
   - EXE: Product Name, Product Version, Company Name, Language, and Architecture
   - MSI: Product Name, Product Version, Manufacturer, Product Code, Product Language, and Architecture

4. **Copy the information (optional):**
   - Click **Copy to Clipboard**
   - The report includes the file path and generation time

5. **Clear for another file:**
   - Click **Clear** or press `Esc`

### Keyboard Shortcuts

| Shortcut | Action |
| --- | --- |
| `Ctrl+O` | Open the file picker |
| `Ctrl+G` | Get information from the selected file |
| `Ctrl+C` | Copy the report when focus is outside a text box |
| `Esc` | Clear the selected file and results |

## Extracted Information

### Product Name

The product or application name as defined in the EXE version resource or MSI
package properties.

### Product Version

The product version stored in the EXE version resource or MSI `ProductVersion`
property.

### Company Name / Manufacturer

For EXE files, the company name from the version resource. For MSI packages,
the publisher name from the `Manufacturer` property.

### Product Code

The unique product identifier in the MSI package. This field is not applicable
to EXE files.

### Language

For EXE files, the language from the version resource. For MSI packages, the
numeric `ProductLanguage` property (Windows Installer language identifier).

### Architecture

For EXE files, the architecture is read from the executable's PE header. For
MSI packages, it is read from the package's Summary Information platform
template. Unsupported or missing platform information is displayed as
`Unknown`. An EXE setup bootstrapper's architecture may differ from the
architecture of the application it installs.

Unavailable values are displayed as `N/A`.

## Use Cases

### Software Inventory

Quickly identify product names, publishers, and versions without launching
installers.

### Package Management

Review EXE version details or find an MSI product code before deployment.

### Compliance Auditing

Record application metadata without installing the package.

### Troubleshooting

Check package identity, version, publisher, and language when investigating
deployment issues.

## Technical Details

### EXE Metadata

The tool uses the .NET `System.Diagnostics.FileVersionInfo` class to read the
version resource and reads the architecture from the executable's PE header.

### MSI Metadata

The tool uses the Windows Installer COM automation interface
(`WindowsInstaller.Installer`) to open the MSI database in read-only mode and
query the Property table and Summary Information platform template. COM
objects are released after use.

### Supported File Types

- Windows executable files (`.exe`)
- Windows Installer packages (`.msi`)

## Error Handling

- **File not found** - Reports when the selected file no longer exists
- **Unsupported file** - Only `.exe` and `.msi` files are accepted
- **Missing metadata** - Displays `N/A` for unavailable fields
- **Access or database error** - Displays an error message and updates the status

## Installation

No installation is required. The application itself is a single script:

1. Save `Start-ApplicationInformationTool.ps1`
2. Run it from Windows PowerShell:
   ```powershell
   .\Start-ApplicationInformationTool.ps1
   ```

If the execution policy blocks the script, check the configured policies and
follow your organization's guidance:

```powershell
Get-ExecutionPolicy -List
```

## Development

The complete application is in `Start-ApplicationInformationTool.ps1`.
The XAML interface is embedded in the script, as are the EXE and MSI
metadata-reading functions. Run `Get-Help .\Start-ApplicationInformationTool.ps1 -Full`
to view the script's comment-based help.

## Repository Structure

- **Start-ApplicationInformationTool.ps1** - Complete standalone WPF application
- **README.md** - This documentation

## Author

**Fredrik Wall**

- GitHub: [FredrikWall](https://github.com/FredrikWall)

## Version History

### Version 1.1 - 2026-12-28

- Added architecture detection for EXE files and MSI packages
- Included architecture in the clipboard report
- Made the interface more compact and scrollable, with buttons near the results

### Version 1.0 - Unified edition

- Combined EXE and MSI metadata readers in one application
- Added a shared WPF interface with automatic format-specific fields
- Embedded the interface and metadata functions in a single script
- Added timestamped clipboard export and keyboard shortcuts

## Related Tools

- [EXE Application Information Tool](https://github.com/FredrikWall/PowerShell/tree/master/EXE%20Application%20Information%20Tool)
- [MSI Information Tool](https://github.com/FredrikWall/PowerShell/tree/master/MSI%20Information%20Tool)

## Security Considerations

- The application does not execute EXE files or install MSI packages
- MSI packages are opened in read-only mode
- Metadata extraction does not guarantee that a package is safe; use appropriate
  security tools when analyzing files from untrusted sources
