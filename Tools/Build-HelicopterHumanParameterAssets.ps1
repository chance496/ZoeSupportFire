[CmdletBinding()]
param(
    [string]$PalPak = 'E:\SteamLibrary\steamapps\common\Palworld\Pal\Content\Paks\Pal-Windows.pak',
    [string]$Repak = 'E:\SteamLibrary\steamapps\common\Palworld\Mods\Tools\repak\repak.exe',
    [string]$Mappings = 'E:\SteamLibrary\steamapps\common\Palworld\Mods\Tools\UAssetGUI\Mappings.usmap',
    [string]$UAssetWriter,
    [string]$OutputDirectory,
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($UAssetWriter)) {
    $UAssetWriter = Join-Path $PSScriptRoot `
        'UAssetWriter\bin\Debug\net8.0\UAssetWriter.exe'
}
if ([string]::IsNullOrWhiteSpace($OutputDirectory)) {
    $OutputDirectory = Join-Path $projectRoot `
        'NativeAssets\ZoeHelicopterHumanParameter'
}
foreach ($required in @($PalPak, $Repak, $Mappings, $UAssetWriter)) {
    if (-not (Test-Path -LiteralPath $required -PathType Leaf)) {
        throw "Required human-parameter build input is missing: $required"
    }
}

$schemaPath = Join-Path $projectRoot 'PalSchema\raw\human_parameter.json'
if (-not (Test-Path -LiteralPath $schemaPath -PathType Leaf)) {
    throw "Human-parameter schema is missing: $schemaPath"
}
$schema = Get-Content -LiteralPath $schemaPath -Raw -Encoding UTF8 |
    ConvertFrom-Json

$tableSpecs = @(
    [pscustomobject]@{
        Name = 'DT_PalHumanParameter_Common'
        RelativeBase =
            'Pal\Content\Pal\DataTable\Character\DT_PalHumanParameter_Common'
        Values = $schema.DT_PalHumanParameter_Common.GrassBoss
    },
    [pscustomobject]@{
        Name = 'DT_PalHumanParameter'
        RelativeBase =
            'Pal\Content\Pal\DataTable\Character\DT_PalHumanParameter'
        Values = $schema.DT_PalHumanParameter.GrassBoss
    }
)
$fieldNames = @(
    'OverridePartnerSkillNameTextID',
    'OverridePartnerSkillDescTextID'
)

$buildRoot = Join-Path $projectRoot 'Build'
New-Item -ItemType Directory -Path $buildRoot -Force | Out-Null
$suffix = '{0}-{1}' -f (Get-Date -Format 'yyyyMMdd-HHmmss'),
    ([Guid]::NewGuid().ToString('N').Substring(0, 8))
$workRoot = Join-Path $buildRoot "HelicopterHumanParameter-$suffix"
$stockRoot = Join-Path $workRoot 'Stock'
$builtRoot = Join-Path $workRoot 'Built'
New-Item -ItemType Directory -Path $stockRoot -Force | Out-Null
New-Item -ItemType Directory -Path $builtRoot -Force | Out-Null

$unpackArgs = @('unpack', '-q', '-f', '-o', $stockRoot)
foreach ($spec in $tableSpecs) {
    $pakBase = $spec.RelativeBase.Replace('\', '/')
    $unpackArgs += @('-i', "$pakBase.uasset", '-i', "$pakBase.uexp")
}
$unpackArgs += $PalPak
& $Repak @unpackArgs
if ($LASTEXITCODE -ne 0) {
    throw "repak human-parameter extraction failed with exit code $LASTEXITCODE"
}

$builtFiles = @()
foreach ($spec in $tableSpecs) {
    $sourceAsset = Join-Path $stockRoot ($spec.RelativeBase + '.uasset')
    $sourceBulk = Join-Path $stockRoot ($spec.RelativeBase + '.uexp')
    foreach ($source in @($sourceAsset, $sourceBulk)) {
        if (-not (Test-Path -LiteralPath $source -PathType Leaf)) {
            throw "Stock human-parameter table was not extracted: $source"
        }
    }

    $jsonPath = Join-Path $workRoot ($spec.Name + '.json')
    & $UAssetWriter dump $sourceAsset $Mappings $jsonPath
    if ($LASTEXITCODE -ne 0) {
        throw "UAssetWriter dump failed with exit code $LASTEXITCODE"
    }
    $document = Get-Content -LiteralPath $jsonPath -Raw -Encoding UTF8 |
        ConvertFrom-Json
    if ($null -eq $document.Exports[0].Table) {
        throw "Cannot decode $($spec.Name) with mapping '$Mappings'. DumpUSMAP from the current game and pass its path with -Mappings; refusing RawExport fallback."
    }
    $rows = @($document.Exports[0].Table.Data)
    $grassBossRows = @($rows | Where-Object { $_.Name -eq 'GrassBoss' })
    if ($grassBossRows.Count -ne 1) {
        throw "Expected one GrassBoss row in $($spec.Name); got $($grassBossRows.Count)."
    }
    $row = $grassBossRows[0]
    foreach ($fieldName in $fieldNames) {
        $desired = [string]$spec.Values.$fieldName
        if ([string]::IsNullOrWhiteSpace($desired)) {
            throw "Schema value is missing: $($spec.Name).GrassBoss.$fieldName"
        }
        $properties = @($row.Value | Where-Object { $_.Name -eq $fieldName })
        if ($properties.Count -ne 1) {
            throw "Expected one $fieldName field in $($spec.Name); got $($properties.Count)."
        }
        $properties[0].Value = $desired
        $properties[0].IsZero = $false
        if ($document.NameMap -notcontains $desired) {
            $document.NameMap = @($document.NameMap) + $desired
        }
    }

    $patchedJson = Join-Path $workRoot ($spec.Name + '.patched.json')
    $document |
        ConvertTo-Json -Depth 100 |
        Set-Content -LiteralPath $patchedJson -Encoding UTF8

    $outputAsset = Join-Path $builtRoot ($spec.RelativeBase + '.uasset')
    New-Item -ItemType Directory -Path (Split-Path -Parent $outputAsset) `
        -Force | Out-Null
    & $UAssetWriter $patchedJson $outputAsset $Mappings
    if ($LASTEXITCODE -ne 0) {
        throw "UAssetWriter build failed with exit code $LASTEXITCODE"
    }

    $verificationJson = Join-Path $workRoot ($spec.Name + '.verified.json')
    & $UAssetWriter dump $outputAsset $Mappings $verificationJson
    if ($LASTEXITCODE -ne 0) {
        throw "UAssetWriter verification dump failed with exit code $LASTEXITCODE"
    }
    $verification = Get-Content -LiteralPath $verificationJson -Raw -Encoding UTF8 |
        ConvertFrom-Json
    if ($null -eq $verification.Exports[0].Table) {
        throw "Built human-parameter table did not decode: $($spec.Name)."
    }
    $verifiedRows = @(
        $verification.Exports[0].Table.Data |
            Where-Object { $_.Name -eq 'GrassBoss' }
    )
    if ($verifiedRows.Count -ne 1) {
        throw "Built table lost GrassBoss row: $($spec.Name)"
    }
    foreach ($fieldName in $fieldNames) {
        $desired = [string]$spec.Values.$fieldName
        $verifiedProperties = @(
            $verifiedRows[0].Value |
                Where-Object { $_.Name -eq $fieldName }
        )
        if ($verifiedProperties.Count -ne 1 -or
            [string]$verifiedProperties[0].Value -ne $desired) {
            throw "Built table verification failed: $($spec.Name).$fieldName"
        }
    }

    foreach ($extension in @('.uasset', '.uexp')) {
        $output = Join-Path $builtRoot ($spec.RelativeBase + $extension)
        if (-not (Test-Path -LiteralPath $output -PathType Leaf)) {
            throw "Built human-parameter output is missing: $output"
        }
        $builtFiles += $output
    }
}

if ($builtFiles.Count -ne 4) {
    throw "Expected four human-parameter payload files; got $($builtFiles.Count)."
}
foreach ($builtFile in $builtFiles) {
    $relative = $builtFile.Substring($builtRoot.Length).TrimStart('\', '/')
    $destination = Join-Path $OutputDirectory $relative
    if ((Test-Path -LiteralPath $destination -PathType Leaf) -and -not $Force) {
        throw "Human-parameter output already exists; pass -Force: $destination"
    }
    New-Item -ItemType Directory -Path (Split-Path -Parent $destination) `
        -Force | Out-Null
    Copy-Item -LiteralPath $builtFile -Destination $destination -Force
}

[pscustomobject]@{
    OutputDirectory = (Resolve-Path -LiteralPath $OutputDirectory).Path
    Files = $builtFiles.Count
    SourcePak = (Resolve-Path -LiteralPath $PalPak).Path
    SourcePakLastWriteTimeUtc =
        (Get-Item -LiteralPath $PalPak).LastWriteTimeUtc.ToString('o')
    Tables = @($tableSpecs.Name)
    Fields = $fieldNames
    WorkRoot = $workRoot
}
