[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$LogPath,
    [ValidateSet('PERFORMED', 'NOT_PERFORMED', 'UNKNOWN')]
    [string]$SequenceStatus = 'UNKNOWN',
    [ValidateSet('PASS', 'FAIL', 'UNKNOWN')]
    [string]$ManualGameplayObservation = 'UNKNOWN'
)

$ErrorActionPreference = 'Stop'
$failures = [System.Collections.Generic.List[string]]::new()
$unknowns = [System.Collections.Generic.List[string]]::new()

function Add-Failure {
    param([string]$Message)
    $failures.Add($Message)
    Write-Output "P1C0_TRIGGER_LOG FAIL $Message"
}

function Add-Unknown {
    param([string]$Message)
    $unknowns.Add($Message)
    Write-Output "P1C0_TRIGGER_LOG UNKNOWN $Message"
}

function Parse-Record {
    param([string]$Line, [int]$LineNumber)
    $marker = $Line.IndexOf('ZSF|', [System.StringComparison]::Ordinal)
    if ($marker -lt 0) { return $null }
    $payload = $Line.Substring($marker).TrimEnd("`r", "`n")
    $fields = @{}
    foreach ($part in $payload.Split('|')) {
        $separator = $part.IndexOf('=')
        if ($separator -gt 0) {
            $key = $part.Substring(0, $separator)
            $value = $part.Substring($separator + 1)
            $fields[$key] = $value
        }
    }
    return [pscustomobject]@{
        Fields = $fields
        Line = $LineNumber
        Raw = $payload
    }
}

function Get-Field {
    param($Record, [string]$Name)
    if ($null -eq $Record -or -not $Record.Fields.ContainsKey($Name)) {
        return $null
    }
    return [string]$Record.Fields[$Name]
}

function Get-InvariantDouble {
    param($Record, [string]$Name)
    $text = Get-Field $Record $Name
    $value = 0.0
    $parsed = $null -ne $text -and [double]::TryParse(
        $text,
        [System.Globalization.NumberStyles]::Float,
        [System.Globalization.CultureInfo]::InvariantCulture,
        [ref]$value
    )
    return [pscustomobject]@{
        Parsed = $parsed
        Text = $text
        Value = $value
    }
}

function Find-Events {
    param([string]$Name)
    return @($records | Where-Object { (Get-Field $_ 'event') -eq $Name })
}

if (-not (Test-Path -LiteralPath $LogPath -PathType Leaf)) {
    Write-Output "P1C0_TRIGGER_LOG UNKNOWN log_missing=$LogPath"
    exit 2
}

$resolvedLog = (Resolve-Path -LiteralPath $LogPath).Path
$lines = [System.IO.File]::ReadAllLines($resolvedLog)
$content = [System.IO.File]::ReadAllText($resolvedLog)
$records = [System.Collections.Generic.List[object]]::new()
for ($index = 0; $index -lt $lines.Count; $index++) {
    $record = Parse-Record -Line $lines[$index] -LineNumber ($index + 1)
    if ($null -ne $record) { $records.Add($record) }
    if ([regex]::Matches($lines[$index], 'ZSF\|').Count -gt 1) {
        Add-Failure "physical-line concatenation at line $($index + 1)"
    }
}

foreach ($pattern in @(
    "module 'zsf.bootstrap' not found",
    'stack traceback',
    'attempt to call a nil value',
    'unhandled'
)) {
    if ($content.IndexOf($pattern, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
        Add-Failure "fatal runtime evidence '$pattern'"
    }
}

$capabilities = @(Find-Events 'capability_report')
if (@($capabilities | Where-Object { (Get-Field $_ 'mandatory_ready') -eq 'true' }).Count -lt 1) {
    Add-Unknown 'P0 mandatory capability baseline is missing'
}

$started = @(Find-Events 'runtime_started')
$p1cStarted = @($started | Where-Object {
    (Get-Field $_ 'runtime_mode') -eq 'P1C0_TRIGGER_OWNERSHIP_AUDIT'
})
if ($p1cStarted.Count -ne 1) {
    Add-Failure "expected one P1C0 runtime_started record; found $($p1cStarted.Count)"
} else {
    $record = $p1cStarted[0]
    $expected = @{
        gameplay_scope = 'OBSERVATION_ONLY'
        gameplay_enabled = 'false'
        combat_observation_enabled = 'true'
        combat_control_enabled = 'false'
        trigger_audit_enabled = 'true'
        weapon_preparation_enabled = 'true'
        weapon_preparation_policy = 'ADOPT_EXISTING_ONLY'
        weapon_generation_enabled = 'false'
        weapon_equip_enabled = 'false'
        weapon_fire_enabled = 'false'
        aim_control_enabled = 'false'
        reload_control_enabled = 'false'
        movement_control_enabled = 'false'
        native_ai_suppression_enabled = 'false'
    }
    foreach ($key in $expected.Keys) {
        if ((Get-Field $record $key) -ne $expected[$key]) {
            Add-Failure "runtime contract $key expected=$($expected[$key]) actual=$(Get-Field $record $key)"
        }
    }
}

$combatObserverStarted = @(Find-Events 'combat_observer_started')
if ($combatObserverStarted.Count -lt 1) {
    Add-Unknown 'P1A observer startup is missing'
}
$targetSelected = @(Find-Events 'target_selected')
if ($targetSelected.Count -lt 2) {
    Add-Unknown 'two P1A selected-target episodes were not observed'
}
$unsafeVerdicts = @(
    Find-Events 'target_safety_verdict' | Where-Object {
        (Get-Field $_ 'verdict') -eq 'ALLOW' -and
        ((Get-Field $_ 'active') -ne 'true' -or
         (Get-Field $_ 'dead') -ne 'false' -or
         (Get-Field $_ 'enemy') -ne 'true' -or
         (Get-Field $_ 'friend') -ne 'false')
    }
)
if ($unsafeVerdicts.Count -gt 0) {
    Add-Failure "unsafe P1A ALLOW verdicts=$($unsafeVerdicts.Count)"
}

$ready = @(Find-Events 'weapon_ready' | Where-Object {
    (Get-Field $_ 'readiness_path') -eq 'ADOPTED_EXISTING' -and
    (Get-Field $_ 'generation_requests') -eq '0' -and
    (Get-Field $_ 'change_requests') -eq '0' -and
    (Get-Field $_ 'equip_requests') -eq '0'
})
if ($ready.Count -lt 1) {
    Add-Unknown 'P1B exact ADOPTED_EXISTING readiness is missing'
}

$mutationEvents = @(
    $records | Where-Object {
        $event = Get-Field $_ 'event'
        $event -in @(
            'weapon_generation_request',
            'weapon_change_request',
            'weapon_equip_request',
            'gameplay_mutation'
        )
    }
)
if ($mutationEvents.Count -gt 0) {
    Add-Failure "P1C0 gameplay mutation events=$($mutationEvents.Count)"
}
$nonzeroMutationFields = @(
    $records | Where-Object {
        foreach ($name in @(
            'gameplay_mutation_count',
            'approved_weapon_mutation_count',
            'unexpected_gameplay_mutation_count'
        )) {
            $value = Get-Field $_ $name
            if ($null -ne $value -and $value -ne '0') { return $true }
        }
        return $false
    }
)
if ($nonzeroMutationFields.Count -gt 0) {
    Add-Failure "nonzero mutation ledger records=$($nonzeroMutationFields.Count)"
}

$auditStarted = @(Find-Events 'trigger_audit_started')
if ($auditStarted.Count -ne 1) {
    Add-Failure "expected one trigger_audit_started; found $($auditStarted.Count)"
}

$registrations = @(Find-Events 'registration_tracked' | Where-Object {
    (Get-Field $_ 'key') -like 'p1c0_*'
})
$duplicates = @($registrations | Group-Object { Get-Field $_ 'key' } | Where-Object Count -gt 1)
if ($duplicates.Count -gt 0) {
    Add-Failure "duplicate P1C0 hook registrations=$($duplicates.Count)"
}

$quietTransitions = @(Find-Events 'fire_audit_state_transition' | Where-Object {
    (Get-Field $_ 'to') -eq 'QUIET_BASELINE'
})
$firstTarget = @(Find-Events 'target_selected' | Sort-Object Line | Select-Object -First 1)
if ($quietTransitions.Count -lt 1 -or $firstTarget.Count -lt 1) {
    Add-Unknown 'quiet-baseline time boundary is incomplete'
} else {
    $quietLine = @($quietTransitions | Sort-Object Line | Select-Object -First 1)[0].Line
    $targetLine = $firstTarget[0].Line
    $quietEvidence = @($records | Where-Object {
        $_.Line -gt $quietLine -and $_.Line -lt $targetLine -and
        (Get-Field $_ 'event') -in @('trigger_entry_observed', 'shot_evidence_observed')
    })
    if ($quietEvidence.Count -gt 0) {
        Add-Failure "quiet baseline contains trigger/shot evidence=$($quietEvidence.Count)"
    }
}

$boundaries = @(Find-Events 'trigger_audit_boundary')
if ($boundaries.Count -gt 0) {
    $conflicts = @($boundaries | Where-Object {
        (Get-Field $_ 'ownership_result') -in @(
            'TRIGGER_EVIDENCE_CONFLICT',
            'UNHOOKED_NATIVE_FIRE_PATH'
        ) -or (Get-Field $_ 'boundary') -eq 'SHOT_AFTER_STOP_DECLARED'
    })
    if ($conflicts.Count -gt 0) {
        Add-Failure "contradictory trigger-audit boundaries=$($conflicts.Count)"
    } else {
        Add-Unknown "trigger-audit boundary requires more evidence count=$($boundaries.Count)"
    }
}

$triggerEntries = @(Find-Events 'trigger_entry_observed')
$nativeEntryPoints = @(
    $triggerEntries |
        Where-Object { (Get-Field $_ 'origin') -eq 'native_external' } |
        ForEach-Object { Get-Field $_ 'method_path' } |
        Where-Object { $_ } |
        Sort-Object -Unique
)
if ($nativeEntryPoints.Count -lt 1) {
    Add-Unknown 'no exact native trigger entry point was observed'
}

$episodes = @(Find-Events 'native_fire_episode_completed')
$episodeDurationReports = [System.Collections.Generic.List[object]]::new()
$durationEvidence = @{
    TARGET_DEAD = [System.Collections.Generic.List[string]]::new()
    ZOE_RECALLED = [System.Collections.Generic.List[string]]::new()
}
$approvedRoutes = @(
    'PalMonsterEquipWeaponBase.ShootOneBullet',
    'PalShooterComponent.OnShootBullet'
)
foreach ($episode in $episodes) {
    $route = Get-Field $episode 'countable_shot_route'
    $shots = 0
    [void][int]::TryParse((Get-Field $episode 'observed_shots'), [ref]$shots)
    $falseSamples = 0
    [void][int]::TryParse((Get-Field $episode 'false_stop_samples'), [ref]$falseSamples)
    $triggers = 0
    [void][int]::TryParse((Get-Field $episode 'matching_trigger_entries'), [ref]$triggers)
    if ($route -notin $approvedRoutes -or $shots -lt 1 -or
        $falseSamples -lt 2 -or $triggers -lt 1) {
        Add-Failure "incomplete exact episode evidence at line $($episode.Line)"
    }

    $stopReason = Get-Field $episode 'stop_reason'
    if ($stopReason -in @('TARGET_DEAD', 'ZOE_RECALLED')) {
        $firstClock = Get-InvariantDouble $episode 'first_shot_clock'
        $lastClock = Get-InvariantDouble $episode 'last_shot_clock'
        $durationResult = 'UNKNOWN'
        $spanText = 'unknown'
        if ($firstClock.Parsed -and $lastClock.Parsed) {
            $span = $lastClock.Value - $firstClock.Value
            $spanText = $span.ToString(
                'F3',
                [System.Globalization.CultureInfo]::InvariantCulture
            )
            if ($span -lt 8.0) {
                $durationResult = 'FAIL'
            } else {
                $durationResult = 'PASS'
            }
        }
        $episodeDurationReports.Add([pscustomobject]@{
            EpisodeId = (Get-Field $episode 'fire_episode_id')
            TargetAddress = (Get-Field $episode 'target_address')
            TargetEpoch = (Get-Field $episode 'target_epoch')
            StopReason = $stopReason
            FirstClock = if ($null -ne $firstClock.Text) { $firstClock.Text } else { 'unknown' }
            LastClock = if ($null -ne $lastClock.Text) { $lastClock.Text } else { 'unknown' }
            Span = $spanText
            DurationResult = $durationResult
        })
        $durationEvidence[$stopReason].Add($durationResult)
    }
}
$deathEpisodes = @($episodes | Where-Object { (Get-Field $_ 'stop_reason') -eq 'TARGET_DEAD' })
$recallEpisodes = @($episodes | Where-Object { (Get-Field $_ 'stop_reason') -eq 'ZOE_RECALLED' })
if ($deathEpisodes.Count -lt 1) { Add-Unknown 'target-death native-fire episode missing' }
if ($recallEpisodes.Count -lt 1) { Add-Unknown 'recall native-fire episode missing' }
foreach ($stopReason in @('TARGET_DEAD', 'ZOE_RECALLED')) {
    $results = @($durationEvidence[$stopReason])
    if ($results -contains 'PASS') {
        continue
    }
    if ($results -contains 'FAIL') {
        Add-Failure "no qualifying $stopReason episode reached native_fire_span_seconds >= 8.000"
    } elseif ($results.Count -gt 0) {
        Add-Unknown "no parseable $stopReason episode duration"
    }
}

$ownershipRecords = @(Find-Events 'trigger_ownership_result' | Where-Object {
    (Get-Field $_ 'ownership_result') -eq 'NATIVE_AI_TRIGGER_OWNER_CONFIRMED'
})
if ($ownershipRecords.Count -lt 1) {
    Add-Unknown 'native trigger ownership result is not confirmed'
}

$postStopViolations = @(
    $records | Where-Object {
        $value = Get-Field $_ 'post_stop_shot_violations'
        $null -ne $value -and $value -ne '0'
    }
)
if ($postStopViolations.Count -gt 0) {
    Add-Failure "post-stop shot violations=$($postStopViolations.Count)"
}

$observerErrors = @(
    $records | Where-Object {
        (Get-Field $_ 'level') -eq 'ERROR' -and
        (Get-Field $_ 'event') -in @(
            'zoe_observation_failed',
            'combat_observer_tick_failed',
            'trigger_audit_tick_failed',
            'hook_callback_failed'
        )
    }
)
if ($observerErrors.Count -gt 0) {
    Add-Failure "observer/hook errors=$($observerErrors.Count)"
}

$infoRecords = @($records | Where-Object { (Get-Field $_ 'level') -eq 'INFO' })
if ($infoRecords.Count -gt 1000) {
    Add-Failure "INFO polling flood records=$($infoRecords.Count)"
}
$unchangedProbeRecords = @($infoRecords | Where-Object {
    (Get-Field $_ 'event') -eq 'native_candidate_boundary_probe'
})
$unchangedDuplicates = @(
    $unchangedProbeRecords |
        Group-Object Raw |
        Where-Object Count -gt 5
)
if ($unchangedDuplicates.Count -gt 0) {
    Add-Failure "unchanged INFO diagnostic groups=$($unchangedDuplicates.Count)"
}

if ($SequenceStatus -ne 'PERFORMED') {
    Add-Unknown "required live sequence status=$SequenceStatus"
}
if ($ManualGameplayObservation -eq 'FAIL') {
    Add-Failure 'manual gameplay observation failed'
} elseif ($ManualGameplayObservation -ne 'PASS') {
    Add-Unknown "manual gameplay observation=$ManualGameplayObservation"
}

$observedShots = 0
foreach ($episode in $episodes) {
    $count = 0
    if ([int]::TryParse((Get-Field $episode 'observed_shots'), [ref]$count)) {
        $observedShots += $count
    }
}
$unrelatedIgnored = 0
foreach ($record in $records) {
    $value = Get-Field $record 'unrelated_trigger_events_ignored'
    $parsed = 0
    if ($null -ne $value -and [int]::TryParse($value, [ref]$parsed)) {
        $unrelatedIgnored = [Math]::Max($unrelatedIgnored, $parsed)
    }
}
$ownership = if ($ownershipRecords.Count -gt 0) {
    'NATIVE_AI_TRIGGER_OWNER_CONFIRMED'
} elseif ($boundaries.Count -gt 0) {
    Get-Field $boundaries[-1] 'ownership_result'
} else { 'UNKNOWN' }
$routes = @(
    $episodes |
        ForEach-Object { Get-Field $_ 'countable_shot_route' } |
        Where-Object { $_ } |
        Sort-Object -Unique
)

Write-Output "P1C0_TRIGGER_LOG REPORT native_trigger_entry_points=$($nativeEntryPoints -join ',')"
Write-Output "P1C0_TRIGGER_LOG REPORT matching_trigger_entries=$($triggerEntries.Count)"
Write-Output "P1C0_TRIGGER_LOG REPORT countable_shot_route=$($routes -join ',')"
Write-Output "P1C0_TRIGGER_LOG REPORT observed_shots=$observedShots"
Write-Output "P1C0_TRIGGER_LOG REPORT native_fire_episodes=$($episodes.Count)"
Write-Output "P1C0_TRIGGER_LOG REPORT target_dead_stop_episodes=$($deathEpisodes.Count)"
Write-Output "P1C0_TRIGGER_LOG REPORT recall_stop_episodes=$($recallEpisodes.Count)"
Write-Output "P1C0_TRIGGER_LOG REPORT post_stop_shot_violations=$($postStopViolations.Count)"
Write-Output "P1C0_TRIGGER_LOG REPORT unrelated_trigger_events_ignored=$unrelatedIgnored"
Write-Output "P1C0_TRIGGER_LOG REPORT ownership_result=$ownership"
Write-Output "P1C0_TRIGGER_LOG REPORT mutation_count=$($mutationEvents.Count + $nonzeroMutationFields.Count)"
Write-Output "P1C0_TRIGGER_LOG REPORT zsf_records=$($records.Count) physical_lines=$($lines.Count)"
foreach ($episodeReport in $episodeDurationReports) {
    $episodeId = if ($episodeReport.EpisodeId) { $episodeReport.EpisodeId } else { 'unknown' }
    $targetAddress = if ($episodeReport.TargetAddress) { $episodeReport.TargetAddress } else { 'unknown' }
    $targetEpoch = if ($episodeReport.TargetEpoch) { $episodeReport.TargetEpoch } else { 'unknown' }
    Write-Output (
        'P1C0_TRIGGER_LOG EPISODE ' +
        "episode_id=$episodeId " +
        "target_address=$targetAddress " +
        "target_epoch=$targetEpoch " +
        "stop_reason=$($episodeReport.StopReason) " +
        "first_countable_shot_clock=$($episodeReport.FirstClock) " +
        "last_countable_shot_clock=$($episodeReport.LastClock) " +
        "native_fire_span_seconds=$($episodeReport.Span) " +
        'required_native_fire_span_seconds=8.000 ' +
        "duration_result=$($episodeReport.DurationResult)"
    )
}

if ($failures.Count -gt 0) {
    Write-Output "P1C0_TRIGGER_LOG RESULT=FAIL failures=$($failures.Count) unknowns=$($unknowns.Count)"
    exit 1
}
if ($unknowns.Count -gt 0) {
    Write-Output "P1C0_TRIGGER_LOG RESULT=UNKNOWN failures=0 unknowns=$($unknowns.Count)"
    exit 2
}
Write-Output 'P1C0_TRIGGER_LOG RESULT=PASS failures=0 unknowns=0'
exit 0
