[CmdletBinding()]
param(
    # UE4SS 로그. 생략하면 Palworld 설치 폴더의 일반적인 위치에서 찾는다.
    [string]$LogPath,

    [string]$GameRoot = 'E:\SteamLibrary\steamapps\common\Palworld',

    # 사용자 테스트가 장착·주행·사격·두 하차 경로를 모두 남겼는지
    # 엄격하게 검사한다(공중 Space 하차와 저속 2초 하차는 별도 탑승).
    [switch]$RequireCompleteSession,

    # 마지막에 원문 형태로 표시할 오토바이 레코드 수.
    [ValidateRange(0, 200)]
    [int]$Tail = 12
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

if ([string]::IsNullOrWhiteSpace($LogPath)) {
    $knownPaths = @(
        (Join-Path $GameRoot 'Mods\NativeMods\UE4SS\UE4SS.log'),
        (Join-Path $GameRoot 'Pal\Binaries\Win64\UE4SS.log'),
        (Join-Path $GameRoot 'Pal\Binaries\Win64\Mods\UE4SS\UE4SS.log')
    )
    $existing = @(
        $knownPaths |
            Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } |
            ForEach-Object { Get-Item -LiteralPath $_ } |
            Sort-Object LastWriteTimeUtc -Descending
    )
    if ($existing.Count -eq 0) {
        throw "UE4SS log was not found in the known Palworld locations under: $GameRoot"
    }
    $LogPath = $existing[0].FullName
}
if (-not (Test-Path -LiteralPath $LogPath -PathType Leaf)) {
    throw "UE4SS log was not found: $LogPath"
}
$resolvedLog = (Resolve-Path -LiteralPath $LogPath).Path

function ConvertTo-MotorcycleRecord {
    param(
        [Parameter(Mandatory)]
        [string]$Text,
        [Parameter(Mandatory)]
        [int]$Index
    )
    $fields = [ordered]@{}
    foreach ($part in $Text.Trim().Split('|')) {
        $separator = $part.IndexOf('=')
        if ($separator -gt 0) {
            $fields[$part.Substring(0, $separator)] =
                $part.Substring($separator + 1)
        }
    }
    [pscustomobject]@{
        Index  = $Index
        Event  = if ($fields.Contains('event')) { $fields['event'] } else { '' }
        Fields = $fields
        Raw    = $Text.Trim()
    }
}

# UE4SS는 한 물리 줄에 여러 타임스탬프 레코드를 이어 붙일 수 있다.
# ZSFMOTO부터 다음 UE4SS 타임스탬프('[') 또는 줄 끝까지만 취한다.
$stream = [IO.FileStream]::new(
    $resolvedLog,
    [IO.FileMode]::Open,
    [IO.FileAccess]::Read,
    ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete)
)
try {
    $reader = [IO.StreamReader]::new(
        $stream,
        [Text.Encoding]::UTF8,
        $true,
        65536,
        $true
    )
    try {
        $content = $reader.ReadToEnd()
    } finally {
        $reader.Dispose()
    }
} finally {
    $stream.Dispose()
}
$matches = [regex]::Matches($content, 'ZSFMOTO\|[^\[\r\n]*')
if ($matches.Count -eq 0) {
    Write-Output "MOTORCYCLE_EVIDENCE EMPTY log=$resolvedLog"
    Write-Output 'MOTORCYCLE_EVIDENCE HINT 게임에서 조이를 보유하고 공중에서 Space를 눌러 오토바이를 한 번 사용하세요.'
    if ($RequireCompleteSession) { exit 2 }
    exit 0
}

$records = [System.Collections.Generic.List[object]]::new()
for ($index = 0; $index -lt $matches.Count; $index++) {
    $records.Add((ConvertTo-MotorcycleRecord -Text $matches[$index].Value `
        -Index ($index + 1)))
}

$counts = @{}
foreach ($record in $records) {
    if ([string]::IsNullOrWhiteSpace($record.Event)) { continue }
    if (-not $counts.ContainsKey($record.Event)) { $counts[$record.Event] = 0 }
    $counts[$record.Event]++
}

$latestByEvent = @{}
foreach ($record in $records) {
    if (-not [string]::IsNullOrWhiteSpace($record.Event)) {
        $latestByEvent[$record.Event] = $record
    }
}

function Get-Field {
    param([object]$Record, [string]$Name, [string]$Default = '-')
    if ($null -ne $Record -and $Record.Fields.Contains($Name)) {
        return [string]$Record.Fields[$Name]
    }
    return $Default
}

function Get-NumberField {
    param([object]$Record, [string]$Name)
    try {
        return [Convert]::ToDouble(
            (Get-Field $Record $Name),
            [Globalization.CultureInfo]::InvariantCulture
        )
    } catch {
        return $null
    }
}

Write-Output ("MOTORCYCLE_EVIDENCE LOG path={0} records={1}" -f `
    $resolvedLog, $records.Count)
Write-Output ("MOTORCYCLE_EVIDENCE EVENTS {0}" -f (
    @($counts.Keys | Sort-Object | ForEach-Object { "$_=$($counts[$_])" }) -join ' '
))

$checks = [ordered]@{}
$hooks = if ($latestByEvent.ContainsKey('hooks')) { $latestByEvent['hooks'] } else { $null }
$checks['hooks'] = $null -ne $hooks -and
    (Get-Field $hooks 'can_gliding') -eq 'true' -and
    (Get-Field $hooks 'start_gliding') -eq 'true' -and
    (Get-Field $hooks 'bp_on_start_gliding') -eq 'true' -and
    (Get-Field $hooks 'player_jump') -eq 'true'

$started = if ($latestByEvent.ContainsKey('service_started')) {
    $latestByEvent['service_started']
} else { $null }
$checks['low_speed_contract'] = $null -ne $started -and
    (Get-NumberField $started 'low_speed_threshold_cm_s') -eq 50.0 -and
    (Get-NumberField $started 'low_speed_limit_ms') -eq 2000.0
$checks['ordinary_glider_gate'] = $null -ne $started -and
    (Get-Field $started 'ordinary_glider_required') -eq 'true' -and
    (Get-Field $started 'wingpack_excluded') -eq 'true'
$checks['fall_contract'] = $null -ne $started -and
    (Get-Field $started 'fall_damage') -eq
        'disabled_while_active_and_next_airborne_landing'

$mounted = if ($latestByEvent.ContainsKey('mounted')) { $latestByEvent['mounted'] } else { $null }
$driveContractRevision = 'character_movement_frame_cadence_v2'
$checks['mounted'] = $null -ne $mounted
$checks['mounted_from_ordinary_glider'] = $null -ne $mounted -and
    (Get-Field $mounted 'ordinary_glider') -eq 'true' -and
    (Get-Field $mounted 'wingpack') -eq 'false'
$checks['weapon_input_preserved'] = $null -ne $mounted -and
    (Get-Field $mounted 'weapon_mode') -eq 'player_native_preserved'
$checks['direction_contract'] = $null -ne $mounted -and
    (Get-Field $mounted 'model_forward_axis') -eq '+Y' -and
    (Get-Field $mounted 'game_forward_axis') -eq '+X' -and
    (Get-NumberField $mounted 'model_root_yaw') -eq -90.0 -and
    (Get-NumberField $mounted 'wheel_roll_sign') -eq -1.0 -and
    (Get-NumberField $mounted 'wheel_radius_cm') -eq 32.80875 -and
    (Get-NumberField $mounted 'visual_root_scale') -eq 0.75 -and
    (Get-Field $mounted 'auto_drive') -eq 'true' -and
    (Get-NumberField $mounted 'turn_rate_degrees_s') -eq 120.0
$checks['control_ownership_contract'] = $null -ne $mounted -and
    (Get-Field $mounted 'input_contract') -eq
        'A_D_steer_W_boost_S_brake_auto_cruise' -and
    (Get-Field $mounted 'native_move_suppressed') -eq 'true' -and
    (Get-Field $mounted 'drive_route') -eq
        'character_movement_add_input_vector' -and
    (Get-Field $mounted 'drive_contract_revision') -eq
        $driveContractRevision -and
    $null -ne $started -and
    (Get-NumberField $started 'tick_ms') -eq 16.0 -and
    (Get-Field $started 'native_move_suppression') -eq
        'controller_ignore_move_input' -and
    (Get-Field $started 'drive_contract_revision') -eq
        $driveContractRevision
$checks['visual_height_contract'] = $null -ne $mounted -and
    (Get-NumberField $mounted 'visual_root_z_cm') -eq -86.0
$checks['lifecycle_safety_contract'] = $null -ne $mounted -and
    (Get-Field $mounted 'tick_driver') -eq 'one_shot' -and
    (Get-Field $mounted 'visual_pooling') -eq 'true'
$checks['seat_anchors_ready'] = $null -ne $mounted -and
    (Get-Field $mounted 'seat_anchors_ready') -eq 'true'
$visualComponents = if ($latestByEvent.ContainsKey('visual_components')) {
    $latestByEvent['visual_components']
} else { $null }
$checks['visual_components'] = $null -ne $visualComponents -and
    (Get-Field $visualComponents 'complete') -eq 'true'
$checks['seat_anchors_ready'] = $checks['seat_anchors_ready'] -and
    $null -ne $visualComponents -and
    (Get-Field $visualComponents 'driver_seat') -eq 'true' -and
    (Get-Field $visualComponents 'passenger_seat') -eq 'true'
$checks['stock_glider_suppressed'] = $counts.ContainsKey(
    'stock_glider_suppressed'
)
$checks['weapon_shot_observed'] = $counts.ContainsKey('weapon_shot')

$ordinaryBoundaries = @(
    $records | Where-Object {
        $_.Event -eq 'glider_boundary' -and
        (Get-Field $_ 'source') -eq 'bp_on_start_gliding' -and
        (Get-Field $_ 'ordinary_glider') -eq 'true' -and
        (Get-Field $_ 'wingpack') -eq 'false'
    }
)
$checks['ordinary_glider_boundary'] = $ordinaryBoundaries.Count -gt 0

$deferredMounts = @(
    $records | Where-Object {
        $_.Event -eq 'mount_deferred' -and
        (Get-Field $_ 'source') -eq 'bp_on_start_gliding' -and
        (Get-Field $_ 'accepted') -eq 'true'
    }
)
$deferredDispatches = @(
    $records | Where-Object {
        $_.Event -eq 'mount_deferred_dispatch' -and
        (Get-Field $_ 'source') -eq 'bp_on_start_gliding'
    }
)
$checks['mount_deferred_from_hook'] = $deferredMounts.Count -gt 0 -and
    $deferredDispatches.Count -gt 0

$movingWheelSamples = @(
    $records | Where-Object {
        if ($_.Event -ne 'sample') { return $false }
        if ((Get-Field $_ 'drive_contract_revision') -ne
            $driveContractRevision) { return $false }
        $speed = Get-NumberField $_ 'speed_cm_s'
        $wheel = Get-NumberField $_ 'wheel_degrees'
        return $null -ne $speed -and $null -ne $wheel -and
            $speed -ge 50.0 -and [Math]::Abs($wheel) -gt 0.01
    }
)
$checks['wheel_motion_observed'] = $movingWheelSamples.Count -gt 0

$steeringSamples = @(
    $records | Where-Object {
        if ($_.Event -ne 'sample') { return $false }
        if ((Get-Field $_ 'drive_contract_revision') -ne
            $driveContractRevision) { return $false }
        $steer = Get-NumberField $_ 'steer'
        return $null -ne $steer -and [Math]::Abs($steer) -ge 0.25 -and
            (Get-Field $_ 'steering_applied') -eq 'true' -and
            $null -ne (Get-NumberField $_ 'actor_yaw')
    }
)
$steeringYaws = @(
    $steeringSamples | ForEach-Object {
        [Math]::Round((Get-NumberField $_ 'actor_yaw'), 1)
    } | Select-Object -Unique
)
$checks['steering_rotation_observed'] = $steeringYaws.Count -gt 1

$controlInputs = @(
    $records | Where-Object {
        $_.Event -eq 'control_input' -and
        (Get-Field $_ 'drive_contract_revision') -eq $driveContractRevision
    }
)
$isolatedSteeringInputs = @(
    $controlInputs | Where-Object {
        $steer = Get-NumberField $_ 'steer'
        $throttle = Get-NumberField $_ 'throttle'
        $null -ne $steer -and [Math]::Abs($steer) -ge 0.5 -and
            $null -ne $throttle -and [Math]::Abs($throttle) -lt 0.01 -and
            (Get-Field $_ 'input_source') -eq 'keyboard' -and
            (Get-Field $_ 'native_move_suppressed') -eq 'true'
    }
)
$boostInputs = @(
    $controlInputs | Where-Object {
        $throttle = Get-NumberField $_ 'throttle'
        $null -ne $throttle -and $throttle -ge 0.5 -and
            (Get-Field $_ 'drive_mode') -eq 'boost' -and
            (Get-Field $_ 'native_move_suppressed') -eq 'true'
    }
)
$brakeInputs = @(
    $controlInputs | Where-Object {
        $throttle = Get-NumberField $_ 'throttle'
        $null -ne $throttle -and $throttle -le -0.5 -and
            (Get-Field $_ 'drive_mode') -eq 'brake' -and
            (Get-Field $_ 'native_move_suppressed') -eq 'true'
    }
)
$checks['physical_steering_input_observed'] =
    $isolatedSteeringInputs.Count -gt 0
$checks['boost_input_observed'] = $boostInputs.Count -gt 0
$checks['brake_input_observed'] = $brakeInputs.Count -gt 0

$poweredSamples = @(
    $records | Where-Object {
        if ($_.Event -ne 'sample' -or
            (Get-Field $_ 'drive_contract_revision') -ne
                $driveContractRevision) { return $false }
        $mode = Get-Field $_ 'drive_mode'
        return $mode -in @('cruise', 'boost')
    }
)
$movingPoweredSamples = @(
    $poweredSamples | Where-Object {
        $speed = Get-NumberField $_ 'speed_cm_s'
        $null -ne $speed -and $speed -ge 50.0
    }
)
$stalledPoweredSamples = @(
    $poweredSamples | Where-Object {
        $speed = Get-NumberField $_ 'speed_cm_s'
        $null -ne $speed -and $speed -lt 50.0
    }
)
$poweredContinuity = if ($poweredSamples.Count -gt 0) {
    $movingPoweredSamples.Count / $poweredSamples.Count
} else { 0.0 }
$checks['powered_motion_observed'] = $movingPoweredSamples.Count -ge 2
$checks['drive_continuity_observed'] = $poweredSamples.Count -ge 3 -and
    $poweredContinuity -ge 0.66

$fallFailures = if ($counts.ContainsKey('fall_guard_failed')) {
    [int]$counts['fall_guard_failed']
} else { 0 }
$checks['fall_guard_no_errors'] = $fallFailures -eq 0

$lowSpeedPairs = 0
foreach ($limitRecord in @($records | Where-Object Event -eq 'low_speed_limit')) {
    $paired = @(
        $records | Where-Object {
            $_.Index -gt $limitRecord.Index -and
            $_.Event -eq 'dismounted' -and
            (Get-Field $_ 'reason') -eq 'low_speed_2s' -and
            (Get-Field $_ 'mount_serial') -eq
                (Get-Field $limitRecord 'mount_serial')
        } | Select-Object -First 1
    )
    if ($paired.Count -gt 0) { $lowSpeedPairs++ }
}
$checks['low_speed_dismount_observed'] = $lowSpeedPairs -gt 0

$spaceFallGuardDismounts = @(
    $records | Where-Object {
        $_.Event -eq 'dismounted' -and
        (Get-Field $_ 'reason') -eq 'spacebar' -and
        (Get-Field $_ 'airborne') -eq 'true' -and
        (Get-Field $_ 'fall_guard_carried_to_landing') -eq 'true'
    }
)
$checks['airborne_space_dismount_guard'] =
    $spaceFallGuardDismounts.Count -gt 0
$spaceControllerPollEdges = @(
    $records | Where-Object {
        $_.Event -eq 'space_dismount_input' -and
        (Get-Field $_ 'source') -eq 'controller_poll' -and
        (Get-Field $_ 'release_observed') -eq 'true'
    }
)
$checks['space_controller_poll_observed'] =
    $spaceControllerPollEdges.Count -gt 0
$pooledDismounts = @(
    $records | Where-Object {
        $_.Event -eq 'dismounted' -and
        (Get-Field $_ 'visual_deactivated') -eq 'true' -and
        (Get-Field $_ 'visual_destroyed') -eq 'false' -and
        (Get-Field $_ 'visual_pooled') -eq 'true'
    }
)
$checks['pooled_dismount_observed'] = $pooledDismounts.Count -gt 0
$nativeMoveRestoredDismounts = @(
    $records | Where-Object {
        $_.Event -eq 'dismounted' -and
        (Get-Field $_ 'native_move_restored') -eq 'true'
    }
)
$checks['native_move_restored_on_dismount'] =
    $nativeMoveRestoredDismounts.Count -gt 0

$lastDismount = if ($latestByEvent.ContainsKey('dismounted')) {
    $latestByEvent['dismounted']
} else { $null }
$allBoundaries = @($records | Where-Object Event -eq 'glider_boundary')
$lastBoundary = if ($allBoundaries.Count -gt 0) {
    $allBoundaries[-1]
} else { $null }
$pipelineStatus = 'no_glider_boundary'
$pipelineStage = '-'
$pipelineSource = '-'
$pipelineBoundaryIndex = '-'
if ($null -ne $lastBoundary) {
    $pipelineSource = Get-Field $lastBoundary 'source'
    $pipelineBoundaryIndex = [string]$lastBoundary.Index
    $afterBoundary = @(
        $records | Where-Object { $_.Index -gt $lastBoundary.Index }
    )
    $pipelineStages = @(
        $afterBoundary | Where-Object Event -eq 'mount_stage'
    )
    if ($pipelineStages.Count -gt 0) {
        $pipelineStage = Get-Field $pipelineStages[-1] 'stage'
    }
    $pipelineMounted = @(
        $afterBoundary | Where-Object Event -eq 'mounted'
    )
    $pipelineRejected = @(
        $afterBoundary | Where-Object Event -eq 'mount_rejected'
    )
    $pipelineFailed = @(
        $afterBoundary | Where-Object Event -eq 'mount_failed'
    )
    $pipelineDispatch = @(
        $afterBoundary | Where-Object Event -eq 'mount_deferred_dispatch'
    )
    $pipelineDeferred = @(
        $afterBoundary | Where-Object Event -eq 'mount_deferred'
    )
    if ($pipelineMounted.Count -gt 0) {
        $pipelineStatus = 'mounted'
    } elseif ($pipelineRejected.Count -gt 0) {
        $pipelineStatus = 'rejected_' +
            (Get-Field $pipelineRejected[-1] 'reason' 'unknown')
    } elseif ($pipelineFailed.Count -gt 0) {
        $pipelineStatus = 'failed_' +
            (Get-Field $pipelineFailed[-1] 'reason' 'unknown')
    } elseif ($pipelineStages.Count -gt 0) {
        $pipelineStatus = 'stopped_or_pending_at_mount_stage'
    } elseif ($pipelineDispatch.Count -gt 0) {
        $pipelineStatus = 'dispatched_before_first_mount_stage'
    } elseif ($pipelineDeferred.Count -gt 0) {
        $pipelineStatus = 'deferred_waiting_for_dispatch'
    } else {
        $pipelineStatus = 'stopped_inside_glider_hook_before_defer'
    }
}
Write-Output ("MOTORCYCLE_EVIDENCE PIPELINE status={0} last_stage={1} source={2} boundary_index={3}" -f `
    $pipelineStatus, $pipelineStage, $pipelineSource, $pipelineBoundaryIndex)
if ($null -ne $mounted) {
    Write-Output ("MOTORCYCLE_EVIDENCE MOUNT serial={0} drive_cm_s={1} sprint_cm_s={2} net_mode={3} weapon_mode={4}" -f `
        (Get-Field $mounted 'mount_serial'), (Get-Field $mounted 'drive_speed'),
        (Get-Field $mounted 'sprint_speed'), (Get-Field $mounted 'net_mode'),
        (Get-Field $mounted 'weapon_mode'))
    Write-Output ("MOTORCYCLE_EVIDENCE DIRECTION model_forward={0} game_forward={1} root_yaw={2} wheel_roll_sign={3} wheel_radius_cm={4} visual_scale={5} auto_drive={6} seats_ready={7} turn_rate={8} visual_z={9} tick_driver={10} visual_pooling={11} input_contract={12} native_move_suppressed={13} drive_route={14} revision={15}" -f `
        (Get-Field $mounted 'model_forward_axis'),
        (Get-Field $mounted 'game_forward_axis'),
        (Get-Field $mounted 'model_root_yaw'),
        (Get-Field $mounted 'wheel_roll_sign'),
        (Get-Field $mounted 'wheel_radius_cm'),
        (Get-Field $mounted 'visual_root_scale'),
        (Get-Field $mounted 'auto_drive'),
        (Get-Field $mounted 'seat_anchors_ready'),
        (Get-Field $mounted 'turn_rate_degrees_s'),
        (Get-Field $mounted 'visual_root_z_cm'),
        (Get-Field $mounted 'tick_driver'),
        (Get-Field $mounted 'visual_pooling'),
        (Get-Field $mounted 'input_contract'),
        (Get-Field $mounted 'native_move_suppressed'),
        (Get-Field $mounted 'drive_route'),
        (Get-Field $mounted 'drive_contract_revision'))
}
if ($null -ne $lastDismount) {
    Write-Output ("MOTORCYCLE_EVIDENCE DISMOUNT reason={0} airborne={1} fall_guard_carried={2} movement_restored={3} native_move_restored={4} visual_destroyed={5}" -f `
        (Get-Field $lastDismount 'reason'), (Get-Field $lastDismount 'airborne'),
        (Get-Field $lastDismount 'fall_guard_carried_to_landing'),
        (Get-Field $lastDismount 'movement_restored'),
        (Get-Field $lastDismount 'native_move_restored'),
        (Get-Field $lastDismount 'visual_destroyed'))
}

foreach ($name in $checks.Keys) {
    $status = if ($checks[$name]) { 'PASS' } else { 'NOT_OBSERVED' }
    Write-Output "MOTORCYCLE_EVIDENCE CHECK name=$name status=$status"
}
Write-Output "MOTORCYCLE_EVIDENCE FALL_GUARD failures=$fallFailures"
Write-Output "MOTORCYCLE_EVIDENCE LOW_SPEED paired_dismounts=$lowSpeedPairs"
Write-Output ("MOTORCYCLE_EVIDENCE MOTION wheel_samples={0} powered_samples={1} moving_powered={2} stalled_powered={3} continuity={4:N2}" -f `
    $movingWheelSamples.Count, $poweredSamples.Count,
    $movingPoweredSamples.Count, $stalledPoweredSamples.Count,
    $poweredContinuity)
Write-Output ("MOTORCYCLE_EVIDENCE STEERING samples={0} unique_actor_yaws={1}" -f `
    $steeringSamples.Count, $steeringYaws.Count)
Write-Output ("MOTORCYCLE_EVIDENCE CONTROLS isolated_steer={0} boost={1} brake={2} restored_dismounts={3}" -f `
    $isolatedSteeringInputs.Count, $boostInputs.Count, $brakeInputs.Count,
    $nativeMoveRestoredDismounts.Count)
Write-Output "MOTORCYCLE_EVIDENCE VISUAL pooled_dismounts=$($pooledDismounts.Count)"
$observedWeaponShots = if ($counts.ContainsKey('weapon_shot')) {
    $counts['weapon_shot']
} else { 0 }
Write-Output ("MOTORCYCLE_EVIDENCE WEAPON observed_shots={0}" -f `
    $observedWeaponShots)
Write-Output ("MOTORCYCLE_EVIDENCE SPACE guarded_airborne_dismounts={0} controller_poll_edges={1}" -f `
    $spaceFallGuardDismounts.Count, $spaceControllerPollEdges.Count)

if ($Tail -gt 0) {
    foreach ($record in @($records | Select-Object -Last $Tail)) {
        Write-Output "MOTORCYCLE_EVIDENCE RECORD index=$($record.Index) $($record.Raw)"
    }
}

if ($RequireCompleteSession) {
    $required = @(
        'hooks',
        'low_speed_contract',
        'ordinary_glider_gate',
        'fall_contract',
        'mounted',
        'mounted_from_ordinary_glider',
        'ordinary_glider_boundary',
        'mount_deferred_from_hook',
        'weapon_input_preserved',
        'direction_contract',
        'control_ownership_contract',
        'seat_anchors_ready',
        'steering_rotation_observed',
        'physical_steering_input_observed',
        'boost_input_observed',
        'brake_input_observed',
        'powered_motion_observed',
        'drive_continuity_observed',
        'visual_height_contract',
        'lifecycle_safety_contract',
        'visual_components',
        'stock_glider_suppressed',
        'wheel_motion_observed',
        'weapon_shot_observed',
        'fall_guard_no_errors',
        'space_controller_poll_observed',
        'airborne_space_dismount_guard',
        'low_speed_dismount_observed',
        'native_move_restored_on_dismount',
        'pooled_dismount_observed'
    )
    $failed = @($required | Where-Object { -not $checks[$_] })
    if ($failed.Count -gt 0) {
        Write-Output "MOTORCYCLE_EVIDENCE FAIL missing=$($failed -join ',')"
        exit 3
    }
}

Write-Output 'MOTORCYCLE_EVIDENCE PASS'
exit 0
