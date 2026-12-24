[CmdletBinding()]
param([Parameter(Mandatory)][string]$BackupName)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
if ($BackupName -notmatch '^GliderTraceInstall-\d{8}-\d{6}$') {
    throw 'Pass the exact GliderTraceInstall backup directory name, not a path.'
}
if (Get-Process 'Palworld-Win64-Shipping','Palworld' -ErrorAction SilentlyContinue) {
    throw 'Exit Palworld before restoring the diagnostic entry point.'
}
$traceRestoreRepo = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$traceRestoreBackup = Join-Path $traceRestoreRepo ('Build/' + $BackupName)
$traceRestoreRoot = 'E:/SteamLibrary/steamapps/common/Palworld/Mods/NativeMods/UE4SS/Mods/ZoeSupportFire'
$traceRestoreFiles = @('Scripts/main.lua','Scripts/zsf_test/glider_transition_trace.lua')
$traceRestoreManifest = @(Import-Clixml -LiteralPath (Join-Path $traceRestoreBackup 'manifest.xml'))
if ($traceRestoreManifest.Count -ne 2) { throw 'Expected an exact two-file diagnostic manifest.' }
for ($traceIndex = 0; $traceIndex -lt 2; $traceIndex++) {
    $traceEntry = $traceRestoreManifest[$traceIndex]
    $traceExpected = [IO.Path]::GetFullPath((Join-Path $traceRestoreRoot $traceRestoreFiles[$traceIndex]))
    if ([IO.Path]::GetFullPath($traceEntry.Target) -ne $traceExpected) {
        throw 'Manifest target differs from the explicitly scoped diagnostic file.'
    }
    if ((Get-FileHash -LiteralPath $traceExpected).Hash -ne $traceEntry.DiagnosticHash) {
        throw "Diagnostic file changed since installation; preserve it: $traceExpected"
    }
    if ($traceEntry.Existed) {
        $traceOriginal = Join-Path $traceRestoreBackup $traceRestoreFiles[$traceIndex]
        if ((Get-FileHash -LiteralPath $traceOriginal).Hash -ne $traceEntry.OriginalHash) {
            throw "Original backup verification failed: $traceOriginal"
        }
    }
}
& luac -p (Join-Path $traceRestoreBackup 'Scripts/main.lua')
if ($LASTEXITCODE -ne 0) { throw 'Original entry point syntax check failed.' }
$traceRetired = Join-Path $traceRestoreBackup 'RetiredDiagnostic'
if (Test-Path -LiteralPath $traceRetired) { throw 'Diagnostic already retired; do not overwrite its archive.' }
New-Item -ItemType Directory -Path $traceRetired | Out-Null
if (Get-Process 'Palworld-Win64-Shipping','Palworld' -ErrorAction SilentlyContinue) {
    throw 'Palworld started during restore preflight.'
}
for ($traceIndex = 0; $traceIndex -lt 2; $traceIndex++) {
    $traceEntry = $traceRestoreManifest[$traceIndex]
    $traceRelative = $traceRestoreFiles[$traceIndex]
    $traceTarget = [IO.Path]::GetFullPath((Join-Path $traceRestoreRoot $traceRelative))
    $traceArchive = [IO.Path]::GetFullPath((Join-Path $traceRetired $traceRelative))
    $traceArchivePrefix = [IO.Path]::GetFullPath($traceRetired).TrimEnd('\') + '\'
    if (-not $traceArchive.StartsWith($traceArchivePrefix, [StringComparison]::OrdinalIgnoreCase)) {
        throw 'Retirement archive escaped its verified backup directory.'
    }
    New-Item -ItemType Directory -Path (Split-Path -Parent $traceArchive) -Force | Out-Null
    if ($traceEntry.Existed) {
        Copy-Item -LiteralPath $traceTarget -Destination $traceArchive
        Copy-Item -LiteralPath (Join-Path $traceRestoreBackup $traceRelative) -Destination $traceTarget -Force
        if ((Get-FileHash -LiteralPath $traceTarget).Hash -ne $traceEntry.OriginalHash) {
            throw "Original restoration failed: $traceTarget"
        }
    } else {
        # Move this one verified new diagnostic file into the backup, not a
        # directory or wildcard. No deletion and no unrelated-file cleanup.
        Move-Item -LiteralPath $traceTarget -Destination $traceArchive
        if ((Get-FileHash -LiteralPath $traceArchive).Hash -ne $traceEntry.DiagnosticHash) {
            throw "Diagnostic archive verification failed: $traceArchive"
        }
    }
}
Write-Output "GLIDER_TRACE_RESTORE PASS files=2 roots=1 recoverable_archive=$traceRetired"
