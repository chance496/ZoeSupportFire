[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('Install','Collect','Remove')][string]$Operation,
    [string]$ZoeBackupName,
    [string]$BackupName
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$soloRepo = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$soloGame = 'E:/SteamLibrary/steamapps/common/Palworld'
$soloMods = Join-Path $soloGame 'Mods/NativeMods/UE4SS/Mods'
$soloRoot = Join-Path $soloMods 'GliderStandaloneTrace'
$soloBuild = Join-Path $soloRepo 'Build/GliderStandaloneTrace'
$soloFiles = @('dlls/main.dll','enabled.txt')
$soloExcluded = @('Mods/NativeMods/UE4SS/Mods/ZoeSupportFire','Pal/Binaries/Win64/Mods/ZoeSupportFire',
    'Mods/NativeMods/UE4SS/Mods/PalSchema/mods/ZoeSupportFire','Mods/ManagedMods/ZoeSupportFire',
    'Pal/Content/Paks/LogicMods/ZoeSupportFire.pak','Pal/Content/Paks/~WorkshopMods/ZoeSupportFire/ZoeSupportFire_Native_P.pak')
function Assert-SoloStopped {
    if (Get-Process -Name 'Palworld-Win64-Shipping','Palworld' -ErrorAction SilentlyContinue) { throw 'Fully exit Palworld first.' }
}
function Assert-SoloPath([string]$Path,[string]$Root) {
    $absolute = [IO.Path]::GetFullPath($Path)
    if (-not $absolute.StartsWith([IO.Path]::GetFullPath($Root).TrimEnd('\') + '\',[StringComparison]::OrdinalIgnoreCase)) { throw "Path escaped its explicit root: $absolute" }
    $ancestor = $absolute
    while ($ancestor) {
        if ((Test-Path -LiteralPath $ancestor) -and ((Get-Item -LiteralPath $ancestor -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw "Reparse path: $ancestor" }
        $ancestor = Split-Path -Parent $ancestor
    }
    return $absolute
}
function Assert-SoloZoeAbsent {
    foreach ($relative in $soloExcluded) {
        if (Test-Path -LiteralPath (Join-Path $soloGame $relative)) { throw "Zoe feature path is still present: $relative" }
    }
    if ([IO.File]::ReadAllText((Join-Path $soloGame 'Mods/PalModSettings.ini')) -match '(?m)^ActiveModList=ZoeSupportFire\r?$' -or
        [IO.File]::ReadAllText((Join-Path $soloMods 'mods.txt')) -match '(?m)^\s*ZoeSupportFire\s*:\s*1\s*$') { throw 'Zoe remains enabled in loader configuration.' }
}
Assert-SoloStopped
$soloRoot = Assert-SoloPath $soloRoot $soloMods
Assert-SoloZoeAbsent
if ($Operation -eq 'Install') {
    if ($ZoeBackupName -notmatch '^ZoeModDisabled-\d{8}-\d{6}$') { throw 'Use the exact disabled Zoe backup name.' }
    & (Join-Path $PSScriptRoot 'Set-ZoeModComparison.ps1') -Operation Verify -BackupName $ZoeBackupName
    if (Test-Path -LiteralPath $soloRoot) { throw 'Standalone folder already exists; inspect it before installing.' }
    foreach ($input in @(Import-Clixml -LiteralPath (Join-Path $soloBuild 'build-inputs.xml'))) {
        if ((Get-FileHash -LiteralPath $input.Path).Hash -ne $input.Hash) { throw 'Standalone build input changed.' }
    }
    $buildVerification = Get-Content -LiteralPath (Join-Path $soloBuild 'verification.json') -Raw | ConvertFrom-Json
    if ((Get-FileHash -LiteralPath (Join-Path $soloBuild 'dlls/main.dll')).Hash -ne $buildVerification.DllHash) { throw 'Standalone DLL differs from tested build.' }
    if ((Get-Item -LiteralPath (Join-Path $soloBuild 'enabled.txt')).Length -ne 0) { throw 'Unexpected enabled marker.' }
    $BackupName = 'GliderStandaloneInstall-' + (Get-Date -Format 'yyyyMMdd-HHmmss')
    $soloBackup = Assert-SoloPath (Join-Path $soloRepo "Build/$BackupName") $soloRepo
    New-Item -ItemType Directory -Path $soloBackup | Out-Null
    $entries = @(foreach ($relative in $soloFiles) {
        [pscustomobject]@{Relative=$relative;Target=(Assert-SoloPath (Join-Path $soloRoot $relative) $soloRoot);Hash=(Get-FileHash -LiteralPath (Join-Path $soloBuild $relative)).Hash}
    })
    $soloManifest = [pscustomobject]@{State='prepared';CreatedAt=(Get-Date -Format o);ZoeBackupName=$ZoeBackupName;Entries=$entries;LiveVerified=$false;Scope='Zoe features/data/PAKs absent; unchanged native glider guard and trace only; other mods unchanged'}
    $soloManifest | Export-Clixml -LiteralPath (Join-Path $soloBackup 'manifest.xml')
    Copy-Item -LiteralPath (Join-Path $soloBuild 'verification.json'),(Join-Path $soloBuild 'build-inputs.xml'),(Join-Path $soloBuild 'build-test.log') -Destination $soloBackup
    Assert-SoloStopped
    if (Test-Path -LiteralPath $soloRoot) { throw 'Standalone destination appeared during preflight.' }
    foreach ($entry in $entries) {
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $entry.Target) | Out-Null
        Copy-Item -LiteralPath (Join-Path $soloBuild $entry.Relative) -Destination $entry.Target
        if ((Get-FileHash -LiteralPath $entry.Target).Hash -ne $entry.Hash) { throw 'Standalone installed hash mismatch.' }
    }
    $soloManifest.State='installed'; $soloManifest | Export-Clixml -LiteralPath (Join-Path $soloBackup 'manifest.xml')
    Assert-SoloZoeAbsent
    Write-Output "GLIDER_STANDALONE_INSTALL PASS files=2 zoe_paths_absent=6 backup=$BackupName"
    return
}
if ($BackupName -notmatch '^GliderStandaloneInstall-\d{8}-\d{6}$') { throw 'Use the exact standalone install backup name.' }
$soloBackup = Assert-SoloPath (Join-Path $soloRepo "Build/$BackupName") $soloRepo
$soloManifest = Import-Clixml -LiteralPath (Join-Path $soloBackup 'manifest.xml')
if ($soloManifest.State -ne 'installed' -or @($soloManifest.Entries).Count -ne 2 -or @($soloManifest.Entries.Relative | Sort-Object -Unique).Count -ne 2) { throw 'Unexpected standalone manifest.' }
foreach ($entry in $soloManifest.Entries) {
    if ($entry.Relative -notin $soloFiles -or $entry.Target -ne (Assert-SoloPath (Join-Path $soloRoot $entry.Relative) $soloRoot) -or
        (Get-FileHash -LiteralPath $entry.Target).Hash -ne $entry.Hash) { throw 'Standalone installation changed.' }
}
if ($Operation -eq 'Collect') {
    $soloSession = Join-Path $soloBackup ('Session-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
    New-Item -ItemType Directory -Path $soloSession | Out-Null
    foreach ($log in @((Join-Path $soloMods '../UE4SS.log'),(Join-Path $soloRoot 'dlls/zoe-glider-guard.log'),(Join-Path $soloRoot 'dlls/glider-cause-trace.log'))) {
        if (Test-Path -LiteralPath $log) { Copy-Item -LiteralPath $log -Destination $soloSession }
        else { Write-Warning "Missing runtime log; do not claim a completed trace: $log" }
    }
    Copy-Item -LiteralPath (Join-Path $soloBackup 'manifest.xml') -Destination (Join-Path $soloSession 'install-manifest.xml')
    [pscustomobject]@{CollectedAt=(Get-Date -Format o);ZoeFeaturePathsAbsent=6;GameRunning=$false;InstalledFiles=2} | ConvertTo-Json |
        Set-Content -LiteralPath (Join-Path $soloSession 'collection-verification.json') -Encoding utf8
    Write-Output "GLIDER_STANDALONE_COLLECT session=$soloSession"
    return
}
# This folder was created by this installer. Preserve its exact two artifacts
# and optional runtime logs by moving it to this manifest's workspace archive.
$soloArchive = Assert-SoloPath (Join-Path $soloBackup 'RetiredDiagnostic') $soloBackup
if (Test-Path -LiteralPath $soloArchive) { throw 'Standalone archive already exists.' }
foreach ($item in @(Get-ChildItem -LiteralPath $soloRoot -Recurse -Force)) {
    if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Unexpected standalone reparse child.' }
    $relative = $item.FullName.Substring($soloRoot.Length+1).Replace('\','/')
    if ($item.PSIsContainer) { if ($relative -ne 'dlls') { throw 'Unexpected standalone subdirectory.' } }
    elseif ($relative -notin ($soloFiles + @('dlls/zoe-glider-guard.log','dlls/glider-cause-trace.log'))) { throw "Unexpected standalone file: $relative" }
}
Assert-SoloStopped
# Both resolved absolute source and destination were checked above, using one shell.
Move-Item -LiteralPath $soloRoot -Destination $soloArchive
foreach ($entry in $soloManifest.Entries) {
    if ((Get-FileHash -LiteralPath (Join-Path $soloArchive $entry.Relative)).Hash -ne $entry.Hash) { throw 'Standalone archive mismatch.' }
}
$soloManifest.State='removed'; $soloManifest | Export-Clixml -LiteralPath (Join-Path $soloBackup 'manifest.xml')
Write-Output "GLIDER_STANDALONE_REMOVE PASS archive=$soloArchive"
