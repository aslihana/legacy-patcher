#requires -Version 5.1
#requires -RunAsAdministrator
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string] $ExePath,
    [Parameter(Mandatory)]
    [string] $ScreenshotDirectory
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
[System.Windows.Interop.RenderOptions]::ProcessRenderMode = 'SoftwareOnly'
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

$assembly = [Reflection.Assembly]::LoadFrom($exe.FullName)
$app = New-Object Windows.Application
$controller = [Activator]::CreateInstance($assembly.GetType('ScanWindow', $true), $true)
$windowField = $controller.GetType().GetField('window', [Reflection.BindingFlags] 'Instance, NonPublic')
$window = $windowField.GetValue($controller)
$window.Show()

try {
    $context = New-Object Windows.Threading.DispatcherSynchronizationContext $window.Dispatcher
    [Threading.SynchronizationContext]::SetSynchronizationContext($context)
    Save-WindowImage $window 'gui-ready.png'

    $button = $window.FindName('ScanButton')
    $progress = $window.FindName('ScanProgress')
    $status = $window.FindName('Status')
    $button.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Button]::ClickEvent)))
    if (-not $progress.IsIndeterminate) { throw 'Clicking Run offline scan did not start a scan.' }

    $frame = New-Object Windows.Threading.DispatcherFrame
    $timer = New-Object Windows.Threading.DispatcherTimer
    $timer.Interval = [TimeSpan]::FromMilliseconds(250)
    $stopwatch = [Diagnostics.Stopwatch]::StartNew()
    $timer.Add_Tick({
        if (-not $progress.IsIndeterminate -or $stopwatch.Elapsed.TotalMinutes -ge 20) {
            $frame.Continue = $false
        }
    })
    $timer.Start()
    try { [Windows.Threading.Dispatcher]::PushFrame($frame) }
    finally { $timer.Stop() }

    if ($progress.IsIndeterminate) { throw 'The Windows Update Agent scan timed out.' }
    if ($status.Text -eq 'Scan failed.') {
        $details = $window.FindName('EmptyMessage').ToolTip
        throw "The GUI's offline scan failed. $details"
    }
    $server = $window.FindName('ServerLabel').Text
    if ($server -notmatch '^Windows Server \d{4}') {
        throw "The scan did not report a supported server. GUI label: $server"
    }
    Save-WindowImage $window 'gui-results.png'
    Write-Host "Verified the GUI and offline scan on $server. $($status.Text)"
}
finally {
    if (-not $window.FindName('ScanProgress').IsIndeterminate) { $window.Close() }
}
