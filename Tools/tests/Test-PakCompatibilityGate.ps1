[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
$compatGate = Join-Path (Split-Path -Parent $PSScriptRoot) 'Test-PakCompatibility.ps1'
$compatFixtures = @{
    Logic = @('Mods/ZoeSupportFire/Test.uasset')
    Native = @('Mods/ZoeSupportFire/UI/T_ZSFPartnerIcon.uasset', 'Mods/ZoeSupportFire/UI/T_ZSFPartnerIcon.uexp')
}
& $compatGate -PakEntries $compatFixtures | Out-Null
$compatRejected = 0
foreach ($compatBadPath in @(
    'Pal/DataTable/Item/DT_NewStockTable.uasset',
    'Mods/OtherMod/Weapon.uasset',
    'Mods/ZoeSupportFireOther/Weapon.uasset',
    'Mods/ZoeSupportFire/../../Pal/Weapon.uasset',
    'Pal/DataTable/Item/DT_ItemDataTable.ubulk',
    'Pal/DataTable/Item/DT_ItemDataTable.uasset',
    'Pal/DataTable/Item/DT_ItemDataTable_Common.uexp',
    'PalEditor/DataTable/DT_ItemActorClassDataTable.uasset'
)) {
    $compatCase = @{
        Logic = @($compatFixtures.Logic) + @($compatBadPath)
        Native = @($compatFixtures.Native)
    }
    $compatCaught = $false
    try { & $compatGate -PakEntries $compatCase | Out-Null }
    catch {
        if ($_.Exception.Message -notmatch 'PAK compatibility (unapproved external asset|invalid content-relative path)') {
            throw
        }
        $compatCaught = $true
        $compatRejected++
    }
    if (-not $compatCaught) { throw "Unapproved PAK fixture passed: $compatBadPath" }
}
$compatNativeRetired = @(
    'Pal/DataTable/Character/DT_PalHumanParameter',
    'Pal/DataTable/Character/DT_PalHumanParameter_Common',
    'Pal/DataTable/Text/DT_SkillNameText_Common',
    'Pal/DataTable/Text/DT_PalFirstActivatedInfoText',
    'L10N/ko/Pal/DataTable/Text/DT_SkillNameText_Common',
    'L10N/ko/Pal/DataTable/Text/DT_PalFirstActivatedInfoText',
    'Pal/Blueprint/Character/NPC/ShooterAnimeBP/BP_NPC_GrassBoss_ShooterAnime_None',
    'Pal/Texture/UI/InGame/SkillIcon/T_icon_skill_pal_SphereSaving'
)
foreach ($compatAsset in $compatNativeRetired) {
    foreach ($compatExtension in @('uasset', 'uexp')) {
        $compatCaught = $false
        try {
            & $compatGate -PakEntries @{
                Logic = @($compatFixtures.Logic)
                Native = @($compatFixtures.Native) + @("$compatAsset.$compatExtension")
            } | Out-Null
        } catch {
            if ($_.Exception.Message -notmatch 'PAK compatibility unapproved external asset') { throw }
            $compatCaught = $true
            $compatRejected++
        }
        if (-not $compatCaught) {
            throw "Retired Native override passed: $compatAsset.$compatExtension"
        }
    }
}
& $compatGate -PakEntries @{
    Logic = @($compatFixtures.Logic)
    Native = @('Mods/ZoeSupportFire/UI/T_ZSFPartnerIcon.uasset',
        'Mods/ZoeSupportFire/UI/T_ZSFPartnerIcon.uexp')
} | Out-Null
$compatWrongPakCaught = $false
try {
    & $compatGate -PakEntries @{
        Logic = @('Pal/Texture/UI/InGame/SkillIcon/T_icon_skill_pal_SphereSaving.uexp')
        Native = @($compatFixtures.Native)
    } | Out-Null
} catch {
    if ($_.Exception.Message -notmatch 'PAK compatibility unapproved external asset') { throw }
    $compatWrongPakCaught = $true
}
if (-not $compatWrongPakCaught) { throw 'A stock exception leaked into the other PAK.' }
Write-Output "PAK_COMPATIBILITY_TEST PASS allowed=2 rejected=$($compatRejected + 1)"
