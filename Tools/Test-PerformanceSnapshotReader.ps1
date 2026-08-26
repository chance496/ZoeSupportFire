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

Write-Output 'PERFORMANCE_SNAPSHOT_READER_TEST PASS'
