[CmdletBinding(DefaultParameterSetName = 'Paks')]
param(
    [Parameter(ParameterSetName = 'Paks')][string]$LogicPak,
    [Parameter(ParameterSetName = 'Paks')][string]$NativePak,
    [Parameter(ParameterSetName = 'Paks')][string]$UnrealPak =
        'E:\Epic Games\UE_5.1\Engine\Binaries\Win64\UnrealPak.exe',
    [Parameter(Mandatory, ParameterSetName = 'Entries')][hashtable]$PakEntries,
    [string]$ManifestPath
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$compatRepo = Split-Path -Parent $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($ManifestPath)) {
    $ManifestPath = Join-Path $PSScriptRoot 'pak-compatibility-exceptions.json'
}
$compatManifest = Get-Content -LiteralPath $ManifestPath -Raw -Encoding UTF8 |
    ConvertFrom-Json
if ($compatManifest.schemaVersion -ne 1) {
    throw 'Unsupported PAK compatibility exception manifest version.'
}

function Assert-ContentRelativePath {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path) -or $Path -match '[\\:*?"<>|]' -or
        $Path.StartsWith('/') -or $Path -match '(^|/)(\.|\.\.|)(/|$)') {
        throw "PAK compatibility invalid content-relative path: $Path"
    }
}

$compatAllowed = @{}
foreach ($compatKind in @('Logic', 'Native')) {
    $compatAllowed[$compatKind] =
        [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
}
foreach ($compatException in @($compatManifest.exceptions)) {
    if ($compatException.pak -cnotin @('Logic', 'Native') -or
        [string]::IsNullOrWhiteSpace($compatException.reason) -or
        [string]::IsNullOrWhiteSpace($compatException.replacementPlan)) {
        throw 'PAK compatibility exceptions require a known PAK, reason, and replacement plan.'
    }
    Assert-ContentRelativePath $compatException.asset
    if ($compatException.asset.StartsWith('Mods/', [StringComparison]::OrdinalIgnoreCase) -or
        [IO.Path]::HasExtension($compatException.asset)) {
        throw "PAK compatibility exception must name a stock asset without extension: $($compatException.asset)"
    }
    foreach ($compatExtension in @('.uasset', '.uexp')) {
        if (-not $compatAllowed[$compatException.pak].Add($compatException.asset + $compatExtension)) {
            throw "Duplicate PAK compatibility exception: $($compatException.asset)"
        }
    }
}

if ($PSCmdlet.ParameterSetName -eq 'Paks') {
    if ([string]::IsNullOrWhiteSpace($LogicPak)) {
        $LogicPak = Join-Path $compatRepo 'LogicMods\ZoeSupportFire.pak'
    }
    if ([string]::IsNullOrWhiteSpace($NativePak)) {
        $NativePak = Join-Path $compatRepo 'Paks\ZoeSupportFire_Native_P.pak'
    }
    $PakEntries = @{}
    foreach ($compatInput in @(
        @{ Kind = 'Logic'; Path = $LogicPak },
        @{ Kind = 'Native'; Path = $NativePak }
    )) {
        foreach ($compatRequired in @($UnrealPak, $compatInput.Path)) {
            if (-not (Test-Path -LiteralPath $compatRequired -PathType Leaf)) {
                throw "PAK compatibility input is missing: $compatRequired"
            }
        }
        $compatList = @(& $UnrealPak $compatInput.Path -List 2>&1) -join "`n"
        if ($LASTEXITCODE -ne 0) {
            throw "PAK compatibility list failed: $($compatInput.Path)"
        }
        if ($compatList -notmatch '(?m)^LogPakFile: Display: Mount point \.\./\.\./\.\./Pal/Content/\r?$') {
            throw "PAK compatibility unexpected mount point: $($compatInput.Path)"
        }
        $compatPaths = @([regex]::Matches($compatList,
            '(?m)^LogPakFile: Display: "(?<path>[^"]+)" offset:') |
            ForEach-Object { $_.Groups['path'].Value })
        $compatCount = [regex]::Match($compatList, '(?m)^LogPakFile: Display: (?<count>\d+) files \(')
        if (-not $compatCount.Success -or
            [int]$compatCount.Groups['count'].Value -ne $compatPaths.Count) {
            throw "PAK compatibility incomplete entry listing: $($compatInput.Path)"
        }
        $PakEntries[$compatInput.Kind] = $compatPaths
    }
}

if ($PakEntries.Count -ne 2 -or -not $PakEntries.ContainsKey('Logic') -or
    -not $PakEntries.ContainsKey('Native')) {
    throw 'PAK compatibility requires both Logic and Native entry lists.'
}
foreach ($compatKind in @('Logic', 'Native')) {
    $compatPaths = @($PakEntries[$compatKind])
    if ($compatPaths.Count -eq 0) { throw "PAK compatibility empty list: $compatKind" }
    $compatSeen = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $compatStockCount = 0
    foreach ($compatPath in $compatPaths) {
        Assert-ContentRelativePath $compatPath
        if (-not $compatSeen.Add($compatPath)) {
            throw "PAK compatibility duplicate path: pak=$compatKind entry=$compatPath"
        }
        if ($compatPath.StartsWith('Mods/ZoeSupportFire/', [StringComparison]::OrdinalIgnoreCase)) {
            continue
        }
        if (-not $compatAllowed[$compatKind].Contains($compatPath)) {
            throw "PAK compatibility unapproved external asset: pak=$compatKind entry=$compatPath"
        }
        $compatStockCount++
    }
    Write-Output "PAK_COMPATIBILITY PASS pak=$compatKind files=$($compatPaths.Count) legacy_stock_files=$compatStockCount"
}
