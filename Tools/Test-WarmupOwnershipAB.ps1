[CmdletBinding()]
param(
    [string]$OutputRoot,
    [string]$BaseStageRoot,
    [string]$UnrealPak =
        'E:\Epic Games\UE_5.1\Engine\Binaries\Win64\UnrealPak.exe',
    [string]$Dotnet = 'dotnet',
    [string]$LuaCompiler,
    [string]$LuaInterpreter,
    [string]$UAssetWriterProject,
    [string]$Usmap,
    [string]$GameRoot = 'E:\SteamLibrary\steamapps\common\Palworld'
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$repoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
if ([string]::IsNullOrWhiteSpace($LuaCompiler)) {
    $compilerCommand = Get-Command 'luac' -ErrorAction SilentlyContinue
    if ($null -eq $compilerCommand) {
        throw 'luac is required to validate the no-Zoe autosave guard'
    }
    $LuaCompiler = $compilerCommand.Source
}
if ([string]::IsNullOrWhiteSpace($LuaInterpreter)) {
    $interpreterCommand = Get-Command 'lua' -ErrorAction SilentlyContinue
    if ($null -eq $interpreterCommand) {
        throw 'lua is required to test the no-Zoe autosave guard'
    }
    $LuaInterpreter = $interpreterCommand.Source
}
if ([string]::IsNullOrWhiteSpace($OutputRoot)) {
    $OutputRoot = Join-Path $repoRoot 'Build\WarmupOwnershipAB-01a00966'
}
if ([string]::IsNullOrWhiteSpace($BaseStageRoot)) {
    $BaseStageRoot = Join-Path $repoRoot `
        'Build\ScanPerformanceAB-01a00966\A-control'
}
if ([string]::IsNullOrWhiteSpace($UAssetWriterProject)) {
    $UAssetWriterProject = Join-Path $repoRoot `
        'Tools\UAssetWriter\UAssetWriter.csproj'
}
if ([string]::IsNullOrWhiteSpace($Usmap)) {
    $Usmap =
        'E:\SteamLibrary\steamapps\common\Palworld\Mods\Tools\UAssetAPI-source\UAssetAPI.Tests\TestAssets\TestManyAssets\Palworld\Palworld.usmap'
}

$outputFull = [IO.Path]::GetFullPath($OutputRoot)
$baseFull = [IO.Path]::GetFullPath($BaseStageRoot)
$buildPrefix = [IO.Path]::GetFullPath(
    (Join-Path $repoRoot 'Build')
).TrimEnd('\') + '\'
if (-not $outputFull.StartsWith(
        $buildPrefix,
        [StringComparison]::OrdinalIgnoreCase
    )) {
    throw "Warmup A/B output must stay under Build: $outputFull"
}
foreach ($requiredFile in @(
    $UnrealPak,
    $UAssetWriterProject,
    $Usmap,
    $LuaCompiler,
    $LuaInterpreter
)) {
    if (-not (Test-Path -LiteralPath $requiredFile -PathType Leaf)) {
        throw "Required validator input is missing: $requiredFile"
    }
}
foreach ($requiredDirectory in @($outputFull, $baseFull)) {
    if (-not (Test-Path -LiteralPath $requiredDirectory -PathType Container)) {
        throw "Required validator directory is missing: $requiredDirectory"
    }
}

$wAName = 'W-A-current-dual-owner'
$wBName = 'W-B-lua-single-owner'
$wARoot = Join-Path $outputFull $wAName
$wBRoot = Join-Path $outputFull $wBName
$saveGuardName = 'ZSFNoZoeAutosaveGuard'
$saveGuardRoot = Join-Path $outputFull $saveGuardName
foreach ($stage in @($wARoot, $wBRoot)) {
    if (-not (Test-Path -LiteralPath $stage -PathType Container)) {
        throw "Warmup A/B stage is missing: $stage"
    }
    $workshopMetadata = @(Get-ChildItem -LiteralPath $stage -Recurse -Force |
        Where-Object { $_.Name -eq '.workshop.json' })
    if ($workshopMetadata.Count -ne 0) {
        throw "Local-only stage contains Workshop metadata: $stage"
    }
}
if (-not (Test-Path -LiteralPath $saveGuardRoot -PathType Container)) {
    throw "No-Zoe autosave guard stage is missing: $saveGuardRoot"
}

function Get-RelativeHashMap {
    param([Parameter(Mandatory = $true)][string]$Root)

    $rootFull = [IO.Path]::GetFullPath($Root).TrimEnd('\')
    $map = @{}
    foreach ($file in Get-ChildItem -LiteralPath $rootFull -Recurse -File) {
        $relative = $file.FullName.Substring($rootFull.Length + 1).
            Replace('\', '/')
        $map[$relative] =
            (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash
    }
    return $map
}

function Get-DifferentRelativePaths {
    param(
        [Parameter(Mandatory = $true)][hashtable]$Left,
        [Parameter(Mandatory = $true)][hashtable]$Right
    )

    $keys = [Collections.Generic.HashSet[string]]::new(
        [StringComparer]::OrdinalIgnoreCase
    )
    foreach ($key in $Left.Keys) { [void]$keys.Add([string]$key) }
    foreach ($key in $Right.Keys) { [void]$keys.Add([string]$key) }
    $different = [Collections.Generic.List[string]]::new()
    foreach ($key in $keys) {
        if (-not $Left.ContainsKey($key) -or
            -not $Right.ContainsKey($key) -or
            $Left[$key] -ne $Right[$key]) {
            $different.Add($key)
        }
    }
    return @($different | Sort-Object)
}

function Assert-ExactPathSet {
    param(
        [Parameter(Mandatory = $true)][string]$Label,
        [Parameter(Mandatory = $true)][string[]]$Expected,
        [Parameter(Mandatory = $true)][string[]]$Actual
    )

    $delta = @(Compare-Object `
        -ReferenceObject @($Expected | Sort-Object) `
        -DifferenceObject @($Actual | Sort-Object))
    if ($delta.Count -ne 0) {
        throw "$Label mismatch; expected=$($Expected -join ',') actual=$($Actual -join ',')"
    }
}

function Get-Fingerprint {
    param([Parameter(Mandatory = $true)][hashtable]$Hashes)

    $lines = @($Hashes.Keys | Sort-Object | ForEach-Object {
        "$_=$($Hashes[$_])"
    })
    $bytes = [Text.Encoding]::UTF8.GetBytes($lines -join "`n")
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        return [Convert]::ToHexString($sha.ComputeHash($bytes))
    }
    finally {
        $sha.Dispose()
    }
}

function Get-ModActorOwnershipEvidence {
    param(
        [Parameter(Mandatory = $true)][string]$UassetPath,
        [Parameter(Mandatory = $true)][string]$Label,
        [Parameter(Mandatory = $true)][string]$ScratchRoot
    )

    $jsonPath = Join-Path $ScratchRoot ($Label + '-ModActor.json')
    $writerOutput = @(& $Dotnet run --project $UAssetWriterProject `
        --configuration Release -- export-json $UassetPath $Usmap `
        $jsonPath VER_UE5_1 2>&1)
    if ($LASTEXITCODE -ne 0) {
        throw "UAsset ownership inspection failed for $Label`: $($writerOutput -join ' ')"
    }
    $asset = Get-Content -LiteralPath $jsonPath -Raw -Encoding UTF8 |
        ConvertFrom-Json
    $exports = @($asset.Exports)
    $scs = @($exports | Where-Object {
        $_.ObjectName -eq 'SimpleConstructionScript_0'
    })
    if ($scs.Count -ne 1) {
        throw "$Label cooked ModActor has $($scs.Count) construction scripts"
    }
    $allNodes = @($scs[0].Data | Where-Object { $_.Name -eq 'AllNodes' })
    if ($allNodes.Count -ne 1) {
        throw "$Label cooked ModActor has no unique AllNodes list"
    }
    $childClassProperties = 0
    foreach ($export in $exports) {
        foreach ($property in @($export.Data)) {
            if ($property.Name -eq 'ChildActorClass') {
                $childClassProperties++
            }
        }
    }
    $warmupComponentExports = @($exports | Where-Object {
        $_.ObjectName -eq 'ZSFAssetWarmup_GEN_VARIABLE'
    }).Count
    $warmupImports = @($asset.Imports | Where-Object {
        ([string]$_.ObjectName).Contains('ZSFAssetWarmup') -or
        ([string]$_.ClassPackage).Contains('ZSFAssetWarmup')
    }).Count
    return [ordered]@{
        label = $Label
        package = [string]$asset.FolderName
        scs_node_count = @($allNodes[0].Value).Count
        warmup_component_export_count = $warmupComponentExports
        child_actor_class_property_count = $childClassProperties
        warmup_dependency_import_count = $warmupImports
        uasset_sha256 =
            (Get-FileHash -LiteralPath $UassetPath -Algorithm SHA256).Hash
    }
}

$baseHashes = Get-RelativeHashMap -Root $baseFull
$wAHashes = Get-RelativeHashMap -Root $wARoot
$wBHashes = Get-RelativeHashMap -Root $wBRoot
$baseDifferences = @(Get-DifferentRelativePaths `
    -Left $baseHashes -Right $wAHashes)
if ($baseDifferences.Count -ne 0) {
    throw "W-A is not an exact copy of A-control: $($baseDifferences -join ', ')"
}
$expectedStageDifferences = @('LogicMods/ZoeSupportFire.pak')
$actualStageDifferences = @(Get-DifferentRelativePaths `
    -Left $wAHashes -Right $wBHashes)
Assert-ExactPathSet -Label 'stage difference allowlist' `
    -Expected $expectedStageDifferences -Actual $actualStageDifferences

$wAMain = Join-Path $wARoot 'Scripts\main.lua'
$wBMain = Join-Path $wBRoot 'Scripts\main.lua'
$mainText = Get-Content -LiteralPath $wAMain -Raw -Encoding UTF8
if ($mainText -notmatch '(?m)^\s*asset_warmup_enabled\s*=\s*true,\s*$' -or
    $mainText -match '(?m)^\s*asset_warmup_enabled\s*=\s*false,\s*$' -or
    $mainText -notmatch '(?m)^\s*party_watchdog_profile\s*=\s*["'']CONTROL["''],\s*$') {
    throw 'W-A must keep asset warmup enabled and the CONTROL watchdog profile'
}
if ((Get-FileHash -LiteralPath $wAMain -Algorithm SHA256).Hash -ne
    (Get-FileHash -LiteralPath $wBMain -Algorithm SHA256).Hash) {
    throw 'W-A and W-B main.lua files differ'
}

$info = Get-Content -LiteralPath (Join-Path $wARoot 'Info.json') `
    -Raw -Encoding UTF8 | ConvertFrom-Json
if ($info.PackageName -ne 'ZoeSupportFire' -or $info.Version -ne '0.5.2') {
    throw 'Warmup A/B must remain package ZoeSupportFire version 0.5.2'
}

$scratchParent = [IO.Path]::GetFullPath((Join-Path $repoRoot '.zsf-test'))
New-Item -ItemType Directory -Path $scratchParent -Force | Out-Null
$scratchRoot = Join-Path $scratchParent (
    'warmup-ownership-verify-' + [Guid]::NewGuid().ToString('N')
)
New-Item -ItemType Directory -Path $scratchRoot | Out-Null
$wAPakExtract = Join-Path $scratchRoot 'pak-w-a'
$wBPakExtract = Join-Path $scratchRoot 'pak-w-b'
New-Item -ItemType Directory -Path $wAPakExtract, $wBPakExtract | Out-Null

try {
    $wAPak = Join-Path $wARoot 'LogicMods\ZoeSupportFire.pak'
    $wBPak = Join-Path $wBRoot 'LogicMods\ZoeSupportFire.pak'
    foreach ($extract in @(
        [pscustomobject]@{ Pak = $wAPak; Root = $wAPakExtract },
        [pscustomobject]@{ Pak = $wBPak; Root = $wBPakExtract }
    )) {
        $pakOutput = @(& $UnrealPak $extract.Pak -Extract $extract.Root 2>&1)
        if ($LASTEXITCODE -ne 0) {
            throw "PAK extraction failed: $($pakOutput -join ' ')"
        }
    }

    $wAPakHashes = Get-RelativeHashMap -Root $wAPakExtract
    $wBPakHashes = Get-RelativeHashMap -Root $wBPakExtract
    $expectedPakDifferences = @(
        'Mods/ZoeSupportFire/ModActor.uasset',
        'Mods/ZoeSupportFire/ModActor.uexp'
    )
    $actualPakDifferences = @(Get-DifferentRelativePaths `
        -Left $wAPakHashes -Right $wBPakHashes)
    Assert-ExactPathSet -Label 'PAK entry difference allowlist' `
        -Expected $expectedPakDifferences -Actual $actualPakDifferences

    $wAModActor = Join-Path $wAPakExtract `
        'Mods\ZoeSupportFire\ModActor.uasset'
    $wBModActor = Join-Path $wBPakExtract `
        'Mods\ZoeSupportFire\ModActor.uasset'
    $wAEvidence = Get-ModActorOwnershipEvidence -UassetPath $wAModActor `
        -Label 'w-a' -ScratchRoot $scratchRoot
    $wBEvidence = Get-ModActorOwnershipEvidence -UassetPath $wBModActor `
        -Label 'w-b' -ScratchRoot $scratchRoot
    if ($wAEvidence.package -ne '/Game/Mods/ZoeSupportFire/ModActor' -or
        $wAEvidence.scs_node_count -ne 2 -or
        $wAEvidence.warmup_component_export_count -ne 1 -or
        $wAEvidence.child_actor_class_property_count -ne 1 -or
        $wAEvidence.warmup_dependency_import_count -lt 1) {
        throw "W-A does not preserve the current ModActor ChildActor ownership"
    }
    if ($wBEvidence.package -ne '/Game/Mods/ZoeSupportFire/ModActor' -or
        $wBEvidence.scs_node_count -ne 1 -or
        $wBEvidence.warmup_component_export_count -ne 0 -or
        $wBEvidence.child_actor_class_property_count -ne 0 -or
        $wBEvidence.warmup_dependency_import_count -ne 0) {
        throw 'W-B did not remove only the ModActor warmup ChildActor ownership'
    }

    $warmupRelativeUasset =
        'Mods/ZoeSupportFire/System/BP_ZSFAssetWarmup.uasset'
    $warmupRelativeUexp =
        'Mods/ZoeSupportFire/System/BP_ZSFAssetWarmup.uexp'
    foreach ($relative in @($warmupRelativeUasset, $warmupRelativeUexp)) {
        if ($wAPakHashes[$relative] -ne $wBPakHashes[$relative]) {
            throw "Warmup implementation changed between W-A and W-B: $relative"
        }
    }
    $warmupFiles = @(
        (Join-Path $wAPakExtract $warmupRelativeUasset.Replace('/', '\'))
        (Join-Path $wAPakExtract $warmupRelativeUexp.Replace('/', '\'))
    )
    $warmupAscii = -join @($warmupFiles | ForEach-Object {
        [Text.Encoding]::ASCII.GetString([IO.File]::ReadAllBytes($_))
    })
    $coreRefs = @([regex]::Matches($warmupAscii, 'asset_ref_(\d{2})') |
        ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
    $voiceIds = @([regex]::Matches($warmupAscii, 'SW_Zoe_([A-Za-z0-9_]+)') |
        ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
    $loadCallbacks = @([regex]::Matches(
        $warmupAscii,
        'OnLoaded_[0-9A-F]{32}'
    ) | ForEach-Object { $_.Value } | Sort-Object -Unique)
    if ($coreRefs.Count -ne 10 -or $voiceIds.Count -ne 45 -or
        $loadCallbacks.Count -ne 55 -or
        $warmupAscii -notmatch 'LoadAsset') {
        throw ('Warmup catalog/load-mode mismatch: core={0} voice={1} callbacks={2}' -f
            $coreRefs.Count, $voiceIds.Count, $loadCallbacks.Count)
    }

    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zipEvidence = [Collections.Generic.List[object]]::new()
    foreach ($profile in @(
        [pscustomobject]@{ Id = $wAName; Stage = $wARoot },
        [pscustomobject]@{ Id = $wBName; Stage = $wBRoot }
    )) {
        $zipPath = Join-Path $outputFull ($profile.Id + '.zip')
        $zipHashPath = $zipPath + '.sha256'
        foreach ($required in @($zipPath, $zipHashPath)) {
            if (-not (Test-Path -LiteralPath $required -PathType Leaf)) {
                throw "Package artifact is missing: $required"
            }
        }
        $actualZipHash =
            (Get-FileHash -LiteralPath $zipPath -Algorithm SHA256).Hash
        $recordedZipHash = (Get-Content -LiteralPath $zipHashPath `
            -Raw -Encoding ASCII).Trim()
        if ($actualZipHash -ne $recordedZipHash) {
            throw "ZIP hash sidecar mismatch: $zipPath"
        }
        $zipExtract = Join-Path $scratchRoot ('zip-' + $profile.Id)
        [IO.Compression.ZipFile]::ExtractToDirectory($zipPath, $zipExtract)
        $stageZipDifferences = @(Get-DifferentRelativePaths `
            -Left (Get-RelativeHashMap -Root $profile.Stage) `
            -Right (Get-RelativeHashMap -Root $zipExtract))
        if ($stageZipDifferences.Count -ne 0) {
            throw "ZIP does not exactly mirror stage $($profile.Id)"
        }
        $zipEvidence.Add([ordered]@{
            profile = $profile.Id
            sha256 = $actualZipHash
            file_count = (Get-RelativeHashMap -Root $profile.Stage).Count
        })
    }

    $deployablePatterns = @(
        'Info.json',
        'enabled.txt',
        'dlls/',
        'Scripts/',
        'LogicMods/',
        'Paks/',
        'PalSchema/'
    )
    $deployablePaths = @($wAHashes.Keys | Where-Object {
        $relative = $_
        $deployablePatterns | Where-Object {
            if ($_.EndsWith('/')) {
                $relative.StartsWith($_, [StringComparison]::OrdinalIgnoreCase)
            }
            else {
                $relative.Equals($_, [StringComparison]::OrdinalIgnoreCase)
            }
        }
    } | Sort-Object -Unique)
    $activeEvidence = [Collections.Generic.List[object]]::new()
    $activeRoots = @(
        (Join-Path $GameRoot 'Pal\Binaries\Win64\Mods\ZoeSupportFire')
        (Join-Path $GameRoot 'Mods\NativeMods\UE4SS\Mods\ZoeSupportFire')
    )
    foreach ($activeRoot in $activeRoots) {
        if (-not (Test-Path -LiteralPath $activeRoot -PathType Container)) {
            throw "Active A-control install is missing: $activeRoot"
        }
        $activeHashes = Get-RelativeHashMap -Root $activeRoot
        $mismatches = [Collections.Generic.List[string]]::new()
        foreach ($relative in $deployablePaths) {
            if (-not $activeHashes.ContainsKey($relative) -or
                $activeHashes[$relative] -ne $wAHashes[$relative]) {
                $mismatches.Add($relative)
            }
        }
        if ($mismatches.Count -ne 0) {
            throw "Active install no longer matches W-A: $($mismatches -join ', ')"
        }
        $activeEvidence.Add([ordered]@{
            root = $activeRoot
            checked_deployable_files = $deployablePaths.Count
            mismatches = @()
            full_tree_fingerprint_sha256 = Get-Fingerprint -Hashes $activeHashes
        })
    }

    $saveManifestPath = Join-Path $outputFull 'SAVE_BASELINE.json'
    $saveManifest = Get-Content -LiteralPath $saveManifestPath `
        -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($saveManifest.world_name -ne 'ZSF 상시 스캔 렉 테스트' -or
        $saveManifest.world_id -ne '23F28B874FC25B71A0340A811A8B9D91' -or
        $saveManifest.save_files_directly_edited -ne $false -or
        $saveManifest.autosave_guard_required -ne $true -or
        $saveManifest.autosave_guard_scope -ne 'exact_world_id_only') {
        throw 'Warmup A/B does not reference the approved unmodified no-Zoe save'
    }
    $guardLiveEvidencePath = Join-Path $outputFull `
        'AUTOSAVE_GUARD_LIVE_EVIDENCE.json'
    if (-not (Test-Path -LiteralPath $guardLiveEvidencePath -PathType Leaf)) {
        throw 'Autosave guard live evidence is missing'
    }
    $guardLiveEvidence = Get-Content -LiteralPath $guardLiveEvidencePath `
        -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($guardLiveEvidence.world_id -ne $saveManifest.world_id -or
        $guardLiveEvidence.save_files_directly_edited -ne $false -or
        $guardLiveEvidence.save_slot_copied -ne $false -or
        $guardLiveEvidence.save_hashes_unchanged -ne $true -or
        @($guardLiveEvidence.changed_files).Count -ne 0 -or
        $guardLiveEvidence.runtime_log_evidence.marker -ne
            ('AUTOSAVE_DISABLED save=' + $saveManifest.world_id)) {
        throw 'Autosave guard live evidence is inconsistent'
    }
    foreach ($property in @(
        'Level.sav',
        'LevelMeta.sav',
        'LocalData.sav',
        'WorldOption.sav'
    )) {
        if ($guardLiveEvidence.before_sha256.$property -ne
            $guardLiveEvidence.after_sha256.$property -or
            $guardLiveEvidence.after_sha256.$property -ne
            $saveManifest.baseline_sha256.$property) {
            throw "Autosave guard live hash mismatch: $property"
        }
    }

    $guardExpectedPaths = @(
        'Info.json',
        'README_KO.md',
        'Scripts/main.lua',
        'Scripts/no_zoe_autosave_guard.lua'
    )
    $guardHashes = Get-RelativeHashMap -Root $saveGuardRoot
    Assert-ExactPathSet -Label 'autosave guard package files' `
        -Expected $guardExpectedPaths -Actual @($guardHashes.Keys)
    $guardSourceRoot = Join-Path $repoRoot 'TestModes\NoZoeAutosaveGuard'
    foreach ($relative in $guardExpectedPaths) {
        $sourcePath = Join-Path $guardSourceRoot $relative.Replace('/', '\')
        if ((Get-FileHash -LiteralPath $sourcePath -Algorithm SHA256).Hash -ne
            $guardHashes[$relative]) {
            throw "Autosave guard build differs from source: $relative"
        }
    }
    $guardInfo = Get-Content -LiteralPath `
        (Join-Path $saveGuardRoot 'Info.json') -Raw -Encoding UTF8 |
        ConvertFrom-Json
    if ($guardInfo.PackageName -ne $saveGuardName -or
        $guardInfo.Dependencies -notcontains 'UE4SSExperimentalPW') {
        throw 'Autosave guard package metadata is invalid'
    }
    $guardMainPath = Join-Path $saveGuardRoot 'Scripts\main.lua'
    $guardModulePath = Join-Path $saveGuardRoot `
        'Scripts\no_zoe_autosave_guard.lua'
    $guardText = (Get-Content -LiteralPath $guardMainPath -Raw -Encoding UTF8) +
        (Get-Content -LiteralPath $guardModulePath -Raw -Encoding UTF8)
    foreach ($requiredMarker in @(
        '23F28B874FC25B71A0340A811A8B9D91',
        'GetWorldSaveDirectoryName',
        'bIsForceDisableAutoSave',
        'RegisterLoadMapPreHook',
        'RegisterLoadMapPostHook'
    )) {
        if (-not $guardText.Contains($requiredMarker)) {
            throw "Autosave guard marker is missing: $requiredMarker"
        }
    }
    foreach ($forbiddenMarker in @(
        'Level.sav',
        'SaveGames',
        'io.open',
        'os.remove',
        'Copy-Item',
        'Set-Acl'
    )) {
        if ($guardText.Contains($forbiddenMarker)) {
            throw "Autosave guard contains forbidden save mutation: $forbiddenMarker"
        }
    }
    foreach ($guardLua in @($guardMainPath, $guardModulePath)) {
        & $LuaCompiler -p $guardLua
        if ($LASTEXITCODE -ne 0) {
            throw "Autosave guard Lua syntax validation failed: $guardLua"
        }
    }
    Push-Location (Join-Path $guardSourceRoot 'tests')
    try {
        $guardTestOutput = @(& $LuaInterpreter `
            '.\no_zoe_autosave_guard_test.lua' 2>&1)
        if ($LASTEXITCODE -ne 0 -or
            ($guardTestOutput -join "`n") -notmatch 'PASS') {
            throw "Autosave guard behavior test failed: $($guardTestOutput -join ' ')"
        }
    }
    finally {
        Pop-Location
    }
    $guardZipPath = Join-Path $outputFull ($saveGuardName + '.zip')
    $guardZipHashPath = $guardZipPath + '.sha256'
    foreach ($required in @($guardZipPath, $guardZipHashPath)) {
        if (-not (Test-Path -LiteralPath $required -PathType Leaf)) {
            throw "Autosave guard archive is missing: $required"
        }
    }
    $guardZipHash = (Get-FileHash -LiteralPath $guardZipPath `
        -Algorithm SHA256).Hash
    if ($guardZipHash -ne (Get-Content -LiteralPath $guardZipHashPath `
        -Raw -Encoding ASCII).Trim()) {
        throw 'Autosave guard ZIP hash sidecar mismatch'
    }
    $guardZipExtract = Join-Path $scratchRoot 'zip-autosave-guard'
    [IO.Compression.ZipFile]::ExtractToDirectory(
        $guardZipPath,
        $guardZipExtract
    )
    $guardZipDifferences = @(Get-DifferentRelativePaths `
        -Left $guardHashes `
        -Right (Get-RelativeHashMap -Root $guardZipExtract))
    if ($guardZipDifferences.Count -ne 0) {
        throw "Autosave guard ZIP does not mirror its stage: $($guardZipDifferences -join ', ')"
    }

    $comparison = [ordered]@{
        thread_id = '01a00966-37eb-74b3-9fc0-a3e3c4a29bda'
        test_id = 'WarmupOwnershipAB'
        validated_at = (Get-Date).ToString('o')
        local_only = $true
        base_stage = $baseFull
        w_a_exact_base_copy = $true
        expected_different_stage_files = $expectedStageDifferences
        actual_different_stage_files = $actualStageDifferences
        expected_different_pak_entries = $expectedPakDifferences
        actual_different_pak_entries = $actualPakDifferences
        controlled_runtime = [ordered]@{
            main_lua_sha256 =
                (Get-FileHash -LiteralPath $wAMain -Algorithm SHA256).Hash
            native_dll_sha256 = (Get-FileHash `
                -LiteralPath (Join-Path $wARoot 'dlls\main.dll') `
                -Algorithm SHA256).Hash
            party_watchdog_profile = 'CONTROL'
            asset_warmup_enabled = $true
        }
        warmup_catalog = [ordered]@{
            implementation_files_identical = $true
            core_asset_references = $coreRefs.Count
            voice_asset_references = $voiceIds.Count
            total_load_callbacks = $loadCallbacks.Count
            load_mode_marker = 'LoadAsset'
            deferred_voice_loading_tested_here = $false
        }
        ownership = [ordered]@{
            w_a = $wAEvidence
            w_b = $wBEvidence
            expected_live_actor_count = [ordered]@{
                w_a = 2
                w_b = 1
            }
        }
        packages = @($zipEvidence)
        save = [ordered]@{
            world_name = $saveManifest.world_name
            world_id = $saveManifest.world_id
            reused_without_edit_or_copy = $true
            autosave_guard = [ordered]@{
                package = $saveGuardName
                exact_world_id_only = $true
                runtime_flag = 'PalSaveGameManager.bIsForceDisableAutoSave'
                save_file_or_acl_mutation = $false
                behavior_test_passed = $true
                live_force_close_hashes_unchanged = $true
                zip_sha256 = $guardZipHash
            }
        }
    }
    [IO.File]::WriteAllText(
        (Join-Path $outputFull 'AB_COMPARISON.json'),
        ($comparison | ConvertTo-Json -Depth 10),
        [Text.UTF8Encoding]::new($false)
    )
    $activeAudit = [ordered]@{
        validated_at = (Get-Date).ToString('o')
        expected_profile = 'A-control'
        source_stage = $baseFull
        installs = @($activeEvidence)
        writes_to_active_install = 0
        deployment_performed = $false
    }
    [IO.File]::WriteAllText(
        (Join-Path $outputFull 'ACTIVE_INSTALL_AUDIT.json'),
        ($activeAudit | ConvertTo-Json -Depth 8),
        [Text.UTF8Encoding]::new($false)
    )

    Write-Output "WARMUP_OWNERSHIP_AB_VERIFY PASS output=$outputFull"
    Write-Output "WARMUP_OWNERSHIP_AB_VERIFY stage_differences=$($actualStageDifferences -join ',')"
    Write-Output "WARMUP_OWNERSHIP_AB_VERIFY pak_differences=$($actualPakDifferences -join ',')"
    Write-Output 'WARMUP_OWNERSHIP_AB_VERIFY expected_actor_counts=2,1'
    Write-Output (
        "WARMUP_OWNERSHIP_AB_VERIFY autosave_guard=PASS " +
        "scope=23F28B874FC25B71A0340A811A8B9D91"
    )
}
finally {
    $scratchFull = [IO.Path]::GetFullPath($scratchRoot)
    $scratchPrefix = $scratchParent.TrimEnd('\') + '\'
    if (-not $scratchFull.StartsWith(
            $scratchPrefix,
            [StringComparison]::OrdinalIgnoreCase
        )) {
        throw "Refusing unsafe validator cleanup: $scratchFull"
    }
    if (Test-Path -LiteralPath $scratchFull) {
        $scratchItem = Get-Item -LiteralPath $scratchFull -Force
        if (($scratchItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw "Refusing to remove validator reparse point: $scratchFull"
        }
        Remove-Item -LiteralPath $scratchFull -Recurse -Force
    }
}
