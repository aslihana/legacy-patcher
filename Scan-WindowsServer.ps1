#requires -Version 2.0
[CmdletBinding()]
param(
    [string] $CabPath,
    [switch] $UseDefaults,
    [string] $IncludeTypes,
    [string] $ResultPath,
    [switch] $XmlReport
)

$ErrorActionPreference = 'Stop'

$principal = New-Object Security.Principal.WindowsPrincipal ([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'Open Windows PowerShell as Administrator to run the offline scan.'
}

$os = Get-WmiObject -Class Win32_OperatingSystem
$serverNames = @{
    '6002'  = 'Windows Server 2008 SP2'
    '6003'  = 'Windows Server 2008 SP2'
    '7601'  = 'Windows Server 2008 R2 SP1'
    '9200'  = 'Windows Server 2012'
    '9600'  = 'Windows Server 2012 R2'
    '14393' = 'Windows Server 2016'
    '17763' = 'Windows Server 2019'
    '20348' = 'Windows Server 2022'
}
$serverName = $serverNames[[string] $os.BuildNumber]
if (@(2, 3) -notcontains $os.ProductType -or -not $serverName) {
    throw "Unsupported Windows version: $($os.Caption) (build $($os.BuildNumber)). See the supported versions in README.md."
}

if (-not $CabPath) {
    $CabPath = Join-Path (Split-Path -Parent $MyInvocation.MyCommand.Path) 'wsusscn2.cab'
}
if ($ResultPath -and -not $XmlReport -and $PSVersionTable.PSVersion.Major -lt 3) {
    throw 'JSON reports require Windows PowerShell 3.0 or later. Use -XmlReport for Windows PowerShell 2.0.'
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
    Write-Host '  1. OS cumulative updates and monthly rollups [included]'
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

Write-Host ('File modified date (UTC) {0:u}' -f $cab.LastWriteTimeUtc)
if ($cab.LastWriteTimeUtc -lt [DateTime]::UtcNow.AddDays(-45)) {
    Write-Warning 'The file modified date is more than 45 days ago. This date can change when the file is copied and does not establish publication date or coverage.'
}

$manager = New-Object -ComObject Microsoft.Update.ServiceManager
$serviceId = $null
try {
    # Use a volatile scan service so WUA can also release it when the session ends.
    $service = $manager.AddScanPackageService('Legacy Patcher Offline Scan', $cab.FullName, 0)
    $serviceId = [string] $service.ServiceID
    $session = New-Object -ComObject Microsoft.Update.Session
    $session.ClientApplicationID = 'Legacy Patcher'
    if ([Globalization.CultureInfo]::InstalledUICulture.TwoLetterISOLanguageName -eq 'en') {
        $session.UserLocale = [Globalization.CultureInfo]::InstalledUICulture.LCID
    }
    $searcher = $session.CreateUpdateSearcher()
    $searcher.ServerSelection = 3 # ssOthers, using the signed offline scan package.
    $searcher.ServiceID = $serviceId
    $searcher.IncludePotentiallySupersededUpdates = $false

    Write-Host "Scanning for missing $serverName updates..." -ForegroundColor Cyan
    $result = $searcher.Search("IsInstalled=0 and Type='Software'")
    if ($result.ResultCode -ne 2) { # orcSucceeded
        throw "WUA returned result code $($result.ResultCode). The scan did not complete successfully."
    }

    # Match the local product in the title or WUA metadata for shared packages.
    $productName = $serverName -replace ' SP[12]$', ''
    $productPattern = '\b' + [regex]::Escape($productName) + '\b'
    if ($productName -eq 'Windows Server 2008' -or $productName -eq 'Windows Server 2012') {
        $productPattern += '(?!\s+R2\b)'
    }
    if ($productName -eq 'Windows Server 2022') {
        $productPattern += '|\bMicrosoft Server operating system(?: version |-)21H2\b'
    }

    $number = 0
    $updates = @(foreach ($update in $result.Updates) {
        $title = [string] $update.Title
        if ($title -match '\bPreview\b' -and $selected -notcontains 5) { continue }

        $type = if ($title -match '\.NET\b') { 4 }
                elseif ($title -match '\bServicing Stack\b') { 2 }
                elseif ($title -match '\b(?:Cumulative Update|Monthly(?: Quality)? Rollup)\b') { 1 }
                elseif ($title -match '\bSecurity(?:[- ]Only)?(?: Quality)? Update\b') { 3 }
        if ($selected -notcontains $type) { continue }

        if ($title -notmatch $productPattern) {
            $productMatch = $false
            foreach ($category in $update.Categories) {
                if ($category.Type -eq 'Product' -and $category.Name -match $productPattern) {
                    $productMatch = $true
                    break
                }
            }
            if (-not $productMatch) { continue }
        }

        $number++
        New-Object PSObject -Property @{
            Number = $number
            KB = $update.KBArticleIDs -join ', '
            Title = $title
        }
    })
    if ($ResultPath) {
        $reportFile = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($ResultPath)
        if ($XmlReport) {
            $writer = [Xml.XmlWriter]::Create($reportFile)
            try {
                $writer.WriteStartElement('ScanReport')
                $writer.WriteElementString('ServerName', $serverName)
                $writer.WriteElementString('TotalMissing', [string] $result.Updates.Count)
                $writer.WriteStartElement('Updates')
                foreach ($update in $updates) {
                    $writer.WriteStartElement('MissingUpdate')
                    $writer.WriteElementString('Number', [string] $update.Number)
                    $writer.WriteElementString('KB', $update.KB)
                    $writer.WriteElementString('Title', $update.Title)
                    $writer.WriteEndElement()
                }
                $writer.WriteEndElement()
                $writer.WriteEndElement()
            }
            finally { $writer.Close() }
        }
        else {
            $report = New-Object PSObject -Property @{
                TotalMissing = $result.Updates.Count
                Updates = $updates
            }
            [IO.File]::WriteAllText($reportFile, ($report | ConvertTo-Json -Depth 4))
        }
    }
    else {
        Write-Host ('{0} matching update(s) from {1} missing software update(s) reported by this catalog.' -f $updates.Count, $result.Updates.Count)
        if ($updates.Count -gt 0) { $updates | Format-Table Number, KB, Title -AutoSize -Wrap }
    }
}
finally {
    if ($serviceId) {
        try { $manager.RemoveService($serviceId) }
        catch { Write-Warning "Could not remove the temporary WUA scan service $serviceId. $($_.Exception.Message)" }
    }
}
