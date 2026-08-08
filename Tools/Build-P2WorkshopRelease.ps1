[CmdletBinding()]
param(
    [string]$OutputRoot
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$repoRoot = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
if ([string]::IsNullOrWhiteSpace($OutputRoot)) {
    $OutputRoot = Join-Path $repoRoot 'dist'
}
$outputFull = [System.IO.Path]::GetFullPath($OutputRoot)
$infoPath = Join-Path $repoRoot 'Info.json'
$info = Get-Content -Raw -Encoding UTF8 $infoPath | ConvertFrom-Json

if ($info.PackageName -ne 'ZoeSupportFire') {
    throw "Unexpected PackageName: $($info.PackageName)"
}
if ($info.Version -ne '0.2.32') {
    throw "This P2 workshop builder only accepts version 0.2.32; found $($info.Version)"
}

$installRules = @($info.InstallRule | ForEach-Object {
    $rule = $_
    @($rule.Targets | ForEach-Object { "$($rule.Type):$_" })
})
$expectedRules = @('Lua:./Scripts')
if (($installRules.Count -ne $expectedRules.Count) -or
    (@($installRules | Where-Object { $_ -notin $expectedRules }).Count -ne 0)) {
    throw "Unexpected install rules: $($installRules -join ', ')"
}

$releaseName = "ZoeSupportFire-P2-$($info.Version)-Workshop"
$stageRoot = [System.IO.Path]::GetFullPath((Join-Path $outputFull $releaseName))
$outputPrefix = $outputFull.TrimEnd('\') + '\'
if (-not $stageRoot.StartsWith($outputPrefix, [System.StringComparison]::OrdinalIgnoreCase)) {
    throw "Unsafe staging path: $stageRoot"
}

New-Item -ItemType Directory -Force -Path $outputFull | Out-Null
if (Test-Path -LiteralPath $stageRoot) {
    Remove-Item -LiteralPath $stageRoot -Recurse -Force
}
New-Item -ItemType Directory -Path $stageRoot | Out-Null

foreach ($file in @('Info.json', 'README_KO.txt', 'thumbnail.png')) {
    Copy-Item -LiteralPath (Join-Path $repoRoot $file) -Destination (Join-Path $stageRoot $file)
}
Copy-Item -LiteralPath (Join-Path $repoRoot 'Workshop\.workshop.json') -Destination (Join-Path $stageRoot '.workshop.json')

$stageScripts = Join-Path $stageRoot 'Scripts'
New-Item -ItemType Directory -Path $stageScripts | Out-Null
Copy-Item -LiteralPath (Join-Path $repoRoot 'Scripts\main.lua') -Destination (Join-Path $stageScripts 'main.lua')
Copy-Item -LiteralPath (Join-Path $repoRoot 'Scripts\zsf') -Destination $stageScripts -Recurse

$requiredFiles = @(
    '.workshop.json',
    'Info.json',
    'README_KO.txt',
    'thumbnail.png',
    'Scripts\main.lua',
    'Scripts\zsf\combat\weapon_director.lua',
    'Scripts\zsf\combat\native_target_observer.lua',
    'Scripts\zsf\combat\dodge_counter.lua',
    'Scripts\zsf\combat\dodge_policy.lua',
    'Scripts\zsf\combat\weapon_action.lua'
)
foreach ($relativePath in $requiredFiles) {
    if (-not (Test-Path -LiteralPath (Join-Path $stageRoot $relativePath) -PathType Leaf)) {
        throw "Missing release file: $relativePath"
    }
}

foreach ($forbiddenPath in @('Paks', 'PalSchema', 'P2PalSchema', 'Scripts\tests', 'Tools', 'Archive')) {
    if (Test-Path -LiteralPath (Join-Path $stageRoot $forbiddenPath)) {
        throw "Forbidden P3/development content in release: $forbiddenPath"
    }
}

Get-ChildItem -LiteralPath $stageRoot -Recurse -File -Filter '*.json' | ForEach-Object {
    Get-Content -Raw -Encoding UTF8 $_.FullName | ConvertFrom-Json | Out-Null
}

$manifestPath = Join-Path $outputFull "$releaseName-files.sha256"
$manifestLines = Get-ChildItem -LiteralPath $stageRoot -Recurse -File | Sort-Object FullName | ForEach-Object {
    $relativePath = $_.FullName.Substring($stageRoot.Length + 1).Replace('\', '/')
    $hash = (Get-FileHash -Algorithm SHA256 -LiteralPath $_.FullName).Hash
    "$hash  $relativePath"
}
$manifestLines | Set-Content -LiteralPath $manifestPath -Encoding UTF8

$zipPath = Join-Path $outputFull "$releaseName.zip"
if (Test-Path -LiteralPath $zipPath) {
    Remove-Item -LiteralPath $zipPath -Force
}
Add-Type -AssemblyName System.IO.Compression.FileSystem
[System.IO.Compression.ZipFile]::CreateFromDirectory(
    $stageRoot,
    $zipPath,
    [System.IO.Compression.CompressionLevel]::Optimal,
    $false
)
$zipHash = (Get-FileHash -Algorithm SHA256 -LiteralPath $zipPath).Hash
$zipHash | Set-Content -LiteralPath "$zipPath.sha256" -Encoding ASCII

$fileCount = @(Get-ChildItem -LiteralPath $stageRoot -Recurse -File).Count
Write-Output "WORKSHOP_RELEASE PASS version=$($info.Version) files=$fileCount"
Write-Output "STAGING $stageRoot"
Write-Output "ZIP $zipPath"
Write-Output "ZIP_SHA256 $zipHash"
