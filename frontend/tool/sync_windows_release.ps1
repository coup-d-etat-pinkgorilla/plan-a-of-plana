param(
    [string]$FlutterCommand = "",
    [switch]$Force,
    [switch]$CheckOnly
)

$ErrorActionPreference = "Stop"

$frontendDirectory = Split-Path -Parent $PSScriptRoot
$projectDirectory = Split-Path -Parent $frontendDirectory
$backendDirectory = Join-Path $projectDirectory "backend"
$bundleSource = Join-Path $frontendDirectory "build\windows\x64\runner\Release"
$bundleDestination = Join-Path $projectDirectory "release"
$releaseExecutable = Join-Path $bundleDestination "ba_planner_v7.exe"
$stampName = ".ba_planner_build.json"
$stampPath = Join-Path $bundleDestination $stampName

function Get-NormalizedPath([string]$Path) {
    return [System.IO.Path]::GetFullPath($Path).TrimEnd(
        [System.IO.Path]::DirectorySeparatorChar,
        [System.IO.Path]::AltDirectorySeparatorChar
    )
}

function Assert-ProjectChildDirectory([string]$Path, [string]$ExpectedLeafPrefix) {
    $resolvedProject = Get-NormalizedPath $projectDirectory
    $resolvedPath = Get-NormalizedPath $Path
    $parent = Get-NormalizedPath (Split-Path -Parent $resolvedPath)
    $leaf = Split-Path -Leaf $resolvedPath

    if ($parent -ne $resolvedProject -or -not $leaf.StartsWith($ExpectedLeafPrefix)) {
        throw "Refusing to modify an unexpected generated directory: $resolvedPath"
    }
}

function Remove-GeneratedDirectory([string]$Path, [string]$ExpectedLeafPrefix) {
    Assert-ProjectChildDirectory $Path $ExpectedLeafPrefix
    if (Test-Path -LiteralPath $Path) {
        Remove-Item -LiteralPath $Path -Recurse -Force
    }
}

function Get-TrackedSourceFiles {
    $sourceTargets = @(
        (Join-Path $frontendDirectory "tool\sync_windows_release.ps1"),
        (Join-Path $frontendDirectory "lib"),
        (Join-Path $frontendDirectory "assets"),
        (Join-Path $frontendDirectory "windows\runner"),
        (Join-Path $frontendDirectory "windows\CMakeLists.txt"),
        (Join-Path $frontendDirectory "pubspec.yaml"),
        (Join-Path $frontendDirectory "pubspec.lock"),
        (Join-Path $backendDirectory "core"),
        (Join-Path $backendDirectory "data"),
        (Join-Path $backendDirectory "assets"),
        (Join-Path $backendDirectory "pyproject.toml"),
        # R-PACK-R18-SYNC: 배포용 Python 런타임 생성기가 바뀌어도 다시 만든다.
        (Join-Path $backendDirectory "tools\build_portable_python.py")
    )

    $files = foreach ($target in $sourceTargets) {
        if (-not (Test-Path -LiteralPath $target)) {
            continue
        }

        $item = Get-Item -LiteralPath $target
        if ($item.PSIsContainer) {
            Get-ChildItem -LiteralPath $target -File -Recurse |
                Where-Object { $_.Extension -ne ".pyc" }
        }
        else {
            $item
        }
    }

    return $files | Sort-Object FullName -Unique
}

function Get-SourceFingerprint {
    $lines = foreach ($file in Get-TrackedSourceFiles) {
        if ($file.FullName.StartsWith($frontendDirectory, [StringComparison]::OrdinalIgnoreCase)) {
            $relativePath = "frontend/" + $file.FullName.Substring($frontendDirectory.Length + 1)
        }
        else {
            $relativePath = "backend/" + $file.FullName.Substring($backendDirectory.Length + 1)
        }
        $relativePath = $relativePath.Replace("\", "/").ToLowerInvariant()
        $hash = (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash
        "$relativePath|$hash"
    }

    $payload = [System.Text.Encoding]::UTF8.GetBytes(($lines -join "`n"))
    $sha256 = [System.Security.Cryptography.SHA256]::Create()
    try {
        return ([System.BitConverter]::ToString($sha256.ComputeHash($payload))).Replace("-", "")
    }
    finally {
        $sha256.Dispose()
    }
}

function Assert-ReleasePayloadPath([string]$RelativePath) {
    $parts = $RelativePath.Replace('\', '/').ToLowerInvariant().Split('/')
    $leaf = $parts[-1]
    $blockedDirectories = @('test','tests','fixtures','__tests__','.git','.svn','.hg','.aws','.ssh','profiles','repository','logs','debug','scan-results','screenshots','recognition-assets','recognition-synth-cache','user-data','developer_tools')
    $blockedNames = @('gameassembly.dll','global-metadata.dat','.npmrc','.pypirc','credentials','credentials.json','.ba_planner_build.json','ba-data.lock','config.json','developer_tools.py')
    if (@($parts | Where-Object { $_ -in $blockedDirectories }).Count -or
        $leaf -in $blockedNames -or $leaf -eq '.env' -or $leaf.StartsWith('.env.') -or $leaf.EndsWith('.env') -or
        $leaf -match '\.(db|sqlite|sqlite3)(-wal|-shm|-journal)?$|\.(pem|key|pfx|p12)$' -or
        $leaf -match '^(get_(jp|steam)_key|read_iori_combat|extract_(jp|steam)_keys?)\.(py|ps1|cmd|bat|exe)$') {
        throw "Prohibited release payload: $RelativePath"
    }
}

function Assert-ReleasePayloadTree([string]$Root, [switch]$SkipSeparateDeveloperTools) {
    $pending = New-Object 'System.Collections.Generic.Stack[string]'
    $pending.Push($Root)
    while ($pending.Count) {
        $directory = $pending.Pop()
        foreach ($item in Get-ChildItem -LiteralPath $directory -Force) {
            $relative = $item.FullName.Substring($Root.Length + 1)
            if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "Linked release input: $relative" }
            if ($item.PSIsContainer -and $item.Name -in @('__pycache__','.pytest_cache')) { continue }
            if ($SkipSeparateDeveloperTools -and $directory -eq $Root -and $item.Name -eq 'developer_tools') { continue }
            Assert-ReleasePayloadPath $relative
            if ($item.PSIsContainer) { $pending.Push($item.FullName) }
        }
    }
}

function New-PortableBackendRuntime([string]$Destination) {
    $builder = Join-Path $backendDirectory 'tools/build_portable_python.py'
    $packages = Join-Path $backendDirectory '.venv/Lib/site-packages'
    $report = Join-Path ([IO.Path]::GetTempPath()) ('ba-runtime-' + [Guid]::NewGuid().ToString('N') + '.json')
    try {
        & py -3.11 -X utf8 $builder --site-packages $packages --output $Destination --report $report
        if ($LASTEXITCODE -ne 0) { throw 'Production-only portable Python build failed.' }
    }
    finally {
        if (Test-Path -LiteralPath $report) { Remove-Item -LiteralPath $report -Force }
    }
}

# 백엔드 런타임으로 복사하지 않는 입력(백엔드 폴더 기준 상대 경로). 첫 준비가 사용자 PC에서 만들거나, 개발 · 연구에만 쓰는 자료다.
# R-PACK-R18-SYNC(XB 11-24 · CM 11-25 07:55): asset_pack 전체 · 전투 DTO · battle_rules · asset_map을 뺀다.
# R-PACK-GATE4 2회째(11-25): 포장기(backend/tools/package_release.py)가 배포를 거절하는 첫 실행 자산도 뺀다 — 백엔드의 그림,
# 인식 자료의 글자 배열(.npz · .npy) · 글꼴 · 마스크 4종, 전술 이름 견본. 사용자 PC의 첫 준비가 만든다. 규칙을 바꾸면 포장기와 같이 바꾼다.
# spec/weapon-growth-stars-v1.json(R-KR-480789-PACK)과 R22 인식 명세 13개는 런타임이 열므로 남긴다.
# 이 함수만 따로 꺼내 실행하는 시험이 있다(test_release_developer_tools_exclusion) — 규칙 목록은 함수 안에 둔다.
function Test-BackendGenerationInput([string]$RelativePath) {
    $path = $RelativePath.Replace('\', '/')
    $prefixes = @(
        'assets/recognition/asset_pack/',
        'assets/recognition/v1/templates/tactical_lobby/names/',
        'assets/recognition/v1/templates/tactical_lobby/name_',
        'data/battle_rules/',
        'data/asset_map/'
    )
    $paths = @(
        'core/battle_execution_dto.py',
        'assets/recognition/spec/student-basic-skills-v1/layout.json',
        'assets/recognition/spec/student-skill-menu-v1/layout.json'
    )
    $imageExtensions = @(
        '.png', '.apng', '.jpg', '.jpeg', '.jfif', '.webp', '.bmp', '.dds', '.tga',
        '.gif', '.tif', '.tiff', '.avif', '.ico', '.svg', '.svgz', '.heic', '.heif'
    )
    $recognitionExtensions = @('.npz', '.npy', '.ttf', '.otf')
    $recognitionNames = @(
        'detail_name_masks.json',
        'basic_position_digits.json',
        'position_digit_bank.json',
        'whole_value_bank.json'
    )
    foreach ($prefix in $prefixes) {
        if ($path.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) { return $true }
    }
    if ($path -in $paths) { return $true }
    $leaf = $path.Substring($path.LastIndexOf('/') + 1)
    $dot = $leaf.LastIndexOf('.')
    $extension = if ($dot -lt 0) { '' } else { $leaf.Substring($dot).ToLowerInvariant() }
    if ($extension -in $imageExtensions) { return $true }
    if ($path.StartsWith('assets/recognition/', [StringComparison]::OrdinalIgnoreCase)) {
        if ($extension -in $recognitionExtensions) { return $true }
        if ($leaf -in $recognitionNames) { return $true }
    }
    return $false
}

# 기존 release/backend에 남으면 안 되는 것: 위 입력, 이전 런타임의 설치 출처 기록(dist-info/direct_url.json).
# 하나라도 있으면 소스 지문이 같아도 다시 만든다(R-PACK-R18-SYNC — 재사용 폴더에 남지 않게).
function Test-ReleaseBackendHasOmittedInputs([string]$BackendRoot) {
    if (-not (Test-Path -LiteralPath $BackendRoot -PathType Container)) { return $false }
    foreach ($file in Get-ChildItem -LiteralPath $BackendRoot -File -Recurse -Force) {
        $relative = $file.FullName.Substring($BackendRoot.Length + 1).Replace('\', '/')
        if (Test-BackendGenerationInput $relative) { return $true }
        if ($file.Name -eq 'direct_url.json' -and $file.Directory.Name.EndsWith('.dist-info')) { return $true }
    }
    return $false
}

function Copy-BackendRuntime([string]$Destination) {
    $runtimeTargets = @(
        (Join-Path $backendDirectory "core"),
        (Join-Path $backendDirectory "data"),
        (Join-Path $backendDirectory "assets")
    )
    foreach ($target in $runtimeTargets) { Assert-ReleasePayloadTree $target }
    New-Item -ItemType Directory -Path $Destination -Force | Out-Null
    foreach ($target in $runtimeTargets) {
        Get-ChildItem -LiteralPath $target -File -Recurse -Force |
            Where-Object { $_.Extension -ne ".pyc" } |
            ForEach-Object {
                $relativePath = $_.FullName.Substring($backendDirectory.Length + 1)
                if (Test-BackendGenerationInput $relativePath) { return }
                $destinationPath = Join-Path $Destination $relativePath
                $destinationParent = Split-Path -Parent $destinationPath
                New-Item -ItemType Directory -Path $destinationParent -Force | Out-Null
                Copy-Item -LiteralPath $_.FullName -Destination $destinationPath
            }
    }
    Copy-Item -LiteralPath (Join-Path $backendDirectory "pyproject.toml") -Destination $Destination

    $virtualEnvironment = Join-Path $backendDirectory ".venv"
    $virtualEnvironmentPython = Join-Path $virtualEnvironment "Scripts\python.exe"
    if (-not (Test-Path -LiteralPath $virtualEnvironmentPython)) {
        throw "Backend runtime environment is missing. Run 'uv venv backend\.venv --python 3.11' and install backend[test] before building Release."
    }
    New-PortableBackendRuntime (Join-Path $Destination '.venv')
    Assert-ReleasePayloadTree $Destination
}

function Resolve-FlutterCommand {
    if ($FlutterCommand) {
        if (Test-Path -LiteralPath $FlutterCommand) {
            return (Get-Item -LiteralPath $FlutterCommand).FullName
        }

        $explicitCommand = Get-Command $FlutterCommand -ErrorAction SilentlyContinue
        if ($explicitCommand) {
            return $explicitCommand.Source
        }

        throw "Flutter command was not found: $FlutterCommand"
    }

    $candidates = @()
    if ($env:FLUTTER_ROOT) {
        $candidates += (Join-Path $env:FLUTTER_ROOT "bin\flutter.bat")
    }
    $candidates += "C:\src\flutter\bin\flutter.bat"

    $pathCommand = Get-Command "flutter" -ErrorAction SilentlyContinue
    if ($pathCommand) {
        return $pathCommand.Source
    }

    foreach ($candidate in $candidates) {
        if (Test-Path -LiteralPath $candidate) {
            return (Get-Item -LiteralPath $candidate).FullName
        }
    }

    throw "Flutter SDK를 찾지 못했습니다. FLUTTER_ROOT를 설정하거나 -FlutterCommand를 지정해 주세요."
}

Assert-ProjectChildDirectory $bundleDestination "release"

$fingerprint = Get-SourceFingerprint
$recordedFingerprint = $null
if (Test-Path -LiteralPath $stampPath) {
    try {
        $stamp = Get-Content -LiteralPath $stampPath -Raw -Encoding UTF8 | ConvertFrom-Json
        $recordedFingerprint = $stamp.sourceFingerprint
    }
    catch {
        $recordedFingerprint = $null
    }
}

$isCurrent =
    (Test-Path -LiteralPath $releaseExecutable) -and
    ($recordedFingerprint -eq $fingerprint) -and
    -not (Test-ReleaseBackendHasOmittedInputs (Join-Path $bundleDestination "backend"))

if ($isCurrent -and -not $Force) {
    Write-Host "Release bundle is up to date."
    exit 0
}

if ($CheckOnly) {
    throw "Release bundle is stale. Run frontend\tool\build_windows_release.ps1 or launch BA Planner v7.exe."
}

if (Test-Path -LiteralPath $releaseExecutable) {
    $runningRelease = Get-Process -Name "ba_planner_v7" -ErrorAction SilentlyContinue |
        Where-Object {
            try {
                (Get-NormalizedPath $_.Path) -eq (Get-NormalizedPath $releaseExecutable)
            }
            catch {
                $false
            }
        }
    if ($runningRelease) {
        throw "실행 중인 Plan A of Plana를 닫은 뒤 다시 실행해 주세요. Release 파일을 갱신할 수 없습니다."
    }
}

$resolvedFlutterCommand = Resolve-FlutterCommand
Write-Host "Source changes detected. Building the Windows release..."

Push-Location $frontendDirectory
try {
    & $resolvedFlutterCommand build windows --release
    if ($LASTEXITCODE -ne 0) {
        throw "Flutter Windows release build failed with exit code $LASTEXITCODE."
    }
}
finally {
    Pop-Location
}

if (-not (Test-Path -LiteralPath (Join-Path $bundleSource "ba_planner_v7.exe"))) {
    throw "Release bundle was not created at $bundleSource."
}
Assert-ReleasePayloadTree $bundleSource

$stageDirectory = Join-Path $projectDirectory (".release-staging-" + [Guid]::NewGuid().ToString("N"))
$backupDirectory = Join-Path $projectDirectory (".release-backup-" + [Guid]::NewGuid().ToString("N"))
Assert-ProjectChildDirectory $stageDirectory ".release-staging-"
Assert-ProjectChildDirectory $backupDirectory ".release-backup-"

try {
    Copy-Item -LiteralPath $bundleSource -Destination $stageDirectory -Recurse
    Copy-BackendRuntime (Join-Path $stageDirectory "backend")

    # The separately built developer tools live under release/ but are not part
    # of the main runtime. Retain that bundle when publishing a new main build.
    $developerToolsBundle = Join-Path $bundleDestination "developer_tools"
    if (Test-Path -LiteralPath $developerToolsBundle -PathType Container) {
        Copy-Item -LiteralPath $developerToolsBundle -Destination $stageDirectory -Recurse
    }

    if (Test-Path -LiteralPath $bundleDestination) {
        Get-ChildItem -LiteralPath $bundleDestination -File -Filter "*.ba-section-studio.json" |
            ForEach-Object {
                Copy-Item -LiteralPath $_.FullName -Destination $stageDirectory
            }
    }

    $builtAtUtc = [DateTime]::UtcNow
    $stagedExecutable = Join-Path $stageDirectory "ba_planner_v7.exe"
    (Get-Item -LiteralPath $stagedExecutable).LastWriteTimeUtc = $builtAtUtc

    $stampData = [ordered]@{
        schemaVersion = 1
        sourceFingerprint = $fingerprint
        builtAtUtc = $builtAtUtc.ToString("o")
    }
    $stampData | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $stageDirectory $stampName) -Encoding UTF8

    if (Test-Path -LiteralPath $bundleDestination) {
        Move-Item -LiteralPath $bundleDestination -Destination $backupDirectory
    }

    try {
        Move-Item -LiteralPath $stageDirectory -Destination $bundleDestination
    }
    catch {
        if (Test-Path -LiteralPath $backupDirectory) {
            Move-Item -LiteralPath $backupDirectory -Destination $bundleDestination
        }
        throw
    }

    Remove-GeneratedDirectory $backupDirectory ".release-backup-"

    $launcherPath = Join-Path $projectDirectory "BA Planner v7.exe"
    if (Test-Path -LiteralPath $launcherPath) {
        try {
            (Get-Item -LiteralPath $launcherPath).LastWriteTimeUtc = $builtAtUtc
        }
        catch {
            Write-Warning "Release is current, but the launcher timestamp could not be updated: $($_.Exception.Message)"
        }
    }
}
finally {
    Remove-GeneratedDirectory $stageDirectory ".release-staging-"
}

Write-Host "Release bundle synchronized: $bundleDestination"
