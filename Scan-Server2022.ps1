#requires -Version 2.0
[CmdletBinding()]
param(
    [string] $CabPath,
    [switch] $UseDefaults,
    [string] $IncludeTypes,
    [string] $ResultPath
)

# Keep the original script name available to existing callers.
& (Join-Path (Split-Path -Parent $MyInvocation.MyCommand.Path) 'Scan-WindowsServer.ps1') @PSBoundParameters
