[CmdletBinding()]
param(
    [string]$LuaCompiler,
    [string]$LuaInterpreter,
    [switch]$AllowP1BWeaponPreparation,
    [switch]$AllowP1C0Observation
)

$ErrorActionPreference = 'Stop'
$sourceRoot = Split-Path -Parent $PSScriptRoot
$scriptsRoot = Join-Path $sourceRoot 'Scripts'
$archiveRoot = Join-Path $sourceRoot 'Archive\0.2.6-prototype'
$failures = [System.Collections.Generic.List[string]]::new()

function Add-Failure {
    param([string]$Message)
    $failures.Add($Message)
    Write-Output "CHECK FAIL $Message"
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
        throw "$Purpose is required. Pass its absolute path with the corresponding parameter, set $EnvironmentName, or put $Name on PATH. Lua 5.4 is required."
    }
    return $command.Source
}

function Get-RelativeFiles {
    param([string]$Root)
    return @(
        Get-ChildItem -LiteralPath $Root -File -Recurse |
            ForEach-Object { $_.FullName.Substring($Root.Length + 1).Replace('\', '/') } |
            Sort-Object
    )
}

function Assert-TreeMatchesArchive {
    param([string]$Tree)
    $failureCountBefore = $failures.Count
    $currentRoot = Join-Path $sourceRoot $Tree
    $savedRoot = Join-Path $archiveRoot $Tree
    $currentFiles = Get-RelativeFiles $currentRoot
    $savedFiles = Get-RelativeFiles $savedRoot
    $difference = @(Compare-Object $currentFiles $savedFiles)
    if ($difference.Count -ne 0) {
        Add-Failure "$Tree file set differs from archived prototype"
        return
    }
    foreach ($relative in $currentFiles) {
        $currentHash = (Get-FileHash -LiteralPath (Join-Path $currentRoot $relative) -Algorithm SHA256).Hash
        $savedHash = (Get-FileHash -LiteralPath (Join-Path $savedRoot $relative) -Algorithm SHA256).Hash
        if ($currentHash -ne $savedHash) {
            Add-Failure "$Tree changed: $relative"
        }
    }
    if ($failures.Count -eq $failureCountBefore) {
        Write-Output "CHECK PASS native_tree_unchanged tree=$Tree files=$($currentFiles.Count)"
    }
}

$testRunId = '{0}-{1}' -f $PID, [Guid]::NewGuid().ToString('N')
$testRunRoot = [System.IO.Path]::GetFullPath(
    (Join-Path $sourceRoot (Join-Path '.zsf-test' $testRunId))
)
$safePrefix = [System.IO.Path]::GetFullPath($sourceRoot).TrimEnd('\') + '\'
if (-not $testRunRoot.StartsWith(
    $safePrefix,
    [System.StringComparison]::OrdinalIgnoreCase
)) {
    throw "Unsafe test workspace path: $testRunRoot"
}
New-Item -ItemType Directory -Path $testRunRoot -Force | Out-Null
Write-Output "CHECK INFO test_workspace id=$testRunId"

$finalExitCode = 1
try {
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
if ($LASTEXITCODE -ne 0 -or $compilerVersion -notmatch '^Lua 5\.4(?:\.|\s)') {
    throw "Lua compiler must be Lua 5.4.x; got '$compilerVersion' from $LuaCompiler"
}
$interpreterVersion = (& $LuaInterpreter -v 2>&1 | Out-String).Trim()
if ($LASTEXITCODE -ne 0 -or $interpreterVersion -notmatch '^Lua 5\.4(?:\.|\s)') {
    throw "Lua interpreter must be Lua 5.4.x; got '$interpreterVersion' from $LuaInterpreter"
}
Write-Output "CHECK PASS lua54_tools compiler='$compilerVersion' interpreter='$interpreterVersion'"

$luaFiles = @(Get-ChildItem -LiteralPath $scriptsRoot -File -Recurse -Filter '*.lua' | Sort-Object FullName)
$failureCountBefore = $failures.Count
foreach ($file in $luaFiles) {
    & $LuaCompiler -p $file.FullName
    if ($LASTEXITCODE -ne 0) {
        Add-Failure "Lua parse failed: $($file.FullName)"
    }
}
if ($failures.Count -eq $failureCountBefore) {
    Write-Output "CHECK PASS lua54_parse files=$($luaFiles.Count) compiler=$LuaCompiler"
}

$failureCountBefore = $failures.Count
foreach ($file in $luaFiles) {
    $listing = & $LuaCompiler -l -p $file.FullName 2>&1
    if ($LASTEXITCODE -ne 0) {
        Add-Failure "Lua bytecode inspection failed: $($file.FullName)"
    }
    if ($listing -match '\bSETTABUP\b.*;\s*_ENV\b|\bSETGLOBAL\b') {
        Add-Failure "implicit global write instruction: $($file.FullName)"
    }
}
if ($failures.Count -eq $failureCountBefore) {
    Write-Output "CHECK PASS implicit_global_bytecode_scan files=$($luaFiles.Count)"
}

$resultModule = (Resolve-Path -LiteralPath (Join-Path $scriptsRoot 'zsf\result.lua')).Path
$failureCountBefore = $failures.Count
foreach ($file in $luaFiles) {
    $matches = @(Select-String -LiteralPath $file.FullName -Pattern '\bpcall\s*\(')
    if ($file.FullName -ne $resultModule -and $matches.Count -gt 0) {
        Add-Failure "raw protected call outside shared result module: $($file.FullName)"
    }
}
if ($failures.Count -eq $failureCountBefore) {
    Write-Output 'CHECK PASS protected_call_ownership owner=zsf/result.lua'
}

$runtimeFiles = @(
    Get-Item -LiteralPath (Join-Path $scriptsRoot 'main.lua')
    Get-ChildItem -LiteralPath (Join-Path $scriptsRoot 'zsf') -File -Recurse -Filter '*.lua'
)
$forbiddenPatterns = @(
    'SpawnActor',
    'GenerateWeapn',
    'ChangeWeapon',
    'PullTrigger',
    'ReloadWeapon',
    'SetViewTargetWithBlend',
    'SetActorHiddenInGame',
    'SetMovementMode',
    'SetActorEnableCollision',
    'SetCollisionEnabled',
    'SetCollisionProfile',
    'SetCollisionResponse'
)
if ($AllowP1BWeaponPreparation) {
    $forbiddenPatterns = @(
        $forbiddenPatterns | Where-Object {
            $_ -notin @('GenerateWeapn', 'ChangeWeapon')
        }
    )
    Write-Output 'CHECK INFO milestone_compatibility=P1B_WEAPON_PREPARATION_ONLY'
}
if ($AllowP1C0Observation) {
    $forbiddenPatterns = @(
        $forbiddenPatterns | Where-Object { $_ -ne 'PullTrigger' }
    )
    Write-Output 'CHECK INFO milestone_compatibility=P1C0_OBSERVATION_ONLY'
}
$failureCountBefore = $failures.Count
foreach ($file in $runtimeFiles) {
    foreach ($pattern in $forbiddenPatterns) {
        if (Select-String -LiteralPath $file.FullName -SimpleMatch $pattern -Quiet) {
            Add-Failure "forbidden P0 gameplay API '$pattern': $($file.FullName)"
        }
    }
}
if ($failures.Count -eq $failureCountBefore) {
    Write-Output "CHECK PASS gameplay_api_absence patterns=$($forbiddenPatterns.Count)"
}

$mainLines = @(Get-Content -LiteralPath (Join-Path $scriptsRoot 'main.lua')).Count
$failureCountBefore = $failures.Count
if ($mainLines -gt 150) {
    Add-Failure "main.lua has $mainLines lines"
}
if ($failures.Count -eq $failureCountBefore) {
    Write-Output "CHECK PASS bootstrap_guardrail main_lines=$mainLines"
}

$manifestPath = Join-Path $archiveRoot 'MANIFEST.sha256'
$manifestRecords = [System.Collections.Generic.List[object]]::new()
$failureCountBefore = $failures.Count
if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) {
    Add-Failure 'archive manifest is missing'
} else {
    $verified = 0
    foreach ($line in [System.IO.File]::ReadAllLines($manifestPath)) {
        if ($line -notmatch '^([0-9A-F]{64})  (.+)$') {
            Add-Failure "malformed archive manifest line: $line"
            continue
        }
        $candidate = Join-Path $archiveRoot $Matches[2].Replace('/', '\')
        if (-not (Test-Path -LiteralPath $candidate -PathType Leaf)) {
            Add-Failure "archived payload is missing: $($Matches[2])"
            continue
        }
        $actual = (Get-FileHash -LiteralPath $candidate -Algorithm SHA256).Hash
        if ($actual -ne $Matches[1]) {
            Add-Failure "archived payload hash mismatch: $($Matches[2])"
            continue
        }
        $manifestRecords.Add([pscustomobject]@{
            Hash = $Matches[1]
            RelativePath = $Matches[2]
        })
        $verified++
    }
    if ($failures.Count -eq $failureCountBefore) {
        Write-Output "CHECK PASS archive_restore_manifest files=$verified"
    }
}

$restoreRoot = [System.IO.Path]::GetFullPath(
    (Join-Path $testRunRoot 'manifest-restore')
)
if (-not $restoreRoot.StartsWith($safePrefix, [System.StringComparison]::OrdinalIgnoreCase)) {
    throw "Unsafe restore test path: $restoreRoot"
}
if (Test-Path -LiteralPath $restoreRoot) {
    Remove-Item -LiteralPath $restoreRoot -Recurse -Force
}
New-Item -ItemType Directory -Path $restoreRoot | Out-Null
$failureCountBefore = $failures.Count
try {
    foreach ($record in $manifestRecords) {
        $relativeWindows = $record.RelativePath.Replace('/', '\')
        $source = Join-Path $archiveRoot $relativeWindows
        $destination = Join-Path $restoreRoot $relativeWindows
        $destinationDirectory = Split-Path -Parent $destination
        if (-not (Test-Path -LiteralPath $destinationDirectory)) {
            New-Item -ItemType Directory -Path $destinationDirectory -Force | Out-Null
        }
        Copy-Item -LiteralPath $source -Destination $destination
        $restoredHash = (Get-FileHash -LiteralPath $destination -Algorithm SHA256).Hash
        if ($restoredHash -ne $record.Hash) {
            Add-Failure "restored payload hash mismatch: $($record.RelativePath)"
        }
    }
    $restoredFiles = @(Get-ChildItem -LiteralPath $restoreRoot -File -Recurse)
    if ($restoredFiles.Count -ne $manifestRecords.Count) {
        Add-Failure 'restored payload file count differs from manifest'
    }
    if ($failures.Count -eq $failureCountBefore) {
        Write-Output "CHECK PASS archive_restore_roundtrip files=$($restoredFiles.Count)"
    }
} finally {
    if (Test-Path -LiteralPath $restoreRoot) {
        Remove-Item -LiteralPath $restoreRoot -Recurse -Force
    }
}

Assert-TreeMatchesArchive -Tree 'Paks'
Assert-TreeMatchesArchive -Tree 'PalSchema'

Push-Location $scriptsRoot
try {
    & $LuaInterpreter '.\tests\run.lua'
    if ($LASTEXITCODE -ne 0) {
        Add-Failure "mock UE4SS tests exited with $LASTEXITCODE"
    }
} finally {
    Pop-Location
}

$coldStartChecker = Join-Path $PSScriptRoot 'Test-P0-ColdStartLog.ps1'
$coldStartTestRoot = [System.IO.Path]::GetFullPath(
    (Join-Path $testRunRoot 'coldstart-checker')
)
if (-not $coldStartTestRoot.StartsWith(
    $safePrefix,
    [System.StringComparison]::OrdinalIgnoreCase
)) {
    throw "Unsafe cold-start checker test path: $coldStartTestRoot"
}
if (Test-Path -LiteralPath $coldStartTestRoot) {
    Remove-Item -LiteralPath $coldStartTestRoot -Recurse -Force
}
New-Item -ItemType Directory -Path $coldStartTestRoot | Out-Null
$failureCountBefore = $failures.Count
try {
    $goodRecords = @(
        'ZSF|level=INFO|event=capability|capability=delayed_actions|status=PASS',
        'ZSF|level=INFO|event=capability_report|mandatory_ready=true',
        'ZSF|level=INFO|event=runtime_started|gameplay_enabled=false|p0_observation_only=true',
        'ZSF|level=INFO|event=zoe_controller_probe|result_ok=true',
        'ZSF|level=INFO|event=zoe_controller_discovery|route=ufunction',
        'ZSF|level=INFO|event=zoe_party_handle_observed|slot=0',
        'ZSF|level=INFO|event=zoe_actor_generation_changed|actor_generation=1',
        'ZSF|level=INFO|event=zoe_deployment_evidence|active_flag=false|actor_address=9001|actor_generation=1|handle_address=8001|route=active_actor_flag',
        'ZSF|level=INFO|event=zoe_initial_deployment_candidate|active_flag=false|actor_address=9001|actor_generation=1|consecutive_samples=1|handle_address=8001|required_samples=2|route=active_actor_flag',
        'ZSF|level=INFO|event=zoe_initial_deployment_candidate|active_flag=false|actor_address=9001|actor_generation=1|consecutive_samples=2|handle_address=8001|required_samples=2|route=active_actor_flag',
        'ZSF|level=INFO|event=zoe_initial_deployment_baseline_committed|active_flag=false|actor_address=9001|actor_generation=1|consecutive_samples=2|handle_address=8001|required_samples=2|route=active_actor_flag|state=PARTY_ZOE_RECALLED',
        'ZSF|level=INFO|event=zoe_observer_state|to=PARTY_ZOE_RECALLED',
        'ZSF|level=INFO|event=zoe_deployment_evidence|active_flag=true|actor_address=9001|actor_generation=1|handle_address=8001|route=active_actor_flag',
        'ZSF|level=INFO|event=zoe_observer_state|to=PARTY_ZOE_DEPLOYED',
        'ZSF|level=INFO|event=zoe_deployment_evidence|active_flag=false|actor_address=9001|actor_generation=1|handle_address=8001|route=active_actor_flag',
        'ZSF|level=INFO|event=zoe_observer_state|to=PARTY_ZOE_RECALLED',
        'ZSF|level=INFO|event=zoe_deployment_evidence|active_flag=true|actor_address=9001|actor_generation=1|handle_address=8001|route=active_actor_flag',
        'ZSF|level=INFO|event=zoe_observer_state|to=PARTY_ZOE_DEPLOYED',
        'ZSF|level=INFO|event=zoe_deployment_evidence|active_flag=false|actor_address=9001|actor_generation=1|handle_address=8001|route=active_actor_flag',
        'ZSF|level=INFO|event=zoe_observer_state|to=PARTY_ZOE_RECALLED',
        'ZSF|level=INFO|event=capability|capability=console_commands|status=UNKNOWN',
        'ZSF|level=INFO|event=diagnostic_commands_unavailable|reason=register_and_unregister_api_required'
    )
    $goodLog = Join-Path $coldStartTestRoot 'good.log'
    [System.IO.File]::WriteAllText($goodLog, ($goodRecords -join "`n") + "`n")
    $goodOutput = @(
        & $coldStartChecker `
            -LogPath $goodLog `
            -SequenceStatus PERFORMED `
            -ManualGameplayObservation PASS `
            -InitialExpectedState RECALLED
    )
    $goodText = $goodOutput -join "`n"
    if ($LASTEXITCODE -ne 0 -or $goodText -notmatch 'P0_COLDSTART PASS') {
        Add-Failure 'cold-start checker rejected a complete passing log'
    }

    $deployedRecords = @(
        foreach ($record in $goodRecords) {
            if ($record -match 'event=zoe_(?:deployment_evidence|initial_deployment_candidate|initial_deployment_baseline_committed|observer_state)') {
                $record = $record.Replace('false', '__FALSE__')
                $record = $record.Replace('true', 'false')
                $record = $record.Replace('__FALSE__', 'true')
                $record = $record.Replace('RECALLED', '__RECALLED__')
                $record = $record.Replace('DEPLOYED', 'RECALLED')
                $record = $record.Replace('__RECALLED__', 'DEPLOYED')
            }
            $record
        }
    )
    $deployedLog = Join-Path $coldStartTestRoot 'deployed-baseline.log'
    [System.IO.File]::WriteAllText(
        $deployedLog,
        ($deployedRecords -join "`n") + "`n"
    )
    $deployedOutput = @(
        & $coldStartChecker `
            -LogPath $deployedLog `
            -SequenceStatus PERFORMED `
            -ManualGameplayObservation PASS `
            -InitialExpectedState DEPLOYED
    )
    $deployedText = $deployedOutput -join "`n"
    if ($LASTEXITCODE -ne 0 -or $deployedText -notmatch 'P0_COLDSTART PASS') {
        Add-Failure 'cold-start checker rejected a deployed initial baseline'
    }

    $leadingFalseRecords = @($goodRecords[0..9]) + @(
        'ZSF|level=INFO|event=zoe_observer_state|to=PARTY_ZOE_DEPLOYED'
    ) + @($goodRecords[10..($goodRecords.Count - 1)])
    $leadingFalseLog = Join-Path $coldStartTestRoot 'leading-false-positive.log'
    [System.IO.File]::WriteAllText(
        $leadingFalseLog,
        ($leadingFalseRecords -join "`n") + "`n"
    )
    $leadingFalseOutput = @(
        & $coldStartChecker `
            -LogPath $leadingFalseLog `
            -SequenceStatus PERFORMED `
            -ManualGameplayObservation PASS `
            -InitialExpectedState RECALLED
    )
    $leadingFalseText = $leadingFalseOutput -join "`n"
    if ($LASTEXITCODE -ne 1 -or
        $leadingFalseText -notmatch 'public lifecycle state appeared before initial baseline commit') {
        Add-Failure 'cold-start checker accepted a leading false-positive DEPLOYED state'
    }

    $concatenatedLog = Join-Path $coldStartTestRoot 'concatenated.log'
    [System.IO.File]::WriteAllText(
        $concatenatedLog,
        $goodRecords[0] + $goodRecords[1] + "`n"
    )
    $concatenatedOutput = @(
        & $coldStartChecker `
            -LogPath $concatenatedLog `
            -SequenceStatus PERFORMED `
            -ManualGameplayObservation PASS
    )
    $concatenatedText = $concatenatedOutput -join "`n"
    if ($LASTEXITCODE -ne 1 -or
        $concatenatedText -notmatch 'one physical line contains 2 ZSF records') {
        Add-Failure 'cold-start checker did not reject concatenated records'
    }

    $unknownLog = Join-Path $coldStartTestRoot 'unknown.log'
    $unknownRecords = @(
        $goodRecords[0],
        $goodRecords[1],
        $goodRecords[2],
        $goodRecords[3],
        $goodRecords[$goodRecords.Count - 2],
        $goodRecords[$goodRecords.Count - 1]
    )
    [System.IO.File]::WriteAllText(
        $unknownLog,
        ($unknownRecords -join "`n") + "`n"
    )
    $unknownOutput = @(& $coldStartChecker -LogPath $unknownLog)
    $unknownText = $unknownOutput -join "`n"
    if ($LASTEXITCODE -ne 2 -or $unknownText -notmatch 'P0_COLDSTART UNKNOWN') {
        Add-Failure 'cold-start checker did not distinguish UNKNOWN sequence evidence'
    }

    if ($failures.Count -eq $failureCountBefore) {
        Write-Output 'CHECK PASS cold_start_log_checker pass_fail_unknown_contract'
    }
} finally {
    if (Test-Path -LiteralPath $coldStartTestRoot) {
        Remove-Item -LiteralPath $coldStartTestRoot -Recurse -Force
    }
}

if ($failures.Count -gt 0) {
    Write-Output "P0_ACCEPTANCE FAIL failures=$($failures.Count)"
    $finalExitCode = 1
} else {
    Write-Output "P0_ACCEPTANCE PASS lua_files=$($luaFiles.Count)"
    Write-Output 'A01=PASS A02=PASS A03=PASS A04=PASS A05=PASS A09=PASS'
    $finalExitCode = 0
}
} finally {
    if (Test-Path -LiteralPath $testRunRoot) {
        Remove-Item -LiteralPath $testRunRoot -Recurse -Force
    }
}
exit $finalExitCode
