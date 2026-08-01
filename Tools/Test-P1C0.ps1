[CmdletBinding()]
param(
    [string]$LuaCompiler,
    [string]$LuaInterpreter
)

$ErrorActionPreference = 'Stop'
$sourceRoot = Split-Path -Parent $PSScriptRoot
$scriptsRoot = Join-Path $sourceRoot 'Scripts'
$testP0 = Join-Path $PSScriptRoot 'Test-P0.ps1'
$testP1A = Join-Path $PSScriptRoot 'Test-P1A.ps1'
$testP1B = Join-Path $PSScriptRoot 'Test-P1B.ps1'
$testRelease = Join-Path $PSScriptRoot 'Test-Release.ps1'
$logChecker = Join-Path $PSScriptRoot 'Test-P1C0-TriggerLog.ps1'
$failures = [System.Collections.Generic.List[string]]::new()

function Add-Failure {
    param([string]$Message)
    $failures.Add($Message)
    Write-Output "P1C0_CHECK FAIL $Message"
}

function Resolve-Tool {
    param(
        [string]$Explicit,
        [string]$EnvironmentName,
        [string]$Name,
        [string]$Purpose
    )
    if ($Explicit) {
        if (-not (Test-Path -LiteralPath $Explicit -PathType Leaf)) {
            throw "$Name was not found: $Explicit"
        }
        return (Resolve-Path -LiteralPath $Explicit).Path
    }
    $environmentValue = [System.Environment]::GetEnvironmentVariable($EnvironmentName)
    if ($environmentValue) {
        if (-not (Test-Path -LiteralPath $environmentValue -PathType Leaf)) {
            throw "$EnvironmentName points to a missing file: $environmentValue"
        }
        return (Resolve-Path -LiteralPath $environmentValue).Path
    }
    $command = Get-Command $Name -ErrorAction SilentlyContinue
    if ($null -eq $command) {
        throw "$Purpose is required. Pass its absolute path, set $EnvironmentName, or put $Name on PATH. Lua 5.4 is required."
    }
    return $command.Source
}

$LuaCompiler = Resolve-Tool -Explicit $LuaCompiler `
    -EnvironmentName 'ZSF_LUA54_LUAC' -Name 'luac' `
    -Purpose 'Lua 5.4 compiler (luac)'
if (-not $LuaInterpreter) {
    $sibling = Join-Path (Split-Path -Parent $LuaCompiler) 'lua.exe'
    if (Test-Path -LiteralPath $sibling -PathType Leaf) {
        $LuaInterpreter = $sibling
    }
}
$LuaInterpreter = Resolve-Tool -Explicit $LuaInterpreter `
    -EnvironmentName 'ZSF_LUA54_LUA' -Name 'lua' `
    -Purpose 'Lua 5.4 interpreter (lua)'

$compilerVersion = (& $LuaCompiler -v 2>&1 | Out-String).Trim()
$interpreterVersion = (& $LuaInterpreter -v 2>&1 | Out-String).Trim()
if ($compilerVersion -notmatch '^Lua 5\.4(?:\.|\s)' -or
    $interpreterVersion -notmatch '^Lua 5\.4(?:\.|\s)') {
    throw "P1C0 requires Lua 5.4.x; compiler='$compilerVersion' interpreter='$interpreterVersion'"
}
Write-Output "P1C0_CHECK PASS lua54_tools compiler='$compilerVersion' interpreter='$interpreterVersion'"

$runId = '{0}-{1}' -f $PID, [Guid]::NewGuid().ToString('N')
$testRoot = [System.IO.Path]::GetFullPath(
    (Join-Path $sourceRoot (Join-Path '.zsf-test' "p1c0-$runId"))
)
$safePrefix = [System.IO.Path]::GetFullPath($sourceRoot).TrimEnd('\') + '\'
if (-not $testRoot.StartsWith($safePrefix, [System.StringComparison]::OrdinalIgnoreCase)) {
    throw "Unsafe P1C0 test workspace: $testRoot"
}
New-Item -ItemType Directory -Path $testRoot -Force | Out-Null

$finalExit = 1
try {
    Write-Output 'P1C0_CHECK invoking=Test-P0.ps1 sequential=true'
    & $testP0 -LuaCompiler $LuaCompiler -LuaInterpreter $LuaInterpreter `
        -AllowP1BWeaponPreparation -AllowP1C0Observation
    if ($LASTEXITCODE -ne 0) { Add-Failure "P0 regression exited with $LASTEXITCODE" }
    else { Write-Output 'P1C0_CHECK PASS P0_REGRESSION' }

    Write-Output 'P1C0_CHECK invoking=Test-P1A.ps1 sequential=true'
    & $testP1A -LuaCompiler $LuaCompiler -LuaInterpreter $LuaInterpreter `
        -AllowP1BWeaponPreparation -AllowP1C0Observation `
        -SkipConcurrency -SkipReleaseAudit
    if ($LASTEXITCODE -ne 0) { Add-Failure "P1A regression exited with $LASTEXITCODE" }
    else { Write-Output 'P1C0_CHECK PASS P1A_REGRESSION' }

    Write-Output 'P1C0_CHECK invoking=Test-P1B.ps1 sequential=true'
    & $testP1B -LuaCompiler $LuaCompiler -LuaInterpreter $LuaInterpreter `
        -AllowP1C0Observation
    if ($LASTEXITCODE -ne 0) { Add-Failure "P1B regression exited with $LASTEXITCODE" }
    else { Write-Output 'P1C0_CHECK PASS P1B_REGRESSION' }

    Push-Location $scriptsRoot
    try {
        & $LuaInterpreter '.\tests\run_p1c0.lua'
        if ($LASTEXITCODE -ne 0) { Add-Failure "P1C0 mocks exited with $LASTEXITCODE" }
        else { Write-Output 'P1C0_CHECK PASS P1C0_MOCK' }
    } finally { Pop-Location }

    $luaFiles = @(Get-ChildItem -LiteralPath $scriptsRoot -File -Recurse -Filter '*.lua' | Sort-Object FullName)
    $before = $failures.Count
    foreach ($file in $luaFiles) {
        & $LuaCompiler -p $file.FullName
        if ($LASTEXITCODE -ne 0) { Add-Failure "Lua parse failed: $($file.FullName)" }
    }
    if ($failures.Count -eq $before) {
        Write-Output "P1C0_CHECK PASS lua54_parse files=$($luaFiles.Count)"
    }

    $resultModule = (Resolve-Path -LiteralPath (Join-Path $scriptsRoot 'zsf\result.lua')).Path
    $before = $failures.Count
    foreach ($file in $luaFiles) {
        $matches = @(Select-String -LiteralPath $file.FullName -Pattern '\bpcall\s*\(')
        if ($file.FullName -ne $resultModule -and $matches.Count -gt 0) {
            Add-Failure "raw protected call outside zsf/result.lua: $($file.FullName)"
        }
    }
    if ($failures.Count -eq $before) {
        Write-Output 'P1C0_CHECK PASS protected_call_ownership owner=zsf/result.lua'
    }

    $before = $failures.Count
    foreach ($file in $luaFiles) {
        $listing = & $LuaCompiler -l -p $file.FullName 2>&1
        if ($LASTEXITCODE -ne 0) {
            Add-Failure "Lua bytecode inspection failed: $($file.FullName)"
        } elseif ($listing -match '\bSETTABUP\b.*;\s*_ENV\b|\bSETGLOBAL\b') {
            Add-Failure "implicit global write instruction: $($file.FullName)"
        }
    }
    if ($failures.Count -eq $before) {
        Write-Output "P1C0_CHECK PASS single_global_root files=$($luaFiles.Count) root=ZoeSupportFireRuntimeV1"
    }

    $runtimeFiles = @(
        Get-Item -LiteralPath (Join-Path $scriptsRoot 'main.lua')
        Get-ChildItem -LiteralPath (Join-Path $scriptsRoot 'zsf') -File -Recurse -Filter '*.lua'
    )
    $forbiddenInvocations = @(
        'PullTrigger', 'ReleaseTrigger', 'SetShootingHold', 'ReloadWeapon',
        'StartAim', 'SetAiming', 'SetRequestAiming', 'SetTargetDirection',
        'SetControlRotation', 'AttackForEnemy', 'SpawnActor', 'K2_DestroyActor'
    )
    $before = $failures.Count
    foreach ($file in $runtimeFiles) {
        foreach ($method in $forbiddenInvocations) {
            $colonPattern = ':' + [regex]::Escape($method) + '\s*\('
            $methodStringPattern = '["'']' + [regex]::Escape($method) + '["'']\s*,'
            if (Select-String -LiteralPath $file.FullName -Pattern $colonPattern -Quiet -CaseSensitive) {
                Add-Failure "forbidden P1C0 method invocation '$method': $($file.FullName)"
            }
            if (Select-String -LiteralPath $file.FullName -Pattern $methodStringPattern -Quiet -CaseSensitive) {
                Add-Failure "forbidden P1C0 reflected invocation '$method': $($file.FullName)"
            }
        }
        foreach ($writePattern in @('\.R1AttackTarget\s*=', '\.TargetActor\s*=')) {
            if (Select-String -LiteralPath $file.FullName -Pattern $writePattern -Quiet) {
                Add-Failure "forbidden native target write '$writePattern': $($file.FullName)"
            }
        }
    }
    $triggerModule = Get-Content -LiteralPath (Join-Path $scriptsRoot 'zsf\combat\trigger_audit.lua') -Raw
    foreach ($path in @(
        '/Script/Pal.PalShooterComponent:PullTrigger',
        '/Script/Pal.PalShooterComponent:ReleaseTrigger',
        '/Script/Pal.PalShooterComponent:SetShootingHold',
        '/Script/Pal.PalShooterComponent:OnShootBullet',
        '/Script/Pal.PalMonsterEquipWeaponBase:ShootOneBullet'
    )) {
        if (-not $triggerModule.Contains($path)) {
            Add-Failure "missing exact reflected hook path: $path"
        }
    }
    $preparationModule = Get-Content -LiteralPath (Join-Path $scriptsRoot 'zsf\combat\weapon_preparation.lua') -Raw
    if (-not $preparationModule.Contains('ADOPT_EXISTING_ONLY_GENERATION_BLOCKED') -or
        -not $preparationModule.Contains('ADOPT_EXISTING_ONLY_EQUIP_BLOCKED')) {
        Add-Failure 'P1C0 adopt-only mutation guards are missing'
    }
    if ($failures.Count -eq $before) {
        Write-Output "P1C0_CHECK PASS zero_gameplay_mutation forbidden_invocations=$($forbiddenInvocations.Count) target_writes=2 exact_hook_paths=5"
    }

    $mainLines = @(Get-Content -LiteralPath (Join-Path $scriptsRoot 'main.lua')).Count
    if ($mainLines -gt 150) { Add-Failure "main.lua has $mainLines lines" }
    else { Write-Output "P1C0_CHECK PASS bootstrap_guardrail main_lines=$mainLines" }

    $parseErrors = [System.Collections.Generic.List[string]]::new()
    foreach ($file in Get-ChildItem -LiteralPath $PSScriptRoot -File -Filter '*.ps1') {
        $errors = $null
        [System.Management.Automation.Language.Parser]::ParseFile(
            $file.FullName, [ref]$null, [ref]$errors
        ) | Out-Null
        foreach ($errorRecord in @($errors)) {
            $parseErrors.Add("$($file.Name): $errorRecord")
        }
    }
    if ($parseErrors.Count -gt 0) {
        foreach ($parseError in $parseErrors) { Add-Failure $parseError }
    } else { Write-Output 'P1C0_CHECK PASS powershell_ast' }

    $fixture = @(
        'ZSF|level=INFO|event=capability_report|mandatory_ready=true',
        'ZSF|level=INFO|event=runtime_started|aim_control_enabled=false|combat_control_enabled=false|combat_observation_enabled=true|gameplay_enabled=false|gameplay_scope=OBSERVATION_ONLY|movement_control_enabled=false|native_ai_suppression_enabled=false|reload_control_enabled=false|runtime_mode=P1C0_TRIGGER_OWNERSHIP_AUDIT|trigger_audit_enabled=true|weapon_equip_enabled=false|weapon_fire_enabled=false|weapon_generation_enabled=false|weapon_preparation_enabled=true|weapon_preparation_policy=ADOPT_EXISTING_ONLY',
        'ZSF|level=INFO|event=combat_observer_started',
        'ZSF|level=INFO|event=trigger_audit_started|registered_shot_paths=2|registered_trigger_paths=3',
        'ZSF|level=INFO|event=registration_tracked|key=p1c0_pal_shooter_pull_trigger|kind=hook',
        'ZSF|level=INFO|event=registration_tracked|key=p1c0_pal_shooter_release_trigger|kind=hook',
        'ZSF|level=INFO|event=registration_tracked|key=p1c0_pal_shooter_set_hold|kind=hook',
        'ZSF|level=INFO|event=registration_tracked|key=p1c0_pal_shooter_on_shoot_bullet|kind=hook',
        'ZSF|level=INFO|event=registration_tracked|key=p1c0_monster_weapon_shoot_one_bullet|kind=hook',
        'ZSF|level=INFO|event=weapon_ready|change_requests=0|equip_requests=0|generation_requests=0|readiness_path=ADOPTED_EXISTING|weapon_address=9301',
        'ZSF|level=INFO|event=fire_audit_state_transition|to=QUIET_BASELINE',
        'ZSF|level=INFO|event=target_safety_verdict|active=true|dead=false|enemy=true|friend=false|verdict=ALLOW',
        'ZSF|level=INFO|event=target_selected|target_address=9101|target_epoch=1',
        'ZSF|level=INFO|event=trigger_entry_observed|method_path=/Script/Pal.PalShooterComponent:PullTrigger|origin=native_external',
        'ZSF|level=INFO|event=native_fire_episode_completed|countable_shot_route=PalShooterComponent.OnShootBullet|false_stop_samples=2|fire_episode_id=1|first_shot_clock=100.000|last_shot_clock=108.000|matching_trigger_entries=1|observed_shots=4|stop_reason=TARGET_DEAD|target_address=9101|target_epoch=1',
        'ZSF|level=INFO|event=trigger_ownership_result|ownership_result=NATIVE_AI_TRIGGER_OWNER_CONFIRMED',
        'ZSF|level=INFO|event=target_safety_verdict|active=true|dead=false|enemy=true|friend=false|verdict=ALLOW',
        'ZSF|level=INFO|event=target_selected|target_address=9102|target_epoch=2',
        'ZSF|level=INFO|event=trigger_entry_observed|method_path=/Script/Pal.PalShooterComponent:PullTrigger|origin=native_external',
        'ZSF|level=INFO|event=native_fire_episode_completed|countable_shot_route=PalShooterComponent.OnShootBullet|false_stop_samples=2|fire_episode_id=2|first_shot_clock=200.000|last_shot_clock=208.000|matching_trigger_entries=1|observed_shots=3|stop_reason=ZOE_RECALLED|target_address=9102|target_epoch=2',
        'ZSF|level=INFO|event=trigger_ownership_result|ownership_result=NATIVE_AI_TRIGGER_OWNER_CONFIRMED|recall_stop_episodes=1|target_dead_stop_episodes=1',
        'ZSF|level=INFO|event=runtime_status|approved_weapon_mutation_count=0|gameplay_mutation_count=0|post_stop_shot_violations=0|unexpected_gameplay_mutation_count=0|unrelated_trigger_events_ignored=3'
    )
    $passLog = Join-Path $testRoot 'p1c0-pass.log'
    [System.IO.File]::WriteAllLines($passLog, $fixture)
    $passOutput = @(& $logChecker -LogPath $passLog `
        -SequenceStatus PERFORMED -ManualGameplayObservation PASS)
    if ($LASTEXITCODE -ne 0 -or ($passOutput -join "`n") -notmatch 'RESULT=PASS') {
        Write-Output ($passOutput -join "`n")
        Add-Failure 'P1C0 log checker rejected passing fixture'
    }
    $failLog = Join-Path $testRoot 'p1c0-fail.log'
    [System.IO.File]::WriteAllLines($failLog, @($fixture) +
        'ZSF|level=ERROR|event=gameplay_mutation|operation=PullTrigger')
    $failOutput = @(& $logChecker -LogPath $failLog `
        -SequenceStatus PERFORMED -ManualGameplayObservation PASS)
    if ($LASTEXITCODE -ne 1 -or ($failOutput -join "`n") -notmatch 'RESULT=FAIL') {
        Add-Failure 'P1C0 log checker accepted mutation fixture'
    }
    $unknownLog = Join-Path $testRoot 'p1c0-unknown.log'
    [System.IO.File]::WriteAllLines($unknownLog, $fixture[0..10])
    $unknownOutput = @(& $logChecker -LogPath $unknownLog)
    if ($LASTEXITCODE -ne 2 -or ($unknownOutput -join "`n") -notmatch 'RESULT=UNKNOWN') {
        Write-Output ($unknownOutput -join "`n")
        Add-Failure 'P1C0 log checker did not preserve UNKNOWN'
    }

    function Set-EpisodeTiming {
        param(
            [string[]]$Lines,
            [string]$StopReason,
            [AllowNull()][object]$FirstClock,
            [AllowNull()][object]$LastClock,
            [AllowNull()][object]$ObservedShots
        )
        return @($Lines | ForEach-Object {
            $line = $_
            if ($line -like '*event=native_fire_episode_completed*' -and
                $line -like "*stop_reason=$StopReason*") {
                if ($null -eq $FirstClock) {
                    $line = $line -replace '\|first_shot_clock=[^|]*', ''
                } else {
                    $line = $line -replace 'first_shot_clock=[^|]*', "first_shot_clock=$FirstClock"
                }
                if ($null -eq $LastClock) {
                    $line = $line -replace '\|last_shot_clock=[^|]*', ''
                } else {
                    $line = $line -replace 'last_shot_clock=[^|]*', "last_shot_clock=$LastClock"
                }
                if ($null -ne $ObservedShots) {
                    $line = $line -replace 'observed_shots=[^|]*', "observed_shots=$ObservedShots"
                }
            }
            $line
        })
    }

    function Invoke-DurationCase {
        param(
            [string]$Name,
            [string[]]$Lines,
            [int]$ExpectedExit,
            [string]$ExpectedResult,
            [string]$ExpectedEvidence
        )
        $path = Join-Path $testRoot "duration-$Name.log"
        [System.IO.File]::WriteAllLines($path, $Lines)
        $output = @(& $logChecker -LogPath $path `
            -SequenceStatus PERFORMED -ManualGameplayObservation PASS)
        $exitCode = $LASTEXITCODE
        $joined = $output -join "`n"
        if ($exitCode -ne $ExpectedExit -or
            $joined -notmatch [regex]::Escape("RESULT=$ExpectedResult") -or
            ($ExpectedEvidence -and $joined -notmatch $ExpectedEvidence)) {
            Write-Output $joined
            Add-Failure "duration checker case '$Name' exit=$exitCode expected=$ExpectedExit"
        } else {
            Write-Output "P1C0_CHECK PASS duration_checker_case=$Name result=$ExpectedResult"
        }
    }

    $duration7999 = Set-EpisodeTiming $fixture 'TARGET_DEAD' '100.000' '107.999' $null
    Invoke-DurationCase '7_999_fail' $duration7999 1 'FAIL' 'native_fire_span_seconds=7\.999'

    Invoke-DurationCase '8_000_pass' $fixture 0 'PASS' 'native_fire_span_seconds=8\.000'

    $durationOver = Set-EpisodeTiming $fixture 'TARGET_DEAD' '100.000' '109.250' $null
    $durationOver = Set-EpisodeTiming $durationOver 'ZOE_RECALLED' '200.000' '210.500' $null
    Invoke-DurationCase 'over_8_pass' $durationOver 0 'PASS' 'native_fire_span_seconds=10\.500'

    $missingClock = Set-EpisodeTiming $fixture 'ZOE_RECALLED' $null '208.000' $null
    Invoke-DurationCase 'missing_clock_unknown' $missingClock 2 'UNKNOWN' 'duration_result=UNKNOWN'

    $recallShort = Set-EpisodeTiming $fixture 'ZOE_RECALLED' '200.000' '207.500' $null
    Invoke-DurationCase 'death_pass_recall_fail' $recallShort 1 'FAIL' 'no qualifying ZOE_RECALLED episode'

    $deathShort = Set-EpisodeTiming $fixture 'TARGET_DEAD' '100.000' '107.500' $null
    Invoke-DurationCase 'recall_pass_death_fail' $deathShort 1 'FAIL' 'no qualifying TARGET_DEAD episode'

    $manyShotsShort = Set-EpisodeTiming $fixture 'TARGET_DEAD' '100.000' '101.000' '500'
    Invoke-DurationCase 'many_shots_short_fail' $manyShotsShort 1 'FAIL' 'native_fire_span_seconds=1\.000'

    $shortIncidentalDeath = $fixture[0..14] + @(
        'ZSF|level=INFO|event=native_fire_episode_completed|countable_shot_route=PalShooterComponent.OnShootBullet|false_stop_samples=2|fire_episode_id=99|first_shot_clock=150.000|last_shot_clock=151.000|matching_trigger_entries=1|observed_shots=2|stop_reason=TARGET_DEAD|target_address=9199|target_epoch=99'
    ) + $fixture[15..($fixture.Count - 1)]
    Invoke-DurationCase 'qualifying_death_with_short_incidental_pass' $shortIncidentalDeath 0 'PASS' 'episode_id=99.*duration_result=FAIL'

    $unknownIncidentalDeath = $fixture[0..14] + @(
        'ZSF|level=INFO|event=native_fire_episode_completed|countable_shot_route=PalShooterComponent.OnShootBullet|false_stop_samples=2|fire_episode_id=100|last_shot_clock=151.000|matching_trigger_entries=1|observed_shots=2|stop_reason=TARGET_DEAD|target_address=9200|target_epoch=100'
    ) + $fixture[15..($fixture.Count - 1)]
    Invoke-DurationCase 'qualifying_death_with_unknown_incidental_pass' $unknownIncidentalDeath 0 'PASS' 'episode_id=100.*duration_result=UNKNOWN'

    $repeatedLifecycleLine = 'ZSF|level=INFO|event=zoe_observer_state|actor_generation=1|from=PARTY_ZOE_RECALLED|runtime_generation=1|to=PARTY_ZOE_DEPLOYED'
    $repeatedLifecycleFixture = @($fixture) + @($repeatedLifecycleLine) * 6
    Invoke-DurationCase 'repeated_lifecycle_info_pass' $repeatedLifecycleFixture 0 'PASS' 'RESULT=PASS'

    $duplicateLine = 'ZSF|level=INFO|event=native_candidate_boundary_probe|candidate_count=0|route_count=1|route_matrix=unchanged'
    $duplicateFixture = @($fixture) + @($duplicateLine) * 6
    Invoke-DurationCase 'unchanged_info_6_fail' $duplicateFixture 1 'FAIL' 'unchanged INFO diagnostic groups=1'

    if ($failures.Count -eq 0) {
        Write-Output 'P1C0_CHECK PASS trigger_log_checker pass_fail_unknown_duration_contract'
    }

    Write-Output 'P1C0_CHECK invoking=Test-Release.ps1 sequential=true'
    & $testRelease -LuaCompiler $LuaCompiler -LuaInterpreter $LuaInterpreter
    if ($LASTEXITCODE -ne 0) { Add-Failure "release audit exited with $LASTEXITCODE" }
    else { Write-Output 'P1C0_CHECK PASS release_layout_consistency' }

    if ($failures.Count -eq 0) {
        Write-Output 'P1C0_ACCEPTANCE PASS'
        $finalExit = 0
    } else {
        Write-Output "P1C0_ACCEPTANCE FAIL failures=$($failures.Count)"
        $finalExit = 1
    }
} finally {
    if (Test-Path -LiteralPath $testRoot) {
        Remove-Item -LiteralPath $testRoot -Recurse -Force
    }
}
exit $finalExit
