[CmdletBinding()]
param(
    [string]$OutputRoot,
    [string]$LuaCompiler,
    [string]$LuaInterpreter,
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$repoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
if ([string]::IsNullOrWhiteSpace($LuaCompiler)) {
    $compilerCommand = Get-Command 'luac' -ErrorAction SilentlyContinue
    if ($null -eq $compilerCommand) {
        throw 'luac is required to build the scan-performance A/B package'
    }
    $LuaCompiler = $compilerCommand.Source
}
if ([string]::IsNullOrWhiteSpace($LuaInterpreter)) {
    $interpreterCommand = Get-Command 'lua' -ErrorAction SilentlyContinue
    if ($null -eq $interpreterCommand) {
        throw 'lua is required to validate the scan-performance A/B package'
    }
    $LuaInterpreter = $interpreterCommand.Source
}
if (-not (Test-Path -LiteralPath $LuaCompiler -PathType Leaf)) {
    throw "Lua compiler is missing: $LuaCompiler"
}
if (-not (Test-Path -LiteralPath $LuaInterpreter -PathType Leaf)) {
    throw "Lua interpreter is missing: $LuaInterpreter"
}
if ([string]::IsNullOrWhiteSpace($OutputRoot)) {
    $OutputRoot = Join-Path $repoRoot 'Build\ScanPerformanceAB-01a00966'
}
$outputFull = [IO.Path]::GetFullPath($OutputRoot)
$buildRoot = [IO.Path]::GetFullPath((Join-Path $repoRoot 'Build')).TrimEnd('\') + '\'
if (-not $outputFull.StartsWith($buildRoot, [StringComparison]::OrdinalIgnoreCase)) {
    throw "A/B output must stay under the repository Build directory: $outputFull"
}
if (Test-Path -LiteralPath $outputFull) {
    if (-not $Force) {
        throw "A/B output already exists; pass -Force to replace it: $outputFull"
    }
    $outputItem = Get-Item -LiteralPath $outputFull -Force
    if (($outputItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw "Refusing to replace a reparse-point A/B output: $outputFull"
    }
    Remove-Item -LiteralPath $outputFull -Recurse -Force
}

$scratchParent = [IO.Path]::GetFullPath((Join-Path $repoRoot '.zsf-test'))
New-Item -ItemType Directory -Path $scratchParent -Force | Out-Null
$scratchRoot = Join-Path $scratchParent (
    'scan-performance-ab-' + [Guid]::NewGuid().ToString('N')
)
$scratchFull = [IO.Path]::GetFullPath($scratchRoot)
$scratchPrefix = $scratchParent.TrimEnd('\') + '\'
if (-not $scratchFull.StartsWith($scratchPrefix, [StringComparison]::OrdinalIgnoreCase)) {
    throw "Unsafe A/B scratch path: $scratchFull"
}

try {
    $releaseBuilder = Join-Path $PSScriptRoot 'Build-P2WorkshopRelease.ps1'
    & $releaseBuilder `
        -OutputRoot $scratchFull `
        -LuaCompiler $LuaCompiler `
        -LuaInterpreter $LuaInterpreter

    $baseStage = Join-Path $scratchFull 'ZoeSupportFire-0.5.2-Workshop'
    if (-not (Test-Path -LiteralPath $baseStage -PathType Container)) {
        throw "Validated base stage is missing: $baseStage"
    }

    New-Item -ItemType Directory -Path $outputFull | Out-Null
    $profiles = @(
        [pscustomobject]@{
            Id = 'A-control'
            ModName = '조이 강화 모드 [상시 스캔 A 대조군]'
            Main = Join-Path $repoRoot 'TestModes\ScanPerformanceAB\main.control.lua'
            Profile = 'CONTROL'
        },
        [pscustomobject]@{
            Id = 'B-bounded-idle'
            ModName = '조이 강화 모드 [상시 스캔 B 휴면군]'
            Main = Join-Path $repoRoot 'TestModes\ScanPerformanceAB\main.bounded-idle.lua'
            Profile = 'IDLE_AFTER_INITIAL_RECOVERY'
        }
    )

    foreach ($profile in $profiles) {
        $stage = Join-Path $outputFull $profile.Id
        Copy-Item -LiteralPath $baseStage -Destination $stage -Recurse
        $workshopMetadata = Join-Path $stage '.workshop.json'
        if (Test-Path -LiteralPath $workshopMetadata -PathType Leaf) {
            Remove-Item -LiteralPath $workshopMetadata -Force
        }
        Copy-Item -LiteralPath $profile.Main `
            -Destination (Join-Path $stage 'Scripts\main.lua') -Force

        $infoPath = Join-Path $stage 'Info.json'
        $info = Get-Content -LiteralPath $infoPath -Raw -Encoding UTF8 |
            ConvertFrom-Json
        $info.ModName = $profile.ModName
        $info | ConvertTo-Json -Depth 10 |
            Set-Content -LiteralPath $infoPath -Encoding UTF8

        $profileRecord = [ordered]@{
            thread_id = '01a00966-37eb-74b3-9fc0-a3e3c4a29bda'
            task_title = '상시 스캔 렉 원인 점검'
            profile_id = $profile.Id
            party_watchdog_profile = $profile.Profile
            package_name = 'ZoeSupportFire'
            version = '0.5.2'
        }
        $profileRecord | ConvertTo-Json |
            Set-Content -LiteralPath (Join-Path $stage 'TEST_PROFILE.json') `
                -Encoding UTF8

        foreach ($luaFile in Get-ChildItem -LiteralPath (Join-Path $stage 'Scripts') `
            -Recurse -File -Filter '*.lua') {
            & $LuaCompiler -p $luaFile.FullName
            if ($LASTEXITCODE -ne 0) {
                throw "Lua syntax validation failed: $($luaFile.FullName)"
            }
        }

        $zipPath = Join-Path $outputFull ($profile.Id + '.zip')
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        [System.IO.Compression.ZipFile]::CreateFromDirectory(
            $stage,
            $zipPath,
            [System.IO.Compression.CompressionLevel]::Optimal,
            $false
        )
        (Get-FileHash -LiteralPath $zipPath -Algorithm SHA256).Hash |
            Set-Content -LiteralPath ($zipPath + '.sha256') -Encoding ASCII
    }

    $controlRoot = Join-Path $outputFull 'A-control'
    $boundedRoot = Join-Path $outputFull 'B-bounded-idle'
    $controlHashes = @{}
    Get-ChildItem -LiteralPath $controlRoot -Recurse -File | ForEach-Object {
        $relative = $_.FullName.Substring($controlRoot.Length + 1).Replace('\', '/')
        $controlHashes[$relative] = (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash
    }
    $differences = [System.Collections.Generic.List[string]]::new()
    Get-ChildItem -LiteralPath $boundedRoot -Recurse -File | ForEach-Object {
        $relative = $_.FullName.Substring($boundedRoot.Length + 1).Replace('\', '/')
        $hash = (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash
        if (-not $controlHashes.ContainsKey($relative) -or
            $controlHashes[$relative] -ne $hash) {
            $differences.Add($relative)
        }
        $controlHashes.Remove($relative)
    }
    foreach ($missing in $controlHashes.Keys) {
        $differences.Add([string]$missing)
    }
    $actualDifferences = @($differences | Sort-Object -Unique)
    $expectedDifferences = @('Info.json', 'Scripts/main.lua', 'TEST_PROFILE.json')
    $differenceCheck = @(Compare-Object $expectedDifferences $actualDifferences)
    if ($differenceCheck.Count -ne 0) {
        throw "Unexpected A/B file differences: $($actualDifferences -join ', ')"
    }

    Copy-Item -LiteralPath (Join-Path $repoRoot 'TestModes\ScanPerformanceAB\README_KO.md') `
        -Destination (Join-Path $outputFull 'README_KO.md')
    Copy-Item -LiteralPath (Join-Path $repoRoot 'TestModes\ScanPerformanceAB\SAVE_BASELINE.json') `
        -Destination (Join-Path $outputFull 'SAVE_BASELINE.json')
    [ordered]@{
        thread_id = '01a00966-37eb-74b3-9fc0-a3e3c4a29bda'
        expected_different_files = $expectedDifferences
        actual_different_files = $actualDifferences
        control_main_sha256 = (Get-FileHash `
            -LiteralPath (Join-Path $controlRoot 'Scripts\main.lua') `
            -Algorithm SHA256).Hash
        bounded_main_sha256 = (Get-FileHash `
            -LiteralPath (Join-Path $boundedRoot 'Scripts\main.lua') `
            -Algorithm SHA256).Hash
    } | ConvertTo-Json -Depth 5 |
        Set-Content -LiteralPath (Join-Path $outputFull 'AB_COMPARISON.json') `
            -Encoding UTF8

    Write-Output "SCAN_PERF_AB PASS output=$outputFull"
    Write-Output "SCAN_PERF_AB profiles=A-control,B-bounded-idle"
    Write-Output "SCAN_PERF_AB differences=$($actualDifferences -join ',')"
}
finally {
    if (Test-Path -LiteralPath $scratchFull) {
        $resolvedScratch = [IO.Path]::GetFullPath($scratchFull)
        if (-not $resolvedScratch.StartsWith(
            $scratchPrefix,
            [StringComparison]::OrdinalIgnoreCase
        )) {
            throw "Refusing unsafe scratch cleanup: $resolvedScratch"
        }
        Remove-Item -LiteralPath $resolvedScratch -Recurse -Force
    }
}
