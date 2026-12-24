[CmdletBinding()]
param([string]$PalSchemaRoot)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
if ([string]::IsNullOrWhiteSpace($PalSchemaRoot)) {
    $PalSchemaRoot = Join-Path (Split-Path -Parent $PSScriptRoot) 'PalSchema'
}

function Assert-EmptyStartupRouteFile {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw "Partner text route file missing: $Path"
    }
    $text = Get-Content -LiteralPath $Path -Raw -Encoding UTF8
    if ([string]::IsNullOrWhiteSpace($text) -or
        -not $text.TrimStart().StartsWith('{')) {
        throw "Partner text route requires a JSON object: $Path"
    }
    try { $value = ConvertFrom-Json -InputObject $text }
    catch { throw "Partner text route invalid JSON: $Path : $($_.Exception.Message)" }
    if ($value -isnot [pscustomobject]) {
        throw "Partner text route requires a JSON object: $Path"
    }
    if (@($value.PSObject.Properties).Count -ne 0) {
        throw "Partner text route startup payload must be an empty object: $Path"
    }
}

# Keep every previously shipped file so Workshop updates replace old payloads.
# UI text now comes from scoped Lua getters. The two nontext partner rows are
# registered by partner_data.lua only after the deferred runtime starts.
$requiredStubs = @(
    'raw\human_parameter.json',
    'raw\partner_skill.json',
    'raw\partner_skill_icon.json',
    'raw\partner_skill_parameter.json',
    'raw\partner_skill_text.json'
)
foreach ($language in @('global', 'en', 'ja', 'ko', 'ru', 'zh-Hans')) {
    $requiredStubs += "translations\$language\zoe_support_fire.json"
}
foreach ($relativePath in $requiredStubs) {
    Assert-EmptyStartupRouteFile -Path (Join-Path $PalSchemaRoot $relativePath)
}
# Moving a payload to another name or subdirectory must not revive either
# PalSchema registration path. Weapon item registration is checked separately.
foreach ($route in @('raw', 'translations')) {
    foreach ($file in Get-ChildItem -LiteralPath (Join-Path $PalSchemaRoot $route) -Recurse -File |
        Where-Object { $_.Extension -in @('.json', '.jsonc') }) {
        Assert-EmptyStartupRouteFile -Path $file.FullName
    }
}
Write-Output "PARTNER_TEXT_ROUTE PASS raw_rows=0 translation_rows=0 retained_stubs=$($requiredStubs.Count)"
