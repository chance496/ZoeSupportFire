[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$LogPath,
    [string]$VideoManifestPath,
    [double]$CorrelationToleranceSeconds = 0.75,
    [switch]$FixtureMode
)

$ErrorActionPreference = 'Stop'
$failures = [System.Collections.Generic.List[string]]::new()
$unknowns = [System.Collections.Generic.List[string]]::new()
$script:RocketShotRecords = @()
$script:DodgeDecisionRecord = $null
$script:DodgeRollRecord = $null
$script:DodgeGrenadeRecord = $null

function Add-Failure {
    param([string]$Message)
    $failures.Add($Message)
    [Console]::WriteLine("P2_EVIDENCE_CHECK FAIL $Message")
}

function Add-Unknown {
    param([string]$Message)
    $unknowns.Add($Message)
    [Console]::WriteLine("P2_EVIDENCE_CHECK UNKNOWN $Message")
}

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

function Get-JsonValue {
    param(
        [object]$Object,
        [string]$Name
    )
    if ($null -eq $Object) {
        return $null
    }
    $property = $Object.PSObject.Properties[$Name]
    if ($null -eq $property) {
        return $null
    }
    return $property.Value
}

function Convert-ToDouble {
    param([object]$Value)
    if ($null -eq $Value) {
        return $null
    }
    $parsed = 0.0
    if ([double]::TryParse(
        [string]$Value,
        [Globalization.NumberStyles]::Float,
        [Globalization.CultureInfo]::InvariantCulture,
        [ref]$parsed
    )) {
        return [double]$parsed
    }
    return $null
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

function Get-Events {
    param([string]$Name)
    return @($records | Where-Object {
        (Get-Field $_ 'event') -eq $Name
    } | Sort-Object Line)
}

function Assert-ExactCount {
    param(
        [object[]]$Items,
        [int]$Expected,
        [string]$Label
    )
    if (@($Items).Count -ne $Expected) {
        Add-Failure "$Label expected=$Expected actual=$(@($Items).Count)"
        return $false
    }
    return $true
}

function Test-NumberSequence {
    param(
        [object[]]$Items,
        [string]$Field,
        [int[]]$Expected,
        [string]$Label
    )
    $actual = @($Items | Sort-Object Line | ForEach-Object {
        Get-Field $_ $Field
    })
    if (($actual -join ',') -ne (($Expected | ForEach-Object {
        [string]$_
    }) -join ',')) {
        Add-Failure "$Label expected=$($Expected -join ',') actual=$($actual -join ',')"
        return $false
    }
    return $true
}

function Test-StringSequence {
    param(
        [object[]]$Items,
        [string]$Field,
        [string[]]$Expected,
        [string]$Label
    )
    $actual = @($Items | Sort-Object Line | ForEach-Object {
        Get-Field $_ $Field
    })
    if (($actual -join ',') -ne ($Expected -join ',')) {
        Add-Failure "$Label expected=$($Expected -join ',') actual=$($actual -join ',')"
        return $false
    }
    return $true
}

function Test-SameAddress {
    param(
        [object[]]$Items,
        [string]$ExpectedAddress,
        [string]$Label
    )
    foreach ($item in @($Items)) {
        if ((Get-Field $item 'weapon_address') -ne $ExpectedAddress) {
            Add-Failure "$Label changed weapon address at line $($item.Line)"
            return $false
        }
    }
    return $true
}

function Get-TimeDeltaSeconds {
    param(
        [datetime]$Expected,
        [object]$Record
    )
    if ($null -eq $Record -or $null -eq $Record.Timestamp) {
        return $null
    }
    return [math]::Abs(($Record.Timestamp - $Expected).TotalSeconds)
}

function Require-VisualTrue {
    param(
        [object]$Object,
        [string]$Name,
        [string]$Label
    )
    if ((Get-JsonValue $Object $Name) -ne $true) {
        Add-Failure "video observation is not true: $Label"
    }
}

function Require-VisualFalse {
    param(
        [object]$Object,
        [string]$Name,
        [string]$Label
    )
    if ((Get-JsonValue $Object $Name) -ne $false) {
        Add-Failure "video observation is not false: $Label"
    }
}

if ($CorrelationToleranceSeconds -lt 0) {
    throw 'CorrelationToleranceSeconds must be non-negative'
}

if (-not (Test-Path -LiteralPath $LogPath -PathType Leaf)) {
    Add-Unknown "UE4SS log is absent: $LogPath"
    $prefix = if ($FixtureMode) {
        'P2_COMBAT_EVIDENCE_FIXTURE'
    } else {
        'P2_COMBAT_EVIDENCE'
    }
    Write-Output "$prefix UNKNOWN failures=0 unknowns=$($unknowns.Count)"
    exit 2
}

$resolvedLog = (Resolve-Path -LiteralPath $LogPath).Path
$physicalLines = [System.IO.File]::ReadAllLines($resolvedLog)
$allRecords = [System.Collections.Generic.List[object]]::new()
for ($index = 0; $index -lt $physicalLines.Count; $index++) {
    $line = $physicalLines[$index]
    $prefixMatches = [regex]::Matches($line, 'ZSF\|')
    if ($prefixMatches.Count -eq 0) {
        continue
    }
    $prefixCount = $prefixMatches.Count
    $payload = $line.Substring($prefixMatches[0].Index)
    $fields = @{}
    foreach ($part in $payload.Split('|')) {
        $separator = $part.IndexOf('=')
        if ($separator -gt 0) {
            $name = $part.Substring(0, $separator)
            $value = $part.Substring($separator + 1).TrimEnd("`r", "`n")
            $fields[$name] = Decode-ZsfValue $value
        }
    }
    $timestamp = $null
    if ($line -match '^\[([^\]]+)\]') {
        $parsed = [datetime]::MinValue
        if ([datetime]::TryParse(
            $Matches[1],
            [Globalization.CultureInfo]::InvariantCulture,
            [Globalization.DateTimeStyles]::AllowWhiteSpaces,
            [ref]$parsed
        )) {
            $timestamp = $parsed
        }
    }
    $allRecords.Add([pscustomobject]@{
        Fields = $fields
        Line = $index + 1
        PrefixCount = $prefixCount
        Text = $payload
        Timestamp = $timestamp
    })
}

$runtimeStarts = @($allRecords | Where-Object {
    (Get-Field $_ 'event') -eq 'runtime_started'
} | Sort-Object Line)
$sessionStartLine = 1
if ($runtimeStarts.Count -eq 0) {
    Add-Unknown 'no runtime_started event was found'
} else {
    $runtimeStart = $runtimeStarts[-1]
    $capabilityStarts = @($allRecords | Where-Object {
        $_.Line -le $runtimeStart.Line -and
        (Get-Field $_ 'event') -eq 'capability_report'
    } | Sort-Object Line)
    if ($capabilityStarts.Count -gt 0) {
        $sessionStartLine = $capabilityStarts[-1].Line
    } else {
        $sessionStartLine = $runtimeStart.Line
        Add-Unknown 'latest runtime has no preceding capability_report boundary'
    }
}
$records = @($allRecords | Where-Object {
    $_.Line -ge $sessionStartLine
} | Sort-Object Line)

foreach ($record in $records) {
    if ($record.PrefixCount -gt 1) {
        Add-Failure "concatenated ZSF records at physical line $($record.Line)"
    }
}

$latestRuntime = @(Get-Events 'runtime_started' | Select-Object -Last 1)
if ($latestRuntime.Count -gt 0) {
    if ((Get-Field $latestRuntime[0] 'runtime_mode') -ne
            'P2_AUTOMATIC_ASSAULT_MISSILE' -or
        (Get-Field $latestRuntime[0] 'gameplay_scope') -ne
            'P2_AUTOMATIC_ASSAULT_MISSILE') {
        Add-Failure 'latest runtime is not the P2 automatic assault/missile runtime'
    }
}

$deferredNativeHookKeys = @(
    'p2_zoe_otomo_battle_target_boundary',
    'p2_zoe_otomo_attack_command_boundary',
    'p2_zoe_npc_kill_target_boundary'
)
foreach ($record in $records) {
    if ((Get-Field $record 'level') -ne 'ERROR') {
        continue
    }
    $resolvedDeferredHook = $false
    if ((Get-Field $record 'event') -eq 'registration_failed' -and
        (Get-Field $record 'key') -in $deferredNativeHookKeys -and
        (Get-Field $record 'message') -match 'UFunction::Func:\s*0x0') {
        $key = Get-Field $record 'key'
        $laterRegistration = @($records | Where-Object {
            $_.Line -gt $record.Line -and
            (Get-Field $_ 'event') -eq 'registration_tracked' -and
            (Get-Field $_ 'key') -eq $key -and
            (Get-Field $_ 'result_ok') -eq 'true'
        })
        $resolvedDeferredHook = $laterRegistration.Count -gt 0
    }
    if (-not $resolvedDeferredHook) {
        Add-Failure "runtime ERROR event=$(Get-Field $record 'event') line=$($record.Line)"
    }
}
foreach ($eventName in @(
    'async_callback_failed',
    'combat_observer_tick_failed',
    'dodge_grenade_failed',
    'weapon_action_begin_failed',
    'weapon_preparation_failed'
)) {
    $count = (Get-Events $eventName).Count
    if ($count -gt 0) {
        Add-Failure "runtime failure event=$eventName count=$count"
    }
}
foreach ($terminal in Get-Events 'weapon_action_terminal') {
    if ((Get-Field $terminal 'terminal') -in @('FAILED', 'TIMED_OUT')) {
        Add-Failure "rocket action terminal=$(Get-Field $terminal 'terminal') line=$($terminal.Line)"
    }
}
foreach ($terminal in Get-Events 'dodge_counter_terminal') {
    if ((Get-Field $terminal 'terminal') -in @('FAILED', 'TIMED_OUT')) {
        Add-Failure "dodge action terminal=$(Get-Field $terminal 'terminal') line=$($terminal.Line)"
    }
}

# Rocket log evidence: each native target presence may reserve exactly one burst.
$rocketStarts = @(Get-Events 'weapon_action_direct_fire_started')
$allMissileReservations = @(Get-Events 'automatic_missile_reserved')
$reservationSignatures = @{}
foreach ($reservationRecord in $allMissileReservations) {
    $reservedAddress = Get-Field $reservationRecord 'target_address'
    $reservedPresence = Get-Field $reservationRecord 'target_presence_epoch'
    if (-not (Test-UsableAddress $reservedAddress) -or
        [string]::IsNullOrWhiteSpace($reservedPresence) -or
        $reservedPresence -in @('none', 'nil', 'unknown', '0')) {
        Add-Failure "missile reservation lacks target presence identity at line $($reservationRecord.Line)"
        continue
    }
    $reservationSignature = "$reservedAddress/$reservedPresence"
    if ($reservationSignatures.ContainsKey($reservationSignature)) {
        Add-Failure "target presence reserved more than one rocket salvo signature=$reservationSignature"
    } else {
        $reservationSignatures[$reservationSignature] = $reservationRecord.Line
    }
}
if ($rocketStarts.Count -ne $allMissileReservations.Count) {
    Add-Failure "rocket starts/reservations differ starts=$($rocketStarts.Count) reservations=$($allMissileReservations.Count)"
}
if ($rocketStarts.Count -eq 0) {
    Add-Unknown 'no same-launcher rocket burst was observed'
} else {
    $rocketStart = $rocketStarts[-1]
    $rocketActionId = Get-Field $rocketStart 'action_id'
    $launcherAddress = Get-Field $rocketStart 'same_weapon_address'
    $missileReservations = @(Get-Events 'automatic_missile_reserved' |
        Where-Object { $_.Line -lt $rocketStart.Line } |
        Sort-Object Line | Select-Object -Last 1)
    if ($missileReservations.Count -eq 0) {
        Add-Failure 'rocket burst lacks a preceding native missile reservation'
    } else {
        $reservation = $missileReservations[0]
        $directorActionId = Get-Field $reservation 'action_id'
        $reservedTargetAddress = Get-Field $reservation 'target_address'
        $reservedTargetPresence = Get-Field $reservation 'target_presence_epoch'
        if ((Get-Field $reservation 'weapon_mutation_in_pre_hook') -ne
            'false') {
            Add-Failure 'missile reservation mutated the weapon in the native pre-hook'
        }
        $handoffEvents = @($records | Where-Object {
            $_.Line -gt $reservation.Line -and
            $_.Line -lt $rocketStart.Line
        })
        $quietEvents = @($handoffEvents | Where-Object {
            (Get-Field $_ 'event') -eq
                'native_fire_quiet_observed_before_missile' -and
            (Get-Field $_ 'action_id') -eq $directorActionId
        })
        $nativeReleaseEvents = @($handoffEvents | Where-Object {
            (Get-Field $_ 'event') -eq
                'native_fire_release_requested_before_missile' -and
            (Get-Field $_ 'action_id') -eq $directorActionId
        })
        $launcherGenerationEvents = @($handoffEvents | Where-Object {
            (Get-Field $_ 'event') -eq 'weapon_generation_request' -and
            (Get-Field $_ 'target_weapon_type') -eq '6'
        })
        if (Assert-ExactCount $quietEvents 1 `
            'pre-missile native-fire quiet observations') {
            $quiet = $quietEvents[0]
            $quietSamples = Convert-ToDouble (Get-Field $quiet 'samples')
            if ((Get-Field $quiet 'previous_weapon') -ne 'ASSAULT_RIFLE' -or
                $null -eq $quietSamples -or $quietSamples -lt 1 -or
                $quietSamples -gt 10) {
                Add-Failure 'pre-missile native-fire quiet evidence is malformed'
            }
            $releaseWasRequested = Get-Field $quiet 'release_requested'
            if ($releaseWasRequested -eq 'true') {
                if (Assert-ExactCount $nativeReleaseEvents 1 `
                    'pre-missile native release requests') {
                    if (-not ($reservation.Line -lt
                        $nativeReleaseEvents[0].Line -and
                        $nativeReleaseEvents[0].Line -lt $quiet.Line)) {
                        Add-Failure 'native release/quiet handoff order is invalid'
                    }
                }
            } elseif ($releaseWasRequested -eq 'false') {
                Assert-ExactCount $nativeReleaseEvents 0 `
                    'unneeded pre-missile native release requests' | Out-Null
            } else {
                Add-Failure 'native quiet evidence lacks a boolean release_requested field'
            }
            if (Assert-ExactCount $launcherGenerationEvents 1 `
                'launcher generation requests in the handoff window') {
                if ($quiet.Line -ge $launcherGenerationEvents[0].Line) {
                    Add-Failure 'launcher generation began before native fire became quiet'
                }
            }
        }
    }
    $rocketTerminals = @(Get-Events 'weapon_action_terminal' | Where-Object {
        $_.Line -gt $rocketStart.Line -and
        (Get-Field $_ 'action_id') -eq $rocketActionId
    })
    if (-not (Test-UsableAddress $launcherAddress)) {
        Add-Failure 'rocket burst has no usable launcher address'
    }
    if ((Get-Field $rocketStart 'shots_required') -ne '3') {
        Add-Failure 'rocket burst did not request exactly three shots'
    }
    if ((Get-Field $rocketStart 'weapon') -ne
        'EPalWeaponType::MissileLauncher(14)') {
        Add-Failure 'rocket burst did not start with exact launcher identity'
    }
    if (Assert-ExactCount $rocketTerminals 1 'rocket terminal') {
        $rocketTerminal = $rocketTerminals[0]
        if ((Get-Field $rocketTerminal 'terminal') -ne 'COMPLETED' -or
            (Get-Field $rocketTerminal 'shots_observed') -ne '3' -or
            (Get-Field $rocketTerminal 'shots_required') -ne '3') {
            Add-Failure 'rocket terminal is not a completed 3/3 burst'
        }

        $completedTargetLatches = @(Get-Events 'weapon_completed_target_latched' |
            Where-Object {
                $_.Line -gt $rocketTerminal.Line -and
                (Get-Field $_ 'target_address') -eq $reservedTargetAddress -and
                (Get-Field $_ 'target_presence_epoch') -eq
                    $reservedTargetPresence
            })
        if (Assert-ExactCount $completedTargetLatches 1 `
            'completed-target rocket latch') {
            $completedTargetLatch = $completedTargetLatches[0]
            if ((Get-Field $completedTargetLatch 'reason') -ne
                    'ONE_NATURAL_ROCKET_SALVO_PER_TARGET_PRESENCE' -or
                (Get-Field $completedTargetLatch 'shots_observed') -ne '3' -or
                (Get-Field $completedTargetLatch 'shots_required') -ne '3' -or
                (Get-Field $completedTargetLatch 'terminal') -ne 'COMPLETED' -or
                (Get-Field $completedTargetLatch 'weapon') -ne
                    'MISSILE_LAUNCHER') {
                Add-Failure 'completed-target latch does not prove one natural 3/3 salvo'
            }
        }

        $actionEvents = @($records | Where-Object {
            $_.Line -ge $rocketStart.Line -and
            $_.Line -le $rocketTerminal.Line -and
            (Get-Field $_ 'action_id') -eq $rocketActionId
        })
        $changeObserved = @($actionEvents | Where-Object {
            (Get-Field $_ 'event') -eq 'rocket_weapon_change_observed'
        })
        $changeCompleted = @($actionEvents | Where-Object {
            (Get-Field $_ 'event') -eq
                'rocket_weapon_change_animation_completed'
        })
        $aimCompleted = @($actionEvents | Where-Object {
            (Get-Field $_ 'event') -eq 'rocket_aim_completed'
        })
        $triggers = @($actionEvents | Where-Object {
            (Get-Field $_ 'event') -eq
                'same_weapon_rocket_trigger_dispatched'
        })
        $shots = @($actionEvents | Where-Object {
            (Get-Field $_ 'event') -eq 'weapon_action_shot_observed'
        })
        $releases = @($actionEvents | Where-Object {
            (Get-Field $_ 'event') -eq 'weapon_action_release_completed'
        })
        $releaseRequests = @($actionEvents | Where-Object {
            (Get-Field $_ 'event') -eq 'weapon_action_release_requested'
        })
        $canShootReady = @($actionEvents | Where-Object {
            (Get-Field $_ 'event') -eq 'same_weapon_can_shoot_observed'
        })
        $forbiddenMagazineEvents = @($actionEvents | Where-Object {
            (Get-Field $_ 'event') -in @(
                'same_weapon_infinite_magazine_enabled',
                'same_weapon_infinite_magazine_restored',
                'same_weapon_first_trigger_magazine_armed',
                'same_weapon_magazine_arm_committed',
                'same_weapon_first_finite_fallback_selected',
                'same_weapon_post_first_shot_magazine_armed',
                'same_weapon_rocket_magazine_ready',
                'same_weapon_post_arm_can_shoot_blocked'
            )
        })
        $reloadRequests = @($actionEvents | Where-Object {
            (Get-Field $_ 'event') -eq 'same_weapon_reload_requested'
        })
        $reloadCompletions = @($actionEvents | Where-Object {
            (Get-Field $_ 'event') -eq 'same_weapon_reload_completed'
        })
        $reloadRetries = @($actionEvents | Where-Object {
            (Get-Field $_ 'event') -eq 'same_weapon_reload_retry_requested'
        })
        $fireWaits = @($actionEvents | Where-Object {
            (Get-Field $_ 'event') -eq 'rocket_fire_animation_wait_started'
        })
        $fireCompletions = @($actionEvents | Where-Object {
            (Get-Field $_ 'event') -eq 'rocket_fire_animation_completed'
        })

        Assert-ExactCount $changeObserved 1 'launcher switch observation' | Out-Null
        Assert-ExactCount $changeCompleted 1 'launcher draw completion' | Out-Null
        Assert-ExactCount $aimCompleted 1 'rocket aim completion' | Out-Null
        Assert-ExactCount $canShootReady 3 `
            'native CanShoot-ready observations' | Out-Null
        Assert-ExactCount $triggers 3 'same-launcher trigger dispatches' | Out-Null
        Assert-ExactCount $shots 3 'native rocket shot events' | Out-Null
        Assert-ExactCount $releases 3 'verified trigger releases' | Out-Null
        Assert-ExactCount $releaseRequests 3 `
            'post-animation trigger release requests' | Out-Null
        Assert-ExactCount $reloadRequests 2 `
            'same-launcher reload requests' | Out-Null
        Assert-ExactCount $reloadCompletions 2 `
            'same-launcher reload completions' | Out-Null
        if ($reloadRetries.Count -gt 2) {
            Add-Failure "bounded reload retries expected<=2 actual=$($reloadRetries.Count)"
        }
        Assert-ExactCount $forbiddenMagazineEvents 0 `
            'launcher magazine mutation events' | Out-Null
        Assert-ExactCount $fireWaits 3 'fire-animation starts' | Out-Null
        Assert-ExactCount $fireCompletions 3 'fire-animation completions' | Out-Null
        Test-NumberSequence $canShootReady 'shot_number' @(1, 2, 3) `
            'native CanShoot shot sequence' | Out-Null
        Test-NumberSequence $triggers 'shot_number' @(1, 2, 3) `
            'trigger shot sequence' | Out-Null
        Test-StringSequence $triggers 'trigger_mode' `
            @('NATIVE_CAN_SHOOT', 'NATIVE_CAN_SHOOT', 'NATIVE_CAN_SHOOT') `
            'native trigger modes' | Out-Null
        Test-NumberSequence $shots 'shots_observed' @(1, 2, 3) `
            'native shot sequence' | Out-Null
        Test-NumberSequence $releases 'shot_number' @(1, 2, 3) `
            'release shot sequence' | Out-Null
        Test-NumberSequence $releaseRequests 'shot_number' @(1, 2, 3) `
            'release-request shot sequence' | Out-Null
        Test-NumberSequence $reloadRequests 'next_shot' @(2, 3) `
            'native reload request sequence' | Out-Null
        Test-NumberSequence $reloadCompletions 'next_shot' @(2, 3) `
            'native reload completion sequence' | Out-Null
        Test-NumberSequence $fireCompletions 'shot_number' @(1, 2, 3) `
            'fire-animation sequence' | Out-Null
        Test-SameAddress $changeObserved $launcherAddress `
            'launcher switch' | Out-Null
        Test-SameAddress $changeCompleted $launcherAddress `
            'launcher draw' | Out-Null
        Test-SameAddress $aimCompleted $launcherAddress `
            'launcher aim' | Out-Null
        Test-SameAddress $canShootReady $launcherAddress `
            'native CanShoot observations' | Out-Null
        Test-SameAddress $triggers $launcherAddress `
            'rocket triggers' | Out-Null
        Test-SameAddress $shots $launcherAddress `
            'native rocket shots' | Out-Null
        Test-SameAddress $releases $launcherAddress `
            'verified trigger releases' | Out-Null
        Test-SameAddress $releaseRequests $launcherAddress `
            'post-animation trigger release requests' | Out-Null
        Test-SameAddress $reloadRequests $launcherAddress `
            'native reload requests' | Out-Null
        Test-SameAddress $reloadCompletions $launcherAddress `
            'native reload completions' | Out-Null
        Test-SameAddress $reloadRetries $launcherAddress `
            'bounded native reload retries' | Out-Null
        Test-SameAddress $fireWaits $launcherAddress `
            'fire-animation starts' | Out-Null
        Test-SameAddress $fireCompletions $launcherAddress `
            'fire-animation completions' | Out-Null

        if ($changeCompleted.Count -eq 1 -and $aimCompleted.Count -eq 1) {
            if ($null -eq $changeCompleted[0].Timestamp -or
                $null -eq $aimCompleted[0].Timestamp) {
                Add-Unknown 'rocket quick-aim timestamps are unavailable'
            } else {
                $aimMilliseconds =
                    ($aimCompleted[0].Timestamp - $changeCompleted[0].Timestamp).
                        TotalMilliseconds
                if ($aimMilliseconds -lt 0 -or $aimMilliseconds -gt 300) {
                    Add-Failure "rocket aim took $([math]::Round($aimMilliseconds, 3)) ms"
                }
            }
            $aimSamples = Convert-ToDouble (Get-Field $aimCompleted[0] 'aim_samples')
            $directionDot = Convert-ToDouble (
                Get-Field $aimCompleted[0] 'direction_dot'
            )
            if ($null -eq $aimSamples -or $aimSamples -lt 1 -or
                $aimSamples -gt 3) {
                Add-Failure 'rocket aim did not complete within three samples'
            }
            if ($null -eq $directionDot -or $directionDot -lt 0.995) {
                Add-Failure 'rocket aim direction dot is below 0.995'
            }
        }

        foreach ($ready in $canShootReady) {
            $sample = Convert-ToDouble (Get-Field $ready 'sample')
            if ((Get-Field $ready 'can_shoot') -ne 'true' -or
                $null -eq $sample -or $sample -lt 1) {
                Add-Failure "native CanShoot evidence is malformed at line $($ready.Line)"
            }
        }
        foreach ($reload in $reloadRequests) {
            if ((Get-Field $reload 'reload_active') -notin @('true', 'false')) {
                Add-Failure "native reload request state is malformed at line $($reload.Line)"
            }
        }
        foreach ($reload in $reloadCompletions) {
            $samples = Convert-ToDouble (Get-Field $reload 'reload_samples')
            $activeSamples = Convert-ToDouble (
                Get-Field $reload 'reload_active_samples'
            )
            $stableFalse = Convert-ToDouble (
                Get-Field $reload 'stable_false_samples'
            )
            if ($null -eq $samples -or $samples -lt 1 -or $samples -gt 60 -or
                $null -eq $activeSamples -or $activeSamples -lt 1 -or
                $null -eq $stableFalse -or $stableFalse -lt 2 -or
                (Get-Field $reload 'reload_active_observed') -ne 'true' -or
                (Get-Field $reload 'can_shoot') -ne 'true' -or
                (Get-Field $reload 'combined_state') -ne
                    'STABLE_FALSE_AND_CAN_SHOOT') {
                Add-Failure "combined native reload completion is malformed at line $($reload.Line)"
            }
        }
        foreach ($retry in $reloadRetries) {
            $sample = Convert-ToDouble (Get-Field $retry 'sample')
            $cycle = Convert-ToDouble (Get-Field $retry 'reload_cycle')
            if ((Get-Field $retry 'can_reload') -ne 'true' -or
                (Get-Field $retry 'dispatch_attempt') -ne '2' -or
                (Get-Field $retry 'reload_active') -notin @('true', 'false') -or
                $null -eq $sample -or $sample -lt 1 -or $sample -gt 60 -or
                $null -eq $cycle -or $cycle -lt 1 -or $cycle -gt 2) {
                Add-Failure "bounded reload retry is malformed at line $($retry.Line)"
            }
        }
        if ($changeObserved.Count -eq 1 -and $changeCompleted.Count -eq 1 -and
            $aimCompleted.Count -eq 1 -and $canShootReady.Count -eq 3 -and
            $triggers.Count -eq 3 -and
            $shots.Count -eq 3 -and $releases.Count -eq 3 -and
            $releaseRequests.Count -eq 3 -and
            $reloadRequests.Count -eq 2 -and
            $reloadCompletions.Count -eq 2 -and
            $fireWaits.Count -eq 3 -and $fireCompletions.Count -eq 3) {
            if (-not ($changeObserved[0].Line -lt $changeCompleted[0].Line -and
                $changeCompleted[0].Line -lt $aimCompleted[0].Line -and
                $aimCompleted[0].Line -lt $canShootReady[0].Line)) {
                Add-Failure 'launcher draw/aim/native-ready order is invalid'
            }
            for ($index = 0; $index -lt 3; $index++) {
                if (-not ($canShootReady[$index].Line -lt $shots[$index].Line -and
                    $canShootReady[$index].Line -lt $triggers[$index].Line -and
                    $shots[$index].Line -lt $fireWaits[$index].Line -and
                    $fireWaits[$index].Line -lt $fireCompletions[$index].Line -and
                    $triggers[$index].Line -lt $fireCompletions[$index].Line -and
                    $fireCompletions[$index].Line -lt
                        $releaseRequests[$index].Line -and
                    $releaseRequests[$index].Line -lt $releases[$index].Line)) {
                    Add-Failure "native rocket shot $($index + 1) order is invalid"
                }
                if ((Get-Field $releaseRequests[$index] 'reason') -ne
                    'native_rocket_fire_animation_completed' -or
                    (Get-Field $releases[$index] 'shooting') -ne 'false') {
                    Add-Failure "rocket shot $($index + 1) release was not verified after its animation"
                }
                $barrier = [Math]::Max(
                    $fireCompletions[$index].Line,
                    $releases[$index].Line
                )
                if ($index -lt 2) {
                    if (-not ($barrier -lt $reloadRequests[$index].Line -and
                        $reloadRequests[$index].Line -lt
                            $reloadCompletions[$index].Line -and
                        $reloadCompletions[$index].Line -lt
                            $canShootReady[$index + 1].Line)) {
                        Add-Failure "shot $($index + 1) combined reload/readiness order is invalid"
                    }
                    $cycleRetries = @($reloadRetries | Where-Object {
                        (Get-Field $_ 'reload_cycle') -eq [string]($index + 1)
                    })
                    if ($cycleRetries.Count -gt 1) {
                        Add-Failure "reload cycle $($index + 1) retried more than once"
                    } elseif ($cycleRetries.Count -eq 1 -and
                        -not ($reloadRequests[$index].Line -lt
                            $cycleRetries[0].Line -and
                            $cycleRetries[0].Line -lt
                            $reloadCompletions[$index].Line)) {
                        Add-Failure "reload cycle $($index + 1) retry order is invalid"
                    }
                } elseif ($barrier -ge $rocketTerminal.Line) {
                    Add-Failure 'third shot did not finish before the rocket terminal'
                }
            }
        }

        $rocketReady = @($records | Where-Object {
            $_.Line -lt $rocketStart.Line -and
            (Get-Field $_ 'event') -eq 'weapon_ready' -and
            (Get-Field $_ 'identity') -eq
                'EPalWeaponType::MissileLauncher(14)'
        } | Sort-Object Line | Select-Object -Last 1)
        if ($rocketReady.Count -eq 0) {
            Add-Failure 'rocket start lacks a preceding exact launcher-ready event'
        } else {
            $ready = $rocketReady[0]
            if ((Get-Field $ready 'weapon_address') -ne $launcherAddress -or
                (Get-Field $ready 'generator_reference_address') -ne
                    $launcherAddress -or
                (Get-Field $ready 'shooter_reference_address') -ne
                    $launcherAddress) {
                Add-Failure 'launcher-ready references do not match burst address'
            }
            $generationCount = Convert-ToDouble (
                Get-Field $ready 'generation_requests'
            )
            if ($generationCount -ne 1 -or
                (Get-Field $ready 'change_requests') -ne '0' -or
                (Get-Field $ready 'equip_requests') -ne '0' -or
                (Get-Field $ready 'readiness_path') -ne
                    'GENERATED_AND_EQUIPPED') {
                Add-Failure 'launcher was not generated/auto-equipped exactly once'
            }
        }

        $nextRocket = @($rocketStarts | Where-Object {
            $_.Line -gt $rocketTerminal.Line
        } | Sort-Object Line | Select-Object -First 1)
        $windowEnd = $physicalLines.Count + 1
        if ($nextRocket.Count -gt 0) {
            $windowEnd = $nextRocket[0].Line
        }
        $restoreWindow = @($records | Where-Object {
            $_.Line -gt $rocketTerminal.Line -and $_.Line -lt $windowEnd
        })
        $cooldowns = @($restoreWindow | Where-Object {
            (Get-Field $_ 'event') -eq 'weapon_cooldown_started' -and
            (Get-Field $_ 'weapon') -eq 'MISSILE_LAUNCHER'
        })
        $assaultReady = @($restoreWindow | Where-Object {
            (Get-Field $_ 'event') -eq 'weapon_ready' -and
            (Get-Field $_ 'identity') -eq
                'EPalWeaponType::AssaultRifle(3)'
        })
        $assaultAnimations = @($restoreWindow | Where-Object {
            (Get-Field $_ 'event') -eq
                'assault_restore_animation_completed'
        })
        if (Assert-ExactCount $cooldowns 1 'rocket cooldown') {
            if ((Get-Field $cooldowns[0] 'cooldown_seconds') -ne '10' -or
                (Get-Field $cooldowns[0] 'reason') -ne
                    'ROCKET_TRIPLE_BURST_COMPLETED') {
                Add-Failure 'rocket cooldown is not the completed 10-second guard'
            }
        }
        if (Assert-ExactCount $assaultReady 1 'assault-rifle restoration') {
            if ((Get-Field $assaultReady[0] 'generation_requests') -ne '1' -or
                (Get-Field $assaultReady[0] 'change_requests') -ne '0' -or
                (Get-Field $assaultReady[0] 'equip_requests') -ne '0' -or
                (Get-Field $assaultReady[0] 'readiness_path') -ne
                    'GENERATED_AND_EQUIPPED') {
                Add-Failure 'assault rifle was not generated/auto-restored exactly once'
            }
        }
        if (Assert-ExactCount $assaultAnimations 1 `
            'assault-rifle draw completion') {
            if ($assaultReady.Count -eq 1 -and
                $assaultAnimations[0].Line -le $assaultReady[0].Line) {
                Add-Failure 'assault draw completion preceded rifle readiness'
            }
        }
        $script:RocketShotRecords = @($shots | Sort-Object Line)
    }
}

# Dodge/grenade log evidence: exact Zoe, writable AddHP delta, both 50% branches.
$dodgeStarts = @(Get-Events 'dodge_counter_started')
if ($dodgeStarts.Count -eq 0) {
    Add-Unknown 'dodge counter startup evidence is absent'
} else {
    $dodgeStart = $dodgeStarts[-1]
    $damageBoundaries = Get-Field $dodgeStart 'damage_boundaries'
    $damageBoundaryMode = Get-Field $dodgeStart 'damage_boundary_mode'
    if ((Get-Field $dodgeStart 'chance') -ne '0.5' -or
        (Get-Field $dodgeStart 'damage_boundary_count') -ne '1' -or
        $damageBoundaries -notlike
            '*PalCharacterParameterComponent:AddHP*' -or
        (Get-Field $dodgeStart 'damage_transport') -ne
            'WRITABLE_FIXED_POINT64_DELTA' -or
        (Get-Field $dodgeStart 'functional_damage_counter_enabled') -ne
            'true' -or
        $damageBoundaryMode -notin @(
            'PROOF_THEN_FUNCTIONAL',
            'FUNCTIONAL_BEFORE_ONLY'
        )) {
        Add-Failure 'dodge counter startup contract differs from the writable AddHP boundary'
    }
}

$dodgeScopeStart = if ($dodgeStarts.Count -gt 0) {
    $dodgeStarts[-1].Line
} else {
    0
}
$boundaryProofs = @(Get-Events 'damage_process_boundary_proven' |
    Where-Object { $_.Line -gt $dodgeScopeStart })
if ($dodgeStarts.Count -gt 0 -and
    (Get-Field $dodgeStarts[-1] 'damage_boundary_mode') -eq
        'PROOF_THEN_FUNCTIONAL') {
    if ($boundaryProofs.Count -eq 0) {
        Add-Unknown 'no read-only damage boundary proof was observed'
    } elseif ($boundaryProofs.Count -gt 1) {
        Add-Failure "read-only damage boundary proof expected=1 actual=$($boundaryProofs.Count)"
    } else {
        $proof = $boundaryProofs[0]
        $proofDelta = Convert-ToDouble (Get-Field $proof 'hp_delta')
        $expectedHpLoss = Convert-ToDouble (
            Get-Field $proof 'expected_hp_loss'
        )
        $proofPlusHp = Convert-ToDouble (Get-Field $proof 'plus_hp')
        if ((Get-Field $proof 'proof_hit_read_only') -ne 'true' -or
            (Get-Field $proof 'functional_from_next_hit') -ne 'true' -or
            (Get-Field $proof 'payload_unchanged') -ne 'true' -or
            (Get-Field $proof 'exact_hp_delta_match') -ne 'true' -or
            (Get-Field $proof 'route') -ne
                'PAL_CHARACTER_PARAMETER_COMPONENT_ADD_HP' -or
            $null -eq $proofDelta -or $proofDelta -le 0 -or
            $null -eq $expectedHpLoss -or $expectedHpLoss -ne $proofDelta -or
            $null -eq $proofPlusHp -or $proofPlusHp -ne -$proofDelta) {
            Add-Failure 'temporary AddHP boundary proof is malformed'
        }
    }
} elseif ($boundaryProofs.Count -ne 0) {
    Add-Failure 'final functional build still emitted a temporary proof event'
}
$zoeDefenders = @(Get-Events 'dodge_damage_defender_observed' | Where-Object {
    $_.Line -gt $dodgeScopeStart -and
    (Get-Field $_ 'matches_zoe') -eq 'true' -and
    (Get-Field $_ 'defender_address') -eq (Get-Field $_ 'zoe_address') -and
    (Get-Field $_ 'damage_route') -eq
        'PAL_CHARACTER_PARAMETER_COMPONENT_ADD_HP' -and
    (Get-Field $_ 'transport') -eq 'FIXED_POINT64_ADD_HP'
})
if ($zoeDefenders.Count -eq 0) {
    Add-Unknown 'no exact deployed-Zoe damage callback was observed'
}

$decisions = @(Get-Events 'dodge_counter_decision' | Where-Object {
    $_.Line -gt $dodgeScopeStart
})
if ($decisions.Count -eq 0) {
    Add-Unknown 'no 50% dodge decision was observed'
} else {
    foreach ($decision in $decisions) {
        $sample = Convert-ToDouble (Get-Field $decision 'random_sample')
        $dodge = Get-Field $decision 'dodge'
        $incomingHpLoss = Convert-ToDouble (
            Get-Field $decision 'incoming_hp_loss'
        )
        $incomingPlusHp = Convert-ToDouble (
            Get-Field $decision 'incoming_plus_hp'
        )
        if ((Get-Field $decision 'chance') -ne '0.5' -or
            (Get-Field $decision 'matches_zoe') -ne 'true' -or
            (Get-Field $decision 'defender_address') -ne
                (Get-Field $decision 'zoe_address') -or
            (Get-Field $decision 'route') -ne
                'PAL_CHARACTER_PARAMETER_COMPONENT_ADD_HP' -or
            (Get-Field $decision 'transport') -ne
                'FIXED_POINT64_ADD_HP') {
            Add-Failure "malformed exact-Zoe dodge decision at line $($decision.Line)"
        }
        if ($boundaryProofs.Count -eq 1 -and
            $decision.Line -le $boundaryProofs[0].Line) {
            Add-Failure "functional decision preceded the read-only boundary proof at line $($decision.Line)"
        }
        if ($null -eq $sample -or $sample -lt 0 -or $sample -ge 1 -or
            ($sample -lt 0.5 -and $dodge -ne 'true') -or
            ($sample -ge 0.5 -and $dodge -ne 'false')) {
            Add-Failure "50% decision does not match sample at line $($decision.Line)"
        }
        if ($null -eq $incomingHpLoss -or $incomingHpLoss -le 0 -or
            $null -eq $incomingPlusHp -or
            $incomingPlusHp -ne -$incomingHpLoss) {
            Add-Failure "decision lacks a real incoming hit at line $($decision.Line)"
        }
    }
    $falseDecisions = @($decisions | Where-Object {
        (Get-Field $_ 'dodge') -eq 'false'
    })
    $trueDecisions = @($decisions | Where-Object {
        (Get-Field $_ 'dodge') -eq 'true'
    })
    if ($falseDecisions.Count -eq 0) {
        Add-Unknown 'no dodge=false sample was captured'
    }
    if ($trueDecisions.Count -eq 0) {
        Add-Unknown 'no dodge=true sample was captured'
    } else {
        $selectedDecision = $trueDecisions[0]
        $attempt = Get-Field $selectedDecision 'attempt'
        $rollEvents = @(Get-Events 'dodge_roll_active_before_damage_zero' |
            Where-Object { (Get-Field $_ 'attempt') -eq $attempt })
        $zeroEvents = @(Get-Events 'dodge_damage_zeroed_before_return' |
            Where-Object { (Get-Field $_ 'attempt') -eq $attempt })
        $grenadeEvents = @(Get-Events 'dodge_grenade_spawned_and_moving' |
            Where-Object { (Get-Field $_ 'attempt') -eq $attempt })
        $triggerEvents = @($records | Where-Object {
            (Get-Field $_ 'attempt') -eq $attempt -and
            (Get-Field $_ 'event') -in @(
                'dodge_counter_triggered', 'dodge_counter_retriggered'
            )
        })
        if ((Assert-ExactCount $rollEvents 1 'pre-zero roll evidence') -and
            (Assert-ExactCount $zeroEvents 1 'damage-zero readback') -and
            (Assert-ExactCount $grenadeEvents 1 'moving grenade evidence') -and
            (Assert-ExactCount $triggerEvents 1 'dodge trigger result')) {
            $roll = $rollEvents[0]
            $zero = $zeroEvents[0]
            $grenade = $grenadeEvents[0]
            $trigger = $triggerEvents[0]
            if (-not ($selectedDecision.Line -lt $roll.Line -and
                $roll.Line -lt $zero.Line -and
                $zero.Line -lt $grenade.Line -and
                $grenade.Line -lt $trigger.Line)) {
                Add-Failure 'dodge log order is not decision -> roll -> zero -> grenade'
            }
            $actionId = Get-Field $roll 'action_id'
            if ((Get-Field $roll 'roll_active') -ne 'true' -or
                (Get-Field $roll 'roll_observation_code') -ne
                    'dodge_roll_active_observed' -or
                (Get-Field $roll 'rolling_action') -ne '14') {
                Add-Failure 'rolling action 14 was not active before damage zero'
            }
            if ((Get-Field $zero 'action_id') -ne $actionId -or
                (Get-Field $zero 'set_readback_verified') -ne 'true' -or
                (Get-Field $zero 'damage_transport') -ne
                    'FIXED_POINT64_ADD_HP' -or
                (Get-Field $zero 'hp_delta_after') -ne '0' -or
                (Get-Field $zero 'plus_hp_after') -ne '0') {
                Add-Failure 'pending AddHP delta was not read back as zero before return'
            }
            $grenadeSpeed = Convert-ToDouble (
                Get-Field $grenade 'grenade_speed'
            )
            if ((Get-Field $grenade 'action_id') -ne $actionId -or
                (Get-Field $grenade 'roll_active_before_spawn') -ne 'true' -or
                (Get-Field $grenade 'roll_observation_code') -ne
                    'dodge_roll_active_observed' -or
                -not (Test-UsableAddress (Get-Field $grenade 'grenade_address')) -or
                $null -eq $grenadeSpeed -or $grenadeSpeed -le 1) {
                Add-Failure 'grenade was not observed moving during the roll'
            }
            if ((Get-Field $trigger 'action_id') -ne $actionId -or
                (Get-Field $trigger 'damage_ignored') -ne 'true' -or
                (Get-Field $trigger 'grenade_spawned') -ne 'true') {
                Add-Failure 'dodge trigger result lacks zero-damage/grenade success'
            }
            $terminals = @(Get-Events 'dodge_counter_terminal' | Where-Object {
                $_.Line -gt $trigger.Line -and
                (Get-Field $_ 'action_id') -eq $actionId -and
                (Get-Field $_ 'terminal') -eq 'COMPLETED'
            })
            if ($terminals.Count -eq 0) {
                Add-Unknown 'the evidenced roll has no completed terminal event'
            }
            $script:DodgeDecisionRecord = $selectedDecision
            $script:DodgeRollRecord = $roll
            $script:DodgeGrenadeRecord = $grenade
        }
    }
}

# Video evidence is mandatory for PASS. The manifest records a completed visual
# review and binds it to the actual clip by SHA-256 and log-clock timestamps.
$manifest = $null
$manifestPath = $null
if ([string]::IsNullOrWhiteSpace($VideoManifestPath)) {
    Add-Unknown 'video evidence manifest was not supplied'
} elseif (-not (Test-Path -LiteralPath $VideoManifestPath -PathType Leaf)) {
    Add-Unknown "video evidence manifest is absent: $VideoManifestPath"
} else {
    $manifestPath = (Resolve-Path -LiteralPath $VideoManifestPath).Path
    try {
        $manifest = [System.IO.File]::ReadAllText($manifestPath) |
            ConvertFrom-Json
    } catch {
        Add-Failure "video evidence manifest is invalid JSON: $($_.Exception.Message)"
    }
}

if ($null -ne $manifest) {
    if ((Get-JsonValue $manifest 'schema') -ne
        'ZSF_P2_COMBAT_VIDEO_EVIDENCE_V1') {
        Add-Failure 'video manifest schema is not ZSF_P2_COMBAT_VIDEO_EVIDENCE_V1'
    }
    $isFixture = (Get-JsonValue $manifest 'fixture') -eq $true
    if ($FixtureMode -and -not $isFixture) {
        Add-Failure 'FixtureMode requires fixture=true in the manifest'
    }
    if (-not $FixtureMode -and $isFixture) {
        Add-Failure 'fixture video evidence cannot validate a live run'
    }
    if ((Get-JsonValue $manifest 'review_status') -ne 'PERFORMED' -or
        [string]::IsNullOrWhiteSpace(
            [string](Get-JsonValue $manifest 'reviewer')
        )) {
        Add-Failure 'video manifest lacks an explicit performed visual review'
    }

    if (-not $FixtureMode) {
        $videoPathValue = [string](Get-JsonValue $manifest 'video_path')
        $resolvedVideo = $null
        if ([string]::IsNullOrWhiteSpace($videoPathValue)) {
            Add-Unknown 'video_path is absent from the evidence manifest'
        } else {
            if ([IO.Path]::IsPathRooted($videoPathValue)) {
                $candidateVideo = $videoPathValue
            } else {
                $candidateVideo = Join-Path (
                    Split-Path -Parent $manifestPath
                ) $videoPathValue
            }
            if (-not (Test-Path -LiteralPath $candidateVideo -PathType Leaf)) {
                Add-Unknown "video file is absent: $candidateVideo"
            } else {
                $resolvedVideo = (Resolve-Path -LiteralPath $candidateVideo).Path
                $videoItem = Get-Item -LiteralPath $resolvedVideo
                if ($videoItem.Length -le 0) {
                    Add-Failure 'video file is empty'
                }
                $expectedHash = [string](
                    Get-JsonValue $manifest 'video_sha256'
                )
                if ($expectedHash -notmatch '^[A-Fa-f0-9]{64}$') {
                    Add-Failure 'video_sha256 is absent or malformed'
                } else {
                    $actualHash = (Get-FileHash -LiteralPath $resolvedVideo `
                        -Algorithm SHA256).Hash
                    if ($actualHash -ne $expectedHash.ToUpperInvariant()) {
                        Add-Failure 'video SHA-256 does not match the manifest'
                    }
                }
            }
        }
    }

    $rocketVisual = Get-JsonValue $manifest 'rocket'
    if ($null -eq $rocketVisual) {
        Add-Failure 'video manifest has no rocket observation'
    } else {
        $weaponSequence = @(
            Get-JsonValue $rocketVisual 'weapon_sequence'
        )
        if (($weaponSequence -join ',') -ne
            'ASSAULT_RIFLE,MISSILE_LAUNCHER,ASSAULT_RIFLE') {
            Add-Failure 'visual weapon sequence is not AR -> RL -> AR'
        }
        if ((Convert-ToDouble (
            Get-JsonValue $rocketVisual 'launcher_switch_count'
        )) -ne 1 -or (Convert-ToDouble (
            Get-JsonValue $rocketVisual 'launcher_draw_count'
        )) -ne 1) {
            Add-Failure 'video does not show exactly one launcher switch/draw'
        }
        Require-VisualTrue $rocketVisual 'same_launcher_visible' `
            'all three shots use the same launcher'
        Require-VisualTrue $rocketVisual 'enemy_aim_visible' `
            'enemy aim visibly precedes firing'
        Require-VisualTrue $rocketVisual 'projectiles_in_sync' `
            'projectiles match firing animations'
        Require-VisualTrue $rocketVisual 'assault_restore_visible' `
            'assault rifle restore is visible'
        Require-VisualFalse $rocketVisual 'backwards_fire' `
            'no backwards fire'
        Require-VisualFalse $rocketVisual 'stall_or_freeze' `
            'no rocket stall or freeze'
        if ((Get-JsonValue $rocketVisual 'natural_motion') -ne 'PASS') {
            Add-Failure 'rocket motion was not explicitly reviewed as natural'
        }

        $switchStart = Convert-ToDouble (
            Get-JsonValue $rocketVisual 'launcher_switch_start_s'
        )
        $launcherReady = Convert-ToDouble (
            Get-JsonValue $rocketVisual 'launcher_ready_s'
        )
        $aimStart = Convert-ToDouble (
            Get-JsonValue $rocketVisual 'aim_start_s'
        )
        $aimLocked = Convert-ToDouble (
            Get-JsonValue $rocketVisual 'aim_locked_s'
        )
        $restoreStart = Convert-ToDouble (
            Get-JsonValue $rocketVisual 'assault_restore_start_s'
        )
        $assaultReadyTime = Convert-ToDouble (
            Get-JsonValue $rocketVisual 'assault_ready_s'
        )
        $shotTimes = @(
            Get-JsonValue $rocketVisual 'shot_times_s'
        )
        $fireTimes = @(
            Get-JsonValue $rocketVisual 'fire_animation_times_s'
        )
        if ($shotTimes.Count -ne 3 -or $fireTimes.Count -ne 3) {
            Add-Failure 'video must mark exactly three shots and fire animations'
        } else {
            $shotNumbers = @($shotTimes | ForEach-Object {
                Convert-ToDouble $_
            })
            $fireNumbers = @($fireTimes | ForEach-Object {
                Convert-ToDouble $_
            })
            if ($shotNumbers -contains $null -or $fireNumbers -contains $null) {
                Add-Failure 'rocket video timestamps are malformed'
            } else {
                for ($i = 0; $i -lt 3; $i++) {
                    if ([math]::Abs($shotNumbers[$i] - $fireNumbers[$i]) -gt
                        0.15) {
                        Add-Failure "shot $($i + 1) is visually out of sync with its firing animation"
                    }
                }
                if (-not ($shotNumbers[0] -lt $shotNumbers[1] -and
                    $shotNumbers[1] -lt $shotNumbers[2])) {
                    Add-Failure 'visual rocket shot timestamps are not increasing'
                }
            }
        }
        if ($null -in @(
            $switchStart, $launcherReady, $aimStart, $aimLocked,
            $restoreStart, $assaultReadyTime
        )) {
            Add-Failure 'rocket sequence timestamps are incomplete'
        } elseif ($shotTimes.Count -eq 3) {
            $firstShot = Convert-ToDouble $shotTimes[0]
            $lastShot = Convert-ToDouble $shotTimes[2]
            if (-not ($switchStart -le $launcherReady -and
                $launcherReady -le $aimStart -and
                $aimStart -le $aimLocked -and
                $aimLocked -le $firstShot -and
                $lastShot -le $restoreStart -and
                $restoreStart -le $assaultReadyTime)) {
                Add-Failure 'visual rocket/restore timestamps violate the required order'
            }
            if (($aimLocked - $aimStart) -gt 0.3 -or
                ($aimLocked - $aimStart) -lt 0) {
                Add-Failure 'visual enemy aim exceeds 300 ms'
            }
        }
    }

    $dodgeVisual = Get-JsonValue $manifest 'dodge'
    if ($null -eq $dodgeVisual) {
        Add-Failure 'video manifest has no dodge/grenade observation'
    } else {
        foreach ($requirement in @(
            @('zoe_identifiable', 'the hit actor is visibly Zoe'),
            @('incoming_hit_visible', 'an incoming hit is visible'),
            @('damage_prevented_visible', 'the selected hit is visibly prevented'),
            @('roll_visible', 'the pre-hit roll is visible'),
            @('grenade_visible', 'the counter grenade is visible'),
            @('grenade_travels', 'the grenade visibly travels'),
            @('normal_combat_resumed', 'normal combat visibly resumes')
        )) {
            Require-VisualTrue $dodgeVisual $requirement[0] $requirement[1]
        }
        Require-VisualFalse $dodgeVisual 'stall_or_freeze' `
            'no dodge/grenade stall or freeze'
        if ((Get-JsonValue $dodgeVisual 'natural_motion') -ne 'PASS') {
            Add-Failure 'dodge/grenade motion was not reviewed as natural'
        }
        $incomingHit = Convert-ToDouble (
            Get-JsonValue $dodgeVisual 'incoming_hit_s'
        )
        $rollStart = Convert-ToDouble (
            Get-JsonValue $dodgeVisual 'roll_start_s'
        )
        $damageResolution = Convert-ToDouble (
            Get-JsonValue $dodgeVisual 'damage_resolution_s'
        )
        $grenadeSpawn = Convert-ToDouble (
            Get-JsonValue $dodgeVisual 'grenade_spawn_s'
        )
        $grenadeFlightStart = Convert-ToDouble (
            Get-JsonValue $dodgeVisual 'grenade_flight_start_s'
        )
        $grenadeFlightEnd = Convert-ToDouble (
            Get-JsonValue $dodgeVisual 'grenade_flight_end_s'
        )
        $rollEnd = Convert-ToDouble (
            Get-JsonValue $dodgeVisual 'roll_end_s'
        )
        if ($null -in @(
            $incomingHit, $rollStart, $damageResolution, $grenadeSpawn,
            $grenadeFlightStart, $grenadeFlightEnd, $rollEnd
        )) {
            Add-Failure 'dodge/grenade video timestamps are incomplete'
        } elseif (-not ($rollStart -le $damageResolution -and
            $rollStart -le $grenadeSpawn -and
            $grenadeSpawn -le $rollEnd -and
            $grenadeSpawn -le $grenadeFlightStart -and
            $grenadeFlightStart -lt $grenadeFlightEnd -and
            $incomingHit -le $damageResolution)) {
            Add-Failure 'visual dodge/grenade timestamps violate pre-hit/in-roll order'
        }
    }

    $clockText = [string](Get-JsonValue $manifest 'log_clock_at_video_zero')
    $videoZero = [datetime]::MinValue
    $clockParsed = [datetime]::TryParse(
        $clockText,
        [Globalization.CultureInfo]::InvariantCulture,
        [Globalization.DateTimeStyles]::AllowWhiteSpaces,
        [ref]$videoZero
    )
    if (-not $clockParsed) {
        Add-Failure 'log_clock_at_video_zero is absent or malformed'
    } else {
        if ($script:RocketShotRecords.Count -eq 3 -and
            $null -ne $rocketVisual) {
            $videoShotTimes = @(
                Get-JsonValue $rocketVisual 'shot_times_s'
            )
            if ($videoShotTimes.Count -eq 3) {
                for ($i = 0; $i -lt 3; $i++) {
                    $seconds = Convert-ToDouble $videoShotTimes[$i]
                    if ($null -ne $seconds) {
                        $expected = $videoZero.AddSeconds($seconds)
                        $delta = Get-TimeDeltaSeconds $expected `
                            $script:RocketShotRecords[$i]
                        if ($null -eq $delta) {
                            Add-Unknown "shot $($i + 1) log/video timestamp cannot be correlated"
                        } elseif ($delta -gt $CorrelationToleranceSeconds) {
                            Add-Failure "shot $($i + 1) log/video delta=$([math]::Round($delta, 3))s"
                        }
                    }
                }
            }
        }
        if ($null -ne $script:DodgeDecisionRecord -and
            $null -ne $dodgeVisual) {
            foreach ($correlation in @(
                @('incoming_hit_s', $script:DodgeDecisionRecord, 'incoming hit'),
                @('roll_start_s', $script:DodgeRollRecord, 'roll start'),
                @('grenade_spawn_s', $script:DodgeGrenadeRecord, 'grenade spawn')
            )) {
                $seconds = Convert-ToDouble (
                    Get-JsonValue $dodgeVisual $correlation[0]
                )
                if ($null -ne $seconds) {
                    $expected = $videoZero.AddSeconds($seconds)
                    $delta = Get-TimeDeltaSeconds $expected $correlation[1]
                    if ($null -eq $delta) {
                        Add-Unknown "$($correlation[2]) log/video timestamp cannot be correlated"
                    } elseif ($delta -gt $CorrelationToleranceSeconds) {
                        Add-Failure "$($correlation[2]) log/video delta=$([math]::Round($delta, 3))s"
                    }
                }
            }
        }
    }
}

Write-Output "P2_EVIDENCE_REPORT session_start_line=$sessionStartLine physical_lines=$($physicalLines.Count) zsf_records=$($records.Count) rocket_starts=$($rocketStarts.Count) dodge_decisions=$($decisions.Count)"
Write-Output "P2_EVIDENCE_REPORT video_manifest=$([bool]($null -ne $manifest)) fixture_mode=$([bool]$FixtureMode) correlation_tolerance_seconds=$CorrelationToleranceSeconds"

$prefix = if ($FixtureMode) {
    'P2_COMBAT_EVIDENCE_FIXTURE'
} else {
    'P2_COMBAT_EVIDENCE'
}
if ($failures.Count -gt 0) {
    Write-Output "$prefix FAIL failures=$($failures.Count) unknowns=$($unknowns.Count)"
    exit 1
}
if ($unknowns.Count -gt 0) {
    Write-Output "$prefix UNKNOWN failures=0 unknowns=$($unknowns.Count)"
    exit 2
}
Write-Output "$prefix PASS"
exit 0
