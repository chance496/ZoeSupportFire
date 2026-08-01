[CmdletBinding()]
param(
    [string]$LuaCompiler,
    [string]$LuaInterpreter,
    [switch]$AllowP1C0Observation
)

$ErrorActionPreference = 'Stop'
$sourceRoot = Split-Path -Parent $PSScriptRoot
$scriptsRoot = Join-Path $sourceRoot 'Scripts'
$testP0 = Join-Path $PSScriptRoot 'Test-P0.ps1'
$testP1A = Join-Path $PSScriptRoot 'Test-P1A.ps1'
$testRelease = Join-Path $PSScriptRoot 'Test-Release.ps1'
$weaponLogChecker = Join-Path $PSScriptRoot 'Test-P1B-WeaponLog.ps1'
$failures = [System.Collections.Generic.List[string]]::new()

function Add-Failure {
    param([string]$Message)
    $failures.Add($Message)
    Write-Output "P1B_CHECK FAIL $Message"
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

$LuaCompiler = Resolve-Tool `
    -Explicit $LuaCompiler `
    -EnvironmentName 'ZSF_LUA54_LUAC' `
    -Name 'luac' `
    -Purpose 'Lua 5.4 compiler (luac)'
if (-not $LuaInterpreter) {
    $siblingLua = Join-Path (Split-Path -Parent $LuaCompiler) 'lua.exe'
    if (Test-Path -LiteralPath $siblingLua -PathType Leaf) {
        $LuaInterpreter = $siblingLua
    }
}
$LuaInterpreter = Resolve-Tool `
    -Explicit $LuaInterpreter `
    -EnvironmentName 'ZSF_LUA54_LUA' `
    -Name 'lua' `
    -Purpose 'Lua 5.4 interpreter (lua)'

$compilerVersion = (& $LuaCompiler -v 2>&1 | Out-String).Trim()
$interpreterVersion = (& $LuaInterpreter -v 2>&1 | Out-String).Trim()
if ($compilerVersion -notmatch '^Lua 5\.4(?:\.|\s)' -or
    $interpreterVersion -notmatch '^Lua 5\.4(?:\.|\s)') {
    throw "P1B requires Lua 5.4.x; compiler='$compilerVersion' interpreter='$interpreterVersion'"
}
Write-Output "P1B_CHECK PASS lua54_tools compiler='$compilerVersion' interpreter='$interpreterVersion'"

$runId = '{0}-{1}' -f $PID, [Guid]::NewGuid().ToString('N')
$testRoot = [System.IO.Path]::GetFullPath(
    (Join-Path $sourceRoot (Join-Path '.zsf-test' "p1b-$runId"))
)
$safePrefix = [System.IO.Path]::GetFullPath($sourceRoot).TrimEnd('\') + '\'
if (-not $testRoot.StartsWith($safePrefix, [System.StringComparison]::OrdinalIgnoreCase)) {
    throw "Unsafe P1B test workspace: $testRoot"
}
New-Item -ItemType Directory -Path $testRoot -Force | Out-Null

$finalExit = 1
try {
    Write-Output 'P1B_CHECK invoking=Test-P0.ps1 mode=P1B_compatibility sequential=true'
    & $testP0 `
        -LuaCompiler $LuaCompiler `
        -LuaInterpreter $LuaInterpreter `
        -AllowP1BWeaponPreparation `
        -AllowP1C0Observation:$AllowP1C0Observation
    if ($LASTEXITCODE -ne 0) {
        Add-Failure "P0 regression exited with $LASTEXITCODE"
    } else {
        Write-Output 'P1B_CHECK PASS P0_REGRESSION'
    }

    Write-Output 'P1B_CHECK invoking=Test-P1A.ps1 mode=P1B_compatibility sequential=true'
    & $testP1A `
        -LuaCompiler $LuaCompiler `
        -LuaInterpreter $LuaInterpreter `
        -AllowP1BWeaponPreparation `
        -AllowP1C0Observation:$AllowP1C0Observation `
        -SkipConcurrency `
        -SkipReleaseAudit
    if ($LASTEXITCODE -ne 0) {
        Add-Failure "P1A regression exited with $LASTEXITCODE"
    } else {
        Write-Output 'P1B_CHECK PASS P1A_REGRESSION'
    }

    Push-Location $scriptsRoot
    try {
        & $LuaInterpreter '.\tests\run_p1b.lua'
        if ($LASTEXITCODE -ne 0) {
            Add-Failure "P1B mock suite exited with $LASTEXITCODE"
        } else {
            Write-Output 'P1B_CHECK PASS P1B_MOCK'
        }
    } finally {
        Pop-Location
    }

    $luaFiles = @(
        Get-ChildItem -LiteralPath $scriptsRoot -File -Recurse -Filter '*.lua' |
            Sort-Object FullName
    )
    $before = $failures.Count
    foreach ($file in $luaFiles) {
        & $LuaCompiler -p $file.FullName
        if ($LASTEXITCODE -ne 0) {
            Add-Failure "Lua parse failed: $($file.FullName)"
        }
    }
    if ($failures.Count -eq $before) {
        Write-Output "P1B_CHECK PASS lua54_parse files=$($luaFiles.Count)"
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
        Write-Output 'P1B_CHECK PASS protected_call_ownership owner=zsf/result.lua'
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
        Write-Output "P1B_CHECK PASS single_global_root files=$($luaFiles.Count) root=ZoeSupportFireRuntimeV1"
    }

    $runtimeFiles = @(
        Get-Item -LiteralPath (Join-Path $scriptsRoot 'main.lua')
        Get-ChildItem -LiteralPath (Join-Path $scriptsRoot 'zsf') -File -Recurse -Filter '*.lua'
    )
    $preparationModule = (Resolve-Path -LiteralPath (
        Join-Path $scriptsRoot 'zsf\combat\weapon_preparation.lua'
    )).Path
    $approvedOperations = @('GenerateWeapn', 'ChangeWeapon', 'EquipWeapon')
    $before = $failures.Count
    foreach ($operation in $approvedOperations) {
        $hits = @(
            foreach ($file in $runtimeFiles) {
                Select-String -LiteralPath $file.FullName -SimpleMatch ('"' + $operation + '"')
            }
        )
        if ($hits.Count -ne 1 -or $hits[0].Path -ne $preparationModule) {
            Add-Failure "approved operation '$operation' must appear exactly once in weapon_preparation.lua; hits=$($hits.Count)"
        }
    }
    $preparationText = Get-Content -LiteralPath $preparationModule -Raw
    if ($preparationText -notmatch '"GenerateWeapn"\s*,\s*nil\s*,\s*ASSAULT_RIFLE_TYPE\s*,\s*true') {
        Add-Failure 'GenerateWeapn is not constrained to type 3 and default-equip true'
    }
    if ($preparationText -notmatch 'local ASSAULT_RIFLE_TYPE = 3') {
        Add-Failure 'approved assault-rifle type constant is not exactly 3'
    }
    if ($failures.Count -eq $before) {
        Write-Output 'P1B_CHECK PASS approved_mutation_allowlist operations=3 weapon_type=3'
    }

    $forbiddenPatterns = @(
        'PullTrigger', 'ReleaseTrigger', 'SetShootingHold', 'ReloadWeapon',
        'StartAim', 'SetAiming', 'SetRequestAiming', 'SetTargetDirection',
        'SetOverrideRotationFlags', 'SetControlRotation', 'AttackForEnemy',
        'SetHateEnemiesToOtomo', 'AIMoveToTargetActor',
        'PalAIMoveToTargetActor', 'StopMovement', 'SetActorRotation',
        'K2_SetActorLocation', 'TeleportTo', 'SpawnActor', 'K2_DestroyActor',
        'SetViewTargetWithBlend', 'SetActorHiddenInGame', 'SetMovementMode',
        'SetActorEnableCollision', 'SetCollisionEnabled', 'SetCollisionProfile',
        'SetCollisionResponse', 'Recoil', 'Blur', 'WeaponDamage'
    )
    if ($AllowP1C0Observation) {
        $forbiddenPatterns = @(
            $forbiddenPatterns | Where-Object {
                $_ -notin @('PullTrigger', 'ReleaseTrigger', 'SetShootingHold')
            }
        )
        Write-Output 'P1B_CHECK INFO milestone_compatibility=P1C0_OBSERVATION_ONLY'
    }
    $before = $failures.Count
    foreach ($file in $runtimeFiles) {
        foreach ($pattern in $forbiddenPatterns) {
            if (Select-String -LiteralPath $file.FullName -SimpleMatch $pattern -Quiet) {
                Add-Failure "forbidden P1B runtime API/property '$pattern': $($file.FullName)"
            }
        }
        foreach ($writePattern in @('\.R1AttackTarget\s*=', '\.TargetActor\s*=')) {
            if (Select-String -LiteralPath $file.FullName -Pattern $writePattern -Quiet) {
                Add-Failure "forbidden native target write '$writePattern': $($file.FullName)"
            }
        }
    }
    if ($failures.Count -eq $before) {
        Write-Output "P1B_CHECK PASS forbidden_runtime_scan patterns=$($forbiddenPatterns.Count) target_writes=2"
    }

    $mainLines = @(Get-Content -LiteralPath (Join-Path $scriptsRoot 'main.lua')).Count
    if ($mainLines -gt 150) {
        Add-Failure "main.lua has $mainLines lines"
    } else {
        Write-Output "P1B_CHECK PASS bootstrap_guardrail main_lines=$mainLines"
    }

    $parseErrors = [System.Collections.Generic.List[string]]::new()
    foreach ($file in Get-ChildItem -LiteralPath $PSScriptRoot -File -Filter '*.ps1') {
        $errors = $null
        [System.Management.Automation.Language.Parser]::ParseFile(
            $file.FullName,
            [ref]$null,
            [ref]$errors
        ) | Out-Null
        foreach ($errorRecord in @($errors)) {
            $parseErrors.Add("$($file.Name): $errorRecord")
        }
    }
    if ($parseErrors.Count -gt 0) {
        foreach ($parseError in $parseErrors) { Add-Failure $parseError }
    } else {
        Write-Output 'P1B_CHECK PASS powershell_ast'
    }

    $fixtureRecords = @(
        'ZSF|level=INFO|event=capability|capability=delayed_actions|status=PASS',
        'ZSF|level=INFO|event=capability_report|mandatory_ready=true',
        'ZSF|level=INFO|event=runtime_started|aim_control_enabled=false|aiming_enabled=false|automatic_revive_enabled=false|combat_control_enabled=false|combat_observation_enabled=true|firing_enabled=false|gameplay_enabled=true|gameplay_scope=WEAPON_PREPARATION_ONLY|helicopter_enabled=false|mounting_enabled=false|movement_control_enabled=false|reload_control_enabled=false|runtime_generation=1|runtime_mode=P1B_WEAPON_PREPARATION_ONLY|weapon_equip_enabled=true|weapon_fire_enabled=false|weapon_generation_enabled=true|weapon_preparation_enabled=true',
        'ZSF|level=INFO|event=combat_observer_started',
        'ZSF|level=INFO|event=zoe_party_handle_observed|slot=0',
        'ZSF|level=INFO|event=zoe_actor_generation_changed|actor_generation=1',
        'ZSF|level=INFO|event=zoe_observer_state|to=PARTY_ZOE_RECALLED',
        'ZSF|level=INFO|event=zoe_observer_state|to=PARTY_ZOE_DEPLOYED',
        'ZSF|level=INFO|event=weapon_state_transition|actor_generation=1|from=DORMANT|to=WAITING_FOR_COMPONENTS|weapon_action_id=1',
        'ZSF|level=INFO|event=weapon_components_observed|actor_generation=1|generator_address=9501|shooter_address=9401|weapon_action_id=1',
        'ZSF|level=INFO|event=weapon_actor_observed|actor_generation=1|exact_identity=true|identity=EPalWeaponType::AssaultRifle(3)|weapon_action_id=1|weapon_address=9301',
        'ZSF|level=INFO|event=weapon_readiness_evidence|actor_generation=1|consecutive_complete_samples=1|generator_reference_address=9301|identity=EPalWeaponType::AssaultRifle(3)|readiness_path=ADOPTED_EXISTING|required_complete_samples=2|runtime_generation=1|shooter_reference_address=9301|weapon_action_id=1|weapon_address=9301',
        'ZSF|level=INFO|event=weapon_readiness_evidence|actor_generation=1|consecutive_complete_samples=2|generator_reference_address=9301|identity=EPalWeaponType::AssaultRifle(3)|readiness_path=ADOPTED_EXISTING|required_complete_samples=2|runtime_generation=1|shooter_reference_address=9301|weapon_action_id=1|weapon_address=9301',
        'ZSF|level=INFO|event=weapon_ready|actor_generation=1|change_requests=0|class=BlueprintGeneratedClass%20Mock|equip_requests=0|full_name=MockWeapon|generation_requests=0|generator_reference_address=9301|identity=EPalWeaponType::AssaultRifle(3)|readiness_path=ADOPTED_EXISTING|runtime_generation=1|shooter_reference_address=9301|unexpected_gameplay_mutation_count=0|weapon_action_id=1|weapon_address=9301',
        'ZSF|level=INFO|event=zoe_observer_state|to=PARTY_ZOE_RECALLED',
        'ZSF|level=INFO|event=weapon_state_transition|actor_generation=1|from=READY|to=DORMANT|weapon_action_id=1',
        'ZSF|level=INFO|event=weapon_action_cancelled|actor_generation=1|change_requests=0|equip_requests=0|generation_requests=0|pending_weapon_actions=0|reason=zoe_not_deployed|state=DORMANT|unexpected_gameplay_mutation_count=0|weapon_action_id=1',
        'ZSF|level=INFO|event=zoe_observer_state|to=PARTY_ZOE_DEPLOYED',
        'ZSF|level=INFO|event=weapon_state_transition|actor_generation=1|from=DORMANT|to=WAITING_FOR_COMPONENTS|weapon_action_id=2',
        'ZSF|level=INFO|event=weapon_components_observed|actor_generation=1|generator_address=9501|shooter_address=9401|weapon_action_id=2',
        'ZSF|level=INFO|event=weapon_actor_observed|actor_generation=1|exact_identity=true|identity=EPalWeaponType::AssaultRifle(3)|weapon_action_id=2|weapon_address=9301',
        'ZSF|level=INFO|event=weapon_readiness_evidence|actor_generation=1|consecutive_complete_samples=1|generator_reference_address=9301|identity=EPalWeaponType::AssaultRifle(3)|readiness_path=ADOPTED_EXISTING|required_complete_samples=2|runtime_generation=1|shooter_reference_address=9301|weapon_action_id=2|weapon_address=9301',
        'ZSF|level=INFO|event=weapon_readiness_evidence|actor_generation=1|consecutive_complete_samples=2|generator_reference_address=9301|identity=EPalWeaponType::AssaultRifle(3)|readiness_path=ADOPTED_EXISTING|required_complete_samples=2|runtime_generation=1|shooter_reference_address=9301|weapon_action_id=2|weapon_address=9301',
        'ZSF|level=INFO|event=weapon_ready|actor_generation=1|change_requests=0|class=BlueprintGeneratedClass%20Mock|equip_requests=0|full_name=MockWeapon|generation_requests=0|generator_reference_address=9301|identity=EPalWeaponType::AssaultRifle(3)|readiness_path=ADOPTED_EXISTING|runtime_generation=1|shooter_reference_address=9301|unexpected_gameplay_mutation_count=0|weapon_action_id=2|weapon_address=9301',
        'ZSF|level=INFO|event=zoe_observer_state|to=WAITING_FOR_WORLD',
        'ZSF|level=INFO|event=weapon_state_transition|actor_generation=1|from=READY|to=DORMANT|weapon_action_id=2',
        'ZSF|level=INFO|event=weapon_action_cancelled|actor_generation=1|change_requests=0|equip_requests=0|generation_requests=0|pending_weapon_actions=0|reason=zoe_actor_unavailable|state=DORMANT|unexpected_gameplay_mutation_count=0|weapon_action_id=2'
    )
    $passLog = Join-Path $testRoot 'p1b-pass.log'
    [System.IO.File]::WriteAllLines($passLog, $fixtureRecords)
    $passOutput = @(& $weaponLogChecker `
        -LogPath $passLog `
        -SequenceStatus PERFORMED `
        -ManualGameplayObservation PASS)
    if ($LASTEXITCODE -ne 0 -or
        ($passOutput -join "`n") -notmatch 'P1B_WEAPON_LOG PASS') {
        Add-Failure 'P1B weapon log checker rejected passing fixture'
    }

    $failLog = Join-Path $testRoot 'p1b-fail.log'
    [System.IO.File]::WriteAllLines(
        $failLog,
        @($fixtureRecords) +
            'ZSF|level=ERROR|event=gameplay_mutation|operation=PullTrigger'
    )
    $failOutput = @(& $weaponLogChecker `
        -LogPath $failLog `
        -SequenceStatus PERFORMED `
        -ManualGameplayObservation PASS)
    if ($LASTEXITCODE -ne 1 -or
        ($failOutput -join "`n") -notmatch 'P1B_WEAPON_LOG FAIL') {
        Add-Failure 'P1B weapon log checker accepted forbidden mutation fixture'
    }

    $staleEvidenceLog = Join-Path $testRoot 'p1b-stale-evidence.log'
    $staleEvidenceRecords = @(
        foreach ($record in $fixtureRecords) {
            if ($record -match 'event=weapon_readiness_evidence' -and
                $record -match 'weapon_action_id=1' -and
                $record -match 'consecutive_complete_samples=2') {
                $record -replace 'runtime_generation=1', 'runtime_generation=2'
            } else {
                $record
            }
        }
    )
    [System.IO.File]::WriteAllLines($staleEvidenceLog, $staleEvidenceRecords)
    $staleEvidenceOutput = @(& $weaponLogChecker `
        -LogPath $staleEvidenceLog `
        -SequenceStatus PERFORMED `
        -ManualGameplayObservation PASS)
    if ($LASTEXITCODE -ne 1 -or
        ($staleEvidenceOutput -join "`n") -notmatch 'P1B_WEAPON_LOG FAIL') {
        Add-Failure 'P1B weapon log checker accepted stale readiness evidence'
    }

    $unknownLog = Join-Path $testRoot 'p1b-unknown.log'
    [System.IO.File]::WriteAllLines($unknownLog, $fixtureRecords[0..7])
    $unknownOutput = @(& $weaponLogChecker -LogPath $unknownLog)
    if ($LASTEXITCODE -ne 2 -or
        ($unknownOutput -join "`n") -notmatch 'P1B_WEAPON_LOG UNKNOWN') {
        Add-Failure 'P1B weapon log checker did not preserve UNKNOWN evidence'
    }
    if ($failures.Count -eq 0) {
        Write-Output 'P1B_CHECK PASS weapon_log_checker pass_fail_unknown_contract'
    }

    Write-Output 'P1B_CHECK invoking=Test-Release.ps1 sequential=true'
    & $testRelease -LuaCompiler $LuaCompiler -LuaInterpreter $LuaInterpreter
    if ($LASTEXITCODE -ne 0) {
        Add-Failure "release audit exited with $LASTEXITCODE"
    } else {
        Write-Output 'P1B_CHECK PASS release_layout_consistency'
    }

    if ($failures.Count -eq 0) {
        Write-Output 'P1B_ACCEPTANCE PASS'
        $finalExit = 0
    } else {
        Write-Output "P1B_ACCEPTANCE FAIL failures=$($failures.Count)"
        $finalExit = 1
    }
} finally {
    if (Test-Path -LiteralPath $testRoot) {
        Remove-Item -LiteralPath $testRoot -Recurse -Force
    }
}
exit $finalExit
