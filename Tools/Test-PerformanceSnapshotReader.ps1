[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$repoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$reader = Join-Path $PSScriptRoot 'Read-PerformanceSnapshot.ps1'
$fixture = Join-Path $repoRoot `
    'TestModes\PerformanceSnapshot\tests\fixtures\performance_snapshot.txt'

$output = @(& $reader -LogPath $fixture)
if ($LASTEXITCODE -ne 0) {
    throw "Performance snapshot reader failed with exit code $LASTEXITCODE"
}
$joined = $output -join "`n"
foreach ($expected in @(
    'mode=delta serial=1-2 profile_clock_seconds=2.000',
    'profile_semantics=legacy_unspecified diagnostic_gates_enabled=unavailable',
    'PERF_SNAPSHOT_MACHINEGUN_TEST activations=0 active=unavailable',
    'scope=machinegun_fire_loop_20ms instrumented=true calls=40',
    'total_ms=8.000 avg_us=200.0 lifetime_max_ms=2.000',
    'state=mounted calls=40 errors=0 total_ms=8.000',
    'PERF_SNAPSHOT_READ PASS'
)) {
    if (-not $joined.Contains($expected)) {
        throw "Performance snapshot reader output is missing: $expected"
    }
}

# Emulate UE4SS keeping its log open for append: the reader must share both
# reads and writes instead of File.ReadAllText's read-only sharing mode.
$liveLog = Join-Path ([IO.Path]::GetTempPath()) `
    ('zsf-performance-reader-{0}.log' -f [Guid]::NewGuid().ToString('N'))
Copy-Item -LiteralPath $fixture -Destination $liveLog
$writer = $null
try {
    $writer = [IO.File]::Open($liveLog, [IO.FileMode]::Open,
        [IO.FileAccess]::Write, [IO.FileShare]::ReadWrite)
    $liveOutput = @(& $reader -LogPath $liveLog)
    if ($LASTEXITCODE -ne 0 -or
        -not (($liveOutput -join "`n").Contains('PERF_SNAPSHOT_READ PASS'))) {
        throw 'Performance snapshot reader cannot read a live writer-shared log'
    }
} finally {
    if ($null -ne $writer) { $writer.Dispose() }
    # Exact UUID-named test copy created above; never a caller-supplied path.
    Remove-Item -LiteralPath $liveLog
}

Write-Output 'PERFORMANCE_SNAPSHOT_READER_TEST PASS'
