[CmdletBinding()]
param(
    [string]$LuaCompiler,
    [string]$LuaInterpreter,
    [switch]$AllowP1BWeaponPreparation,
    [switch]$AllowP1C0Observation
)

$ErrorActionPreference = 'Stop'
$sourceRoot = Split-Path -Parent $PSScriptRoot
$testP0 = Join-Path $PSScriptRoot 'Test-P0.ps1'
$runId = '{0}-{1}' -f $PID, [Guid]::NewGuid().ToString('N')
$controllerRoot = [System.IO.Path]::GetFullPath(
    (Join-Path $sourceRoot (Join-Path '.zsf-test' ("concurrency-$runId")))
)
$safePrefix = [System.IO.Path]::GetFullPath($sourceRoot).TrimEnd('\') + '\'
if (-not $controllerRoot.StartsWith(
    $safePrefix,
    [System.StringComparison]::OrdinalIgnoreCase
)) {
    throw "Unsafe concurrency workspace path: $controllerRoot"
}

function Resolve-OptionalToolArgument {
    param(
        [string]$Explicit,
        [string]$EnvironmentName
    )
    if ($Explicit) {
        return $Explicit
    }
    return [System.Environment]::GetEnvironmentVariable($EnvironmentName)
}

$LuaCompiler = Resolve-OptionalToolArgument `
    -Explicit $LuaCompiler `
    -EnvironmentName 'ZSF_LUA54_LUAC'
$LuaInterpreter = Resolve-OptionalToolArgument `
    -Explicit $LuaInterpreter `
    -EnvironmentName 'ZSF_LUA54_LUA'

New-Item -ItemType Directory -Path $controllerRoot -Force | Out-Null
try {
    $processes = @()
    foreach ($index in 1..2) {
        $stdout = Join-Path $controllerRoot "run-$index.stdout.log"
        $stderr = Join-Path $controllerRoot "run-$index.stderr.log"
        $arguments = @(
            '-NoProfile',
            '-ExecutionPolicy', 'Bypass',
            '-File', $testP0
        )
        if ($LuaCompiler) {
            $arguments += @('-LuaCompiler', $LuaCompiler)
        }
        if ($LuaInterpreter) {
            $arguments += @('-LuaInterpreter', $LuaInterpreter)
        }
        if ($AllowP1BWeaponPreparation) {
            $arguments += '-AllowP1BWeaponPreparation'
        }
        if ($AllowP1C0Observation) {
            $arguments += '-AllowP1C0Observation'
        }
        $process = Start-Process `
            -FilePath 'powershell.exe' `
            -ArgumentList $arguments `
            -PassThru `
            -RedirectStandardOutput $stdout `
            -RedirectStandardError $stderr `
            -WindowStyle Hidden
        $processHandle = $process.Handle
        $processes += [pscustomobject]@{
            Index = $index
            Process = $process
            ProcessHandle = $processHandle
            Stdout = $stdout
            Stderr = $stderr
        }
    }

    foreach ($entry in $processes) {
        $entry.Process.WaitForExit()
        $entry.Process.Refresh()
    }

    $workspaceIds = [System.Collections.Generic.HashSet[string]]::new()
    foreach ($entry in $processes) {
        $stdoutText = [System.IO.File]::ReadAllText($entry.Stdout)
        $stderrText = [System.IO.File]::ReadAllText($entry.Stderr)
        Write-Output "CONCURRENCY RUN index=$($entry.Index) exit=$($entry.Process.ExitCode)"
        Write-Output $stdoutText.TrimEnd()
        if ($stderrText) {
            Write-Output $stderrText.TrimEnd()
        }
        if ($entry.Process.ExitCode -ne 0) {
            throw "Concurrent Test-P0 run $($entry.Index) failed"
        }
        if ($stdoutText -notmatch 'CHECK INFO test_workspace id=([^\r\n]+)') {
            throw "Concurrent Test-P0 run $($entry.Index) did not report its workspace"
        }
        if (-not $workspaceIds.Add($Matches[1])) {
            throw 'Concurrent Test-P0 runs reused the same workspace'
        }
        if ($stdoutText -notmatch 'P0_ACCEPTANCE PASS') {
            throw "Concurrent Test-P0 run $($entry.Index) did not pass"
        }
    }

    if ($workspaceIds.Count -ne 2) {
        throw 'Expected two distinct concurrent validation workspaces'
    }
    Write-Output 'P0_CONCURRENCY PASS runs=2 distinct_workspaces=2'
} finally {
    if (Test-Path -LiteralPath $controllerRoot) {
        Remove-Item -LiteralPath $controllerRoot -Recurse -Force
    }
}
exit 0
