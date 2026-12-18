# Legacy Patcher

Legacy Patcher scans the local Windows Server for applicable missing updates using Microsoft's signed offline catalog and Windows Update Agent (WUA). The results include KB numbers and titles. Obtain installation packages separately from the [Microsoft Update Catalog](https://www.catalog.update.microsoft.com/). [Microsoft's offline scan documentation](https://learn.microsoft.com/en-us/windows/win32/wua_sdk/using-wua-to-scan-for-updates-offline)

## Screenshots

![Legacy Patcher GUI with the default offline scan filters](docs/screenshots/gui-ready.png)

![Legacy Patcher GUI after an offline scan on Windows Server 2022](docs/screenshots/gui-results.png)

## Windows Server versions

| Windows Server | Build | Windows PowerShell |
| --- | --- | --- |
| 2008 SP2 | 6002 or 6003 | Install 2.0 through Windows Management Framework |
| 2008 R2 SP1 | 7601 | 2.0 or later |
| 2012 | 9200 | 3.0 or later |
| 2012 R2 | 9600 | 4.0 or later |
| 2016 | 14393 | 5.1 |
| 2019 | 17763 | 5.1 |
| 2022 | 20348 | 5.1 |

The EXEs are x64 and require .NET Framework 4.5 or later. The GUI requires a full desktop installation, called Desktop Experience on newer releases. On Server Core, use the script or the console EXE where its .NET requirements are met. The script requires Windows PowerShell 2.0 or later. [Windows Management Framework versions](https://learn.microsoft.com/en-us/powershell/scripting/windows-powershell/wmf-overview) · [.NET Framework versions by server release](https://learn.microsoft.com/en-us/dotnet/framework/install/versions-and-dependencies)

On 2008 SP2 and 2008 R2 SP1, prepare Windows Update Agent and SHA-2 support before scanning. Microsoft lists KB4474419 plus servicing stack update KB4493730 for 2008 SP2 or KB4490628 for 2008 R2 SP1, followed by a restart. The current catalog is signed with SHA-256. [Microsoft's SHA-2 requirements](https://support.microsoft.com/en-us/servicing/os/windows/2020/09/2019-sha-2-code-signing-support-requirement-for-windows-and-wsus)

The x64 GUI and offline scan were verified on Windows Server 2022. The older versions are compatibility targets pending a live offline scan on each version. Update availability depends on the catalog, WUA, the server's patch level and applicable Extended Security Updates (ESU). An empty report only means the supplied catalog and filters yielded no matching updates.

## Run a scan

**Desktop EXE.** Open `LegacyPatcher-GUI.exe` and approve the administrator prompt. Select update types and click **Run offline scan**. Select results and press `Ctrl+C` to copy them.

**Folder ZIP.** Extract all entries into one folder. Open Windows PowerShell as Administrator in that folder and run:

```powershell
.\Scan-WindowsServer.ps1
```

The script uses `wsusscn2.cab` next to it. Use `-CabPath 'D:\Catalogs\wsusscn2.cab'` for a different copy. For a file report, use `-ResultPath` on PowerShell 3.0 or later for JSON, or add `-XmlReport` on any supported PowerShell version.

**Console EXE.** Open a terminal as Administrator and run:

```powershell
.\LegacyPatcher.exe
```

Both EXEs are unsigned. They extract the CAB and script to a private folder under `%WINDIR%\Temp` for each scan. Allow at least the size of the EXE in temporary disk space, plus room for WUA to process the catalog.

The default filters include OS cumulative updates and monthly rollups, servicing stack updates, and other OS security updates. For .NET updates select option 4, and for previews within selected types select option 5. For unattended scans use `-UseDefaults` with the script or `--use-defaults` with the console EXE. WUA omits potentially superseded updates. The report uses English title patterns and can miss updates with different naming or localized metadata.

## Build or refresh the catalog

Download the CAB from [Microsoft's offline scan documentation](https://learn.microsoft.com/en-us/windows/win32/wua_sdk/using-wua-to-scan-for-updates-offline). Replace the CAB next to the script, or build new packages on a Windows x64 machine with Windows PowerShell 5.1 and .NET Framework 4.x.

```powershell
.\Build-Packages.ps1 -CabPath 'D:\Catalogs\wsusscn2.cab' -Gui
.\Build-Packages.ps1 -CabPath 'D:\Catalogs\wsusscn2.cab'
```

The build checks the CAB's Microsoft signature. The first command creates `LegacyPatcher-GUI.exe` in `dist\catalog-YYYY-MM-DD-gui`. The second creates the console EXE and folder ZIP in `dist\catalog-YYYY-MM-DD`. Use `-OutputDirectory` to choose a new destination. The displayed catalog date uses the CAB's file timestamp.

## GitHub release

Run **Build Windows GUI draft release** in the repository's Actions tab with a new tag such as `v1.2.0`. The workflow downloads and verifies the Microsoft CAB, builds the x64 GUI, runs an offline scan on Windows Server 2022, and attaches the EXE to a draft release. It also captures the GUI before and after the scan. Pushing a release branch such as `codex/windows-gui-release-v1.2.0` runs the same workflow and commits the screenshots to that branch.
