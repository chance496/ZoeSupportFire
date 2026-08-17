[CmdletBinding()]
param(
    [string]$SaveRoot =
        'C:\Users\wjdck\AppData\Local\Pal\Saved\SaveGames\76561198117066637\23F28B874FC25B71A0340A811A8B9D91'
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$saveFull = [IO.Path]::GetFullPath($SaveRoot)
$expectedSuffix =
    '\23F28B874FC25B71A0340A811A8B9D91'
if (-not $saveFull.EndsWith(
        $expectedSuffix,
        [StringComparison]::OrdinalIgnoreCase
    ) -or
    -not (Test-Path -LiteralPath $saveFull -PathType Container)) {
    throw "Expected WarmupOwnershipAB save directory is missing: $saveFull"
}

$files = [ordered]@{}
foreach ($name in @(
    'Level.sav',
    'LevelMeta.sav',
    'LocalData.sav',
    'WorldOption.sav'
)) {
    $path = Join-Path $saveFull $name
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        throw "Required test-save file is missing: $path"
    }
    $item = Get-Item -LiteralPath $path
    $files[$name] = [ordered]@{
        bytes = $item.Length
        last_write_time = $item.LastWriteTime.ToString('o')
        sha256 = (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash
    }
}

[ordered]@{
    captured_at = (Get-Date).ToString('o')
    world_name = 'ZSF 상시 스캔 렉 테스트'
    world_id = '23F28B874FC25B71A0340A811A8B9D91'
    read_only = $true
    files = $files
} | ConvertTo-Json -Depth 6
