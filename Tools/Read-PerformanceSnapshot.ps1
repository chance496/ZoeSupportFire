[CmdletBinding()]
param(
    [string]$LogPath,
    [string]$GameRoot = 'E:\SteamLibrary\steamapps\common\Palworld',
    [int]$FromSerial = 0,
    [int]$ToSerial = [int]::MaxValue,
    [switch]$IncludeZero
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

if ([string]::IsNullOrWhiteSpace($LogPath)) {
    $LogPath = Join-Path $GameRoot 'Mods\NativeMods\UE4SS\UE4SS.log'
}
if (-not (Test-Path -LiteralPath $LogPath -PathType Leaf)) {
    throw "UE4SS log was not found: $LogPath"
}
$resolvedLog = (Resolve-Path -LiteralPath $LogPath).Path
# UE4SS keeps the live log open for writing. Read with the sharing semantics
# used by Get-Content so snapshots can be inspected before the game exits.
$content = [string](Get-Content -LiteralPath $resolvedLog -Raw -Encoding UTF8)
$matches = [regex]::Matches(
    $content,
    'ZSF_PERF_SNAPSHOT_V1\s+(\{[^{}\r\n]*\})'
)
if ($matches.Count -eq 0) {
    Write-Output "PERF_SNAPSHOT_READ EMPTY log=$resolvedLog"
    exit 2
}

$records = [Collections.Generic.List[object]]::new()
foreach ($match in $matches) {
    try {
        $payload = $match.Groups[1].Value | ConvertFrom-Json
        if ($null -ne $payload.snapshot_serial) {
            $records.Add($payload)
        }
    }
    catch {
        Write-Warning "Ignoring malformed performance snapshot: $($_.Exception.Message)"
    }
}
if ($records.Count -eq 0) {
    Write-Output "PERF_SNAPSHOT_READ EMPTY valid_records=0 log=$resolvedLog"
    exit 2
}

function Get-Number {
    param([object]$Record, [string]$Name)
    if ($null -eq $Record) { return 0.0 }
    $property = $Record.PSObject.Properties[$Name]
    if ($null -eq $property) { return 0.0 }
    $number = 0.0
    if (-not [double]::TryParse(
        [string]$property.Value,
        [Globalization.NumberStyles]::Float,
        [Globalization.CultureInfo]::InvariantCulture,
        [ref]$number
    )) {
        return 0.0
    }
    return $number
}

function Get-Text {
    param([object]$Record, [string]$Name, [string]$Default = 'unavailable')
    if ($null -eq $Record) { return $Default }
    $property = $Record.PSObject.Properties[$Name]
    if ($null -eq $property -or $null -eq $property.Value) { return $Default }
    return [string]$property.Value
}

# snapshot_serial restarts at one on each game/profile launch. The latest
# monotonic serial run is the one a user normally wants from an accumulated
# UE4SS log.
$latestSession = [Collections.Generic.List[object]]::new()
$previousSerial = -1
foreach ($record in $records) {
    $serial = [int](Get-Number $record 'snapshot_serial')
    if ($latestSession.Count -gt 0 -and $serial -le $previousSerial) {
        $latestSession.Clear()
    }
    $latestSession.Add($record)
    $previousSerial = $serial
}

$selected = @($latestSession | Where-Object {
    $serial = [int](Get-Number $_ 'snapshot_serial')
    $serial -ge $FromSerial -and $serial -le $ToSerial
})
if ($selected.Count -eq 0) {
    Write-Output (
        'PERF_SNAPSHOT_READ EMPTY selected=0 from_serial={0} to_serial={1}' -f
        $FromSerial,
        $ToSerial
    )
    exit 2
}

$profileSemantics = @(
    $selected |
        ForEach-Object {
            Get-Text $_ 'profile_semantics' 'legacy_unspecified'
        } |
        Sort-Object -Unique
)
$diagnosticGateStates = @(
    $selected |
        ForEach-Object {
            (Get-Text $_ 'diagnostic_gates_enabled' 'unavailable').ToLowerInvariant()
        } |
        Sort-Object -Unique
)
if ($profileSemantics.Count -ne 1 -or $diagnosticGateStates.Count -ne 1) {
    throw (
        'Selected snapshots mix incompatible profile semantics: semantics={0} diagnostics={1}' -f
        ($profileSemantics -join ','),
        ($diagnosticGateStates -join ',')
    )
}

$first = $selected[0]
$last = $selected[$selected.Count - 1]
$baseline = if ($selected.Count -gt 1) { $first } else { $null }
$firstSerial = [int](Get-Number $first 'snapshot_serial')
$lastSerial = [int](Get-Number $last 'snapshot_serial')
$elapsedMs = Get-Number $last 'profile_elapsed_ms'
if ($null -ne $baseline) {
    $elapsedMs -= Get-Number $baseline 'profile_elapsed_ms'
}
$elapsedMs = [math]::Max(0.0, $elapsedMs)
$elapsedSeconds = $elapsedMs / 1000.0
$mode = if ($null -eq $baseline) { 'cumulative' } else { 'delta' }

Write-Output (
    'PERF_SNAPSHOT_READ LOG path={0} records={1} selected={2} mode={3} serial={4}-{5} profile_clock_seconds={6:F3} state={7} profile_semantics={8} diagnostic_gates_enabled={9}' -f
    $resolvedLog,
    $records.Count,
    $selected.Count,
    $mode,
    $firstSerial,
    $lastSerial,
    $elapsedSeconds,
    (Get-Text $last 'helicopter_state'),
    $profileSemantics[0],
    $diagnosticGateStates[0]
)

$scopes = @(
    'helicopter_tick',
    'native_ride_state',
    'native_ride_marker_state',
    'mounted_context_availability',
    'mounted_ai_tick_guard',
    'mounted_heading_source',
    'mounted_heading_sync',
    'mounted_control_watchdog',
    'mounted_combat_context_refresh',
    'mounted_combat_context_cache',
    'mounted_player_shoot_guard',
    'mounted_zoe_shoot_guard',
    'mounted_machinegun_component_ensure',
    'mounted_interact_adapter',
    'mounted_interact_input_state',
    'mounted_interact_mapping',
    'mounted_interact_enable_repair',
    'mounted_ride_interact_enable',
    'ride_target_watchdog',
    'mounted_interact_census',
    'machinegun_input_poll',
    'machinegun_mapping_refresh',
    'machinegun_input_state',
    'machinegun_fire_loop_20ms',
    'machinegun_aim_update',
    'machinegun_aim_trace',
    'shootbullet_dispatch',
    'bonus_rocket_processing',
    'bonus_rocket_spawn'
)
$states = @(
    'absent',
    'approaching',
    'boarding',
    'mounted',
    'dismounting',
    'returning',
    'destroyed',
    'unknown'
)

function Get-Delta {
    param([string]$Name)
    $value = Get-Number $last $Name
    if ($null -ne $baseline) {
        $value -= Get-Number $baseline $Name
    }
    return [math]::Max(0.0, $value)
}

Write-Output (
    'PERF_SNAPSHOT_MACHINEGUN_TEST activations={0:F0} active={1} loop_starts={2:F0} loop_stops={3:F0} trigger_releases={4:F0} direct_shots={5:F0}' -f
    (Get-Delta 'machinegun_test_fire_activation_count'),
    (Get-Text $last 'machinegun_test_fire_active' 'unavailable').ToLowerInvariant(),
    (Get-Delta 'mounted_machinegun_fire_loop_starts'),
    (Get-Delta 'mounted_machinegun_fire_loop_stops'),
    (Get-Delta 'mounted_machinegun_trigger_releases'),
    (Get-Delta 'mounted_machinegun_direct_shots')
)
Write-Output (
    'PERF_SNAPSHOT_KEYBINDS snapshot_F8={0} fire_F7={1}' -f
    (Get-Text $last 'snapshot_keybind_installed').ToLowerInvariant(),
    (Get-Text $last 'machinegun_test_keybind_installed').ToLowerInvariant()
)

foreach ($scope in $scopes) {
    $prefix = "timing_$scope"
    $instrumented = (Get-Text $last ($prefix + '_instrumented') 'false')
    $calls = Get-Delta ($prefix + '_calls')
    $errors = Get-Delta ($prefix + '_errors')
    $totalMs = Get-Delta ($prefix + '_total_ms')
    $lifetimeMaxMs = Get-Number $last ($prefix + '_max_ms')
    if ($IncludeZero -or $calls -gt 0 -or $instrumented -ne 'True') {
        $averageUs = if ($calls -gt 0) { $totalMs * 1000.0 / $calls } else { 0.0 }
        $callsPerSecond = if ($elapsedSeconds -gt 0) {
            $calls / $elapsedSeconds
        } else { 0.0 }
        $msPerSecond = if ($elapsedSeconds -gt 0) {
            $totalMs / $elapsedSeconds
        } else { 0.0 }
        Write-Output (
            'PERF_SNAPSHOT_SCOPE scope={0} instrumented={1} calls={2:F0} errors={3:F0} total_ms={4:F3} avg_us={5:F1} lifetime_max_ms={6:F3} calls_per_profile_second={7:F2} ms_per_profile_second={8:F3}' -f
            $scope,
            $instrumented.ToLowerInvariant(),
            $calls,
            $errors,
            $totalMs,
            $averageUs,
            $lifetimeMaxMs,
            $callsPerSecond,
            $msPerSecond
        )
    }
    foreach ($state in $states) {
        $statePrefix = $prefix + '_' + $state
        $stateCalls = Get-Delta ($statePrefix + '_calls')
        if (-not $IncludeZero -and $stateCalls -le 0) { continue }
        $stateErrors = Get-Delta ($statePrefix + '_errors')
        $stateTotalMs = Get-Delta ($statePrefix + '_total_ms')
        $stateMaxMs = Get-Number $last ($statePrefix + '_max_ms')
        $stateAverageUs = if ($stateCalls -gt 0) {
            $stateTotalMs * 1000.0 / $stateCalls
        } else { 0.0 }
        Write-Output (
            'PERF_SNAPSHOT_STATE scope={0} state={1} calls={2:F0} errors={3:F0} total_ms={4:F3} avg_us={5:F1} lifetime_max_ms={6:F3}' -f
            $scope,
            $state,
            $stateCalls,
            $stateErrors,
            $stateTotalMs,
            $stateAverageUs,
            $stateMaxMs
        )
    }
}

if ((Get-Text $last 'timing_clock_supported' 'false') -ne 'True') {
    Write-Output 'PERF_SNAPSHOT_READ WARNING timing_clock=unavailable durations_are_zero'
}
Write-Output 'PERF_SNAPSHOT_READ PASS'
exit 0
