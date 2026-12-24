param(
    [switch]$Apply
)

$ErrorActionPreference = 'Stop'

$repositoryRoot = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..')).Path.TrimEnd([IO.Path]::DirectorySeparatorChar)
$archiveRoot = (Resolve-Path -LiteralPath (Join-Path $repositoryRoot 'Archive\runtime-backups')).Path.TrimEnd([IO.Path]::DirectorySeparatorChar)
$expectedArchiveRoot = [IO.Path]::GetFullPath((Join-Path $repositoryRoot 'Archive\runtime-backups')).TrimEnd([IO.Path]::DirectorySeparatorChar)

if (-not $archiveRoot.Equals($expectedArchiveRoot, [StringComparison]::OrdinalIgnoreCase)) {
    throw "Unexpected runtime backup root: $archiveRoot"
}

$protectedNames = @(
    '20260815-180840-280167c0-local-full-check-deploy',
    '20260815-183434-839fd015-local-full-check-deploy',
    '20260816-003123-2c65b59b-local-full-check-deploy',
    '20260816-082519-5a398772-local-full-check-deploy',
    '20260823-215507-d040e3a0-local-full-check-deploy',
    '20260823-221204-2c9ad786-local-full-check-deploy',
    '20260824-203110-7ebd1895-local-full-check-deploy'
)

foreach ($name in $protectedNames) {
    $protectedPath = Join-Path $archiveRoot $name
    if (-not (Test-Path -LiteralPath $protectedPath -PathType Container)) {
        throw "Required protected backup is missing: $protectedPath"
    }
}

$prototypePath = (Resolve-Path -LiteralPath (Join-Path $repositoryRoot 'Archive\0.2.6-prototype')).Path
$targets = @(Get-ChildItem -LiteralPath $archiveRoot -Directory | Where-Object {
    $isStandardOld = $_.Name -match '^(?<date>\d{8})-\d{6}-[0-9a-f]{8}-local-full-check-deploy$' -and $Matches.date -le '20260822'
    $isRepeatedFinishDeploy = $_.Name -match '^202608(?:13|14)-\d{6}-[0-9a-f]{8}-helicopter-finish-deploy$'
    ($isStandardOld -or $isRepeatedFinishDeploy) -and $_.Name -notin $protectedNames
})

foreach ($target in $targets) {
    $resolvedTarget = [IO.Path]::GetFullPath($target.FullName)
    if (-not $resolvedTarget.StartsWith($archiveRoot + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) {
        throw "Refusing path outside runtime backup root: $resolvedTarget"
    }
    if ($target.Name -in $protectedNames) {
        throw "Refusing protected backup: $resolvedTarget"
    }
}

$totalBytes = ($targets | Get-ChildItem -File -Recurse -Force | Measure-Object -Property Length -Sum).Sum

if (-not $Apply) {
    [pscustomobject]@{
        Mode = 'Preview'
        TargetDirectories = $targets.Count
        ReclaimGiB = [math]::Round($totalBytes / 1GB, 2)
        ArchiveRoot = $archiveRoot
    }
    return
}

$targetNames = @($targets.Name)
foreach ($target in $targets) {
    Remove-Item -LiteralPath $target.FullName -Recurse -Force
}

$remainingTargets = @($targetNames | Where-Object { Test-Path -LiteralPath (Join-Path $archiveRoot $_) })
if ($remainingTargets.Count -ne 0) {
    throw "Cleanup incomplete; remaining targets: $($remainingTargets -join ', ')"
}

$missingProtected = @($protectedNames | Where-Object { -not (Test-Path -LiteralPath (Join-Path $archiveRoot $_) -PathType Container) })
if ($missingProtected.Count -ne 0) {
    throw "Protected backup was lost: $($missingProtected -join ', ')"
}
if (-not (Test-Path -LiteralPath $prototypePath -PathType Container)) {
    throw "Required prototype archive was lost: $prototypePath"
}

[pscustomobject]@{
    Mode = 'Applied'
    RemovedDirectories = $targets.Count
    ReclaimedGiB = [math]::Round($totalBytes / 1GB, 2)
    RemainingRuntimeBackups = @(Get-ChildItem -LiteralPath $archiveRoot -Directory).Count
    ProtectedBackupsVerified = $protectedNames.Count
    PrototypeVerified = $true
}
