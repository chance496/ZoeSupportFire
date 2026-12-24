[CmdletBinding()]
param(
    [string]$OutputRoot,
    [string]$LuaCompiler,
    [string]$LuaInterpreter,
    [string]$GameRoot = 'E:\SteamLibrary\steamapps\common\Palworld',
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$repoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$productionInfo = Get-Content -LiteralPath (Join-Path $repoRoot 'Info.json') `
    -Raw -Encoding UTF8 | ConvertFrom-Json
$productionReleaseName =
    "ZoeSupportFire-$([string]$productionInfo.Version)-Workshop"
$protectedReleaseNames = @(
    'ZoeSupportFire-0.5.2-Workshop',
    $productionReleaseName
) | Sort-Object -Unique
if ([string]::IsNullOrWhiteSpace($OutputRoot)) {
    $OutputRoot = Join-Path $repoRoot 'Build\PerformanceSnapshot-01a00966'
}
$outputFull = [IO.Path]::GetFullPath($OutputRoot)
$buildPrefix = [IO.Path]::GetFullPath(
    (Join-Path $repoRoot 'Build')
).TrimEnd('\') + '\'
if (-not $outputFull.StartsWith($buildPrefix,
    [StringComparison]::OrdinalIgnoreCase)) {
    throw "Performance snapshot output must stay under Build: $outputFull"
}

if ([string]::IsNullOrWhiteSpace($LuaCompiler)) {
    $command = Get-Command luac -ErrorAction SilentlyContinue
    if ($null -eq $command) { throw 'luac is required' }
    $LuaCompiler = $command.Source
}
if ([string]::IsNullOrWhiteSpace($LuaInterpreter)) {
    $command = Get-Command lua -ErrorAction SilentlyContinue
    if ($null -eq $command) { throw 'lua is required' }
    $LuaInterpreter = $command.Source
}

function Get-PathState {
    param([string[]]$Paths)
    $state = @{}
    foreach ($path in $Paths) {
        $full = [IO.Path]::GetFullPath($path)
        if (Test-Path -LiteralPath $full -PathType Leaf) {
            $state[$full] = (Get-FileHash -LiteralPath $full -Algorithm SHA256).Hash
        }
        elseif (Test-Path -LiteralPath $full -PathType Container) {
            $state[$full + '\<DIRECTORY>'] = '<PRESENT>'
            Get-ChildItem -LiteralPath $full -Recurse -File | ForEach-Object {
                $state[$_.FullName] = (Get-FileHash -LiteralPath $_.FullName `
                    -Algorithm SHA256).Hash
            }
        }
        else {
            $state[$full] = '<MISSING>'
        }
    }
    return $state
}

function Assert-StateEqual {
    param([hashtable]$Before, [hashtable]$After, [string]$Label)
    $changed = @($Before.Keys + $After.Keys | Sort-Object -Unique |
        Where-Object {
            -not $Before.ContainsKey($_) -or -not $After.ContainsKey($_) -or
            $Before[$_] -ne $After[$_]
        })
    if ($changed.Count -ne 0) {
        throw "$Label changed: $($changed -join ', ')"
    }
}

function Get-TreeHashes {
    param([string]$Root)
    $full = [IO.Path]::GetFullPath($Root)
    $hashes = @{}
    Get-ChildItem -LiteralPath $full -Recurse -File | ForEach-Object {
        $relative = $_.FullName.Substring($full.Length + 1).Replace('\', '/')
        $hashes[$relative] = (Get-FileHash -LiteralPath $_.FullName `
            -Algorithm SHA256).Hash
    }
    return $hashes
}

function Compare-HashMaps {
    param([hashtable]$Left, [hashtable]$Right)
    return @($Left.Keys + $Right.Keys | Sort-Object -Unique | Where-Object {
        -not $Left.ContainsKey($_) -or -not $Right.ContainsKey($_) -or
        $Left[$_] -ne $Right[$_]
    })
}

function Assert-NoMarkersInBytes {
    param([byte[]]$Bytes, [string[]]$Markers, [string]$Label)
    $ascii = [Text.Encoding]::ASCII.GetString($Bytes)
    $unicode = [Text.Encoding]::Unicode.GetString($Bytes)
    foreach ($marker in $Markers) {
        if ($ascii.IndexOf($marker, [StringComparison]::Ordinal) -ge 0 -or
            $unicode.IndexOf($marker, [StringComparison]::Ordinal) -ge 0) {
            throw "$Label contains local snapshot marker '$marker'"
        }
    }
}

function Assert-NoMarkersInTree {
    param([string]$Root, [string[]]$Markers, [string]$Label)
    if (-not (Test-Path -LiteralPath $Root)) { return }
    $files = if (Test-Path -LiteralPath $Root -PathType Leaf) {
        @(Get-Item -LiteralPath $Root)
    }
    else {
        @(Get-ChildItem -LiteralPath $Root -Recurse -File)
    }
    foreach ($file in $files) {
        Assert-NoMarkersInBytes -Bytes ([IO.File]::ReadAllBytes($file.FullName)) `
            -Markers $Markers -Label "$Label/$($file.Name)"
    }
}

function Assert-NoMarkersInZip {
    param([string]$Path, [string[]]$Markers, [string]$Label)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return }
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $archive = [IO.Compression.ZipFile]::OpenRead($Path)
    try {
        foreach ($entry in $archive.Entries) {
            if ([string]::IsNullOrEmpty($entry.Name)) { continue }
            $stream = $entry.Open()
            try {
                $memory = [IO.MemoryStream]::new()
                $stream.CopyTo($memory)
                Assert-NoMarkersInBytes -Bytes $memory.ToArray() `
                    -Markers $Markers -Label "$Label/$($entry.FullName)"
            }
            finally {
                $stream.Dispose()
            }
        }
    }
    finally {
        $archive.Dispose()
    }
}

$localMarkers = @(
    'zsf_perf_snapshot',
    'ZSF_PERF_SNAPSHOT_V1',
    'zsf_test.performance_snapshot',
    'ZSF_NativePerformanceOnUpdateWorkV1'
)
$productionPaths = @(
    (Join-Path $repoRoot 'Scripts\main.lua'),
    (Join-Path $repoRoot 'Scripts\zsf\deferred_bootstrap.lua'),
    (Join-Path $repoRoot 'dlls\main.dll'),
    (Join-Path $repoRoot 'NativeBridge\zoe_damage_bridge.cpp'),
    (Join-Path $repoRoot 'Workshop\.workshop.json')
)
foreach ($releaseName in $protectedReleaseNames) {
    $productionPaths += Join-Path $repoRoot "Release\$releaseName"
    $productionPaths += Join-Path $repoRoot "Release\$releaseName.zip"
    $productionPaths += Join-Path $repoRoot "Release\$releaseName.zip.sha256"
    $productionPaths += Join-Path $repoRoot "Release\$releaseName-files.sha256"
}
$activePaths = @(
    (Join-Path $GameRoot 'Pal\Binaries\Win64\Mods\ZoeSupportFire'),
    (Join-Path $GameRoot 'Mods\NativeMods\UE4SS\Mods\ZoeSupportFire'),
    (Join-Path $GameRoot 'Mods\NativeMods\UE4SS\Mods\PalSchema\mods\ZoeSupportFire'),
    (Join-Path $GameRoot 'Pal\Content\Paks\LogicMods\ZoeSupportFire.pak'),
    (Join-Path $GameRoot `
        'Pal\Content\Paks\~WorkshopMods\ZoeSupportFire\ZoeSupportFire_Native_P.pak')
)
$productionBefore = Get-PathState $productionPaths
$activeBefore = Get-PathState $activePaths

foreach ($luaFile in @(
    (Join-Path $repoRoot 'TestModes\PerformanceSnapshot\Scripts\main.lua'),
    (Join-Path $repoRoot `
        'TestModes\PerformanceSnapshot\Scripts\zsf_test\performance_snapshot.lua'),
    (Join-Path $repoRoot `
        'TestModes\PerformanceSnapshot\tests\performance_snapshot_test.lua'),
    (Join-Path $repoRoot `
        'TestModes\PerformanceSnapshot\tests\deferred_profile_main_test.lua')
)) {
    & $LuaCompiler -p $luaFile
    if ($LASTEXITCODE -ne 0) { throw "Lua syntax failed: $luaFile" }
}
foreach ($testScript in @(
    'performance_snapshot_test.lua',
    'deferred_profile_main_test.lua'
)) {
    & $LuaInterpreter (Join-Path $repoRoot `
        "TestModes\PerformanceSnapshot\tests\$testScript") $repoRoot
    if ($LASTEXITCODE -ne 0) {
        throw "Performance snapshot unit test failed: $testScript"
    }
}

& (Join-Path $PSScriptRoot 'Test-PerformanceSnapshotReader.ps1')
if ($LASTEXITCODE -ne 0) {
    throw 'Performance snapshot reader test failed'
}

$profileMainPath = Join-Path $repoRoot `
    'TestModes\PerformanceSnapshot\Scripts\main.lua'
$profileMainText = Get-Content -LiteralPath $profileMainPath -Raw -Encoding UTF8
if ($profileMainText -notmatch 'DeferredBootstrap\.start\s*\(' -or
    $profileMainText -notmatch 'profile_callback\s*=' -or
    $profileMainText -match 'require\s*\(\s*["'']zsf\.bootstrap["'']\s*\)' -or
    $profileMainText -match '(?<!Deferred)Bootstrap\.start\s*\(') {
    throw 'Snapshot profile main does not preserve the deferred production path'
}

$modulePath = Join-Path $repoRoot `
    'TestModes\PerformanceSnapshot\Scripts\zsf_test\performance_snapshot.lua'
$moduleText = Get-Content -LiteralPath $modulePath -Raw -Encoding UTF8
foreach ($forbidden in @(
    'LoopInGameThreadWithDelay',
    'ExecuteInGameThreadWithDelay',
    'ExecuteWithDelay',
    'logger:',
    'print('
)) {
    if ($moduleText.Contains($forbidden)) {
        throw "Snapshot module contains periodic/logging surface: $forbidden"
    }
}
$sinkCalls = [regex]::Matches($moduleText, 'self\.sink\s*\(').Count
if ($sinkCalls -ne 1) {
    throw "Snapshot module must have exactly one output call; found $sinkCalls"
}

Assert-NoMarkersInTree -Root (Join-Path $repoRoot 'Scripts\main.lua') `
    -Markers $localMarkers -Label 'production Scripts/main.lua'
Assert-NoMarkersInTree -Root (Join-Path $repoRoot `
    'Scripts\zsf\deferred_bootstrap.lua') `
    -Markers $localMarkers -Label 'production deferred_bootstrap.lua'
foreach ($releaseName in $protectedReleaseNames) {
    Assert-NoMarkersInTree -Root (Join-Path $repoRoot "Release\$releaseName") `
        -Markers $localMarkers -Label "production Workshop stage/$releaseName"
    Assert-NoMarkersInZip -Path (Join-Path $repoRoot "Release\$releaseName.zip") `
        -Markers $localMarkers -Label "production Workshop zip/$releaseName"
}

$builder = Join-Path $PSScriptRoot 'Build-PerformanceSnapshot.ps1'
$buildArguments = @{
    OutputRoot = $outputFull
    LuaCompiler = $LuaCompiler
    LuaInterpreter = $LuaInterpreter
}
if ($Force) { $buildArguments.Force = $true }
& $builder @buildArguments

$stage = Join-Path $outputFull 'local-readonly-snapshot'
$manifestPath = Join-Path $outputFull 'PROFILE_MANIFEST.json'
$zipPath = Join-Path $outputFull 'ZoeSupportFire-PerformanceSnapshot-local.zip'
foreach ($required in @(
    $stage,
    $manifestPath,
    $zipPath,
    (Join-Path $outputFull 'FILES.sha256'),
    (Join-Path $outputFull 'evidence\zoe_damage_bridge.performance_snapshot.cpp')
)) {
    if (-not (Test-Path -LiteralPath $required)) {
        throw "Performance snapshot artifact is missing: $required"
    }
}
$generatedNativePath = Join-Path $outputFull `
    'evidence\zoe_damage_bridge.performance_snapshot.cpp'
$generatedNativeText = Get-Content -LiteralPath $generatedNativePath `
    -Raw -Encoding UTF8
$onUpdateStart = $generatedNativeText.IndexOf(
    'void on_update() override',
    [StringComparison]::Ordinal
)
$onUpdateEnd = if ($onUpdateStart -ge 0) {
    $generatedNativeText.IndexOf(
        'using UE4SSLifecycle::on_lua_start;',
        $onUpdateStart,
        [StringComparison]::Ordinal
    )
} else { -1 }
$gameThreadStart = $generatedNativeText.IndexOf(
    'void service_lua_requests_on_game_thread()',
    [StringComparison]::Ordinal
)
$gameThreadEnd = if ($gameThreadStart -ge 0) {
    $generatedNativeText.IndexOf(
        'bool action_gate_blocks_class(',
        $gameThreadStart,
        [StringComparison]::Ordinal
    )
} else { -1 }
if ($onUpdateStart -lt 0 -or $onUpdateEnd -le $onUpdateStart -or
    $gameThreadStart -lt 0 -or $gameThreadEnd -le $gameThreadStart) {
    throw 'Generated native performance source boundaries were not found'
}
$onUpdateBody = $generatedNativeText.Substring(
    $onUpdateStart,
    $onUpdateEnd - $onUpdateStart
)
$gameThreadBody = $generatedNativeText.Substring(
    $gameThreadStart,
    $gameThreadEnd - $gameThreadStart
)
if (-not $onUpdateBody.Contains('g_performance_publish_requested.store') -or
    $onUpdateBody.Contains('notify_performance_on_update_work') -or
    -not $gameThreadBody.Contains('notify_performance_on_update_work')) {
    throw 'Native snapshot violated update-thread/game-thread Lua handoff'
}
$publisherStart = $generatedNativeText.IndexOf('void notify_performance_on_update_work()')
if ($publisherStart -lt 0 -or $publisherStart -ge $gameThreadStart) {
    throw 'Native snapshot publisher was not found before the game-thread service'
}
$publisherBody = $generatedNativeText.Substring(
    $publisherStart, $gameThreadStart - $publisherStart)
foreach ($guard in @(
    'std::unique_lock lua_guard(g_lua_lifetime_mutex, std::try_to_lock)',
    'if (!lua_guard.owns_lock()) { return; }',
    '!g_bridge_operational.load(std::memory_order_acquire)',
    'g_inside_lua_callback'
)) {
    if (-not $publisherBody.Contains($guard)) {
        throw "Native snapshot publisher lost a production lifetime guard: $guard"
    }
}
if (Test-Path -LiteralPath (Join-Path $stage '.workshop.json')) {
    throw 'Local snapshot stage contains Workshop publishing metadata'
}
foreach ($forbiddenPath in @(
    'Scripts\zsf\commands.lua',
    'Scripts\zsf\diagnostics.lua',
    'Scripts\tests',
    'NativeBridge'
)) {
    if (Test-Path -LiteralPath (Join-Path $stage $forbiddenPath)) {
        throw "Local snapshot stage contains development surface: $forbiddenPath"
    }
}

$manifest = Get-Content -LiteralPath $manifestPath -Raw -Encoding UTF8 |
    ConvertFrom-Json
$expectedDifferences = @(
    'Info.json',
    'Scripts/main.lua',
    'Scripts/zsf_test/performance_snapshot.lua',
    'TEST_PROFILE.json',
    'dlls/main.dll'
)
$manifestDifferences = @($manifest.actual_different_files | Sort-Object)
if (@(Compare-Object @($expectedDifferences | Sort-Object) `
    $manifestDifferences).Count -ne 0) {
    throw "Profile difference allowlist failed: $($manifestDifferences -join ', ')"
}
if ($manifest.local_only -ne $true -or
    $manifest.periodic_logging -ne $true -or
    $manifest.automatic_snapshot_seconds -ne 60 -or
    $manifest.workshop_mutated -ne $false -or
    $manifest.active_install_mutated -ne $false -or
    $manifest.save_mutated -ne $false) {
    throw 'Profile manifest local-only/non-mutation contract failed'
}
if ([string]::IsNullOrWhiteSpace(
    [string]$manifest.production_deferred_bootstrap_sha256
)) {
    throw 'Profile manifest is missing the protected deferred bootstrap hash'
}

$hashManifest = Join-Path $outputFull 'FILES.sha256'
foreach ($line in Get-Content -LiteralPath $hashManifest) {
    if ($line -notmatch '^([0-9A-F]{64})  (.+)$') {
        throw "Invalid FILES.sha256 line: $line"
    }
    $file = Join-Path $stage ($Matches[2].Replace('/', '\'))
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) {
        throw "Hashed stage file is missing: $($Matches[2])"
    }
    $actual = (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash
    if ($actual -ne $Matches[1]) {
        throw "Stage hash mismatch: $($Matches[2])"
    }
}

$testDll = Join-Path $stage 'dlls\main.dll'
$productionDll = Join-Path $repoRoot 'dlls\main.dll'
if ((Get-FileHash -LiteralPath $testDll -Algorithm SHA256).Hash -eq
    (Get-FileHash -LiteralPath $productionDll -Algorithm SHA256).Hash) {
    throw 'Test native DLL unexpectedly equals production DLL'
}
$testDllBytes = [IO.File]::ReadAllBytes($testDll)
$testDllAscii = [Text.Encoding]::ASCII.GetString($testDllBytes)
foreach ($requiredMarker in @(
    'ZSF_NativePerformanceOnUpdateWorkV1',
    'ZSF_NativeDamagePopupEvent',
    'start_mod',
    'uninstall_mod'
)) {
    if ($testDllAscii.IndexOf($requiredMarker,
        [StringComparison]::Ordinal) -lt 0) {
        throw "Test native DLL marker is missing: $requiredMarker"
    }
}
foreach ($forbiddenMarker in @(
    'zoe-native-dodge.log',
    'LUA_CALL_BEGIN',
    'DAMAGE_ENTRY_OBSERVED'
)) {
    if ($testDllAscii.IndexOf($forbiddenMarker,
        [StringComparison]::Ordinal) -ge 0) {
        throw "Test native DLL retained file-log marker: $forbiddenMarker"
    }
}

$scratchParent = [IO.Path]::GetFullPath((Join-Path $repoRoot '.zsf-test'))
New-Item -ItemType Directory -Path $scratchParent -Force | Out-Null
$zipExtract = Join-Path $scratchParent (
    'performance-snapshot-zip-' + [Guid]::NewGuid().ToString('N')
)
$zipExtractFull = [IO.Path]::GetFullPath($zipExtract)
$scratchPrefix = $scratchParent.TrimEnd('\') + '\'
if (-not $zipExtractFull.StartsWith($scratchPrefix,
    [StringComparison]::OrdinalIgnoreCase)) {
    throw "Unsafe ZIP extraction path: $zipExtractFull"
}
try {
    [IO.Compression.ZipFile]::ExtractToDirectory($zipPath, $zipExtractFull)
    $zipDifferences = @(Compare-HashMaps `
        (Get-TreeHashes $stage) `
        (Get-TreeHashes $zipExtractFull))
    if ($zipDifferences.Count -ne 0) {
        throw "ZIP does not mirror stage: $($zipDifferences -join ', ')"
    }
}
finally {
    if (Test-Path -LiteralPath $zipExtractFull) {
        Remove-Item -LiteralPath $zipExtractFull -Recurse -Force
    }
}

$productionAfter = Get-PathState $productionPaths
$activeAfter = Get-PathState $activePaths
Assert-StateEqual $productionBefore $productionAfter 'Production/Workshop files'
Assert-StateEqual $activeBefore $activeAfter 'Active installation'

Assert-NoMarkersInTree -Root (Join-Path $repoRoot 'Scripts\main.lua') `
    -Markers $localMarkers -Label 'post-build production Scripts/main.lua'
Assert-NoMarkersInTree -Root (Join-Path $repoRoot `
    'Scripts\zsf\deferred_bootstrap.lua') `
    -Markers $localMarkers -Label 'post-build production deferred_bootstrap.lua'
foreach ($releaseName in $protectedReleaseNames) {
    Assert-NoMarkersInTree -Root (Join-Path $repoRoot "Release\$releaseName") `
        -Markers $localMarkers `
        -Label "post-build production Workshop stage/$releaseName"
    Assert-NoMarkersInZip -Path (Join-Path $repoRoot "Release\$releaseName.zip") `
        -Markers $localMarkers `
        -Label "post-build production Workshop zip/$releaseName"
}

Write-Output "PERFORMANCE_SNAPSHOT_TEST PASS output=$outputFull"
Write-Output 'PERFORMANCE_SNAPSHOT_TEST output_policy=explicit-command-or-unoccupied-F8-plus-60s-automatic'
Write-Output 'PERFORMANCE_SNAPSHOT_TEST production=unchanged workshop=clean active=unchanged save=untouched'
Write-Output "PERFORMANCE_SNAPSHOT_TEST allowlist=$($expectedDifferences -join ',')"
