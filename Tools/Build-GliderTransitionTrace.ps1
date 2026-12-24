[CmdletBinding()]
param([switch]$SelectionHooks)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$traceRepo = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$traceProfile = Join-Path $traceRepo 'TestModes/GliderTransitionTrace'
Push-Location -LiteralPath $traceRepo
try {
    & lua (Join-Path $traceProfile 'tests/trace_test.lua')
    if ($LASTEXITCODE -ne 0) { throw 'Glider trace tests failed' }
    foreach ($traceFile in @(Get-ChildItem -LiteralPath (Join-Path $traceProfile 'Scripts') -Recurse -File -Filter '*.lua')) {
        & luac -p $traceFile.FullName
        if ($LASTEXITCODE -ne 0) { throw "Invalid diagnostic Lua: $($traceFile.FullName)" }
    }
    $traceName = 'GliderTransitionTrace-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + [guid]::NewGuid().ToString('N').Substring(0, 8)
    $traceOutput = Join-Path $traceRepo ('Build/' + $traceName)
    # A fresh staging directory only. Never copy to game/workshop or replace
    # a previous candidate, release, save, PAK or DLL from this builder.
    if (Test-Path -LiteralPath $traceOutput) { throw "Output already exists: $traceOutput" }
    New-Item -ItemType Directory -Path $traceOutput | Out-Null
    Copy-Item -LiteralPath (Join-Path $traceRepo 'Scripts') -Destination $traceOutput -Recurse
    Copy-Item -LiteralPath (Join-Path $traceProfile 'Scripts/main.lua') -Destination (Join-Path $traceOutput 'Scripts/main.lua')
    Copy-Item -LiteralPath (Join-Path $traceProfile 'Scripts/zsf_test') -Destination (Join-Path $traceOutput 'Scripts') -Recurse
    if ($SelectionHooks) {
        $traceMain = Join-Path $traceOutput 'Scripts/main.lua'
        $traceText = Get-Content -LiteralPath $traceMain -Raw
        $traceAnchor = 'enabled = true, selection_hooks = false'
        if ([regex]::Matches($traceText, [regex]::Escape($traceAnchor)).Count -ne 1) {
            throw 'Selection hook opt-in anchor is not unique'
        }
        $traceText.Replace($traceAnchor, 'enabled = true, selection_hooks = true') |
            Set-Content -LiteralPath $traceMain -Encoding utf8
    }
    foreach ($traceSource in @(Get-ChildItem -LiteralPath (Join-Path $traceRepo 'Scripts') -Recurse -File)) {
        $traceRelative = $traceSource.FullName.Substring($traceRepo.Length + 1)
        if ($traceRelative.Replace('\', '/') -eq 'Scripts/main.lua') { continue }
        $traceCandidate = Join-Path $traceOutput $traceRelative
        if ((Get-FileHash -LiteralPath $traceSource.FullName).Hash -ne (Get-FileHash -LiteralPath $traceCandidate).Hash) {
            throw "Diagnostic changed production code: $traceRelative"
        }
    }
    & luac -p (Join-Path $traceOutput 'Scripts/main.lua')
    if ($LASTEXITCODE -ne 0) { throw 'Staged entry point has invalid syntax' }
    Write-Output "GLIDER_TRACE_BUILD PASS selection_hooks=$($SelectionHooks.IsPresent) output=$traceOutput"
} finally { Pop-Location }
