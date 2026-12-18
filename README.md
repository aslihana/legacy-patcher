# Legacy Patcher

Legacy Patcher reports applicable missing updates from Microsoft's signed offline scan catalog on the local Windows Server 2022 machine. The CAB contains detection metadata. Obtain installation packages separately from the [Microsoft Update Catalog](https://www.catalog.update.microsoft.com/). [Microsoft's offline scan documentation](https://learn.microsoft.com/en-us/windows/win32/wua_sdk/using-wua-to-scan-for-updates-offline)

## Run on Windows Server 2022

**Desktop EXE.** On Windows Server 2022 with Desktop Experience, open `LegacyPatcher-GUI.exe` and approve the administrator prompt. Use the checkboxes to select update types, then click **Run offline scan**. Matching update numbers, KBs and titles appear in the results table. Select rows and press `Ctrl+C` to copy them. The three OS update types are checked by default. .NET and previews are opt-in. [Windows Server installation options](https://learn.microsoft.com/windows-server/get-started/install-options-server-core-desktop-experience)

For the following packages, open Windows PowerShell as Administrator on the server.

**Folder ZIP.** Extract all entries into one folder and run the script from that folder.

```powershell
.\Scan-Server2022.ps1
```

The script reads `wsusscn2.cab` next to itself. Use `-CabPath 'D:\Catalogs\wsusscn2.cab'` to use a different copy.

**Console EXE.** Copy `LegacyPatcher.exe` to the server and run it from the elevated terminal.

```powershell
.\LegacyPatcher.exe
```

Both EXEs are unsigned and use Windows PowerShell and .NET Framework included with Windows Server 2022. They extract the CAB and script to a private temporary folder under `%WINDIR%\Temp` for each run. Allow at least the size of the EXE in temporary disk space, plus space for Windows Update Agent to process the catalog. Use the package permitted by your organization's application and PowerShell policies.

At the prompt, enter comma-separated numbers for the update types you want. Enter `1,2,3,4` for OS and .NET updates, or add `5` to also allow previews in those update types. Enter with a blank selection keeps the three OS choices from the original script. For unattended scans use `-UseDefaults` with the script or `--use-defaults` with the EXE.

Windows Update Agent omits potentially superseded updates before the report applies the selected title filters. The report uses English title patterns and can miss updates with different naming. Its results depend on what the supplied catalog covers. Review the selected KB articles for prerequisites on your server. The combined cumulative update can contain a servicing stack update and still require an earlier baseline. [Microsoft's Server 2022 update history](https://learn.microsoft.com/en-us/windows-server/get-started/windows-server-release-info#windows-server-2022-os-build-20348)

## Refresh the catalog

Download the current CAB from [Microsoft's offline scan documentation](https://learn.microsoft.com/en-us/windows/win32/wua_sdk/using-wua-to-scan-for-updates-offline). Replace the CAB next to the script, or rebuild the desired packages on a Windows x64 machine with .NET Framework 4.x.

```powershell
.\Build-Packages.ps1 -CabPath 'D:\Catalogs\wsusscn2.cab'
.\Build-Packages.ps1 -CabPath 'D:\Catalogs\wsusscn2.cab' -Gui
```

The build checks the CAB's Microsoft signature. The first command creates the ZIP and console EXE in `dist\catalog-YYYY-MM-DD`. The second creates the desktop EXE in `dist\catalog-YYYY-MM-DD-gui`. Use `-OutputDirectory` to select a new destination. The displayed catalog date is its file timestamp. A copy or download can change that timestamp.
