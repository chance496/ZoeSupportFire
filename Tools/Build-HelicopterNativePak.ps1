[CmdletBinding()]
param(
    [string]$UnrealPak = 'E:\Epic Games\UE_5.1\Engine\Binaries\Win64\UnrealPak.exe',
    [string]$Repak = 'E:\SteamLibrary\steamapps\common\Palworld\Mods\Tools\repak\repak.exe',
    [string]$PartnerIconDirectory,
    [string]$OutputPak,
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot

# Character and localized text rows are supplied by PalSchema. The retired
# shooter animation patch is removed with the complete stock DataTables.
# Native contains only the Zoe-scoped icon. A per-call UI hook resolves it
# for GrassBoss without changing the shared Human row or a stock texture.
$PartnerIconAssetPath = 'Mods/ZoeSupportFire/UI/T_ZSFPartnerIcon'
if ([string]::IsNullOrWhiteSpace($PartnerIconDirectory)) {
    $PartnerIconDirectory = Join-Path $projectRoot (
        'NativeAssets\ZoeScopedPartnerIcon\Pal\Content\' +
        $PartnerIconAssetPath.Substring(0, $PartnerIconAssetPath.LastIndexOf('/'))
    )
}
if ([string]::IsNullOrWhiteSpace($OutputPak)) {
    $OutputPak = Join-Path $projectRoot 'Paks\ZoeSupportFire_Native_P.pak'
}

if (-not (Test-Path -LiteralPath $UnrealPak -PathType Leaf)) {
    throw "UnrealPak is missing: $UnrealPak"
}
if (-not (Test-Path -LiteralPath $Repak -PathType Leaf)) {
    throw "repak is missing: $Repak"
}
if ((Test-Path -LiteralPath $OutputPak -PathType Leaf) -and -not $Force) {
    throw "Output already exists; pass -Force to replace the exact target: $OutputPak"
}

$iconName = ($PartnerIconAssetPath -split '/')[-1]
$inputs = @(foreach ($extension in @('uasset', 'uexp')) {
    [pscustomobject]@{
        Source = Join-Path $PartnerIconDirectory "$iconName.$extension"
        Relative = "Pal/Content/$PartnerIconAssetPath.$extension"
        PakEntry = "$PartnerIconAssetPath.$extension"
    }
})
foreach ($assetInput in $inputs) {
    if (-not (Test-Path -LiteralPath $assetInput.Source -PathType Leaf)) {
        throw "Required explicit native input is missing: $($assetInput.Source)"
    }
}

$buildRoot = Join-Path $projectRoot 'Build'
New-Item -ItemType Directory -Path $buildRoot -Force | Out-Null
$suffix = '{0}-{1}' -f (Get-Date -Format 'yyyyMMdd-HHmmss'),
    ([Guid]::NewGuid().ToString('N').Substring(0, 8))
$workRoot = Join-Path $buildRoot "HelicopterNativePak-$suffix"
$stageRoot = Join-Path $workRoot 'Stage'
$responseFile = Join-Path $workRoot 'PakResponse.txt'
$temporaryPak = Join-Path $workRoot 'ZoeSupportFire_Native_P.pak'
New-Item -ItemType Directory -Path $stageRoot -Force | Out-Null

foreach ($assetInput in $inputs) {
    $destination = Join-Path $stageRoot $assetInput.Relative
    New-Item -ItemType Directory -Path (Split-Path -Parent $destination) -Force |
        Out-Null
    Copy-Item -LiteralPath $assetInput.Source -Destination $destination
}

$stageRoot = (Resolve-Path -LiteralPath $stageRoot).Path.TrimEnd('\', '/')
$files = @(Get-ChildItem -LiteralPath $stageRoot -Recurse -File | Sort-Object FullName)
if ($files.Count -ne $inputs.Count) {
    throw "Native PAK stage must contain only the explicit icon files; got $($files.Count)."
}
$responseLines = foreach ($file in $files) {
    $relative = $file.FullName.Substring($stageRoot.Length).TrimStart('\', '/')
    $source = $file.FullName.Replace('\', '/')
    $destination = '../../../' + $relative.Replace('\', '/')
    '"{0}" "{1}" -compress' -f $source, $destination
}
[IO.File]::WriteAllLines(
    $responseFile,
    $responseLines,
    [Text.UTF8Encoding]::new($false)
)

# Pin the Content mount instead of UnrealPak's icon-directory common root.
& $Repak pack --quiet --version V11 `
    --mount-point '../../../Pal/Content/' `
    (Join-Path $stageRoot 'Pal\Content') $temporaryPak
if ($LASTEXITCODE -ne 0) {
    throw "UnrealPak creation failed with exit code $LASTEXITCODE"
}
$listOutput = @(& $UnrealPak $temporaryPak -List 2>&1)
if ($LASTEXITCODE -ne 0) {
    throw "UnrealPak list verification failed with exit code $LASTEXITCODE"
}
$listText = $listOutput -join "`n"
if ($listText -notmatch '(?m)^LogPakFile: Display: Mount point \.\./\.\./\.\./Pal/Content/\r?$') {
    throw 'Built Native PAK has an unexpected mount point.'
}
$entries = @([regex]::Matches($listText,
    '(?m)^LogPakFile: Display: "(?<path>[^"]+)" offset:') |
    ForEach-Object { $_.Groups['path'].Value })
$listedCount = [regex]::Match($listText,
    '(?m)^LogPakFile: Display: (?<count>\d+) files \(')
if (-not $listedCount.Success -or
    [int]$listedCount.Groups['count'].Value -ne $inputs.Count -or
    $entries.Count -ne $inputs.Count) {
    throw 'Built Native PAK does not contain exactly the explicit icon files.'
}
$expectedEntries = @($inputs | ForEach-Object { $_.PakEntry })
if (@(Compare-Object -ReferenceObject $expectedEntries -DifferenceObject $entries).Count -ne 0) {
    throw 'Built Native PAK contains a missing or unexpected asset.'
}

# Verify the container with the game engine reader as well as the index. The
# bundled repak compressed writer has incompatible entry headers, so this
# builder deliberately uses uncompressed V11 and compares the extracted icon.
$verifyRoot = Join-Path $workRoot 'EngineVerified'
$verifyOutput = @(& $UnrealPak $temporaryPak -Extract $verifyRoot 2>&1)
if ($LASTEXITCODE -ne 0 -or ($verifyOutput -join "`n") -match 'LogPakFile: Error:') {
    throw 'Built Native PAK failed engine extraction verification.'
}
$verifiedFiles = @(Get-ChildItem -LiteralPath $verifyRoot -Recurse -File)
if ($verifiedFiles.Count -ne $inputs.Count) {
    throw 'Engine-extracted Native PAK file count does not match stage.'
}
foreach ($assetInput in $inputs) {
    $verified = Join-Path $verifyRoot $assetInput.PakEntry
    if (-not (Test-Path -LiteralPath $verified -PathType Leaf) -or
        (Get-FileHash -LiteralPath $assetInput.Source).Hash -ne
        (Get-FileHash -LiteralPath $verified).Hash) {
        throw "Engine-extracted Native payload differs: $($assetInput.PakEntry)"
    }
}

New-Item -ItemType Directory -Path (Split-Path -Parent $OutputPak) -Force |
    Out-Null
Move-Item -LiteralPath $temporaryPak -Destination $OutputPak -Force
# The requested output is in place, so the work folder is no longer needed. A
# failed build throws earlier and keeps it for diagnosis.
try { Remove-Item -LiteralPath $workRoot -Recurse -Force }
catch { Write-Warning "Work folder was not removed: $workRoot ($_)" }
$outputFile = Get-Item -LiteralPath $OutputPak
[pscustomobject]@{
    Output = $outputFile.FullName
    Bytes = $outputFile.Length
    SHA256 = (Get-FileHash -LiteralPath $outputFile.FullName -Algorithm SHA256).Hash
    Files = $inputs.Count
    Inputs = @($inputs | ForEach-Object {
        '{0}:{1}' -f $_.Relative,
            (Get-FileHash -LiteralPath $_.Source -Algorithm SHA256).Hash
    })
    WorkRoot = if (Test-Path -LiteralPath $workRoot) { $workRoot } else { $null }
}
