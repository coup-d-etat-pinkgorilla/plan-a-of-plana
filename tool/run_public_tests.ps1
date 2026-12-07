<#
.SYNOPSIS
Runs the tests that pass in the public tree (tool/public-tests.txt): Flutter unit/widget, Flutter process E2E, Python.

.DESCRIPTION
The public tree leaves out game-derived assets (they are generated from your own game install on first run), internal
documents and some development tools. Tests that depend on those are not listed in tool/public-tests.txt, so this
script runs only the listed ones. It never starts the game and never touches your BA Planner user folder: Flutter
runs with BA_PLANNER_USER_DIR pointed at the output folder and Python runs through backend/tools/run_isolated_tests.py.

Prerequisites (from the repository root):
  flutter on PATH (stable channel, Windows desktop enabled)
  py -3.11 -m venv backend\.venv
  backend\.venv\Scripts\python.exe -m pip install -e "backend[test]"

.EXAMPLE
powershell -ExecutionPolicy Bypass -File tool\run_public_tests.ps1
powershell -ExecutionPolicy Bypass -File tool\run_public_tests.ps1 -Only python
#>
param(
  [ValidateSet('all', 'flutter', 'python')] [string]$Only = 'all',
  [string]$Out = (Join-Path $env:TEMP ('plana-public-tests-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))),
  [switch]$SkipPubGet
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$frontend = Join-Path $root 'frontend'
$backend = Join-Path $root 'backend'
$listPath = Join-Path $PSScriptRoot 'public-tests.txt'

# 1. Read the list: "<kind><TAB><path>" with kind flutter | flutter-process | python.
#    Flutter paths are relative to frontend/, Python paths to the repository root.
$unit = New-Object System.Collections.Generic.List[string]
$proc = New-Object System.Collections.Generic.List[string]
$py = New-Object System.Collections.Generic.List[string]
$missing = New-Object System.Collections.Generic.List[string]
foreach ($line in [System.IO.File]::ReadAllLines($listPath)) {
  if ($line.Trim() -eq '' -or $line.StartsWith('#')) { continue }
  $kind, $path = $line.Split("`t", 2)
  $base = if ($kind -eq 'python') { $root } else { $frontend }
  if (-not (Test-Path -LiteralPath (Join-Path $base $path))) { $missing.Add($path); continue }
  switch ($kind) {
    'flutter' { $unit.Add($path) }
    'flutter-process' { $proc.Add($path) }
    'python' {
      $rel = $path -replace '^backend/tests/', '' -replace '\.py$', ''
      $py.Add($rel.Replace('/', '.'))
    }
    default { throw "Unknown kind '$kind' in $listPath" }
  }
}
if ($missing.Count -gt 0) {
  throw ("Listed test files are missing (" + $missing.Count + "), first: " + $missing[0] + ". Update tool/public-tests.txt.")
}

$runFlutter = $Only -in @('all', 'flutter')
$runPython = $Only -in @('all', 'python')
$venvPython = Join-Path $backend '.venv\Scripts\python.exe'
if ($runFlutter -and -not (Get-Command flutter -ErrorAction SilentlyContinue)) { throw 'flutter is not on PATH.' }
if ($runPython -and -not (Test-Path -LiteralPath $venvPython)) {
  throw 'backend\.venv is missing. Create it: py -3.11 -m venv backend\.venv; backend\.venv\Scripts\python.exe -m pip install -e "backend[test]"'
}

New-Item -ItemType Directory -Force -Path $Out | Out-Null
$summary = Join-Path $Out 'summary.txt'
Set-Content -LiteralPath $summary -Value ("public tests: flutter {0}, flutter-process {1}, python {2}" -f $unit.Count, $proc.Count, $py.Count) -Encoding utf8
Write-Host "Results: $Out"
$failed = New-Object System.Collections.Generic.List[string]
$ErrorActionPreference = 'Continue'

function Invoke-Stage([string]$Name, [string]$Dir, [string]$Exe, [string[]]$StageArgs) {
  $log = Join-Path $Out "$Name.log"
  $start = Get-Date
  Push-Location $Dir
  & $Exe @StageArgs *> $log
  $code = $LASTEXITCODE
  Pop-Location
  $line = "{0,-14} exit={1} {2:n0}s  {3}" -f $Name, $code, ((Get-Date) - $start).TotalSeconds, $log
  Add-Content -LiteralPath $summary -Value $line -Encoding utf8
  Write-Host $line
  if ($code -ne 0) { $failed.Add($Name) }
}

# 2. Flutter: same split as the private gate - unit/widget in batches of 40 without golden tests, process E2E serially.
if ($runFlutter) {
  $env:BA_PLANNER_USER_DIR = Join-Path $Out 'flutter-user-dir'
  New-Item -ItemType Directory -Force -Path $env:BA_PLANNER_USER_DIR | Out-Null
  if (-not $SkipPubGet) {
    Invoke-Stage 'pub-get' $frontend 'flutter' @('pub', 'get')
    # Without Windows Developer Mode, pub get resolves the packages and then exits 1 because plugin builds need
    # symlinks. Tests do not need those symlinks, so only a missing package config counts as a failure.
    if ($failed.Contains('pub-get') -and (Test-Path -LiteralPath (Join-Path $frontend '.dart_tool\package_config.json'))) {
      $failed.Remove('pub-get') | Out-Null
      Add-Content -LiteralPath $summary -Value 'pub-get: packages resolved; non-zero exit ignored (usually the Developer Mode symlink notice)' -Encoding utf8
    }
  }
  $size = 40
  for ($b = 0; $b -lt [math]::Ceiling($unit.Count / $size); $b++) {
    $take = [math]::Min($size, $unit.Count - $b * $size)
    Invoke-Stage ('flutter-' + ($b + 1)) $frontend 'flutter' (@('test', '--no-pub', '--exclude-tags', 'golden') + $unit.GetRange($b * $size, $take).ToArray())
  }
  if ($proc.Count -gt 0) {
    Invoke-Stage 'flutter-process' $frontend 'flutter' (@('test', '--no-pub', '--exclude-tags', 'golden', '--concurrency=1') + $proc.ToArray())
  }
}

# 3. Python: listed modules only, in an isolated child process (synthetic user/app-data folders, no game discovery).
if ($runPython) {
  $pyArgs = @('-B', 'tools\run_isolated_tests.py', '--output-dir', (Join-Path $Out 'python'))
  foreach ($name in $py) { $pyArgs += @('--test', $name) }
  Invoke-Stage 'python' $backend $venvPython $pyArgs
}

if ($failed.Count -eq 0) {
  Add-Content -LiteralPath $summary -Value 'PASS' -Encoding utf8
  Write-Host 'PASS'
  exit 0
}
Add-Content -LiteralPath $summary -Value ('FAIL: ' + ($failed -join ', ')) -Encoding utf8
Write-Host ('FAIL: ' + ($failed -join ', ') + ' - see the logs above')
exit 1
