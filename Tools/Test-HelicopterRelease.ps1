[CmdletBinding()]
param(
    [string]$GameRoot = 'E:\SteamLibrary\steamapps\common\Palworld',
    [string]$UnrealPak = 'E:\Epic Games\UE_5.1\Engine\Binaries\Win64\UnrealPak.exe',
    [string]$LuaInterpreter,
    [string]$LogicPak,
    [switch]$SourceOnly
)

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
$failures = [System.Collections.Generic.List[string]]::new()
if ([string]::IsNullOrWhiteSpace($LogicPak)) {
    $sourceLogicPak = Join-Path $projectRoot 'LogicMods\ZoeSupportFire.pak'
} else {
    $sourceLogicPak = [IO.Path]::GetFullPath($LogicPak)
}
$sourceNativePak = Join-Path $projectRoot 'Paks\ZoeSupportFire_Native_P.pak'
$mainLuaPath = Join-Path $projectRoot 'Scripts\main.lua'
$bootstrapPath = Join-Path $projectRoot 'Scripts\zsf\bootstrap.lua'
$runtimePath = Join-Path $projectRoot 'Scripts\zsf\runtime.lua'
$missileSalvoPath = Join-Path $projectRoot `
    'Scripts\zsf\combat\missile_salvo.lua'
$voiceCatalogPath = Join-Path $projectRoot 'Scripts\zsf\voice\catalog.lua'
$voiceDirectorPath = Join-Path $projectRoot 'Scripts\zsf\voice\director.lua'
$assetWarmupSourcePath = Join-Path $projectRoot `
    'NativeAssets\VoiceWarmupAB\Staggered\EditorSource\Pal\Content\Mods\ZoeSupportFire\System\BP_ZSFAssetWarmup.uasset'
$assetWarmupCookedUasset = Join-Path $projectRoot `
    'NativeAssets\VoiceWarmupAB\Staggered\Pal\Content\Mods\ZoeSupportFire\System\BP_ZSFAssetWarmup.uasset'
$assetWarmupCookedUexp = Join-Path $projectRoot `
    'NativeAssets\VoiceWarmupAB\Staggered\Pal\Content\Mods\ZoeSupportFire\System\BP_ZSFAssetWarmup.uexp'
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
    $runtimePath,
    $missileSalvoPath,
    $voiceCatalogPath,
    $voiceDirectorPath,
    $assetWarmupSourcePath,
    $assetWarmupCookedUasset,
    $assetWarmupCookedUexp,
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
)) {
    if (-not (Test-Path -LiteralPath $required -PathType Leaf)) {
        Add-Failure "required_file_missing path=$required"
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
)) {
    if ($logicList -notmatch [regex]::Escape($requiredEntry)) {
        Add-Failure "logic_helicopter_asset_missing entry=$requiredEntry"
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
foreach ($entry in @(
    'Mods/ZoeSupportFire/Helicopter/BP_ZoePartnerSkillParameterComponent.uasset',
    'Mods/ZoeSupportFire/Helicopter/BP_ZoePartnerSkillParameterComponent.uexp',
    'Mods/ZoeSupportFire/Helicopter/BP_ZSFHelicopterVisualProxy.uasset',
    'Mods/ZoeSupportFire/Helicopter/BP_ZSFHelicopterVisualProxy.uexp',
    'Mods/ZoeSupportFire/Helicopter/Textures/T_ZoeAttackHelicopter_B_pink.uasset',
    'Mods/ZoeSupportFire/Helicopter/Textures/T_ZoeAttackHelicopter_B_pink.ubulk',
    'Mods/ZoeSupportFire/Helicopter/Textures/T_ZoeAttackHelicopter_B_pink.uexp',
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
    'Mods/ZoeSupportFire/AI/BP_ZoeNPCAIWeaponHandle.uexp',
    'Pal/DataTable/Item/DT_ItemDataTable.uasset',
    'Pal/DataTable/Item/DT_ItemDataTable.uexp',
    'Pal/DataTable/Item/DT_ItemDataTable_Common.uasset',
    'Pal/DataTable/Item/DT_ItemDataTable_Common.uexp',
    'PalEditor/DataTable/DT_ItemActorClassDataTable.uasset',
    'PalEditor/DataTable/DT_ItemActorClassDataTable.uexp'
)) {
    $expectedLogicEntries.Add($entry)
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
$voiceWarmupProvenance = Get-Content -LiteralPath $voiceWarmupProvenancePath `
    -Raw -Encoding UTF8 | ConvertFrom-Json
$voiceWarmupIntrospection = Get-Content `
    -LiteralPath $voiceWarmupIntrospectionPath -Raw -Encoding UTF8 |
    ConvertFrom-Json
$staggeredVariant =
    $voiceWarmupProvenance.variants.'V-B-priority-2-per-100ms'
$warmupSourceHash = (Get-FileHash -LiteralPath $assetWarmupSourcePath `
    -Algorithm SHA256).Hash
$warmupCookedUassetHash = (Get-FileHash -LiteralPath $assetWarmupCookedUasset `
    -Algorithm SHA256).Hash
$warmupCookedUexpHash = (Get-FileHash -LiteralPath $assetWarmupCookedUexp `
    -Algorithm SHA256).Hash
if ($warmupSourceHash -ne $staggeredVariant.editor_source_sha256 `
    -or $warmupCookedUassetHash -ne $staggeredVariant.cooked_sha256.uasset `
    -or $warmupCookedUexpHash -ne $staggeredVariant.cooked_sha256.uexp) {
    Add-Failure 'asset_warmup_not_pinned_staggered_vb'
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
if ($nativeList -notmatch 'Display: 16 files') {
    Add-Failure 'native_pak_file_count_not_sixteen'
}
foreach ($requiredEntry in @(
    'T_icon_skill_pal_SphereSaving.uasset',
    'T_icon_skill_pal_SphereSaving.uexp',
    'Pal/DataTable/Character/DT_PalHumanParameter_Common.uasset',
    'Pal/DataTable/Character/DT_PalHumanParameter_Common.uexp',
    'Pal/DataTable/Character/DT_PalHumanParameter.uasset',
    'Pal/DataTable/Character/DT_PalHumanParameter.uexp',
    'Pal/DataTable/Text/DT_SkillNameText_Common.uasset',
    'Pal/DataTable/Text/DT_SkillNameText_Common.uexp',
    'Pal/DataTable/Text/DT_PalFirstActivatedInfoText.uasset',
    'Pal/DataTable/Text/DT_PalFirstActivatedInfoText.uexp',
    'L10N/ko/Pal/DataTable/Text/DT_SkillNameText_Common.uasset',
    'L10N/ko/Pal/DataTable/Text/DT_SkillNameText_Common.uexp',
    'L10N/ko/Pal/DataTable/Text/DT_PalFirstActivatedInfoText.uasset',
    'L10N/ko/Pal/DataTable/Text/DT_PalFirstActivatedInfoText.uexp',
    'Pal/Blueprint/Character/NPC/ShooterAnimeBP/BP_NPC_GrassBoss_ShooterAnime_None.uasset',
    'Pal/Blueprint/Character/NPC/ShooterAnimeBP/BP_NPC_GrassBoss_ShooterAnime_None.uexp'
)) {
    if ($nativeList -notmatch [regex]::Escape($requiredEntry)) {
        Add-Failure "native_required_entry_missing entry=$requiredEntry"
    }
}
$expectedNativeEntries = @(
    'Pal/Blueprint/Character/NPC/ShooterAnimeBP/BP_NPC_GrassBoss_ShooterAnime_None.uasset',
    'Pal/Blueprint/Character/NPC/ShooterAnimeBP/BP_NPC_GrassBoss_ShooterAnime_None.uexp',
    'L10N/ko/Pal/DataTable/Text/DT_PalFirstActivatedInfoText.uasset',
    'L10N/ko/Pal/DataTable/Text/DT_PalFirstActivatedInfoText.uexp',
    'L10N/ko/Pal/DataTable/Text/DT_SkillNameText_Common.uasset',
    'L10N/ko/Pal/DataTable/Text/DT_SkillNameText_Common.uexp',
    'Pal/DataTable/Character/DT_PalHumanParameter.uasset',
    'Pal/DataTable/Character/DT_PalHumanParameter.uexp',
    'Pal/DataTable/Character/DT_PalHumanParameter_Common.uasset',
    'Pal/DataTable/Character/DT_PalHumanParameter_Common.uexp',
    'Pal/DataTable/Text/DT_PalFirstActivatedInfoText.uasset',
    'Pal/DataTable/Text/DT_PalFirstActivatedInfoText.uexp',
    'Pal/DataTable/Text/DT_SkillNameText_Common.uasset',
    'Pal/DataTable/Text/DT_SkillNameText_Common.uexp',
    'Pal/Texture/UI/InGame/SkillIcon/T_icon_skill_pal_SphereSaving.uasset',
    'Pal/Texture/UI/InGame/SkillIcon/T_icon_skill_pal_SphereSaving.uexp'
)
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

$partnerSkill = Get-Content -Raw -Encoding UTF8 $palSchemaPath | ConvertFrom-Json
$row = $partnerSkill.DT_PartnerSkill.ZoeSupportFire
if ($null -eq $row -or $row.DevName -ne 'ZoeSupportFire') {
    Add-Failure 'palschema_partner_row_mismatch expected=ZoeSupportFire'
}
$partnerParameter = Get-Content -Raw -Encoding UTF8 $partnerParameterPath |
    ConvertFrom-Json
$activeSkill = $partnerParameter.DT_PartnerSkillParameter.ZoeSupportFire.ActiveSkill
if ($null -eq $activeSkill -or
    $activeSkill.SkillName -ne 'Unknown' -or
    $activeSkill.WazaID -ne 'EPalWazaID::None') {
    Add-Failure 'palschema_helicopter_unrelated_active_skill_present'
}
$partnerText = Get-Content -Raw -Encoding UTF8 $partnerTextPath | ConvertFrom-Json
$humanParameter = Get-Content -Raw -Encoding UTF8 $humanParameterPath |
    ConvertFrom-Json
if (Test-Path -LiteralPath $retiredZoeRideClassPath -PathType Leaf) {
    Add-Failure 'retired_palschema_zoe_ride_redirect_present'
}
$expectedPartnerNameTextId = 'PARTNERSKILL_ZoeSupportFire'
$expectedPartnerDescTextId = 'PAL_FIRST_SPAWN_DESC_ZoeSupportFire'
foreach ($tableName in @('DT_PalHumanParameter_Common', 'DT_PalHumanParameter')) {
    $humanRow = $humanParameter.$tableName.GrassBoss
    if ($null -eq $humanRow -or
        $humanRow.OverridePartnerSkillNameTextID -ne $expectedPartnerNameTextId -or
        $humanRow.OverridePartnerSkillDescTextID -ne $expectedPartnerDescTextId) {
        Add-Failure "human_parameter_partner_text_id_mismatch table=$tableName"
    }
}
$globalText = Get-Content -Raw -Encoding UTF8 $globalTextPath | ConvertFrom-Json
$koreanText = Get-Content -Raw -Encoding UTF8 $koreanTextPath | ConvertFrom-Json
$expectedKoreanRide = -join @(
    [char]0xD5EC, [char]0xAE30, ' ', [char]0xD0D1, [char]0xC2B9
)
$expectedKoreanAim = -join @(
    [char]0xAE30, [char]0xAD00, [char]0xCD1D, ' ', [char]0xC0AC, [char]0xACA9
)
# 0.8.13: 설명문이 두 문장 장문으로 바뀌어 코드포인트 전체 고정 대신
# 접두(발동하면) + 개행 포함 + 파일 간 상호 일치로 고정한다. 한국어
# 정본은 translations\ko 파일이고 raw 의 비-Common 행이 그와 같아야 한다.
$expectedKoreanDescPrefix = -join @(
    [char]0xBC1C, [char]0xB3D9, [char]0xD558, [char]0xBA74
)
$koreanDesc = [string]$koreanText.DT_PalFirstActivatedInfoText.PAL_FIRST_SPAWN_DESC_ZoeSupportFire
$expectedEnglishDesc = -join @(
    'When activated, Zoe calls in an armed helicopter and boards it with ',
    'you, letting you use its weapons.', "`n",
    'In combat she fires a multi-guided missile launcher, occasionally ',
    'dodge-rolls when hit, and counterattacks with a grenade.'
)
if ([string]::IsNullOrWhiteSpace($koreanDesc) -or
    -not $koreanDesc.StartsWith($expectedKoreanDescPrefix) -or
    -not $koreanDesc.Contains("`n")) {
    Add-Failure 'korean_helicopter_desc_shape_mismatch'
}
if ($partnerText.DT_SkillNameText_Common.PARTNERSKILL_ZoeSupportFire.TextData -ne
        'Helicopter Ride' -or
    $partnerText.DT_SkillNameText.PARTNERSKILL_ZoeSupportFire.TextData -ne
        $expectedKoreanRide -or
    $partnerText.DT_SkillNameText_Common.ACTION_SKILL_ZoeHelicopterMachineGun.TextData -ne
        'Machine Gun Fire' -or
    $partnerText.DT_SkillNameText.ACTION_SKILL_ZoeHelicopterMachineGun.TextData -ne
        $expectedKoreanAim -or
    $partnerText.DT_PalFirstActivatedInfoText_Common.PAL_FIRST_SPAWN_DESC_ZoeSupportFire.TextData -ne
        $expectedEnglishDesc -or
    $partnerText.DT_PalFirstActivatedInfoText_Common.PARTNERSKILL_ZoeSupportFire.TextData -ne
        $expectedEnglishDesc -or
    $partnerText.DT_PalFirstActivatedInfoText.PAL_FIRST_SPAWN_DESC_ZoeSupportFire.TextData -ne
        $koreanDesc -or
    $partnerText.DT_PalFirstActivatedInfoText.PARTNERSKILL_ZoeSupportFire.TextData -ne
        $koreanDesc) {
    Add-Failure 'raw_helicopter_ui_text_mismatch'
}
if ($globalText.DT_SkillNameText_Common.PARTNERSKILL_ZoeSupportFire -ne
        'Helicopter Ride' -or
    $globalText.DT_SkillNameText_Common.ACTION_SKILL_ZoeHelicopterMachineGun -ne
        'Machine Gun Fire' -or
    $globalText.DT_PalFirstActivatedInfoText.PAL_FIRST_SPAWN_DESC_ZoeSupportFire -ne
        $expectedEnglishDesc -or
    $globalText.DT_PalFirstActivatedInfoText.PARTNERSKILL_ZoeSupportFire -ne
        $expectedEnglishDesc) {
    Add-Failure 'global_helicopter_ui_text_mismatch'
}
if ($koreanText.DT_SkillNameText_Common.PARTNERSKILL_ZoeSupportFire -ne
        $expectedKoreanRide -or
    $koreanText.DT_SkillNameText_Common.ACTION_SKILL_ZoeHelicopterMachineGun -ne
        $expectedKoreanAim -or
    $koreanText.DT_PalFirstActivatedInfoText.PARTNERSKILL_ZoeSupportFire -ne
        $koreanDesc) {
    Add-Failure 'korean_helicopter_ui_text_mismatch'
}
$luaText = Get-Content -Raw -Encoding UTF8 $luaSource
$asyncRegistryText = Get-Content -Raw -Encoding UTF8 $asyncRegistryPath
$apiText = Get-Content -Raw -Encoding UTF8 $apiPath
$mainLuaText = Get-Content -Raw -Encoding UTF8 $mainLuaPath
$bootstrapText = Get-Content -Raw -Encoding UTF8 $bootstrapPath
$runtimeText = Get-Content -Raw -Encoding UTF8 $runtimePath
$missileSalvoText = Get-Content -Raw -Encoding UTF8 $missileSalvoPath
$voiceCatalogText = Get-Content -Raw -Encoding UTF8 $voiceCatalogPath
$voiceDirectorText = Get-Content -Raw -Encoding UTF8 $voiceDirectorPath
$voiceProductionText = $voiceCatalogText + "`n" + $voiceDirectorText +
    "`n" + $bootstrapText + "`n" + $runtimeText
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
    'self:key_down("LeftMouseButton")'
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
    'mounted_pickup_sphere_radius',
    'helicopter_ride_pickup_sphere_ready',
    'destroy_session_ride_pickup_sphere',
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
    'update_partner_hold_adapter',
    'human_partner_guarded_hold',
    'partner_interaction_latched',
    'self.actions:schedule_unique(',
    'self.actions:schedule_loop(',
    'suppress_mounted_ai_action_component_tick',
    'restore_mounted_ai_action_component_tick',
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
    'dismount_rider_state',
    'returned == true or riding_after == false',
    'contain_unconfirmed_dismount',
    'visual_restore_retry_limit = 20',
    'character_visual_matches',
    'update_proxy_cleanup',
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
    'ShooterStateLease.capture',
    'RIDE_MARKER_COMPONENT_CLASS',
    '/Script/Pal.PalRideMarkerComponent',
    'AddComponentByClass',
    'marker.RidePositionType = 2',
    'marker:K2_DestroyComponent(marker)',
    'self.ride_marker_created = true',
    'capture_native_ride_target_override',
    'clear_native_ride_target_override',
    'helicopter_transient_ride_marker_ready',
    'helicopter_ride_marker_create_failed',
    'current ~= snapshot.disabled_written',
    'mounted_ride_loss_timeout_seconds = 0.3',
    'PLAYER_SHOOT_DISABLE_FLAG = "ZSFHelicopterMounted"',
    'mounted_machinegun_shooter',
    'SetDisableShootFlag',
    'is_mounted_machinegun_shooter',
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
# E2 장착 살보의 핵심 계약(0.7): 살보 창 동안 패키지 런처를 게임 장착
# 파이프라인으로 실장착하고, 트리거 1회로 무기 BP 가 4연발을 스스로
# 발사하며, 복귀 꼬리(소총 재생성 -> 재바인드 검증 -> 재점화 -> 프로브)
# 가 모든 종단 경로에서 실행되어야 한다.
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
    'burst_stalled',
    'BURST_STALL_MS',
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
    'SetComponentTickEnabled'
)) {
    if ($missileSalvoText -match [regex]::Escape($forbiddenMissileSalvoToken)) {
        Add-Failure "lua_missile_salvo_weapon_mutation_present token=$forbiddenMissileSalvoToken"
    }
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
    'bonus_rocket_wrong_shooter',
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
        $leaseOutput = @(
            & $LuaInterpreter 'tests\p2_shooter_state_lease_test.lua' 2>&1
        )
        if ($LASTEXITCODE -ne 0 -or
            ($leaseOutput -join "`n") -notmatch
                'PASS p2_shooter_state_lease_test') {
            Add-Failure "lua_shooter_state_lease_test_failed output=$($leaseOutput -join ' | ')"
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
    if (Test-Path -LiteralPath $activePalSchemaRoot -PathType Container) {
        foreach ($activeFile in Get-ChildItem -LiteralPath $activePalSchemaRoot -Recurse -File) {
            $relative = $activeFile.FullName.Substring($activePalSchemaRoot.Length + 1)
            if ($expectedActiveSchemaFiles -notcontains $relative) {
                Add-Failure "active_palschema_extra relative=$relative"
            }
        }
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
