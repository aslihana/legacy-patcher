#requires -Version 5.1
#requires -RunAsAdministrator
[CmdletBinding()]
param(
    [string] $CabPath = (Join-Path $PSScriptRoot 'wsusscn2.cab'),
    [switch] $UseDefaults,
    [string] $IncludeTypes,
    [string] $ResultPath
)

$ErrorActionPreference = 'Stop'

$os = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
if ($os.CurrentBuild -ne '20348' -or $os.InstallationType -notin 'Server', 'Server Core') {
    throw 'Run this scanner locally on Windows Server 2022 (build 20348).'
}

$cab = Get-Item -LiteralPath $CabPath
if ($cab.PSIsContainer -or $cab.Extension -ine '.cab') {
    throw 'Choose the Microsoft wsusscn2.cab file.'
}

$selected = 1, 2, 3
if ($IncludeTypes) {
    if ($IncludeTypes -notmatch '^[1-5](\s*,\s*[1-5])*$' -or $IncludeTypes -notmatch '[1-4]') {
        throw 'Choose at least one update type (1 through 4). Add 5 to allow previews.'
    }
    $selected = $IncludeTypes.Split(',') -as [int[]]
}
elseif (-not $UseDefaults) {
    Write-Host 'Choose update types for the offline report.'
    Write-Host '  1. OS cumulative updates       [included]'
    Write-Host '  2. Servicing stack updates     [included]'
    Write-Host '  3. Other OS security updates   [included]'
    Write-Host '  4. .NET updates                 [excluded]'
    Write-Host '  5. Allow previews in the selected types [excluded]'
    do {
        $answer = (Read-Host 'Enter numbers separated by commas, Enter for defaults, or Q to quit').Trim()
        if ($answer -eq 'Q') { return }
        if ($answer -eq '') { break }
        if ($answer -match '^[1-5](\s*,\s*[1-5])*$' -and $answer -match '[1-4]') {
            $selected = $answer.Split(',') -as [int[]]
            break
        }
        Write-Warning 'Choose one or more update types (1 through 4). Add 5 to allow previews.'
    } while ($true)
}

Write-Host ('Catalog file timestamp (UTC) {0:u}' -f $cab.LastWriteTimeUtc)
if ($cab.LastWriteTimeUtc -lt [DateTime]::UtcNow.AddDays(-45)) {
    Write-Warning 'This catalog file is over 45 days old. Use a fresh Microsoft catalog to check current coverage.'
}

$manager = New-Object -ComObject Microsoft.Update.ServiceManager
$serviceId = $null
try {
    # Use a volatile scan service so WUA can also release it when the session ends.
    $service = $manager.AddScanPackageService('Legacy Patcher Offline Scan', $cab.FullName, 0)
    $serviceId = [string] $service.ServiceID
    $session = New-Object -ComObject Microsoft.Update.Session
    $session.ClientApplicationID = 'Legacy Patcher'
    $session.UserLocale = 1033 # Request English titles for the filters below.
    $searcher = $session.CreateUpdateSearcher()
    $searcher.ServerSelection = 3 # ssOthers, using the signed offline scan package.
    $searcher.ServiceID = $serviceId
    $searcher.IncludePotentiallySupersededUpdates = $false

    Write-Host 'Scanning for missing Windows Server 2022 updates...' -ForegroundColor Cyan
    $result = $searcher.Search("IsInstalled=0 and Type='Software'")
    if ($result.ResultCode -ne 2) { # orcSucceeded
        throw "WUA returned result code $($result.ResultCode). The scan did not complete successfully."
    }

    $number = 0
    $updates = @(foreach ($update in $result.Updates) {
        $title = [string] $update.Title
        if ($title -notmatch 'Windows Server 2022|Microsoft server operating system version 21H2') { continue }
        if ($title -match '\bPreview\b' -and 5 -notin $selected) { continue }

        $type = if ($title -match '\.NET') { 4 }
                elseif ($title -match 'Cumulative Update') { 1 }
                elseif ($title -match 'Servicing Stack') { 2 }
                elseif ($title -match 'Security Update') { 3 }
        if ($type -notin $selected) { continue }

        $number++
        [pscustomobject]@{
            Number = $number
            KB = $update.KBArticleIDs -join ', '
            Title = $title
        }
    })
    if ($ResultPath) {
        $report = [pscustomobject]@{
            TotalMissing = $result.Updates.Count
            Updates = $updates
        }
        $reportFile = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($ResultPath)
        [IO.File]::WriteAllText($reportFile, ($report | ConvertTo-Json -Depth 4))
    }
    else {
        Write-Host ('{0} matching update(s) from {1} missing software update(s) reported by this catalog.' -f $updates.Count, $result.Updates.Count)
        if ($updates.Count -gt 0) { $updates | Format-Table -AutoSize -Wrap }
    }
}
finally {
    if ($serviceId) {
        try { $manager.RemoveService($serviceId) }
        catch { Write-Warning "Could not remove the temporary WUA scan service $serviceId. $($_.Exception.Message)" }
    }
}
