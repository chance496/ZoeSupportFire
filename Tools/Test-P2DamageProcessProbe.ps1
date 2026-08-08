[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$LogPath,
    [switch]$ObservedZoeHpDrop
)

$ErrorActionPreference = 'Stop'

function Decode-ZsfValue {
    param([string]$Value)
    if ($null -eq $Value) {
        return $null
    }
    try {
        return [uri]::UnescapeDataString($Value)
    } catch {
        return $Value
    }
}

function Get-Field {
    param(
        [object]$Record,
        [string]$Name
    )
    if ($null -eq $Record -or
        $null -eq $Record.Fields -or
        -not $Record.Fields.ContainsKey($Name)) {
        return $null
    }
    return [string]$Record.Fields[$Name]
}

function Test-UsableAddress {
    param([string]$Address)
    if ([string]::IsNullOrWhiteSpace($Address)) {
        return $false
    }
    return $Address.ToLowerInvariant() -notin @(
        'unknown', 'none', 'nil', 'unavailable', '0'
    )
}

function Convert-ToInvariantDecimal {
    param([string]$Value)
    [decimal]$parsed = 0
    $ok = [decimal]::TryParse(
        $Value,
        [System.Globalization.NumberStyles]::Float,
        [System.Globalization.CultureInfo]::InvariantCulture,
        [ref]$parsed
    )
    return [pscustomobject]@{
        Ok = $ok
        Value = $parsed
    }
}

if (-not (Test-Path -LiteralPath $LogPath -PathType Leaf)) {
    throw "Probe log not found: $LogPath"
}

$lines = @(Get-Content -LiteralPath $LogPath)
$records = [System.Collections.Generic.List[object]]::new()
for ($lineNumber = 0; $lineNumber -lt $lines.Count; $lineNumber++) {
    $line = [string]$lines[$lineNumber]
    $start = $line.IndexOf('ZSF|', [StringComparison]::Ordinal)
    if ($start -lt 0) {
        continue
    }
    $fields = @{}
    foreach ($segment in $line.Substring($start).Split('|')) {
        $separator = $segment.IndexOf('=')
        if ($separator -le 0) {
            continue
        }
        $key = $segment.Substring(0, $separator)
        $value = $segment.Substring($separator + 1)
        $fields[$key] = Decode-ZsfValue $value
    }
    $records.Add([pscustomobject]@{
        Fields = $fields
        Line = $lineNumber + 1
    })
}

function Get-Events {
    param([string]$Name)
    return @($records | Where-Object {
        (Get-Field $_ 'event') -eq $Name
    })
}

$route = 'PAL_UTILITY_PROCESS_DAMAGE_AND_PLAY_EFFECTS_BY_DAMAGE_INFO'
$path = '/Script/Pal.PalUtility:ProcessDamageAndPlayEffectsByDamageInfo'
$failures = [System.Collections.Generic.List[string]]::new()
$startEvents = @(Get-Events 'dodge_counter_started')
$probeEvents = @(Get-Events 'damage_process_probe_observed')
$timingEvents = @(Get-Events 'damage_process_probe_timing_observed')
$functionalEventNames = @(
    'dodge_counter_decision',
    'dodge_roll_active_before_damage_zero',
    'dodge_damage_zeroed_before_return',
    'dodge_grenade_spawned_and_moving'
)

if ($startEvents.Count -ne 1) {
    $failures.Add("dodge_counter_started expected=1 actual=$($startEvents.Count)")
} else {
    $startEvent = $startEvents[0]
    if ((Get-Field $startEvent 'damage_boundaries') -ne $path) {
        $failures.Add('damage-process function is not the sole registered boundary')
    }
    if ((Get-Field $startEvent 'damage_boundary_count') -ne '1') {
        $failures.Add('damage boundary count is not exactly one')
    }
    if ((Get-Field $startEvent 'damage_boundary_mode') -ne
        'OBSERVATION_ONLY') {
        $failures.Add('damage boundary is not observation-only')
    }
    if ((Get-Field $startEvent 'damage_boundary_phases') -ne
        'before,after') {
        $failures.Add('before and after phases are not both registered')
    }
    if ((Get-Field $startEvent 'functional_damage_counter_enabled') -ne
        'false') {
        $failures.Add('functional damage counter is not disabled')
    }
}

if ($lines -match '/Script/Pal.PalCharacterParameterComponent:OnDamage') {
    $failures.Add('answered OnDamage boundary is still present in the probe log')
}
foreach ($eventName in $functionalEventNames) {
    $count = @(Get-Events $eventName).Count
    if ($count -ne 0) {
        $failures.Add("functional event $eventName expected=0 actual=$count")
    }
}

$exactEvents = [System.Collections.Generic.List[object]]::new()
$positiveExactEvents = [System.Collections.Generic.List[object]]::new()
foreach ($event in $probeEvents) {
    $owner = Get-Field $event 'component_owner_address'
    $defender = Get-Field $event 'defender_address'
    $zoe = Get-Field $event 'zoe_actor_address'
    $attacker = Get-Field $event 'attacker_address'
    if (-not (Test-UsableAddress $owner) -or
        $owner -ne $defender -or $owner -ne $zoe) {
        $failures.Add("triple identity mismatch at line $($event.Line)")
        continue
    }
    if (-not (Test-UsableAddress $attacker) -or $attacker -eq $zoe) {
        $failures.Add("attacker identity invalid at line $($event.Line)")
        continue
    }
    if ((Get-Field $event 'explicit_attacker_matches_embedded') -ne 'true') {
        $failures.Add("embedded attacker mismatch at line $($event.Line)")
        continue
    }
    if ((Get-Field $event 'route') -ne $route -or
        (Get-Field $event 'phase') -ne 'before' -or
        (Get-Field $event 'observe_only') -ne 'true') {
        $failures.Add("probe mode fields invalid at line $($event.Line)")
        continue
    }
    foreach ($field in @('native_damage', 'no_damage', 'base_power')) {
        if ($null -eq (Get-Field $event $field)) {
            $failures.Add("missing $field at line $($event.Line)")
        }
    }
    $exactEvents.Add($event)
    if ((Get-Field $event 'positive_damage') -eq 'true') {
        $positiveExactEvents.Add($event)
    }
}

$verifiedTimingEvents = [System.Collections.Generic.List[object]]::new()
foreach ($event in $timingEvents) {
    if ((Get-Field $event 'route') -ne $route -or
        (Get-Field $event 'phase') -ne 'after' -or
        (Get-Field $event 'observe_only') -ne 'true' -or
        (Get-Field $event 'timing_pair_verified') -ne 'true') {
        $failures.Add("timing mode fields invalid at line $($event.Line)")
        continue
    }

    $serial = Get-Field $event 'probe_serial'
    $depth = Get-Field $event 'probe_depth'
    $component = Get-Field $event 'component_address'
    $defender = Get-Field $event 'defender_address'
    $zoe = Get-Field $event 'zoe_actor_address'
    $beforeMatches = @($exactEvents | Where-Object {
        (Get-Field $_ 'probe_serial') -eq $serial -and
        (Get-Field $_ 'probe_depth') -eq $depth -and
        (Get-Field $_ 'component_address') -eq $component -and
        (Get-Field $_ 'defender_address') -eq $defender -and
        (Get-Field $_ 'zoe_actor_address') -eq $zoe
    })
    if ([string]::IsNullOrWhiteSpace($serial) -or
        [string]::IsNullOrWhiteSpace($depth) -or
        -not (Test-UsableAddress $component) -or
        -not (Test-UsableAddress $defender) -or
        $defender -ne $zoe -or
        $beforeMatches.Count -ne 1) {
        $failures.Add("timing pair identity mismatch at line $($event.Line)")
        continue
    }

    $before = $beforeMatches[0]
    $entry = Convert-ToInvariantDecimal (Get-Field $event 'hp_at_entry')
    $beforeEntry = Convert-ToInvariantDecimal (Get-Field $before 'hp_at_entry')
    $exit = Convert-ToInvariantDecimal (Get-Field $event 'hp_at_exit')
    $declaredDelta = Convert-ToInvariantDecimal (Get-Field $event 'hp_delta')
    $nativeDamage = Convert-ToInvariantDecimal (
        Get-Field $event 'native_damage'
    )
    $beforeNativeDamage = Convert-ToInvariantDecimal (
        Get-Field $before 'native_damage'
    )
    if (-not $entry.Ok -or -not $exit.Ok -or
        -not $beforeEntry.Ok -or -not $declaredDelta.Ok -or
        -not $nativeDamage.Ok -or -not $beforeNativeDamage.Ok -or
        (Get-Field $event 'hp_at_entry_status') -ne
            'VERIFIED_GET_HP_FIXED_POINT64' -or
        (Get-Field $before 'hp_at_entry_status') -ne
            'VERIFIED_GET_HP_FIXED_POINT64' -or
        (Get-Field $event 'hp_at_exit_status') -ne
            'VERIFIED_GET_HP_FIXED_POINT64') {
        $failures.Add("timing HP fields invalid at line $($event.Line)")
        continue
    }

    $computedDelta = $entry.Value - $exit.Value
    $computedDecrease = $computedDelta -gt 0
    $computedScaleMatch = $nativeDamage.Value -gt 0 -and
        $computedDelta -eq ($nativeDamage.Value * 1000)
    if ($entry.Value -ne $beforeEntry.Value -or
        $nativeDamage.Value -ne $beforeNativeDamage.Value -or
        $declaredDelta.Value -ne $computedDelta -or
        (Get-Field $event 'hp_decreased_between_phases') -ne
            $computedDecrease.ToString().ToLowerInvariant() -or
        (Get-Field $event 'native_damage_scale_1000_match') -ne
            $computedScaleMatch.ToString().ToLowerInvariant() -or
        (Get-Field $event 'pre_hp_boundary_candidate') -ne
            $computedDecrease.ToString().ToLowerInvariant() -or
        (Get-Field $event 'payload_unchanged') -ne 'true') {
        $failures.Add("timing readback mismatch at line $($event.Line)")
        continue
    }
    if ((Get-Field $before 'positive_damage') -eq 'true' -and
        $nativeDamage.Value -gt 0 -and $computedDecrease) {
        $verifiedTimingEvents.Add($event)
    }
}

if ($failures.Count -gt 0) {
    foreach ($failure in $failures) {
        [Console]::WriteLine("P2_DAMAGE_PROCESS_PROBE INVALID $failure")
    }
    exit 1
}

if ($positiveExactEvents.Count -gt 0) {
    $verifiedHpReads = @($positiveExactEvents | Where-Object {
        (Get-Field $_ 'hp_at_entry_status') -eq
            'VERIFIED_GET_HP_FIXED_POINT64'
    }).Count
    [Console]::WriteLine(
        "P2_DAMAGE_PROCESS_PROBE ROUTE_OBSERVED positive_exact=$($positiveExactEvents.Count) hp_reads=$verifiedHpReads"
    )
    if ($verifiedTimingEvents.Count -gt 0) {
        [Console]::WriteLine(
            "P2_DAMAGE_PROCESS_PROBE PRE_HP_OBSERVED same_call_pairs=$($verifiedTimingEvents.Count) functional_dodge_pass=false"
        )
        exit 0
    }
    [Console]::WriteLine(
        'P2_DAMAGE_PROCESS_PROBE TIMING_UNKNOWN hp_not_changed_inside_boundary=true functional_dodge_pass=false'
    )
    exit 0
}

if ($ObservedZoeHpDrop.IsPresent) {
    [Console]::WriteLine(
        'P2_DAMAGE_PROCESS_PROBE ROUTE_CONTRADICTED visible_zoe_hp_drop=true positive_exact=0 functional_dodge_pass=false'
    )
    exit 0
}

[Console]::WriteLine(
    'P2_DAMAGE_PROCESS_PROBE ROUTE_UNKNOWN visible_zoe_hp_drop=unknown positive_exact=0 functional_dodge_pass=false'
)
exit 2
