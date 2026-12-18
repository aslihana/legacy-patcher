#requires -Version 5.1
#requires -RunAsAdministrator
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string] $ExePath,
    [Parameter(Mandatory)]
    [string] $ScreenshotDirectory,
    [Parameter(Mandatory)]
    [string] $CabPath
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
[System.Windows.Media.RenderOptions]::ProcessRenderMode = 'SoftwareOnly'
$exe = Get-Item -LiteralPath $ExePath
$screenshots = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($ScreenshotDirectory)
[void] [IO.Directory]::CreateDirectory($screenshots)

function Save-WindowImage([Windows.Window] $Window, [string] $FileName) {
    $Window.UpdateLayout()
    $content = $Window.Content
    $bitmap = New-Object Windows.Media.Imaging.RenderTargetBitmap (
        [int] [Math]::Ceiling($content.ActualWidth)),
        ([int] [Math]::Ceiling($content.ActualHeight)), 96, 96, ([Windows.Media.PixelFormats]::Pbgra32)
    $bitmap.Render($content)
    $encoder = New-Object Windows.Media.Imaging.PngBitmapEncoder
    $encoder.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bitmap))
    $file = [IO.File]::Create((Join-Path $screenshots $FileName))
    try { $encoder.Save($file) }
    finally { $file.Dispose() }
}

$fixtures = Join-Path ([IO.Path]::GetTempPath()) ('LegacyPatcher test ' + [guid]::NewGuid().ToString('N'))
[void] [IO.Directory]::CreateDirectory($fixtures)
$external = Join-Path $fixtures 'external offline catalog.cab'
$invalid = Join-Path $fixtures 'unsigned catalog.cab'
$missing = Join-Path $fixtures 'missing catalog.cab'
$source = (Get-Item -LiteralPath $CabPath).FullName
$windowsTemp = Join-Path $env:WINDIR 'Temp'
$before = @(Get-ChildItem $windowsTemp -Directory -Filter 'LegacyPatcher-*' | ForEach-Object FullName)

function Assert-ScannerCleanup {
    $leftovers = @(Get-ChildItem $windowsTemp -Directory -Filter 'LegacyPatcher-*' |
        Where-Object { $before -notcontains $_.FullName })
    if ($leftovers.Count) { throw "A scan left temporary files behind: $($leftovers.FullName -join ', ')" }
}

function Click-Control($Control) {
    $Control.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Button]::ClickEvent)))
}

function Start-TestScan([string] $ExpectedError) {
    Click-Control $scanButton
    if (-not $progress.IsIndeterminate) { throw 'Clicking Run offline scan did not start a scan.' }
    if ($chooseButton.IsEnabled -or $bundledButton.IsEnabled) {
        throw 'Catalog controls must be disabled during a scan.'
    }

    $frame = New-Object Windows.Threading.DispatcherFrame
    $timer = New-Object Windows.Threading.DispatcherTimer
    $timer.Interval = [TimeSpan]::FromMilliseconds(250)
    $stopwatch = [Diagnostics.Stopwatch]::StartNew()
    $scanProgress = $progress
    $timer.Add_Tick({
        if (-not $scanProgress.IsIndeterminate -or $stopwatch.Elapsed.TotalMinutes -ge 20) {
            $frame.Continue = $false
        }
    }.GetNewClosure())
    $timer.Start()
    try { [Windows.Threading.Dispatcher]::PushFrame($frame) }
    finally { $timer.Stop() }

    if ($progress.IsIndeterminate) { throw 'The Windows Update Agent scan timed out.' }
    if (-not $chooseButton.IsEnabled) { throw 'Catalog controls stayed disabled after a scan.' }
    $details = $window.FindName('EmptyMessage').ToolTip
    if ($ExpectedError) {
        if ($status.Text -ne 'Scan failed.' -or $details -notlike "*$ExpectedError*") {
            throw "Expected the scan to fail with '$ExpectedError'. Status: $($status.Text). Details: $details"
        }
    }
    elseif ($status.Text -eq 'Scan failed.') {
        throw "The GUI's offline scan failed. $details"
    }
    elseif ($window.FindName('ServerLabel').Text -notmatch '^Windows Server \d{4}') {
        throw 'The scan did not report a supported server.'
    }
    Assert-ScannerCleanup
}

function Assert-ExternalCatalogUnchanged {
    $file = Get-Item -LiteralPath $external
    if ($file.Length -ne $original.Length -or $file.LastWriteTimeUtc -ne $originalDate -or
        $file.Attributes -ne $original.Attributes -or (Get-FileHash -LiteralPath $external).Hash -ne $originalHash) {
        throw 'The external catalog changed during the scan.'
    }
}

$window = $null
try {
    [IO.File]::Copy($source, $external)
    [IO.File]::WriteAllText($invalid, 'This is not a signed catalog.')
    $original = Get-Item -LiteralPath $external
    $originalDate = $original.LastWriteTimeUtc
    $originalHash = (Get-FileHash -LiteralPath $external).Hash
    $invalidHash = (Get-FileHash -LiteralPath $invalid).Hash

    $assembly = [Reflection.Assembly]::LoadFrom($exe.FullName)
    $app = New-Object Windows.Application
    $windowType = $assembly.GetType('ScanWindow', $true)
    $binding = [Reflection.BindingFlags] 'Instance, NonPublic'
    $selection = [pscustomobject] @{ Path = $null }
    $picker = [Func[Windows.Window, string]] { param($owner) $selection.Path }
    $controller = [Activator]::CreateInstance($windowType, $binding, $null, [object[]] @($picker), $null)
    $window = $windowType.GetField('window', $binding).GetValue($controller)
    $window.Show()
    $context = New-Object Windows.Threading.DispatcherSynchronizationContext $window.Dispatcher
    [Threading.SynchronizationContext]::SetSynchronizationContext($context)

    $scanButton = $window.FindName('ScanButton')
    $chooseButton = $window.FindName('ChooseCatalog')
    $bundledButton = $window.FindName('BundledCatalog')
    $pathBox = $window.FindName('CatalogPath')
    $sourceLabel = $window.FindName('CatalogLabel')
    $progress = $window.FindName('ScanProgress')
    $status = $window.FindName('Status')

    Click-Control $chooseButton
    if ($sourceLabel.Text -ne 'Bundled catalog' -or $bundledButton.IsEnabled) {
        throw 'Canceling the picker changed the default bundled selection.'
    }
    $selection.Path = $external
    Click-Control $chooseButton
    if ($pathBox.Text -ne $external -or $sourceLabel.Text -ne 'External catalog' -or -not $bundledButton.IsEnabled) {
        throw 'The selected external path was not displayed.'
    }
    $selection.Path = $null
    Click-Control $chooseButton
    if ($pathBox.Text -ne $external) { throw 'Canceling the picker lost the external selection.' }

    # Validate the external bundle mode and the existing private work-directory ACL.
    $bundleType = $assembly.GetType('ScanBundle', $true)
    $bundle = [Activator]::CreateInstance($bundleType, $binding, $null, [object[]] @($false), $null)
    try {
        $work = $bundleType.GetField('work', $binding).GetValue($bundle)
        if (Test-Path -LiteralPath (Join-Path $work 'wsusscn2.cab')) { throw 'External mode extracted the bundled CAB.' }
        $acl = Get-Acl -LiteralPath $work
        $sids = @($acl.GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier]) |
            ForEach-Object { $_.IdentityReference.Value })
        if (-not $acl.AreAccessRulesProtected -or $sids.Count -ne 2 -or
            $sids -notcontains 'S-1-5-18' -or $sids -notcontains 'S-1-5-32-544') {
            throw 'The private directory ACL changed.'
        }
    }
    finally { ([IDisposable] $bundle).Dispose() }
    Assert-ScannerCleanup

    $selection.Path = $invalid
    Click-Control $chooseButton
    Start-TestScan 'trusted Microsoft signature'
    if ($pathBox.Text -ne $invalid -or (Get-FileHash -LiteralPath $invalid).Hash -ne $invalidHash) {
        throw 'The invalid CAB was reset or altered.'
    }

    $selection.Path = $missing
    Click-Control $chooseButton
    Start-TestScan 'selected CAB could not be read'
    if ($pathBox.Text -ne $missing) { throw 'The unreadable CAB selection was reset.' }

    $selection.Path = $external
    Click-Control $chooseButton
    $exclusive = [IO.File]::Open($external, 'Open', 'Read', 'None')
    try { Start-TestScan 'selected CAB could not be read' }
    finally { $exclusive.Dispose() }
    Assert-ExternalCatalogUnchanged

    # Force a downstream scanner error after signature validation and work-directory creation.
    $readReport = $windowType.GetMethod('ReadReport', [Reflection.BindingFlags] 'Static, NonPublic')
    $progressCallback = New-Object 'System.Progress[string]'
    try {
        $null = $readReport.Invoke($null, [object[]] @(
            '9', $external.PSObject.BaseObject, $progressCallback.PSObject.BaseObject))
        throw 'The scanner accepted an invalid update selection.'
    }
    catch {
        if ($_.Exception.GetBaseException().Message -notlike '*Choose at least one update type*') { throw }
    }
    Assert-ExternalCatalogUnchanged
    Assert-ScannerCleanup

    Click-Control $bundledButton
    if ($pathBox.Text -or $sourceLabel.Text -ne 'Bundled catalog' -or $bundledButton.IsEnabled) {
        throw 'Switching to the bundled catalog failed.'
    }

    Write-Host 'Verified picker cancel handling, switching back, invalid and missing CAB errors, file preservation and private work-directory cleanup.'

    Save-WindowImage $window 'gui-ready.png'
    Start-TestScan
    Write-Host "Bundled scan passed. $($status.Text)"

    $selection.Path = $external
    Click-Control $chooseButton
    Start-TestScan
    Assert-ExternalCatalogUnchanged
    Save-WindowImage $window 'gui-results.png'
    Write-Host "External scan passed for a CAB path with spaces. $($status.Text)"
}
finally {
    if ($window -and -not $window.FindName('ScanProgress').IsIndeterminate) { $window.Close() }
    if ([IO.Directory]::Exists($fixtures)) { [IO.Directory]::Delete($fixtures, $true) }
}
