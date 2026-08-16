[CmdletBinding()]
param(
    [string]$PackageRoot,
    [string]$GameRoot = 'E:\SteamLibrary\steamapps\common\Palworld'
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$repoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
if ([string]::IsNullOrWhiteSpace($PackageRoot)) {
    $PackageRoot = Join-Path $repoRoot 'TestModes\NoZoeAutosaveGuard'
}
$packageFull = [IO.Path]::GetFullPath($PackageRoot)
$gameFull = [IO.Path]::GetFullPath($GameRoot)
$modsRoot = [IO.Path]::GetFullPath(
    (Join-Path $gameFull 'Mods\NativeMods\UE4SS\Mods')
)
$destination = [IO.Path]::GetFullPath(
    (Join-Path $modsRoot 'ZSFNoZoeAutosaveGuard')
)
$modsPrefix = $modsRoot.TrimEnd('\') + '\'
if (-not $destination.StartsWith(
        $modsPrefix,
        [StringComparison]::OrdinalIgnoreCase
    )) {
    throw "Unsafe autosave-guard destination: $destination"
}
if (Get-Process 'Palworld-Win64-Shipping', 'Palworld' `
        -ErrorAction SilentlyContinue) {
    throw 'Palworld is running; autosave-guard deployment was refused'
}

$requiredRelatives = @(
    'Info.json',
    'Scripts\main.lua',
    'Scripts\no_zoe_autosave_guard.lua'
)
foreach ($relative in $requiredRelatives) {
    $source = Join-Path $packageFull $relative
    if (-not (Test-Path -LiteralPath $source -PathType Leaf)) {
        throw "Autosave-guard package file is missing: $source"
    }
}
$info = Get-Content -LiteralPath (Join-Path $packageFull 'Info.json') `
    -Raw -Encoding UTF8 | ConvertFrom-Json
if ($info.PackageName -ne 'ZSFNoZoeAutosaveGuard' -or
    $info.Dependencies -notcontains 'UE4SSExperimentalPW') {
    throw 'Autosave-guard package metadata is invalid'
}
$guardText = Get-Content -LiteralPath `
    (Join-Path $packageFull 'Scripts\main.lua') -Raw -Encoding UTF8
if (-not $guardText.Contains('23F28B874FC25B71A0340A811A8B9D91')) {
    throw 'Autosave guard is not pinned to the approved no-Zoe save'
}

function Get-TreeFingerprint {
    param([Parameter(Mandatory = $true)][string]$Root)

    $rootFull = [IO.Path]::GetFullPath($Root).TrimEnd('\')
    $lines = @(Get-ChildItem -LiteralPath $rootFull -Recurse -File |
        Sort-Object FullName | ForEach-Object {
            $relative = $_.FullName.Substring($rootFull.Length + 1).
                Replace('\', '/')
            $hash = (Get-FileHash -LiteralPath $_.FullName `
                -Algorithm SHA256).Hash
            "$relative=$hash"
        })
    $bytes = [Text.Encoding]::UTF8.GetBytes($lines -join "`n")
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        return [Convert]::ToHexString($sha.ComputeHash($bytes))
    }
    finally {
        $sha.Dispose()
    }
}

$activeRoots = @(
    (Join-Path $gameFull 'Pal\Binaries\Win64\Mods\ZoeSupportFire'),
    (Join-Path $gameFull 'Mods\NativeMods\UE4SS\Mods\ZoeSupportFire')
)
$activeBefore = [ordered]@{}
foreach ($activeRoot in $activeRoots) {
    if (-not (Test-Path -LiteralPath $activeRoot -PathType Container)) {
        throw "Active ZoeSupportFire install is missing: $activeRoot"
    }
    $activeBefore[$activeRoot] = Get-TreeFingerprint -Root $activeRoot
}

$modsFile = Join-Path $modsRoot 'mods.txt'
if (-not (Test-Path -LiteralPath $modsFile -PathType Leaf)) {
    throw "UE4SS mod list is missing: $modsFile"
}
$backupRoot = Join-Path $repoRoot (
    'Archive\runtime-backups\{0}-{1}-no-zoe-autosave-guard' -f
        (Get-Date -Format 'yyyyMMdd-HHmmss'),
        [Guid]::NewGuid().ToString('N').Substring(0, 8)
)
New-Item -ItemType Directory -Path $backupRoot -Force | Out-Null
$modsFileBackup = Join-Path $backupRoot 'mods.txt.before'
Copy-Item -LiteralPath $modsFile -Destination $modsFileBackup

$temporary = Join-Path $modsRoot (
    '.ZSFNoZoeAutosaveGuard-stage-' + [Guid]::NewGuid().ToString('N')
)
$temporaryFull = [IO.Path]::GetFullPath($temporary)
if (-not $temporaryFull.StartsWith(
        $modsPrefix,
        [StringComparison]::OrdinalIgnoreCase
    )) {
    throw "Unsafe autosave-guard staging path: $temporaryFull"
}

$previousInstallBackup = Join-Path $backupRoot 'previous-install'
$movedPrevious = $false
$installedNew = $false
try {
    New-Item -ItemType Directory -Path `
        $temporaryFull, (Join-Path $temporaryFull 'Scripts') | Out-Null
    foreach ($relative in $requiredRelatives) {
        Copy-Item -LiteralPath (Join-Path $packageFull $relative) `
            -Destination (Join-Path $temporaryFull $relative)
    }
    $readmeSource = Join-Path $packageFull 'README_KO.md'
    if (Test-Path -LiteralPath $readmeSource -PathType Leaf) {
        Copy-Item -LiteralPath $readmeSource `
            -Destination (Join-Path $temporaryFull 'README_KO.md')
    }
    foreach ($relative in $requiredRelatives) {
        $sourceHash = (Get-FileHash -LiteralPath `
            (Join-Path $packageFull $relative) -Algorithm SHA256).Hash
        $stageHash = (Get-FileHash -LiteralPath `
            (Join-Path $temporaryFull $relative) -Algorithm SHA256).Hash
        if ($sourceHash -ne $stageHash) {
            throw "Autosave-guard staging hash mismatch: $relative"
        }
    }

    if (Test-Path -LiteralPath $destination -PathType Container) {
        $destinationItem = Get-Item -LiteralPath $destination -Force
        if (($destinationItem.Attributes -band
                [IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw "Refusing to replace a reparse-point guard: $destination"
        }
        Move-Item -LiteralPath $destination `
            -Destination $previousInstallBackup
        $movedPrevious = $true
    }
    Move-Item -LiteralPath $temporaryFull -Destination $destination
    $installedNew = $true

    $updatedLines = [Collections.Generic.List[string]]::new()
    foreach ($line in Get-Content -LiteralPath $modsFile) {
        if ($line -notmatch '^\s*ZSFNoZoeAutosaveGuard\s*:') {
            $updatedLines.Add($line)
        }
    }
    $updatedLines.Add('ZSFNoZoeAutosaveGuard : 1')
    [IO.File]::WriteAllLines(
        $modsFile,
        $updatedLines,
        [Text.UTF8Encoding]::new($false)
    )
    $activationMatches = @(Get-Content -LiteralPath $modsFile |
        Where-Object {
            $_ -match '^\s*ZSFNoZoeAutosaveGuard\s*:\s*1\s*$'
        })
    if ($activationMatches.Count -ne 1) {
        throw 'Autosave-guard UE4SS activation is not unique'
    }

    foreach ($relative in $requiredRelatives) {
        $sourceHash = (Get-FileHash -LiteralPath `
            (Join-Path $packageFull $relative) -Algorithm SHA256).Hash
        $installedHash = (Get-FileHash -LiteralPath `
            (Join-Path $destination $relative) -Algorithm SHA256).Hash
        if ($sourceHash -ne $installedHash) {
            throw "Installed autosave-guard hash mismatch: $relative"
        }
    }
    foreach ($activeRoot in $activeRoots) {
        $activeAfter = Get-TreeFingerprint -Root $activeRoot
        if ($activeAfter -ne $activeBefore[$activeRoot]) {
            throw "ZoeSupportFire changed during save-guard deployment: $activeRoot"
        }
    }

    Write-Output (
        'NO_ZOE_AUTOSAVE_GUARD_DEPLOY PASS ' +
        'world_id=23F28B874FC25B71A0340A811A8B9D91 ' +
        "active_zsf=unchanged path=$destination"
    )
    Write-Output "NO_ZOE_AUTOSAVE_GUARD_DEPLOY backup=$backupRoot"
}
catch {
    Copy-Item -LiteralPath $modsFileBackup -Destination $modsFile -Force
    if ($installedNew -and
        (Test-Path -LiteralPath $destination -PathType Container)) {
        $failedInstallBackup = Join-Path $backupRoot 'failed-new-install'
        Move-Item -LiteralPath $destination `
            -Destination $failedInstallBackup
    }
    if ($movedPrevious -and
        (Test-Path -LiteralPath $previousInstallBackup -PathType Container)) {
        Move-Item -LiteralPath $previousInstallBackup `
            -Destination $destination
    }
    throw
}
finally {
    if (Test-Path -LiteralPath $temporaryFull) {
        $temporaryItem = Get-Item -LiteralPath $temporaryFull -Force
        if (($temporaryItem.Attributes -band
                [IO.FileAttributes]::ReparsePoint) -ne 0 -or
            -not $temporaryFull.StartsWith(
                $modsPrefix,
                [StringComparison]::OrdinalIgnoreCase
            )) {
            throw "Refusing unsafe guard staging cleanup: $temporaryFull"
        }
        Remove-Item -LiteralPath $temporaryFull -Recurse -Force
    }
}
