[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('Prepare','Disable','Verify','Restore')][string]$Operation,
    [string]$BackupName
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$comparisonRepo = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$comparisonGame = 'E:\SteamLibrary\steamapps\common\Palworld'
$comparisonMoves = @(
    'Mods/NativeMods/UE4SS/Mods/ZoeSupportFire',
    'Pal/Binaries/Win64/Mods/ZoeSupportFire',
    'Mods/NativeMods/UE4SS/Mods/PalSchema/mods/ZoeSupportFire',
    'Mods/ManagedMods/ZoeSupportFire',
    'Pal/Content/Paks/LogicMods/ZoeSupportFire.pak',
    'Pal/Content/Paks/~WorkshopMods/ZoeSupportFire/ZoeSupportFire_Native_P.pak'
)
$comparisonConfigs = @('Mods/PalModSettings.ini','Mods/NativeMods/UE4SS/Mods/mods.txt')
function Assert-ComparisonStopped {
    if (Get-Process -Name 'Palworld-Win64-Shipping','Palworld' -ErrorAction SilentlyContinue) {
        throw 'Fully exit Palworld before changing the comparison installation.'
    }
}
function Assert-ComparisonPath([string]$Path, [string]$Root) {
    $absolute = [IO.Path]::GetFullPath($Path)
    $prefix = [IO.Path]::GetFullPath($Root).TrimEnd('\') + '\'
    if (-not $absolute.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) {
        throw "Path escaped its explicit root: $absolute"
    }
    $ancestor = $absolute
    while ($ancestor) {
        if (Test-Path -LiteralPath $ancestor) {
            if ((Get-Item -LiteralPath $ancestor -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) {
                throw "Reparse path requires inspection: $ancestor"
            }
        }
        $ancestor = Split-Path -Parent $ancestor
    }
    return $absolute
}
function Get-ComparisonInventory([string]$Path) {
    $item = Get-Item -LiteralPath $Path -Force
    $children = if ($item.PSIsContainer) { @(Get-ChildItem -LiteralPath $Path -Recurse -Force) } else { @($item) }
    if (@($children | Where-Object { $_.Attributes -band [IO.FileAttributes]::ReparsePoint }).Count) {
        throw "Reparse child requires inspection: $Path"
    }
    return @($children | Where-Object { -not $_.PSIsContainer } | ForEach-Object {
        [pscustomobject]@{
            Relative = $(if ($item.PSIsContainer) { $_.FullName.Substring($item.FullName.Length + 1) } else { '' })
            Hash = (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash
            Length = $_.Length
        }
    })
}
function Assert-ComparisonInventory([string]$Path, $Expected) {
    $actual = @(Get-ComparisonInventory $Path)
    if ($actual.Count -ne @($Expected).Count) { throw "Inventory size changed: $Path" }
    foreach ($entry in $Expected) {
        $match = @($actual | Where-Object { $_.Relative -ceq $entry.Relative })
        if ($match.Count -ne 1 -or $match[0].Hash -ne $entry.Hash -or $match[0].Length -ne $entry.Length) {
            throw "Inventory content changed: $Path/$($entry.Relative)"
        }
    }
}
Assert-ComparisonStopped
if ($Operation -eq 'Prepare') {
    if ($BackupName) { throw 'Prepare allocates its own new backup name.' }
    $BackupName = 'ZoeModDisabled-' + (Get-Date -Format 'yyyyMMdd-HHmmss')
}
if ($BackupName -notmatch '^ZoeModDisabled-\d{8}-\d{6}$') { throw 'Use the exact generated backup name.' }
$comparisonBackup = Assert-ComparisonPath (Join-Path $comparisonRepo "Build/$BackupName") $comparisonRepo
$comparisonManifestPath = Join-Path $comparisonBackup 'manifest.xml'
if ($Operation -eq 'Prepare') {
    if (Test-Path -LiteralPath $comparisonBackup) { throw 'Do not overwrite an existing backup.' }
    New-Item -ItemType Directory -Path $comparisonBackup | Out-Null
    $moveEntries = @(foreach ($relative in $comparisonMoves) {
        $source = Assert-ComparisonPath (Join-Path $comparisonGame $relative) $comparisonGame
        $archive = Assert-ComparisonPath (Join-Path $comparisonBackup "Payload/$relative") $comparisonBackup
        [pscustomobject]@{Relative=$relative;Source=$source;Archive=$archive;Files=@(Get-ComparisonInventory $source)}
    })
    $configEntries = @(foreach ($relative in $comparisonConfigs) {
        $target = Assert-ComparisonPath (Join-Path $comparisonGame $relative) $comparisonGame
        $original = Join-Path $comparisonBackup "Original/$relative"
        $disabled = Join-Path $comparisonBackup "Disabled/$relative"
        $content = [IO.File]::ReadAllText($target)
        # These two observed configuration files are UTF-8 without a BOM.
        if ([IO.File]::ReadAllBytes($target)[0] -eq 239) { throw 'Unexpected configuration BOM; inspect before editing.' }
        if ($relative -eq 'Mods/PalModSettings.ini') {
            $pattern = '(?m)^ActiveModList=ZoeSupportFire\r?\n'
            if ([regex]::Matches($content,$pattern).Count -ne 1) { throw 'Unexpected game mod-list shape.' }
            $updated = [regex]::Replace($content,$pattern,'')
        } else {
            $pattern = '(?m)^([ \t]*ZoeSupportFire[ \t]*:[ \t]*)1([ \t]*)(\r?)$'
            if ([regex]::Matches($content,$pattern).Count -ne 2) { throw 'Unexpected UE4SS mod-list shape.' }
            $updated = [regex]::Replace($content,$pattern,'${1}0${2}${3}')
        }
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $original),(Split-Path -Parent $disabled) | Out-Null
        Copy-Item -LiteralPath $target -Destination $original
        [IO.File]::WriteAllText($disabled,$updated,[Text.UTF8Encoding]::new($false))
        [pscustomobject]@{Relative=$relative;Target=$target;Original=$original;Disabled=$disabled;
            OriginalHash=(Get-FileHash -LiteralPath $original).Hash;DisabledHash=(Get-FileHash -LiteralPath $disabled).Hash}
    })
    Copy-Item -LiteralPath (Join-Path $comparisonGame 'Mods/NativeMods/UE4SS/UE4SS.log') -Destination (Join-Path $comparisonBackup 'before-UE4SS.log')
    $manifest = [pscustomobject]@{State='prepared';CreatedAt=(Get-Date -Format o);Moves=$moveEntries;Configs=$configEntries;
        Scope='ZoeSupportFire only; all code, guard, data and active PAK paths excluded';OtherModsUnchanged=$true}
    $manifest | Export-Clixml -LiteralPath $comparisonManifestPath
    Write-Output "ZOE_COMPARISON_PREPARED backup=$BackupName moves=6 configs=2 files=$(@($moveEntries.Files).Count)"
    return
}
$manifest = Import-Clixml -LiteralPath $comparisonManifestPath
if (@($manifest.Moves).Count -ne 6 -or @($manifest.Configs).Count -ne 2) { throw 'Unexpected comparison manifest.' }
if (@($manifest.Moves.Relative | Sort-Object -Unique).Count -ne 6 -or
    @($manifest.Configs.Relative | Sort-Object -Unique).Count -ne 2) { throw 'Duplicate manifest targets.' }
foreach ($entry in $manifest.Moves) {
    if ($entry.Relative -notin $comparisonMoves -or
        $entry.Source -ne (Assert-ComparisonPath (Join-Path $comparisonGame $entry.Relative) $comparisonGame) -or
        $entry.Archive -ne (Assert-ComparisonPath (Join-Path $comparisonBackup "Payload/$($entry.Relative)") $comparisonBackup)) {
        throw 'Unexpected move target.'
    }
}
foreach ($entry in $manifest.Configs) {
    if ($entry.Relative -notin $comparisonConfigs -or
        $entry.Target -ne (Assert-ComparisonPath (Join-Path $comparisonGame $entry.Relative) $comparisonGame) -or
        $entry.Original -ne (Join-Path $comparisonBackup "Original/$($entry.Relative)") -or
        $entry.Disabled -ne (Join-Path $comparisonBackup "Disabled/$($entry.Relative)")) { throw 'Unexpected config target.' }
    if ((Get-FileHash -LiteralPath $entry.Original).Hash -ne $entry.OriginalHash -or
        (Get-FileHash -LiteralPath $entry.Disabled).Hash -ne $entry.DisabledHash) { throw 'Staged config changed.' }
}
if ($Operation -eq 'Disable') {
    if ($manifest.State -ne 'prepared') { throw 'Comparison is not in prepared state.' }
    foreach ($entry in $manifest.Moves) {
        if (Test-Path -LiteralPath $entry.Archive) { throw 'Archive destination already exists.' }
        Assert-ComparisonInventory $entry.Source $entry.Files
    }
    foreach ($entry in $manifest.Configs) {
        if ((Get-FileHash -LiteralPath $entry.Target).Hash -ne $entry.OriginalHash) { throw 'Configuration changed after preparation.' }
    }
    Assert-ComparisonStopped
    $manifest.State = 'disabling'; $manifest | Export-Clixml -LiteralPath $comparisonManifestPath
    foreach ($entry in $manifest.Configs) { Copy-Item -LiteralPath $entry.Disabled -Destination $entry.Target -Force }
    foreach ($entry in $manifest.Moves) {
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $entry.Archive) | Out-Null
        Move-Item -LiteralPath $entry.Source -Destination $entry.Archive
    }
    $manifest.State = 'disabled'; $manifest | Export-Clixml -LiteralPath $comparisonManifestPath
}
$comparisonRestorePayloads = @{}
if ($Operation -in @('Disable','Verify','Restore')) {
    if ($manifest.State -ne 'disabled') { throw 'Comparison is not in disabled state.' }
    foreach ($entry in $manifest.Moves) {
        if (Test-Path -LiteralPath $entry.Source) { throw "A disabled path reappeared: $($entry.Source)" }
        Assert-ComparisonInventory $entry.Archive $entry.Files
    }
    foreach ($entry in $manifest.Configs) {
        $restorePath, $restoreHash = $entry.Original, $entry.OriginalHash
        if ((Get-FileHash -LiteralPath $entry.Target).Hash -ne $entry.DisabledHash) {
            # The completed 2026-09-06 comparison changed exactly this startup
            # flag. Preserve it while re-enabling Zoe; reject every other drift.
            if ($Operation -ne 'Restore' -or $entry.Relative -ne 'Mods/PalModSettings.ini') {
                throw 'Configuration changed; inspect and merge instead of overwriting.'
            }
            $oldFlag = 'bNeedShowErrorOnNextStart=True'
            $newFlag = 'bNeedShowErrorOnNextStart=False'
            $disabledText = [IO.File]::ReadAllText($entry.Disabled)
            $currentText = [IO.File]::ReadAllText($entry.Target)
            if (-not $disabledText.Contains($oldFlag) -or
                $disabledText.Replace($oldFlag,$newFlag) -cne $currentText) {
                throw 'Startup configuration has additional changes; preserve and inspect them.'
            }
            $mergedText = [IO.File]::ReadAllText($entry.Original).Replace($oldFlag,$newFlag)
            if ([regex]::Replace($mergedText,'(?m)^ActiveModList=ZoeSupportFire\r?\n','') -cne $currentText) {
                throw 'Restoration would change unrelated configuration.'
            }
            $restorePath = Join-Path $comparisonBackup 'restore-ini-preview.ini'
            if (Test-Path -LiteralPath $restorePath) {
                if ([IO.File]::ReadAllText($restorePath) -cne $mergedText) { throw 'Restore preview changed.' }
            } else {
                [IO.File]::WriteAllText($restorePath,$mergedText,[Text.UTF8Encoding]::new($false))
            }
            $restoreHash = (Get-FileHash -LiteralPath $restorePath).Hash
        }
        $comparisonRestorePayloads[$entry.Relative] = [pscustomobject]@{Path=$restorePath;Hash=$restoreHash}
    }
}
if ($Operation -eq 'Restore') {
    Assert-ComparisonStopped
    foreach ($entry in $manifest.Moves) {
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $entry.Source) | Out-Null
        Move-Item -LiteralPath $entry.Archive -Destination $entry.Source
        Assert-ComparisonInventory $entry.Source $entry.Files
    }
    foreach ($entry in $manifest.Configs) {
        $restorePayload = $comparisonRestorePayloads[$entry.Relative]
        Copy-Item -LiteralPath $restorePayload.Path -Destination $entry.Target -Force
        if ((Get-FileHash -LiteralPath $entry.Target).Hash -ne $restorePayload.Hash) { throw 'Config restore mismatch.' }
    }
    $manifest | Add-Member -NotePropertyName RestoredConfigHashes -NotePropertyValue @(
        foreach ($entry in $manifest.Configs) {
            [pscustomobject]@{Relative=$entry.Relative;Hash=(Get-FileHash -LiteralPath $entry.Target).Hash}
        }
    ) -Force
    $manifest.State = 'restored'; $manifest | Export-Clixml -LiteralPath $comparisonManifestPath
}
Write-Output "ZOE_COMPARISON_$($manifest.State.ToUpperInvariant()) PASS backup=$BackupName moves=6 configs=2"
