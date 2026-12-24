[CmdletBinding()]
param(
    [string]$LogicPak,
    [string]$GameRoot = 'E:\SteamLibrary\steamapps\common\Palworld',
    [string]$Mappings
)

$ErrorActionPreference = 'Stop'
$projectileRepo = Split-Path -Parent $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($LogicPak)) {
    $LogicPak = Join-Path $projectileRepo 'LogicMods\ZoeSupportFire.pak'
}
if ([string]::IsNullOrWhiteSpace($Mappings)) {
    $Mappings = Join-Path $projectileRepo 'NativeAssets\Compatibility104\Pal-1.0.4.usmap'
}
$projectileWriter = Join-Path $PSScriptRoot 'UAssetWriter\bin\Release\net8.0\UAssetWriter.exe'
$projectileRepak = Join-Path $GameRoot 'Mods\Tools\repak\repak.exe'
foreach ($required in @($LogicPak, $Mappings, $projectileWriter, $projectileRepak)) {
    if (-not (Test-Path -LiteralPath $required -PathType Leaf)) {
        throw "Projectile compatibility input is missing: $required"
    }
}
$projectileMapCopy = & (Join-Path $PSScriptRoot 'Get-AssetValidationMapping.ps1') `
    -SourcePath $Mappings
$projectileWork = Join-Path $projectileRepo `
    ('Build\Projectile104Validation-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $projectileWork | Out-Null
try {
    $projectileSpecs = @(
        @{ Path = 'Pal/Content/Mods/ZoeSupportFire/Weapons/ZoePinkFragGrenade/Blueprints/BP_ZoePinkFragGrenade_NPC'; Values = @{ InitialSpeed = 1500.0; MaxSpeed = 1500.0; bRotationFollowsVelocity = $false }; Size = 19 }
        @{ Path = 'Pal/Content/Mods/ZoeSupportFire/Weapons/ZoePinkFragGrenade/Blueprints/BP_ZoePinkFragGrenade'; Values = @{}; Size = 10 }
        @{ Path = 'Pal/Content/Mods/ZoeSupportFire/Weapons/ZoeMultiGuidedMissileLauncher/Blueprints/BP_ZoeMultiGuidedMissileProjectile'; Values = @{}; Size = 10 }
    )
    $projectileUnpack = @('unpack', '-q', '-f', '-o', $projectileWork)
    foreach ($spec in $projectileSpecs) {
        foreach ($extension in @('.uasset', '.uexp')) {
            $projectileUnpack += @('-i', ($spec.Path + $extension))
        }
    }
    & $projectileRepak @projectileUnpack $LogicPak
    if ($LASTEXITCODE -ne 0) { throw 'Projectile compatibility extraction failed.' }

    foreach ($spec in $projectileSpecs) {
        $projectileAsset = Join-Path $projectileWork ($spec.Path + '.uasset')
        $projectileJson = $projectileAsset + '.json'
        & $projectileWriter dump $projectileAsset $projectileMapCopy $projectileJson | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "Projectile decode failed: $($spec.Path)" }
        $projectileDocument = Get-Content -LiteralPath $projectileJson -Raw -Encoding UTF8 | ConvertFrom-Json
        $projectileExports = @($projectileDocument.Exports | Where-Object { $_.ObjectName -eq 'ProjectileComp' })
        if ($projectileExports.Count -ne 1) { throw "Expected one ProjectileComp: $($spec.Path)" }
        $projectileExport = $projectileExports[0]
        if ($projectileExport.'$type' -ne 'UAssetAPI.ExportTypes.NormalExport, UAssetAPI') {
            throw "ProjectileComp cannot deserialize with the current game mapping (RawExport): $($spec.Path)"
        }
        $projectileClassIndex = [int]$projectileExport.ClassIndex
        if ($projectileClassIndex -ge 0 -or
            $projectileDocument.Imports[-$projectileClassIndex - 1].ObjectName -ne 'PalProjectileMovementComponent') {
            throw "ProjectileComp native class mismatch: $($spec.Path)"
        }
        # These native components retain the same four-byte zero trailer as the
        # working pre-update asset; only the unversioned property skip changed.
        if ($projectileExport.SerialSize -ne $spec.Size -or
            [string]$projectileExport.Extras -ne 'AAAAAA==') {
            throw "ProjectileComp serialized size/trailing bytes mismatch: $($spec.Path)"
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
    if (Test-Path -LiteralPath $projectileWork) {
        try { Remove-Item -LiteralPath $projectileWork -Recurse -Force }
        catch { Write-Warning "Temporary folder was not removed: $projectileWork ($_)" }
    }
}
Write-Output 'PROJECTILE104 parsed_components=3 npc_movement_values=preserved serialized_sizes=verified'
