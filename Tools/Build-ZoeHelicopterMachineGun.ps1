[CmdletBinding()]
param(
    [string]$GameRoot = 'E:\SteamLibrary\steamapps\common\Palworld',
    [string]$Repak =
        'E:\SteamLibrary\steamapps\common\Palworld\Mods\Tools\repak\repak.exe',
    [string]$Mappings =
        'E:\SteamLibrary\steamapps\common\Palworld\Mods\Tools\UAssetGUI\Mappings.usmap',
    [string]$OutputRoot,
    [double]$FireIntervalSeconds = 0.1,
    [int]$BaseDamage = 48,
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
$sourcePak = Join-Path $GameRoot 'Pal\Content\Paks\Pal-Windows.pak'
$writerProject = Join-Path $projectRoot 'Tools\UAssetWriter\UAssetWriter.csproj'
$writer = Join-Path $projectRoot `
    'Tools\UAssetWriter\bin\Release\net8.0\UAssetWriter.exe'
$sourcePackagePath =
    '/Game/Pal/Blueprint/Weapon/NPCWeapon/BP_AssaultRifle_NPC_GrassBoss'
$sourceRelativePackage =
    'Pal\Content\Pal\Blueprint\Weapon\NPCWeapon\BP_AssaultRifle_NPC_GrassBoss'
$packagePath =
    '/Game/Mods/ZoeSupportFire/Helicopter/Weapons/BP_ZSFHelicopterMachineGun'
$assetName = 'BP_ZSFHelicopterMachineGun'
if ([string]::IsNullOrWhiteSpace($OutputRoot)) {
    $OutputRoot = Join-Path $projectRoot `
        'NativeAssets\ZoeHelicopterMachineGun\PakRoot'
}
$outputDirectory = Join-Path $OutputRoot `
    'Pal\Content\Mods\ZoeSupportFire\Helicopter\Weapons'
$outputUasset = Join-Path $outputDirectory "$assetName.uasset"
$outputUexp = Join-Path $outputDirectory "$assetName.uexp"
$provenancePath = Join-Path $projectRoot `
    'NativeAssets\ZoeHelicopterMachineGun\PROVENANCE.json'

foreach ($required in @($sourcePak, $Repak, $Mappings, $writerProject)) {
    if (-not (Test-Path -LiteralPath $required -PathType Leaf)) {
        throw "Required machine-gun build input is missing: $required"
    }
}
if ($FireIntervalSeconds -lt 0.05 -or $FireIntervalSeconds -gt 0.2) {
    throw 'FireIntervalSeconds must stay in the inclusive 0.05..0.2 range'
}
if ($BaseDamage -lt 40 -or $BaseDamage -gt 80) {
    throw 'BaseDamage must stay in the inclusive 40..80 range'
}
foreach ($target in @($outputUasset, $outputUexp, $provenancePath)) {
    if ((Test-Path -LiteralPath $target -PathType Leaf) -and -not $Force) {
        throw "Output already exists; pass -Force to replace the exact target: $target"
    }
}

$buildRoot = Join-Path $projectRoot 'Build'
New-Item -ItemType Directory -Path $buildRoot -Force | Out-Null
$suffix = '{0}-{1}' -f (Get-Date -Format 'yyyyMMdd-HHmmss'),
    ([Guid]::NewGuid().ToString('N').Substring(0, 8))
$workRoot = Join-Path $buildRoot "ZoeHelicopterMachineGun-$suffix"
$extractRoot = Join-Path $workRoot 'Stock'
$sourceJson = Join-Path $workRoot 'BP_AssaultRifle_NPC_GrassBoss.stock.json'
$patchedJson = Join-Path $workRoot 'BP_AssaultRifle_NPC_GrassBoss.patched.json'
New-Item -ItemType Directory -Path $extractRoot -Force | Out-Null
New-Item -ItemType Directory -Path $outputDirectory -Force | Out-Null

& $Repak unpack $sourcePak -o $extractRoot `
    -i "$sourceRelativePackage.uasset" `
    -i "$sourceRelativePackage.uexp" -q
if ($LASTEXITCODE -ne 0) {
    throw 'Stock Zoe rifle extraction failed'
}
$sourceUasset = Join-Path $extractRoot "$sourceRelativePackage.uasset"
$sourceUexp = Join-Path $extractRoot "$sourceRelativePackage.uexp"
foreach ($required in @($sourceUasset, $sourceUexp)) {
    if (-not (Test-Path -LiteralPath $required -PathType Leaf)) {
        throw "Extracted stock Zoe rifle file is missing: $required"
    }
}

& dotnet build $writerProject -c Release --no-restore
if ($LASTEXITCODE -ne 0 -or
    -not (Test-Path -LiteralPath $writer -PathType Leaf)) {
    throw 'UAssetWriter Release build failed'
}
& $writer clone-zoe-machinegun $sourceUasset $Mappings $outputUasset `
    $packagePath $assetName $FireIntervalSeconds $BaseDamage
if ($LASTEXITCODE -ne 0) {
    throw 'Zoe helicopter machine-gun Blueprint clone failed'
}
foreach ($required in @($outputUasset, $outputUexp)) {
    if (-not (Test-Path -LiteralPath $required -PathType Leaf)) {
        throw "Patched Zoe rifle file is missing: $required"
    }
}
& $writer verify-zoe-machinegun $outputUasset $Mappings `
    $FireIntervalSeconds $BaseDamage 4.0 $packagePath
if ($LASTEXITCODE -ne 0) {
    throw 'Zoe helicopter machine-gun Blueprint verification failed'
}
& $writer dump $sourceUasset $Mappings $sourceJson
if ($LASTEXITCODE -ne 0) {
    throw 'Stock Zoe rifle JSON inspection failed'
}
& $writer dump $outputUasset $Mappings $patchedJson
if ($LASTEXITCODE -ne 0) {
    throw 'Patched Zoe rifle JSON inspection failed'
}

$sourceDocument = Get-Content -LiteralPath $sourceJson -Raw -Encoding UTF8 |
    ConvertFrom-Json -Depth 100
$patchedDocument = Get-Content -LiteralPath $patchedJson -Raw -Encoding UTF8 |
    ConvertFrom-Json -Depth 100
if ($sourceDocument.Exports.Count -ne $patchedDocument.Exports.Count -or
    $sourceDocument.Imports.Count -ne $patchedDocument.Imports.Count) {
    throw 'Patched Zoe rifle changed the import/export closure'
}

$sourcePakInfo = Get-Item -LiteralPath $sourcePak
$provenance = [ordered]@{
    asset_path = $packagePath
    source_asset_path = $sourcePackagePath
    generated_class = "${assetName}_C"
    deployment_scope = 'mounted-only item swap; stock Zoe rifle is not overlaid'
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
    }
    tuning = [ordered]@{
        fire_interval_seconds_stock = 0.2
        fire_interval_seconds = $FireIntervalSeconds
        rounds_per_minute = [math]::Round(60.0 / $FireIntervalSeconds, 2)
        base_damage_stock = 40
        base_damage = $BaseDamage
        blur_angle_stock = 4.0
        blur_angle = 4.0
    }
    output = [ordered]@{
        uasset_sha256 = (Get-FileHash -LiteralPath $outputUasset `
            -Algorithm SHA256).Hash
        uexp_sha256 = (Get-FileHash -LiteralPath $outputUexp `
            -Algorithm SHA256).Hash
    }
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
    UAsset = $outputUasset
    UExp = $outputUexp
    FireIntervalSeconds = $FireIntervalSeconds
    RoundsPerMinute = [math]::Round(60.0 / $FireIntervalSeconds, 2)
    BaseDamage = $BaseDamage
    UAssetSHA256 = $provenance.output.uasset_sha256
    UExpSHA256 = $provenance.output.uexp_sha256
    Provenance = $provenancePath
    WorkRoot = $workRoot
}
