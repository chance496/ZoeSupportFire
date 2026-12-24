[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('Prepare','Install','Collect','Restore')][string]$Operation,
    [ValidateSet('baseline','no_restriction','no_partner_setup','no_warmup','no_helicopter')][string]$Mode = 'baseline',
    [string]$BackupName
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$causeRepo = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$causeRoot = 'E:/SteamLibrary/steamapps/common/Palworld/Mods/NativeMods/UE4SS/Mods/ZoeSupportFire'
$causeBuild = Join-Path $causeRepo 'Build/GliderCauseTrace'
$causeProfile = Join-Path $causeRepo 'TestModes/GliderCauseTrace'
$causeFiles = @('dlls/main.dll','Scripts/main.lua','Scripts/zsf_test/glider_cause_profile.lua')
$causeProtected = @('Scripts/zsf/bootstrap.lua','Scripts/zsf/deferred_bootstrap.lua',
    'Scripts/zsf/runtime.lua','Scripts/zsf/zoe_observer.lua','Scripts/zsf/ue.lua',
    'Scripts/zsf/api.lua','Scripts/zsf/hook_registry.lua','Scripts/zsf/logger.lua',
    'Scripts/zsf/glider_probe.lua','Scripts/zsf/party_recovery.lua','Scripts/zsf/helicopter/service.lua',
    'Scripts/zsf/user_config.lua','Scripts/zsf/mod_options_bridge.lua','Scripts/zsf/combat/dodge_counter.lua')
function Assert-CauseStopped {
    if (Get-Process 'Palworld-Win64-Shipping','Palworld' -ErrorAction SilentlyContinue) {
        throw 'Fully exit Palworld before installing, collecting or restoring a comparison run.'
    }
}
function Assert-CauseProtected {
    foreach ($relative in $causeProtected) {
        if ((Get-FileHash -LiteralPath (Join-Path $causeRoot $relative)).Hash -ne
            (Get-FileHash -LiteralPath (Join-Path $causeRepo $relative)).Hash) {
            throw "Protected source/install file differs: $relative"
        }
    }
}
if ($Operation -eq 'Prepare') {
    Push-Location -LiteralPath $causeRepo
    try {
        & lua (Join-Path $causeProfile 'tests/profile_test.lua')
        if ($LASTEXITCODE -ne 0) { throw 'Lua comparison contract failed' }
    } finally { Pop-Location }
    & (Join-Path $PSScriptRoot 'Build-NativeDodgeBridge.ps1') -Configuration Release `
        -GliderCauseTrace -ArtifactDirectory (Join-Path $causeBuild 'dlls')
    $template = Get-Content -LiteralPath (Join-Path $causeProfile 'Scripts/main.lua') -Raw
    if ([regex]::Matches($template, '"baseline"').Count -ne 1) { throw 'Unexpected comparison template' }
    foreach ($variant in @('baseline','no_restriction','no_partner_setup','no_warmup','no_helicopter')) {
        $variantRoot = Join-Path $causeBuild $variant
        New-Item -ItemType Directory -Force -Path (Join-Path $variantRoot 'Scripts/zsf_test'),(Join-Path $variantRoot 'dlls') | Out-Null
        # Mechanical staging, not a production-source rewrite.
        $template.Replace('"baseline"', ('"' + $variant + '"')) |
            Set-Content -LiteralPath (Join-Path $variantRoot 'Scripts/main.lua') -Encoding utf8
        Copy-Item -LiteralPath (Join-Path $causeProfile $causeFiles[2]) -Destination (Join-Path $variantRoot $causeFiles[2]) -Force
        Copy-Item -LiteralPath (Join-Path $causeBuild 'dlls/main.dll') -Destination (Join-Path $variantRoot 'dlls/main.dll') -Force
        foreach ($relative in $causeFiles | Where-Object { $_.EndsWith('.lua') }) {
            & luac -p (Join-Path $variantRoot $relative)
            if ($LASTEXITCODE -ne 0) { throw "Staged Lua syntax failed: $variant $relative" }
        }
    }
    Write-Output 'GLIDER_CAUSE_PREPARE PASS variants=5 production_dll_unchanged=true'
    return
}
Assert-CauseStopped
if ($Operation -eq 'Install') {
    Assert-CauseProtected
    foreach ($relative in @('dlls/main.dll','Scripts/main.lua')) {
        if ((Get-FileHash -LiteralPath (Join-Path $causeRoot $relative)).Hash -ne
            (Get-FileHash -LiteralPath (Join-Path $causeRepo $relative)).Hash) {
            throw 'Restore the previous diagnostic run first; do not overwrite a changed installation.'
        }
    }
    foreach ($input in @(Import-Clixml -LiteralPath (Join-Path $causeBuild 'dlls/build-inputs.xml'))) {
        if ((Get-FileHash -LiteralPath $input.Path).Hash -ne $input.Hash) { throw 'Diagnostic artifact is stale; Prepare again.' }
    }
    if ((Get-FileHash -LiteralPath (Join-Path $causeProfile $causeFiles[2])).Hash -ne
        (Get-FileHash -LiteralPath (Join-Path $causeBuild "$Mode/$($causeFiles[2])")).Hash) { throw 'Staged Lua helper is stale.' }
    if ((Get-FileHash -LiteralPath (Join-Path $causeBuild 'dlls/main.dll')).Hash -ne
        (Get-FileHash -LiteralPath (Join-Path $causeBuild "$Mode/dlls/main.dll")).Hash) { throw 'Staged diagnostic DLL differs from the verified build.' }
    $expectedMain = (Get-Content -LiteralPath (Join-Path $causeProfile 'Scripts/main.lua') -Raw).
        Replace('"baseline"', ('"' + $Mode + '"')).TrimEnd()
    if ((Get-Content -LiteralPath (Join-Path $causeBuild "$Mode/Scripts/main.lua") -Raw).TrimEnd() -cne $expectedMain) {
        throw 'Staged comparison entry point is stale or uses a different mode.'
    }
    $causeBackup = Join-Path $causeRepo ('Build/GliderCauseInstall-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
    New-Item -ItemType Directory -Path $causeBackup | Out-Null
    $entries = @(foreach ($relative in $causeFiles) {
        $target = Join-Path $causeRoot $relative
        $candidate = Join-Path $causeBuild "$Mode/$relative"
        if (-not (Test-Path -LiteralPath $candidate -PathType Leaf)) { throw "Missing staged file: $relative" }
        $existed = Test-Path -LiteralPath $target -PathType Leaf
        $originalHash = $null
        if ($existed) {
            $originalHash = (Get-FileHash -LiteralPath $target).Hash
            $backup = Join-Path $causeBackup $relative
            New-Item -ItemType Directory -Path (Split-Path -Parent $backup) -Force | Out-Null
            Copy-Item -LiteralPath $target -Destination $backup
            if ((Get-FileHash -LiteralPath $backup).Hash -ne $originalHash) { throw 'Backup hash mismatch' }
        }
        [pscustomobject]@{ Relative=$relative; Target=$target; Existed=$existed;
            OriginalHash=$originalHash; DiagnosticHash=(Get-FileHash -LiteralPath $candidate).Hash }
    })
    [pscustomobject]@{ Mode=$Mode; Entries=$entries; LiveVerified=$false; Scope='active_loader_only' } |
        Export-Clixml -LiteralPath (Join-Path $causeBackup 'manifest.xml')
    # Preserve logs that the next game launch will normally replace.
    foreach ($log in @((Join-Path (Split-Path -Parent $causeRoot) '../UE4SS.log'),
        (Join-Path $causeRoot 'dlls/zoe-glider-guard.log'),(Join-Path $causeRoot 'dlls/glider-cause-trace.log'))) {
        if (Test-Path -LiteralPath $log) { Copy-Item -LiteralPath $log -Destination (Join-Path $causeBackup ('before-' + [IO.Path]::GetFileName($log))) }
    }
    Assert-CauseStopped
    foreach ($entry in $entries) {
        if ($entry.Existed -and (Get-FileHash -LiteralPath $entry.Target).Hash -ne $entry.OriginalHash) { throw 'Install target changed during preflight' }
        if (-not $entry.Existed -and (Test-Path -LiteralPath $entry.Target)) { throw 'A new install target appeared during preflight' }
    }
    foreach ($entry in $entries) {
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $entry.Target) | Out-Null
        Copy-Item -LiteralPath (Join-Path $causeBuild "$Mode/$($entry.Relative)") -Destination $entry.Target -Force
        if ((Get-FileHash -LiteralPath $entry.Target).Hash -ne $entry.DiagnosticHash) { throw 'Installed hash mismatch' }
    }
    Assert-CauseProtected
    Write-Output "GLIDER_CAUSE_INSTALL PASS mode=$Mode files=3 protected=14 backup=$causeBackup"
    return
}
if ($BackupName -notmatch '^GliderCauseInstall-\d{8}-\d{6}$') { throw 'Use the exact GliderCauseInstall backup name.' }
$causeBackup = Join-Path $causeRepo ('Build/' + $BackupName)
$manifest = Import-Clixml -LiteralPath (Join-Path $causeBackup 'manifest.xml')
if (@($manifest.Entries).Count -ne 3) { throw 'Expected exact three-file manifest' }
if (@($manifest.Entries.Relative | Sort-Object -Unique).Count -ne 3) { throw 'Duplicate manifest target' }
foreach ($entry in $manifest.Entries) {
    if ($entry.Relative -notin $causeFiles -or
        [IO.Path]::GetFullPath($entry.Target) -ne [IO.Path]::GetFullPath((Join-Path $causeRoot $entry.Relative))) { throw 'Unexpected manifest target' }
    if ((Get-FileHash -LiteralPath $entry.Target).Hash -ne $entry.DiagnosticHash) { throw 'Installed diagnostic changed; preserve it and inspect before continuing.' }
}
if ($Operation -eq 'Collect') {
    $session = Join-Path $causeBackup ('Session-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
    New-Item -ItemType Directory -Path $session | Out-Null
    foreach ($log in @((Join-Path (Split-Path -Parent $causeRoot) '../UE4SS.log'),
        (Join-Path $causeRoot 'dlls/zoe-glider-guard.log'),(Join-Path $causeRoot 'dlls/glider-cause-trace.log'))) {
        if (Test-Path -LiteralPath $log) { Copy-Item -LiteralPath $log -Destination (Join-Path $session ([IO.Path]::GetFileName($log))) }
        else { Write-Warning "Missing runtime log; do not claim a completed trace: $log" }
    }
    Copy-Item -LiteralPath (Join-Path $causeBackup 'manifest.xml') -Destination (Join-Path $session 'install-manifest.xml')
    Write-Output "GLIDER_CAUSE_COLLECT session=$session mode=$($manifest.Mode)"
    return
}
# Restore only these verified files, never a complete mod directory or release.
foreach ($entry in $manifest.Entries) {
    if ($entry.Existed -and (Get-FileHash -LiteralPath (Join-Path $causeBackup $entry.Relative)).Hash -ne $entry.OriginalHash) { throw 'Original backup changed' }
}
$retired = Join-Path $causeBackup 'RetiredDiagnostic'
if (Test-Path -LiteralPath $retired) { throw 'Already restored; do not overwrite the diagnostic archive.' }
New-Item -ItemType Directory -Path $retired | Out-Null
Assert-CauseStopped
foreach ($entry in $manifest.Entries) {
    $archive = [IO.Path]::GetFullPath((Join-Path $retired $entry.Relative))
    $prefix = [IO.Path]::GetFullPath($retired).TrimEnd('\') + '\'
    if (-not $archive.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) { throw 'Archive path escaped the backup directory.' }
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $archive) | Out-Null
    if ($entry.Existed) {
        Copy-Item -LiteralPath $entry.Target -Destination $archive
        Copy-Item -LiteralPath (Join-Path $causeBackup $entry.Relative) -Destination $entry.Target -Force
        if ((Get-FileHash -LiteralPath $entry.Target).Hash -ne $entry.OriginalHash) { throw 'Restore hash mismatch' }
    } else {
        Move-Item -LiteralPath $entry.Target -Destination $archive
        if ((Get-FileHash -LiteralPath $archive).Hash -ne $entry.DiagnosticHash) { throw 'Diagnostic archive hash mismatch' }
    }
}
Assert-CauseProtected
Write-Output "GLIDER_CAUSE_RESTORE PASS files=3 archived=$retired"
