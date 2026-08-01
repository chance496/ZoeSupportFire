[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$LogPath,
    [ValidateSet('NOT_PERFORMED', 'PERFORMED')]
    [string]$SequenceStatus = 'NOT_PERFORMED',
    [ValidateSet('UNKNOWN', 'PASS', 'FAIL')]
    [string]$ManualGameplayObservation = 'UNKNOWN'
)

$ErrorActionPreference = 'Stop'
$failures = [System.Collections.Generic.List[string]]::new()
$unknowns = [System.Collections.Generic.List[string]]::new()

function Add-Failure {
    param([string]$Message)
    $failures.Add($Message)
    Write-Output "P1B_LOG_CHECK FAIL $Message"
}

function Add-Unknown {
    param([string]$Message)
    $unknowns.Add($Message)
    Write-Output "P1B_LOG_CHECK UNKNOWN $Message"
}

function Get-Field {
    param(
        [object]$Record,
        [string]$Name
    )
    if ($null -eq $Record -or $null -eq $Record.Fields) {
        return $null
    }
    return $Record.Fields[$Name]
}

function Get-Events {
    param([string]$Name)
    return @($records | Where-Object { (Get-Field $_ 'event') -eq $Name })
}

function Get-ZoeDeploymentAtLine {
    param([int]$Line)
    $state = 'UNKNOWN'
    foreach ($record in @($records | Where-Object { $_.Line -le $Line } | Sort-Object Line)) {
        if ((Get-Field $record 'event') -ne 'zoe_observer_state') {
            continue
        }
        $to = Get-Field $record 'to'
        if ($to -eq 'PARTY_ZOE_DEPLOYED') {
            $state = 'DEPLOYED'
        } elseif ($to -eq 'PARTY_ZOE_RECALLED') {
            $state = 'RECALLED'
        } elseif ($to -eq 'WAITING_FOR_WORLD') {
            $state = 'WORLD_UNAVAILABLE'
        }
    }
    return $state
}

if (-not (Test-Path -LiteralPath $LogPath -PathType Leaf)) {
    Write-Output "P1B_WEAPON_LOG FAIL missing_log=$LogPath"
    exit 1
}

$resolvedLog = (Resolve-Path -LiteralPath $LogPath).Path
$physicalLines = [System.IO.File]::ReadAllLines($resolvedLog)
$records = [System.Collections.Generic.List[object]]::new()
$physicalConcatenations = 0

for ($lineIndex = 0; $lineIndex -lt $physicalLines.Count; $lineIndex++) {
    $line = $physicalLines[$lineIndex]
    $prefixes = [regex]::Matches($line, 'ZSF\|').Count
    if ($prefixes -gt 1) {
        $physicalConcatenations++
        Add-Failure "one physical line contains $prefixes ZSF records at line $($lineIndex + 1)"
        continue
    }
    if ($prefixes -eq 0) {
        continue
    }

    $start = $line.IndexOf('ZSF|', [System.StringComparison]::Ordinal)
    $text = $line.Substring($start)
    $fields = @{}
    foreach ($segment in @($text -split '\|')) {
        $parts = $segment -split '=', 2
        if ($parts.Count -eq 2) {
            $fields[$parts[0]] = $parts[1]
        }
    }
    $records.Add([pscustomobject]@{
        Fields = $fields
        Line = $lineIndex + 1
        Text = $text
    })
}

Write-Output "P1B_LOG_CHECK INFO log='$resolvedLog' physical_lines=$($physicalLines.Count) zsf_records=$($records.Count)"

$fullText = [System.IO.File]::ReadAllText($resolvedLog)
foreach ($fatalPattern in @(
    'module ''zsf\.bootstrap'' not found',
    'stack traceback',
    'attempt to call a nil value',
    '\bunhandled\b'
)) {
    if ($fullText -match $fatalPattern) {
        Add-Failure "fatal Lua evidence matched: $fatalPattern"
    }
}

foreach ($event in @(
    'zoe_observation_call_failed',
    'combat_observation_failed',
    'combat_observer_tick_failed',
    'weapon_preparation_tick_failed',
    'async_callback_failed',
    'weapon_preparation_failed'
)) {
    $count = (Get-Events $event).Count
    if ($count -gt 0) {
        Add-Failure "runtime failure event=$event count=$count"
    }
}

$mandatory = @(Get-Events 'capability_report' | Where-Object {
    (Get-Field $_ 'mandatory_ready') -eq 'true'
})
$delayed = @(Get-Events 'capability' | Where-Object {
    (Get-Field $_ 'capability') -eq 'delayed_actions' -and
    (Get-Field $_ 'status') -eq 'PASS'
})
$started = @(Get-Events 'runtime_started' | Where-Object {
    (Get-Field $_ 'runtime_mode') -eq 'P1B_WEAPON_PREPARATION_ONLY' -and
    (Get-Field $_ 'gameplay_enabled') -eq 'true' -and
    (Get-Field $_ 'gameplay_scope') -eq 'WEAPON_PREPARATION_ONLY' -and
    (Get-Field $_ 'combat_observation_enabled') -eq 'true' -and
    (Get-Field $_ 'combat_control_enabled') -eq 'false' -and
    (Get-Field $_ 'weapon_preparation_enabled') -eq 'true' -and
    (Get-Field $_ 'weapon_generation_enabled') -eq 'true' -and
    (Get-Field $_ 'weapon_equip_enabled') -eq 'true' -and
    (Get-Field $_ 'weapon_fire_enabled') -eq 'false' -and
    (Get-Field $_ 'aim_control_enabled') -eq 'false' -and
    (Get-Field $_ 'aiming_enabled') -eq 'false' -and
    (Get-Field $_ 'firing_enabled') -eq 'false' -and
    (Get-Field $_ 'reload_control_enabled') -eq 'false' -and
    (Get-Field $_ 'movement_control_enabled') -eq 'false' -and
    (Get-Field $_ 'automatic_revive_enabled') -eq 'false' -and
    (Get-Field $_ 'helicopter_enabled') -eq 'false' -and
    (Get-Field $_ 'mounting_enabled') -eq 'false'
})
$combatStarts = (Get-Events 'combat_observer_started').Count
$handles = (Get-Events 'zoe_party_handle_observed').Count
$actorChanges = (Get-Events 'zoe_actor_generation_changed').Count
$deployed = @(Get-Events 'zoe_observer_state' | Where-Object {
    (Get-Field $_ 'to') -eq 'PARTY_ZOE_DEPLOYED'
})
$recalled = @(Get-Events 'zoe_observer_state' | Where-Object {
    (Get-Field $_ 'to') -eq 'PARTY_ZOE_RECALLED'
})

foreach ($required in @(
    [pscustomobject]@{ Count = $mandatory.Count; Label = 'mandatory_ready=true' },
    [pscustomobject]@{ Count = $delayed.Count; Label = 'delayed_actions PASS' },
    [pscustomobject]@{ Count = $started.Count; Label = 'P1B runtime_started contract' },
    [pscustomobject]@{ Count = $combatStarts; Label = 'combat observer startup' },
    [pscustomobject]@{ Count = $handles; Label = 'Zoe party handle' },
    [pscustomobject]@{ Count = $actorChanges; Label = 'Zoe actor generation' }
)) {
    if ($required.Count -eq 0) {
        if ($SequenceStatus -eq 'PERFORMED') {
            Add-Failure "missing $($required.Label)"
        } else {
            Add-Unknown "missing $($required.Label)"
        }
    }
}

if ($deployed.Count -eq 0 -or $recalled.Count -eq 0) {
    if ($SequenceStatus -eq 'PERFORMED') {
        Add-Failure 'required deploy/recall lifecycle sequence is incomplete'
    } else {
        Add-Unknown 'deploy/recall sequence was not declared performed'
    }
}

$approvedPaths = @(
    'ADOPTED_EXISTING',
    'EQUIPPED_EXISTING',
    'GENERATED_AND_EQUIPPED'
)
$readyEvents = Get-Events 'weapon_ready'
$validReady = [System.Collections.Generic.List[object]]::new()
foreach ($ready in $readyEvents) {
    $path = Get-Field $ready 'readiness_path'
    $weaponAddress = Get-Field $ready 'weapon_address'
    $generatorAddress = Get-Field $ready 'generator_reference_address'
    $shooterAddress = Get-Field $ready 'shooter_reference_address'
    $identity = Get-Field $ready 'identity'
    $actionId = Get-Field $ready 'weapon_action_id'
    $actorGeneration = Get-Field $ready 'actor_generation'
    $runtimeGeneration = Get-Field $ready 'runtime_generation'
    if ($path -notin $approvedPaths) {
        Add-Failure "unapproved readiness_path '$path' at line $($ready.Line)"
        continue
    }
    if ($identity -ne 'EPalWeaponType::AssaultRifle(3)') {
        Add-Failure "non-exact weapon identity '$identity' at line $($ready.Line)"
        continue
    }
    if (-not $weaponAddress -or
        $weaponAddress -ne $generatorAddress -or
        $weaponAddress -ne $shooterAddress) {
        Add-Failure "ready references do not match at line $($ready.Line)"
        continue
    }
    if ((Get-Field $ready 'unexpected_gameplay_mutation_count') -ne '0') {
        Add-Failure "unexpected mutation count is nonzero at line $($ready.Line)"
        continue
    }
    if (-not $actionId -or -not $actorGeneration -or -not $runtimeGeneration) {
        Add-Failure "ready event lacks generation/action identity at line $($ready.Line)"
        continue
    }
    if ((Get-ZoeDeploymentAtLine $ready.Line) -ne 'DEPLOYED') {
        Add-Failure "ready event occurred while Zoe was not deployed at line $($ready.Line)"
        continue
    }

    $evidence = @(Get-Events 'weapon_readiness_evidence' | Where-Object {
        $_.Line -lt $ready.Line -and
        (Get-Field $_ 'weapon_action_id') -eq $actionId
    } | Sort-Object Line)
    if ($evidence.Count -lt 2) {
        Add-Failure "ready event lacks two complete evidence samples at line $($ready.Line)"
        continue
    }
    $lastTwo = @($evidence | Select-Object -Last 2)
    if ((Get-Field $lastTwo[0] 'consecutive_complete_samples') -ne '1' -or
        (Get-Field $lastTwo[1] 'consecutive_complete_samples') -ne '2' -or
        $lastTwo[1].Line -ge $ready.Line) {
        Add-Failure "readiness samples are not consecutive 1,2 before line $($ready.Line)"
        continue
    }
    $sampleInvalid = $false
    foreach ($sample in $lastTwo) {
        if ((Get-Field $sample 'runtime_generation') -ne $runtimeGeneration -or
            (Get-Field $sample 'actor_generation') -ne $actorGeneration -or
            (Get-Field $sample 'weapon_action_id') -ne $actionId -or
            (Get-Field $sample 'weapon_address') -ne $weaponAddress -or
            (Get-Field $sample 'generator_reference_address') -ne $weaponAddress -or
            (Get-Field $sample 'shooter_reference_address') -ne $weaponAddress -or
            (Get-Field $sample 'identity') -ne 'EPalWeaponType::AssaultRifle(3)' -or
            (Get-Field $sample 'readiness_path') -ne $path -or
            (Get-Field $sample 'required_complete_samples') -ne '2' -or
            (Get-ZoeDeploymentAtLine $sample.Line) -ne 'DEPLOYED') {
            $sampleInvalid = $true
            Add-Failure "readiness sample identity mismatch at line $($sample.Line)"
        }
    }
    if ($sampleInvalid) {
        continue
    }
    $validReady.Add($ready)
}

if ($validReady.Count -eq 0) {
    if ($SequenceStatus -eq 'PERFORMED') {
        Add-Failure 'no fully verified assault-rifle readiness result'
    } else {
        Add-Unknown 'P1B readiness sequence was not declared performed'
    }
}
if ($SequenceStatus -eq 'PERFORMED' -and $validReady.Count -lt 2) {
    Add-Failure "resummon readiness evidence is incomplete; verified_ready=$($validReady.Count)"
}

$mutationEvents = @(
    Get-Events 'weapon_generation_request'
    Get-Events 'weapon_change_request'
    Get-Events 'weapon_equip_request'
) | Sort-Object Line
$generationEvents = Get-Events 'weapon_generation_request'
$changeEvents = Get-Events 'weapon_change_request'
$equipEvents = Get-Events 'weapon_equip_request'

foreach ($group in @($mutationEvents | Group-Object { Get-Field $_ 'weapon_action_id' })) {
    $generationCount = @($group.Group | Where-Object {
        (Get-Field $_ 'event') -eq 'weapon_generation_request'
    }).Count
    $changeCount = @($group.Group | Where-Object {
        (Get-Field $_ 'event') -eq 'weapon_change_request'
    }).Count
    $equipCount = @($group.Group | Where-Object {
        (Get-Field $_ 'event') -eq 'weapon_equip_request'
    }).Count
    if ($generationCount -gt 1 -or $changeCount -gt 1 -or $equipCount -gt 1) {
        Add-Failure "repeated approved mutation for weapon_action_id=$($group.Name) generation=$generationCount change=$changeCount equip=$equipCount"
    }
}

foreach ($mutation in $mutationEvents) {
    if ((Get-Field $mutation 'dispatch_ok') -ne 'true' -or
        (Get-Field $mutation 'request_dispatched') -eq 'false' -or
        (Get-Field $mutation 'target_weapon_type') -ne '3' -or
        (Get-Field $mutation 'verification_status') -ne 'REQUEST_DISPATCH_ONLY' -or
        (Get-Field $mutation 'unexpected_gameplay_mutation_count') -ne '0') {
        Add-Failure "malformed approved mutation ledger at line $($mutation.Line)"
    }
}

$deploymentState = 'UNKNOWN'
$deployedSeen = $false
$targetSelected = $false
foreach ($record in @($records | Sort-Object Line)) {
    $event = Get-Field $record 'event'
    if ($event -eq 'zoe_observer_state') {
        $to = Get-Field $record 'to'
        if ($to -eq 'PARTY_ZOE_DEPLOYED') {
            $deploymentState = 'DEPLOYED'
            $deployedSeen = $true
        } elseif ($to -eq 'PARTY_ZOE_RECALLED') {
            $deploymentState = 'RECALLED'
        }
    }
    if ($event -eq 'target_selected') {
        $targetSelected = $true
    } elseif ($event -eq 'target_cleared') {
        $targetSelected = $false
    }
    if ($event -in @(
        'weapon_generation_request',
        'weapon_change_request',
        'weapon_equip_request'
    ) -and $deploymentState -ne 'DEPLOYED') {
        Add-Failure "weapon mutation while Zoe state=$deploymentState at line $($record.Line)"
    }
    if ($event -in @(
        'weapon_generation_request',
        'weapon_change_request',
        'weapon_equip_request'
    ) -and $targetSelected) {
        Add-Failure "weapon mutation while a P1A target was selected at line $($record.Line)"
    }
}

$recallAfterDeploy = @($recalled | Where-Object {
    $recallLine = $_.Line
    @($deployed | Where-Object { $_.Line -lt $recallLine }).Count -gt 0
})
foreach ($recallEvent in $recallAfterDeploy) {
    $nextDeploy = @($deployed | Where-Object {
        $_.Line -gt $recallEvent.Line
    } | Sort-Object Line | Select-Object -First 1)
    $boundary = $physicalLines.Count + 1
    if ($nextDeploy.Count -gt 0) {
        $boundary = $nextDeploy[0].Line
    }
    $dormant = @(Get-Events 'weapon_state_transition' | Where-Object {
        $_.Line -gt $recallEvent.Line -and
        $_.Line -lt $boundary -and
        (Get-Field $_ 'to') -eq 'DORMANT'
    })
    if ($dormant.Count -eq 0) {
        Add-Failure "no P1B DORMANT transition after recall at line $($recallEvent.Line)"
    }
}

$cancelEvents = Get-Events 'weapon_action_cancelled'
foreach ($cancel in $cancelEvents) {
    if ((Get-Field $cancel 'state') -ne 'DORMANT' -or
        (Get-Field $cancel 'pending_weapon_actions') -ne '0' -or
        (Get-Field $cancel 'unexpected_gameplay_mutation_count') -ne '0') {
        Add-Failure "incomplete cancellation evidence at line $($cancel.Line)"
    }
    $cancelledId = Get-Field $cancel 'weapon_action_id'
    $laterMutation = @($mutationEvents | Where-Object {
        $_.Line -gt $cancel.Line -and
        (Get-Field $_ 'weapon_action_id') -eq $cancelledId
    })
    if ($laterMutation.Count -gt 0) {
        Add-Failure "cancelled weapon action $cancelledId mutated later"
    }
}
if ($SequenceStatus -eq 'PERFORMED' -and $cancelEvents.Count -lt 2) {
    Add-Failure "expected recall and travel lifecycle cancellations; found $($cancelEvents.Count)"
}
if ($SequenceStatus -eq 'PERFORMED') {
    $recallCancellation = @($cancelEvents | Where-Object {
        (Get-Field $_ 'reason') -eq 'zoe_not_deployed'
    })
    if ($recallCancellation.Count -eq 0) {
        Add-Failure 'missing recall-specific weapon action cancellation'
    }

    $lastReady = @($validReady | Sort-Object Line | Select-Object -Last 1)
    $worldBoundaries = @(Get-Events 'zoe_observer_state' | Where-Object {
        (Get-Field $_ 'to') -eq 'WAITING_FOR_WORLD'
    })
    if ($lastReady.Count -eq 0) {
        Add-Failure 'cannot correlate fast travel without a final READY event'
    } else {
        $lastReadyAction = Get-Field $lastReady[0] 'weapon_action_id'
        $postReadyCancellation = @($cancelEvents | Where-Object {
            $_.Line -gt $lastReady[0].Line -and
            (Get-Field $_ 'weapon_action_id') -eq $lastReadyAction
        })
        $postReadyWorld = @($worldBoundaries | Where-Object {
            $_.Line -gt $lastReady[0].Line
        })
        if ($postReadyCancellation.Count -eq 0 -or $postReadyWorld.Count -eq 0) {
            Add-Failure 'missing correlated READY -> cancellation -> world/travel boundary evidence'
        }
    }
}

$forbiddenEvents = @()
foreach ($record in $records) {
    $event = Get-Field $record 'event'
    $operation = Get-Field $record 'operation'
    if ($event -eq 'gameplay_mutation' -or
        ($operation -match '(PullTrigger|ReleaseTrigger|SetShootingHold|ReloadWeapon|StartAim|SetAiming|SetRequestAiming|SetTargetDirection|SetControlRotation|AttackForEnemy|SpawnActor|K2_DestroyActor)')) {
        $forbiddenEvents += $record
    }
}
if ($forbiddenEvents.Count -gt 0) {
    Add-Failure "forbidden gameplay API evidence count=$($forbiddenEvents.Count)"
}

$unexpectedNonzero = @($records | Where-Object {
    $value = Get-Field $_ 'unexpected_gameplay_mutation_count'
    $null -ne $value -and $value -ne '0'
})
if ($unexpectedNonzero.Count -gt 0) {
    Add-Failure "unexpected_gameplay_mutation_count became nonzero count=$($unexpectedNonzero.Count)"
}

$duplicateEvents = @(
    'weapon_components_observed',
    'weapon_actor_observed',
    'weapon_ready',
    'weapon_preparation_failed',
    'weapon_action_cancelled'
)
$unchangedDuplicates = 0
foreach ($event in $duplicateEvents) {
    $seen = @{}
    foreach ($record in Get-Events $event) {
        $signature = $record.Text -replace '\|actor_generation=\d+', ''
        if ($seen.ContainsKey($signature)) {
            $unchangedDuplicates++
        } else {
            $seen[$signature] = $true
        }
    }
}
if ($unchangedDuplicates -gt 0) {
    Add-Failure "unchanged diagnostic duplicates=$unchangedDuplicates"
}

if ($ManualGameplayObservation -eq 'FAIL') {
    Add-Failure 'manual gameplay observation reported FAIL'
} elseif ($ManualGameplayObservation -eq 'UNKNOWN') {
    Add-Unknown 'manual gameplay observation was not supplied'
}

$uniqueAddresses = @(
    $readyEvents |
        ForEach-Object { Get-Field $_ 'weapon_address' } |
        Where-Object { $_ } |
        Sort-Object -Unique
)
$paths = @(
    $validReady |
        ForEach-Object { Get-Field $_ 'readiness_path' } |
        Sort-Object -Unique
)
$readyAddress = if ($validReady.Count -gt 0) {
    Get-Field $validReady[0] 'weapon_address'
} else {
    'none'
}
$staleNoops = (Get-Events 'weapon_callback_noop').Count

Write-Output "P1B_LOG_CHECK REPORT readiness_path=$($paths -join ',')"
Write-Output "P1B_LOG_CHECK REPORT generation_requests=$($generationEvents.Count) change_requests=$($changeEvents.Count) equip_requests=$($equipEvents.Count)"
Write-Output "P1B_LOG_CHECK REPORT unique_weapon_addresses=$($uniqueAddresses.Count) ready_weapon_address=$readyAddress"
Write-Output "P1B_LOG_CHECK REPORT stale_callback_noops=$staleNoops cancelled_weapon_actions=$($cancelEvents.Count) unexpected_mutations=$($unexpectedNonzero.Count)"
Write-Output "P1B_LOG_CHECK REPORT observer_failures=0 physical_line_concatenations=$physicalConcatenations unchanged_diagnostic_duplicates=$unchangedDuplicates"

if ($failures.Count -gt 0) {
    Write-Output "P1B_WEAPON_LOG FAIL failures=$($failures.Count) unknowns=$($unknowns.Count)"
    exit 1
}
if ($unknowns.Count -gt 0 -or $SequenceStatus -ne 'PERFORMED') {
    Write-Output "P1B_WEAPON_LOG UNKNOWN failures=0 unknowns=$($unknowns.Count)"
    exit 2
}

Write-Output 'P1B_WEAPON_LOG PASS'
exit 0
