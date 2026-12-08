param(
    [Parameter(Mandatory = $true)]
    [string]$Output
)

# U6 (CM 2026-12-08 01:50): the distribution launcher "BA Planner v7.exe" carries the app's own logo,
# windows\runner\resources\app_icon.ico (the approved own logo, SHA-256 pinned 42044c93 in the release audit - not
# game art). The launcher is never replaced by an app update, so its icon is fixed at the build of each release ZIP.
# One compile for the self-synchronizing build (build_windows_release.ps1) and for the release packager's --launcher.

$ErrorActionPreference = "Stop"

$frontendDirectory = Split-Path -Parent $PSScriptRoot
$sources = @(
    (Join-Path $frontendDirectory "windows\release_launcher\Program.cs"),
    (Join-Path $frontendDirectory "windows\release_launcher\DistributionUpdater.cs")
)
$icon = Join-Path $frontendDirectory "windows\runner\resources\app_icon.ico"
if (-not (Test-Path -LiteralPath $icon -PathType Leaf)) {
    throw "Launcher icon not found: $icon"
}

$parameters = New-Object System.CodeDom.Compiler.CompilerParameters
[void]$parameters.ReferencedAssemblies.AddRange([string[]]@(
    "System.dll",
    "System.Core.dll",
    "System.Drawing.dll",
    "System.Windows.Forms.dll",
    "System.Web.Extensions.dll",
    "System.IO.Compression.dll",
    "System.IO.Compression.FileSystem.dll"
))
$parameters.GenerateExecutable = $true
$parameters.GenerateInMemory = $false
$parameters.OutputAssembly = $Output
$parameters.CompilerOptions = "/target:winexe /win32icon:`"$icon`""

Add-Type -Path $sources -CompilerParameters $parameters
