# Troubleshooting inventory

The root folder contains the two scripts used by support:

- `Start-Troubleshooting.ps1` collects information on the computer being
  investigated and creates a ZIP archive.
- `New-TroubleshootingReport.ps1` creates an HTML or Excel report from that ZIP,
  for example on the support person's own computer.

Copy the scripts **and the `Private` folder** together to each computer where
they will be run. `Private` contains required supporting files and is not meant
to be run directly. `Tests` contains developer tests and is not required for
normal use. Keep the directory structure intact.

The examples below assume the current directory is `Troubleshooting`. On the
computer being investigated, run the collection step from an elevated Windows
PowerShell 5.1 or PowerShell 7 session (64-bit on 64-bit Windows):

```powershell
.\Start-Troubleshooting.ps1 -OutputDirectory C:\Reports
```

To collect user Group Policy results for someone other than the account running
the elevated script, specify the user explicitly:

```powershell
.\Start-Troubleshooting.ps1 -OutputDirectory C:\Reports -PolicyUser 'CONTOSO\User'
```

Without `-PolicyUser`, the user report targets the account running the script,
which may be the support administrator rather than the person being assisted.
The script does not automatically choose between signed-in users.

The output directory must already exist; it defaults to the current directory.
The script displays the current collection stage and returns the created ZIP
file. Profile size collection can take a while for large profiles. Its `Applications.json` contains
`SchemaVersion`, `ComputerName`, `CollectedAtUtc`, and an `Applications` array.

## Readable troubleshooting report

Transfer the ZIP securely to the support computer, together with the scripts
and `Private` folder if not already present. Create a standalone HTML summary
without recollecting data or modifying the archive:

```powershell
.\New-TroubleshootingReport.ps1 -ArchivePath C:\Reports\Troubleshooting_PC.zip
```

By default the HTML is written next to the ZIP with the same base name. Use
`-OutputPath C:\Reports\` to write it to an existing directory, or
`-OutputPath C:\Reports\Summary.html` to choose a file name. The output file
must not already exist. Open the HTML file in a browser; no administrator
privileges or external assets are needed. By default, the report looks up the
exact Windows build and UBR in Microsoft's release history to show the update's
publication month and KB number. Only the public Microsoft page is requested;
computer and archive details are not sent as query parameters. If lookup fails
or the build is not listed, the report says so and still shows the build/UBR.
Use `-Offline` to skip the lookup when no internet access is available.

Reports are in Swedish by default. Use `-Language en` for English, with HTML
or Excel. For example, to keep both languages, choose different output names:

```powershell
.\New-TroubleshootingReport.ps1 -ArchivePath C:\Reports\Troubleshooting_PC.zip -OutputPath C:\Reports\Report-sv.html
.\New-TroubleshootingReport.ps1 -ArchivePath C:\Reports\Troubleshooting_PC.zip -Language en -OutputPath C:\Reports\Report-en.html
.\New-TroubleshootingReport.ps1 -ArchivePath C:\Reports\Troubleshooting_PC.zip -Language en -Format Excel -OutputPath C:\Reports\Report-en.xlsx
```

`-Language sv` explicitly selects Swedish. The language changes the generated
report's labels and explanations, not collected names, Windows messages or
other source data. The original Group Policy HTML reports retain the language
in which Windows generated them.

For an Excel workbook instead of HTML, select the optional Excel format:

```powershell
.\New-TroubleshootingReport.ps1 -ArchivePath C:\Reports\Troubleshooting_PC.zip -Format Excel
```

Microsoft Excel desktop must be installed on the Windows computer creating
the workbook. Excel is not needed for the default HTML report. The workbook
is written next to the ZIP as `.xlsx`, or to the file or existing directory
specified by `-OutputPath`; existing files are never overwritten. The workbook
contains separate sheets for the overview and each report section, with
filters for programs, profiles, the complete device list and firewall rules. Text from the
archive is written as literal text, not Excel formulas. Numbers are stored as
numeric cells where possible; very large numbers and displayed timestamps
remain text to avoid losing precision or time-zone context. Missing reports and
collection failures are shown in the workbook. The original ZIP is unchanged.
As with the HTML report, the complete Group Policy settings are only in the
original HTML reports in the ZIP. Handle the workbook as sensitive information.

## Office and firewall inventory

Common information includes Office Click-to-Run product IDs, version,
architecture and the update channel reported by `UpdateChannel`. Known Microsoft
channel URLs are named; unknown URLs are retained rather than guessed. The
reported channel can differ from the installed build during a channel change.
`CDNBaseUrl` is also retained separately. No Click-to-Run product detected does
not prove Office is absent: older MSI installations and other installation
types are not covered, and product IDs can include Visio or Project.

The readable report also looks up the exact Office build in Microsoft's
Microsoft 365 Apps release history and displays the matching version, such as
2611, alongside the original build. This history covers published Microsoft 365
Apps releases; other Office editions and preview builds might not be listed.
If the build is missing, unrecognized, ambiguous, or the lookup fails, no
version is guessed. `-Offline` skips this lookup as well as the Windows lookup.
Only the public Microsoft page is requested, without sending inventory details;
the existing ZIP is not changed and can be reused for this lookup.

`Firewall.json` contains profile settings from ActiveStore (effective merged
settings), PersistentStore (local persistent settings), and RSOP (resultant
Group Policy), with an independent status and error for each. An empty RSOP
does not prove settings are local; these cmdlets do not identify the source of
each effective profile setting. The inventory includes ActiveStore rules and
their original source type and source, including non-GPO sources. It does not
include rules excluded from ActiveStore or rule conditions such as ports,
addresses, applications and services. The Excel firewall rules can be filtered.
Failures are shown rather than treated as empty or healthy results.

Older ZIPs need to be collected again for Office and firewall information.
Firewall rules, policy sources and other inventory can be sensitive; transfer
and store the ZIP and generated reports securely.

The overview calls out reported problems and collection failures; each section
also has details. Missing or unsupported reports are identified explicitly,
so older ZIPs can still be read without treating absent data as healthy.
It flags Windows releases published at least two calendar months before
collection, uptime strictly over seven days, and fixed drives with strictly
less than 20% free space. Windows release age uses the archive's collection
time, not the time the HTML is generated, and requires an exact online build
match. Uptime and disk checks use the collected seconds and byte counts.
Missing or invalid inputs are reported as not assessable. Publication age does
not by itself determine whether the system is supported or vulnerable.
Timestamps in the HTML are displayed as `yyyy-MM-dd HH:mm`; UTC and local
times retain their labels. The original JSON preserves seconds and time zone
information. Uptime is displayed in whole days, hours and minutes; remaining
seconds are omitted. The original JSON retains the uptime in seconds.
The original JSON files remain the source for full details. Group Policy GPO
names and settings are in the original `GroupPolicyComputer.html` and
`GroupPolicyUser.html` files inside the ZIP, not reconstructed from the status
JSON; open those files separately for the complete GPO results. The generated
summary and the original archive may contain sensitive system and user data.

## Archive contents

`Common.json` contains the computer name, domain membership and domain or
workgroup, and basic operating system information: name, version, release,
edition, build and update revision, architecture, last boot time in UTC and
uptime in seconds at collection time. Its `NetworkAdapters` array lists all adapters
that are up, including virtual adapters, with their interface index, MAC
address, and IPv4/IPv6 addresses. Addresses remain associated with their
adapter; an adapter can have multiple addresses or none. `IpAddressStatus`
and `Errors` distinguish an unsuccessful lookup from an empty result.
`DisplayVersion` falls back to `ReleaseId` on older Windows versions.

`Drivers.json` lists currently present Plug and Play devices, their device
instance and hardware IDs, status and Device Manager problem code. Code 28
sets `MissingDriver` to true: Windows reports that the device's drivers are
not installed. Other problem codes indicate device problems but do not
necessarily mean that a driver is missing; a null code leaves `MissingDriver`
unknown. Disabled devices can also have a problem code.

Where Windows reports driver details, the report includes provider, version,
driver package date, age in days, INF name and signature information.
`DriverDetailsStatus` distinguishes available details, no matching entry
(`NotReported`), and an unavailable driver lookup. No matching entry alone
does not prove a driver is missing. `DeviceLookupStatus`, `DriverLookupStatus`
and `Errors` show collection failures. Dates come from Windows' driver
inventory, are not installation dates, and may deliberately be old; age alone
does not establish that an update is needed or available. Negative age means
the reported date is in the future. Only present devices are included; not
all drivers or hidden/disconnected devices are represented. The script does
not search for updates, download or install drivers, or change device state.

`GroupPolicyComputer.html` and `GroupPolicyUser.html` are the native `gpresult`
reports for the computer and selected user, respectively. They show applied
and filtered GPOs and available policy details. `GroupPolicy.json` records the
requested user, independent collection status and errors for each scope, and
the names of successfully created reports. A failed scope does not prevent the
other report or the rest of the archive from being collected.

The selected user must have RSoP data available on this computer; specifying a
user does not guarantee a report, and permissions or unavailable data can
prevent collection. Results describe the last recorded policy processing,
not necessarily the current configuration in Active Directory. They do not
include all MDM policies. A workgroup computer cannot validate domain GPOs.
These reports can contain user names, group memberships, domain information,
and security settings; handle the archive accordingly.

`Security.AntivirusProducts` lists products registered with Windows Security
Center and their reported definition status (`UpToDate`, `OutOfDate`, or
`Unknown`). An empty list does not prove that no antivirus is installed.
`AntivirusLookupStatus` and `Errors` report lookup failures; Security Center
may not be available on Windows Server. The status is reported by the product,
not an independent check of the age of its signatures.

`Hardware` includes manufacturer, model, serial number, BIOS version,
processors, physical and currently available memory in bytes, video
controllers, and fixed local logical disks with total and free space in bytes
and GiB (1 GiB = 1,073,741,824 bytes). Multiple processors, video controllers
and drives are retained. The inventory includes virtual or basic video
controllers if Windows reports them. Missing values are null and collection
errors are recorded in `Errors`.

The ZIP also contains `Profiles.json`, with a separate account and profile
inventory:

- SID and resolved account name
- Account type, domain, full name, and description
- Disabled, locked-out, password, and account-status properties
- Local, Microsoft Entra/Azure AD, Microsoft account, domain, system, built-in,
  well-known, or unknown account classification
- Profile path and whether the profile exists or is currently loaded
- Latest recorded successful interactive sign-in on this computer, in UTC
  (`LastLogonUtc`), and its Windows logon type (`LastLogonType`)
- Registry profile state and load count
- Profile size in bytes and MB, file/directory counts, and whether size
  collection was complete or partial

`Profiles.json` includes accounts discovered through ProfileList even for
profiles that are currently signed out. It also includes local Windows accounts
that have no ProfileList entry. Profile directories are measured without
following reparse points or junctions. If a profile directory is inaccessible,
`SizeStatus` is `Partial` and `SizeErrorCount` reports the number of areas that
could not be read.

Last sign-in information comes from event 4624 in the local Security log and
includes interactive (2), Remote Desktop (10), cached interactive (11), and
cached remote interactive (12) logons. Network, service, and unlock events are
not counted. `LastLogonLookupStatus` reports whether the log could be read;
`Unavailable` includes the error. A null `LastLogonUtc` does not mean the
account has never signed in: auditing may have been disabled, events may have
been overwritten or cleared, or the log may be unavailable. Only events still
in this computer's Security log are considered, not sign-ins on other computers.
Reading the log can take time on systems with many sign-in events.

`Wifi.json` contains WLAN interfaces, connection status, the connected SSID,
signal, link rates and IP configuration, as well as saved profiles in their
Windows priority order. Each profile includes its source, connection mode,
hidden-network setting, authentication and encryption where available. Only
profiles visible to the account running the script are included. No Wi-Fi
passwords or security keys are exported. WLAN service, permissions or Windows
location privacy settings can prevent access to some information; check the
report's `Errors` and interface/profile `Error` fields.
IP addresses belong to the Wi-Fi adapter itself; virtual switches or bridges
may carry the IP configuration on another interface. `IpStatus` is `Unavailable`
when the adapter has no IP interface visible to the runtime.

`WindowsUpdates.json` contains Windows version information, update service
states, automatic update settings, selected Windows Update policy values,
and the last successful automatic search and installation times from the
Automatic Updates API in UTC and the collected computer's local time when
available. These are maintained by Automatic Updates and may differ from the
time shown in Windows Settings. Legacy
registry-based detection/download/installation times are also included when
available. Existing archives must be recollected to include the new API times.
The readable report shows a download row only when a legacy download time is
available; search and installation remain visible even when their times are missing.
The report also contains reboot
indicators, and up to 50 recent Windows Update Agent history entries. History
contains attempts as well as successful installations. The reboot indicators
are specific to Windows Update and component servicing, not an exhaustive
system-wide reboot check. The Windows product name comes from
`Win32_OperatingSystem.Caption` rather than the registry's compatibility name;
if unavailable, `ProductName` is null and `Errors` describes the failure.
Missing policy values mean the value was not found,
not necessarily that the effective setting is disabled. Managed settings can
also come from other sources such as MDM and are not fully represented here.
Collection errors are recorded in `Errors`. The script does not search for or
install updates, so it does not report all currently available updates.

Each entry records the display name, version, publisher, install date, scope,
user SID and resolved account name (for user entries), and source registry path.
`UserName` is typically in `DOMAIN\User` or `COMPUTER\User` format. If Windows
cannot translate the SID, an offline profile may fall back to the profile folder
name. Entries are not merged:
the same name can represent different installations or users.
For an offline profile, the user registry path is expressed under its SID, not
the temporary name used while its hive is loaded.

The inventory reads the machine-wide and per-user uninstall registry keys,
including local profiles that are not signed in. It temporarily loads and
unloads the registry hive of each profile that is not already loaded. Missing
uninstall keys are normal. A profile hive that is locked or otherwise cannot be
loaded is skipped with a warning so that the remaining inventory can be
completed. Application reads and archive creation failures still stop
collection. If unloading a hive fails, close the PowerShell session that ran
the script and run `reg.exe unload "HKU\<temporary-name>"` in a new elevated
session, using the exact temporary name from the warning. Do not unload other
users' hives.

Only applications registered in these uninstall keys are included. Portable
applications, Microsoft Store packages, and other software without an uninstall
entry may be missing. The registry source identifies the entry's location, not
necessarily the application's architecture. The report can contain computer
names, user SIDs, and installed-software details; handle the archive accordingly.
Additional collection steps can later add separate files to the archive.
