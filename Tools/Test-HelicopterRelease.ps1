[CmdletBinding()]
param(
    [string]$GameRoot = 'E:\SteamLibrary\steamapps\common\Palworld',
    [string]$UnrealPak = 'E:\Epic Games\UE_5.1\Engine\Binaries\Win64\UnrealPak.exe',
    [string]$LuaInterpreter,
    [string]$LogicPak,
    [string]$NativePak,
    [switch]$SourceOnly
)

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
$PartnerIconAssetPath = 'Mods/ZoeSupportFire/UI/T_ZSFPartnerIcon'
$failures = [System.Collections.Generic.List[string]]::new()
if ([string]::IsNullOrWhiteSpace($LogicPak)) {
    $sourceLogicPak = Join-Path $projectRoot 'LogicMods\ZoeSupportFire.pak'
} else {
    $sourceLogicPak = [IO.Path]::GetFullPath($LogicPak)
}
if ([string]::IsNullOrWhiteSpace($NativePak)) {
    $sourceNativePak = Join-Path $projectRoot 'Paks\ZoeSupportFire_Native_P.pak'
} else {
    $sourceNativePak = [IO.Path]::GetFullPath($NativePak)
}
$mainLuaPath = Join-Path $projectRoot 'Scripts\main.lua'
$bootstrapPath = Join-Path $projectRoot 'Scripts\zsf\bootstrap.lua'
$deferredBootstrapPath = Join-Path $projectRoot `
    'Scripts\zsf\deferred_bootstrap.lua'
$runtimePath = Join-Path $projectRoot 'Scripts\zsf\runtime.lua'
$partnerDataPath = Join-Path $projectRoot 'Scripts\zsf\partner_data.lua'
$lifecycleDispatcherPath = Join-Path $projectRoot `
    'Scripts\zsf\lifecycle_dispatcher.lua'
$assetWarmupLuaPath = Join-Path $projectRoot `
    'Scripts\zsf\asset_warmup.lua'
$userConfigPath = Join-Path $projectRoot 'Scripts\zsf\user_config.lua'
$modOptionsBridgePath = Join-Path $projectRoot `
    'Scripts\zsf\mod_options_bridge.lua'
$shotObserverPath = Join-Path $projectRoot `
    'Scripts\zsf\combat\shot_observer.lua'
$missileSalvoPath = Join-Path $projectRoot `
    'Scripts\zsf\combat\missile_salvo.lua'
$voiceCatalogPath = Join-Path $projectRoot 'Scripts\zsf\voice\catalog.lua'
$voiceDirectorPath = Join-Path $projectRoot 'Scripts\zsf\voice\director.lua'
$assetWarmupSourcePath = Join-Path $projectRoot `
    'NativeAssets\HelicopterPrefetch\EditorSource\Pal\Content\Mods\ZoeSupportFire\System\BP_ZSFAssetWarmup.uasset'
$assetWarmupCookedUasset = Join-Path $projectRoot `
    'NativeAssets\HelicopterPrefetch\Pal\Content\Mods\ZoeSupportFire\System\BP_ZSFAssetWarmup.uasset'
$assetWarmupCookedUexp = Join-Path $projectRoot `
    'NativeAssets\HelicopterPrefetch\Pal\Content\Mods\ZoeSupportFire\System\BP_ZSFAssetWarmup.uexp'
$mountedMinigunUasset = Join-Path $projectRoot `
    'NativeAssets\ZoeMountedMinigunComponent\PakRoot\Pal\Content\Mods\ZoeSupportFire\Helicopter\Weapons\BP_ZSFMountedMinigunComponent.uasset'
$mountedMinigunUexp = Join-Path $projectRoot `
    'NativeAssets\ZoeMountedMinigunComponent\PakRoot\Pal\Content\Mods\ZoeSupportFire\Helicopter\Weapons\BP_ZSFMountedMinigunComponent.uexp'
$mountedMinigunAssetDirectory = Split-Path -Parent $mountedMinigunUasset
$mountedMinigunVariants = @(
    [pscustomobject]@{
        Damage = 48
        AssetName = 'BP_ZSFMountedMinigunComponent'
        PackagePath =
            '/Game/Mods/ZoeSupportFire/Helicopter/Weapons/BP_ZSFMountedMinigunComponent'
        UAsset = $mountedMinigunUasset
        UExp = $mountedMinigunUexp
        PakUAsset =
            'Mods/ZoeSupportFire/Helicopter/Weapons/BP_ZSFMountedMinigunComponent.uasset'
        PakUExp =
            'Mods/ZoeSupportFire/Helicopter/Weapons/BP_ZSFMountedMinigunComponent.uexp'
    }
)
$mountedMinigunProvenancePath = Join-Path $projectRoot `
    'NativeAssets\ZoeMountedMinigunComponent\PROVENANCE.json'
$missileSalvoSourceJson = Join-Path $projectRoot `
    'NativeAssets\ZoeMultiGuidedMissileLauncher\BuildJson\BP_ZoeMultiGuidedMissileLauncher_Salvo_NPC.json'
$missileSalvoUasset = Join-Path $projectRoot `
    'NativeAssets\ZoeMultiGuidedMissileLauncher\Pal\Content\Mods\ZoeSupportFire\Weapons\ZoeMultiGuidedMissileLauncher\Blueprints\BP_ZoeMultiGuidedMissileLauncher_Salvo_NPC.uasset'
$missileSalvoUexp = Join-Path $projectRoot `
    'NativeAssets\ZoeMultiGuidedMissileLauncher\Pal\Content\Mods\ZoeSupportFire\Weapons\ZoeMultiGuidedMissileLauncher\Blueprints\BP_ZoeMultiGuidedMissileLauncher_Salvo_NPC.uexp'
$missileSalvoAssetFiles = @($missileSalvoUasset, $missileSalvoUexp)
$missileSalvoPakEntries = @(
    'Mods/ZoeSupportFire/Weapons/ZoeMultiGuidedMissileLauncher/Blueprints/BP_ZoeMultiGuidedMissileLauncher_Salvo_NPC.uasset',
    'Mods/ZoeSupportFire/Weapons/ZoeMultiGuidedMissileLauncher/Blueprints/BP_ZoeMultiGuidedMissileLauncher_Salvo_NPC.uexp'
)
$uassetWriter = Join-Path $projectRoot `
    'Tools\UAssetWriter\bin\Release\net8.0\UAssetWriter.exe'
$uassetMappings = & (Join-Path $PSScriptRoot 'Get-AssetValidationMapping.ps1') `
    -SourcePath (Join-Path $GameRoot 'Mods\Tools\UAssetGUI\Mappings.usmap')
# The migrated grenade uses the current native property layout. Keep this
# separate from the established mapping used for the older custom BPs below.
& (Join-Path $PSScriptRoot 'Test-Palworld104Projectile.ps1') `
    -LogicPak $sourceLogicPak -GameRoot $GameRoot | Write-Verbose
$voiceWarmupProvenancePath = Join-Path $projectRoot `
    'NativeAssets\VoiceWarmupAB\PROVENANCE.json'
$voiceWarmupIntrospectionPath = Join-Path $projectRoot `
    'NativeAssets\VoiceWarmupAB\INTROSPECTION.json'
$luaSource = Join-Path $projectRoot 'Scripts\zsf\helicopter\service.lua'
$asyncRegistryPath = Join-Path $projectRoot 'Scripts\zsf\async_registry.lua'
$apiPath = Join-Path $projectRoot 'Scripts\zsf\api.lua'
$palSchemaPath = Join-Path $projectRoot 'PalSchema\raw\partner_skill.json'
$partnerParameterPath = Join-Path $projectRoot `
    'PalSchema\raw\partner_skill_parameter.json'
$partnerTextPath = Join-Path $projectRoot 'PalSchema\raw\partner_skill_text.json'
$humanParameterPath = Join-Path $projectRoot 'PalSchema\raw\human_parameter.json'
$partnerIconSchemaPath = Join-Path $projectRoot 'PalSchema\raw\partner_skill_icon.json'
$retiredMachineGunItemPath = Join-Path $projectRoot `
    'PalSchema\items\zoe_helicopter_machine_gun.json'
$retiredZoeRideClassPath = Join-Path $projectRoot `
    'PalSchema\npcs\zoe_ride_character.json'
$globalTextPath = Join-Path $projectRoot `
    'PalSchema\translations\global\zoe_support_fire.json'
$koreanTextPath = Join-Path $projectRoot `
    'PalSchema\translations\ko\zoe_support_fire.json'
$activePaksRoot = Join-Path $GameRoot 'Pal\Content\Paks'
$activeLogicPak = Join-Path $activePaksRoot 'LogicMods\ZoeSupportFire.pak'
$canonicalNativePak = Join-Path $activePaksRoot `
    '~WorkshopMods\ZoeSupportFire\ZoeSupportFire_Native_P.pak'
$ue4ssModsFile = Join-Path $GameRoot 'Mods\NativeMods\UE4SS\Mods\mods.txt'
$palModSettings = Join-Path $GameRoot 'Mods\PalModSettings.ini'
$activePalSchemaRoot = Join-Path $GameRoot `
    'Mods\NativeMods\UE4SS\Mods\PalSchema\mods\ZoeSupportFire'

function Add-Failure {
    param([string]$Message)
    $failures.Add($Message)
    Write-Output "HELICOPTER_RELEASE FAIL $Message"
}

try {
    & (Join-Path $PSScriptRoot 'Test-PakCompatibility.ps1') `
        -LogicPak $sourceLogicPak -NativePak $sourceNativePak -UnrealPak $UnrealPak
} catch {
    Add-Failure "pak_compatibility_gate $($_.Exception.Message)"
}

function Get-UAssetImport {
    param($Document, [int]$PackageIndex)
    if ($PackageIndex -ge 0) {
        return $null
    }
    $arrayIndex = -$PackageIndex - 1
    $imports = @($Document.Imports)
    if ($arrayIndex -lt 0 -or $arrayIndex -ge $imports.Count) {
        return $null
    }
    return $imports[$arrayIndex]
}

function Get-PakListText {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        Add-Failure "missing_pak path=$Path"
        return ''
    }
    $output = @(& $UnrealPak $Path -List 2>&1)
    if ($LASTEXITCODE -ne 0) {
        Add-Failure "pak_list_failed path=$Path exit=$LASTEXITCODE"
        return ''
    }
    return $output -join "`n"
}

function Get-PakEntries {
    param([string]$ListText)
    return @(
        [regex]::Matches(
            $ListText,
            '(?m)^LogPakFile: Display: "(?<path>[^"]+)" offset:'
        ) | ForEach-Object { $_.Groups['path'].Value }
    )
}

function Assert-ExactPakEntries {
    param(
        [string]$Label,
        [string[]]$Expected,
        [string[]]$Actual
    )
    $duplicates = @(
        $Actual | Group-Object | Where-Object { $_.Count -ne 1 }
    )
    foreach ($duplicate in $duplicates) {
        Add-Failure "$Label duplicate_entry path=$($duplicate.Name) count=$($duplicate.Count)"
    }
    $difference = @(
        Compare-Object `
            -ReferenceObject @($Expected | Sort-Object -Unique) `
            -DifferenceObject @($Actual | Sort-Object -Unique)
    )
    foreach ($entry in $difference) {
        if ($entry.SideIndicator -eq '=>') {
            $kind = 'unexpected_entry'
        } else {
            $kind = 'missing_allowlisted_entry'
        }
        Add-Failure "$Label $kind path=$($entry.InputObject)"
    }
}

foreach ($required in @(
    $UnrealPak,
    $sourceLogicPak,
    $sourceNativePak,
    $mainLuaPath,
    $bootstrapPath,
    $deferredBootstrapPath,
    $runtimePath,
    $partnerDataPath,
    $lifecycleDispatcherPath,
    $assetWarmupLuaPath,
    $userConfigPath,
    $modOptionsBridgePath,
    $shotObserverPath,
    $missileSalvoPath,
    $voiceCatalogPath,
    $voiceDirectorPath,
    $assetWarmupSourcePath,
    $assetWarmupCookedUasset,
    $assetWarmupCookedUexp,
    $mountedMinigunProvenancePath,
    $missileSalvoSourceJson,
    $uassetWriter,
    $uassetMappings,
    $voiceWarmupProvenancePath,
    $voiceWarmupIntrospectionPath,
    $luaSource,
    $asyncRegistryPath,
    $apiPath,
    $palSchemaPath,
    $partnerParameterPath,
    $partnerTextPath,
    $humanParameterPath,
    $globalTextPath,
    $koreanTextPath
) + @($mountedMinigunVariants | ForEach-Object {
    @($_.UAsset, $_.UExp)
}) + $missileSalvoAssetFiles
) {
    if (-not (Test-Path -LiteralPath $required -PathType Leaf)) {
        Add-Failure "required_file_missing path=$required"
    }
}

if ((Test-Path -LiteralPath $missileSalvoSourceJson -PathType Leaf) -and
    (Test-Path -LiteralPath $missileSalvoUasset -PathType Leaf) -and
    (Test-Path -LiteralPath $missileSalvoUexp -PathType Leaf) -and
    (Test-Path -LiteralPath $uassetWriter -PathType Leaf) -and
    (Test-Path -LiteralPath $uassetMappings -PathType Leaf)) {
    # This is the exact single-pulse asset that completed repeated four-shot
    # live cycles in 0.2.39. Both serialization and bytecode shape are pinned:
    # one inherited OnPullTrigger call, no latent Delay node.
    $expectedMissileSalvoHashes = [ordered]@{
        SourceJson =
            'E3FDC96F05DA0A13F37B8662704324A82E9BA8436114FAE5AD0D3B3BDB8EC29F'
        UAsset =
            '6F625F51CCFEFB137ECF70D4F12E2758ED5F028103F59EB8D3A8E56006936289'
        UExp =
            'E2492BB67B44C7CEEFB5165FED4A072C9F92EFB35BEEBDBF18240D9DBB4FAC18'
    }
    $actualMissileSalvoHashes = [ordered]@{
        SourceJson = (Get-FileHash -LiteralPath $missileSalvoSourceJson `
            -Algorithm SHA256).Hash
        UAsset = (Get-FileHash -LiteralPath $missileSalvoUasset `
            -Algorithm SHA256).Hash
        UExp = (Get-FileHash -LiteralPath $missileSalvoUexp `
            -Algorithm SHA256).Hash
    }
    foreach ($artifact in $expectedMissileSalvoHashes.Keys) {
        if ($actualMissileSalvoHashes[$artifact] -ne
            $expectedMissileSalvoHashes[$artifact]) {
            Add-Failure "missile_salvo_single_pulse_hash_mismatch artifact=$artifact"
        }
    }
    $missileSalvoVerify = @(& $uassetWriter `
        verify-zsf-salvo-single-pulse `
        $missileSalvoUasset $uassetMappings 2>&1)
    if ($LASTEXITCODE -ne 0) {
        Add-Failure "missile_salvo_single_pulse_verify_failed output=$($missileSalvoVerify -join ' | ')"
    }
}

if ((Test-Path -LiteralPath $mountedMinigunProvenancePath -PathType Leaf) -and
    (Test-Path -LiteralPath $mountedMinigunUasset -PathType Leaf) -and
    (Test-Path -LiteralPath $mountedMinigunUexp -PathType Leaf)) {
    $mountedMinigunProvenance = Get-Content `
        -LiteralPath $mountedMinigunProvenancePath -Raw -Encoding UTF8 |
        ConvertFrom-Json
    $mountedMinigunPackage =
        '/Game/Mods/ZoeSupportFire/Helicopter/Weapons/' +
        'BP_ZSFMountedMinigunComponent'
    $mountedMinigunSourceBullet =
        '/Game/Pal/Blueprint/OilRig/Cannon/' +
        'BP_AAMachineGunBullet.BP_AAMachineGunBullet_C'
    $mountedMinigunBullet =
        '/Game/Pal/Blueprint/Weapon/Bullet/' +
        'BP_NormalBullet_NPC.BP_NormalBullet_NPC_C'
    if ($mountedMinigunProvenance.asset_path -ne $mountedMinigunPackage -or
        $mountedMinigunProvenance.source.bullet_class -ne
            $mountedMinigunSourceBullet -or
        $mountedMinigunProvenance.patch.manual_ubergraph_entry_dispatch -ne
            $false -or
        [int]$mountedMinigunProvenance.patch.removed_rep_offset_bytes_per_function -ne 2 -or
        [int]$mountedMinigunProvenance.patch.local_function_serial_size -ne 52 -or
        [int]$mountedMinigunProvenance.patch.local_function_extras_bytes -ne 8 -or
        $mountedMinigunProvenance.patch.timer_and_shoot_bullet_bytecode -ne
            'preserved' -or
        $mountedMinigunProvenance.patch.stats_source -ne
            'blueprint_class_default_object' -or
        $mountedMinigunProvenance.patch.damage_mode -ne
            'fixed_no_user_option' -or
        [int]$mountedMinigunProvenance.patch.fixed_damage -ne 48 -or
        [double]$mountedMinigunProvenance.patch.shoot_interval -ne 0.05 -or
        [double]$mountedMinigunProvenance.patch.bullet_speed -ne 30000.0 -or
        [double]$mountedMinigunProvenance.patch.bullet_angle -ne 5.0 -or
        $mountedMinigunProvenance.patch.bullet_class -ne
            $mountedMinigunBullet -or
        $mountedMinigunProvenance.patch.bullet_target_filter -ne
            'stock_npc_owner_faction_damage_path' -or
        $mountedMinigunProvenance.output.bullet_class -ne
            $mountedMinigunBullet) {
        Add-Failure 'mounted_minigun_provenance_contract_mismatch'
    }
    if (@($mountedMinigunProvenance.patch.damage_presets).Count -ne 0) {
        Add-Failure 'mounted_minigun_damage_presets_not_removed'
    }
    $provenanceOutputs = @($mountedMinigunProvenance.outputs)
    if ($provenanceOutputs.Count -ne $mountedMinigunVariants.Count) {
        Add-Failure 'mounted_minigun_variant_count_mismatch'
    }
    foreach ($variant in $mountedMinigunVariants) {
        $record = @($provenanceOutputs | Where-Object {
            [int]$_.damage -eq $variant.Damage
        })
        if ($record.Count -ne 1 -or
            $record[0].asset_path -ne $variant.PackagePath -or
            [double]$record[0].shoot_interval -ne 0.05 -or
            [double]$record[0].bullet_speed -ne 30000.0 -or
            [double]$record[0].bullet_angle -ne 5.0 -or
            $record[0].bullet_class -ne $mountedMinigunBullet) {
            Add-Failure "mounted_minigun_variant_provenance_mismatch damage=$($variant.Damage)"
            continue
        }
        $mountedUassetHash = (Get-FileHash -LiteralPath $variant.UAsset `
            -Algorithm SHA256).Hash
        $mountedUexpHash = (Get-FileHash -LiteralPath $variant.UExp `
            -Algorithm SHA256).Hash
        if ($mountedUassetHash -ne $record[0].uasset_sha256 -or
            $mountedUexpHash -ne $record[0].uexp_sha256) {
            Add-Failure "mounted_minigun_asset_hash_mismatch damage=$($variant.Damage)"
        }
        $mountedVerify = @(& $uassetWriter `
            verify-zsf-mounted-minigun-component `
            $variant.UAsset $uassetMappings $variant.PackagePath `
            $variant.AssetName 0.05 $variant.Damage 30000.0 5.0 2>&1)
        if ($LASTEXITCODE -ne 0) {
            Add-Failure ("mounted_minigun_asset_verification_failed damage={0} output={1}" -f `
                $variant.Damage, ($mountedVerify -join ' '))
        }
    }
}

$logicList = Get-PakListText $sourceLogicPak
foreach ($requiredEntry in @(
    'Mods/ZoeSupportFire/System/BP_ZSFAssetWarmup.uasset',
    'Mods/ZoeSupportFire/System/BP_ZSFAssetWarmup.uexp',
    'Mods/ZoeSupportFire/Helicopter/BP_ZSFHelicopterVisualProxy.uasset',
    'Mods/ZoeSupportFire/Helicopter/BP_ZSFHelicopterVisualProxy.uexp',
    'Mods/ZoeSupportFire/Helicopter/BP_ZoePartnerSkillParameterComponent.uasset',
    'Mods/ZoeSupportFire/Helicopter/BP_ZoePartnerSkillParameterComponent.uexp',
    'Mods/ZoeSupportFire/Helicopter/Textures/T_ZoeAttackHelicopter_B_pink.uasset',
    'Mods/ZoeSupportFire/Helicopter/Textures/T_ZoeAttackHelicopter_B_pink.ubulk',
    'Mods/ZoeSupportFire/Helicopter/Textures/T_ZoeAttackHelicopter_B_pink.uexp'
) + @($mountedMinigunVariants | ForEach-Object {
    @($_.PakUAsset, $_.PakUExp)
}) + $missileSalvoPakEntries) {
    if ($logicList -notmatch [regex]::Escape($requiredEntry)) {
        Add-Failure "logic_helicopter_asset_missing entry=$requiredEntry"
    }
}
foreach ($forbiddenLogicWeaponAsset in @(
    'Pal/Blueprint/Weapon/NPCWeapon/BP_AssaultRifle_NPC_GrassBoss.uasset',
    'Pal/Blueprint/Weapon/NPCWeapon/BP_AssaultRifle_NPC_GrassBoss.uexp',
    'Mods/ZoeSupportFire/Helicopter/Weapons/BP_ZSFHelicopterMachineGun.uasset',
    'Mods/ZoeSupportFire/Helicopter/Weapons/BP_ZSFHelicopterMachineGun.uexp',
    'Mods/ZoeSupportFire/Helicopter/Weapons/BP_ZSFMountedMinigunComponent_D'
)) {
    if ($logicList -match [regex]::Escape($forbiddenLogicWeaponAsset)) {
        Add-Failure "retired_or_global_weapon_asset_present entry=$forbiddenLogicWeaponAsset"
    }
}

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
$expectedLogicEntries = [System.Collections.Generic.List[string]]::new()
$motorcycleLogicEntries = @(
    'Mods/ZoeSupportFire/Motorcycle/BP_ZSFMotorcycleVisualProxy.uasset',
    'Mods/ZoeSupportFire/Motorcycle/BP_ZSFMotorcycleVisualProxy.uexp',
    'Mods/ZoeSupportFire/Motorcycle/Meshes/body_1_pack.uasset',
    'Mods/ZoeSupportFire/Motorcycle/Meshes/body_1_pack.uexp',
    'Mods/ZoeSupportFire/Motorcycle/Meshes/body_2.uasset',
    'Mods/ZoeSupportFire/Motorcycle/Meshes/body_2.uexp',
    'Mods/ZoeSupportFire/Motorcycle/Meshes/SK_RSG_Bike.uasset',
    'Mods/ZoeSupportFire/Motorcycle/Meshes/SK_RSG_Bike.uexp',
    'Mods/ZoeSupportFire/Motorcycle/Meshes/SK_RSG_Bike.ubulk',
    'Mods/ZoeSupportFire/Motorcycle/Meshes/SK_RSG_Bike_SK_rsg_LastGuns_bike_Back_Wheel.uasset',
    'Mods/ZoeSupportFire/Motorcycle/Meshes/SK_RSG_Bike_SK_rsg_LastGuns_bike_Back_Wheel.uexp',
    'Mods/ZoeSupportFire/Motorcycle/Meshes/SK_RSG_Bike_SK_rsg_LastGuns_bike_Back_Wheel.ubulk',
    'Mods/ZoeSupportFire/Motorcycle/Meshes/SK_RSG_Bike_SK_rsg_LastGuns_bike_Front_Wheel.uasset',
    'Mods/ZoeSupportFire/Motorcycle/Meshes/SK_RSG_Bike_SK_rsg_LastGuns_bike_Front_Wheel.uexp',
    'Mods/ZoeSupportFire/Motorcycle/Meshes/SK_RSG_Bike_SK_rsg_LastGuns_bike_Front_Wheel.ubulk',
    'Mods/ZoeSupportFire/Motorcycle/Meshes/SK_RSG_Bike_SK_rsg_LastGuns_depreciation_01.uasset',
    'Mods/ZoeSupportFire/Motorcycle/Meshes/SK_RSG_Bike_SK_rsg_LastGuns_depreciation_01.uexp',
    'Mods/ZoeSupportFire/Motorcycle/Meshes/SK_RSG_Bike_SK_rsg_LastGuns_depreciation_01.ubulk',
    'Mods/ZoeSupportFire/Motorcycle/Meshes/SK_RSG_Bike_SK_rsg_LastGuns_rudder_01.uasset',
    'Mods/ZoeSupportFire/Motorcycle/Meshes/SK_RSG_Bike_SK_rsg_LastGuns_rudder_01.uexp',
    'Mods/ZoeSupportFire/Motorcycle/Meshes/SK_RSG_Bike_SK_rsg_LastGuns_rudder_01.ubulk'
)
$motorcycleTexturePackages = @(
    'Textures/T_ZSFMoto_Body01_AO/SK_RSG_Bike_Body_01_Clean_AO',
    'Textures/T_ZSFMoto_Body01_BC/SK_RSG_Bike_Body_01_Clean_BC',
    'Textures/T_ZSFMoto_Body01_M/SK_RSG_Bike_Body_01_Clean_M',
    'Textures/T_ZSFMoto_Body01_N/SK_RSG_Bike_Body_01_Clean_N',
    'Textures/T_ZSFMoto_Body01_R/SK_RSG_Bike_Body_01_Clean_R',
    'Textures/T_ZSFMoto_Body02_AO/SK_RSG_Bike_Body_02_Clean_AO',
    'Textures/T_ZSFMoto_Body02_BC/SK_RSG_Bike_Body_02_Clean_BC',
    'Textures/T_ZSFMoto_Body02_M/SK_RSG_Bike_Body_02_Clean_M',
    'Textures/T_ZSFMoto_Body02_N/SK_RSG_Bike_Body_02_Clean_N',
    'Textures/T_ZSFMoto_Body02_R/SK_RSG_Bike_Body_02_Clean_R'
)
foreach ($texturePackage in $motorcycleTexturePackages) {
    foreach ($extension in @('uasset', 'uexp', 'ubulk')) {
        $motorcycleLogicEntries +=
            "Mods/ZoeSupportFire/Motorcycle/$texturePackage.$extension"
    }
}
foreach ($entry in @(
    'Mods/ZoeSupportFire/Helicopter/BP_ZoePartnerSkillParameterComponent.uasset',
    'Mods/ZoeSupportFire/Helicopter/BP_ZoePartnerSkillParameterComponent.uexp',
    'Mods/ZoeSupportFire/Helicopter/BP_ZSFHelicopterVisualProxy.uasset',
    'Mods/ZoeSupportFire/Helicopter/BP_ZSFHelicopterVisualProxy.uexp',
    'Mods/ZoeSupportFire/Helicopter/Textures/T_ZoeAttackHelicopter_B_pink.uasset',
    'Mods/ZoeSupportFire/Helicopter/Textures/T_ZoeAttackHelicopter_B_pink.ubulk',
    'Mods/ZoeSupportFire/Helicopter/Textures/T_ZoeAttackHelicopter_B_pink.uexp',
    'Mods/ZoeSupportFire/Helicopter/Weapons/BP_ZSFMountedMinigunComponent.uasset',
    'Mods/ZoeSupportFire/Helicopter/Weapons/BP_ZSFMountedMinigunComponent.uexp',
    'Mods/ZoeSupportFire/Animation/AM_ZoeSalvoDraw.uasset',
    'Mods/ZoeSupportFire/Animation/AM_ZoeSalvoDraw.uexp',
    'Mods/ZoeSupportFire/Animation/AM_ZoeSalvoFire.uasset',
    'Mods/ZoeSupportFire/Animation/AM_ZoeSalvoFire.uexp',
    'Mods/ZoeSupportFire/Animation/AM_ZoeSalvoStow.uasset',
    'Mods/ZoeSupportFire/Animation/AM_ZoeSalvoStow.uexp',
    'Mods/ZoeSupportFire/Animation/AM_ZoeSalvoHold.uasset',
    'Mods/ZoeSupportFire/Animation/AM_ZoeSalvoHold.uexp',
    'Mods/ZoeSupportFire/Animation/AM_ZoeSalvoHoldFull.uasset',
    'Mods/ZoeSupportFire/Animation/AM_ZoeSalvoHoldFull.uexp',
    'Mods/ZoeSupportFire/Animation/AM_ZoeSalvoPump.uasset',
    'Mods/ZoeSupportFire/Animation/AM_ZoeSalvoPump.uexp',
    'Mods/ZoeSupportFire/Animation/AM_ZoeSalvoFireFull.uasset',
    'Mods/ZoeSupportFire/Animation/AM_ZoeSalvoFireFull.uexp',
    'Mods/ZoeSupportFire/ModActor.uasset',
    'Mods/ZoeSupportFire/ModActor.uexp',
    'Mods/ZoeSupportFire/System/BP_ZSFAssetWarmup.uasset',
    'Mods/ZoeSupportFire/System/BP_ZSFAssetWarmup.uexp',
    'Mods/ZoeSupportFire/Voice/SA_ZoeVoice.uasset',
    'Mods/ZoeSupportFire/Voice/SA_ZoeVoice.uexp',
    'Mods/ZoeSupportFire/Weapons/ZoeExplosions/Blueprints/BP_ZoeWazaExplosion.uasset',
    'Mods/ZoeSupportFire/Weapons/ZoeExplosions/Blueprints/BP_ZoeWazaExplosion.uexp',
    'Mods/ZoeSupportFire/Weapons/ZoeMultiGuidedMissileLauncher/Blueprints/BP_ZoeMultiGuidedMissileLauncher_NPC.uasset',
    'Mods/ZoeSupportFire/Weapons/ZoeMultiGuidedMissileLauncher/Blueprints/BP_ZoeMultiGuidedMissileLauncher_NPC.uexp',
    'Mods/ZoeSupportFire/Weapons/ZoeMultiGuidedMissileLauncher/Blueprints/BP_ZoeMultiGuidedMissileLauncher_Salvo_NPC.uasset',
    'Mods/ZoeSupportFire/Weapons/ZoeMultiGuidedMissileLauncher/Blueprints/BP_ZoeMultiGuidedMissileLauncher_Salvo_NPC.uexp',
    'Mods/ZoeSupportFire/Weapons/ZoeMultiGuidedMissileLauncher/Blueprints/BP_ZoeMultiGuidedMissileProjectile.uasset',
    'Mods/ZoeSupportFire/Weapons/ZoeMultiGuidedMissileLauncher/Blueprints/BP_ZoeMultiGuidedMissileProjectile.uexp',
    'Mods/ZoeSupportFire/Weapons/ZoeMultiGuidedMissileLauncher/Materials/MI_ZoeMultiGuidedMissileLauncher.uasset',
    'Mods/ZoeSupportFire/Weapons/ZoeMultiGuidedMissileLauncher/Materials/MI_ZoeMultiGuidedMissileLauncher.uexp',
    'Mods/ZoeSupportFire/Weapons/ZoeMultiGuidedMissileLauncher/Textures/T_ZoeMultiGuidedMissileLauncher_B.uasset',
    'Mods/ZoeSupportFire/Weapons/ZoeMultiGuidedMissileLauncher/Textures/T_ZoeMultiGuidedMissileLauncher_B.uexp',
    'Mods/ZoeSupportFire/Weapons/ZoePinkFragGrenade/Blueprints/BP_ZoePinkFragGrenade.uasset',
    'Mods/ZoeSupportFire/Weapons/ZoePinkFragGrenade/Blueprints/BP_ZoePinkFragGrenade.uexp',
    'Mods/ZoeSupportFire/Weapons/ZoePinkFragGrenade/Blueprints/BP_ZoePinkFragGrenade_NPC.uasset',
    'Mods/ZoeSupportFire/Weapons/ZoePinkFragGrenade/Blueprints/BP_ZoePinkFragGrenade_NPC.uexp',
    'Mods/ZoeSupportFire/Weapons/ZoePinkFragGrenade/Blueprints/BP_ZoePinkFragGrenadeWeapon_NPC.uasset',
    'Mods/ZoeSupportFire/Weapons/ZoePinkFragGrenade/Blueprints/BP_ZoePinkFragGrenadeWeapon_NPC.uexp',
    'Mods/ZoeSupportFire/Weapons/ZoePinkFragGrenade/Materials/MI_ZoePinkFragGrenade.uasset',
    'Mods/ZoeSupportFire/Weapons/ZoePinkFragGrenade/Materials/MI_ZoePinkFragGrenade.uexp',
    'Mods/ZoeSupportFire/Weapons/ZoePinkFragGrenade/Meshes/SM_ZoePinkFragGrenade.uasset',
    'Mods/ZoeSupportFire/Weapons/ZoePinkFragGrenade/Meshes/SM_ZoePinkFragGrenade.ubulk',
    'Mods/ZoeSupportFire/Weapons/ZoePinkFragGrenade/Meshes/SM_ZoePinkFragGrenade.uexp',
    'Mods/ZoeSupportFire/Weapons/ZoePinkFragGrenade/Textures/T_ZoePinkFragGrenade_D.uasset',
    'Mods/ZoeSupportFire/Weapons/ZoePinkFragGrenade/Textures/T_ZoePinkFragGrenade_D.ubulk',
    'Mods/ZoeSupportFire/Weapons/ZoePinkFragGrenade/Textures/T_ZoePinkFragGrenade_D.uexp',
    'Mods/ZoeSupportFire/AI/BP_ZoeNPCAIWeaponHandle.uasset',
    'Mods/ZoeSupportFire/AI/BP_ZoeNPCAIWeaponHandle.uexp'
)) {
    $expectedLogicEntries.Add($entry)
}
foreach ($variant in $mountedMinigunVariants) {
    if ($variant.Damage -ne 48) {
        $expectedLogicEntries.Add($variant.PakUAsset)
        $expectedLogicEntries.Add($variant.PakUExp)
    }
}
foreach ($entry in $motorcycleLogicEntries) {
    if ($logicList -match [regex]::Escape($entry)) {
        Add-Failure "logic_motorcycle_asset_leaked entry=$entry"
    }
}
foreach ($lineId in $voiceLineIds) {
    foreach ($extension in @('uasset', 'uexp', 'ubulk')) {
        $expectedLogicEntries.Add(
            "Mods/ZoeSupportFire/Voice/Lines/SW_Zoe_$lineId.$extension"
        )
    }
}
Assert-ExactPakEntries `
    -Label 'logic_pak_allowlist' `
    -Expected @($expectedLogicEntries) `
    -Actual @(Get-PakEntries $logicList)
$warmupBytes = [System.IO.File]::ReadAllBytes($assetWarmupSourcePath)
$warmupAscii = [System.Text.Encoding]::ASCII.GetString($warmupBytes)
$warmupVoiceIds = @(
    [regex]::Matches($warmupAscii, 'SW_Zoe_[A-Za-z0-9_]+') |
        ForEach-Object { $_.Value } |
        Sort-Object -Unique
)
if ($warmupVoiceIds.Count -ne $voiceLineIds.Count) {
    Add-Failure ("asset_warmup_voice_count_mismatch expected={0} actual={1}" -f `
        $voiceLineIds.Count, $warmupVoiceIds.Count)
}
foreach ($lineId in $voiceLineIds) {
    $warmupId = "SW_Zoe_$lineId"
    if ($warmupVoiceIds -notcontains $warmupId) {
        Add-Failure "asset_warmup_voice_reference_missing id=$warmupId"
    }
}
$voiceWarmupIntrospection = Get-Content `
    -LiteralPath $voiceWarmupIntrospectionPath -Raw -Encoding UTF8 |
    ConvertFrom-Json
try {
    & (Join-Path $PSScriptRoot 'Test-HelicopterPrefetch.ps1') `
        -LogicPak $sourceLogicPak -UnrealPak $UnrealPak | Write-Verbose
} catch {
    Add-Failure "asset_warmup_prefetch_contract_failed $_"
}
if ($voiceWarmupIntrospection.catalog.total_assets -ne 55 `
    -or $voiceWarmupIntrospection.staggered.delay_nodes -ne 23 `
    -or $voiceWarmupIntrospection.staggered.tick_nodes -ne 0 `
    -or @($voiceWarmupIntrospection.staggered.batch_sizes).Count -ne 23) {
    Add-Failure 'asset_warmup_staggered_contract_mismatch'
}
foreach ($lineId in $voiceLineIds) {
    foreach ($extension in @('uasset', 'uexp', 'ubulk')) {
        $entry = 'Mods/ZoeSupportFire/Voice/Lines/SW_Zoe_{0}.{1}' -f `
            $lineId, $extension
        if ($logicList -notmatch [regex]::Escape($entry)) {
            Add-Failure "logic_voice_asset_missing entry=$entry"
        }
    }
}
foreach ($entry in @(
    'Mods/ZoeSupportFire/Voice/SA_ZoeVoice.uasset',
    'Mods/ZoeSupportFire/Voice/SA_ZoeVoice.uexp'
)) {
    if ($logicList -notmatch [regex]::Escape($entry)) {
        Add-Failure "logic_voice_attenuation_missing entry=$entry"
    }
}
foreach ($forbidden in @(
    'BP_ZSFZoeRideCharacter',
    'BP_ZSFZoeRideMarker',
    'BP_ZSFZoeRideShooter',
    'BP_ZSFZoeRideShooterAnime',
    'BP_ZSFZoeUniqueRideWeapon',
    'BP_ZSFHelicopterFlightController',
    'IA_ZSF',
    'IMC_ZSF',
    'RuntimeHelicopter',
    'InputSubsystemRef'
)) {
    if ($logicList -match [regex]::Escape($forbidden)) {
        Add-Failure "retired_logic_asset_present token=$forbidden"
    }
}

$nativeList = Get-PakListText $sourceNativePak
if ($nativeList -notmatch '(?m)^LogPakFile: Display: 2 files \(') {
    Add-Failure 'native_pak_file_count_not_two'
}
$expectedNativeEntries = @(foreach ($extension in @('uasset', 'uexp')) {
    "$PartnerIconAssetPath.$extension"
})
Assert-ExactPakEntries `
    -Label 'native_pak_allowlist' `
    -Expected $expectedNativeEntries `
    -Actual @(Get-PakEntries $nativeList)
foreach ($forbidden in @(
    'BP_NPC_GrassBoss.',
    'RideMarker',
    'HelicopterFlightController',
    'HelicopterVisualProxy',
    'IA_ZSF',
    'IMC_ZSF',
    'DT_PartnerSkill'
)) {
    if ($nativeList -match [regex]::Escape($forbidden)) {
        Add-Failure "native_forbidden_entry_present token=$forbidden"
    }
}

# PalSchema creates runtime weapon objects directly. Their AttackValue field
# differs from the retired stock DataTable's PhysicalAttackValue column.
foreach ($itemContract in @(
    @{
        File = 'zoe_multi_guided_missile_launcher.json'
        Id = 'ZoeMultiGuidedMissileLauncher_NPC'
        Attack = 1600; Magazine = 8
        Actor = '/Game/Mods/ZoeSupportFire/Weapons/ZoeMultiGuidedMissileLauncher/Blueprints/BP_ZoeMultiGuidedMissileLauncher_Salvo_NPC.BP_ZoeMultiGuidedMissileLauncher_Salvo_NPC'
    },
    @{
        File = 'zoe_assault_rifle.json'
        Id = 'ZoeAssaultRifle_NPC'
        Attack = 280; Magazine = 15
        Actor = '/Game/Pal/Blueprint/Weapon/NPCWeapon/BP_AssaultRifle_NPC_GrassBoss.BP_AssaultRifle_NPC_GrassBoss'
    }
)) {
    $itemDefinition = Get-Content -Raw -Encoding UTF8 (
        Join-Path $projectRoot ('PalSchema\items\' + $itemContract.File)
    ) | ConvertFrom-Json
    $itemRow = $itemDefinition.($itemContract.Id)
    if ($null -eq $itemRow -or $itemRow.Type -ne 'Weapon' -or
        $itemRow.AttackValue -ne $itemContract.Attack -or
        $itemRow.MagazineSize -ne $itemContract.Magazine -or
        $itemRow.actorClass -cne $itemContract.Actor) {
        Add-Failure "palschema_weapon_registration_mismatch item=$($itemContract.Id)"
    }
    if ($itemContract.Id -eq 'ZoeMultiGuidedMissileLauncher_NPC' -and
        $itemRow.bLegalInGame -ne $false) {
        Add-Failure 'palschema_launcher_npc_legal_flag_mismatch'
    }
}
# Former raw and translation files remain as empty update stubs. The scoped
# Lua text getters and post-world partner data registration have behavioral
# tests below; neither may depend on startup PalSchema table registration.
if (Test-Path -LiteralPath $retiredMachineGunItemPath -PathType Leaf) {
    Add-Failure 'retired_palschema_helicopter_machinegun_item_present'
}
if (Test-Path -LiteralPath $retiredZoeRideClassPath -PathType Leaf) {
    Add-Failure 'retired_palschema_zoe_ride_redirect_present'
}
try {
    & (Join-Path $PSScriptRoot 'Test-PartnerTextRoute.ps1') `
        -PalSchemaRoot (Join-Path $projectRoot 'PalSchema')
} catch {
    Add-Failure "partner_text_route_invalid error=$($_.Exception.Message)"
}
$luaText = Get-Content -Raw -Encoding UTF8 $luaSource
foreach ($requiredMachineGunToken in @(
    'MACHINEGUN_FIXED_DAMAGE = 48',
    '/Game/Mods/ZoeSupportFire/Helicopter/Weapons/',
    '/Script/Engine.StaticMeshComponent',
    '/Game/Pal/Blueprint/Character/Machine/CombatHeli/TestMesh/CombatHeli_HeliMG.CombatHeli_HeliMG',
    'HELICOPTER_MACHINE_GUN_MUZZLE_SOCKET = "Socket_Muzzle"',
    'HELICOPTER_MACHINE_GUN_MUZZLE_LOCAL_OFFSET',
    '346.2220925094973',
    '"SetStaticMesh"',
    '"DoesSocketExist"',
    'function HelicopterService:verify_machinegun_muzzle_socket',
    'function HelicopterService:ensure_mounted_machinegun_component',
    'function HelicopterService:update_mounted_machinegun_input',
    'function HelicopterService:update_mounted_machinegun_aim',
    'function HelicopterService:camera_rotation',
    'function HelicopterService:trace_machinegun_aim_point',
    'function HelicopterService:start_mounted_machinegun_fire_loop',
    'function HelicopterService:run_mounted_machinegun_fire_step',
    'function HelicopterService:run_mounted_machinegun_due_steps',
    'function HelicopterService:latch_mounted_machinegun_fire_fault',
    'function HelicopterService:read_mounted_machinegun_shot_count',
    'function HelicopterService:observe_mounted_machinegun_cadence',
    'function HelicopterService:component_local_location',
    'function HelicopterService:machinegun_guide_location',
    'function HelicopterService:current_rocket_muzzle',
    'function HelicopterService:advance_rocket_muzzle',
    'function HelicopterService:stop_mounted_machinegun_fire',
    'function HelicopterService:queue_mounted_machinegun_shot',
    '"AddComponentByClass"',
    'component:SetGunMesh(aim_mesh)',
    'component:ReleaseTrigger()',
    'MACHINEGUN_FIRE_KEY',
    'MACHINEGUN_FIRE_POLL_MS = 20',
    'MACHINEGUN_FIRE_CATCHUP_LIMIT = 2',
    'self.ue:method(component, "ShootBullet", nil)',
    'mod_local_blueprint_shootbullet_loop',
    'MACHINEGUN_FIRE_INPUT_ACTIONS = { "WeaponUse" }',
    '"GetActionMappingByName"',
    'function HelicopterService:refresh_mounted_machinegun_fire_mapping',
    'function HelicopterService:mounted_machinegun_fire_input_down',
    'mapped_weapon_use_release',
    'machinegun_shoot_interval = 0.05',
    'bonus_rocket_trial_interval = 0.1',
    'helicopter_machinegun_dispatch_cadence_observed',
    'blueprint_cdo_fixed',
    'machinegun_damage_option = "removed"',
    'machinegun_bullet_speed = 30000.0',
    'machinegun_bullet_angle = 5.0',
    'manager:GetCameraRotation()',
    'system:LineTraceSingle(',
    'camera_visibility_trace_hit',
    'local aim_ready = self:update_mounted_machinegun_aim()',
    'CombatHeli_Gun_GEN_VARIABLE',
    '240.5333727394957',
    '59.38558602521957',
    'Mzl1_L',
    'Mzl1_R',
    'component_unlimited_no_magazine',
    'ground_weapon_equipment_preserved = true',
    'ZSFHelicopterMountedBaseWeapon',
    'function HelicopterService:quiesce_zoe_shooter_trigger',
    'function HelicopterService:quiesce_all_zoe_shooter_triggers',
    'shooter:ChangeIsShooting(false, false)',
    'landing_assist_ai_restore',
    'helicopter_post_dismount_idle_shooter_reset',
    'function HelicopterService:refresh_mounted_zoe_shoot_block',
    'function HelicopterService:release_mounted_zoe_shoot_blocks',
    'AKE_GatlingGun_MiniGun_ShotLoop',
    'AKE_GatlingGun_MiniGun_ShotEnd',
    'bonus_rocket_chance = 0.10'
)) {
    if ($luaText -notmatch [regex]::Escape($requiredMachineGunToken)) {
        Add-Failure "mounted_machinegun_contract_missing token=$requiredMachineGunToken"
    }
}
$zoeShooterQuiesceMatch = [regex]::Match(
    $luaText,
    '(?s)function HelicopterService:quiesce_zoe_shooter_trigger\b' +
        '(.*?)\r?\nend'
)
if (-not $zoeShooterQuiesceMatch.Success -or
    $zoeShooterQuiesceMatch.Groups[1].Value -notmatch
        'shooter:ReleaseTrigger\s*\(\s*\)' -or
    $zoeShooterQuiesceMatch.Groups[1].Value -notmatch
        'shooter:ChangeIsShooting\s*\(\s*false\s*,\s*false\s*\)') {
    Add-Failure 'zoe_shooter_trigger_pair_missing'
}
foreach ($forbiddenMachineGunToken in @(
    'ExecuteUbergraph_BP_CombatHeliRpidWeaponComponent',
    'HELICOPTER_RAPID_WEAPON_PULL_ENTRY',
    'HELICOPTER_RAPID_WEAPON_RELEASE_ENTRY',
    'local_ubergraph_181_stock_timer',
    'mod_local_blueprint_stock_timer',
    'MACHINEGUN_DAMAGE_VARIANTS',
    '%s_D%03d',
    'mounted_machinegun_variant_damage',
    'blueprint_cdo_damage_variant',
    'values.machinegun_damage',
    'self:key_down("LeftMouseButton")'
)) {
    if ($luaText -match [regex]::Escape($forbiddenMachineGunToken)) {
        Add-Failure "unsafe_machinegun_ubergraph_dispatch_present token=$forbiddenMachineGunToken"
    }
}
if ($luaText -match [regex]::Escape('ReloadWeaponImmediate_ToServer')) {
    Add-Failure 'mounted_machinegun_reload_path_present'
}
foreach ($forbiddenMachineGunPattern in @(
    'component:PullTrigger\s*\(',
    'self\.ue:method\(component,\s*["'']PullTrigger["'']',
    'self:boarding_machinegun_ready\s*\(',
    'self:restore_ground_rifle_from_machinegun\s*\(',
    'get_property\s*\(\s*weapon\s*,\s*["'']ownWeaponDynamicData["'']',
    '\.ownWeaponDynamicData\s*=',
    '\.RemainingBullets\s*=',
    'Const_WeaponDamage\s*=',
    'Const_ShootInterval\s*=',
    'Const_BulletSpeed\s*=',
    'Const_BulletAngle\s*='
)) {
    if ($luaText -match $forbiddenMachineGunPattern) {
        Add-Failure "mounted_machinegun_dynamic_ammo_path_present pattern=$forbiddenMachineGunPattern"
    }
}
$asyncRegistryText = Get-Content -Raw -Encoding UTF8 $asyncRegistryPath
$apiText = Get-Content -Raw -Encoding UTF8 $apiPath
$mainLuaText = Get-Content -Raw -Encoding UTF8 $mainLuaPath
$bootstrapText = Get-Content -Raw -Encoding UTF8 $bootstrapPath
$deferredBootstrapText = Get-Content -Raw -Encoding UTF8 `
    $deferredBootstrapPath
$runtimeText = Get-Content -Raw -Encoding UTF8 $runtimePath
$lifecycleDispatcherText = Get-Content -Raw -Encoding UTF8 `
    $lifecycleDispatcherPath
$assetWarmupLuaText = Get-Content -Raw -Encoding UTF8 $assetWarmupLuaPath
$userConfigText = Get-Content -Raw -Encoding UTF8 $userConfigPath
$modOptionsBridgeText = Get-Content -Raw -Encoding UTF8 $modOptionsBridgePath
$shotObserverText = Get-Content -Raw -Encoding UTF8 $shotObserverPath
$missileSalvoText = Get-Content -Raw -Encoding UTF8 $missileSalvoPath
$voiceCatalogText = Get-Content -Raw -Encoding UTF8 $voiceCatalogPath
$voiceDirectorText = Get-Content -Raw -Encoding UTF8 $voiceDirectorPath
$voiceProductionText = $voiceCatalogText + "`n" + $voiceDirectorText +
    "`n" + $bootstrapText + "`n" + $runtimeText

foreach ($requiredWarmupToken in @(
    'local PLAYABLE_WORLD_CLASS_NAME = "PalGameStateInGame"',
    'local START_KEY = "zsf_asset_warmup_start"',
    'local START_RETRY_INTERVAL_MS = 250',
    'local START_FAST_RETRY_LIMIT = 20',
    'local START_FALLBACK_INTERVAL_MS = 1000',
    'local START_FALLBACK_RETRY_LIMIT = 120',
    'local START_PRE_WORLD_INTERVAL_MS = 5000',
    'local START_PRE_WORLD_RETRY_LIMIT = 24',
    'function AssetWarmup:wake(reason)',
    'function AssetWarmup:attempt_start(expected_world_generation)',
    'function AssetWarmup:enter_discovery_dormant()',
    '"asset_warmup_world_discovery_dormant"',
    'return self:schedule_start(0, reason or "unspecified")',
    'expected_world_generation ~= self.world_generation'
)) {
    if ($assetWarmupLuaText -notmatch [regex]::Escape($requiredWarmupToken)) {
        Add-Failure "asset_warmup_lifecycle_contract_missing token=$requiredWarmupToken"
    }
}
foreach ($requiredRuntimeWarmupToken in @(
    'function root:wake_asset_warmup(reason)',
    '"asset_warmup_wake_dispatch"',
    '"asset_warmup_wake_exception"',
    'self.asset_warmup.discovery_dormant ~= true',
    'local warmup = self:wake_asset_warmup(reason or "world_resume")',
    'local warmup = root:wake_asset_warmup("lua_startup")'
)) {
    if (($runtimeText + "`n" + $bootstrapText) -notmatch
        [regex]::Escape($requiredRuntimeWarmupToken)) {
        Add-Failure "asset_warmup_runtime_contract_missing token=$requiredRuntimeWarmupToken"
    }
}
foreach ($requiredMapRetirementToken in @(
    'map_retirement_active = false',
    'map_retirement_epoch = nil',
    'function root:with_map_retirement(callback)',
    'self.map_retirement_epoch = self.map_transition_serial',
    'return self:clear_world_services("load_map_pre")'
)) {
    if ($runtimeText -notmatch [regex]::Escape($requiredMapRetirementToken)) {
        Add-Failure "map_retirement_contract_missing token=$requiredMapRetirementToken"
    }
}
foreach ($requiredPartyRosterRecoveryToken in @(
    '/Script/Pal.PalOtomoHolderComponentBase:OnUpdateSlot',
    'local LIFECYCLE_RECOVERY_SCAN_BUDGET = 2',
    'local ROSTER_RECOVERY_SCAN_BUDGET = 3',
    'function LifecycleDispatcher:on_roster_after()',
    'self:wake_recovery(ROSTER_ROUTE, ROSTER_RECOVERY_SCAN_BUDGET)',
    'return self.registered == true and self.roster_registered == true'
)) {
    if ($lifecycleDispatcherText -notmatch
        [regex]::Escape($requiredPartyRosterRecoveryToken)) {
        Add-Failure "party_roster_recovery_contract_missing token=$requiredPartyRosterRecoveryToken"
    }
}
foreach ($requiredPartyRosterThrottleToken in @(
    'function root:wake_party_roster_recovery(reason, scan_budget)',
    '"party_roster_wake_coalesced"',
    'party_last_scan_at',
    'party_observation_in_progress'
)) {
    if ($runtimeText -notmatch
        [regex]::Escape($requiredPartyRosterThrottleToken)) {
        Add-Failure "party_roster_throttle_contract_missing token=$requiredPartyRosterThrottleToken"
    }
}
foreach ($requiredDeferredBootstrapToken in @(
    'local DEFAULT_DELAY_MS = 100',
    'environment.ExecuteInGameThreadWithDelay',
    'environment.RegisterLoadMapPostHook'
)) {
    if ($deferredBootstrapText -notmatch
        [regex]::Escape($requiredDeferredBootstrapToken)) {
        Add-Failure "deferred_bootstrap_contract_missing token=$requiredDeferredBootstrapToken"
    }
}
foreach ($retiredWarmupCoupling in @(
    'warmup_context',
    'asset_warmup_service:observe('
)) {
    if ($runtimeText -match [regex]::Escape($retiredWarmupCoupling)) {
        Add-Failure "asset_warmup_party_coupling_present token=$retiredWarmupCoupling"
    }
}
if ($voiceCatalogText -notmatch (
    '(?m)^Catalog\.expected_line_count\s*=\s*' +
    [regex]::Escape([string]$voiceLineIds.Count) + '\s*$'
)) {
    Add-Failure "voice_catalog_expected_count_mismatch expected=$($voiceLineIds.Count)"
}
foreach ($requiredVoiceToken in @(
    '/Script/Pal.PalRegionAreaTriggerBase:OnOverlap',
    'Tower_Grass',
    'Tower_Forest',
    'Preserve_001',
    'Oilrig_001',
    'Oilrig_002',
    'Oilrig_003',
    'region_interruptions',
    'is_zoe_voice_available',
    'voice_event_only',
    'DISABLED_EVENT_ONLY',
    'schedule_voice_observation(0, true)',
    'helicopter_boarding_04'
)) {
    if ($voiceProductionText -notmatch [regex]::Escape($requiredVoiceToken)) {
        Add-Failure "voice_finish_detail_missing token=$requiredVoiceToken"
    }
}
foreach ($retiredVoiceToken in @(
    'map_to_world',
    'observe_zones',
    'read_world_context',
    'world_signature',
    'zone_state'
)) {
    if ($voiceProductionText -match [regex]::Escape($retiredVoiceToken)) {
        Add-Failure "retired_voice_region_polling_present token=$retiredVoiceToken"
    }
}
foreach ($enabledFlag in @(
    'asset_warmup_enabled',
    'dodge_counter_enabled',
    'helicopter_enabled',
    'voice_enabled',
    'missile_salvo_enabled'
)) {
    if ($mainLuaText -notmatch (
        '(?m)^\s*' + [regex]::Escape($enabledFlag) + '\s*=\s*true,\s*$'
    )) {
        Add-Failure "full_system_feature_not_enabled flag=$enabledFlag"
    }
}
foreach ($releaseSharedSource in @(
        [pscustomobject]@{ Path = $mainLuaPath; Text = $mainLuaText },
        [pscustomobject]@{ Path = $bootstrapPath; Text = $bootstrapText },
        [pscustomobject]@{ Path = $runtimePath; Text = $runtimeText },
        [pscustomobject]@{ Path = $userConfigPath; Text = $userConfigText },
        [pscustomobject]@{
            Path = $modOptionsBridgePath
            Text = $modOptionsBridgeText
        },
        [pscustomobject]@{ Path = $shotObserverPath; Text = $shotObserverText }
    )) {
    if ($releaseSharedSource.Text -match
        '(?i)motorcycle|motorbike|bike|moto|\uC624\uD1A0\uBC14\uC774|\u30D0\u30A4\u30AF|\u6469\u6258\u8F66|\u041C\u043E\u0442\u043E\u0446\u0438\u043A\u043B') {
        Add-Failure "release_shared_excluded_feature_marker path=$($releaseSharedSource.Path)"
    }
}
foreach ($entrypointOption in @(
    'diagnostics_enabled\s*=\s*false',
    'glider_probe_enabled\s*=\s*false',
    'party_roster_hook_enabled\s*=\s*false',
    'party_watchdog_profile\s*=\s*"CONTROL"',
    'log_level\s*=\s*"WARN"'
)) {
    if ([regex]::Matches($mainLuaText,
        ('(?m)^\s*' + $entrypointOption + ',\s*$')).Count -ne 1) {
        Add-Failure "slot_safe_production_option_invalid option=$entrypointOption"
    }
}
if ($mainLuaText -match
    '(?m)^\s*voice_event_only\s*=\s*true,\s*$') {
    Add-Failure 'voice_event_only_production_mode_enabled'
}
if ($mainLuaText -notmatch
    '(?m)^\s*dodge_applicability_fallback_enabled\s*=\s*false,\s*$') {
    Add-Failure 'unsafe_dodge_lua_fallback_not_disabled'
}
$productionRuntimeText = $mainLuaText + "`n" + $bootstrapText + "`n" +
    $runtimeText + "`n" + $missileSalvoText
foreach ($retiredMissileToken in @(
    'zsf.combat.missile_action',
    'missile_action_service',
    'missile_action_enabled',
    'missile_auto_enabled',
    'missile_manual_enabled',
    'ZOE_MANUAL_MISSILE_SWAP',
    'ZOE_AUTOMATIC_15S_MISSILE_SWAP',
    'zsf.combat.weapon_director',
    'zsf.combat.weapon_preparation',
    'zsf.combat.weapon_action',
    'weapon_director_service',
    'weapon_preparation_enabled',
    'weapon_director_enabled'
)) {
    if ($productionRuntimeText -match [regex]::Escape($retiredMissileToken)) {
        Add-Failure "retired_missile_route_present token=$retiredMissileToken"
    }
}
foreach ($retiredScriptRelative in @(
    'Scripts\zsf\combat\missile_action.lua',
    'Scripts\zsf\combat\weapon_director.lua',
    'Scripts\zsf\combat\weapon_preparation.lua',
    'Scripts\zsf\combat\weapon_state.lua',
    'Scripts\zsf\combat\weapon_action.lua'
)) {
    if (Test-Path -LiteralPath (
        Join-Path $projectRoot $retiredScriptRelative
    ) -PathType Leaf) {
        Add-Failure "retired_weapon_cycle_script_present path=$retiredScriptRelative"
    }
}
if ($luaText -notmatch [regex]::Escape('self.ue:fname("ZoeSupportFire")')) {
    Add-Failure 'lua_partner_row_name_mismatch expected=ZoeSupportFire'
}
$expectedProxyPackage =
    '/Game/Mods/ZoeSupportFire/Helicopter/BP_ZSFHelicopterVisualProxy'
if ($luaText -notmatch [regex]::Escape($expectedProxyPackage) -or
    $luaText -notmatch [regex]::Escape('BP_ZSFHelicopterVisualProxy_C')) {
    Add-Failure 'lua_proxy_class_path_mismatch'
}
$expectedProxyEntry = $expectedProxyPackage.Replace('/Game/', '') + '.uasset'
if ($logicList -notmatch [regex]::Escape($expectedProxyEntry)) {
    Add-Failure "lua_proxy_path_not_packaged entry=$expectedProxyEntry"
}
$expectedTexturePackage =
    '/Game/Mods/ZoeSupportFire/Helicopter/Textures/T_ZoeAttackHelicopter_B_pink'
$expectedTextureEntry = $expectedTexturePackage.Replace('/Game/', '') + '.uasset'
if (($luaText -notmatch [regex]::Escape($expectedTexturePackage) -and
     ($luaText -notmatch [regex]::Escape(
        '/Game/Mods/ZoeSupportFire/Helicopter/Textures/') -or
      $luaText -notmatch [regex]::Escape(
        'T_ZoeAttackHelicopter_B_pink.T_ZoeAttackHelicopter_B_pink'))) -or
    $logicList -notmatch [regex]::Escape($expectedTextureEntry)) {
    Add-Failure 'lua_zoe_helicopter_texture_path_mismatch'
}
if ($luaText -notmatch [regex]::Escape('load_packaged_object(') -or
    $luaText -notmatch [regex]::Escape(
        'helicopter_zoe_texture_deferred') -or
    $luaText -notmatch [regex]::Escape('summon_continues = true')) {
    Add-Failure 'optional_livery_fail_open_guard_missing'
}
$expectedPartnerComponentPackage =
    '/Game/Mods/ZoeSupportFire/Helicopter/BP_ZoePartnerSkillParameterComponent'
if (($luaText -notmatch [regex]::Escape($expectedPartnerComponentPackage) -and
    ($luaText -notmatch [regex]::Escape(
        '/Game/Mods/ZoeSupportFire/Helicopter/') -or
     $luaText -notmatch [regex]::Escape(
        'BP_ZoePartnerSkillParameterComponent'))) -or
    $luaText -notmatch [regex]::Escape('BP_ZoePartnerSkillParameterComponent_C')) {
    Add-Failure 'lua_partner_component_class_path_mismatch'
}
$expectedPartnerComponentEntry =
    $expectedPartnerComponentPackage.Replace('/Game/', '') + '.uasset'
if ($logicList -notmatch [regex]::Escape($expectedPartnerComponentEntry)) {
    Add-Failure "lua_partner_component_path_not_packaged entry=$expectedPartnerComponentEntry"
}
if ($luaText -notmatch [regex]::Escape(
        '.BP_PalPlayerController_C:OnStartCoopRequest')) {
    Add-Failure 'partner_coop_request_boundary_missing'
}
if ($luaText -match [regex]::Escape(
        'path = "/Script/Pal.PalPartnerSkillParameterComponent:OnExec"')) {
    Add-Failure 'downstream_partner_exec_hook_present'
}
# The stock map widget package must never ship in a mod PAK: replacing it
# crashed boot (AsyncLoading zero-prerequisite assert). The runtime hook on
# the widget's UpdateMapInfo is the only sanctioned map-heading path.
if ($logicList -match [regex]::Escape('WBP_Map_IconPlayer')) {
    Add-Failure 'stock_map_icon_widget_packaged'
}
foreach ($forbidden in @(
    'AutopilotTarget',
    'AutopilotActive',
    'RuntimeHelicopterMesh',
    'BP_ZSFHelicopterFlightController',
    'ExecuteInGameThread(self.partner_key_confirm_callback)',
    'RegisterKeyBindAsync',
    'partner_key_pending',
    'partner_start_queued',
    'human_partner_direct_f_press',
    'human_partner_engine_hold',
    'partner_key_press_deduplicated',
    'IsOtomoPartnerSkillCanTrigger',
    'OnOtomo_LongPressed',
    'on_otomo_trigger_eligibility_query',
    'native_otomo_long_press',
    'OnLongPressedCoopButton',
    'on_coop_long_press',
    'native_coop_long_press'
    'SetActiveAI'
    'MAP_ICON_PACKAGE'
    'try_install_map_icon_hook'
    'function HelicopterService:update_non_aim_machinegun_input()'
    'function HelicopterService:release_non_aim_machinegun('
    'self.non_aim_machinegun_'
    'self.ue:method(shooter, "PullTrigger", nil)'
    '"GetBulletShootRootLocation"'
    'function HelicopterService:on_active_skill_can_use('
    'function HelicopterService:install_active_skill_boundary()'
    '/Script/Pal.PalActiveSkillSlot:CanUse'
    'refresh_mounted_key_guide_text'
    'WBP_PalSkillEntry_1'
    'WBP_PalSkillEntry_2'
    'WBP_PalSkillEntry_3'
    'terminate_native_weapon_use_child_before_ride'
    'TerminateCurrentActionByClass'
    'BP_NPCAction_WeaponUse'
    'UNIQUE_RIDE_WEAPON_CLASS'
    'BP_UniqueRideWeapon_Minigun'
    'UniqueRidePalWeaponClass'
    'configure_session_unique_ride_weapon'
    'prepare_session_unique_ride_weapon'
    '"SetupUniqueWeapon"'
    'is_session_unique_ride_weapon_detached'
    'OnCancellShooting'
    'SetHijackEnable'
    'ZOE_RIDE_MARKER_PACKAGE'
    'BP_ZSFZoeRideMarker_C'
    'ZOE_RIDE_SHOOTER_PACKAGE'
    'BP_ZSFZoeRideShooter_C'
    'BP_ZSFZoeRideShooterAnime_C'
    'BP_ZSFZoeUniqueRideWeapon_C'
    'create_session_ride_shooter'
    'find_session_ride_shooter'
    'normal_zoe_shooter'
    'helicopter_ride_weapon_owner_conflict'
    'marker.WeaponActor'
    'owner = "zoe_actor_lifetime"'
)) {
    if ($luaText -match [regex]::Escape($forbidden)) {
        Add-Failure "lua_retired_controller_path_present token=$forbidden"
    }
}
foreach ($requiredInputGuard in @(
    '/Script/Pal.PalInteractComponent:StartTriggerInteract',
    'GetInputKeyTimeDown',
    'MAP_HEADING_VELOCITY_ENTER',
    'mounted_map_heading_regime',
    'helicopter_map_info_heading_probe',
    'helicopter_map_icon_widget_hook_silent',
    'helicopter_mounted_interact_still_disabled',
    'helicopter_mounted_interact_census',
    'emit_mounted_interact_census',
    'comparable_text',
    'create_session_ride_interact_component',
    'helicopter_ride_interact_component_ready',
    'ensure_ride_interact_enabled',
    'zoe_interact_candidates',
    'dispatch_target',
    'mounted_interact_sphere_radius',
    'create_session_player_interact_sphere',
    'helicopter_player_interact_sphere_ready',
    'destroy_session_player_interact_sphere',
    'partner_skill_texts',
    'GetCurrentLanguage',
    'helicopter_partner_text_language',
    'sync_mounted_pawn_heading',
    'helicopter_pawn_heading_sync',
    'helicopter_pawn_heading_sync_disabled',
    'pawn_vs_zoe_delta',
    'zoe_root_yaw',
    'partner_hold_seconds = 0.65',
    'OnStartCoopRequest',
    'PRIMARY_INTERACT_ACTION_TYPE = 1',
    'PRIMARY_INTERACT_INPUT_ACTIONS = { "Coop", "ReloadAndCoop" }',
    'function HelicopterService:primary_interact_keys',
    'GetActionMappingByName',
    'partner_interaction_latched',
    'self.actions:schedule_unique(',
    'self.actions:schedule_loop(',
    'suppress_mounted_ai_action_component_tick',
    'restore_mounted_ai_action_component_tick',
    'landing_assist_active',
    'helicopter_post_dismount_landing_assist_coalesced',
    'ai_reassertions',
    '"GetAIActionComponent"',
    'ai_action_component_tick_isolated',
    'CallOnToggleExecute_ToAll',
    'self.partner_component.bIsExecuting = false',
    'return_value_parameter:set(false)',
    'parameter.bIsInfinitySP = true',
    'DISMOUNTING = "DISMOUNTING"',
    'confirm_boarding',
    'mounted_combat_context_attempt_limit = 20',
    'mounted_combat_context_timeout_seconds = 2.0',
    'try_prepare_mounted_combat_context',
    'native_ride_preserved = true',
    'rider_marker_state',
    'dismount_rider_observation',
    'dismount_rider_state',
    'native_getoff_transaction',
    'confirmation_eligible_tick = tick + 1',
    'transaction.stock_state == "UNAVAILABLE"',
    'map_session_retirement_epoch',
    'contain_unconfirmed_dismount',
    'visual_restore_retry_limit = 20',
    'character_visual_matches',
    'proxy_cleanup_identity',
    'proxy_cleanup_transaction',
    'complete_proxy_cleanup(expected_id)',
    'update_proxy_cleanup',
    'DESTROY_DISPATCH_AMBIGUOUS',
    'retire_proxy_cleanup_for_clear',
    'proxy_cleanup_release_tick',
    'retire_proxy_actors',
    'quiesce_proxy_actor',
    'post_dismount_reboard_lease',
    'eligible_tick = (self.tick_serial or 0) + 1',
    'capture_view_snapshot',
    'refresh_mounted_machinegun_text',
    'WBP_PalSkillEntry_Aim',
    'entry:SetSkillText(text_value)',
    'shooter:ReleaseTrigger()',
    'ground_weapon_untouched = true',
    'RIDE_MARKER_COMPONENT_CLASS',
    '/Script/Pal.PalRideMarkerComponent',
    'AddComponentByClass',
    'marker.RidePositionType = 2',
    'marker:K2_DestroyComponent(marker)',
    'self.ride_marker_created = true',
    'capture_native_ride_target_override',
    'clear_native_ride_target_override',
    'is_map_loading_retirement',
    'helicopter_ride_target_override_retired',
    'helicopter_zoe_ai_action_tick_retired',
    'helicopter_transient_ride_marker_ready',
    'helicopter_ride_marker_create_failed',
    'current ~= snapshot.disabled_written',
    'mounted_ride_loss_timeout_seconds = 0.3',
    'PLAYER_SHOOT_DISABLE_FLAG = "ZSFHelicopterMounted"',
    'mounted_machinegun_component',
    'SetDisableShootFlag',
    'queue_mounted_machinegun_shot',
    'restore_native_zoe_dismount_collision',
    '"SetOtomoCollisionProfile",',
    'zsf_helicopter_zoe_visual_restore',
    'native_stop_called = false'
    '/Game/Pal/Sound/Events/SE/MapObject/OilRig/Helicopter/'
    'PROPELLER_EVENT_NAME = "AKE_Helicopter_Propeller_Loop"'
    'start_propeller_sound'
    'stop_propeller_sound'
)) {
    if ($luaText -notmatch [regex]::Escape($requiredInputGuard)) {
        Add-Failure "lua_partner_input_recovery_guard_missing token=$requiredInputGuard"
    }
}
if ($luaText -match [regex]::Escape(
        'returned == true or riding_after == false')) {
    Add-Failure 'lua_getoff_return_value_used_as_completion_proof'
}
$postDismountProbeStart = $luaText.IndexOf(
    'function HelicopterService:schedule_post_dismount_probe_chain(reason)'
)
$postDismountProbeEnd = $luaText.IndexOf(
    'function HelicopterService:force_teardown(reason)',
    $postDismountProbeStart + 1
)
if ($postDismountProbeStart -lt 0 -or $postDismountProbeEnd -lt 0) {
    Add-Failure 'lua_post_dismount_probe_boundary_missing'
} else {
    $postDismountProbeText = $luaText.Substring(
        $postDismountProbeStart,
        $postDismountProbeEnd - $postDismountProbeStart
    )
    if ($postDismountProbeText -match [regex]::Escape('K2_DestroyActor')) {
        Add-Failure 'lua_post_dismount_probe_direct_destroy_present'
    }
    foreach ($requiredProbeFence in @(
        'probe_superseded_identity',
        'movement_base_actor_observed'
    )) {
        if ($postDismountProbeText -notmatch [regex]::Escape(
                $requiredProbeFence)) {
            Add-Failure "lua_post_dismount_probe_fence_missing token=$requiredProbeFence"
        }
    }
}
if ($asyncRegistryText -notmatch [regex]::Escape(
        'function AsyncRegistry:schedule_loop')) {
    Add-Failure 'async_native_loop_registry_missing'
}
if ($asyncRegistryText -notmatch [regex]::Escape(
        'self.api.LoopInGameThreadWithDelay(') -or
    $apiText -notmatch [regex]::Escape('"LoopInGameThreadWithDelay"')) {
    Add-Failure 'ue4ss_native_loop_api_missing'
}
foreach ($forbiddenProxyCleanupScan in @(
    'function HelicopterService:find_session_actors',
    'function HelicopterService:find_proxy_actors',
    'function HelicopterService:proxy_actor_count'
)) {
    if ($luaText -match [regex]::Escape($forbiddenProxyCleanupScan)) {
        Add-Failure "lua_retired_proxy_scan_present token=$forbiddenProxyCleanupScan"
    }
}
foreach ($forbiddenShooterStateToken in @(
    'zsf_helicopter_zoe_shooter_restore',
    'schedule_zoe_shooter_restore',
    'is_observed_zoe_active',
    'settle_visual_restore_for_resummon',
    'resummon_proxy_cleanup_retry',
    'GetActiveActorFlag',
    'set_actor_rotation',
    'set_control_rotation'
)) {
    if ($luaText -match [regex]::Escape($forbiddenShooterStateToken)) {
        Add-Failure "lua_persistent_zoe_shooter_mutation_present token=$forbiddenShooterStateToken"
    }
}
if ($runtimeText -notmatch [regex]::Escape(
        'weapon_service_suspended_for_helicopter')) {
    Add-Failure 'runtime_helicopter_weapon_service_gate_missing'
}
# E2 장착 살보의 핵심 계약: 살보 창 동안 패키지 런처를 게임 장착
# 파이프라인으로 실장착한다. 단발 어댑터 BP 에는 Lua 가 실제 발사 확인
# 뒤 다음 펄스를 전달하며, 확인된 4발만 성공이다. 복귀 꼬리(소총 재생성
# -> 재바인드 검증 -> 재점화 -> 프로브)는 모든 종단 경로에서 실행한다.
foreach ($requiredMissileSalvoToken in @(
    'EQUIPPED_SALVO_WINDOW',
    'missile_salvo_start',
    'missile_salvo_finish',
    'GenerateWeapn',
    'LAUNCHER_WEAPON_TYPE',
    'RIFLE_WEAPON_TYPE',
    'WeaponIDMap',
    'WeaponIDMap_Otomo',
    'ZoeMultiGuidedMissileLauncher_NPC',
    'BP_ZoeMultiGuidedMissileLauncher_Salvo_NPC',
    'ChangeWeapon',
    'EquipWeapon',
    'OnPullTrigger',
    'OnReleaseTrigger',
    'bSalvoActive_Zoe',
    'SalvoRemaining_Zoe',
    'ElapsedTimeSinceWeaponChange',
    'restore_verify',
    'rifle_class_stable',
    'restore_retry',
    'nudge_native_engagement',
    'missile_salvo_roll_deferred',
    'is_protection_window',
    'SetBlowVelocityDisableFlag',
    'AdditionalEnemyReceiveDamageRate',
    'weapon_mutated',
    'no_mutation',
    'find_pre',
    'add_err',
    'generator_class',
    'WeaponActorBP',
    'generator_weapon_class',
    'fname_text',
    'patched_unverified_text',
    'MISSILE_NEXT_PULSE_KEY',
    'MISSILE_SHOT_TIMEOUT_KEY',
    'BURST_TERMINAL_KEY',
    'MISSILE_SHOT_TIMEOUT_MS',
    'MISSILE_MAX_RETRIES_PER_SHOT',
    'request_burst_pulse',
    'schedule_burst_terminal',
    'make_burst_timer_token',
    'cleanup_unrestorable_burst',
    'launcher_binding_current',
    'shot_confirmation_retry',
    'actual_shot_confirmed',
    'all_shots_fired',
    'ResetCoolTime',
    'missile_salvo_anim_prewarm',
    'launcher_magazine',
    'restore_route',
    'target_in_combat_with_us',
    'missile_salvo_ghost_target_cleared',
    'restart_zoe_ai_actions',
    'AllCancelAction_Logic_HardScript_Reaction',
    'ai_actions_restarted',
    'missile_salvo_stillness_released_early',
    'ZoeAssaultRifle_NPC',
    'SetOverrideWeaponType',
    'ResetOverrideWeaponType',
    'pose_override_verified',
    'pose_override_reset',
    'release_trigger_chain',
    'missile_salvo_trigger_released',
    'trigger_repair',
    'schedule_orphan_trigger_sweep',
    'missile_salvo_orphan_trigger_swept',
    'stall_ai_restarted',
    'missile_salvo_ghost_check_deferred',
    'missile_salvo_target_retargeted',
    'GHOST_GRACE_AFTER_RESTART_S',
    'zoe_ai_tick_reenabled',
    'missile_salvo_action_engagement',
    'action_retarget',
    'arm_ghost_probe_retry',
    'ghost_safety_allows',
    'ghost_cleared_in_combat',
    'roll_wait_exhausted',
    'no_hostile_with_cache',
    'clear_native_candidate',
    'accept_native_target',
    'AKE_Weapon_RocketLauncher_Fire',
    'missile_salvo_explosion_sound',
    'PostEventAtLocation',
    'resolve_salvo_sound_events',
    'ensure_sound_hooks',
    'play_fire_sound'
)) {
    if ($missileSalvoText -notmatch [regex]::Escape($requiredMissileSalvoToken)) {
        Add-Failure "lua_missile_salvo_contract_missing token=$requiredMissileSalvoToken"
    }
}
# 런처 컴포넌트에 대한 월드 공간 배치·회전 쓰기는 자세의 주인(홀드
# 몽타주·손 소켓)과 싸워 허리 들림·얼굴 침범을 만들던 경로다. 구조적
# 재발 금지 (0.6.11).
foreach ($forbiddenWorldWriteToken in @(
    'K2_SetWorldRotation',
    'K2_SetWorldLocation',
    'place_launcher_shouldered'
)) {
    if ($missileSalvoText -match [regex]::Escape($forbiddenWorldWriteToken)) {
        Add-Failure "lua_missile_salvo_world_write_present token=$forbiddenWorldWriteToken"
    }
}
# 구조체-값 반환 리플렉션(GetCurrentWeaponAnimationInfo)은 0.6.11 첫
# 실행 GameThread AV 의 실범으로 영구 금지(2026-08-21 06:35 덤프,
# PCallStackHash 7B6CB24604FB893ECF3A5D3A7D4CE9977CCB5D6F). 함께 묶여
# 금지됐던 단순 세터/리셋은 0.6.22 에서 격리 재개됐다(필수 토큰 참조).
foreach ($forbiddenPoseProbeToken in @(
    'GetCurrentWeaponAnimationInfo'
)) {
    if ($missileSalvoText -match [regex]::Escape($forbiddenPoseProbeToken)) {
        Add-Failure "lua_missile_salvo_pose_probe_present token=$forbiddenPoseProbeToken"
    }
}
# 축소된 변이 금지(0.7 개정, 0.8.13 재개정): 무기 변이는 살보 창
# 한정·짝 맞춤으로 허용된다(위의 필수 토큰 + 살보 테스트의 짝 계약이
# 집행). 재장전 금지("탄창은 코스메틱")는 0.8.12 실게임이 반증했다 -
# 재생성된 신품 소총은 탄창 0으로 태어나고 그 위에 눌린 방아쇠가
# 21초 주먹 루프를 만들었다. 복원 꼬리의 탄약 충전(reload_restored_
# rifle: 탑승 기관총의 실증 경로 재사용)은 필수 토큰으로 승격됐다.
# 액션 강제 종료, AI 틱 정지(정지는 salvo_stillness 소유)는 계속 금지.
foreach ($forbiddenMissileSalvoToken in @(
    'TerminateCurrentActionByClass',
    'SetComponentTickEnabled(false)'
)) {
    if ($missileSalvoText -match [regex]::Escape($forbiddenMissileSalvoToken)) {
        Add-Failure "lua_missile_salvo_weapon_mutation_present token=$forbiddenMissileSalvoToken"
    }
}
# UNKNOWN/recall dirty-lease recovery may re-enable the exact ActionsComp only
# when the same component address is still disabled and no helicopter session
# owns that state.  Keep that one repair call structural and unique; any second
# tick setter in missile_salvo.lua is an unreviewed AI ownership mutation.
foreach ($requiredStillnessRepairToken in @(
    'lease.stillness_owned and not helicopter_owned',
    '== lease.actions_comp_address',
    'actions_comp:IsComponentTickEnabled()) == false',
    'actions_comp:SetComponentTickEnabled(true)'
)) {
    if ($missileSalvoText -notmatch
        [regex]::Escape($requiredStillnessRepairToken)) {
        Add-Failure (
            'lua_missile_stillness_dirty_lease_missing token=' +
            $requiredStillnessRepairToken
        )
    }
}
$tickSetterCount = [regex]::Matches(
    $missileSalvoText,
    'SetComponentTickEnabled\s*\('
).Count
if ($tickSetterCount -ne 1) {
    Add-Failure "lua_missile_tick_setter_count expected=1 actual=$tickSetterCount"
}
foreach ($retiredTogglePath in @(
    'self:schedule_tick(1)',
    'self:settle_partner_toggle_ready("mounted_ready")',
    'settle_partner_toggle_ready',
    'partner_component:Stop()',
    'partner_component:OnExec()',
    'partner_component:Start()',
    'MOUNTED_MACHINE_GUN_SKILL_SLOT_ID',
    'sync_mounted_view_heading',
    'update_mounted_visual_heading',
    'bTurnToVisualHeading',
    'VisualHeadingRotation',
    'actor:K2_SetActorRotation(rotation, true)',
    'has_active_skill == false',
    'CallOnCoolDownCompleted_ToAll',
    'PalPartnerSkillParameterComponent:IsCoolDown',
    'teleport_for_dismount',
    'resolve_dismount_location',
    'zoe_dismount_restore',
    'AddVisualEffect_Local',
    'RemoveVisualEffect_Local',
    'ReturnToBallEmissive',
    'BP_ReturnPalEffect',
    '"StartReturn"',
    'dismount_drop_height',
    'MOVEMENT_MODE_FALLING',
    'is_owned_mounted_shooter',
    'suspend_zoe_native_combat',
    'human_partner_guarded_hold',
    'self:key_down("F")',
    'observe_assault_rifle_weapon',
    'ensure_mounted_machinegun_equipped',
    'recover_mounted_machinegun_weapon',
    'on_mounted_machinegun_shot',
    'ShooterStateLease',
    'idle_tick_ms',
    'next_tick_delay'
)) {
    if ($luaText -match [regex]::Escape($retiredTogglePath)) {
        Add-Failure "lua_retired_toggle_path_present token=$retiredTogglePath"
    }
}
foreach ($requiredRocketToken in @(
    '/Game/Pal/Blueprint/Weapon/Bullet/BP_RocketBullet_NPC',
    '/Game/Pal/Blueprint/Weapon/NPCWeapon/BP_RocketLauncher_NPC',
    '/Game/Pal/Blueprint/System/BP_PalBulletCreator',
    'Mzl1_L',
    'Mzl1_R',
    'bonus_rocket_chance = 0.10',
    'ROCKET_INITIAL_SPEED = 6000.0',
    'ROCKET_MAX_MUZZLE_DISTANCE_FROM_CONTROLLER = 750.0',
    '{ "ProjectileComp", "ProjectileMovement" }',
    '{ "SphereComp", "CollisionComp" }',
    'bullet.ProjectileMovement = movement.value',
    'bullet.CollisionComp = collision.value',
    'movement.value.bIsHomingProjectile = false',
    'movement.value.bSimulationEnabled = true',
    'movement.value.bSweepCollision = true',
    'movement.value.Velocity = world_velocity',
    'helicopter_bonus_rocket_initialized',
    'helicopter_bonus_rocket_create_started',
    'helicopter_bonus_rocket_dependency_unavailable',
    '"SpawnBullet"',
    'SetWeaponDamage',
    'component_address = self.mounted_machinegun_component_address',
    'session_token = session.token'
)) {
    if ($luaText -notmatch [regex]::Escape($requiredRocketToken)) {
        Add-Failure "lua_stock_bonus_rocket_missing token=$requiredRocketToken"
    }
}
foreach ($forbiddenRocketToken in @(
    '"/Game/Pal/Blueprint/Weapon/BP_RocketLauncher"',
    '/Game/Pal/Blueprint/Weapon/Bullet/BP_Ammo_Rocket',
    'BP_ZoeMultiGuidedMissileProjectile',
    'BP_MultiGuidedMissileLauncher_NPC',
    'method_object(weapon, "GetBulletClass")',
    'method_object(creator, "CreateBullet")',
    'SetHomingTarget',
    'FindTarget'
)) {
    if ($luaText -match [regex]::Escape($forbiddenRocketToken)) {
        Add-Failure "lua_guided_bonus_rocket_present token=$forbiddenRocketToken"
    }
}
foreach ($forbiddenReleaseLogToken in @(
    'helicopter_machinegun_shot_queued',
    'helicopter_bonus_rocket_trials_processed'
)) {
    if ($luaText -match [regex]::Escape($forbiddenReleaseLogToken)) {
        Add-Failure "lua_release_hotpath_log_present token=$forbiddenReleaseLogToken"
    }
}

if ([string]::IsNullOrWhiteSpace($LuaInterpreter)) {
    $luaCommand = Get-Command lua -ErrorAction SilentlyContinue
    if ($null -ne $luaCommand) {
        $LuaInterpreter = $luaCommand.Source
    }
}
if ([string]::IsNullOrWhiteSpace($LuaInterpreter) -or
    -not (Test-Path -LiteralPath $LuaInterpreter -PathType Leaf)) {
    Add-Failure 'lua_interpreter_missing'
} else {
    $scriptsRoot = Join-Path $projectRoot 'Scripts'
    $previousLuaPath = $env:LUA_PATH
    Push-Location $scriptsRoot
    try {
        $entrypointOutput = @(& $LuaInterpreter 'tests\run.lua' 2>&1)
        if ($LASTEXITCODE -ne 0 -or
            ($entrypointOutput -join "`n") -notmatch 'MOCK_TEST_SUMMARY PASS') {
            Add-Failure "lua_entrypoint_integration_failed output=$($entrypointOutput -join ' | ')"
        }
        $env:LUA_PATH = '.\?.lua;.\?\init.lua;;'
        $testOutput = @(& $LuaInterpreter 'tests\p3_helicopter_service_test.lua' 2>&1)
        if ($LASTEXITCODE -ne 0 -or
            ($testOutput -join "`n") -notmatch 'PASS p3_helicopter_service_test') {
            Add-Failure "lua_static_test_failed output=$($testOutput -join ' | ')"
        }
        $finishOutput = @(
            & $LuaInterpreter 'tests\p3_helicopter_finish_details_test.lua' 2>&1
        )
        if ($LASTEXITCODE -ne 0 -or
            ($finishOutput -join "`n") -notmatch
                'PASS p3_helicopter_finish_details_test') {
            Add-Failure "lua_helicopter_finish_test_failed output=$($finishOutput -join ' | ')"
        }
        foreach ($diagnosticTest in @(
            'p2_partner_icon_test.lua',
            'p2_partner_data_test.lua',
            'p2_partner_data_lifecycle_test.lua',
            'p3_helicopter_text_route_test.lua',
            'p3_helicopter_diagnostics_gate_test.lua',
            'p2_salvo_finish_logging_test.lua',
            'p3_helicopter_lifetime_recovery_test.lua',
            'p3_helicopter_shooter_lifetime_test.lua',
            'p3_helicopter_stamina_test.lua',
            'p2_failure_recovery_test.lua',
            'p2_async_cancel_recovery_test.lua',
            'p2_ue_reflection_lifetime_test.lua',
            'p2_ue_interop_cost_test.lua',
            'p3_helicopter_interop_cost_test.lua',
            'p2_hook_lifetime_test.lua',
            'p2_stillness_failure_test.lua',
            'p3_helicopter_mesh_tick_test.lua'
        )) {
            $diagnosticOutput = @(
                & $LuaInterpreter (Join-Path 'tests' $diagnosticTest) 2>&1
            )
            if ($LASTEXITCODE -ne 0 -or
                ($diagnosticOutput -join "`n") -notmatch 'PASS') {
                Add-Failure "lua_diagnostic_gate_test_failed test=$diagnosticTest output=$($diagnosticOutput -join ' | ')"
            }
        }
        $userConfigOutput = @(
            & $LuaInterpreter 'tests\p2_user_config_test.lua' 2>&1
        )
        if ($LASTEXITCODE -ne 0 -or
            ($userConfigOutput -join "`n") -notmatch
                'P2_USER_CONFIG_TEST PASS') {
            Add-Failure "lua_user_config_test_failed output=$($userConfigOutput -join ' | ')"
        }
        $voiceOutput = @(
            & $LuaInterpreter 'tests\p2_voice_director_test.lua' 2>&1
        )
        if ($LASTEXITCODE -ne 0 -or
            ($voiceOutput -join "`n") -notmatch 'p2_voice_director_test: PASS') {
            Add-Failure "lua_voice_director_test_failed output=$($voiceOutput -join ' | ')"
        }
        $ueTestOutput = @(& $LuaInterpreter 'tests\p3_ue_load_asset_test.lua' 2>&1)
        if ($LASTEXITCODE -ne 0 -or
            ($ueTestOutput -join "`n") -notmatch 'PASS p3_ue_load_asset_test') {
            Add-Failure "lua_ue_asset_test_failed output=$($ueTestOutput -join ' | ')"
        }
        $missileOutput = @(
            & $LuaInterpreter 'tests\p2_actual_missile_salvo_test.lua' 2>&1
        )
        if ($LASTEXITCODE -ne 0 -or
            ($missileOutput -join "`n") -notmatch
                'P2_ACTUAL_MISSILE_SALVO_TEST PASS') {
            Add-Failure "lua_missile_target_test_failed output=$($missileOutput -join ' | ')"
        }
        $transactionOutput = @(
            & $LuaInterpreter 'tests\p2_runtime_transaction_test.lua' 2>&1
        )
        if ($LASTEXITCODE -ne 0 -or
            ($transactionOutput -join "`n") -notmatch
                'PASS p2_runtime_transaction_test') {
            Add-Failure "lua_runtime_transaction_test_failed output=$($transactionOutput -join ' | ')"
        }
        $lifecycleDispatcherOutput = @(
            & $LuaInterpreter 'tests\p2_glider_probe_test.lua' 2>&1
        )
        if ($LASTEXITCODE -ne 0 -or
            ($lifecycleDispatcherOutput -join "`n") -notmatch
                'PASS p2_glider_probe_test') {
            Add-Failure "lua_glider_probe_test_failed output=$($lifecycleDispatcherOutput -join ' | ')"
        }
        $lifecycleDispatcherOutput = @(
            & $LuaInterpreter 'tests\p2_lifecycle_dispatcher_test.lua' 2>&1
        )
        if ($LASTEXITCODE -ne 0 -or
            ($lifecycleDispatcherOutput -join "`n") -notmatch
                'PASS p2_lifecycle_dispatcher_test') {
            Add-Failure "lua_lifecycle_dispatcher_test_failed output=$($lifecycleDispatcherOutput -join ' | ')"
        }
        $mapLifecycleOutput = @(
            & $LuaInterpreter 'tests\p2_map_lifecycle_test.lua' 2>&1
        )
        if ($LASTEXITCODE -ne 0 -or
            ($mapLifecycleOutput -join "`n") -notmatch
                'PASS p2_map_lifecycle_test') {
            Add-Failure "lua_map_lifecycle_test_failed output=$($mapLifecycleOutput -join ' | ')"
        }
        $assetWarmupOutput = @(
            & $LuaInterpreter 'tests\p2_asset_warmup_test.lua' 2>&1
        )
        if ($LASTEXITCODE -ne 0 -or
            ($assetWarmupOutput -join "`n") -notmatch
                'PASS p2_asset_warmup_test') {
            Add-Failure "lua_asset_warmup_test_failed output=$($assetWarmupOutput -join ' | ')"
        }
        $deferredBootstrapOutput = @(
            & $LuaInterpreter 'tests\p2_deferred_bootstrap_test.lua' 2>&1
        )
        if ($LASTEXITCODE -ne 0 -or
            ($deferredBootstrapOutput -join "`n") -notmatch
                'P2_DEFERRED_BOOTSTRAP_TEST PASS') {
            Add-Failure "lua_deferred_bootstrap_test_failed output=$($deferredBootstrapOutput -join ' | ')"
        }
    } finally {
        $env:LUA_PATH = $previousLuaPath
        Pop-Location
    }
}

if (-not $SourceOnly) {
    if (-not (Test-Path -LiteralPath $palModSettings -PathType Leaf)) {
        Add-Failure "pal_mod_settings_missing path=$palModSettings"
    } else {
        $palModSettingsLines = @(Get-Content -LiteralPath $palModSettings)
        $globalEnableMatches = @(
            $palModSettingsLines |
                Where-Object { $_ -match '^\s*bGlobalEnableMod\s*=\s*True\s*$' }
        )
        if ($globalEnableMatches.Count -ne 1) {
            Add-Failure "pal_mod_global_enable_invalid actual=$($globalEnableMatches.Count)"
        }
        $zoeActivationMatches = @(
            $palModSettingsLines |
                Where-Object { $_ -match '^\s*ActiveModList\s*=\s*ZoeSupportFire\s*$' }
        )
        if ($zoeActivationMatches.Count -ne 1) {
            Add-Failure "pal_mod_zoe_not_enabled_once actual=$($zoeActivationMatches.Count)"
        }
    }
    if (-not (Test-Path -LiteralPath $ue4ssModsFile -PathType Leaf)) {
        Add-Failure "ue4ss_mod_list_missing path=$ue4ssModsFile"
    } else {
        $activeModLines = @(Get-Content -LiteralPath $ue4ssModsFile)
        foreach ($requiredMod in @(
            'BPML_GenericFunctions',
            'BPModLoaderMod',
            'ZoeSupportFire'
        )) {
            $matches = @(
                $activeModLines |
                    Where-Object {
                        $_ -match ('^\s*' + [regex]::Escape($requiredMod) +
                            '\s*:\s*1\s*$')
                    }
            )
            if ($matches.Count -ne 1) {
                Add-Failure "ue4ss_mod_not_enabled_once name=$requiredMod actual=$($matches.Count)"
            }
        }
        $loaderIndex = [Array]::FindIndex(
            [string[]]$activeModLines,
            [Predicate[string]]{ param($line) $line -match '^\s*BPModLoaderMod\s*:\s*1\s*$' }
        )
        $zoeIndex = [Array]::FindIndex(
            [string[]]$activeModLines,
            [Predicate[string]]{ param($line) $line -match '^\s*ZoeSupportFire\s*:\s*1\s*$' }
        )
        if ($loaderIndex -lt 0 -or $zoeIndex -lt 0 -or $loaderIndex -ge $zoeIndex) {
            Add-Failure 'ue4ss_bp_loader_must_precede_zoe'
        }
    }
    if (-not (Test-Path -LiteralPath $activePaksRoot -PathType Container)) {
        Add-Failure "active_paks_root_missing path=$activePaksRoot"
    } else {
        $activeNativePaks = @(
            Get-ChildItem -LiteralPath $activePaksRoot -Recurse -File |
                Where-Object { $_.Name -eq 'ZoeSupportFire_Native_P.pak' }
        )
        if ($activeNativePaks.Count -ne 1) {
            Add-Failure "active_native_pak_count expected=1 actual=$($activeNativePaks.Count)"
        } elseif ($activeNativePaks[0].FullName -ne $canonicalNativePak) {
            Add-Failure "active_native_pak_wrong_location path=$($activeNativePaks[0].FullName)"
        }
    }
    $activeLogicList = Get-PakListText $activeLogicPak
    if ($activeLogicList -notmatch [regex]::Escape($expectedProxyEntry)) {
        Add-Failure 'active_logic_proxy_missing'
    }
    if ($activeLogicList -notmatch [regex]::Escape($expectedPartnerComponentEntry)) {
        Add-Failure 'active_logic_partner_component_missing'
    }
    if ($activeLogicList -notmatch [regex]::Escape($expectedTextureEntry)) {
        Add-Failure 'active_logic_zoe_helicopter_texture_missing'
    }
    if ($activeLogicList -match 'Mods/ZoeSupportFire/Motorcycle/') {
        Add-Failure 'active_logic_motorcycle_assets_leaked'
    }
    if (Test-Path -LiteralPath $canonicalNativePak -PathType Leaf) {
        $sourceHash = (Get-FileHash -LiteralPath $sourceNativePak -Algorithm SHA256).Hash
        $activeHash = (Get-FileHash -LiteralPath $canonicalNativePak -Algorithm SHA256).Hash
        if ($sourceHash -ne $activeHash) {
            Add-Failure "native_hash_mismatch source=$sourceHash active=$activeHash"
        }
    }
    if (Test-Path -LiteralPath $activeLogicPak -PathType Leaf) {
        $sourceHash = (Get-FileHash -LiteralPath $sourceLogicPak -Algorithm SHA256).Hash
        $activeHash = (Get-FileHash -LiteralPath $activeLogicPak -Algorithm SHA256).Hash
        if ($sourceHash -ne $activeHash) {
            Add-Failure "logic_hash_mismatch source=$sourceHash active=$activeHash"
        }
    }
    $sourcePalSchemaRoot = Join-Path $projectRoot 'PalSchema'
    $expectedActiveSchemaFiles = @(
        Get-ChildItem -LiteralPath $sourcePalSchemaRoot -Recurse -File |
            ForEach-Object {
                $_.FullName.Substring($sourcePalSchemaRoot.Length + 1)
            }
    )
    # Official Workshop installation preserves pre-existing local files as
    # timestamped .bak files. PalSchema only parses .json/.jsonc. Keep those
    # recovery files intact. Exempt manifest-owned backups matching source,
    # plus exact retired 0.9.53/0.9.54 payloads under their original paths.
    # A historical hash never exempts an unowned backup or a different path.
    $retiredSchemaHashes = @{
        'raw\human_parameter.json' = '8F82DC8FFCEB0F37E27B841E8C1AD03E8A1F23FC43E8751E22DFFB601DE99ECD'
        'raw\partner_skill.json' = '3F63574A2E2DF63BE45CFFDC57065F5DD9B1D88B9AD16BD32D286C46981717E9'
        'raw\partner_skill_parameter.json' = '9078B38719E8BC12E7B1A19A1DAC7B0FEB117234858E48F4DA857D37CE4926B2'
        'raw\partner_skill_text.json' = '91EF89335F7482F9B55EA5DE1AA743E5F6C42D3F4F5F98DF8EC2319D35226E0B'
        'translations\en\zoe_support_fire.json' = 'BF7E862F4CD1F0BA936E1E2FD7CCE85F9104859C97E01B5D4DA93368AD8F0AA7'
        'translations\global\zoe_support_fire.json' = 'BF7E862F4CD1F0BA936E1E2FD7CCE85F9104859C97E01B5D4DA93368AD8F0AA7'
        'translations\ja\zoe_support_fire.json' = '5936C411083C1ED24351B8038D0DDF8E162A61A2ED4A5A269E798A955EF1008D'
        'translations\ko\zoe_support_fire.json' = 'FA3CAC7D8D07FF3452C9FC51B3EA171D1599F628F9C3955B61AD3530DB714E32'
        'translations\ru\zoe_support_fire.json' = 'BD386AF8F1567FF1847AFF4FCCFADB1080AF81670900BCE04D779B91741822B1'
        'translations\zh-Hans\zoe_support_fire.json' = 'F564C4C08A5549AB4558880E8C1BED92F8172AFA2D9666D8A9C0DD9054C966EB'
    }
    $managedSchemaBackups = [Collections.Generic.HashSet[string]]::new(
        [StringComparer]::OrdinalIgnoreCase
    )
    $managedManifestPath = Join-Path $GameRoot `
        'Mods\ManagedMods\ZoeSupportFire\InstallManifest.json'
    if (Test-Path -LiteralPath $managedManifestPath -PathType Leaf) {
        $managedManifest = Get-Content -LiteralPath $managedManifestPath -Raw |
            ConvertFrom-Json
        foreach ($backupEntry in @($managedManifest.Backups)) {
            if (-not $backupEntry.Original -or -not $backupEntry.Backup) { continue }
            $originalPath = [IO.Path]::GetFullPath((Join-Path $GameRoot $backupEntry.Original))
            $backupPath = [IO.Path]::GetFullPath((Join-Path $GameRoot $backupEntry.Backup))
            $schemaPrefix = $activePalSchemaRoot + [IO.Path]::DirectorySeparatorChar
            if (-not $originalPath.StartsWith($schemaPrefix, [StringComparison]::OrdinalIgnoreCase) -or
                -not $backupPath.StartsWith($schemaPrefix, [StringComparison]::OrdinalIgnoreCase) -or
                [IO.Path]::GetExtension($backupPath) -ne '.bak' -or
                -not (Test-Path -LiteralPath $backupPath -PathType Leaf)) { continue }
            $originalRelative = $originalPath.Substring($schemaPrefix.Length)
            if ($expectedActiveSchemaFiles -notcontains $originalRelative) { continue }
            $expectedBackup = Join-Path $sourcePalSchemaRoot $originalRelative
            $backupHash = (Get-FileHash -LiteralPath $backupPath -Algorithm SHA256).Hash
            $isRetiredSchemaBackup =
                $retiredSchemaHashes.ContainsKey($originalRelative) -and
                $backupHash -eq $retiredSchemaHashes[$originalRelative]
            if ($isRetiredSchemaBackup -or $backupHash -eq
                (Get-FileHash -LiteralPath $expectedBackup -Algorithm SHA256).Hash) {
                [void]$managedSchemaBackups.Add($backupPath)
            }
        }
    }
    if (Test-Path -LiteralPath $activePalSchemaRoot -PathType Container) {
        foreach ($activeFile in Get-ChildItem -LiteralPath $activePalSchemaRoot -Recurse -File) {
            $relative = $activeFile.FullName.Substring($activePalSchemaRoot.Length + 1)
            if ($expectedActiveSchemaFiles -notcontains $relative -and
                -not $managedSchemaBackups.Contains($activeFile.FullName)) {
                Add-Failure "active_palschema_extra relative=$relative"
            }
        }
    }
    if ($managedSchemaBackups.Count -gt 0) {
        Write-Output "HELICOPTER_RELEASE managed_schema_backups_verified=$($managedSchemaBackups.Count)"
    }
    foreach ($sourceFile in Get-ChildItem -LiteralPath $sourcePalSchemaRoot -Recurse -File) {
        $relative = $sourceFile.FullName.Substring(
            $sourcePalSchemaRoot.Length + 1
        )
        $activeFile = Join-Path $activePalSchemaRoot $relative
        if (-not (Test-Path -LiteralPath $activeFile -PathType Leaf)) {
            Add-Failure "active_palschema_missing relative=$relative"
            continue
        }
        $sourceHash = (Get-FileHash -LiteralPath $sourceFile.FullName -Algorithm SHA256).Hash
        $activeHash = (Get-FileHash -LiteralPath $activeFile -Algorithm SHA256).Hash
        if ($sourceHash -ne $activeHash) {
            Add-Failure "active_palschema_hash_mismatch relative=$relative"
        }
    }
}

if ($failures.Count -ne 0) {
    throw "Helicopter release validation failed with $($failures.Count) issue(s)."
}

$logicHash = (Get-FileHash -LiteralPath $sourceLogicPak -Algorithm SHA256).Hash
$nativeHash = (Get-FileHash -LiteralPath $sourceNativePak -Algorithm SHA256).Hash
Write-Output "HELICOPTER_RELEASE PASS source_only=$($SourceOnly.IsPresent) logic_sha256=$logicHash native_sha256=$nativeHash"
