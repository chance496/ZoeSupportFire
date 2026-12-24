[CmdletBinding()]
param(
    [string]$LogicPak,
    [string]$GameRoot = 'E:\SteamLibrary\steamapps\common\Palworld',
    [string]$Mappings
)

# A game update can break cooked assets in two ways: a native parent class gains
# a property (index-based storage then crashes the world load, as in 1.0.4 and
# 1.1), or a referenced game package moves. Run this after every game update.
$ErrorActionPreference = 'Stop'
$assetRepo = Split-Path -Parent $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($LogicPak)) {
    $LogicPak = Join-Path $assetRepo 'LogicMods\ZoeSupportFire.pak'
}
if ([string]::IsNullOrWhiteSpace($Mappings)) {
    $Mappings = Join-Path $assetRepo 'NativeAssets\Compatibility111\Pal-1.1.1.usmap'
}
$assetWriter = Join-Path $PSScriptRoot 'UAssetWriter\bin\Release\net8.0\UAssetWriter.exe'
$assetRepak = Join-Path $GameRoot 'Mods\Tools\repak\repak.exe'
$gamePak = Join-Path $GameRoot 'Pal\Content\Paks\Pal-Windows.pak'
foreach ($required in @($LogicPak, $Mappings, $assetWriter, $assetRepak, $gamePak)) {
    if (-not (Test-Path -LiteralPath $required -PathType Leaf)) {
        throw "Asset compatibility input is missing: $required"
    }
}
$assetMapCopy = & (Join-Path $PSScriptRoot 'Get-AssetValidationMapping.ps1') `
    -SourcePath $Mappings
$assetWork = Join-Path $assetRepo `
    ('Build\GameAssetCompatibility-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $assetWork | Out-Null
try {
    $assetRoot = Join-Path $assetWork 'Assets'
    $gameList = Join-Path $assetWork 'game-files.txt'
    & $assetRepak unpack -q -f -o $assetRoot $LogicPak
    if ($LASTEXITCODE -ne 0) { throw 'Asset compatibility extraction failed.' }
    [IO.File]::WriteAllLines($gameList, [string[]]@(& $assetRepak list $gamePak))
    if ($LASTEXITCODE -ne 0) { throw 'Game PAK listing failed.' }

    $layoutOutput = @(& $assetWriter check-game-layout $assetMapCopy $assetRoot $gameList 2>&1)
    $layoutOutput | Write-Output
    if ($LASTEXITCODE -ne 0) { throw 'Packaged assets do not match the installed game.' }

    # Zoe punches again when an update renames these: Scripts\zsf\combat\shooting_end.lua clears the
    # timers of the shooting action by name, and lets go of the trigger when a rifle comes into her hand.
    $shootingNames = [ordered]@{
        'Pal/Content/Pal/Blueprint/Action/NPC/BP_NPCAction_WeaponUse.uasset' = @(
            'MoveToRange', 'StartShoot', 'RequestEndAction', 'OnReloadMotionEnd', 'SetEndAction')
        'Pal/Content/Pal/Blueprint/Weapon/BP_AssaultRifleBase.uasset' = @('OnAttachWeapon')
    }
    $gameCopy = Join-Path $assetWork 'Game'
    $include = @($shootingNames.Keys | ForEach-Object { '-i'; $_ })
    & $assetRepak unpack -q -f @include -o $gameCopy $gamePak
    if ($LASTEXITCODE -ne 0) { throw 'Shooting blueprint extraction failed.' }
    foreach ($blueprint in $shootingNames.Keys) {
        $stored = [Text.Encoding]::GetEncoding(28591).GetString(
            [IO.File]::ReadAllBytes((Join-Path $gameCopy $blueprint)))
        foreach ($name in $shootingNames[$blueprint]) {
            if (-not $stored.Contains([string][char]($name.Length + 1) + "`0`0`0" + $name + "`0")) {
                throw "The game's $blueprint has no $name (shooting_end.lua)."
            }
        }
    }

    # The grenade throw depends on these three values.
    $projectileSpecs = @(
        @{ Path = 'ZoePinkFragGrenade/Blueprints/BP_ZoePinkFragGrenade_NPC'; Values = @{ InitialSpeed = 1500.0; MaxSpeed = 1500.0; bRotationFollowsVelocity = $false } }
        @{ Path = 'ZoePinkFragGrenade/Blueprints/BP_ZoePinkFragGrenade'; Values = @{} }
        @{ Path = 'ZoeMultiGuidedMissileLauncher/Blueprints/BP_ZoeMultiGuidedMissileProjectile'; Values = @{} }
    )
    foreach ($spec in $projectileSpecs) {
        $projectileAsset = Join-Path $assetRoot `
            ('Pal/Content/Mods/ZoeSupportFire/Weapons/' + $spec.Path + '.uasset')
        $projectileJson = $projectileAsset + '.json'
        & $assetWriter dump $projectileAsset $assetMapCopy $projectileJson | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "Projectile decode failed: $($spec.Path)" }
        $projectileDocument = Get-Content -LiteralPath $projectileJson -Raw -Encoding UTF8 | ConvertFrom-Json
        $projectileExports = @($projectileDocument.Exports | Where-Object { $_.ObjectName -eq 'ProjectileComp' })
        if ($projectileExports.Count -ne 1) { throw "Expected one ProjectileComp: $($spec.Path)" }
        $projectileExport = $projectileExports[0]
        if ($projectileExport.'$type' -ne 'UAssetAPI.ExportTypes.NormalExport, UAssetAPI') {
            throw "ProjectileComp cannot be read (RawExport): $($spec.Path)"
        }
        $projectileClassIndex = [int]$projectileExport.ClassIndex
        if ($projectileClassIndex -ge 0 -or
            $projectileDocument.Imports[-$projectileClassIndex - 1].ObjectName -ne 'PalProjectileMovementComponent') {
            throw "ProjectileComp native class mismatch: $($spec.Path)"
        }
        $projectileValues = @{}
        foreach ($property in $projectileExport.Data) { $projectileValues[$property.Name] = $property.Value }
        if ($projectileValues.Count -ne $spec.Values.Count) {
            throw "ProjectileComp property count mismatch: $($spec.Path)"
        }
        foreach ($key in $spec.Values.Keys) {
            if (-not $projectileValues.ContainsKey($key) -or $projectileValues[$key] -ne $spec.Values[$key]) {
                throw "ProjectileComp property differs: $($spec.Path).$key"
            }
        }
    }
} finally {
    # A failed cleanup must not replace the check result, so only warn.
    if (Test-Path -LiteralPath $assetWork) {
        try { Remove-Item -LiteralPath $assetWork -Recurse -Force }
        catch { Write-Warning "Temporary folder was not removed: $assetWork ($_)" }
    }
}
Write-Output 'GAME_ASSETS PASS layout=current packages=present projectile_components=3 npc_movement_values=preserved shooting_names=6'
