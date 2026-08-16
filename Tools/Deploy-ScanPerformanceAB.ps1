[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('A', 'B')]
    [string]$Profile,

    [string]$BuildRoot,
    [string]$GameRoot = 'E:\SteamLibrary\steamapps\common\Palworld'
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$repoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
if ([string]::IsNullOrWhiteSpace($BuildRoot)) {
    $BuildRoot = Join-Path $repoRoot 'Build\ScanPerformanceAB-01a00966'
}
$buildFull = [IO.Path]::GetFullPath($BuildRoot)
$expectedBuildRoot = [IO.Path]::GetFullPath(
    (Join-Path $repoRoot 'Build')
).TrimEnd('\') + '\'
if (-not $buildFull.StartsWith(
    $expectedBuildRoot,
    [StringComparison]::OrdinalIgnoreCase
)) {
    throw "A/B build must stay under the repository Build directory: $buildFull"
}

$profileId = if ($Profile -eq 'A') {
    'A-control'
} else {
    'B-bounded-idle'
}
$stageRoot = Join-Path $buildFull $profileId
$profilePath = Join-Path $stageRoot 'TEST_PROFILE.json'
if (-not (Test-Path -LiteralPath $profilePath -PathType Leaf)) {
    throw "A/B profile metadata is missing: $profilePath"
}
$metadata = Get-Content -LiteralPath $profilePath -Raw -Encoding UTF8 |
    ConvertFrom-Json
if ($metadata.profile_id -ne $profileId -or
    $metadata.package_name -ne 'ZoeSupportFire') {
    throw "A/B profile metadata does not match the requested stage: $profileId"
}

$deploy = Join-Path $PSScriptRoot 'Deploy-HelicopterTestBuild.ps1'
& $deploy -StageRoot $stageRoot -GameRoot $GameRoot

$activeMain = Join-Path $GameRoot `
    'Mods\NativeMods\UE4SS\Mods\ZoeSupportFire\Scripts\main.lua'
$stageMain = Join-Path $stageRoot 'Scripts\main.lua'
$activeHash = (Get-FileHash -LiteralPath $activeMain -Algorithm SHA256).Hash
$stageHash = (Get-FileHash -LiteralPath $stageMain -Algorithm SHA256).Hash
if ($activeHash -ne $stageHash) {
    throw "Active A/B main.lua hash does not match profile $profileId"
}
Write-Output (
    "SCAN_PERF_AB_DEPLOY PASS profile=$profileId main_sha256=$activeHash"
)
