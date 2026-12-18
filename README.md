# Legacy Patcher

### Find missing Windows Server security updates offline.

Scan a Windows Server without connecting it to Windows Update or WSUS.
Legacy Patcher uses Microsoft's signed offline catalog and Windows
Update Agent to identify applicable missing updates and list their KB
numbers and titles.

Use the desktop GUI for an interactive scan, or PowerShell for scripted
checks and JSON/XML reports.

![Legacy Patcher GUI after an offline scan on Windows Server 2022](docs/screenshots/gui-results.png)

## Quick start

Open `LegacyPatcher-GUI.exe` on the server and approve the administrator prompt.

- **Scan with the bundled catalog.** Leave the default selection in place, choose the update types, and click **Run offline scan**.
- **Scan with an updated catalog.** Click **Choose catalog…**, select a local Microsoft `wsusscn2.cab`, and click **Run offline scan**. The GUI shows the full path. Click **Use bundled catalog** to switch back.

Select rows and press `Ctrl+C` to copy the results.

## Choose and refresh the catalog

Download `wsusscn2.cab` separately and copy it to the server. The GUI verifies that an external CAB has a trusted Microsoft signature using local Windows trust information. Windows Update Agent also validates the catalog before it scans. The GUI reports validation failures for the selected file. [Microsoft's offline scan documentation and CAB download](https://learn.microsoft.com/en-us/windows/win32/wua_sdk/using-wua-to-scan-for-updates-offline)

The catalog contains update metadata. It can only identify KBs present in that metadata. Obtain installation packages separately from the Microsoft Update Catalog. [Microsoft Update Catalog](https://www.catalog.update.microsoft.com/)

A newer external CAB lets you refresh GUI coverage without rebuilding the executable. PowerShell already accepts `-CabPath`. Rebuild the distributed executables to replace their embedded catalog. **File modified date** reflects the file's recorded modification time. Copying or downloading can change it, and it cannot establish the publication date or coverage.

## Windows Server compatibility and prerequisites

| Windows Server | Build | Windows PowerShell |
| --- | --- | --- |
| 2008 SP2 | 6002 or 6003 | Install 2.0 through Windows Management Framework |
| 2008 R2 SP1 | 7601 | 2.0 or later |
| 2012 | 9200 | 3.0 or later |
| 2012 R2 | 9600 | 4.0 or later |
| 2016 | 14393 | 5.1 |
| 2019 | 17763 | 5.1 |
| 2022 | 20348 | 5.1 |

The x64 GUI and offline scan have been verified on Windows Server 2022. The older releases are compatibility targets pending live scans.

Run the scanner as Administrator. Both EXEs are unsigned, require x64 and .NET Framework 4.5 or later, and use a private temporary folder under `%WINDIR%\Temp`. A bundled scan needs temporary disk space for an extracted CAB plus room for Windows Update Agent to process it. The GUI requires a full desktop installation, called Desktop Experience on newer releases. On Server Core, use the script or the console EXE where its .NET requirements are met. The script requires Windows PowerShell 2.0 or later. [Windows Management Framework versions](https://learn.microsoft.com/en-us/powershell/scripting/windows-powershell/wmf-overview) · [.NET Framework versions by server release](https://learn.microsoft.com/en-us/dotnet/framework/install/versions-and-dependencies)

On 2008 SP2 and 2008 R2 SP1, prepare Windows Update Agent and SHA-2 support before scanning. Microsoft lists KB4474419 plus servicing stack update KB4493730 for 2008 SP2 or KB4490628 for 2008 R2 SP1, followed by a restart. The current catalog is signed with SHA-256. [Microsoft's SHA-2 requirements](https://support.microsoft.com/en-us/servicing/os/windows/2020/09/2019-sha-2-code-signing-support-requirement-for-windows-and-wsus)

## PowerShell and console usage

Extract the folder ZIP and open Windows PowerShell as Administrator in that folder. The script uses `wsusscn2.cab` next to it by default.

```powershell
.\Scan-WindowsServer.ps1
.\Scan-WindowsServer.ps1 -CabPath 'D:\Offline Catalogs\wsusscn2.cab' -UseDefaults -ResultPath '.\results.json'
.\Scan-WindowsServer.ps1 -CabPath 'D:\Offline Catalogs\wsusscn2.cab' -UseDefaults -ResultPath '.\results.xml' -XmlReport
```

JSON reports require PowerShell 3.0 or later. XML reports work on all supported PowerShell versions.

Run the console EXE from an elevated terminal. It uses its bundled catalog.

```powershell
.\LegacyPatcher.exe
.\LegacyPatcher.exe --use-defaults
```

The default filters include OS cumulative updates and monthly rollups, servicing stack updates, and other OS security updates. Choose option 4 for .NET updates and option 5 for previews within the selected types.

## Coverage and limitations

- Results depend on the selected catalog, Windows Update Agent, the server's patch level, and applicable Extended Security Updates (ESU).
- Windows Update Agent omits potentially superseded updates. English title filters can miss updates with different naming or localized metadata.
- An empty report means the scan found no updates matching the selected catalog and filters. Use the server's update history and applicable Microsoft guidance to assess its patch status.

## Build and release

On Windows x64 with Windows PowerShell 5.1 and .NET Framework 4.x, run either build after obtaining the Microsoft CAB.

```powershell
.\Build-Packages.ps1 -CabPath 'D:\Catalogs\wsusscn2.cab' -Gui
.\Build-Packages.ps1 -CabPath 'D:\Catalogs\wsusscn2.cab'
```

The build verifies the CAB's Microsoft signature. The GUI build creates `LegacyPatcher-GUI.exe` in `dist\catalog-YYYY-MM-DD-gui`. The other build creates the console EXE and folder ZIP in `dist\catalog-YYYY-MM-DD`. Use `-OutputDirectory` to choose a destination.

The **Build Windows GUI draft release** GitHub Actions workflow downloads and verifies the latest Microsoft CAB, builds the x64 GUI, runs the bundled and external catalog checks on Windows Server 2022, and attaches the GUI EXE to a draft release. A versioned release branch also receives the updated screenshots.

External catalog selection starts in v1.2.1. The published v1.2.0 GUI uses its bundled catalog. [Published v1.2.0 release](https://github.com/aslihana/legacy-patcher/releases/tag/v1.2.0)
