[CmdletBinding()]
param(
    [string]$OutputRoot,
    [string]$BaseStageRoot,
    [string]$ActiveControlStageRoot,
    [string]$UnrealPak =
        'E:\Epic Games\UE_5.1\Engine\Binaries\Win64\UnrealPak.exe',
    [string]$UAssetWriter,
    [string]$Usmap =
        'E:\SteamLibrary\steamapps\common\Palworld\Mods\Tools\UAssetAPI-source\UAssetAPI.Tests\TestAssets\TestManyAssets\Palworld\Palworld.usmap',
    [string]$GameRoot = 'E:\SteamLibrary\steamapps\common\Palworld',
    [string]$SaveRoot =
        'C:\Users\wjdck\AppData\Local\Pal\Saved\SaveGames\76561198117066637\23F28B874FC25B71A0340A811A8B9D91'
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$repoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
if ([string]::IsNullOrWhiteSpace($OutputRoot)) {
    $OutputRoot = Join-Path $repoRoot 'Build\VoiceWarmupAB-01a00966'
}
if ([string]::IsNullOrWhiteSpace($BaseStageRoot)) {
    $BaseStageRoot = Join-Path $repoRoot `
        'Build\WarmupOwnershipAB-01a00966\W-B-lua-single-owner'
}
if ([string]::IsNullOrWhiteSpace($ActiveControlStageRoot)) {
    $ActiveControlStageRoot = Join-Path $repoRoot `
        'Build\ScanPerformanceAB-01a00966\A-control'
}
if ([string]::IsNullOrWhiteSpace($UAssetWriter)) {
    $UAssetWriter = Join-Path $repoRoot `
        'Tools\UAssetWriter\bin\Release\net8.0\UAssetWriter.exe'
}

$outputFull = [IO.Path]::GetFullPath($OutputRoot)
$baseFull = [IO.Path]::GetFullPath($BaseStageRoot)
$activeControlFull = [IO.Path]::GetFullPath($ActiveControlStageRoot)
$buildPrefix = [IO.Path]::GetFullPath(
    (Join-Path $repoRoot 'Build')
).TrimEnd('\') + '\'
if (-not $outputFull.StartsWith(
        $buildPrefix,
        [StringComparison]::OrdinalIgnoreCase
    )) {
    throw "VoiceWarmupAB output must stay under Build: $outputFull"
}
foreach ($required in @($UnrealPak, $UAssetWriter, $Usmap)) {
    if (-not (Test-Path -LiteralPath $required -PathType Leaf)) {
        throw "Required validator input is missing: $required"
    }
}
foreach ($required in @(
    $outputFull,
    $baseFull,
    $activeControlFull,
    $SaveRoot
)) {
    if (-not (Test-Path -LiteralPath $required -PathType Container)) {
        throw "Required validator directory is missing: $required"
    }
}

$vAName = 'V-A-current-55'
$vBName = 'V-B-priority-2-per-100ms'
$vARoot = Join-Path $outputFull $vAName
$vBRoot = Join-Path $outputFull $vBName
foreach ($stage in @($vARoot, $vBRoot)) {
    if (-not (Test-Path -LiteralPath $stage -PathType Container)) {
        throw "VoiceWarmupAB stage is missing: $stage"
    }
    $workshopMetadata = @(Get-ChildItem -LiteralPath $stage -Recurse -Force |
        Where-Object { $_.Name -eq '.workshop.json' })
    if ($workshopMetadata.Count -ne 0) {
        throw "Local-only stage contains Workshop metadata: $stage"
    }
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

function Get-HashFingerprint {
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

function Get-CookedEvidence {
    param(
        [Parameter(Mandatory = $true)][string]$UassetPath,
        [Parameter(Mandatory = $true)][string]$Label,
        [Parameter(Mandatory = $true)][string]$ScratchRoot
    )

    $uexpPath = [IO.Path]::ChangeExtension($UassetPath, '.uexp')
    foreach ($required in @($UassetPath, $uexpPath)) {
        if (-not (Test-Path -LiteralPath $required -PathType Leaf)) {
            throw "$Label cooked file is missing: $required"
        }
    }
    $jsonPath = Join-Path $ScratchRoot ($Label + '.json')
    $parseOutput = @(& $UAssetWriter export-json $UassetPath $Usmap `
        $jsonPath VER_UE5_1 2>&1)
    if ($LASTEXITCODE -ne 0) {
        throw "$Label cooked parse failed: $($parseOutput -join ' ')"
    }
    $asset = Get-Content -LiteralPath $jsonPath -Raw -Encoding UTF8 |
        ConvertFrom-Json
    $calls = @(& $UAssetWriter dump-calls $UassetPath $Usmap VER_UE5_1 2>&1)
    if ($LASTEXITCODE -ne 0) {
        throw "$Label bytecode call dump failed: $($calls -join ' ')"
    }
    $ascii = [Text.Encoding]::ASCII.GetString(
        [IO.File]::ReadAllBytes($UassetPath)
    ) + [Text.Encoding]::ASCII.GetString(
        [IO.File]::ReadAllBytes($uexpPath)
    )
    $callbacks = @([regex]::Matches(
        $ascii,
        'OnLoaded_[0-9A-F]{32}'
    ) | ForEach-Object { $_.Value } | Sort-Object -Unique)
    $coreRefs = @([regex]::Matches($ascii, 'asset_ref_(\d{2})') |
        ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
    $voiceIds = @([regex]::Matches($ascii, 'SW_Zoe_([A-Za-z0-9_]+)') |
        ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
    return [ordered]@{
        label = $Label
        folder_name = [string]$asset.FolderName
        package_flags = [string]$asset.PackageFlags
        exports = @($asset.Exports).Count
        imports = @($asset.Imports).Count
        load_asset_calls = @($calls | Where-Object {
            $_ -match '\|LoadAsset$'
        }).Count
        delay_calls = @($calls | Where-Object {
            $_ -match '\|Delay$'
        }).Count
        add_integer_calls = @($calls | Where-Object {
            $_ -match '\|Add_IntInt$'
        }).Count
        equal_integer_calls = @($calls | Where-Object {
            $_ -match '\|EqualEqual_IntInt$'
        }).Count
        is_valid_calls = @($calls | Where-Object {
            $_ -match '\|IsValid$'
        }).Count
        load_callbacks = $callbacks.Count
        core_reference_names = $coreRefs
        voice_ids = $voiceIds
        has_record_core = $ascii.Contains('RecordCoreCompletion')
        has_record_voice = $ascii.Contains('RecordVoiceCompletion')
        has_counters = (
            $ascii.Contains('core_requested_count') -and
            $ascii.Contains('core_completed_count') -and
            $ascii.Contains('voice_requested_count') -and
            $ascii.Contains('voice_completed_count') -and
            $ascii.Contains('voice_batch_count')
        )
        receive_tick_present = $ascii.Contains('ReceiveTick')
        uasset_sha256 =
            (Get-FileHash -LiteralPath $UassetPath -Algorithm SHA256).Hash
        uexp_sha256 =
            (Get-FileHash -LiteralPath $uexpPath -Algorithm SHA256).Hash
    }
}

function Get-SaveHashes {
    param([Parameter(Mandatory = $true)][string]$Root)

    $result = [ordered]@{}
    foreach ($name in @(
        'Level.sav',
        'LevelMeta.sav',
        'LocalData.sav',
        'WorldOption.sav'
    )) {
        $path = Join-Path $Root $name
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
            throw "Required no-Zoe save file is missing: $path"
        }
        $result[$name] =
            (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash
    }
    return $result
}

$baseHashes = Get-RelativeHashMap -Root $baseFull
$vAHashes = Get-RelativeHashMap -Root $vARoot
$vBHashes = Get-RelativeHashMap -Root $vBRoot
$baseDelta = @(Get-DifferentRelativePaths -Left $baseHashes -Right $vAHashes)
if ($baseDelta.Count -ne 0) {
    throw "V-A is not an exact W-B copy: $($baseDelta -join ', ')"
}
$expectedStageDifferences = @('LogicMods/ZoeSupportFire.pak')
$actualStageDifferences = @(Get-DifferentRelativePaths `
    -Left $vAHashes -Right $vBHashes)
Assert-ExactPathSet -Label 'stage difference allowlist' `
    -Expected $expectedStageDifferences -Actual $actualStageDifferences

$vAMain = Join-Path $vARoot 'Scripts\main.lua'
$vBMain = Join-Path $vBRoot 'Scripts\main.lua'
$mainText = Get-Content -LiteralPath $vAMain -Raw -Encoding UTF8
if ($mainText -notmatch '(?m)^\s*asset_warmup_enabled\s*=\s*true,\s*$' -or
    $mainText -match '(?m)^\s*asset_warmup_enabled\s*=\s*false,\s*$' -or
    $mainText -notmatch '(?m)^\s*party_watchdog_profile\s*=\s*["'']CONTROL["''],\s*$') {
    throw 'Both profiles must keep warmup enabled and watchdog CONTROL'
}
if ((Get-FileHash -LiteralPath $vAMain -Algorithm SHA256).Hash -ne
    (Get-FileHash -LiteralPath $vBMain -Algorithm SHA256).Hash) {
    throw 'V-A and V-B main.lua files differ'
}
$info = Get-Content -LiteralPath (Join-Path $vARoot 'Info.json') `
    -Raw -Encoding UTF8 | ConvertFrom-Json
if ($info.PackageName -ne 'ZoeSupportFire' -or $info.Version -ne '0.5.2') {
    throw 'VoiceWarmupAB must remain ZoeSupportFire 0.5.2'
}

$provenancePath = Join-Path $repoRoot `
    'NativeAssets\VoiceWarmupAB\PROVENANCE.json'
$introspectionPath = Join-Path $repoRoot `
    'NativeAssets\VoiceWarmupAB\INTROSPECTION.json'
$ownershipPath = Join-Path $repoRoot `
    'NativeAssets\WarmupOwnershipAB\PROVENANCE.json'
foreach ($required in @($provenancePath, $introspectionPath, $ownershipPath)) {
    if (-not (Test-Path -LiteralPath $required -PathType Leaf)) {
        throw "Required provenance is missing: $required"
    }
}
$provenance = Get-Content -LiteralPath $provenancePath `
    -Raw -Encoding UTF8 | ConvertFrom-Json
$introspection = Get-Content -LiteralPath $introspectionPath `
    -Raw -Encoding UTF8 | ConvertFrom-Json
$ownership = Get-Content -LiteralPath $ownershipPath `
    -Raw -Encoding UTF8 | ConvertFrom-Json

$expectedVoiceOrder = @(
    'summon_01', 'summon_02', 'summon_03', 'summon_04',
    'helicopter_boarding_01', 'helicopter_boarding_02',
    'helicopter_boarding_03', 'helicopter_boarding_04',
    'combat_start_01', 'combat_start_02', 'combat_start_03',
    'missile_salvo_01', 'missile_salvo_02', 'missile_salvo_03',
    'missile_salvo_04', 'dodge_counter_01', 'dodge_counter_02',
    'dodge_counter_03', 'dodge_counter_04', 'hurt_01', 'hurt_02',
    'low_hp_01', 'low_hp_02', 'combat_end_01', 'combat_end_02',
    'combat_taunt_01', 'combat_taunt_02', 'region_rayne_tower_03',
    'region_1st_01', 'region_pallover_01', 'region_oil_01',
    'fishing_start_01', 'fishing_start_02', 'fishing_start_03',
    'fishing_start_04', 'capture_success_01', 'capture_success_02',
    'capture_success_03', 'capture_fail_01', 'capture_fail_02',
    'capture_fail_03', 'idle_01', 'idle_02', 'idle_03', 'idle_04'
)
$expectedBatchSizes = @((1..22 | ForEach-Object { 2 }) + 1)
$expectedRequestCounts = @(2, 4, 6, 8, 10, 12, 14, 16, 18, 20, 22,
    24, 26, 28, 30, 32, 34, 36, 38, 40, 42, 44, 45)
Assert-ExactPathSet -Label 'introspection voice priority order' `
    -Expected $expectedVoiceOrder `
    -Actual @($introspection.staggered.voice_request_ids)
if ((@($introspection.staggered.voice_request_ids) -join '|') -ne
    ($expectedVoiceOrder -join '|')) {
    throw 'Voice priority members are correct but their request order differs'
}
if ((@($introspection.staggered.batch_sizes) -join ',') -ne
    ($expectedBatchSizes -join ',') -or
    (@($introspection.staggered.voice_requested_count_values) -join ',') -ne
    ($expectedRequestCounts -join ',') -or
    $introspection.staggered.delay_nodes -ne 23 -or
    @($introspection.staggered.delay_seconds_unique).Count -ne 1 -or
    [double]$introspection.staggered.delay_seconds_unique[0] -ne 0.1 -or
    $introspection.catalog.asset_paths_identical -ne $true -or
    $introspection.catalog.total_assets -ne 55 -or
    $introspection.staggered.tick_nodes -ne 0) {
    throw 'Source introspection does not prove 2-per-100ms with 55 unchanged assets'
}

$scratchParent = [IO.Path]::GetFullPath((Join-Path $repoRoot '.zsf-test'))
New-Item -ItemType Directory -Path $scratchParent -Force | Out-Null
$scratchRoot = Join-Path $scratchParent (
    'voice-warmup-verify-' + [Guid]::NewGuid().ToString('N')
)
$scratchFull = [IO.Path]::GetFullPath($scratchRoot)
$scratchPrefix = $scratchParent.TrimEnd('\') + '\'
if (-not $scratchFull.StartsWith(
        $scratchPrefix,
        [StringComparison]::OrdinalIgnoreCase
    )) {
    throw "Unsafe VoiceWarmupAB scratch path: $scratchFull"
}
New-Item -ItemType Directory -Path $scratchFull | Out-Null

try {
    $vAPakRoot = Join-Path $scratchFull 'pak-v-a'
    $vBPakRoot = Join-Path $scratchFull 'pak-v-b'
    New-Item -ItemType Directory -Path $vAPakRoot, $vBPakRoot | Out-Null
    foreach ($entry in @(
        [pscustomobject]@{
            Pak = (Join-Path $vARoot 'LogicMods\ZoeSupportFire.pak')
            Root = $vAPakRoot
        },
        [pscustomobject]@{
            Pak = (Join-Path $vBRoot 'LogicMods\ZoeSupportFire.pak')
            Root = $vBPakRoot
        }
    )) {
        $extractOutput = @(& $UnrealPak $entry.Pak -Extract $entry.Root 2>&1)
        if ($LASTEXITCODE -ne 0) {
            throw "PAK extraction failed: $($extractOutput -join ' ')"
        }
    }

    $vAPakHashes = Get-RelativeHashMap -Root $vAPakRoot
    $vBPakHashes = Get-RelativeHashMap -Root $vBPakRoot
    $expectedPakDifferences = @(
        'Mods/ZoeSupportFire/System/BP_ZSFAssetWarmup.uasset',
        'Mods/ZoeSupportFire/System/BP_ZSFAssetWarmup.uexp'
    )
    $actualPakDifferences = @(Get-DifferentRelativePaths `
        -Left $vAPakHashes -Right $vBPakHashes)
    Assert-ExactPathSet -Label 'PAK entry difference allowlist' `
        -Expected $expectedPakDifferences -Actual $actualPakDifferences

    $warmupRelative =
        'Mods\ZoeSupportFire\System\BP_ZSFAssetWarmup.uasset'
    $vAWarmup = Join-Path $vAPakRoot $warmupRelative
    $vBWarmup = Join-Path $vBPakRoot $warmupRelative
    $vAEvidence = Get-CookedEvidence -UassetPath $vAWarmup `
        -Label 'v-a' -ScratchRoot $scratchFull
    $vBEvidence = Get-CookedEvidence -UassetPath $vBWarmup `
        -Label 'v-b' -ScratchRoot $scratchFull

    $targetFolder = '/Game/Mods/ZoeSupportFire/System/BP_ZSFAssetWarmup'
    if ($vAEvidence.folder_name -ne $targetFolder -or
        $vBEvidence.folder_name -ne $targetFolder -or
        $vAEvidence.load_asset_calls -ne 55 -or
        $vBEvidence.load_asset_calls -ne 55 -or
        $vAEvidence.load_callbacks -ne 55 -or
        $vBEvidence.load_callbacks -ne 55 -or
        $vAEvidence.delay_calls -ne 0 -or
        $vBEvidence.delay_calls -ne 23 -or
        $vBEvidence.add_integer_calls -ne 4 -or
        $vBEvidence.equal_integer_calls -ne 2 -or
        $vBEvidence.is_valid_calls -ne 10 -or
        $vAEvidence.receive_tick_present -or
        $vBEvidence.receive_tick_present -or
        -not $vBEvidence.has_record_core -or
        -not $vBEvidence.has_record_voice -or
        -not $vBEvidence.has_counters) {
        throw 'Cooked Blueprint load/delay/counter contract mismatch'
    }
    foreach ($evidence in @($vAEvidence, $vBEvidence)) {
        if ($evidence.core_reference_names.Count -ne 10 -or
            $evidence.voice_ids.Count -ne 45) {
            throw "$($evidence.label) cooked catalog is not core 10 + voice 45"
        }
    }
    Assert-ExactPathSet -Label 'cooked core reference set' `
        -Expected @($vAEvidence.core_reference_names) `
        -Actual @($vBEvidence.core_reference_names)
    Assert-ExactPathSet -Label 'cooked voice id set' `
        -Expected @($vAEvidence.voice_ids) -Actual @($vBEvidence.voice_ids)

    if ($vAEvidence.uasset_sha256 -ne
        $provenance.variants.'V-A-current-55'.cooked_sha256.uasset -or
        $vAEvidence.uexp_sha256 -ne
        $provenance.variants.'V-A-current-55'.cooked_sha256.uexp -or
        $vBEvidence.uasset_sha256 -ne
        $provenance.variants.'V-B-priority-2-per-100ms'.cooked_sha256.uasset -or
        $vBEvidence.uexp_sha256 -ne
        $provenance.variants.'V-B-priority-2-per-100ms'.cooked_sha256.uexp) {
        throw 'Cooked warmup files do not match pinned provenance hashes'
    }

    foreach ($variant in @(
        [pscustomobject]@{
            Id = 'V-A-current-55'
            Root = Join-Path $repoRoot `
                'NativeAssets\VoiceWarmupAB\Current\Pal\Content\Mods\ZoeSupportFire\System'
            Evidence = $vAEvidence
        },
        [pscustomobject]@{
            Id = 'V-B-priority-2-per-100ms'
            Root = Join-Path $repoRoot `
                'NativeAssets\VoiceWarmupAB\Staggered\Pal\Content\Mods\ZoeSupportFire\System'
            Evidence = $vBEvidence
        }
    )) {
        foreach ($extension in @('uasset', 'uexp')) {
            $nativePath = Join-Path $variant.Root `
                ('BP_ZSFAssetWarmup.' + $extension)
            $nativeHash = (Get-FileHash -LiteralPath $nativePath `
                -Algorithm SHA256).Hash
            $evidenceHash = if ($extension -eq 'uasset') {
                $variant.Evidence.uasset_sha256
            }
            else {
                $variant.Evidence.uexp_sha256
            }
            if ($nativeHash -ne $evidenceHash) {
                throw "$($variant.Id) PAK entry differs from native source pair"
            }
        }
    }

    $modActorRelative = 'Mods\ZoeSupportFire\ModActor.uasset'
    $vAModActor = Join-Path $vAPakRoot $modActorRelative
    $vBModActor = Join-Path $vBPakRoot $modActorRelative
    $vAModActorUexp = [IO.Path]::ChangeExtension($vAModActor, '.uexp')
    $vBModActorUexp = [IO.Path]::ChangeExtension($vBModActor, '.uexp')
    if ((Get-FileHash -LiteralPath $vAModActor -Algorithm SHA256).Hash -ne
        $ownership.lua_owned_cooked_sha256.uasset -or
        (Get-FileHash -LiteralPath $vAModActorUexp -Algorithm SHA256).Hash -ne
        $ownership.lua_owned_cooked_sha256.uexp -or
        (Get-FileHash -LiteralPath $vBModActor -Algorithm SHA256).Hash -ne
        $ownership.lua_owned_cooked_sha256.uasset -or
        (Get-FileHash -LiteralPath $vBModActorUexp -Algorithm SHA256).Hash -ne
        $ownership.lua_owned_cooked_sha256.uexp) {
        throw 'Both VoiceWarmupAB profiles must retain W-B Lua-only ownership'
    }

    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zipEvidence = [Collections.Generic.List[object]]::new()
    foreach ($profile in @(
        [pscustomobject]@{ Id = $vAName; Stage = $vARoot },
        [pscustomobject]@{ Id = $vBName; Stage = $vBRoot }
    )) {
        $zipPath = Join-Path $outputFull ($profile.Id + '.zip')
        $sidecar = $zipPath + '.sha256'
        foreach ($required in @($zipPath, $sidecar)) {
            if (-not (Test-Path -LiteralPath $required -PathType Leaf)) {
                throw "Package artifact is missing: $required"
            }
        }
        $zipHash = (Get-FileHash -LiteralPath $zipPath `
            -Algorithm SHA256).Hash
        if ($zipHash -ne (Get-Content -LiteralPath $sidecar `
            -Raw -Encoding ASCII).Trim()) {
            throw "ZIP hash sidecar mismatch: $zipPath"
        }
        $zipRoot = Join-Path $scratchFull ('zip-' + $profile.Id)
        [IO.Compression.ZipFile]::ExtractToDirectory($zipPath, $zipRoot)
        $zipDelta = @(Get-DifferentRelativePaths `
            -Left (Get-RelativeHashMap -Root $profile.Stage) `
            -Right (Get-RelativeHashMap -Root $zipRoot))
        if ($zipDelta.Count -ne 0) {
            throw "$($profile.Id) ZIP does not mirror its stage"
        }
        $zipEvidence.Add([ordered]@{
            profile = $profile.Id
            sha256 = $zipHash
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
    $activeControlHashes = Get-RelativeHashMap -Root $activeControlFull
    $deployablePaths = @($activeControlHashes.Keys | Where-Object {
        $relative = $_
        $deployablePatterns | Where-Object {
            if ($_.EndsWith('/')) {
                $relative.StartsWith(
                    $_,
                    [StringComparison]::OrdinalIgnoreCase
                )
            }
            else {
                $relative.Equals(
                    $_,
                    [StringComparison]::OrdinalIgnoreCase
                )
            }
        }
    } | Sort-Object -Unique)
    $activeEvidence = [Collections.Generic.List[object]]::new()
    foreach ($activeRoot in @(
        (Join-Path $GameRoot 'Pal\Binaries\Win64\Mods\ZoeSupportFire'),
        (Join-Path $GameRoot 'Mods\NativeMods\UE4SS\Mods\ZoeSupportFire')
    )) {
        if (-not (Test-Path -LiteralPath $activeRoot -PathType Container)) {
            throw "Active A-control install is missing: $activeRoot"
        }
        $activeHashes = Get-RelativeHashMap -Root $activeRoot
        $mismatches = @($deployablePaths | Where-Object {
            -not $activeHashes.ContainsKey($_) -or
            $activeHashes[$_] -ne $activeControlHashes[$_]
        })
        if ($mismatches.Count -ne 0) {
            throw "Active install changed from control: $($mismatches -join ', ')"
        }
        $activeEvidence.Add([ordered]@{
            root = $activeRoot
            checked_deployable_files = $deployablePaths.Count
            mismatches = @()
            full_tree_fingerprint_sha256 =
                Get-HashFingerprint -Hashes $activeHashes
        })
    }

    $saveManifestPath = Join-Path $repoRoot `
        'TestModes\WarmupOwnershipAB\SAVE_BASELINE.json'
    $saveManifest = Get-Content -LiteralPath $saveManifestPath `
        -Raw -Encoding UTF8 | ConvertFrom-Json
    $saveHashes = Get-SaveHashes -Root $SaveRoot
    foreach ($name in $saveHashes.Keys) {
        if ($saveHashes[$name] -ne $saveManifest.baseline_sha256.$name) {
            throw "No-Zoe test save changed: $name"
        }
    }

    $comparison = [ordered]@{
        thread_id = '01a00966-37eb-74b3-9fc0-a3e3c4a29bda'
        test_id = 'VoiceWarmupAB'
        validated_at = (Get-Date).ToString('o')
        local_only = $true
        base_profile = 'W-B-lua-single-owner'
        v_a_exact_base_copy = $true
        expected_different_stage_files = $expectedStageDifferences
        actual_different_stage_files = $actualStageDifferences
        expected_different_pak_entries = $expectedPakDifferences
        actual_different_pak_entries = $actualPakDifferences
        invariant = [ordered]@{
            version = '0.5.2'
            ownership = 'Lua SpawnActor only; one warmup actor per world'
            asset_catalog = 'core 10 + voice 45 = 55'
            catalog_sets_identical = $true
            async_load_calls_each = 55
            synchronous_load_added = $false
            tick_used = $false
            lua_dll_hooks_watchdog_identical = $true
            watchdog_profile = 'CONTROL'
        }
        v_a = $vAEvidence
        v_b = $vBEvidence
        source_introspection = [ordered]@{
            asset_paths_identical = $true
            core_immediate_requests = 10
            delay_seconds = 0.1
            batches = 23
            batch_sizes = $expectedBatchSizes
            request_counts = $expectedRequestCounts
            priority_order = $expectedVoiceOrder
        }
        packages = @($zipEvidence)
        active_install = @($activeEvidence)
        active_control_stage = $activeControlFull
        save = [ordered]@{
            world_name = $saveManifest.world_name
            world_id = $saveManifest.world_id
            read_only_hashes = $saveHashes
            modified = $false
        }
    }
    [IO.File]::WriteAllText(
        (Join-Path $outputFull 'AB_COMPARISON.json'),
        ($comparison | ConvertTo-Json -Depth 12),
        [Text.UTF8Encoding]::new($false)
    )

    $hashManifest = [ordered]@{
        generated_at = (Get-Date).ToString('o')
        base_stage_fingerprint_sha256 =
            Get-HashFingerprint -Hashes $baseHashes
        v_a_stage_fingerprint_sha256 =
            Get-HashFingerprint -Hashes $vAHashes
        v_b_stage_fingerprint_sha256 =
            Get-HashFingerprint -Hashes $vBHashes
        logic_paks = [ordered]@{
            v_a = $vAHashes['LogicMods/ZoeSupportFire.pak']
            v_b = $vBHashes['LogicMods/ZoeSupportFire.pak']
        }
        cooked_warmup = [ordered]@{
            v_a_uasset = $vAEvidence.uasset_sha256
            v_a_uexp = $vAEvidence.uexp_sha256
            v_b_uasset = $vBEvidence.uasset_sha256
            v_b_uexp = $vBEvidence.uexp_sha256
        }
        controlled_files = [ordered]@{
            main_lua = $vAHashes['Scripts/main.lua']
            native_dll = $vAHashes['dlls/main.dll']
            native_pak = $vAHashes['Paks/ZoeSupportFire_Native_P.pak']
            mod_actor_uasset =
                $ownership.lua_owned_cooked_sha256.uasset
            mod_actor_uexp = $ownership.lua_owned_cooked_sha256.uexp
        }
        zip_archives = @($zipEvidence)
    }
    [IO.File]::WriteAllText(
        (Join-Path $outputFull 'HASH_MANIFEST.json'),
        ($hashManifest | ConvertTo-Json -Depth 10),
        [Text.UTF8Encoding]::new($false)
    )

    Write-Output "VOICE_WARMUP_AB_VERIFY PASS output=$outputFull"
    Write-Output (
        'VOICE_WARMUP_AB_VERIFY stage_allowlist=' +
        ($actualStageDifferences -join ',')
    )
    Write-Output (
        'VOICE_WARMUP_AB_VERIFY pak_allowlist=' +
        ($actualPakDifferences -join ',')
    )
    Write-Output 'VOICE_WARMUP_AB_VERIFY loads=55,55 delays=0,23 batches=23'
    Write-Output 'VOICE_WARMUP_AB_VERIFY active_install=unchanged save=unchanged'
}
finally {
    if (Test-Path -LiteralPath $scratchFull) {
        $resolved = [IO.Path]::GetFullPath($scratchFull)
        if (-not $resolved.StartsWith(
                $scratchPrefix,
                [StringComparison]::OrdinalIgnoreCase
            )) {
            throw "Refusing unsafe validator cleanup: $resolved"
        }
        $item = Get-Item -LiteralPath $resolved -Force
        if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw "Refusing to remove validator reparse point: $resolved"
        }
        Remove-Item -LiteralPath $resolved -Recurse -Force
    }
}
