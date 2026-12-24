[CmdletBinding()]
param(
    [string]$CookedSystemDirectory,
    [string]$LogicPak,
    [string]$UnrealPak = 'E:\Epic Games\UE_5.1\Engine\Binaries\Win64\UnrealPak.exe'
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$prefetchRepo = Split-Path -Parent $PSScriptRoot
$prefetchRoot = Join-Path $prefetchRepo 'NativeAssets\HelicopterPrefetch'
if ([string]::IsNullOrWhiteSpace($CookedSystemDirectory)) {
    $CookedSystemDirectory = Join-Path $prefetchRoot 'Pal\Content\Mods\ZoeSupportFire\System'
}
$metadata = Get-Content -LiteralPath (Join-Path $prefetchRoot 'PROVENANCE.json') `
    -Raw -Encoding UTF8 | ConvertFrom-Json
$baseMetadata = Get-Content -LiteralPath (Join-Path $prefetchRepo `
    'NativeAssets\VoiceWarmupAB\PROVENANCE.json') -Raw -Encoding UTF8 | ConvertFrom-Json
if ($metadata.base_editor_source_sha256 -ne
    $baseMetadata.variants.'V-B-priority-2-per-100ms'.editor_source_sha256) {
    throw 'Prefetch does not preserve the published staggered warmup baseline'
}
$source = Join-Path $prefetchRoot `
    'EditorSource\Pal\Content\Mods\ZoeSupportFire\System\BP_ZSFAssetWarmup.uasset'
if ((Get-FileHash -LiteralPath $source).Hash -ne $metadata.editor_source_sha256) {
    throw 'Prefetch editor source hash mismatch'
}
$ascii = ''
foreach ($extension in @('uasset', 'uexp')) {
    $file = Join-Path $CookedSystemDirectory "BP_ZSFAssetWarmup.$extension"
    if ((Get-FileHash -LiteralPath $file).Hash -ne $metadata.cooked_sha256.$extension) {
        throw "Prefetch cooked hash mismatch: $extension"
    }
    $ascii += [Text.Encoding]::ASCII.GetString([IO.File]::ReadAllBytes($file))
}
$s = $metadata.source_verification
if ($s.base_event_nodes -ne 321 -or $s.final_event_nodes -ne 337 -or
    $s.existing_nodes_preserved -ne 321 -or $s.existing_connections_removed -ne 0 -or
    $s.previously_empty_tail_appended -ne 1 -or $s.completion_functions_unchanged -ne $true -or
    $s.core_assets -ne 10 -or $s.voice_assets -ne 45 -or $s.prefetch_assets -ne 6 -or
    $s.voice_delay_nodes -ne 23 -or $s.prefetch_delay_nodes -ne 3 -or
    $s.delay_seconds -ne 0.1 -or $s.tick_nodes -ne 0 -or
    $metadata.compile.compiled -ne $true -or $metadata.compile.saved -ne $true -or
    $metadata.cook.commandlet_exit_code -ne 0 -or $metadata.cook.errors -ne 0) {
    throw 'Prefetch authoring or cook contract mismatch'
}
$paths = @($metadata.prefetch_paths)
if ($paths.Count -ne 6 -or @($paths | Sort-Object -Unique).Count -ne 6) {
    throw 'Prefetch must contain exactly six distinct optional assets'
}
foreach ($path in $paths) {
    if (-not $ascii.Contains($path)) { throw "Cooked prefetch path missing: $path" }
}
foreach ($token in @('RecordCoreCompletion', 'RecordVoiceCompletion',
    'core_requested_count', 'core_completed_count', 'voice_requested_count',
    'voice_completed_count', 'voice_batch_count', 'helicopter_prefetch_finished')) {
    if (-not $ascii.Contains($token)) { throw "Cooked prefetch field missing: $token" }
}
for ($i = 0; $i -lt 6; $i++) {
    if (-not $ascii.Contains(('helicopter_prefetch_ref_{0:d2}' -f $i))) {
        throw "Cooked prefetch retention reference missing: $i"
    }
}
if ($ascii.Contains('ReceiveTick')) { throw 'Tick-based prefetch is forbidden' }
$writer = Join-Path $PSScriptRoot 'UAssetWriter\bin\Release\net8.0\UAssetWriter.exe'
$usmap = & (Join-Path $PSScriptRoot 'Get-AssetValidationMapping.ps1') `
    -SourcePath 'E:\SteamLibrary\steamapps\common\Palworld\Mods\Tools\UAssetAPI-source\UAssetAPI.Tests\TestAssets\TestManyAssets\Palworld\Palworld.usmap'
$calls = @(& $writer dump-calls (Join-Path $CookedSystemDirectory 'BP_ZSFAssetWarmup.uasset') `
    $usmap VER_UE5_1 2>&1)
if ($LASTEXITCODE -ne 0) { throw 'Cooked prefetch bytecode parse failed' }
foreach ($expected in @{LoadAsset=61; Delay=26; Add_IntInt=4; EqualEqual_IntInt=2; IsValid=10}.GetEnumerator()) {
    $actual = @($calls | Where-Object { $_ -match ('\|' + $expected.Key + '$') }).Count
    if ($actual -ne $expected.Value) { throw "Prefetch bytecode count mismatch: $($expected.Key)=$actual" }
}
if (-not [string]::IsNullOrWhiteSpace($LogicPak)) {
    # A correct source pair is not enough: reject packaging an old pair at the
    # same asset path. Extract only these two entries to a unique Build folder.
    $pakScratch = Join-Path $prefetchRepo `
        ('Build\PrefetchPakCheck-' + [Guid]::NewGuid().ToString('N'))
    $pakPath = (Resolve-Path -LiteralPath $LogicPak).Path
    try {
        $extract = @(& $UnrealPak $pakPath -Extract $pakScratch `
            '-Filter=*System/BP_ZSFAssetWarmup.*' 2>&1)
        if ($LASTEXITCODE -ne 0) { throw 'Prefetch PAK extraction failed' }
        $files = @(Get-ChildItem -LiteralPath $pakScratch -Recurse -File)
        if ($files.Count -ne 2) { throw "Prefetch PAK pair missing or duplicated: $($files.Count)" }
        foreach ($extension in @('uasset', 'uexp')) {
            $entry = Join-Path $pakScratch "Mods\ZoeSupportFire\System\BP_ZSFAssetWarmup.$extension"
            if ((Get-FileHash -LiteralPath $entry).Hash -ne $metadata.cooked_sha256.$extension) {
                throw "Prefetch PAK contains a stale/different $extension"
            }
        }
    } finally {
        # A failed cleanup must not replace the check result, so only warn.
        if (Test-Path -LiteralPath $pakScratch) {
            try { Remove-Item -LiteralPath $pakScratch -Recurse -Force }
            catch { Write-Warning "Temporary folder was not removed: $pakScratch ($_)" }
        }
    }
}
Write-Output 'HELICOPTER_PREFETCH PASS preserved_nodes=321 optional_assets=6 loads=61 delays=26 tick=0'
