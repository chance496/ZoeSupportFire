[CmdletBinding()]
param(
    [string]$UnrealPak = 'E:\Epic Games\UE_5.1\Engine\Binaries\Win64\UnrealPak.exe',
    [string]$Repak = 'E:\SteamLibrary\steamapps\common\Palworld\Mods\Tools\repak\repak.exe',
    [string]$BaseLogicPak,
    [string]$CookedProxyDirectory,
    [string]$CookedMountedMinigunDirectory,
    [string]$CookedMissileLauncherDirectory,
    [string]$CookedGrenadeDirectory,
    [string]$CookedExplosionDirectory,
    [string]$CookedVoiceDirectory,
    [string]$CookedSystemDirectory,
    [string]$CookedModActorDirectory,
    [string]$OutputPak,
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($BaseLogicPak)) {
    $BaseLogicPak = Join-Path $projectRoot 'LogicMods\ZoeSupportFire.pak'
}
if ([string]::IsNullOrWhiteSpace($OutputPak)) {
    $OutputPak = Join-Path $projectRoot 'LogicMods\ZoeSupportFire.pak'
}
if ([string]::IsNullOrWhiteSpace($CookedProxyDirectory)) {
    $CookedProxyDirectory = Join-Path $projectRoot `
        'NativeAssets\ZoeHelicopterVisualProxy\Pal\Content\Mods\ZoeSupportFire\Helicopter'
}
if ([string]::IsNullOrWhiteSpace($CookedMountedMinigunDirectory)) {
    $CookedMountedMinigunDirectory = Join-Path $projectRoot `
        'NativeAssets\ZoeMountedMinigunComponent\PakRoot\Pal\Content\Mods\ZoeSupportFire\Helicopter\Weapons'
}
if ([string]::IsNullOrWhiteSpace($CookedMissileLauncherDirectory)) {
    $CookedMissileLauncherDirectory = Join-Path $projectRoot `
        'NativeAssets\ZoeMultiGuidedMissileLauncher\Pal\Content\Mods\ZoeSupportFire\Weapons\ZoeMultiGuidedMissileLauncher\Blueprints'
}
if ([string]::IsNullOrWhiteSpace($CookedVoiceDirectory)) {
    $CookedVoiceDirectory =
        'C:\Users\wjdck\Downloads\PalworldModdingKit\Saved\Cooked\Windows\Pal\Content\Mods\ZoeSupportFire\Voice'
}
if ([string]::IsNullOrWhiteSpace($CookedGrenadeDirectory)) {
    $CookedGrenadeDirectory = Join-Path $projectRoot `
        'NativeAssets\ZoePinkFragGrenade\Pal\Content\Mods\ZoeSupportFire\Weapons\ZoePinkFragGrenade\Blueprints'
}
if ([string]::IsNullOrWhiteSpace($CookedExplosionDirectory)) {
    $CookedExplosionDirectory = Join-Path $projectRoot `
        'NativeAssets\ZoeWazaExplosion\Pal\Content\Mods\ZoeSupportFire\Weapons\ZoeExplosions\Blueprints'
}
$grenadeAssetFiles = @(foreach ($assetName in @(
    'BP_ZoePinkFragGrenadeWeapon_NPC',
    'BP_ZoePinkFragGrenade',
    'BP_ZoePinkFragGrenade_NPC'
)) {
    foreach ($extension in @('uasset', 'uexp')) {
        Join-Path $CookedGrenadeDirectory "$assetName.$extension"
    }
})
$explosionAssetFiles = @(foreach ($extension in @('uasset', 'uexp')) {
    Join-Path $CookedExplosionDirectory "BP_ZoeWazaExplosion.$extension"
})
if ([string]::IsNullOrWhiteSpace($CookedSystemDirectory)) {
    $CookedSystemDirectory = Join-Path $projectRoot `
        'NativeAssets\HelicopterPrefetch\Pal\Content\Mods\ZoeSupportFire\System'
}
if ([string]::IsNullOrWhiteSpace($CookedModActorDirectory)) {
    $CookedModActorDirectory = Join-Path $projectRoot `
        'NativeAssets\WarmupOwnershipAB\LuaOwned\Pal\Content\Mods\ZoeSupportFire'
}
$logicAssetFiles = @(
    (Join-Path $CookedProxyDirectory 'BP_ZSFHelicopterVisualProxy.uasset')
    (Join-Path $CookedProxyDirectory 'BP_ZSFHelicopterVisualProxy.uexp')
    (Join-Path $CookedProxyDirectory 'BP_ZoePartnerSkillParameterComponent.uasset')
    (Join-Path $CookedProxyDirectory 'BP_ZoePartnerSkillParameterComponent.uexp')
    (Join-Path $CookedProxyDirectory 'Textures\T_ZoeAttackHelicopter_B_pink.uasset')
    (Join-Path $CookedProxyDirectory 'Textures\T_ZoeAttackHelicopter_B_pink.ubulk')
    (Join-Path $CookedProxyDirectory 'Textures\T_ZoeAttackHelicopter_B_pink.uexp')
)
$mountedMinigunAssetNames = @('BP_ZSFMountedMinigunComponent')
$mountedMinigunAssetFiles = @($mountedMinigunAssetNames | ForEach-Object {
    $assetName = $_
    foreach ($extension in @('uasset', 'uexp')) {
        Join-Path $CookedMountedMinigunDirectory "$assetName.$extension"
    }
})
$mountedMinigunPakEntries = @($mountedMinigunAssetNames | ForEach-Object {
    $assetName = $_
    foreach ($extension in @('uasset', 'uexp')) {
        "Mods/ZoeSupportFire/Helicopter/Weapons/$assetName.$extension"
    }
})
$missileSalvoAssetNames = @(
    'BP_ZoeMultiGuidedMissileLauncher_Salvo_NPC',
    'BP_ZoeMultiGuidedMissileProjectile'
)
$missileSalvoAssetFiles = @($missileSalvoAssetNames | ForEach-Object {
    $assetName = $_
    foreach ($extension in @('uasset', 'uexp')) {
        Join-Path $CookedMissileLauncherDirectory "$assetName.$extension"
    }
})
$missileSalvoPakEntries = @($missileSalvoAssetNames | ForEach-Object {
    $assetName = $_
    foreach ($extension in @('uasset', 'uexp')) {
        "Mods/ZoeSupportFire/Weapons/ZoeMultiGuidedMissileLauncher/Blueprints/$assetName.$extension"
    }
})
$voiceLineIds = @(
    'summon_01', 'summon_02', 'summon_03', 'summon_04',
    'combat_start_01', 'combat_start_02', 'combat_start_03',
    'combat_taunt_01', 'combat_taunt_02',
    'missile_salvo_01', 'missile_salvo_02', 'missile_salvo_03',
    'missile_salvo_04',
    'dodge_counter_01', 'dodge_counter_02', 'dodge_counter_03',
    'dodge_counter_04',
    'hurt_01', 'hurt_02',
    'low_hp_01', 'low_hp_02',
    'combat_end_01', 'combat_end_02',
    'helicopter_boarding_01', 'helicopter_boarding_02',
    'helicopter_boarding_03', 'helicopter_boarding_04',
    'region_rayne_tower_03', 'region_1st_01',
    'region_pallover_01', 'region_oil_01',
    'idle_01', 'idle_02', 'idle_03', 'idle_04',
    'fishing_start_01', 'fishing_start_02', 'fishing_start_03',
    'fishing_start_04',
    'capture_success_01', 'capture_success_02', 'capture_success_03',
    'capture_fail_01', 'capture_fail_02', 'capture_fail_03'
)
$voiceAssetFiles = [System.Collections.Generic.List[string]]::new()
foreach ($lineId in $voiceLineIds) {
    foreach ($extension in @('uasset', 'uexp', 'ubulk')) {
        $voiceAssetFiles.Add((Join-Path $CookedVoiceDirectory `
            "Lines\SW_Zoe_$lineId.$extension"))
    }
}
foreach ($attenuationFile in @('SA_ZoeVoice.uasset', 'SA_ZoeVoice.uexp')) {
    $voiceAssetFiles.Add((Join-Path $CookedVoiceDirectory $attenuationFile))
}
$systemAssetFiles = @(
    (Join-Path $CookedSystemDirectory 'BP_ZSFAssetWarmup.uasset')
    (Join-Path $CookedSystemDirectory 'BP_ZSFAssetWarmup.uexp')
)
# 근접 소스킬(0.8.5): 15키 전면 MeleeAttackWithGun=false + 근접 트리
# 클래스 null 로 편집된 무기 핸들 CDO. 조이 컨트롤러의
# WeaponHandleClass 가 이 클래스를 가리키면 게임이 스스로 근접 없는
# 핸들을 구성한다.
$aiHandleDirectory = Join-Path $projectRoot `
    'NativeAssets\ZoeMeleeFreeWeaponHandle\Pal\Content\Mods\ZoeSupportFire\AI'
$aiHandleFiles = @(
    (Join-Path $aiHandleDirectory 'BP_ZoeNPCAIWeaponHandle.uasset')
    (Join-Path $aiHandleDirectory 'BP_ZoeNPCAIWeaponHandle.uexp')
)
$modActorFiles = @(
    (Join-Path $CookedModActorDirectory 'ModActor.uasset')
    (Join-Path $CookedModActorDirectory 'ModActor.uexp')
)
# 살보 연출용 노티파이 제거 몽타주. 스톡 draw/fire 몽타주의 클론에서
# 무기 표시 노티파이(BP_AnimNotifyState_HiddenWeapon /
# PalAnimNotifyState_WeaponControl)를 벗겨낸 자산이다 -
# NativeAssets\ZoeSalvoAnimations\README.md 가 재생성 절차를 기록한다.
$animationSourceDirectory = Join-Path $projectRoot `
    'NativeAssets\ZoeSalvoAnimations'
$animationAssetFiles = @(
    (Join-Path $animationSourceDirectory 'AM_ZoeSalvoDraw.uasset')
    (Join-Path $animationSourceDirectory 'AM_ZoeSalvoDraw.uexp')
    (Join-Path $animationSourceDirectory 'AM_ZoeSalvoFire.uasset')
    (Join-Path $animationSourceDirectory 'AM_ZoeSalvoFire.uexp')
    (Join-Path $animationSourceDirectory 'AM_ZoeSalvoStow.uasset')
    (Join-Path $animationSourceDirectory 'AM_ZoeSalvoStow.uexp')
    (Join-Path $animationSourceDirectory 'AM_ZoeSalvoHold.uasset')
    (Join-Path $animationSourceDirectory 'AM_ZoeSalvoHold.uexp')
    (Join-Path $animationSourceDirectory 'AM_ZoeSalvoHoldFull.uasset')
    (Join-Path $animationSourceDirectory 'AM_ZoeSalvoHoldFull.uexp')
    (Join-Path $animationSourceDirectory 'AM_ZoeSalvoPump.uasset')
    (Join-Path $animationSourceDirectory 'AM_ZoeSalvoPump.uexp')
    (Join-Path $animationSourceDirectory 'AM_ZoeSalvoFireFull.uasset')
    (Join-Path $animationSourceDirectory 'AM_ZoeSalvoFireFull.uexp')
)
foreach ($required in @($UnrealPak, $Repak, $BaseLogicPak) + $logicAssetFiles +
    $mountedMinigunAssetFiles +
    $missileSalvoAssetFiles +
    $grenadeAssetFiles + $explosionAssetFiles + $aiHandleFiles +
    @($voiceAssetFiles) + $systemAssetFiles + $modActorFiles +
    $animationAssetFiles) {
    if (-not (Test-Path -LiteralPath $required -PathType Leaf)) {
        throw "Required LogicMods build input is missing: $required"
    }
}

$warmupOwnershipProvenance = Join-Path $projectRoot `
    'NativeAssets\WarmupOwnershipAB\PROVENANCE.json'
if (-not (Test-Path -LiteralPath $warmupOwnershipProvenance -PathType Leaf)) {
    throw "Missing single-owner ModActor provenance: $warmupOwnershipProvenance"
}
$warmupOwnership = Get-Content -LiteralPath $warmupOwnershipProvenance `
    -Raw -Encoding UTF8 | ConvertFrom-Json
$modActorUassetHash = (Get-FileHash -LiteralPath $modActorFiles[0] `
    -Algorithm SHA256).Hash
$modActorUexpHash = (Get-FileHash -LiteralPath $modActorFiles[1] `
    -Algorithm SHA256).Hash
if ($modActorUassetHash -ne $warmupOwnership.lua_owned_cooked_sha256.uasset `
    -or $modActorUexpHash -ne $warmupOwnership.lua_owned_cooked_sha256.uexp) {
    throw 'Production ModActor is not the pinned Lua-single-owner W-B asset'
}

$voiceWarmupProvenance = Join-Path $projectRoot `
    'NativeAssets\VoiceWarmupAB\PROVENANCE.json'
$voiceWarmupIntrospection = Join-Path $projectRoot `
    'NativeAssets\VoiceWarmupAB\INTROSPECTION.json'
foreach ($metadataPath in @($voiceWarmupProvenance, $voiceWarmupIntrospection)) {
    if (-not (Test-Path -LiteralPath $metadataPath -PathType Leaf)) {
        throw "Missing staggered warmup metadata: $metadataPath"
    }
}
$voiceEvidence = Get-Content -LiteralPath $voiceWarmupIntrospection `
    -Raw -Encoding UTF8 | ConvertFrom-Json
$prefetch = Get-Content -LiteralPath (Join-Path $projectRoot `
    'NativeAssets\HelicopterPrefetch\PROVENANCE.json') -Raw -Encoding UTF8 |
    ConvertFrom-Json
$systemUassetHash = (Get-FileHash -LiteralPath $systemAssetFiles[0] `
    -Algorithm SHA256).Hash
$systemUexpHash = (Get-FileHash -LiteralPath $systemAssetFiles[1] `
    -Algorithm SHA256).Hash
if ($systemUassetHash -ne $prefetch.cooked_sha256.uasset `
    -or $systemUexpHash -ne $prefetch.cooked_sha256.uexp) {
    throw 'Production warmup is not the pinned V-B plus helicopter prefetch asset'
}
& (Join-Path $PSScriptRoot 'Test-HelicopterPrefetch.ps1') `
    -CookedSystemDirectory $CookedSystemDirectory | Write-Verbose
if ($voiceEvidence.catalog.core_assets -ne 10 `
    -or $voiceEvidence.catalog.voice_assets -ne 45 `
    -or $voiceEvidence.catalog.total_assets -ne 55 `
    -or $voiceEvidence.staggered.delay_nodes -ne 23 `
    -or $voiceEvidence.staggered.tick_nodes -ne 0 `
    -or @($voiceEvidence.staggered.batch_sizes).Count -ne 23) {
    throw 'Staggered warmup evidence does not match the production contract'
}

# Reject a successfully cooked but stale generated class before it can be
# packaged. The source Blueprint may already show the new graph while its
# cooked bytecode still contains the previous hard-reference chain.
$warmupAscii = -join @($systemAssetFiles | ForEach-Object {
    [Text.Encoding]::ASCII.GetString([IO.File]::ReadAllBytes($_))
})
$warmupVoiceIds = @(
    [regex]::Matches($warmupAscii, 'SW_Zoe_([A-Za-z0-9_]+)') |
        ForEach-Object { $_.Groups[1].Value } |
        Sort-Object -Unique
)
if ($warmupVoiceIds.Count -ne $voiceLineIds.Count) {
    throw ('Cooked warmup voice catalog is stale: expected {0}, found {1}' -f
        $voiceLineIds.Count, $warmupVoiceIds.Count)
}
foreach ($lineId in $voiceLineIds) {
    if ($warmupVoiceIds -notcontains $lineId) {
        throw "Cooked warmup is missing voice reference: SW_Zoe_$lineId"
    }
}
if ((Test-Path -LiteralPath $OutputPak -PathType Leaf) -and -not $Force) {
    throw "Output already exists; pass -Force to replace the exact target: $OutputPak"
}

$buildRoot = Join-Path $projectRoot 'Build'
New-Item -ItemType Directory -Path $buildRoot -Force | Out-Null
$suffix = '{0}-{1}' -f (Get-Date -Format 'yyyyMMdd-HHmmss'),
    ([Guid]::NewGuid().ToString('N').Substring(0, 8))
$workRoot = Join-Path $buildRoot "HelicopterLogicPak-$suffix"
$stageRoot = Join-Path $workRoot 'Stage'
$sourceCopy = Join-Path $workRoot 'ZoeSupportFire.source.pak'
$responseFile = Join-Path $workRoot 'PakResponse.txt'
$temporaryPak = Join-Path $workRoot 'ZoeSupportFire.pak'
New-Item -ItemType Directory -Path $stageRoot -Force | Out-Null

Copy-Item -LiteralPath $BaseLogicPak -Destination $sourceCopy
(Get-Item -LiteralPath $sourceCopy).IsReadOnly = $true
& $UnrealPak $sourceCopy -Extract $stageRoot
if ($LASTEXITCODE -ne 0) {
    throw "LogicMods PAK extraction failed with exit code $LASTEXITCODE"
}

# The live service creates a stock transient PalRideMarkerComponent. Remove the
# failed custom marker/shooter/unique-weapon experiment as well as every retired
# Character controller and Enhanced Input payload from the temporary stage.
$deprecated = @(
    Get-ChildItem -LiteralPath $stageRoot -Recurse -File |
        Where-Object {
            $_.Name -match 'BP_ZSFHelicopterFlightController' -or
            $_.Name -match '^BP_ZSFZoeRideCharacter\.(uasset|uexp)$' -or
            $_.Name -match '^BP_ZSFZoeRideMarker\.(uasset|uexp)$' -or
            $_.Name -match '^BP_ZSFZoeRideShooter\.(uasset|uexp)$' -or
            $_.Name -match '^BP_ZSFZoeRideShooterAnime\.(uasset|uexp)$' -or
            $_.Name -match '^BP_ZSFZoeUniqueRideWeapon\.(uasset|uexp)$' -or
            # 0.9.17 custom type-3 clone never fired in the user test. The
            # replacement borrows the game's stock type-11 Gatling, so no
            # helicopter weapon asset may remain in the package.
            $_.Name -match '^BP_ZSFHelicopterMachineGun\.(uasset|uexp)$' -or
            # 0.9.30 removes the ineffective damage option and every class
            # swap it used. Keep only the fixed base minigun component.
            $_.Name -match '^BP_ZSFMountedMinigunComponent_D\d{3}\.(uasset|uexp)$' -or
            $_.FullName.Substring($stageRoot.Length + 1).Replace('\', '/') `
                -match '^Pal/Blueprint/Weapon/NPCWeapon/BP_AssaultRifle_NPC_GrassBoss\.(uasset|uexp)$' -or
            # PalSchema registers the two Zoe weapon items and their actor
            # classes. Never carry the legacy complete stock tables forward
            # when the base PAK predates the compatibility migration.
            $_.FullName.Substring($stageRoot.Length + 1).Replace('\', '/') `
                -match '^(Pal/DataTable/Item/DT_ItemDataTable(?:_Common)?|PalEditor/DataTable/DT_ItemActorClassDataTable)\.(uasset|uexp)$' -or
            $_.Name -match '^IA_ZSF' -or
            $_.Name -match '^IMC_ZSF' -or
            $_.Name -match 'Helicopter.*(Input|Controller)' -or
            # 장착 시대의 유물: GrassBoss 무기 생성기에 커스텀 런처를
            # 등록하던 클래스 범위 오버라이드. E1' 이후 무기 생성은 0회,
            # 살보의 CDO 피해 읽기는 모드 pak 의 BP 클래스에서 직접
            # 온다. 야생 GrassBoss 까지 걸리는 유일한 항목이라 제거한다.
            $_.Name -match '^BP_NPCWeaponGenerator_GrassBoss\.(uasset|uexp)$'
        }
)
foreach ($file in $deprecated) {
    Remove-Item -LiteralPath $file.FullName -Force
}

# 기존 base PAK에 남아 있을 수 있는 분리 기능의 폐쇄(closure)는 임시
# stage에서 항상 제거한다. 아래 최종 목록 검사도 같은 경로의 재유입을
# 거부한다.
$existingMotorcycleStage = Join-Path $stageRoot `
    'Mods\ZoeSupportFire\Motorcycle'
if (Test-Path -LiteralPath $existingMotorcycleStage -PathType Container) {
    $stagePrefix = [IO.Path]::GetFullPath($stageRoot).TrimEnd('\') + '\'
    $motorcycleFull = [IO.Path]::GetFullPath($existingMotorcycleStage)
    if (-not $motorcycleFull.StartsWith(
            $stagePrefix,
            [StringComparison]::OrdinalIgnoreCase
        )) {
        throw "Motorcycle stage escaped work root: $motorcycleFull"
    }
    Remove-Item -LiteralPath $motorcycleFull -Recurse -Force
}

$proxyStage = Join-Path $stageRoot 'Mods\ZoeSupportFire\Helicopter'
New-Item -ItemType Directory -Path $proxyStage -Force | Out-Null
foreach ($logicAssetFile in $logicAssetFiles) {
    $relativeAssetPath = $logicAssetFile.Substring(
        $CookedProxyDirectory.Length
    ).TrimStart('\', '/')
    $stageAssetPath = Join-Path $proxyStage $relativeAssetPath
    New-Item -ItemType Directory -Path (Split-Path -Parent $stageAssetPath) `
        -Force | Out-Null
    Copy-Item -LiteralPath $logicAssetFile -Destination $stageAssetPath -Force
}

# The mounted-only clone preserves the current game's rapid-weapon Blueprint
# bytecode but removes Net/NetReliable/NetMulticast from PullTrigger and
# ReleaseTrigger. It lives under the mod package, so enemy helicopter classes
# are never overlaid.
$mountedMinigunStage = Join-Path $proxyStage 'Weapons'
New-Item -ItemType Directory -Path $mountedMinigunStage -Force | Out-Null
foreach ($mountedMinigunAssetFile in $mountedMinigunAssetFiles) {
    Copy-Item -LiteralPath $mountedMinigunAssetFile `
        -Destination (Join-Path $mountedMinigunStage `
            (Split-Path -Leaf $mountedMinigunAssetFile)) -Force
}

# The salvo child is intentionally a one-pulse adapter. Lua owns the four-shot
# confirmation/retry sequence; retaining an older base PAK's four-call latent
# Blueprint would stack another burst on every confirmed Lua pulse.
$missileSalvoStage = Join-Path $stageRoot `
    'Mods\ZoeSupportFire\Weapons\ZoeMultiGuidedMissileLauncher\Blueprints'
New-Item -ItemType Directory -Path $missileSalvoStage -Force | Out-Null
foreach ($missileSalvoAssetFile in $missileSalvoAssetFiles) {
    Copy-Item -LiteralPath $missileSalvoAssetFile `
        -Destination (Join-Path $missileSalvoStage `
            (Split-Path -Leaf $missileSalvoAssetFile)) -Force
}

# Palworld 1.0.4 and 1.1 each added native properties to the parents of these
# Blueprints, which shifts index-based storage and crashes the world load. Always
# overlay the name-tagged versions so an old base PAK cannot restore the indices.
$grenadeStage = Join-Path $stageRoot `
    'Mods\ZoeSupportFire\Weapons\ZoePinkFragGrenade\Blueprints'
New-Item -ItemType Directory -Path $grenadeStage -Force | Out-Null
foreach ($grenadeAssetFile in $grenadeAssetFiles) {
    Copy-Item -LiteralPath $grenadeAssetFile `
        -Destination (Join-Path $grenadeStage (Split-Path -Leaf $grenadeAssetFile)) -Force
}
$explosionStage = Join-Path $stageRoot `
    'Mods\ZoeSupportFire\Weapons\ZoeExplosions\Blueprints'
New-Item -ItemType Directory -Path $explosionStage -Force | Out-Null
foreach ($explosionAssetFile in $explosionAssetFiles) {
    Copy-Item -LiteralPath $explosionAssetFile `
        -Destination (Join-Path $explosionStage (Split-Path -Leaf $explosionAssetFile)) -Force
}

# Voice is an explicit allowlist. Overlay every catalog SoundWave so rebuilding
# from an older base PAK cannot silently retain stale audio or omit new lines.
$voiceStage = Join-Path $stageRoot 'Mods\ZoeSupportFire\Voice'
New-Item -ItemType Directory -Path $voiceStage -Force | Out-Null
foreach ($voiceAssetFile in $voiceAssetFiles) {
    $relativeAssetPath = $voiceAssetFile.Substring(
        $CookedVoiceDirectory.Length
    ).TrimStart('\', '/')
    $stageAssetPath = Join-Path $voiceStage $relativeAssetPath
    New-Item -ItemType Directory -Path (Split-Path -Parent $stageAssetPath) `
        -Force | Out-Null
    Copy-Item -LiteralPath $voiceAssetFile -Destination $stageAssetPath -Force
}

# The pinned helper requests core assets immediately and 45 voice assets in
# priority order, two per 100 ms, then optionally prefetches six helicopter
# assets. Pin the pair so a rebuild cannot restore an older startup path.
$animationStage = Join-Path $stageRoot 'Mods\ZoeSupportFire\Animation'
New-Item -ItemType Directory -Path $animationStage -Force | Out-Null
foreach ($animationAssetFile in $animationAssetFiles) {
    $stageAssetPath = Join-Path $animationStage `
        (Split-Path -Leaf $animationAssetFile)
    Copy-Item -LiteralPath $animationAssetFile -Destination $stageAssetPath `
        -Force
}

$aiHandleStage = Join-Path $stageRoot 'Mods\ZoeSupportFire\AI'
New-Item -ItemType Directory -Path $aiHandleStage -Force | Out-Null
foreach ($aiHandleFile in $aiHandleFiles) {
    $stageAssetPath = Join-Path $aiHandleStage `
        (Split-Path -Leaf $aiHandleFile)
    Copy-Item -LiteralPath $aiHandleFile -Destination $stageAssetPath -Force
}

$systemStage = Join-Path $stageRoot 'Mods\ZoeSupportFire\System'
New-Item -ItemType Directory -Path $systemStage -Force | Out-Null
foreach ($systemAssetFile in $systemAssetFiles) {
    $relativeAssetPath = $systemAssetFile.Substring(
        $CookedSystemDirectory.Length
    ).TrimStart('\', '/')
    $stageAssetPath = Join-Path $systemStage $relativeAssetPath
    Copy-Item -LiteralPath $systemAssetFile -Destination $stageAssetPath -Force
}

# W-B proved that the ModActor ChildActor and Lua SpawnActor were duplicate
# owners. Overlay the pinned child-free ModActor so Lua is the only world owner.
$modActorStage = Join-Path $stageRoot 'Mods\ZoeSupportFire'
foreach ($modActorFile in $modActorFiles) {
    Copy-Item -LiteralPath $modActorFile -Destination $modActorStage -Force
}

$stageRoot = (Resolve-Path -LiteralPath $stageRoot).Path.TrimEnd('\', '/')
$files = @(Get-ChildItem -LiteralPath $stageRoot -Recurse -File | Sort-Object FullName)
if ($files.Count -lt 4) {
    throw "LogicMods stage is unexpectedly small: $($files.Count) files"
}
$responseLines = foreach ($file in $files) {
    $relative = $file.FullName.Substring($stageRoot.Length).TrimStart('\', '/')
    $source = $file.FullName.Replace('\', '/')
    $destination = '../../../Pal/Content/' + $relative.Replace('\', '/')
    '"{0}" "{1}" -compress' -f $source, $destination
}
[IO.File]::WriteAllLines(
    $responseFile,
    $responseLines,
    [Text.UTF8Encoding]::new($false)
)

# With only mod-scoped assets, UnrealPak chooses a deeper common mount point.
# Keep the established Content root explicitly for extraction and load parity.
& $Repak pack --quiet --version V11 `
    --mount-point '../../../Pal/Content/' $stageRoot $temporaryPak
if ($LASTEXITCODE -ne 0) {
    throw "LogicMods PAK creation failed with exit code $LASTEXITCODE"
}
$listOutput = @(& $UnrealPak $temporaryPak -List 2>&1)
if ($LASTEXITCODE -ne 0) {
    throw "LogicMods list verification failed with exit code $LASTEXITCODE"
}
$listText = $listOutput -join "`n"
$logicEntries = @([regex]::Matches($listText,
    '(?m)^LogPakFile: Display: "(?<path>[^"]+)" offset:') |
    ForEach-Object { $_.Groups['path'].Value })
$logicListedCount = [regex]::Match($listText,
    '(?m)^LogPakFile: Display: (?<count>\d+) files \(')
if (-not $logicListedCount.Success -or
    [int]$logicListedCount.Groups['count'].Value -ne $logicEntries.Count) {
    throw 'Built LogicMods PAK entry listing is incomplete.'
}
foreach ($entry in $logicEntries) {
    if (-not $entry.StartsWith('Mods/ZoeSupportFire/',
            [StringComparison]::OrdinalIgnoreCase)) {
        throw "Stock or external asset leaked into LogicMods PAK: $entry"
    }
}
foreach ($requiredEntry in @(
    'Mods/ZoeSupportFire/ModActor.uasset',
    'Mods/ZoeSupportFire/Helicopter/BP_ZSFHelicopterVisualProxy.uasset',
    'Mods/ZoeSupportFire/Helicopter/BP_ZSFHelicopterVisualProxy.uexp',
    'Mods/ZoeSupportFire/Helicopter/BP_ZoePartnerSkillParameterComponent.uasset',
    'Mods/ZoeSupportFire/Helicopter/BP_ZoePartnerSkillParameterComponent.uexp',
    'Mods/ZoeSupportFire/Helicopter/Textures/T_ZoeAttackHelicopter_B_pink.uasset',
    'Mods/ZoeSupportFire/Helicopter/Textures/T_ZoeAttackHelicopter_B_pink.ubulk',
    'Mods/ZoeSupportFire/Helicopter/Textures/T_ZoeAttackHelicopter_B_pink.uexp',
    'Mods/ZoeSupportFire/System/BP_ZSFAssetWarmup.uasset',
    'Mods/ZoeSupportFire/System/BP_ZSFAssetWarmup.uexp'
) + $mountedMinigunPakEntries + $missileSalvoPakEntries) {
    if ($listText -notmatch [regex]::Escape($requiredEntry)) {
        throw "Built LogicMods PAK is missing required entry: $requiredEntry"
    }
}
if ($listText -match 'Mods/ZoeSupportFire/Motorcycle/') {
    throw 'Standalone split build leaked ZoeSupportFire motorcycle assets'
}
foreach ($lineId in $voiceLineIds) {
    foreach ($extension in @('uasset', 'uexp', 'ubulk')) {
        $requiredEntry =
            "Mods/ZoeSupportFire/Voice/Lines/SW_Zoe_$lineId.$extension"
        if ($listText -notmatch [regex]::Escape($requiredEntry)) {
            throw "Built LogicMods PAK is missing voice entry: $requiredEntry"
        }
    }
}
foreach ($requiredEntry in @(
    'Mods/ZoeSupportFire/Voice/SA_ZoeVoice.uasset',
    'Mods/ZoeSupportFire/Voice/SA_ZoeVoice.uexp'
)) {
    if ($listText -notmatch [regex]::Escape($requiredEntry)) {
        throw "Built LogicMods PAK is missing voice entry: $requiredEntry"
    }
}
foreach ($forbidden in @(
    'BP_ZSFHelicopterFlightController',
    'BP_ZSFZoeRideCharacter',
    'BP_ZSFZoeRideMarker',
    'BP_ZSFZoeRideShooter',
    'BP_ZSFZoeRideShooterAnime',
    'BP_ZSFZoeUniqueRideWeapon',
    'BP_ZSFHelicopterMachineGun',
    'BP_ZSFMountedMinigunComponent_D',
    'IA_ZSF',
    'IMC_ZSF',
    'RuntimeHelicopter',
    'InputSubsystemRef'
)) {
    if ($listText -match [regex]::Escape($forbidden)) {
        throw "Retired helicopter asset leaked into LogicMods PAK: $forbidden"
    }
}
foreach ($stockRifleOverlay in @(
    'Pal/Blueprint/Weapon/NPCWeapon/BP_AssaultRifle_NPC_GrassBoss.uasset',
    'Pal/Blueprint/Weapon/NPCWeapon/BP_AssaultRifle_NPC_GrassBoss.uexp'
)) {
    if ($listText -match [regex]::Escape($stockRifleOverlay)) {
        throw "Global Zoe rifle overlay leaked into LogicMods PAK: $stockRifleOverlay"
    }
}

# The bundled repak compressed writer can list correctly while UnrealPak
# rejects its entry headers. Use uncompressed V11 and verify every payload
# through the engine reader before replacing any requested output.
$verifyRoot = Join-Path $workRoot 'EngineVerified'
$verifyOutput = @(& $UnrealPak $temporaryPak -Extract $verifyRoot 2>&1)
if ($LASTEXITCODE -ne 0 -or ($verifyOutput -join "`n") -match 'LogPakFile: Error:') {
    throw 'Built LogicMods PAK failed engine extraction verification.'
}
$verifiedFiles = @(Get-ChildItem -LiteralPath $verifyRoot -Recurse -File)
if ($verifiedFiles.Count -ne $files.Count) {
    throw 'Engine-extracted LogicMods PAK file count does not match stage.'
}
foreach ($file in $files) {
    $relative = $file.FullName.Substring($stageRoot.Length).TrimStart('\', '/')
    $verified = Join-Path $verifyRoot $relative
    if (-not (Test-Path -LiteralPath $verified -PathType Leaf) -or
        (Get-FileHash -LiteralPath $file.FullName).Hash -ne
        (Get-FileHash -LiteralPath $verified).Hash) {
        throw "Engine-extracted LogicMods payload differs: $relative"
    }
}

New-Item -ItemType Directory -Path (Split-Path -Parent $OutputPak) -Force |
    Out-Null
Move-Item -LiteralPath $temporaryPak -Destination $OutputPak -Force
# By default the base PAK is the output being replaced, and the copy in the work
# folder is then its only backup. Keep the latest one at a fixed path.
if ([IO.Path]::GetFullPath($BaseLogicPak) -eq [IO.Path]::GetFullPath($OutputPak) -and
    (Get-FileHash -LiteralPath $sourceCopy).Hash -ne
    (Get-FileHash -LiteralPath $OutputPak).Hash) {
    $previousRoot = Join-Path $buildRoot 'PreviousLogicPak'
    New-Item -ItemType Directory -Path $previousRoot -Force | Out-Null
    Copy-Item -LiteralPath $sourceCopy -Force `
        -Destination (Join-Path $previousRoot 'ZoeSupportFire.pak')
    (Get-Item -LiteralPath (Join-Path $previousRoot 'ZoeSupportFire.pak')).IsReadOnly = $false
}
# The requested output is in place, so the work folder is no longer needed. A
# failed build throws earlier and keeps it for diagnosis.
try { Remove-Item -LiteralPath $workRoot -Recurse -Force }
catch { Write-Warning "Work folder was not removed: $workRoot ($_)" }
$outputFile = Get-Item -LiteralPath $OutputPak
[pscustomobject]@{
    Output = $outputFile.FullName
    Bytes = $outputFile.Length
    SHA256 = (Get-FileHash -LiteralPath $outputFile.FullName -Algorithm SHA256).Hash
    Files = $files.Count
    RemovedDeprecatedFiles = $deprecated.Count
    LogicAssetSourceSHA256 = @($logicAssetFiles | ForEach-Object {
        (Get-FileHash -LiteralPath $_ -Algorithm SHA256).Hash
    })
    MountedMinigunAssetSourceSHA256 = @(
        $mountedMinigunAssetFiles | ForEach-Object {
            (Get-FileHash -LiteralPath $_ -Algorithm SHA256).Hash
        }
    )
    MissileSalvoAssetSourceSHA256 = @(
        $missileSalvoAssetFiles | ForEach-Object {
            (Get-FileHash -LiteralPath $_ -Algorithm SHA256).Hash
        }
    )
    VoiceAssetSourceSHA256 = @($voiceAssetFiles | ForEach-Object {
        (Get-FileHash -LiteralPath $_ -Algorithm SHA256).Hash
    })
    SystemAssetSourceSHA256 = @($systemAssetFiles | ForEach-Object {
        (Get-FileHash -LiteralPath $_ -Algorithm SHA256).Hash
    })
    WorkRoot = if (Test-Path -LiteralPath $workRoot) { $workRoot } else { $null }
}
