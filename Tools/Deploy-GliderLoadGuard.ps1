[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$guardRepo = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
# Confirmed active loader from UE4SS.log. This candidate changes ONE DLL only;
# leave the Workshop download, legacy mirror, release ZIP, Steam and saves alone.
$guardInstall = 'E:/SteamLibrary/steamapps/common/Palworld/Mods/NativeMods/UE4SS/Mods/ZoeSupportFire'
$guardTarget = Join-Path $guardInstall 'dlls/main.dll'
$guardSource = Join-Path $guardRepo 'dlls/main.dll'
$guardBaseline = 'FC133A70DCB839B054B250ACB4FD89AC94CAF020620AF93748B8B56BE921AE87'
function Assert-GuardGameStopped {
    if (Get-Process 'Palworld-Win64-Shipping','Palworld' -ErrorAction SilentlyContinue) {
        throw 'Exit Palworld before replacing the glider guard DLL.'
    }
}
Assert-GuardGameStopped
$guardProtected = @('Scripts/main.lua','Scripts/zsf/bootstrap.lua',
    'Scripts/zsf/deferred_bootstrap.lua','Scripts/zsf/runtime.lua',
    'Scripts/zsf/zoe_observer.lua','Scripts/zsf/ue.lua','Scripts/zsf/api.lua',
    'Scripts/zsf/hook_registry.lua','Scripts/zsf/logger.lua','Scripts/zsf/glider_probe.lua',
    'Scripts/zsf/party_recovery.lua','Scripts/zsf/helicopter/service.lua')
$guardProtectedHashes = @{}
foreach ($guardFile in $guardProtected) {
    $guardInstalledHash = (Get-FileHash -LiteralPath (Join-Path $guardInstall $guardFile)).Hash
    if ($guardInstalledHash -ne (Get-FileHash -LiteralPath (Join-Path $guardRepo $guardFile)).Hash) {
        throw "Protected source/install baseline differs: $guardFile"
    }
    $guardProtectedHashes[$guardFile] = $guardInstalledHash
}
$guardBeforeHash = (Get-FileHash -LiteralPath $guardTarget).Hash
$guardAfterHash = (Get-FileHash -LiteralPath $guardSource).Hash
if ($guardBeforeHash -eq $guardAfterHash) { Write-Output "GLIDER_GUARD_DEPLOY already_current sha256=$guardAfterHash"; return }
if ($guardBeforeHash -ne $guardBaseline) { throw 'Installed DLL no longer matches the audited baseline; do not overwrite it.' }
$guardDllText = [Text.Encoding]::ASCII.GetString([IO.File]::ReadAllBytes($guardSource))
foreach ($guardMarker in @('STALE_BLOCKED','CURRENT_ALLOWED','DISABLED_UNVERIFIED_CAPTURE','ZSF_NativeDamageRouteV2')) {
    if (-not $guardDllText.Contains($guardMarker)) { throw "Expected guard/bridge marker missing: $guardMarker" }
}
& (Join-Path $PSScriptRoot 'Test-NativeBridgeLifecycle.ps1') -Case glider_contract
& (Join-Path $PSScriptRoot 'Test-NativeBridgeUE4SSContract.ps1') -BridgeDll $guardSource
$guardBackup = Join-Path $guardRepo ('Build/GliderGuardInstall-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
New-Item -ItemType Directory -Path $guardBackup | Out-Null
Copy-Item -LiteralPath $guardTarget -Destination (Join-Path $guardBackup 'main.dll')
if ((Get-FileHash -LiteralPath (Join-Path $guardBackup 'main.dll')).Hash -ne $guardBeforeHash) {
    throw 'DLL backup verification failed'
}
$guardLog = Join-Path (Split-Path -Parent $guardTarget) 'zoe-glider-guard.log'
if (Test-Path -LiteralPath $guardLog) {
    Copy-Item -LiteralPath $guardLog -Destination (Join-Path $guardBackup 'zoe-glider-guard-before.log')
}
[pscustomobject]@{ Target=$guardTarget; OriginalHash=$guardBeforeHash; InstalledHash=$guardAfterHash;
    ProtectedHashes=$guardProtectedHashes; Scope='active_loader_dll_only'; LiveVerified=$false } |
    Export-Clixml -LiteralPath (Join-Path $guardBackup 'manifest.xml')
Assert-GuardGameStopped
if ((Get-FileHash -LiteralPath $guardTarget).Hash -ne $guardBeforeHash -or
    (Get-FileHash -LiteralPath $guardSource).Hash -ne $guardAfterHash) {
    throw 'DLL changed during verification; refusing deployment'
}
Copy-Item -LiteralPath $guardSource -Destination $guardTarget -Force
if ((Get-FileHash -LiteralPath $guardTarget).Hash -ne $guardAfterHash) { throw "DLL install mismatch; backup=$guardBackup" }
foreach ($guardFile in $guardProtected) {
    if ((Get-FileHash -LiteralPath (Join-Path $guardInstall $guardFile)).Hash -ne $guardProtectedHashes[$guardFile]) {
        throw "Protected Lua changed during deployment: $guardFile"
    }
}
Write-Output "GLIDER_GUARD_DEPLOY PASS files=1 roots=1 protected_lua=$($guardProtected.Count) sha256=$guardAfterHash backup=$guardBackup"
