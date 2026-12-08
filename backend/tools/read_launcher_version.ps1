param([Parameter(Mandatory=$true)][string]$Launcher)
$ErrorActionPreference = 'Stop'
$assembly = [Reflection.Assembly]::ReflectionOnlyLoad([IO.File]::ReadAllBytes($Launcher))
$field = $assembly.GetType('DistributionUpdater', $true).GetField('LauncherVersion', 'Static,NonPublic')
if (-not $field.IsLiteral) { throw 'Expected a launcher version constant' }
$field.GetRawConstantValue()
