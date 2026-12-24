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
        'NativeAssets\ZoeHelicopterLocalization'
}
foreach ($required in @($PalPak, $Repak, $Mappings, $UAssetWriter)) {
    if (-not (Test-Path -LiteralPath $required -PathType Leaf)) {
        throw "Required localization build input is missing: $required"
    }
}

# Windows PowerShell 5.1 treats a BOM-less script as the active ANSI code
# page. Read every user-facing string from the UTF-8 schema files instead of
# embedding Korean literals in this build script.
$globalTranslations = Get-Content -LiteralPath (
    Join-Path $projectRoot 'PalSchema\translations\global\zoe_support_fire.json'
) -Raw -Encoding UTF8 | ConvertFrom-Json
$koreanTranslations = Get-Content -LiteralPath (
    Join-Path $projectRoot 'PalSchema\translations\ko\zoe_support_fire.json'
) -Raw -Encoding UTF8 | ConvertFrom-Json

$tableSpecs = @(
    [pscustomobject]@{
        RelativeBase = 'Pal\Content\Pal\DataTable\Text\DT_SkillNameText_Common'
        Values = [ordered]@{
            PARTNERSKILL_ZoeSupportFire =
                $globalTranslations.DT_SkillNameText_Common.PARTNERSKILL_ZoeSupportFire
            ACTION_SKILL_ZoeHelicopterMachineGun =
                $globalTranslations.DT_SkillNameText_Common.ACTION_SKILL_ZoeHelicopterMachineGun
        }
    },
    [pscustomobject]@{
        RelativeBase = 'Pal\Content\Pal\DataTable\Text\DT_PalFirstActivatedInfoText'
        Values = [ordered]@{
            PAL_FIRST_SPAWN_DESC_ZoeSupportFire =
                $globalTranslations.DT_PalFirstActivatedInfoText.PAL_FIRST_SPAWN_DESC_ZoeSupportFire
            PARTNERSKILL_ZoeSupportFire =
                $globalTranslations.DT_PalFirstActivatedInfoText.PARTNERSKILL_ZoeSupportFire
        }
    },
    [pscustomobject]@{
        RelativeBase = 'Pal\Content\L10N\ko\Pal\DataTable\Text\DT_SkillNameText_Common'
        Values = [ordered]@{
            PARTNERSKILL_ZoeSupportFire =
                $koreanTranslations.DT_SkillNameText_Common.PARTNERSKILL_ZoeSupportFire
            ACTION_SKILL_ZoeHelicopterMachineGun =
                $koreanTranslations.DT_SkillNameText_Common.ACTION_SKILL_ZoeHelicopterMachineGun
        }
    },
    [pscustomobject]@{
        RelativeBase = 'Pal\Content\L10N\ko\Pal\DataTable\Text\DT_PalFirstActivatedInfoText'
        Values = [ordered]@{
            PAL_FIRST_SPAWN_DESC_ZoeSupportFire =
                $koreanTranslations.DT_PalFirstActivatedInfoText.PAL_FIRST_SPAWN_DESC_ZoeSupportFire
            PARTNERSKILL_ZoeSupportFire =
                $koreanTranslations.DT_PalFirstActivatedInfoText.PARTNERSKILL_ZoeSupportFire
        }
    }
)

$buildRoot = Join-Path $projectRoot 'Build'
New-Item -ItemType Directory -Path $buildRoot -Force | Out-Null
$suffix = '{0}-{1}' -f (Get-Date -Format 'yyyyMMdd-HHmmss'),
    ([Guid]::NewGuid().ToString('N').Substring(0, 8))
$workRoot = Join-Path $buildRoot "HelicopterLocalization-$suffix"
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
    throw "repak localization extraction failed with exit code $LASTEXITCODE"
}

function Add-OrUpdateLocalizedRow {
    param(
        [Parameter(Mandatory)]$Document,
        [Parameter(Mandatory)][string]$RowName,
        [Parameter(Mandatory)][string]$Text
    )
    $rows = @($Document.Exports[0].Table.Data)
    $matches = @($rows | Where-Object { $_.Name -eq $RowName })
    if ($matches.Count -gt 1) {
        throw "Localization row is duplicated: $RowName"
    }
    if ($matches.Count -eq 1) {
        $row = $matches[0]
    } else {
        if ($rows.Count -eq 0) {
            throw "Localization table has no row to clone for $RowName"
        }
        $row = $rows[0] |
            ConvertTo-Json -Depth 100 |
            ConvertFrom-Json
        $row.Name = $RowName
        $Document.Exports[0].Table.Data = @($rows) + $row
    }
    $textProperties = @(
        $row.Value | Where-Object { $_.Name -eq 'TextData' }
    )
    if ($textProperties.Count -ne 1) {
        throw "Expected one TextData property for $RowName"
    }
    $textProperty = $textProperties[0]
    $textProperty.CultureInvariantString = $Text
    $textProperty.Value = "${RowName}_TextData"
    $textProperty.IsZero = $false

    foreach ($name in @($RowName, "${RowName}_TextData")) {
        if ($Document.NameMap -notcontains $name) {
            $Document.NameMap = @($Document.NameMap) + $name
        }
    }
}

$builtFiles = @()
foreach ($spec in $tableSpecs) {
    $sourceAsset = Join-Path $stockRoot ($spec.RelativeBase + '.uasset')
    $sourceBulk = Join-Path $stockRoot ($spec.RelativeBase + '.uexp')
    foreach ($source in @($sourceAsset, $sourceBulk)) {
        if (-not (Test-Path -LiteralPath $source -PathType Leaf)) {
            throw "Stock localization table was not extracted: $source"
        }
    }
    $jsonPath = Join-Path $workRoot `
        (($spec.RelativeBase -replace '[\\/]', '_') + '.json')
    & $UAssetWriter dump $sourceAsset $Mappings $jsonPath
    if ($LASTEXITCODE -ne 0) {
        throw "UAssetWriter dump failed with exit code $LASTEXITCODE"
    }
    $document = Get-Content -LiteralPath $jsonPath -Raw -Encoding UTF8 |
        ConvertFrom-Json
    if ($null -eq $document.Exports[0].Table) {
        throw "Cannot decode $($spec.RelativeBase) with mapping '$Mappings'. DumpUSMAP from the current game and pass its path with -Mappings; refusing RawExport fallback."
    }
    foreach ($entry in $spec.Values.GetEnumerator()) {
        Add-OrUpdateLocalizedRow -Document $document `
            -RowName $entry.Key -Text $entry.Value
    }
    $patchedJson = Join-Path $workRoot `
        (($spec.RelativeBase -replace '[\\/]', '_') + '.patched.json')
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
    foreach ($extension in @('.uasset', '.uexp')) {
        $output = Join-Path $builtRoot ($spec.RelativeBase + $extension)
        if (-not (Test-Path -LiteralPath $output -PathType Leaf)) {
            throw "Built localization output is missing: $output"
        }
        $builtFiles += $output
    }
}

if ($builtFiles.Count -ne 8) {
    throw "Expected eight localization payload files; got $($builtFiles.Count)."
}
foreach ($builtFile in $builtFiles) {
    $relative = $builtFile.Substring($builtRoot.Length).TrimStart('\', '/')
    $destination = Join-Path $OutputDirectory $relative
    if ((Test-Path -LiteralPath $destination -PathType Leaf) -and -not $Force) {
        throw "Localization output already exists; pass -Force: $destination"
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
    Inputs = @($tableSpecs | ForEach-Object { $_.RelativeBase })
    WorkRoot = $workRoot
}
