[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$tool = Join-Path $PSScriptRoot 'Test-P2CombatEvidence.ps1'
$fixtureRoot = Join-Path $PSScriptRoot `
    'tests\fixtures\p2_combat_evidence'
$powershell = Join-Path $PSHOME 'powershell.exe'

function Invoke-Fixture {
    param(
        [string]$Name,
        [string]$LogName,
        [string]$ManifestName,
        [int]$ExpectedExit,
        [string]$ExpectedMarker
    )
    $arguments = @(
        '-NoProfile',
        '-ExecutionPolicy', 'Bypass',
        '-File', $tool,
        '-LogPath', (Join-Path $fixtureRoot $LogName),
        '-FixtureMode'
    )
    if (-not [string]::IsNullOrWhiteSpace($ManifestName)) {
        $arguments += @(
            '-VideoManifestPath',
            (Join-Path $fixtureRoot $ManifestName)
        )
    }
    $output = @(& $powershell @arguments 2>&1)
    $exitCode = $LASTEXITCODE
    if ($exitCode -ne $ExpectedExit) {
        throw "$Name exit expected=$ExpectedExit actual=$exitCode output=$($output -join ' / ')"
    }
    if (-not ($output -match [regex]::Escape($ExpectedMarker))) {
        throw "$Name marker missing '$ExpectedMarker' output=$($output -join ' / ')"
    }
    Write-Output "P2_EVIDENCE_FIXTURE_TEST $Name exit=$exitCode marker='$ExpectedMarker'"
}

Invoke-Fixture `
    -Name 'PASS' `
    -LogName 'pass.log' `
    -ManifestName 'pass.video.json' `
    -ExpectedExit 0 `
    -ExpectedMarker 'P2_COMBAT_EVIDENCE_FIXTURE PASS'
Invoke-Fixture `
    -Name 'PASS_BOUNDED_RELOAD_RETRY' `
    -LogName 'pass_finite_fallback.log' `
    -ManifestName 'pass.video.json' `
    -ExpectedExit 0 `
    -ExpectedMarker 'P2_COMBAT_EVIDENCE_FIXTURE PASS'
Invoke-Fixture `
    -Name 'FAIL' `
    -LogName 'pass.log' `
    -ManifestName 'fail.video.json' `
    -ExpectedExit 1 `
    -ExpectedMarker 'P2_COMBAT_EVIDENCE_FIXTURE FAIL'
Invoke-Fixture `
    -Name 'UNKNOWN' `
    -LogName 'unknown.log' `
    -ManifestName '' `
    -ExpectedExit 2 `
    -ExpectedMarker 'P2_COMBAT_EVIDENCE_FIXTURE UNKNOWN'

Write-Output 'P2_COMBAT_EVIDENCE_TESTS PASS cases=4 live_evidence=false'
