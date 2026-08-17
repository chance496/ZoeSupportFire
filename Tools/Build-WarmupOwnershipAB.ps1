[CmdletBinding()]
param(
    [string]$OutputRoot,
    [string]$BaseStageRoot,
    [string]$LuaOwnedModActorDirectory,
    [string]$UnrealPak =
        'E:\Epic Games\UE_5.1\Engine\Binaries\Win64\UnrealPak.exe',
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$repoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
if ([string]::IsNullOrWhiteSpace($OutputRoot)) {
    $OutputRoot = Join-Path $repoRoot 'Build\WarmupOwnershipAB-01a00966'
}
if ([string]::IsNullOrWhiteSpace($BaseStageRoot)) {
    $BaseStageRoot = Join-Path $repoRoot `
        'Build\ScanPerformanceAB-01a00966\A-control'
}
if ([string]::IsNullOrWhiteSpace($LuaOwnedModActorDirectory)) {
    $LuaOwnedModActorDirectory = Join-Path $repoRoot `
        'NativeAssets\WarmupOwnershipAB\LuaOwned\Pal\Content\Mods\ZoeSupportFire'
}

$outputFull = [IO.Path]::GetFullPath($OutputRoot)
$baseFull = [IO.Path]::GetFullPath($BaseStageRoot)
$luaOwnedFull = [IO.Path]::GetFullPath($LuaOwnedModActorDirectory)
$buildPrefix = [IO.Path]::GetFullPath(
    (Join-Path $repoRoot 'Build')
).TrimEnd('\') + '\'
if (-not $outputFull.StartsWith(
        $buildPrefix,
        [StringComparison]::OrdinalIgnoreCase
    )) {
    throw "Warmup A/B output must stay under Build: $outputFull"
}
foreach ($required in @(
    $UnrealPak,
    (Join-Path $baseFull 'LogicMods\ZoeSupportFire.pak'),
    (Join-Path $baseFull 'Scripts\main.lua'),
    (Join-Path $luaOwnedFull 'ModActor.uasset'),
    (Join-Path $luaOwnedFull 'ModActor.uexp')
)) {
    if (-not (Test-Path -LiteralPath $required -PathType Leaf)) {
        throw "Required Warmup A/B build input is missing: $required"
    }
}

$provenancePath = Join-Path $repoRoot `
    'NativeAssets\WarmupOwnershipAB\PROVENANCE.json'
$saveGuardSource = Join-Path $repoRoot `
    'TestModes\NoZoeAutosaveGuard'
foreach ($required in @(
    (Join-Path $saveGuardSource 'Info.json'),
    (Join-Path $saveGuardSource 'README_KO.md'),
    (Join-Path $saveGuardSource 'Scripts\main.lua'),
    (Join-Path $saveGuardSource 'Scripts\no_zoe_autosave_guard.lua')
)) {
    if (-not (Test-Path -LiteralPath $required -PathType Leaf)) {
        throw "Required no-Zoe autosave guard input is missing: $required"
    }
}
$provenance = Get-Content -LiteralPath $provenancePath `
    -Raw -Encoding UTF8 | ConvertFrom-Json
$actualUassetHash = (Get-FileHash `
    -LiteralPath (Join-Path $luaOwnedFull 'ModActor.uasset') `
    -Algorithm SHA256).Hash
$actualUexpHash = (Get-FileHash `
    -LiteralPath (Join-Path $luaOwnedFull 'ModActor.uexp') `
    -Algorithm SHA256).Hash
if ($actualUassetHash -ne $provenance.lua_owned_cooked_sha256.uasset -or
    $actualUexpHash -ne $provenance.lua_owned_cooked_sha256.uexp) {
    throw 'Lua-owned ModActor does not match its pinned provenance hashes'
}

if (Test-Path -LiteralPath $outputFull) {
    if (-not $Force) {
        throw "Warmup A/B output exists; pass -Force to replace it: $outputFull"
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
    'warmup-ownership-build-' + [Guid]::NewGuid().ToString('N')
)
$scratchFull = [IO.Path]::GetFullPath($scratchRoot)
$scratchPrefix = $scratchParent.TrimEnd('\') + '\'
if (-not $scratchFull.StartsWith(
        $scratchPrefix,
        [StringComparison]::OrdinalIgnoreCase
    )) {
    throw "Unsafe Warmup A/B scratch path: $scratchFull"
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

$gameRoot = 'E:\SteamLibrary\steamapps\common\Palworld'
$activeRoots = @(
    (Join-Path $gameRoot 'Pal\Binaries\Win64\Mods\ZoeSupportFire')
    (Join-Path $gameRoot 'Mods\NativeMods\UE4SS\Mods\ZoeSupportFire')
)
$activeBefore = [ordered]@{}
foreach ($activeRoot in $activeRoots) {
    if (-not (Test-Path -LiteralPath $activeRoot -PathType Container)) {
        throw "Active A-control install is missing: $activeRoot"
    }
    $activeBefore[$activeRoot] = Get-TreeFingerprint -Root $activeRoot
}

try {
    New-Item -ItemType Directory -Path $outputFull, $scratchFull | Out-Null
    $wAName = 'W-A-current-dual-owner'
    $wBName = 'W-B-lua-single-owner'
    $wARoot = Join-Path $outputFull $wAName
    $wBRoot = Join-Path $outputFull $wBName
    Copy-Item -LiteralPath $baseFull -Destination $wARoot -Recurse
    Copy-Item -LiteralPath $baseFull -Destination $wBRoot -Recurse

    $saveGuardName = 'ZSFNoZoeAutosaveGuard'
    $saveGuardRoot = Join-Path $outputFull $saveGuardName
    New-Item -ItemType Directory -Path `
        $saveGuardRoot, (Join-Path $saveGuardRoot 'Scripts') | Out-Null
    Copy-Item -LiteralPath (Join-Path $saveGuardSource 'Info.json') `
        -Destination (Join-Path $saveGuardRoot 'Info.json')
    Copy-Item -LiteralPath (Join-Path $saveGuardSource 'README_KO.md') `
        -Destination (Join-Path $saveGuardRoot 'README_KO.md')
    Copy-Item -LiteralPath (Join-Path $saveGuardSource 'Scripts\main.lua') `
        -Destination (Join-Path $saveGuardRoot 'Scripts\main.lua')
    Copy-Item -LiteralPath (Join-Path $saveGuardSource `
        'Scripts\no_zoe_autosave_guard.lua') `
        -Destination (Join-Path $saveGuardRoot `
            'Scripts\no_zoe_autosave_guard.lua')

    foreach ($stage in @($wARoot, $wBRoot)) {
        $workshopMetadata = @(Get-ChildItem -LiteralPath $stage -Recurse -Force |
            Where-Object { $_.Name -eq '.workshop.json' })
        if ($workshopMetadata.Count -ne 0) {
            throw "Local-only Warmup A/B stage contains Workshop metadata: $stage"
        }
    }

    $pakStage = Join-Path $scratchFull 'pak-stage'
    New-Item -ItemType Directory -Path $pakStage | Out-Null
    $basePak = Join-Path $wARoot 'LogicMods\ZoeSupportFire.pak'
    $extractOutput = @(& $UnrealPak $basePak -Extract $pakStage 2>&1)
    if ($LASTEXITCODE -ne 0) {
        throw "Base LogicMods extraction failed: $($extractOutput -join ' ')"
    }
    $modActorStage = Join-Path $pakStage 'Mods\ZoeSupportFire'
    Copy-Item -LiteralPath (Join-Path $luaOwnedFull 'ModActor.uasset') `
        -Destination (Join-Path $modActorStage 'ModActor.uasset') -Force
    Copy-Item -LiteralPath (Join-Path $luaOwnedFull 'ModActor.uexp') `
        -Destination (Join-Path $modActorStage 'ModActor.uexp') -Force

    $responsePath = Join-Path $scratchFull 'PakResponse.txt'
    $temporaryPak = Join-Path $scratchFull 'ZoeSupportFire.pak'
    $pakStageFull = [IO.Path]::GetFullPath($pakStage).TrimEnd('\')
    $responseLines = @(Get-ChildItem -LiteralPath $pakStageFull -Recurse -File |
        Sort-Object FullName | ForEach-Object {
            $relative = $_.FullName.Substring($pakStageFull.Length).
                TrimStart('\', '/')
            $source = $_.FullName.Replace('\', '/')
            $destination = '../../../Pal/Content/' + $relative.Replace('\', '/')
            '"{0}" "{1}" -compress' -f $source, $destination
        })
    [IO.File]::WriteAllLines(
        $responsePath,
        $responseLines,
        [Text.UTF8Encoding]::new($false)
    )
    $packOutput = @(& $UnrealPak $temporaryPak "-Create=$responsePath" 2>&1)
    if ($LASTEXITCODE -ne 0) {
        throw "W-B LogicMods creation failed: $($packOutput -join ' ')"
    }
    $wBPak = Join-Path $wBRoot 'LogicMods\ZoeSupportFire.pak'
    Move-Item -LiteralPath $temporaryPak -Destination $wBPak -Force

    Add-Type -AssemblyName System.IO.Compression.FileSystem
    foreach ($profile in @(
        [pscustomobject]@{ Id = $wAName; Stage = $wARoot },
        [pscustomobject]@{ Id = $wBName; Stage = $wBRoot }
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
    $saveGuardZip = Join-Path $outputFull ($saveGuardName + '.zip')
    [IO.Compression.ZipFile]::CreateFromDirectory(
        $saveGuardRoot,
        $saveGuardZip,
        [IO.Compression.CompressionLevel]::Optimal,
        $false
    )
    $saveGuardZipHash = (Get-FileHash -LiteralPath $saveGuardZip `
        -Algorithm SHA256).Hash
    [IO.File]::WriteAllText(
        $saveGuardZip + '.sha256',
        $saveGuardZipHash + [Environment]::NewLine,
        [Text.Encoding]::ASCII
    )

    Copy-Item -LiteralPath (Join-Path $repoRoot `
        'TestModes\WarmupOwnershipAB\README_KO.md') `
        -Destination (Join-Path $outputFull 'README_KO.md')
    Copy-Item -LiteralPath (Join-Path $repoRoot `
        'TestModes\WarmupOwnershipAB\SAVE_BASELINE.json') `
        -Destination (Join-Path $outputFull 'SAVE_BASELINE.json')
    Copy-Item -LiteralPath (Join-Path $repoRoot `
        'TestModes\WarmupOwnershipAB\AUTOSAVE_GUARD_LIVE_EVIDENCE.json') `
        -Destination (Join-Path $outputFull `
            'AUTOSAVE_GUARD_LIVE_EVIDENCE.json')
    Copy-Item -LiteralPath $provenancePath `
        -Destination (Join-Path $outputFull 'BLUEPRINT_PROVENANCE.json')

    $profileManifest = [ordered]@{
        thread_id = '01a00966-37eb-74b3-9fc0-a3e3c4a29bda'
        test_id = 'WarmupOwnershipAB'
        version = '0.5.2'
        local_only = $true
        base_profile = 'A-control'
        profiles = @(
            [ordered]@{
                id = $wAName
                warmup_owners = @('ModActor ChildActor', 'Lua SpawnActor')
                expected_BP_ZSFAssetWarmup_C_instances = 2
            },
            [ordered]@{
                id = $wBName
                warmup_owners = @('Lua SpawnActor')
                expected_BP_ZSFAssetWarmup_C_instances = 1
            }
        )
        invariant = [ordered]@{
            asset_warmup_enabled = $true
            asset_catalog_count = 55
            load_method_changed = $false
            lua_changed = $false
            dll_changed = $false
            hooks_changed = $false
            party_watchdog_profile = 'CONTROL'
            deferred_voice_loading = 'reserved_for_followup_ab'
        }
        save = [ordered]@{
            world_name = 'ZSF 상시 스캔 렉 테스트'
            world_id = '23F28B874FC25B71A0340A811A8B9D91'
            edit_or_copy_allowed = $false
            autosave_guard_package = $saveGuardName
            autosave_guard_scope = 'exact_world_id_only'
            autosave_control = 'PalSaveGameManager.bIsForceDisableAutoSave'
            save_file_or_acl_mutation = $false
            exit_strategy = 'autosave_guard_then_immediate_force_close'
        }
    }
    [IO.File]::WriteAllText(
        (Join-Path $outputFull 'PROFILE_MANIFEST.json'),
        ($profileManifest | ConvertTo-Json -Depth 8),
        [Text.UTF8Encoding]::new($false)
    )

    $validator = Join-Path $PSScriptRoot 'Test-WarmupOwnershipAB.ps1'
    & $validator -OutputRoot $outputFull -BaseStageRoot $baseFull `
        -UnrealPak $UnrealPak -GameRoot $gameRoot

    $activeAfter = [ordered]@{}
    foreach ($activeRoot in $activeRoots) {
        $activeAfter[$activeRoot] = Get-TreeFingerprint -Root $activeRoot
        if ($activeAfter[$activeRoot] -ne $activeBefore[$activeRoot]) {
            throw "Active install changed during artifact-only build: $activeRoot"
        }
    }
    $guard = [ordered]@{
        checked_at = (Get-Date).ToString('o')
        deployment_performed = $false
        writes_to_active_install = 0
        before = $activeBefore
        after = $activeAfter
        unchanged = $true
    }
    [IO.File]::WriteAllText(
        (Join-Path $outputFull 'ACTIVE_INSTALL_GUARD.json'),
        ($guard | ConvertTo-Json -Depth 6),
        [Text.UTF8Encoding]::new($false)
    )

    Write-Output "WARMUP_OWNERSHIP_AB PASS output=$outputFull"
    Write-Output "WARMUP_OWNERSHIP_AB profiles=$wAName,$wBName"
    Write-Output 'WARMUP_OWNERSHIP_AB active_install=unchanged deployment=false'
}
finally {
    if (Test-Path -LiteralPath $scratchFull) {
        $resolvedScratch = [IO.Path]::GetFullPath($scratchFull)
        if (-not $resolvedScratch.StartsWith(
                $scratchPrefix,
                [StringComparison]::OrdinalIgnoreCase
            )) {
            throw "Refusing unsafe Warmup A/B scratch cleanup: $resolvedScratch"
        }
        $scratchItem = Get-Item -LiteralPath $resolvedScratch -Force
        if (($scratchItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw "Refusing to remove Warmup A/B reparse point: $resolvedScratch"
        }
        Remove-Item -LiteralPath $resolvedScratch -Recurse -Force
    }
}
