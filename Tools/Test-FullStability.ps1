[CmdletBinding()]
param(
    [string]$LuaInterpreter = 'lua',
    [string]$LuaCompiler = 'luac',
    [switch]$IncludeNative
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$auditRepo = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$auditScripts = Join-Path $auditRepo 'Scripts'
$auditResults = [System.Collections.Generic.List[object]]::new()

& (Join-Path $PSScriptRoot 'Test-LuaLint.ps1') -ScriptsRoot $auditScripts
& (Join-Path $PSScriptRoot 'Test-UE4SSLoadOrder.ps1')
& (Join-Path $PSScriptRoot 'tests/Test-PakCompatibilityGate.ps1')

function Invoke-AuditLua {
    param([string]$Name, [string]$Path, [string]$WorkingDirectory, [switch]$Syntax)
    Push-Location -LiteralPath $WorkingDirectory
    try {
        if ($Syntax) { $output = @(& $LuaCompiler -p $Path 2>&1) }
        else { $output = @(& $LuaInterpreter $Path 2>&1) }
        $code = $LASTEXITCODE
        $auditResults.Add([pscustomobject]@{
            Name = $Name; Passed = ($code -eq 0); ExitCode = $code
            Output = ($output -join [Environment]::NewLine)
        })
        if ($code -ne 0) { Write-Output "FAIL $Name"; $output | Write-Output }
        elseif (-not $Syntax) { Write-Output "PASS $Name" }
    } finally { Pop-Location }
}

$auditLuaFiles = @(Get-ChildItem -LiteralPath $auditScripts -Recurse -File -Filter '*.lua')
foreach ($file in $auditLuaFiles) {
    Invoke-AuditLua -Name "syntax:$($file.FullName.Substring($auditRepo.Length + 1))" `
        -Path $file.FullName -WorkingDirectory $auditRepo -Syntax
}
Invoke-AuditLua -Name 'integrated:run.lua' -Path (Join-Path $auditScripts 'tests/run.lua') `
    -WorkingDirectory $auditScripts
$auditTests = @(Get-ChildItem -LiteralPath (Join-Path $auditScripts 'tests') -File `
    -Filter '*_test.lua' | Sort-Object Name)
foreach ($file in $auditTests) {
    $working = $auditScripts
    if ($file.Name -in @('p1c_production_hygiene_test.lua', 'p2_logger_production_level_test.lua')) {
        $working = $auditRepo
    }
    Invoke-AuditLua -Name "standalone:$($file.Name)" -Path $file.FullName -WorkingDirectory $working
}
if ($IncludeNative) {
    foreach ($case in @('lifecycle_contract', 'hardening_contract', 'promotion_contract', 'glider_contract', 'glider_trace_contract', 'native_game_contract', 'stamina_contract', 'hook_abi_contract')) {
        try {
            $output = @(& (Join-Path $PSScriptRoot 'Test-NativeBridgeLifecycle.ps1') -Case $case)
            $auditResults.Add([pscustomobject]@{ Name = "native:$case"; Passed = $true; Output = ($output -join "`n") })
            $output | Write-Output
        } catch {
            $auditResults.Add([pscustomobject]@{ Name = "native:$case"; Passed = $false; Output = $_.ToString() })
            Write-Output "FAIL native:$case $_"
        }
    }
}
$auditBuild = Join-Path $auditRepo 'Build/FullStabilityAudit'
New-Item -ItemType Directory -Force -Path $auditBuild | Out-Null
$auditResults | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $auditBuild 'latest-tests.json') -Encoding utf8
$failed = @($auditResults | Where-Object { -not $_.Passed })
Write-Output "FULL_STABILITY syntax=$($auditLuaFiles.Count) standalone=$($auditTests.Count) integrated=1 failures=$($failed.Count)"
if ($failed.Count -gt 0) { throw "$($failed.Count) stability check(s) failed; see Build/FullStabilityAudit/latest-tests.json" }
