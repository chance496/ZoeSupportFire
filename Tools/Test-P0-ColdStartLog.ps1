[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string]$LogPath,

    [ValidateSet('PERFORMED', 'NOT_PERFORMED', 'UNKNOWN')]
    [string]$SequenceStatus = 'UNKNOWN',

    [ValidateSet('PASS', 'FAIL', 'UNKNOWN')]
    [string]$ManualGameplayObservation = 'UNKNOWN',

    [ValidateSet('RECALLED', 'DEPLOYED')]
    [string]$InitialExpectedState
)

$ErrorActionPreference = 'Stop'
$failures = [System.Collections.Generic.List[string]]::new()
$unknowns = [System.Collections.Generic.List[string]]::new()

function Add-Failure {
    param([string]$Message)
    $failures.Add($Message)
    Write-Output "COLDSTART_CHECK FAIL $Message"
}

function Add-Unknown {
    param([string]$Message)
    $unknowns.Add($Message)
    Write-Output "COLDSTART_CHECK UNKNOWN $Message"
}

if (-not (Test-Path -LiteralPath $LogPath -PathType Leaf)) {
    throw "UE4SS log was not found: $LogPath"
}
$resolvedLog = (Resolve-Path -LiteralPath $LogPath).Path
$content = [System.IO.File]::ReadAllText($resolvedLog)
$physicalLines = [regex]::Split($content, "`r?`n")
$records = [System.Collections.Generic.List[string]]::new()

foreach ($line in $physicalLines) {
    $prefixMatches = [regex]::Matches($line, 'ZSF\|')
    if ($prefixMatches.Count -gt 1) {
        Add-Failure "one physical line contains $($prefixMatches.Count) ZSF records"
    }
    for ($index = 0; $index -lt $prefixMatches.Count; $index++) {
        $start = $prefixMatches[$index].Index
        $end = if ($index + 1 -lt $prefixMatches.Count) {
            $prefixMatches[$index + 1].Index
        } else {
            $line.Length
        }
        $record = $line.Substring($start, $end - $start)
        $timestamp = [regex]::Match(
            $record,
            '\[\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}\.'
        )
        if ($timestamp.Success) {
            if ($prefixMatches.Count -eq 1) {
                Add-Failure 'a timestamp begins inside a ZSF physical record'
            }
            $record = $record.Substring(0, $timestamp.Index)
        }
        $records.Add($record.TrimEnd())
    }
}

function Count-Records {
    param([string[]]$Patterns)
    $count = 0
    foreach ($record in $records) {
        $matched = $true
        foreach ($pattern in $Patterns) {
            if ($record -notmatch $pattern) {
                $matched = $false
                break
            }
        }
        if ($matched) {
            $count++
        }
    }
    return $count
}

function Assert-BootRecord {
    param(
        [string]$Name,
        [int]$Count
    )
    Write-Output "COLDSTART_COUNT event=$Name count=$Count"
    if ($Count -lt 1) {
        Add-Failure "required startup evidence is missing: $Name"
    }
}

function Assert-LifecycleMinimum {
    param(
        [string]$Name,
        [int]$Count,
        [int]$Minimum = 1
    )
    Write-Output "COLDSTART_COUNT event=$Name count=$Count"
    if ($Count -ge $Minimum) {
        return
    }
    if ($SequenceStatus -eq 'PERFORMED') {
        Add-Failure "required lifecycle evidence is insufficient after performed sequence: $Name count=$Count minimum=$Minimum"
    } else {
        Add-Unknown "lifecycle evidence is insufficient and sequence status is $SequenceStatus`: $Name count=$Count minimum=$Minimum"
    }
}

$counts = [ordered]@{
    delayed_actions_pass = Count-Records @(
        '(?:^|\|)event=capability(?:\||$)',
        '(?:^|\|)capability=delayed_actions(?:\||$)',
        '(?:^|\|)status=PASS(?:\||$)'
    )
    mandatory_ready = Count-Records @(
        '(?:^|\|)event=capability_report(?:\||$)',
        '(?:^|\|)mandatory_ready=true(?:\||$)'
    )
    gameplay_disabled = Count-Records @(
        '(?:^|\|)event=runtime_started(?:\||$)',
        '(?:^|\|)gameplay_enabled=false(?:\||$)'
    )
    observation_only = Count-Records @(
        '(?:^|\|)event=runtime_started(?:\||$)',
        '(?:^|\|)p0_observation_only=true(?:\||$)'
    )
    controller_probe = Count-Records @(
        '(?:^|\|)event=zoe_controller_probe(?:\||$)'
    )
    controller_route = Count-Records @(
        '(?:^|\|)event=zoe_controller_discovery(?:\||$)',
        '(?:^|\|)route=(?:ufunction|controller_property|verified_player_controller_lookup)(?:\||$)'
    )
    party_handle = Count-Records @(
        '(?:^|\|)event=zoe_party_handle_observed(?:\||$)'
    )
    actor_generation = Count-Records @(
        '(?:^|\|)event=zoe_actor_generation_changed(?:\||$)'
    )
    initial_baseline_committed = Count-Records @(
        '(?:^|\|)event=zoe_initial_deployment_baseline_committed(?:\||$)'
    )
    deployed = Count-Records @(
        '(?:^|\|)event=zoe_observer_state(?:\||$)',
        '(?:^|\|)to=PARTY_ZOE_DEPLOYED(?:\||$)'
    )
    recalled = Count-Records @(
        '(?:^|\|)event=zoe_observer_state(?:\||$)',
        '(?:^|\|)to=PARTY_ZOE_RECALLED(?:\||$)'
    )
    active_flag_true = Count-Records @(
        '(?:^|\|)event=zoe_deployment_evidence(?:\||$)',
        '(?:^|\|)active_flag=true(?:\||$)',
        '(?:^|\|)route=active_actor_flag(?:\||$)'
    )
    active_flag_false = Count-Records @(
        '(?:^|\|)event=zoe_deployment_evidence(?:\||$)',
        '(?:^|\|)active_flag=false(?:\||$)',
        '(?:^|\|)route=active_actor_flag(?:\||$)'
    )
    deployment_evidence_failures = Count-Records @(
        '(?:^|\|)event=zoe_deployment_evidence_unavailable(?:\||$)'
    )
    observation_failures = Count-Records @(
        '(?:^|\|)event=zoe_observation_call_failed(?:\||$)'
    )
    action_scheduled = Count-Records @(
        '(?:^|\|)event=action_scheduled(?:\||$)'
    )
    console_pass = Count-Records @(
        '(?:^|\|)event=capability(?:\||$)',
        '(?:^|\|)capability=console_commands(?:\||$)',
        '(?:^|\|)status=PASS(?:\||$)'
    )
    console_unknown = Count-Records @(
        '(?:^|\|)event=capability(?:\||$)',
        '(?:^|\|)capability=console_commands(?:\||$)',
        '(?:^|\|)status=UNKNOWN(?:\||$)'
    )
    commands_unavailable = Count-Records @(
        '(?:^|\|)event=diagnostic_commands_unavailable(?:\||$)',
        '(?:^|\|)reason=register_and_unregister_api_required(?:\||$)'
    )
}

Write-Output "COLDSTART_LOG path=$resolvedLog physical_lines=$($physicalLines.Count) zsf_records=$($records.Count)"
Assert-BootRecord 'delayed_actions_pass' $counts.delayed_actions_pass
Assert-BootRecord 'mandatory_ready' $counts.mandatory_ready
Assert-BootRecord 'gameplay_disabled' $counts.gameplay_disabled
Assert-BootRecord 'observation_only' $counts.observation_only
Assert-LifecycleMinimum 'controller_route' $counts.controller_route
Assert-LifecycleMinimum 'party_handle' $counts.party_handle
Assert-LifecycleMinimum 'actor_generation' $counts.actor_generation
$minimumTrue = if ($InitialExpectedState -eq 'DEPLOYED') { 3 } else { 2 }
$minimumFalse = if ($InitialExpectedState -eq 'DEPLOYED') { 2 } else { 3 }
$minimumDeployed = if ($InitialExpectedState -eq 'DEPLOYED') { 3 } else { 2 }
$minimumRecalled = if ($InitialExpectedState -eq 'DEPLOYED') { 2 } else { 3 }
Assert-LifecycleMinimum 'active_flag_true' $counts.active_flag_true $minimumTrue
Assert-LifecycleMinimum 'active_flag_false' $counts.active_flag_false $minimumFalse
Assert-LifecycleMinimum 'deployed' $counts.deployed $minimumDeployed
Assert-LifecycleMinimum 'recalled' $counts.recalled $minimumRecalled

Assert-LifecycleMinimum 'controller_probe' $counts.controller_probe
if ($counts.controller_probe -gt 1) {
    Add-Failure "controller probe must not repeat; count=$($counts.controller_probe)"
}

$observedDeploymentStates = [System.Collections.Generic.List[string]]::new()
$deploymentRecordIndexes = [System.Collections.Generic.List[int]]::new()
$baselineCommitIndexes = [System.Collections.Generic.List[int]]::new()
$baselineCommittedStates = [System.Collections.Generic.List[string]]::new()
for ($recordIndex = 0; $recordIndex -lt $records.Count; $recordIndex++) {
    $record = $records[$recordIndex]
    if ($record -match '(?:^|\|)event=zoe_observer_state(?:\||$)' -and
        $record -match '(?:^|\|)to=(PARTY_ZOE_(?:RECALLED|DEPLOYED))(?:\||$)') {
        $observedDeploymentStates.Add($Matches[1])
        $deploymentRecordIndexes.Add($recordIndex)
    }
    if ($record -match '(?:^|\|)event=zoe_initial_deployment_baseline_committed(?:\||$)') {
        $baselineCommitIndexes.Add($recordIndex)
        if ($record -match '(?:^|\|)state=(PARTY_ZOE_(?:RECALLED|DEPLOYED))(?:\||$)') {
            $baselineCommittedStates.Add($Matches[1])
        } else {
            $baselineCommittedStates.Add('MISSING')
        }
    }
}
$requiredInitialState = if ($InitialExpectedState) {
    "PARTY_ZOE_$InitialExpectedState"
} else {
    'PARTY_ZOE_RECALLED'
}
$oppositeInitialState = if ($requiredInitialState -eq 'PARTY_ZOE_RECALLED') {
    'PARTY_ZOE_DEPLOYED'
} else {
    'PARTY_ZOE_RECALLED'
}
$requiredDeploymentStates = if ($requiredInitialState -eq 'PARTY_ZOE_DEPLOYED') {
    @(
        'PARTY_ZOE_DEPLOYED',
        'PARTY_ZOE_RECALLED',
        'PARTY_ZOE_DEPLOYED',
        'PARTY_ZOE_RECALLED',
        'PARTY_ZOE_DEPLOYED'
    )
} else {
    @(
        'PARTY_ZOE_RECALLED',
        'PARTY_ZOE_DEPLOYED',
        'PARTY_ZOE_RECALLED',
        'PARTY_ZOE_DEPLOYED',
        'PARTY_ZOE_RECALLED'
    )
}
$matchedDeploymentStates = 0
foreach ($state in $observedDeploymentStates) {
    if ($matchedDeploymentStates -lt $requiredDeploymentStates.Count -and
        $state -eq $requiredDeploymentStates[$matchedDeploymentStates]) {
        $matchedDeploymentStates++
    }
}
Write-Output "COLDSTART_SEQUENCE deployment_states=$($observedDeploymentStates -join ',') matched=$matchedDeploymentStates required=$($requiredDeploymentStates.Count)"

$unexpectedPrefixStates = 0
$initialCommitted = 'UNSPECIFIED'
if ($InitialExpectedState) {
    Write-Output "COLDSTART_COUNT event=initial_baseline_committed count=$($counts.initial_baseline_committed)"
    if ($counts.initial_baseline_committed -ne 1 -or
        $baselineCommitIndexes.Count -ne 1 -or
        $baselineCommittedStates.Count -ne 1) {
        Add-Failure "initial baseline commit count must be exactly one; count=$($counts.initial_baseline_committed)"
    } else {
        $initialCommitted = $baselineCommittedStates[0].Replace('PARTY_ZOE_', '')
        if ($baselineCommittedStates[0] -ne $requiredInitialState) {
            Add-Failure "initial baseline mismatch expected=$requiredInitialState actual=$($baselineCommittedStates[0])"
        }
        foreach ($deploymentIndex in $deploymentRecordIndexes) {
            if ($deploymentIndex -lt $baselineCommitIndexes[0]) {
                $unexpectedPrefixStates++
            }
        }
        if ($unexpectedPrefixStates -gt 0) {
            Add-Failure "public lifecycle state appeared before initial baseline commit count=$unexpectedPrefixStates"
        }
    }

    if ($observedDeploymentStates.Count -lt 1) {
        Add-Failure 'no public lifecycle state followed the initial baseline commit'
    } elseif ($observedDeploymentStates[0] -ne $requiredInitialState) {
        Add-Failure "first public lifecycle state mismatch expected=$requiredInitialState actual=$($observedDeploymentStates[0])"
    }

    $exactSequence = $observedDeploymentStates.Count -eq $requiredDeploymentStates.Count
    if ($exactSequence) {
        for ($index = 0; $index -lt $requiredDeploymentStates.Count; $index++) {
            if ($observedDeploymentStates[$index] -ne $requiredDeploymentStates[$index]) {
                $exactSequence = $false
                break
            }
        }
    }
    if (-not $exactSequence) {
        if ($SequenceStatus -eq 'PERFORMED') {
            Add-Failure 'public lifecycle sequence is not the exact expected five-state sequence'
        } else {
            Add-Unknown "exact lifecycle sequence is incomplete and sequence status is $SequenceStatus"
        }
    }
} elseif ($matchedDeploymentStates -lt $requiredDeploymentStates.Count) {
    if ($SequenceStatus -eq 'PERFORMED') {
        Add-Failure 'required ordered recalled/deployed lifecycle subsequence is missing'
    } else {
        Add-Unknown "ordered lifecycle sequence is incomplete and sequence status is $SequenceStatus"
    }
}
$initialExpectedOutput = if ($InitialExpectedState) {
    $InitialExpectedState
} else {
    'UNSPECIFIED'
}
Write-Output "COLDSTART_INITIAL initial_expected=$initialExpectedOutput initial_committed=$initialCommitted opposite_state=$oppositeInitialState unexpected_prefix_states=$unexpectedPrefixStates"

Write-Output "COLDSTART_COUNT event=zoe_observation_call_failed count=$($counts.observation_failures)"
if ($counts.observation_failures -gt 0) {
    Add-Failure "zoe_observation_call_failed count=$($counts.observation_failures)"
}
Write-Output "COLDSTART_COUNT event=zoe_deployment_evidence_unavailable count=$($counts.deployment_evidence_failures)"
if ($counts.deployment_evidence_failures -gt 0) {
    Add-Failure "deployment evidence was unavailable count=$($counts.deployment_evidence_failures)"
}
Write-Output "COLDSTART_COUNT event=action_scheduled count=$($counts.action_scheduled)"
if ($counts.action_scheduled -gt 0) {
    Add-Failure "default INFO log contains action_scheduled count=$($counts.action_scheduled)"
}

if ($counts.console_pass -lt 1 -and $counts.console_unknown -lt 1) {
    Add-Failure 'console command capability evidence is missing'
} elseif ($counts.console_unknown -gt 0 -and $counts.commands_unavailable -lt 1) {
    Add-Failure 'console command capability is UNKNOWN without safe unavailability evidence'
}
Write-Output "COLDSTART_COUNT event=console_pass count=$($counts.console_pass)"
Write-Output "COLDSTART_COUNT event=console_unknown count=$($counts.console_unknown)"
Write-Output "COLDSTART_COUNT event=commands_unavailable count=$($counts.commands_unavailable)"

foreach ($pattern in @(
    "module 'zsf\.bootstrap' not found",
    'stack traceback',
    'attempt to call a nil value',
    '(?:^|[^A-Za-z])unhandled(?:[^A-Za-z]|$)'
)) {
    if ($content -match $pattern) {
        Add-Failure "Lua failure evidence matched: $pattern"
    }
}

$forbiddenApis = @(
    'SpawnActor',
    'GenerateWeapn',
    'ChangeWeapon',
    'PullTrigger',
    'ReloadWeapon',
    'BP_CombatHeli',
    'SetViewTargetWithBlend',
    'SetActorHiddenInGame',
    'SetMovementMode',
    'SetActorEnableCollision',
    'SetCollisionEnabled',
    'SetCollisionProfile',
    'SetCollisionResponse'
)
foreach ($api in $forbiddenApis) {
    $evidenceLines = @(
        $physicalLines | Where-Object {
            $_ -match [regex]::Escape($api) -and
            $_ -match 'ZSF\||ZoeSupportFire|Scripts[/\\]zsf' -and
            $_ -notmatch '(?:^|\|)event=capability(?:\||$)'
        }
    )
    if ($evidenceLines.Count -gt 0) {
        Add-Failure "forbidden gameplay API evidence '$api' lines=$($evidenceLines.Count)"
    }
}

if ($SequenceStatus -ne 'PERFORMED') {
    Add-Unknown "required summon/recall sequence status is $SequenceStatus"
}
if ($ManualGameplayObservation -eq 'FAIL') {
    Add-Failure 'manual gameplay observation reported unsafe behavior'
} elseif ($ManualGameplayObservation -eq 'UNKNOWN') {
    Add-Unknown 'manual gameplay safety observation was not supplied'
}
Write-Output "COLDSTART_EVIDENCE sequence=$SequenceStatus manual_gameplay=$ManualGameplayObservation"

if ($failures.Count -gt 0) {
    Write-Output "P0_COLDSTART FAIL failures=$($failures.Count) unknowns=$($unknowns.Count)"
    exit 1
}
if ($unknowns.Count -gt 0) {
    Write-Output "P0_COLDSTART UNKNOWN failures=0 unknowns=$($unknowns.Count)"
    exit 2
}

Write-Output "P0_COLDSTART PASS zsf_records=$($records.Count)"
exit 0
