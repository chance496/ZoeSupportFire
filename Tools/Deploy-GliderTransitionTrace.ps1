[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$traceRepo = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
# UE4SS.log from the last run explicitly identifies this as its Mods directory.
# Leave the legacy mirror and Steam Workshop download entirely unchanged.
$traceInstall = 'E:/SteamLibrary/steamapps/common/Palworld/Mods/NativeMods/UE4SS/Mods/ZoeSupportFire'
$traceProfile = Join-Path $traceRepo 'TestModes/GliderTransitionTrace'
$traceProtected = @('Scripts/zsf/bootstrap.lua','Scripts/zsf/deferred_bootstrap.lua',
    'Scripts/zsf/runtime.lua','Scripts/zsf/zoe_observer.lua','Scripts/zsf/ue.lua',
    'Scripts/zsf/api.lua','Scripts/zsf/hook_registry.lua','Scripts/zsf/logger.lua',
    'Scripts/zsf/glider_probe.lua','Scripts/zsf/party_recovery.lua',
    'Scripts/zsf/helicopter/service.lua')
$traceFiles = @('Scripts/main.lua','Scripts/zsf_test/glider_transition_trace.lua')
function Assert-TraceGameStopped {
    if (Get-Process 'Palworld-Win64-Shipping','Palworld' -ErrorAction SilentlyContinue) {
        throw 'Exit Palworld before installing the diagnostic overlay.'
    }
}
Assert-TraceGameStopped
foreach ($traceFile in @('Scripts/main.lua') + $traceProtected) {
    if ((Get-FileHash -LiteralPath (Join-Path $traceRepo $traceFile)).Hash -ne
        (Get-FileHash -LiteralPath (Join-Path $traceInstall $traceFile)).Hash) {
        throw "Installed file differs from the tested baseline: $traceFile"
    }
}
Push-Location -LiteralPath $traceRepo
try {
    & lua (Join-Path $traceProfile 'tests/trace_test.lua')
    if ($LASTEXITCODE -ne 0) { throw 'Diagnostic tests failed' }
} finally { Pop-Location }
foreach ($traceFile in $traceFiles) {
    & luac -p (Join-Path $traceProfile $traceFile)
    if ($LASTEXITCODE -ne 0) { throw "Diagnostic syntax failed: $traceFile" }
}
$traceBackup = Join-Path $traceRepo ('Build/GliderTraceInstall-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
New-Item -ItemType Directory -Path $traceBackup | Out-Null
$traceManifest = @(foreach ($traceFile in $traceFiles) {
    $traceTarget = Join-Path $traceInstall $traceFile
    $traceExisted = Test-Path -LiteralPath $traceTarget -PathType Leaf
    $traceOriginalHash = $null
    if ($traceExisted) {
        $traceOriginalHash = (Get-FileHash -LiteralPath $traceTarget).Hash
        $traceOriginal = Join-Path $traceBackup $traceFile
        New-Item -ItemType Directory -Path (Split-Path -Parent $traceOriginal) -Force | Out-Null
        Copy-Item -LiteralPath $traceTarget -Destination $traceOriginal
    }
    [pscustomobject]@{ Target=$traceTarget; Existed=$traceExisted;
        OriginalHash=$traceOriginalHash;
        DiagnosticHash=(Get-FileHash -LiteralPath (Join-Path $traceProfile $traceFile)).Hash }
})
$traceManifest | Export-Clixml -LiteralPath (Join-Path $traceBackup 'manifest.xml')
$traceLog = 'E:/SteamLibrary/steamapps/common/Palworld/Mods/NativeMods/UE4SS/UE4SS.log'
if (Test-Path -LiteralPath $traceLog) {
    Copy-Item -LiteralPath $traceLog -Destination (Join-Path $traceBackup 'UE4SS-before-test.log')
}
Assert-TraceGameStopped
foreach ($traceFile in $traceFiles) {
    $traceTarget = Join-Path $traceInstall $traceFile
    New-Item -ItemType Directory -Path (Split-Path -Parent $traceTarget) -Force | Out-Null
    Copy-Item -LiteralPath (Join-Path $traceProfile $traceFile) -Destination $traceTarget -Force
    if ((Get-FileHash -LiteralPath $traceTarget).Hash -ne
        (Get-FileHash -LiteralPath (Join-Path $traceProfile $traceFile)).Hash) {
        throw "Diagnostic install verification failed: $traceFile; backup=$traceBackup"
    }
}
foreach ($traceFile in $traceProtected) {
    if ((Get-FileHash -LiteralPath (Join-Path $traceRepo $traceFile)).Hash -ne
        (Get-FileHash -LiteralPath (Join-Path $traceInstall $traceFile)).Hash) {
        throw "Protected production code changed: $traceFile"
    }
}
Write-Output "GLIDER_TRACE_INSTALL PASS files=2 roots=1 protected=11 selection_hooks=false backup=$traceBackup"
$traceManifest | Format-Table -Property Target,DiagnosticHash
