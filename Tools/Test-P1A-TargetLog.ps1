[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$LogPath,
    [ValidateSet('PERFORMED', 'NOT_PERFORMED')]
    [string]$SequenceStatus = 'NOT_PERFORMED',
    [ValidateSet('PASS', 'FAIL', 'UNKNOWN')]
    [string]$ManualGameplayObservation = 'UNKNOWN',
    [double]$RapidReselectionSeconds = 2.5
)

$ErrorActionPreference = 'Stop'
$failures = [System.Collections.Generic.List[string]]::new()
$unknowns = [System.Collections.Generic.List[string]]::new()

function Add-Failure {
    param([string]$Message)
    $failures.Add($Message)
    Write-Output "P1A_LOG FAIL $Message"
}

function Add-Unknown {
    param([string]$Message)
    $unknowns.Add($Message)
    Write-Output "P1A_LOG UNKNOWN $Message"
}

function Get-Field {
    param(
        [object]$Record,
        [string]$Name
    )
    if ($null -eq $Record -or -not $Record.Fields.ContainsKey($Name)) {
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

function Get-PresenceKey {
    param([string]$Address, [string]$PresenceEpoch)
    return "$Address|$PresenceEpoch"
}

if (-not (Test-Path -LiteralPath $LogPath -PathType Leaf)) {
    throw "UE4SS log was not found: $LogPath"
}
if ($RapidReselectionSeconds -lt 0) {
    throw 'RapidReselectionSeconds must be non-negative'
}

$resolvedLog = (Resolve-Path -LiteralPath $LogPath).Path
$lines = [System.IO.File]::ReadAllLines($resolvedLog)
$records = [System.Collections.Generic.List[object]]::new()
$physicalLineConcatenations = 0
for ($index = 0; $index -lt $lines.Count; $index++) {
    $line = $lines[$index]
    $prefixMatches = [regex]::Matches($line, 'ZSF\|')
    if ($prefixMatches.Count -gt 1) {
        $physicalLineConcatenations++
        Add-Failure "one physical line contains $($prefixMatches.Count) ZSF records at line $($index + 1)"
    }
    if ($prefixMatches.Count -eq 0) {
        continue
    }
    $payload = $line.Substring($prefixMatches[0].Index)
    $fields = @{}
    foreach ($part in $payload.Split('|')) {
        $separator = $part.IndexOf('=')
        if ($separator -gt 0) {
            $fields[$part.Substring(0, $separator)] =
                $part.Substring($separator + 1)
        }
    }
    $timestamp = $null
    if ($line -match '^\[([^\]]+)\]') {
        $parsed = [datetime]::MinValue
        if ([datetime]::TryParse(
            $Matches[1],
            [Globalization.CultureInfo]::InvariantCulture,
            [Globalization.DateTimeStyles]::None,
            [ref]$parsed
        )) {
            $timestamp = $parsed
        }
    }
    $records.Add([pscustomobject]@{
        Fields = $fields
        Line = $index + 1
        Text = $payload
        Timestamp = $timestamp
    })
}

$fatalPatterns = @(
    "module 'zsf.",
    'stack traceback',
    'attempt to call a nil value',
    'unhandled'
)
foreach ($line in $lines) {
    foreach ($pattern in $fatalPatterns) {
        if ($line.IndexOf(
            $pattern,
            [System.StringComparison]::OrdinalIgnoreCase
        ) -ge 0) {
            Add-Failure "fatal runtime evidence '$pattern'"
            break
        }
    }
}

$forbiddenOperations = @(
    'SpawnActor', 'GenerateWeapn', 'ChangeWeapon', 'PullTrigger',
    'ReleaseTrigger', 'SetShootingHold', 'ReloadWeapon', 'StartAim',
    'AttackForEnemy', 'SetHateEnemiesToOtomo', 'AIMoveToTargetActor',
    'PalAIMoveToTargetActor', 'StopMovement', 'SetViewTargetWithBlend',
    'SetActorHiddenInGame', 'SetMovementMode', 'SetActorEnableCollision',
    'SetCollisionEnabled', 'SetCollisionProfile', 'SetCollisionResponse'
)
foreach ($record in $records) {
    $event = Get-Field $record 'event'
    if ($event -eq 'gameplay_mutation') {
        Add-Failure "gameplay mutation event at line $($record.Line)"
    }
    $mutationCount = Get-Field $record 'gameplay_mutation_count'
    if ($null -ne $mutationCount -and $mutationCount -ne '0') {
        Add-Failure "nonzero gameplay mutation count at line $($record.Line)"
    }
    foreach ($fieldName in @('operation', 'method', 'api')) {
        $operation = Get-Field $record $fieldName
        if ($null -eq $operation) {
            continue
        }
        foreach ($forbidden in $forbiddenOperations) {
            if ($operation -match [regex]::Escape($forbidden)) {
                Add-Failure "forbidden runtime operation $operation at line $($record.Line)"
                break
            }
        }
    }
}

$delayedPass = @($records | Where-Object {
    (Get-Field $_ 'event') -eq 'capability' -and
    (Get-Field $_ 'capability') -eq 'delayed_actions' -and
    (Get-Field $_ 'status') -eq 'PASS'
}).Count
$mandatoryReady = @($records | Where-Object {
    (Get-Field $_ 'event') -eq 'capability_report' -and
    (Get-Field $_ 'mandatory_ready') -eq 'true'
}).Count
$baselineCommits = @($records | Where-Object {
    (Get-Field $_ 'event') -eq 'zoe_initial_deployment_baseline_committed'
}).Count
$controllerRoutes = @($records | Where-Object {
    (Get-Field $_ 'event') -eq 'zoe_controller_discovery' -and
    (Get-Field $_ 'route') -eq 'ufunction'
}).Count
$partyHandles = @($records | Where-Object {
    (Get-Field $_ 'event') -eq 'zoe_party_handle_observed'
}).Count
$actorGenerations = @($records | Where-Object {
    (Get-Field $_ 'event') -eq 'zoe_actor_generation_changed'
}).Count
$combatObserverStarted = @($records | Where-Object {
    (Get-Field $_ 'event') -eq 'combat_observer_started'
}).Count
$observationEnabled = @($records | Where-Object {
    (Get-Field $_ 'combat_observation_enabled') -eq 'true'
}).Count
$combatDisabled = @($records | Where-Object {
    (Get-Field $_ 'combat_control_enabled') -eq 'false'
}).Count
$weaponDisabled = @($records | Where-Object {
    (Get-Field $_ 'weapon_control_enabled') -eq 'false'
}).Count

if ($delayedPass -eq 0) { Add-Unknown 'delayed-action capability PASS evidence is missing' }
if ($mandatoryReady -eq 0) { Add-Unknown 'mandatory capability report is missing' }
if ($baselineCommits -eq 0) { Add-Unknown 'initial Zoe lifecycle baseline commit is missing' }
if ($controllerRoutes -eq 0) { Add-Unknown 'P0 controller discovery evidence is missing' }
if ($partyHandles -eq 0) { Add-Unknown 'P0 Zoe party-handle evidence is missing' }
if ($actorGenerations -eq 0) { Add-Unknown 'P0 actor-generation evidence is missing' }
if ($combatObserverStarted -eq 0) { Add-Unknown 'combat observer start evidence is missing' }
if ($observationEnabled -eq 0) { Add-Unknown 'combat observation enabled evidence is missing' }
if ($combatDisabled -eq 0) { Add-Unknown 'combat control disabled evidence is missing' }
if ($weaponDisabled -eq 0) { Add-Unknown 'weapon control disabled evidence is missing' }

$observerFailures = @($records | Where-Object {
    (Get-Field $_ 'event') -in @(
        'combat_observation_failed',
        'combat_observer_tick_failed',
        'zoe_observation_call_failed'
    )
}).Count
if ($observerFailures -gt 0) {
    Add-Failure "observer failure events=$observerFailures"
}

$routeLastSignature = @{}
$candidateLastSignature = @{}
$latestCandidateByPresence = @{}
$verdictLastSignature = @{}
$latestVerdictByPresence = @{}
$activePresenceByAddress = @{}
$endedPresence = @{}
$candidatePresenceKeys = [System.Collections.Generic.HashSet[string]]::new()
$usedTargetEpochs = [System.Collections.Generic.HashSet[string]]::new()
$clearedByAddress = @{}
$currentSelection = $null
$lastLifecycle = 'UNKNOWN'
$deployedObserved = $false
$pendingRecallDormant = $false

$routeDuplicateViolations = 0
$candidateDuplicateViolations = 0
$verdictDuplicateViolations = 0
$candidateUnknownAddressEvents = 0
$selectedEpisodes = 0
$rapidSameAddressReselections = 0
$deadClearEpisodes = 0
$recallClearEpisodes = 0
$nativeEvidenceLossEpisodes = 0
$unclassifiedEpisodes = 0
$selectedBeforeDeploy = 0
$selectedWhileRecalled = 0
$selectedWithoutAllow = 0
$dormantAfterRecall = 0
$allowCount = 0
$denyDeadCount = 0
$clearedCount = 0

foreach ($record in $records) {
    $event = Get-Field $record 'event'
    if ($event -eq 'zoe_observer_state') {
        $to = Get-Field $record 'to'
        if ($to -eq 'PARTY_ZOE_DEPLOYED') {
            $lastLifecycle = 'DEPLOYED'
            $deployedObserved = $true
        } elseif ($to -eq 'PARTY_ZOE_RECALLED') {
            $lastLifecycle = 'RECALLED'
            foreach ($address in @($activePresenceByAddress.Keys)) {
                $presenceEpoch = [string]$activePresenceByAddress[$address]
                $endedPresence[(Get-PresenceKey $address $presenceEpoch)] =
                    $record.Line
            }
            $activePresenceByAddress.Clear()
            $routeLastSignature.Clear()
            $clearedByAddress.Clear()
        } elseif ($to) {
            $lastLifecycle = $to
            foreach ($address in @($activePresenceByAddress.Keys)) {
                $presenceEpoch = [string]$activePresenceByAddress[$address]
                $endedPresence[(Get-PresenceKey $address $presenceEpoch)] =
                    $record.Line
            }
            $activePresenceByAddress.Clear()
            $routeLastSignature.Clear()
            $clearedByAddress.Clear()
        }
        continue
    }

    if ($event -eq 'target_route_observed') {
        $source = Get-Field $record 'source'
        $route = Get-Field $record 'route'
        $channel = "$source|$route"
        $signature = @(
            (Get-Field $record 'status'),
            (Get-Field $record 'target_address'),
            (Get-Field $record 'target_class'),
            (Get-Field $record 'error_code')
        ) -join ':'
        if ($routeLastSignature[$channel] -eq $signature) {
            $routeDuplicateViolations++
            Add-Failure "unchanged route diagnostic repeated channel=$channel line=$($record.Line)"
        }
        $routeLastSignature[$channel] = $signature
        continue
    }

    if ($event -eq 'target_candidate_observed') {
        $address = Get-Field $record 'target_address'
        if (-not (Test-UsableAddress $address)) {
            $candidateUnknownAddressEvents++
            Add-Failure "candidate event has no stable address at line $($record.Line)"
            continue
        }
        $presenceEpoch = Get-Field $record 'candidate_presence_epoch'
        if ([string]::IsNullOrWhiteSpace($presenceEpoch)) {
            Add-Failure "candidate event is missing presence epoch at line $($record.Line)"
            continue
        }
        $key = Get-PresenceKey $address $presenceEpoch
        if ($endedPresence.ContainsKey($key)) {
            Add-Failure "ended candidate presence epoch was reused key=$key line=$($record.Line)"
        }
        [void]$candidatePresenceKeys.Add($key)
        $signature = @(
            (Get-Field $record 'canonical_source'),
            (Get-Field $record 'canonical_route'),
            (Get-Field $record 'target_class'),
            (Get-Field $record 'all_sources')
        ) -join ':'
        if ($candidateLastSignature[$key] -eq $signature) {
            $candidateDuplicateViolations++
            Add-Failure "unchanged candidate diagnostic repeated key=$key line=$($record.Line)"
        }
        $candidateLastSignature[$key] = $signature
        $latestCandidateByPresence[$key] = $record
        $activePresenceByAddress[$address] = $presenceEpoch
        continue
    }

    if ($event -eq 'target_candidate_lost') {
        $address = Get-Field $record 'target_address'
        $presenceEpoch = Get-Field $record 'candidate_presence_epoch'
        $key = Get-PresenceKey $address $presenceEpoch
        $endedPresence[$key] = $record.Line
        if ($activePresenceByAddress[$address] -eq $presenceEpoch) {
            $activePresenceByAddress.Remove($address)
        }
        continue
    }

    if ($event -eq 'target_verdict') {
        $address = Get-Field $record 'target_address'
        if (-not (Test-UsableAddress $address)) {
            Add-Failure "verdict event has no stable address at line $($record.Line)"
            continue
        }
        $presenceEpoch = Get-Field $record 'candidate_presence_epoch'
        if ([string]::IsNullOrWhiteSpace($presenceEpoch)) {
            Add-Failure "verdict event is missing presence epoch at line $($record.Line)"
            continue
        }
        $key = Get-PresenceKey $address $presenceEpoch
        if (-not $latestCandidateByPresence.ContainsKey($key) -or
            $activePresenceByAddress[$address] -ne $presenceEpoch) {
            Add-Failure "verdict does not match a current candidate presence key=$key line=$($record.Line)"
        } else {
            $candidateRecord = $latestCandidateByPresence[$key]
            if ((Get-Field $candidateRecord 'canonical_source') -ne
                    (Get-Field $record 'canonical_source') -or
                (Get-Field $candidateRecord 'canonical_route') -ne
                    (Get-Field $record 'canonical_route')) {
                Add-Failure "verdict canonical route differs from candidate key=$key line=$($record.Line)"
            }
        }
        $signature = @(
            (Get-Field $record 'verdict'),
            (Get-Field $record 'reason'),
            (Get-Field $record 'active'),
            (Get-Field $record 'dead'),
            (Get-Field $record 'friend'),
            (Get-Field $record 'enemy'),
            (Get-Field $record 'canonical_source'),
            (Get-Field $record 'canonical_route')
        ) -join ':'
        if ($verdictLastSignature[$key] -eq $signature) {
            $verdictDuplicateViolations++
            Add-Failure "unchanged verdict diagnostic repeated key=$key line=$($record.Line)"
        }
        $verdictLastSignature[$key] = $signature
        $latestVerdictByPresence[$key] = $record
        if ((Get-Field $record 'verdict') -eq 'ALLOW') {
            $allowCount++
        }
        if ((Get-Field $record 'verdict') -eq 'DENY' -and
            (Get-Field $record 'reason') -eq 'DEAD') {
            $denyDeadCount++
        }
        continue
    }

    if ($event -eq 'target_selected') {
        $address = Get-Field $record 'target_address'
        $presenceEpoch = Get-Field $record 'candidate_presence_epoch'
        $targetEpoch = Get-Field $record 'target_epoch'
        if (-not $deployedObserved) { $selectedBeforeDeploy++ }
        if ($lastLifecycle -ne 'DEPLOYED') { $selectedWhileRecalled++ }
        if ($null -ne $currentSelection) {
            Add-Failure "target selected twice without clear at line $($record.Line)"
        }
        if (-not (Test-UsableAddress $address) -or
            [string]::IsNullOrWhiteSpace($presenceEpoch)) {
            Add-Failure "selection lacks stable address/presence at line $($record.Line)"
        }
        $key = Get-PresenceKey $address $presenceEpoch
        $latestVerdict = $latestVerdictByPresence[$key]
        if ($null -eq $latestVerdict -or
            (Get-Field $latestVerdict 'verdict') -ne 'ALLOW' -or
            $latestVerdict.Line -ge $record.Line) {
            $selectedWithoutAllow++
        }
        if ($latestCandidateByPresence.ContainsKey($key)) {
            $candidateRecord = $latestCandidateByPresence[$key]
            foreach ($fieldName in @('canonical_source', 'canonical_route')) {
                $selectedMetadata = Get-Field $record $fieldName
                if ($null -ne $selectedMetadata -and
                    $selectedMetadata -ne (Get-Field $candidateRecord $fieldName)) {
                    Add-Failure "selection $fieldName differs from current candidate key=$key line=$($record.Line)"
                }
            }
        }
        if ([string]::IsNullOrWhiteSpace($targetEpoch) -or
            -not $usedTargetEpochs.Add($targetEpoch)) {
            Add-Failure "selection target epoch is missing or reused at line $($record.Line)"
        }
        if ($activePresenceByAddress[$address] -ne $presenceEpoch) {
            Add-Failure "selection does not match current presence key=$key line=$($record.Line)"
        }
        if ($clearedByAddress.ContainsKey($address)) {
            $priorClear = $clearedByAddress[$address]
            if ($priorClear.Reason -in @(
                'NATIVE_TARGET_DISAPPEARED',
                'SAFETY_EVALUATION_FAILED',
                'INVALID_OR_UNSTABLE_ADDRESS',
                'ACTOR_CHANGED_DURING_EVALUATION',
                'IDENTITY_EVIDENCE_UNAVAILABLE',
                'ACTIVE_EVIDENCE_UNAVAILABLE',
                'ACTIVE_EVIDENCE_NONBOOLEAN',
                'DEATH_EVIDENCE_UNAVAILABLE',
                'DEATH_EVIDENCE_NONBOOLEAN',
                'FRIEND_EVIDENCE_UNAVAILABLE',
                'FRIEND_EVIDENCE_NONBOOLEAN',
                'ENEMY_EVIDENCE_UNAVAILABLE',
                'ENEMY_EVIDENCE_NONBOOLEAN',
                'RELATION_CONFLICT'
            ) -and $null -ne $record.Timestamp -and
                $null -ne $priorClear.Timestamp) {
                $elapsed = ($record.Timestamp - $priorClear.Timestamp).TotalSeconds
                if ($elapsed -ge 0 -and $elapsed -le $RapidReselectionSeconds) {
                    $rapidSameAddressReselections++
                }
            }
        }
        $currentSelection = [pscustomobject]@{
            Address = $address
            PresenceEpoch = $presenceEpoch
            TargetEpoch = $targetEpoch
            Line = $record.Line
            Timestamp = $record.Timestamp
        }
        $selectedEpisodes++
        continue
    }

    if ($event -eq 'target_cleared') {
        $clearedCount++
        $reason = Get-Field $record 'reason'
        if ($null -eq $currentSelection) {
            $unclassifiedEpisodes++
            Add-Failure "target clear has no current selection at line $($record.Line)"
            continue
        }
        $address = Get-Field $record 'prior_target_address'
        $presenceEpoch = Get-Field $record 'candidate_presence_epoch'
        $targetEpoch = Get-Field $record 'target_epoch'
        if ($address -ne $currentSelection.Address -or
            $presenceEpoch -ne $currentSelection.PresenceEpoch -or
            $targetEpoch -ne $currentSelection.TargetEpoch) {
            Add-Failure "target clear does not identify current episode at line $($record.Line)"
        }
        $key = Get-PresenceKey `
            $currentSelection.Address `
            $currentSelection.PresenceEpoch
        if ($reason -eq 'DEAD') {
            $latest = $latestVerdictByPresence[$key]
            if ($null -eq $latest -or
                (Get-Field $latest 'verdict') -ne 'DENY' -or
                (Get-Field $latest 'reason') -ne 'DEAD' -or
                $latest.Line -ge $record.Line) {
                Add-Failure "DEAD clear lacks preceding DENY DEAD verdict at line $($record.Line)"
            }
            $deadClearEpisodes++
        } elseif ($reason -eq 'zoe_not_deployed') {
            $recallClearEpisodes++
            $pendingRecallDormant = $true
        } elseif ($reason -eq 'NATIVE_TARGET_DISAPPEARED') {
            $nativeEvidenceLossEpisodes++
        } elseif ($reason -in @(
            'INACTIVE', 'FRIEND', 'NEUTRAL', 'RELATION_CONFLICT',
            'IDENTITY_EVIDENCE_UNAVAILABLE',
            'INVALID_OR_UNSTABLE_ADDRESS',
            'ACTIVE_EVIDENCE_UNAVAILABLE',
            'ACTIVE_EVIDENCE_NONBOOLEAN',
            'DEATH_EVIDENCE_UNAVAILABLE',
            'DEATH_EVIDENCE_NONBOOLEAN',
            'FRIEND_EVIDENCE_UNAVAILABLE',
            'FRIEND_EVIDENCE_NONBOOLEAN',
            'ENEMY_EVIDENCE_UNAVAILABLE',
            'ENEMY_EVIDENCE_NONBOOLEAN',
            'ACTOR_CHANGED_DURING_EVALUATION',
            'SAFETY_EVALUATION_FAILED',
            'structural_observation_failure',
            'world_unavailable', 'runtime_teardown', 'reset'
        )) {
            # Known evidence-backed non-DEAD terminal reason.
        } else {
            $unclassifiedEpisodes++
        }
        $clearedByAddress[$currentSelection.Address] = [pscustomobject]@{
            Reason = $reason
            Timestamp = $record.Timestamp
            PresenceEpoch = $currentSelection.PresenceEpoch
            TargetEpoch = $currentSelection.TargetEpoch
        }
        $currentSelection = $null
        continue
    }

    if ($event -eq 'combat_state_transition') {
        if ($pendingRecallDormant -and
            (Get-Field $record 'to') -eq 'DORMANT' -and
            (Get-Field $record 'selected_target_address') -eq 'none') {
            $dormantAfterRecall++
            $pendingRecallDormant = $false
        }
    }
}

if ($selectedBeforeDeploy -gt 0) {
    Add-Failure "targets selected before Zoe DEPLOYED=$selectedBeforeDeploy"
}
if ($selectedWhileRecalled -gt 0) {
    Add-Failure "targets selected outside DEPLOYED state=$selectedWhileRecalled"
}
if ($selectedWithoutAllow -gt 0) {
    Add-Failure "targets selected without matching episode ALLOW=$selectedWithoutAllow"
}
if ($rapidSameAddressReselections -gt 0) {
    Add-Failure "rapid same-address reselections=$rapidSameAddressReselections threshold_seconds=$RapidReselectionSeconds"
}
if ($unclassifiedEpisodes -gt 0) {
    Add-Failure "unclassified selected episodes=$unclassifiedEpisodes"
}
if ($pendingRecallDormant) {
    Add-Failure 'zoe_not_deployed clear was not followed by DORMANT selected_target=none'
}
if ($null -ne $currentSelection -and $SequenceStatus -eq 'PERFORMED') {
    Add-Failure "selected target remained active at end target_epoch=$($currentSelection.TargetEpoch)"
}

$actionScheduledInfo = @($records | Where-Object {
    (Get-Field $_ 'event') -eq 'action_scheduled' -and
    (Get-Field $_ 'level') -eq 'INFO'
}).Count
if ($actionScheduledInfo -gt 0) {
    Add-Failure "action_scheduled INFO events=$actionScheduledInfo"
}

if ($SequenceStatus -ne 'PERFORMED') {
    Add-Unknown 'manual P1A combat sequence was not performed'
}
if ($ManualGameplayObservation -eq 'FAIL') {
    Add-Failure 'manual gameplay safety observation failed'
} elseif ($ManualGameplayObservation -ne 'PASS') {
    Add-Unknown 'manual gameplay safety observation is not PASS'
}
if ($allowCount -eq 0) { Add-Unknown 'no ALLOW target verdict was observed' }
if ($selectedEpisodes -eq 0) { Add-Unknown 'no target selection was observed' }
if ($denyDeadCount -eq 0) { Add-Unknown 'no DENY DEAD target verdict was observed' }
if ($deadClearEpisodes -eq 0) { Add-Unknown 'no target clear reason=DEAD was observed' }
if ($recallClearEpisodes -eq 0) { Add-Unknown 'no selected live target cleared by zoe_not_deployed was observed' }
if ($dormantAfterRecall -eq 0) { Add-Unknown 'no DORMANT selected_target=none evidence after recall was observed' }

$timestamps = @($records | Where-Object {
    $null -ne $_.Timestamp
} | ForEach-Object { $_.Timestamp })
$eventsPerMinute = 'UNKNOWN'
$durationMinutes = 0.0
if ($timestamps.Count -ge 2) {
    $durationMinutes = (($timestamps[-1] - $timestamps[0]).TotalMinutes)
    if ($durationMinutes -gt 0) {
        $eventsPerMinute = [math]::Round(
            $records.Count / $durationMinutes,
            2
        )
    }
}

Write-Output "P1A_LOG_COUNTS physical_lines=$($lines.Count) zsf_records=$($records.Count) delayed_pass=$delayedPass mandatory_ready=$mandatoryReady baseline_commits=$baselineCommits"
Write-Output "P1A_LOG_COUNTS allow=$allowCount deny_dead=$denyDeadCount selected=$selectedEpisodes cleared=$clearedCount dead_clear=$deadClearEpisodes recall_clear=$recallClearEpisodes native_evidence_loss=$nativeEvidenceLossEpisodes observer_failures=$observerFailures"
Write-Output "P1A_DIAGNOSTIC_COUNTS route_duplicate_violations=$routeDuplicateViolations candidate_duplicate_violations=$candidateDuplicateViolations verdict_duplicate_violations=$verdictDuplicateViolations candidate_unknown_address_events=$candidateUnknownAddressEvents candidate_presence_epochs=$($candidatePresenceKeys.Count)"
Write-Output "P1A_EPISODE_COUNTS selected_episodes=$selectedEpisodes rapid_same_address_reselections=$rapidSameAddressReselections dead_clear_episodes=$deadClearEpisodes recall_clear_episodes=$recallClearEpisodes native_evidence_loss_episodes=$nativeEvidenceLossEpisodes unclassified_episodes=$unclassifiedEpisodes"
Write-Output "P1A_LOG_VOLUME duration_minutes=$([math]::Round($durationMinutes, 3)) events_per_minute=$eventsPerMinute action_scheduled_info=$actionScheduledInfo physical_line_concatenations=$physicalLineConcatenations"
Write-Output "P1A_LOG_INPUT sequence=$SequenceStatus manual_gameplay=$ManualGameplayObservation path=$resolvedLog"

if ($failures.Count -gt 0) {
    Write-Output "P1A_TARGET_LOG FAIL failures=$($failures.Count) unknowns=$($unknowns.Count)"
    exit 1
}
if ($unknowns.Count -gt 0) {
    Write-Output "P1A_TARGET_LOG UNKNOWN unknowns=$($unknowns.Count)"
    exit 2
}
Write-Output 'P1A_TARGET_LOG PASS'
exit 0
