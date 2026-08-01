[CmdletBinding()]
param(
    [string]$LuaCompiler,
    [string]$LuaInterpreter,
    [switch]$AllowP1BWeaponPreparation,
    [switch]$AllowP1C0Observation,
    [switch]$SkipConcurrency,
    [switch]$SkipReleaseAudit
)

$ErrorActionPreference = 'Stop'
$sourceRoot = Split-Path -Parent $PSScriptRoot
$scriptsRoot = Join-Path $sourceRoot 'Scripts'
$testP0 = Join-Path $PSScriptRoot 'Test-P0.ps1'
$testConcurrency = Join-Path $PSScriptRoot 'Test-P0-Concurrency.ps1'
$testRelease = Join-Path $PSScriptRoot 'Test-Release.ps1'
$targetLogChecker = Join-Path $PSScriptRoot 'Test-P1A-TargetLog.ps1'
$failures = [System.Collections.Generic.List[string]]::new()

function Add-Failure {
    param([string]$Message)
    $failures.Add($Message)
    Write-Output "P1A_CHECK FAIL $Message"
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

$runId = '{0}-{1}' -f $PID, [Guid]::NewGuid().ToString('N')
$testRoot = [System.IO.Path]::GetFullPath(
    (Join-Path $sourceRoot (Join-Path '.zsf-test' ("p1a-$runId")))
)
$safePrefix = [System.IO.Path]::GetFullPath($sourceRoot).TrimEnd('\') + '\'
if (-not $testRoot.StartsWith($safePrefix, [System.StringComparison]::OrdinalIgnoreCase)) {
    throw "Unsafe P1A test workspace: $testRoot"
}
New-Item -ItemType Directory -Path $testRoot -Force | Out-Null

$finalExit = 1
try {
    if (-not $SkipConcurrency) {
        Write-Output 'P1A_CHECK invoking=Test-P0-Concurrency.ps1'
        & $testConcurrency `
            -LuaCompiler $LuaCompiler `
            -LuaInterpreter $LuaInterpreter `
            -AllowP1BWeaponPreparation:$AllowP1BWeaponPreparation `
            -AllowP1C0Observation:$AllowP1C0Observation
        if ($LASTEXITCODE -ne 0) {
            Add-Failure "concurrency regression exited with $LASTEXITCODE"
        } else {
            Write-Output 'P1A_CHECK PASS isolated_validation_concurrency'
        }
    } else {
        Write-Output 'P1A_CHECK INFO concurrency=skipped reason=sequential_P1B_acceptance'
    }

    Write-Output 'P1A_CHECK invoking=Test-P0.ps1'
    & $testP0 `
        -LuaCompiler $LuaCompiler `
        -LuaInterpreter $LuaInterpreter `
        -AllowP1BWeaponPreparation:$AllowP1BWeaponPreparation `
        -AllowP1C0Observation:$AllowP1C0Observation
    if ($LASTEXITCODE -ne 0) {
        Add-Failure "P0 regression exited with $LASTEXITCODE"
    } else {
        Write-Output 'P0_REGRESSION PASS'
    }

    Push-Location $scriptsRoot
    try {
        & $LuaInterpreter '.\tests\run_p1a.lua'
        if ($LASTEXITCODE -ne 0) {
            Add-Failure "P1A mock suite exited with $LASTEXITCODE"
        } else {
            Write-Output 'P1A_MOCK PASS'
        }
    } finally {
        Pop-Location
    }

    $luaFiles = @(
        Get-ChildItem -LiteralPath $scriptsRoot -File -Recurse -Filter '*.lua' |
            Sort-Object FullName
    )
    $failureCountBefore = $failures.Count
    foreach ($file in $luaFiles) {
        & $LuaCompiler -p $file.FullName
        if ($LASTEXITCODE -ne 0) {
            Add-Failure "Lua parse failed: $($file.FullName)"
        }
    }
    if ($failures.Count -eq $failureCountBefore) {
        Write-Output "P1A_CHECK PASS lua54_parse files=$($luaFiles.Count)"
    }

    $resultModule = (Resolve-Path -LiteralPath (Join-Path $scriptsRoot 'zsf\result.lua')).Path
    $failureCountBefore = $failures.Count
    foreach ($file in $luaFiles) {
        $matches = @(Select-String -LiteralPath $file.FullName -Pattern '\bpcall\s*\(')
        if ($file.FullName -ne $resultModule -and $matches.Count -gt 0) {
            Add-Failure "raw protected call outside zsf/result.lua: $($file.FullName)"
        }
    }
    if ($failures.Count -eq $failureCountBefore) {
        Write-Output 'P1A_CHECK PASS protected_call_ownership owner=zsf/result.lua'
    }

    $runtimeFiles = @(
        Get-Item -LiteralPath (Join-Path $scriptsRoot 'main.lua')
        Get-ChildItem -LiteralPath (Join-Path $scriptsRoot 'zsf') -File -Recurse -Filter '*.lua'
    )
    $forbiddenCalls = @(
        'SpawnActor', 'GenerateWeapn', 'ChangeWeapon', 'PullTrigger',
        'ReleaseTrigger', 'SetShootingHold', 'ReloadWeapon', 'StartAim',
        'AttackForEnemy', 'SetHateEnemiesToOtomo', 'AIMoveToTargetActor',
        'PalAIMoveToTargetActor', 'StopMovement', 'SetActorRotation',
        'K2_SetActorLocation', 'TeleportTo', 'SetViewTargetWithBlend',
        'SetActorHiddenInGame', 'SetMovementMode', 'SetActorEnableCollision',
        'SetCollisionEnabled', 'SetCollisionProfile', 'SetCollisionResponse'
    )
    if ($AllowP1BWeaponPreparation) {
        $forbiddenCalls = @(
            $forbiddenCalls | Where-Object {
                $_ -notin @('GenerateWeapn', 'ChangeWeapon')
            }
        )
        Write-Output 'P1A_CHECK INFO milestone_compatibility=P1B_WEAPON_PREPARATION_ONLY'
    }
    $failureCountBefore = $failures.Count
    foreach ($file in $runtimeFiles) {
        foreach ($call in $forbiddenCalls) {
            if (Select-String -LiteralPath $file.FullName -Pattern ("\b" + [regex]::Escape($call) + "\s*\(") -Quiet) {
                Add-Failure "forbidden gameplay call '$call': $($file.FullName)"
            }
        }
        foreach ($writePattern in @(
            '\.R1AttackTarget\s*=',
            '\.TargetActor\s*='
        )) {
            if (Select-String -LiteralPath $file.FullName -Pattern $writePattern -Quiet) {
                Add-Failure "forbidden native target write '$writePattern': $($file.FullName)"
            }
        }
    }
    if ($failures.Count -eq $failureCountBefore) {
        Write-Output "P1A_CHECK PASS runtime_mutation_absence calls=$($forbiddenCalls.Count) target_writes=2"
    }

    $rootName = 'ZoeSupportFireRuntimeV1'
    $globalWrites = @(
        Select-String `
            -Path (Join-Path $scriptsRoot '*.lua'), (Join-Path $scriptsRoot 'zsf\*.lua'), (Join-Path $scriptsRoot 'zsf\combat\*.lua') `
            -Pattern '_G\s*\.' `
            -ErrorAction SilentlyContinue
    )
    if ($globalWrites.Count -gt 0) {
        Add-Failure 'direct _G project writes were found outside Runtime.acquire'
    } else {
        Write-Output "P1A_CHECK PASS global_root documented=$rootName"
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
        Write-Output 'P1A_CHECK PASS powershell_ast'
    }

    $failureCountBefore = $failures.Count
    $fixtureRoot = Join-Path $scriptsRoot 'tests\fixtures'
    foreach ($fixtureName in @(
        'p1a11-pass-reappearance.log',
        'p1a11-pass-continuous-route-change.log'
    )) {
        $fixturePath = Join-Path $fixtureRoot $fixtureName
        $fixtureOutput = @(& $targetLogChecker `
            -LogPath $fixturePath `
            -SequenceStatus PERFORMED `
            -ManualGameplayObservation PASS)
        if ($LASTEXITCODE -ne 0 -or
            ($fixtureOutput -join "`n") -notmatch 'P1A_TARGET_LOG PASS') {
            Add-Failure "P1A target log checker rejected passing fixture $fixtureName"
        }
    }

    foreach ($fixtureName in @(
        'p1a11-fail-old-route-collision.log',
        'p1a11-fail-rapid-reselection.log',
        'p1a11-fail-duplicate-selection.log',
        'p1a11-fail-unchanged-diagnostics.log',
        'p1a11-fail-stale-allow-selection.log'
    )) {
        $fixturePath = Join-Path $fixtureRoot $fixtureName
        $fixtureOutput = @(& $targetLogChecker `
            -LogPath $fixturePath `
            -SequenceStatus PERFORMED `
            -ManualGameplayObservation PASS)
        if ($LASTEXITCODE -ne 1 -or
            ($fixtureOutput -join "`n") -notmatch 'P1A_TARGET_LOG FAIL') {
            Add-Failure "P1A target log checker accepted negative fixture $fixtureName"
        }
    }

    $passingFixture = Join-Path $fixtureRoot 'p1a11-pass-reappearance.log'
    $failLog = Join-Path $testRoot 'p1a-gameplay-mutation-fail.log'
    $passingLines = [System.IO.File]::ReadAllLines($passingFixture)
    [System.IO.File]::WriteAllLines(
        $failLog,
        @($passingLines) +
            '[2026-08-01 20:00:29.0000000] [Lua] ZSF|level=ERROR|event=gameplay_mutation|operation=PullTrigger'
    )
    $failOutput = @(& $targetLogChecker `
        -LogPath $failLog `
        -SequenceStatus PERFORMED `
        -ManualGameplayObservation PASS)
    if ($LASTEXITCODE -ne 1 -or
        ($failOutput -join "`n") -notmatch 'P1A_TARGET_LOG FAIL') {
        Add-Failure 'P1A target log checker accepted gameplay mutation evidence'
    }

    $unknownLog = Join-Path $testRoot 'p1a-unknown.log'
    [System.IO.File]::WriteAllLines($unknownLog, $passingLines[0..9])
    $unknownOutput = @(& $targetLogChecker -LogPath $unknownLog)
    if ($LASTEXITCODE -ne 2 -or
        ($unknownOutput -join "`n") -notmatch 'P1A_TARGET_LOG UNKNOWN') {
        Add-Failure 'P1A target log checker did not preserve UNKNOWN evidence'
    }
    if ($failures.Count -eq $failureCountBefore) {
        Write-Output 'P1A_CHECK PASS target_log_checker pass_fail_unknown_contract'
    }

    if (-not $SkipReleaseAudit) {
        Write-Output 'P1A_CHECK invoking=Test-Release.ps1'
        & $testRelease -LuaCompiler $LuaCompiler -LuaInterpreter $LuaInterpreter
        if ($LASTEXITCODE -ne 0) {
            Add-Failure "release audit exited with $LASTEXITCODE"
        } else {
            Write-Output 'P1A_CHECK PASS release_layout_consistency'
        }
    } else {
        Write-Output 'P1A_CHECK INFO release_audit=skipped reason=owned_by_P1B_suite'
    }

    if ($failures.Count -eq 0) {
        Write-Output 'P1A_ACCEPTANCE PASS'
        $finalExit = 0
    } else {
        Write-Output "P1A_ACCEPTANCE FAIL failures=$($failures.Count)"
        $finalExit = 1
    }
} finally {
    if (Test-Path -LiteralPath $testRoot) {
        Remove-Item -LiteralPath $testRoot -Recurse -Force
    }
}
exit $finalExit
