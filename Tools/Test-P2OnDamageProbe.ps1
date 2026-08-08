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

$failures = [System.Collections.Generic.List[string]]::new()
$startEvents = @(Get-Events 'dodge_counter_started')
$probeEvents = @(Get-Events 'damage_route_probe_observed')
$timingEvents = @(Get-Events 'damage_route_probe_timing_observed')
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
    if ((Get-Field $startEvent 'damage_boundaries') -ne
        '/Script/Pal.PalCharacterParameterComponent:OnDamage') {
        $failures.Add('OnDamage is not the sole registered damage boundary')
    }
    if ((Get-Field $startEvent 'damage_boundary_count') -ne '1') {
        $failures.Add('damage boundary count is not exactly one')
    }
    if ((Get-Field $startEvent 'damage_boundary_mode') -ne
        'OBSERVATION_ONLY') {
        $failures.Add('damage boundary is not observation-only')
    }
    if ((Get-Field $startEvent 'functional_damage_counter_enabled') -ne
        'false') {
        $failures.Add('functional damage counter is not disabled')
    }
}

if ($lines -match '/Script/Pal.PalUtility:CalcDamage') {
    $failures.Add('CalcDamage reference is present in the probe log')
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
    if ((Get-Field $event 'route') -ne
        'PAL_CHARACTER_PARAMETER_COMPONENT_ON_DAMAGE' -or
        (Get-Field $event 'phase') -ne 'before' -or
        (Get-Field $event 'observe_only') -ne 'true') {
        $failures.Add("probe mode fields invalid at line $($event.Line)")
        continue
    }
    foreach ($field in @('damage', 'actual_damage', 'base_power')) {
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
if ($timingEvents.Count -gt 0 -and $startEvents.Count -eq 1 -and
    (Get-Field $startEvents[0] 'damage_boundary_phases') -ne 'before,after') {
    $failures.Add('timing events require registered before and after phases')
}
foreach ($event in $timingEvents) {
    if ((Get-Field $event 'route') -ne
            'PAL_CHARACTER_PARAMETER_COMPONENT_ON_DAMAGE' -or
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
    $actualDamage = Convert-ToInvariantDecimal (
        Get-Field $event 'actual_damage'
    )
    $beforeActualDamage = Convert-ToInvariantDecimal (
        Get-Field $before 'actual_damage'
    )
    if (-not $entry.Ok -or -not $exit.Ok -or
        -not $beforeEntry.Ok -or -not $declaredDelta.Ok -or
        -not $actualDamage.Ok -or -not $beforeActualDamage.Ok -or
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
    $computedScaleMatch = $actualDamage.Value -gt 0 -and
        $computedDelta -eq ($actualDamage.Value * 1000)
    $declaredDecrease = (Get-Field $event 'hp_decreased_between_phases')
    $declaredScaleMatch = (Get-Field $event 'actual_damage_scale_1000_match')
    if ($entry.Value -ne $beforeEntry.Value -or
        $actualDamage.Value -ne $beforeActualDamage.Value -or
        $declaredDelta.Value -ne $computedDelta -or
        $declaredDecrease -ne $computedDecrease.ToString().ToLowerInvariant() -or
        $declaredScaleMatch -ne
            $computedScaleMatch.ToString().ToLowerInvariant() -or
        (Get-Field $event 'payload_unchanged') -ne 'true') {
        $failures.Add("timing readback mismatch at line $($event.Line)")
        continue
    }
    if ((Get-Field $before 'positive_damage') -eq 'true' -and
        $computedDecrease -and $computedScaleMatch) {
        $verifiedTimingEvents.Add($event)
    }
}

if ($failures.Count -gt 0) {
    foreach ($failure in $failures) {
        [Console]::WriteLine("P2_ON_DAMAGE_PROBE INVALID $failure")
    }
    exit 1
}

if ($positiveExactEvents.Count -gt 0) {
    $verifiedHpReads = @($positiveExactEvents | Where-Object {
        (Get-Field $_ 'hp_at_entry_status') -eq
            'VERIFIED_GET_HP_FIXED_POINT64'
    }).Count
    [Console]::WriteLine(
        "P2_ON_DAMAGE_PROBE ROUTE_OBSERVED positive_exact=$($positiveExactEvents.Count) hp_reads=$verifiedHpReads"
    )
    if ($verifiedTimingEvents.Count -gt 0) {
        [Console]::WriteLine(
            "P2_ON_DAMAGE_PROBE TIMING_PRE_HP_OBSERVED same_call_pairs=$($verifiedTimingEvents.Count) functional_dodge_pass=false"
        )
        exit 0
    }
    [Console]::WriteLine(
        'P2_ON_DAMAGE_PROBE TIMING_UNKNOWN pre_or_post_hp_not_proven=true functional_dodge_pass=false'
    )
    exit 0
}

if ($ObservedZoeHpDrop.IsPresent) {
    [Console]::WriteLine(
        'P2_ON_DAMAGE_PROBE ROUTE_CONTRADICTED visible_zoe_hp_drop=true positive_exact=0 functional_dodge_pass=false'
    )
    exit 0
}

[Console]::WriteLine(
    'P2_ON_DAMAGE_PROBE ROUTE_UNKNOWN visible_zoe_hp_drop=unknown positive_exact=0 functional_dodge_pass=false'
)
exit 2
