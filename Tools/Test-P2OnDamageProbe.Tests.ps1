[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$tool = Join-Path $PSScriptRoot 'Test-P2OnDamageProbe.ps1'
$fixtureRoot = Join-Path $PSScriptRoot `
    'tests\fixtures\p2_on_damage_probe'
$powershell = Join-Path $PSHOME 'powershell.exe'

function Invoke-Fixture {
    param(
        [string]$Name,
        [string]$LogName,
        [switch]$ObservedZoeHpDrop,
        [int]$ExpectedExit,
        [string]$ExpectedMarker
    )
    $arguments = @(
        '-NoProfile',
        '-ExecutionPolicy', 'Bypass',
        '-File', $tool,
        '-LogPath', (Join-Path $fixtureRoot $LogName)
    )
    if ($ObservedZoeHpDrop.IsPresent) {
        $arguments += '-ObservedZoeHpDrop'
    }
    $output = @(& $powershell @arguments 2>&1)
    $exitCode = $LASTEXITCODE
    if ($exitCode -ne $ExpectedExit) {
        throw "$Name exit expected=$ExpectedExit actual=$exitCode output=$($output -join ' / ')"
    }
    if (-not ($output -match [regex]::Escape($ExpectedMarker))) {
        throw "$Name marker missing '$ExpectedMarker' output=$($output -join ' / ')"
    }
    Write-Output "P2_ON_DAMAGE_PROBE_FIXTURE $Name exit=$exitCode marker='$ExpectedMarker'"
}

Invoke-Fixture `
    -Name 'OBSERVED' `
    -LogName 'observed.log' `
    -ExpectedExit 0 `
    -ExpectedMarker 'P2_ON_DAMAGE_PROBE ROUTE_OBSERVED'
Invoke-Fixture `
    -Name 'TIMING_PRE_HP_OBSERVED' `
    -LogName 'timing_observed.log' `
    -ExpectedExit 0 `
    -ExpectedMarker 'P2_ON_DAMAGE_PROBE TIMING_PRE_HP_OBSERVED'
Invoke-Fixture `
    -Name 'ZERO_DAMAGE_TIMING_IGNORED' `
    -LogName 'zero_damage_timing.log' `
    -ExpectedExit 2 `
    -ExpectedMarker 'P2_ON_DAMAGE_PROBE ROUTE_UNKNOWN'
Invoke-Fixture `
    -Name 'CONTRADICTED' `
    -LogName 'empty.log' `
    -ObservedZoeHpDrop `
    -ExpectedExit 0 `
    -ExpectedMarker 'P2_ON_DAMAGE_PROBE ROUTE_CONTRADICTED'
Invoke-Fixture `
    -Name 'UNKNOWN' `
    -LogName 'empty.log' `
    -ExpectedExit 2 `
    -ExpectedMarker 'P2_ON_DAMAGE_PROBE ROUTE_UNKNOWN'
Invoke-Fixture `
    -Name 'CONTAMINATED' `
    -LogName 'contaminated.log' `
    -ExpectedExit 1 `
    -ExpectedMarker 'P2_ON_DAMAGE_PROBE INVALID'

Write-Output 'P2_ON_DAMAGE_PROBE_TESTS PASS cases=6 functional_dodge_pass=false'
