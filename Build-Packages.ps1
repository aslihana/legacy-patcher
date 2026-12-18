#requires -Version 5.1
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string] $CabPath,
    [string] $OutputDirectory,
    [switch] $Gui
)

$ErrorActionPreference = 'Stop'
$cab = Get-Item -LiteralPath $CabPath
if ($cab.PSIsContainer -or $cab.Extension -ine '.cab') {
    throw 'Choose a Microsoft offline scan CAB file.'
}
$signature = Get-AuthenticodeSignature -LiteralPath $cab.FullName
if ($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Subject -notmatch '(?:^|,\s*)O=Microsoft Corporation(?:,|$)') {
    throw "The CAB must have a trusted Microsoft signature. $($signature.StatusMessage)"
}

$framework = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319'
$compiler = Join-Path $framework 'csc.exe'
if (-not (Test-Path -LiteralPath $compiler -PathType Leaf)) {
    throw 'The 64-bit .NET Framework C# compiler is required to build the app.'
}

if (-not $OutputDirectory) {
    $name = 'catalog-{0:yyyy-MM-dd}' -f $cab.LastWriteTimeUtc
    if ($Gui) { $name += '-gui' }
    $OutputDirectory = Join-Path $PSScriptRoot "dist\$name"
}
$outputPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputDirectory)
if (Test-Path -LiteralPath $outputPath) {
    throw "The output directory already exists. Choose a new -OutputDirectory. $outputPath"
}
$buildParent = Split-Path -Parent $outputPath
$stage = Join-Path $buildParent ('.build-' + [guid]::NewGuid().ToString('N'))
[void] [IO.Directory]::CreateDirectory($stage)

$script = Join-Path $PSScriptRoot 'Scan-WindowsServer.ps1'
$previousScript = Join-Path $PSScriptRoot 'Scan-Server2022.ps1'
$bundle = Join-Path $PSScriptRoot 'ScanBundle.cs'
$readme = Join-Path $PSScriptRoot 'README.md'
$exeName = if ($Gui) { 'LegacyPatcher-GUI.exe' } else { 'LegacyPatcher.exe' }
$exe = Join-Path $stage $exeName
$zip = Join-Path $stage 'LegacyPatcher-folder.zip'
$stamp = Join-Path $stage 'CatalogTimestamp.txt'
try {
    [IO.File]::WriteAllText($stamp, $cab.LastWriteTimeUtc.ToString('o', [Globalization.CultureInfo]::InvariantCulture))
    $resources = "/resource:$script,Scan-WindowsServer.ps1", "/resource:$stamp,CatalogTimestamp", "/resource:$($cab.FullName),wsusscn2.cab"
    Write-Host "Building $exeName..."
    if ($Gui) {
        $launcher = Join-Path $PSScriptRoot 'ScanWindow.cs'
        $layout = Join-Path $PSScriptRoot 'ScanWindow.xaml'
        $manifest = Join-Path $PSScriptRoot 'Gui.manifest'
        $catalogSignature = Join-Path $PSScriptRoot 'CatalogSignature.cs'
        $references = @('WPF\PresentationFramework.dll', 'WPF\PresentationCore.dll', 'WPF\WindowsBase.dll',
            'System.Xaml.dll', 'System.Xml.Linq.dll') | ForEach-Object { '/reference:' + (Join-Path $framework $_) }
        & $compiler /nologo /target:winexe /platform:x64 /optimize+ "/out:$exe" "/win32manifest:$manifest" `
            "/resource:$layout,ScanWindow.xaml" @resources @references $bundle $catalogSignature $launcher
    }
    else {
        $launcher = Join-Path $PSScriptRoot 'Launcher.cs'
        & $compiler /nologo /target:exe /platform:x64 /optimize+ "/out:$exe" @resources $bundle $launcher
    }
    if ($LASTEXITCODE -ne 0) { throw 'The C# compiler could not build the app.' }
    [IO.File]::Delete($stamp)

    if (-not $Gui) {
        Write-Host 'Building the folder ZIP...'
        Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
        $archive = [IO.Compression.ZipFile]::Open($zip, [IO.Compression.ZipArchiveMode]::Create)
        try {
            [void] [IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, $script, 'Scan-WindowsServer.ps1')
            [void] [IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, $previousScript, 'Scan-Server2022.ps1')
            [void] [IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, $cab.FullName, 'wsusscn2.cab', 'NoCompression')
            [void] [IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, $readme, 'README.md')
        }
        finally {
            $archive.Dispose()
        }
    }

    # Publish the staged artifacts together after the build completes.
    [IO.Directory]::Move($stage, $outputPath)
    Write-Host "Packages created in $outputPath"
}
finally {
    # Only remove files created by this build, including on a partial failure.
    if ([IO.Directory]::Exists($stage)) {
        [IO.File]::Delete($stamp)
        [IO.File]::Delete($exe)
        [IO.File]::Delete($zip)
        [IO.Directory]::Delete($stage)
    }
}
