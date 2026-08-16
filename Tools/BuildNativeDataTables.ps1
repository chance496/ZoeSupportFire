param(
    [string]$OutputDirectory
)

$ErrorActionPreference = "Stop"

$modsRoot = Resolve-Path (
    Join-Path $PSScriptRoot "..\..\.."
)
$devAssets = Join-Path $modsRoot "DevAssets"
$mappings = Join-Path (
    $modsRoot
) "Tools\UAssetGUI\Mappings.usmap"
$writer = Join-Path (
    $PSScriptRoot
) "UAssetWriter\bin\Debug\net8.0\UAssetWriter.exe"

if ([string]::IsNullOrWhiteSpace($OutputDirectory)) {
    $OutputDirectory = Join-Path (
        $devAssets
    ) "ZoeNativeDataBuild025"
}

New-Item -ItemType Directory -Force -Path (
    $OutputDirectory
) | Out-Null

$tables = @(
    @{
        Name = "DT_PalHumanParameter_Common"
        Source = Join-Path (
            $devAssets
        ) "DT_PalHumanParameter_Common.mapped.json"
    },
    @{
        Name = "DT_PalHumanParameter"
        Source = Join-Path (
            $devAssets
        ) "HumanParameterRuntime\DT_PalHumanParameter.mapped.json"
    }
)

foreach ($table in $tables) {
    $document = Get-Content -LiteralPath (
        $table.Source
    ) -Raw -Encoding UTF8 | ConvertFrom-Json
    $row = @(
        $document.Exports[0].Table.Data |
            Where-Object { $_.Name -eq "GrassBoss" }
    )
    if ($row.Count -ne 1) {
        throw "Expected exactly one GrassBoss row in $($table.Name)"
    }

    $fields = @{
        OverridePartnerSkillNameTextID = "PARTNERSKILL_ZoeSupportFire"
        OverridePartnerSkillDescTextID = "PAL_FIRST_SPAWN_DESC_ZoeSupportFire"
    }
    foreach ($field in $fields.GetEnumerator()) {
        $property = @(
            $row[0].Value |
                Where-Object { $_.Name -eq $field.Key }
        )
        if ($property.Count -ne 1) {
            throw "Expected exactly one $($field.Key) property in $($table.Name)"
        }
        $property[0].Value = $field.Value
        $property[0].IsZero = $false
    }

    foreach ($name in @(
        "PARTNERSKILL_ZoeSupportFire",
        "PAL_FIRST_SPAWN_DESC_ZoeSupportFire"
    )) {
        if ($document.NameMap -notcontains $name) {
            $document.NameMap = @($document.NameMap) + $name
        }
    }

    $patchedJson = Join-Path (
        $OutputDirectory
    ) "$($table.Name).patched.json"
    $outputAsset = Join-Path (
        $OutputDirectory
    ) "$($table.Name).uasset"

    $document |
        ConvertTo-Json -Depth 100 |
        Set-Content -LiteralPath (
            $patchedJson
        ) -Encoding UTF8

    & $writer $patchedJson $outputAsset $mappings
    if ($LASTEXITCODE -ne 0) {
        throw "UAssetWriter failed with exit code $LASTEXITCODE"
    }

    Write-Host "Built $outputAsset"
}
