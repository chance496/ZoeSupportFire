[CmdletBinding()]
param(
    [string]$GameRoot = 'E:\SteamLibrary\steamapps\common\Palworld',
    [string]$Repak =
        'E:\SteamLibrary\steamapps\common\Palworld\Mods\Tools\repak\repak.exe',
    [string]$Mappings =
        'E:\SteamLibrary\steamapps\common\Palworld\Mods\Tools\UAssetGUI\Mappings.usmap',
    [string]$OutputRoot,
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
$sourcePak = Join-Path $GameRoot 'Pal\Content\Paks\Pal-Windows.pak'
$writerProject = Join-Path $projectRoot 'Tools\UAssetWriter\UAssetWriter.csproj'
$writer = Join-Path $projectRoot `
    'Tools\UAssetWriter\bin\Release\net8.0\UAssetWriter.exe'
$sourcePackagePath =
    '/Game/Pal/Blueprint/Character/Machine/CombatHeli/' +
    'BP_CombatHeliRpidWeaponComponent'
$sourceRelativePackage =
    'Pal\Content\Pal\Blueprint\Character\Machine\CombatHeli\' +
    'BP_CombatHeliRpidWeaponComponent'
$destinationPackageRoot = '/Game/Mods/ZoeSupportFire/Helicopter/Weapons'
$baseAssetName = 'BP_ZSFMountedMinigunComponent'
$shootInterval = 0.05
$fixedDamage = 48
$bulletSpeed = 30000.0
$bulletAngle = 5.0
$sourceBulletClass =
    '/Game/Pal/Blueprint/OilRig/Cannon/' +
    'BP_AAMachineGunBullet.BP_AAMachineGunBullet_C'
$mountedBulletClass =
    '/Game/Pal/Blueprint/Weapon/Bullet/' +
    'BP_NormalBullet_NPC.BP_NormalBullet_NPC_C'
if ([string]::IsNullOrWhiteSpace($OutputRoot)) {
    $OutputRoot = Join-Path $projectRoot `
        'NativeAssets\ZoeMountedMinigunComponent\PakRoot'
}
$outputDirectory = Join-Path $OutputRoot `
    'Pal\Content\Mods\ZoeSupportFire\Helicopter\Weapons'
$variantSpecs = @(
    [pscustomobject]@{
        Damage = $fixedDamage
        AssetName = $baseAssetName
        PackagePath = "$destinationPackageRoot/$baseAssetName"
        UAsset = Join-Path $outputDirectory "$baseAssetName.uasset"
        UExp = Join-Path $outputDirectory "$baseAssetName.uexp"
        Json = $null
    }
)
$obsoleteDamagePresets = @(10, 20, 30, 40, 60, 80, 100, 150, 200, 300, 500, 800)
$obsoleteVariantFiles = @($obsoleteDamagePresets | ForEach-Object {
    $obsoleteName = '{0}_D{1:D3}' -f $baseAssetName, $_
    @(
        (Join-Path $outputDirectory "$obsoleteName.uasset")
        (Join-Path $outputDirectory "$obsoleteName.uexp")
    )
})
$provenancePath = Join-Path $projectRoot `
    'NativeAssets\ZoeMountedMinigunComponent\PROVENANCE.json'

foreach ($required in @($sourcePak, $Repak, $Mappings, $writerProject)) {
    if (-not (Test-Path -LiteralPath $required -PathType Leaf)) {
        throw "Required mounted-minigun build input is missing: $required"
    }
}
foreach ($target in @($variantSpecs | ForEach-Object {
    @($_.UAsset, $_.UExp)
}) + @($provenancePath)) {
    if ((Test-Path -LiteralPath $target -PathType Leaf) -and -not $Force) {
        throw "Output already exists; pass -Force to replace the exact target: $target"
    }
}
$obsoletePresent = @($obsoleteVariantFiles | Where-Object {
    Test-Path -LiteralPath $_ -PathType Leaf
})
if ($obsoletePresent.Count -gt 0 -and -not $Force) {
    throw 'Obsolete damage-variant assets exist; pass -Force to remove them'
}
if ($Force) {
    $allowedOutputPrefix = [IO.Path]::GetFullPath($outputDirectory).TrimEnd('\') + '\'
    foreach ($obsoleteFile in $obsoletePresent) {
        $resolvedObsolete = [IO.Path]::GetFullPath($obsoleteFile)
        if (-not $resolvedObsolete.StartsWith(
                $allowedOutputPrefix,
                [StringComparison]::OrdinalIgnoreCase
            )) {
            throw "Unsafe obsolete minigun target: $resolvedObsolete"
        }
        Remove-Item -LiteralPath $resolvedObsolete -Force
    }
}

$buildRoot = Join-Path $projectRoot 'Build'
New-Item -ItemType Directory -Path $buildRoot -Force | Out-Null
$suffix = '{0}-{1}' -f (Get-Date -Format 'yyyyMMdd-HHmmss'),
    ([Guid]::NewGuid().ToString('N').Substring(0, 8))
$workRoot = Join-Path $buildRoot "ZSFMountedMinigunComponent-$suffix"
$extractRoot = Join-Path $workRoot 'Stock'
$sourceJson = Join-Path $workRoot `
    'BP_CombatHeliRpidWeaponComponent.stock.json'
New-Item -ItemType Directory -Path $extractRoot -Force | Out-Null
New-Item -ItemType Directory -Path $outputDirectory -Force | Out-Null

& $Repak unpack $sourcePak -o $extractRoot `
    -i "$sourceRelativePackage.uasset" `
    -i "$sourceRelativePackage.uexp" -q
if ($LASTEXITCODE -ne 0) {
    throw 'Stock rapid-weapon component extraction failed'
}
$sourceUasset = Join-Path $extractRoot "$sourceRelativePackage.uasset"
$sourceUexp = Join-Path $extractRoot "$sourceRelativePackage.uexp"
foreach ($required in @($sourceUasset, $sourceUexp)) {
    if (-not (Test-Path -LiteralPath $required -PathType Leaf)) {
        throw "Extracted rapid-weapon component file is missing: $required"
    }
}

& dotnet build $writerProject -c Release --no-restore
if ($LASTEXITCODE -ne 0 -or
    -not (Test-Path -LiteralPath $writer -PathType Leaf)) {
    throw 'UAssetWriter Release build failed'
}
& $writer dump $sourceUasset $Mappings $sourceJson
if ($LASTEXITCODE -ne 0) {
    throw 'Stock rapid-weapon JSON inspection failed'
}

$sourceDocument = Get-Content -LiteralPath $sourceJson -Raw -Encoding UTF8 |
    ConvertFrom-Json -Depth 100
$stockFunctions = @($sourceDocument.Exports | Where-Object {
    $_.ObjectName -in @('PullTrigger', 'ReleaseTrigger')
})
if ($stockFunctions.Count -ne 2) {
    throw 'Stock mounted-minigun trigger function closure is incomplete'
}
foreach ($function in $stockFunctions) {
    if ($function.FunctionFlags -ne
        'FUNC_Net, FUNC_NetReliable, FUNC_NetMulticast, FUNC_BlueprintCallable, FUNC_BlueprintEvent') {
        throw "Unexpected stock trigger flags: $($function.ObjectName)=$($function.FunctionFlags)"
    }
    $stockExtras = [Convert]::FromBase64String([string]$function.Extras)
    if ([long]$function.SerialSize -ne 54 -or
        $stockExtras.Length -ne 10 -or
        @($stockExtras | Where-Object { $_ -ne 0 }).Count -ne 0) {
        throw "Unexpected stock trigger serialization: $($function.ObjectName) size=$($function.SerialSize) extras=$($stockExtras.Length)"
    }
}

$variantOutputs = @()
foreach ($spec in $variantSpecs) {
    $spec.Json = Join-Path $workRoot `
        ("{0}.patched.json" -f $spec.AssetName)
    & $writer clone-zsf-mounted-minigun-component `
        $sourceUasset $Mappings $spec.UAsset $spec.PackagePath `
        $spec.AssetName $shootInterval $spec.Damage $bulletSpeed $bulletAngle
    if ($LASTEXITCODE -ne 0) {
        throw "Mounted minigun component clone failed: damage=$($spec.Damage)"
    }
    foreach ($required in @($spec.UAsset, $spec.UExp)) {
        if (-not (Test-Path -LiteralPath $required -PathType Leaf)) {
            throw "Cloned mounted minigun component file is missing: $required"
        }
    }
    & $writer verify-zsf-mounted-minigun-component `
        $spec.UAsset $Mappings $spec.PackagePath $spec.AssetName `
        $shootInterval $spec.Damage $bulletSpeed $bulletAngle
    if ($LASTEXITCODE -ne 0) {
        throw "Mounted minigun component verification failed: damage=$($spec.Damage)"
    }
    & $writer dump $spec.UAsset $Mappings $spec.Json
    if ($LASTEXITCODE -ne 0) {
        throw "Cloned mounted-minigun JSON inspection failed: damage=$($spec.Damage)"
    }

    $patchedDocument = Get-Content -LiteralPath $spec.Json -Raw -Encoding UTF8 |
        ConvertFrom-Json -Depth 100
    if ($sourceDocument.Exports.Count -ne $patchedDocument.Exports.Count -or
        $sourceDocument.Imports.Count -ne $patchedDocument.Imports.Count) {
        throw "Mounted-minigun clone changed the import/export closure: damage=$($spec.Damage)"
    }
    $localFunctions = @($patchedDocument.Exports | Where-Object {
        $_.ObjectName -in @('PullTrigger', 'ReleaseTrigger')
    })
    if ($localFunctions.Count -ne 2) {
        throw "Mounted-minigun local trigger closure is incomplete: damage=$($spec.Damage)"
    }
    foreach ($function in $localFunctions) {
        if ($function.FunctionFlags -ne
            'FUNC_BlueprintCallable, FUNC_BlueprintEvent') {
            throw "Unexpected local trigger flags: $($function.ObjectName)=$($function.FunctionFlags)"
        }
        $localExtras = [Convert]::FromBase64String([string]$function.Extras)
        if ([long]$function.SerialSize -ne 52 -or
            $localExtras.Length -ne 8 -or
            @($localExtras | Where-Object { $_ -ne 0 }).Count -ne 0) {
            throw "Unexpected local trigger serialization: $($function.ObjectName) size=$($function.SerialSize) extras=$($localExtras.Length)"
        }
    }
    $variantOutputs += [ordered]@{
        damage = $spec.Damage
        shoot_interval = $shootInterval
        bullet_speed = $bulletSpeed
        bullet_angle = $bulletAngle
        bullet_class = $mountedBulletClass
        asset_name = $spec.AssetName
        asset_path = $spec.PackagePath
        generated_class = "$($spec.AssetName)_C"
        uasset_sha256 = (Get-FileHash -LiteralPath $spec.UAsset `
            -Algorithm SHA256).Hash
        uexp_sha256 = (Get-FileHash -LiteralPath $spec.UExp `
            -Algorithm SHA256).Hash
        imports = $patchedDocument.Imports.Count
        exports = $patchedDocument.Exports.Count
    }
}

$sourcePakInfo = Get-Item -LiteralPath $sourcePak
$baseOutput = @($variantOutputs | Where-Object {
    $_.damage -eq $fixedDamage
})[0]
$provenance = [ordered]@{
    asset_path = $baseOutput.asset_path
    source_asset_path = $sourcePackagePath
    generated_class = $baseOutput.generated_class
    deployment_scope =
        'Zoe mounted session only; no stock CombatHeli package overlay'
    source = [ordered]@{
        game_pak = $sourcePakInfo.FullName
        game_pak_bytes = $sourcePakInfo.Length
        game_pak_last_write_time_utc =
            $sourcePakInfo.LastWriteTimeUtc.ToString('o')
        uasset_sha256 = (Get-FileHash -LiteralPath $sourceUasset `
            -Algorithm SHA256).Hash
        uexp_sha256 = (Get-FileHash -LiteralPath $sourceUexp `
            -Algorithm SHA256).Hash
        imports = $sourceDocument.Imports.Count
        exports = $sourceDocument.Exports.Count
        trigger_flags =
            'Net|NetReliable|NetMulticast|BlueprintCallable|BlueprintEvent'
        bullet_class = $sourceBulletClass
    }
    patch = [ordered]@{
        trigger_functions = @('PullTrigger', 'ReleaseTrigger')
        removed_flags = @('Net', 'NetReliable', 'NetMulticast')
        retained_flags = @('BlueprintCallable', 'BlueprintEvent')
        removed_rep_offset_bytes_per_function = 2
        local_function_serial_size = 52
        local_function_extras_bytes = 8
        timer_and_shoot_bullet_bytecode = 'preserved'
        manual_ubergraph_entry_dispatch = $false
        stats_source = 'blueprint_class_default_object'
        damage_mode = 'fixed_no_user_option'
        shoot_interval = $shootInterval
        fixed_damage = $fixedDamage
        bullet_speed = $bulletSpeed
        bullet_angle = $bulletAngle
        bullet_class = $mountedBulletClass
        bullet_target_filter = 'stock_npc_owner_faction_damage_path'
        damage_presets = @()
    }
    output = [ordered]@{
        uasset_sha256 = $baseOutput.uasset_sha256
        uexp_sha256 = $baseOutput.uexp_sha256
        imports = $baseOutput.imports
        exports = $baseOutput.exports
        bullet_class = $mountedBulletClass
    }
    outputs = $variantOutputs
    work_root = $workRoot
}
New-Item -ItemType Directory -Path (Split-Path -Parent $provenancePath) `
    -Force | Out-Null
$provenanceJson = $provenance | ConvertTo-Json -Depth 8
[IO.File]::WriteAllText(
    $provenancePath,
    $provenanceJson + [Environment]::NewLine,
    [Text.UTF8Encoding]::new($false)
)

[pscustomobject]@{
    UAsset = @($variantSpecs | Where-Object {
        $_.Damage -eq $fixedDamage
    })[0].UAsset
    UExp = @($variantSpecs | Where-Object {
        $_.Damage -eq $fixedDamage
    })[0].UExp
    UAssetSHA256 = $provenance.output.uasset_sha256
    UExpSHA256 = $provenance.output.uexp_sha256
    Variants = $variantOutputs
    Provenance = $provenancePath
    WorkRoot = $workRoot
}
