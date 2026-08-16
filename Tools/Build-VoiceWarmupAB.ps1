[CmdletBinding()]
param(
    [string]$OutputRoot,
    [string]$BaseStageRoot,
    [string]$CurrentCookedDirectory,
    [string]$StaggeredCookedDirectory,
    [string]$UnrealPak =
        'E:\Epic Games\UE_5.1\Engine\Binaries\Win64\UnrealPak.exe',
    [string]$GameRoot = 'E:\SteamLibrary\steamapps\common\Palworld',
    [string]$SaveRoot =
        'C:\Users\wjdck\AppData\Local\Pal\Saved\SaveGames\76561198117066637\23F28B874FC25B71A0340A811A8B9D91',
    [switch]$Force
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
if ([string]::IsNullOrWhiteSpace($CurrentCookedDirectory)) {
    $CurrentCookedDirectory = Join-Path $repoRoot `
        'NativeAssets\VoiceWarmupAB\Current\Pal\Content\Mods\ZoeSupportFire\System'
}
if ([string]::IsNullOrWhiteSpace($StaggeredCookedDirectory)) {
    $StaggeredCookedDirectory = Join-Path $repoRoot `
        'NativeAssets\VoiceWarmupAB\Staggered\Pal\Content\Mods\ZoeSupportFire\System'
}

$outputFull = [IO.Path]::GetFullPath($OutputRoot)
$baseFull = [IO.Path]::GetFullPath($BaseStageRoot)
$currentFull = [IO.Path]::GetFullPath($CurrentCookedDirectory)
$staggeredFull = [IO.Path]::GetFullPath($StaggeredCookedDirectory)
$buildPrefix = [IO.Path]::GetFullPath(
    (Join-Path $repoRoot 'Build')
).TrimEnd('\') + '\'
if (-not $outputFull.StartsWith(
        $buildPrefix,
        [StringComparison]::OrdinalIgnoreCase
    )) {
    throw "VoiceWarmupAB output must stay under Build: $outputFull"
}
foreach ($required in @(
    $UnrealPak,
    (Join-Path $baseFull 'LogicMods\ZoeSupportFire.pak'),
    (Join-Path $baseFull 'Scripts\main.lua'),
    (Join-Path $currentFull 'BP_ZSFAssetWarmup.uasset'),
    (Join-Path $currentFull 'BP_ZSFAssetWarmup.uexp'),
    (Join-Path $staggeredFull 'BP_ZSFAssetWarmup.uasset'),
    (Join-Path $staggeredFull 'BP_ZSFAssetWarmup.uexp')
)) {
    if (-not (Test-Path -LiteralPath $required -PathType Leaf)) {
        throw "Required VoiceWarmupAB input is missing: $required"
    }
}
if (-not (Test-Path -LiteralPath $SaveRoot -PathType Container)) {
    throw "Required no-Zoe save is missing: $SaveRoot"
}

$provenancePath = Join-Path $repoRoot `
    'NativeAssets\VoiceWarmupAB\PROVENANCE.json'
$introspectionPath = Join-Path $repoRoot `
    'NativeAssets\VoiceWarmupAB\INTROSPECTION.json'
$readmePath = Join-Path $repoRoot `
    'TestModes\VoiceWarmupAB\README_KO.md'
foreach ($required in @($provenancePath, $introspectionPath, $readmePath)) {
    if (-not (Test-Path -LiteralPath $required -PathType Leaf)) {
        throw "Required VoiceWarmupAB metadata is missing: $required"
    }
}
$provenance = Get-Content -LiteralPath $provenancePath `
    -Raw -Encoding UTF8 | ConvertFrom-Json
foreach ($variant in @(
    [pscustomobject]@{
        Id = 'V-A-current-55'
        Root = $currentFull
        Hashes = $provenance.variants.'V-A-current-55'.cooked_sha256
    },
    [pscustomobject]@{
        Id = 'V-B-priority-2-per-100ms'
        Root = $staggeredFull
        Hashes =
            $provenance.variants.'V-B-priority-2-per-100ms'.cooked_sha256
    }
)) {
    $actualUasset = (Get-FileHash -LiteralPath `
        (Join-Path $variant.Root 'BP_ZSFAssetWarmup.uasset') `
        -Algorithm SHA256).Hash
    $actualUexp = (Get-FileHash -LiteralPath `
        (Join-Path $variant.Root 'BP_ZSFAssetWarmup.uexp') `
        -Algorithm SHA256).Hash
    if ($actualUasset -ne $variant.Hashes.uasset -or
        $actualUexp -ne $variant.Hashes.uexp) {
        throw "$($variant.Id) native pair does not match pinned provenance"
    }
}

function Get-TreeFingerprint {
    param([Parameter(Mandatory = $true)][string]$Root)

    $rootFull = [IO.Path]::GetFullPath($Root).TrimEnd('\')
    $lines = @(Get-ChildItem -LiteralPath $rootFull -Recurse -File |
        Sort-Object FullName | ForEach-Object {
            $relative = $_.FullName.Substring($rootFull.Length + 1).
                Replace('\', '/')
            $hash = (Get-FileHash -LiteralPath $_.FullName `
                -Algorithm SHA256).Hash
            "$relative=$hash"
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

$activeRoots = @(
    (Join-Path $GameRoot 'Pal\Binaries\Win64\Mods\ZoeSupportFire'),
    (Join-Path $GameRoot 'Mods\NativeMods\UE4SS\Mods\ZoeSupportFire')
)
$activeBefore = [ordered]@{}
foreach ($activeRoot in $activeRoots) {
    if (-not (Test-Path -LiteralPath $activeRoot -PathType Container)) {
        throw "Active A-control install is missing: $activeRoot"
    }
    $activeBefore[$activeRoot] = Get-TreeFingerprint -Root $activeRoot
}
$saveBefore = Get-SaveHashes -Root $SaveRoot

if (Test-Path -LiteralPath $outputFull) {
    if (-not $Force) {
        throw "VoiceWarmupAB output exists; pass -Force: $outputFull"
    }
    $outputItem = Get-Item -LiteralPath $outputFull -Force
    if (($outputItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw "Refusing to replace a reparse-point output: $outputFull"
    }
    Remove-Item -LiteralPath $outputFull -Recurse -Force
}

$scratchParent = [IO.Path]::GetFullPath((Join-Path $repoRoot '.zsf-test'))
New-Item -ItemType Directory -Path $scratchParent -Force | Out-Null
$scratchRoot = Join-Path $scratchParent (
    'voice-warmup-build-' + [Guid]::NewGuid().ToString('N')
)
$scratchFull = [IO.Path]::GetFullPath($scratchRoot)
$scratchPrefix = $scratchParent.TrimEnd('\') + '\'
if (-not $scratchFull.StartsWith(
        $scratchPrefix,
        [StringComparison]::OrdinalIgnoreCase
    )) {
    throw "Unsafe VoiceWarmupAB scratch path: $scratchFull"
}

try {
    New-Item -ItemType Directory -Path $outputFull, $scratchFull | Out-Null
    $vAName = 'V-A-current-55'
    $vBName = 'V-B-priority-2-per-100ms'
    $vARoot = Join-Path $outputFull $vAName
    $vBRoot = Join-Path $outputFull $vBName
    Copy-Item -LiteralPath $baseFull -Destination $vARoot -Recurse
    Copy-Item -LiteralPath $baseFull -Destination $vBRoot -Recurse

    foreach ($stage in @($vARoot, $vBRoot)) {
        $workshopMetadata = @(Get-ChildItem -LiteralPath $stage `
            -Recurse -Force | Where-Object { $_.Name -eq '.workshop.json' })
        if ($workshopMetadata.Count -ne 0) {
            throw "Local-only stage contains Workshop metadata: $stage"
        }
    }

    $pakStage = Join-Path $scratchFull 'pak-stage'
    New-Item -ItemType Directory -Path $pakStage | Out-Null
    $vAPak = Join-Path $vARoot 'LogicMods\ZoeSupportFire.pak'
    $extractOutput = @(& $UnrealPak $vAPak -Extract $pakStage 2>&1)
    if ($LASTEXITCODE -ne 0) {
        throw "Base W-B PAK extraction failed: $($extractOutput -join ' ')"
    }
    $warmupStage = Join-Path $pakStage `
        'Mods\ZoeSupportFire\System'
    $stageUasset = Join-Path $warmupStage 'BP_ZSFAssetWarmup.uasset'
    $stageUexp = Join-Path $warmupStage 'BP_ZSFAssetWarmup.uexp'
    if ((Get-FileHash -LiteralPath $stageUasset -Algorithm SHA256).Hash -ne
        $provenance.variants.'V-A-current-55'.cooked_sha256.uasset -or
        (Get-FileHash -LiteralPath $stageUexp -Algorithm SHA256).Hash -ne
        $provenance.variants.'V-A-current-55'.cooked_sha256.uexp) {
        throw 'W-B base PAK does not contain the pinned current warmup pair'
    }
    Copy-Item -LiteralPath (Join-Path $staggeredFull `
        'BP_ZSFAssetWarmup.uasset') -Destination $stageUasset -Force
    Copy-Item -LiteralPath (Join-Path $staggeredFull `
        'BP_ZSFAssetWarmup.uexp') -Destination $stageUexp -Force

    $responsePath = Join-Path $scratchFull 'PakResponse.txt'
    $temporaryPak = Join-Path $scratchFull 'ZoeSupportFire.pak'
    $pakStageFull = [IO.Path]::GetFullPath($pakStage).TrimEnd('\')
    $responseLines = @(Get-ChildItem -LiteralPath $pakStageFull `
        -Recurse -File | Sort-Object FullName | ForEach-Object {
            $relative = $_.FullName.Substring($pakStageFull.Length).
                TrimStart('\', '/')
            $source = $_.FullName.Replace('\', '/')
            $destination =
                '../../../Pal/Content/' + $relative.Replace('\', '/')
            '"{0}" "{1}" -compress' -f $source, $destination
        })
    [IO.File]::WriteAllLines(
        $responsePath,
        $responseLines,
        [Text.UTF8Encoding]::new($false)
    )
    $packOutput = @(& $UnrealPak $temporaryPak `
        "-Create=$responsePath" 2>&1)
    if ($LASTEXITCODE -ne 0) {
        throw "V-B LogicMods creation failed: $($packOutput -join ' ')"
    }
    Move-Item -LiteralPath $temporaryPak `
        -Destination (Join-Path $vBRoot 'LogicMods\ZoeSupportFire.pak') `
        -Force

    Add-Type -AssemblyName System.IO.Compression.FileSystem
    foreach ($profile in @(
        [pscustomobject]@{ Id = $vAName; Stage = $vARoot },
        [pscustomobject]@{ Id = $vBName; Stage = $vBRoot }
    )) {
        $zipPath = Join-Path $outputFull ($profile.Id + '.zip')
        [IO.Compression.ZipFile]::CreateFromDirectory(
            $profile.Stage,
            $zipPath,
            [IO.Compression.CompressionLevel]::Optimal,
            $false
        )
        $zipHash = (Get-FileHash -LiteralPath $zipPath `
            -Algorithm SHA256).Hash
        [IO.File]::WriteAllText(
            $zipPath + '.sha256',
            $zipHash + [Environment]::NewLine,
            [Text.Encoding]::ASCII
        )
    }

    Copy-Item -LiteralPath $readmePath `
        -Destination (Join-Path $outputFull 'README_KO.md')
    Copy-Item -LiteralPath $provenancePath `
        -Destination (Join-Path $outputFull 'BLUEPRINT_PROVENANCE.json')
    Copy-Item -LiteralPath $introspectionPath `
        -Destination (Join-Path $outputFull 'BLUEPRINT_INTROSPECTION.json')
    Copy-Item -LiteralPath (Join-Path $repoRoot `
        'TestModes\WarmupOwnershipAB\SAVE_BASELINE.json') `
        -Destination (Join-Path $outputFull 'SAVE_BASELINE.json')

    $manifest = [ordered]@{
        thread_id = '01a00966-37eb-74b3-9fc0-a3e3c4a29bda'
        test_id = 'VoiceWarmupAB'
        version = '0.5.2'
        local_only = $true
        deployment_performed = $false
        base_profile = 'W-B-lua-single-owner'
        ownership = 'Lua SpawnActor only; one BP_ZSFAssetWarmup_C per world'
        profiles = @(
            [ordered]@{
                id = $vAName
                core_request = 'current serial async completion chain'
                voice_request = 'current serial async completion chain'
            },
            [ordered]@{
                id = $vBName
                core_request = '10 async requests in BeginPlay frame'
                voice_request = '45 async requests; 2 per 100ms; final batch 1'
            }
        )
        invariant = [ordered]@{
            catalog = 'core 10 + voice 45 = 55'
            public_state = @(
                'core_ready',
                'voice_ready',
                'loaded_assets',
                'warmup_failed'
            )
            synchronous_load_added = $false
            tick_used = $false
            lua_changed = $false
            dll_changed = $false
            hooks_changed = $false
            watchdog_profile = 'CONTROL'
            mod_actor_changed = $false
        }
        allowed_stage_difference = @('LogicMods/ZoeSupportFire.pak')
        allowed_pak_differences = @(
            'Mods/ZoeSupportFire/System/BP_ZSFAssetWarmup.uasset',
            'Mods/ZoeSupportFire/System/BP_ZSFAssetWarmup.uexp'
        )
    }
    [IO.File]::WriteAllText(
        (Join-Path $outputFull 'PROFILE_MANIFEST.json'),
        ($manifest | ConvertTo-Json -Depth 10),
        [Text.UTF8Encoding]::new($false)
    )

    $validator = Join-Path $PSScriptRoot 'Test-VoiceWarmupAB.ps1'
    & $validator -OutputRoot $outputFull -BaseStageRoot $baseFull `
        -UnrealPak $UnrealPak -GameRoot $GameRoot -SaveRoot $SaveRoot

    $activeAfter = [ordered]@{}
    foreach ($activeRoot in $activeRoots) {
        $activeAfter[$activeRoot] = Get-TreeFingerprint -Root $activeRoot
        if ($activeAfter[$activeRoot] -ne $activeBefore[$activeRoot]) {
            throw "Active install changed during artifact build: $activeRoot"
        }
    }
    $saveAfter = Get-SaveHashes -Root $SaveRoot
    foreach ($name in $saveBefore.Keys) {
        if ($saveAfter[$name] -ne $saveBefore[$name]) {
            throw "No-Zoe save changed during artifact build: $name"
        }
    }
    $guard = [ordered]@{
        checked_at = (Get-Date).ToString('o')
        deployment_performed = $false
        writes_to_active_install = 0
        writes_to_save = 0
        active_before = $activeBefore
        active_after = $activeAfter
        save_before = $saveBefore
        save_after = $saveAfter
        active_unchanged = $true
        save_unchanged = $true
    }
    [IO.File]::WriteAllText(
        (Join-Path $outputFull 'ACTIVE_STATE_GUARD.json'),
        ($guard | ConvertTo-Json -Depth 8),
        [Text.UTF8Encoding]::new($false)
    )

    Write-Output "VOICE_WARMUP_AB PASS output=$outputFull"
    Write-Output "VOICE_WARMUP_AB profiles=$vAName,$vBName"
    Write-Output 'VOICE_WARMUP_AB active_install=unchanged save=unchanged deployment=false'
}
finally {
    if (Test-Path -LiteralPath $scratchFull) {
        $resolved = [IO.Path]::GetFullPath($scratchFull)
        if (-not $resolved.StartsWith(
                $scratchPrefix,
                [StringComparison]::OrdinalIgnoreCase
            )) {
            throw "Refusing unsafe build scratch cleanup: $resolved"
        }
        $item = Get-Item -LiteralPath $resolved -Force
        if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw "Refusing to remove build reparse point: $resolved"
        }
        Remove-Item -LiteralPath $resolved -Recurse -Force
    }
}
