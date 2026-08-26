[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$StageRoot,
    [string]$GameRoot = 'E:\SteamLibrary\steamapps\common\Palworld',
    # 스테이지 main.lua 는 log_level="OFF" 로 출하된다. 진단 세션은 이
    # 스위치로 배포 직후 모든 설치본을 원자적으로 재기록한다(수동
    # 재활성 단계의 근본 대체).
    [ValidateSet('', 'ERROR', 'WARN', 'INFO', 'DEBUG')]
    [string]$LogLevel = ''
)

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
$StageRoot = [IO.Path]::GetFullPath($StageRoot)
if (-not (Test-Path -LiteralPath $StageRoot -PathType Container)) {
    throw "Validated release stage is missing: $StageRoot"
}
if (Get-Process 'Palworld-Win64-Shipping', 'Palworld' -ErrorAction SilentlyContinue) {
    throw 'Palworld is running; exact-file deployment was refused.'
}

$ue4ssModsRoot = Join-Path $GameRoot 'Mods\NativeMods\UE4SS\Mods'
$ue4ssModsFile = Join-Path $ue4ssModsRoot 'mods.txt'
$requiredLoaderEntries = @(
    'BPML_GenericFunctions : 1',
    'BPModLoaderMod : 1'
)
if (-not (Test-Path -LiteralPath $ue4ssModsFile -PathType Leaf)) {
    throw "UE4SS active mod list is missing: $ue4ssModsFile"
}

$backupSuffix = '{0}-{1}' -f (Get-Date -Format 'yyyyMMdd-HHmmss'),
    ([Guid]::NewGuid().ToString('N').Substring(0, 8))
$backupRoot = Join-Path $projectRoot `
    "Archive\runtime-backups\$backupSuffix-local-full-check-deploy"
New-Item -ItemType Directory -Path $backupRoot -Force | Out-Null

# Keep the game-side activation flag while the exact local test payload is
# deployed through UE4SS.  A missing ActiveModList entry makes the whole mod
# appear disabled even when UE4SS successfully loads its Lua and Blueprint data.
# Remove duplicates first, then insert exactly one entry before WorkshopRootDir.
$palModSettings = Join-Path $GameRoot 'Mods\PalModSettings.ini'
if (-not (Test-Path -LiteralPath $palModSettings -PathType Leaf)) {
    throw "PalModSettings.ini is missing: $palModSettings"
}
Copy-Item `
    -LiteralPath $palModSettings `
    -Destination (Join-Path $backupRoot 'PalModSettings.ini.before') `
    -Force
$palModSettingsLines = @(
    Get-Content -LiteralPath $palModSettings |
        Where-Object { $_ -notmatch '^\s*ActiveModList\s*=\s*ZoeSupportFire\s*$' }
)
$updatedPalModSettingsLines = [System.Collections.Generic.List[string]]::new()
$activationInserted = $false
foreach ($line in $palModSettingsLines) {
    if (-not $activationInserted -and $line -match '^\s*WorkshopRootDir\s*=') {
        $updatedPalModSettingsLines.Add('ActiveModList=ZoeSupportFire')
        $activationInserted = $true
    }
    $updatedPalModSettingsLines.Add($line)
}
if (-not $activationInserted) {
    $updatedPalModSettingsLines.Add('ActiveModList=ZoeSupportFire')
}
[IO.File]::WriteAllLines(
    $palModSettings,
    $updatedPalModSettingsLines,
    [Text.UTF8Encoding]::new($false)
)
$activeSettingsMatches = @(
    Get-Content -LiteralPath $palModSettings |
        Where-Object { $_ -match '^\s*ActiveModList\s*=\s*ZoeSupportFire\s*$' }
)
if ($activeSettingsMatches.Count -ne 1) {
    throw 'ZoeSupportFire game-side activation is not unique'
}

$managedModsRoot = [IO.Path]::GetFullPath(
    (Join-Path $GameRoot 'Mods\ManagedMods')
)
$managedInstall = [IO.Path]::GetFullPath(
    (Join-Path $managedModsRoot 'ZoeSupportFire')
)
$allowedManagedRoot = $managedModsRoot.TrimEnd('\') + '\'
if (-not $managedInstall.StartsWith(
    $allowedManagedRoot,
    [StringComparison]::OrdinalIgnoreCase
)) {
    throw "Unsafe official managed-mod path: $managedInstall"
}
if (Test-Path -LiteralPath $managedInstall -PathType Container) {
    Move-Item `
        -LiteralPath $managedInstall `
        -Destination (Join-Path $backupRoot 'official-managed-install')
}
Write-Output (
    "HELICOPTER_DEPLOY PASS game_activation=enabled managed_copy=detached " +
    "settings=$palModSettings"
)

$modsFileBackup = Join-Path $backupRoot 'UE4SS-mods.txt.before'
Copy-Item -LiteralPath $ue4ssModsFile -Destination $modsFileBackup -Force
$modsFileLines = @(
    Get-Content -LiteralPath $ue4ssModsFile |
        Where-Object {
            $_ -notmatch '^\s*BPML_GenericFunctions\s*:' -and
            $_ -notmatch '^\s*BPModLoaderMod\s*:' -and
            $_ -notmatch '^\s*ZoeSupportFire\s*:'
        }
)
$updatedModLines = [System.Collections.Generic.List[string]]::new()
foreach ($line in $modsFileLines) { $updatedModLines.Add($line) }
foreach ($entry in $requiredLoaderEntries) { $updatedModLines.Add($entry) }
$updatedModLines.Add('ZoeSupportFire : 1')
[IO.File]::WriteAllLines(
    $ue4ssModsFile,
    $updatedModLines,
    [Text.UTF8Encoding]::new($false)
)
foreach ($entry in $requiredLoaderEntries) {
    if (-not (Select-String -LiteralPath $ue4ssModsFile -SimpleMatch $entry -Quiet)) {
        throw "UE4SS Blueprint loader activation failed: $entry"
    }
}
foreach ($requiredMod in @(
    'BPML_GenericFunctions',
    'BPModLoaderMod',
    'ZoeSupportFire'
)) {
    $matches = @(
        Get-Content -LiteralPath $ue4ssModsFile |
            Where-Object {
                $_ -match ('^\s*' + [regex]::Escape($requiredMod) +
                    '\s*:\s*1\s*$')
            }
    )
    if ($matches.Count -ne 1) {
        throw "UE4SS mod activation is not unique: $requiredMod"
    }
}
Write-Output "HELICOPTER_DEPLOY PASS ue4ss_blueprint_loader=enabled path=$ue4ssModsFile"

$installRoots = @(
    [pscustomobject]@{
        Name = 'Win64Mods'
        Root = Join-Path $GameRoot 'Pal\Binaries\Win64\Mods\ZoeSupportFire'
    },
    [pscustomobject]@{
        Name = 'NativeMods'
        Root = Join-Path $GameRoot 'Mods\NativeMods\UE4SS\Mods\ZoeSupportFire'
    }
)
$stageScriptsRoot = Join-Path $StageRoot 'Scripts'
if (-not (Test-Path -LiteralPath $stageScriptsRoot -PathType Container)) {
    throw "Validated release Scripts directory is missing: $stageScriptsRoot"
}
$runtimeRelatives = @(
    Get-ChildItem -LiteralPath $stageScriptsRoot -Recurse -File |
        Sort-Object FullName |
        ForEach-Object { $_.FullName.Substring($StageRoot.Length + 1) }
)
foreach ($requiredRuntime in @(
    'Scripts\main.lua',
    'Scripts\zsf\helicopter\service.lua',
    'Scripts\zsf\combat\missile_salvo.lua',
    'Scripts\zsf\combat\shot_observer.lua',
    'Scripts\zsf\voice\director.lua',
    'Scripts\zsf\runtime.lua'
)) {
    if ($runtimeRelatives -notcontains $requiredRuntime) {
        throw "Required runtime module is absent from release: $requiredRuntime"
    }
}
if ($runtimeRelatives -contains 'Scripts\zsf\motorcycle\service.lua') {
    throw 'Standalone split release still contains the motorcycle service'
}
foreach ($requiredRootFile in @(
    'Info.json',
    'enabled.txt',
    'dlls\main.dll'
)) {
    if (-not (Test-Path -LiteralPath (Join-Path $StageRoot $requiredRootFile) -PathType Leaf)) {
        throw "Required local runtime file is absent from release: $requiredRootFile"
    }
}

$stagePalSchemaRoot = Join-Path $StageRoot 'PalSchema'
if (-not (Test-Path -LiteralPath $stagePalSchemaRoot -PathType Container)) {
    throw "Validated release PalSchema directory is missing: $stagePalSchemaRoot"
}
$palSchemaRelatives = @(
    Get-ChildItem -LiteralPath $stagePalSchemaRoot -Recurse -File |
        Sort-Object FullName |
        ForEach-Object { $_.FullName.Substring($StageRoot.Length + 1) }
)
foreach ($requiredSchema in @(
    'PalSchema\items\zoe_assault_rifle.json',
    'PalSchema\items\zoe_multi_guided_missile_launcher.json',
    'PalSchema\raw\human_parameter.json',
    'PalSchema\raw\partner_skill_parameter.json',
    'PalSchema\raw\partner_skill_text.json',
    'PalSchema\translations\global\zoe_support_fire.json',
    'PalSchema\translations\ko\zoe_support_fire.json'
)) {
    if ($palSchemaRelatives -notcontains $requiredSchema) {
        throw "Required helicopter PalSchema file is absent from release: $requiredSchema"
    }
}

# Keep every live install an exact runtime-script mirror of the validated
# package. Older test files, timestamped backups, and retired modules are moved
# into this deployment's recoverable backup instead of being left loadable.
$staleScriptCount = 0
foreach ($install in $installRoots) {
    $installScriptsRoot = Join-Path $install.Root 'Scripts'
    if (-not (Test-Path -LiteralPath $installScriptsRoot -PathType Container)) {
        continue
    }
    $allowedScriptsRoot =
        [IO.Path]::GetFullPath($installScriptsRoot).TrimEnd('\') + '\'
    $installedScripts = @(
        Get-ChildItem -LiteralPath $installScriptsRoot -Recurse -File |
            Sort-Object FullName
    )
    foreach ($installedScript in $installedScripts) {
        $installedPath = [IO.Path]::GetFullPath($installedScript.FullName)
        if (-not $installedPath.StartsWith(
            $allowedScriptsRoot,
            [StringComparison]::OrdinalIgnoreCase
        )) {
            throw "Unsafe installed script path: $installedPath"
        }
        $relative = $installedPath.Substring($install.Root.Length + 1)
        if ($runtimeRelatives -contains $relative) {
            continue
        }
        $staleBackup = Join-Path $backupRoot (
            'stale-scripts\' + $install.Name + '\' + $relative
        )
        $staleBackupDirectory = Split-Path -Parent $staleBackup
        New-Item -ItemType Directory -Path $staleBackupDirectory -Force |
            Out-Null
        Move-Item -LiteralPath $installedPath -Destination $staleBackup
        $staleScriptCount++
        Write-Output (
            "HELICOPTER_DEPLOY CLEAN name=$($install.Name) " +
            "relative=$relative backup=$staleBackup"
        )
    }
}
Write-Output "HELICOPTER_DEPLOY CLEAN stale_scripts=$staleScriptCount"

$deploymentRelatives = @(
    'Info.json',
    'enabled.txt',
    'dlls\main.dll'
) + @($runtimeRelatives) + @($palSchemaRelatives) + @(
    'LogicMods\ZoeSupportFire.pak',
    'Paks\ZoeSupportFire_Native_P.pak'
)
$mappings = [System.Collections.Generic.List[object]]::new()
foreach ($install in $installRoots) {
    foreach ($relative in $deploymentRelatives) {
        $mappings.Add([pscustomobject]@{
            Name = $install.Name + '-' + $relative.Replace('\', '-')
            Source = Join-Path $StageRoot $relative
            Target = Join-Path $install.Root $relative
            AllowedRoot = $install.Root
        })
    }
}
$logicPakRoot = Join-Path $GameRoot 'Pal\Content\Paks\LogicMods'
$nativePakRoot = Join-Path $GameRoot `
    'Pal\Content\Paks\~WorkshopMods\ZoeSupportFire'
$activePalSchemaRoot = Join-Path $ue4ssModsRoot `
    'PalSchema\mods\ZoeSupportFire'
$expectedActivePalSchemaRelatives = @(
    $palSchemaRelatives |
        ForEach-Object { $_.Substring('PalSchema\'.Length) }
)
$stalePalSchemaCount = 0
if (Test-Path -LiteralPath $activePalSchemaRoot -PathType Container) {
    $allowedActivePalSchemaRoot =
        [IO.Path]::GetFullPath($activePalSchemaRoot).TrimEnd('\') + '\'
    foreach ($installedFile in Get-ChildItem -LiteralPath $activePalSchemaRoot -Recurse -File) {
        $installedPath = [IO.Path]::GetFullPath($installedFile.FullName)
        if (-not $installedPath.StartsWith(
            $allowedActivePalSchemaRoot,
            [StringComparison]::OrdinalIgnoreCase
        )) {
            throw "Unsafe active PalSchema path: $installedPath"
        }
        $relative = $installedPath.Substring($allowedActivePalSchemaRoot.Length)
        if ($expectedActivePalSchemaRelatives -contains $relative) {
            continue
        }
        $staleBackup = Join-Path $backupRoot ('stale-palschema\' + $relative)
        $staleBackupDirectory = Split-Path -Parent $staleBackup
        New-Item -ItemType Directory -Path $staleBackupDirectory -Force |
            Out-Null
        Move-Item -LiteralPath $installedPath -Destination $staleBackup
        $stalePalSchemaCount++
        Write-Output (
            "HELICOPTER_DEPLOY CLEAN active_palschema_relative=$relative " +
            "backup=$staleBackup"
        )
    }
}
Write-Output "HELICOPTER_DEPLOY CLEAN stale_palschema=$stalePalSchemaCount"
$mappings.Add([pscustomobject]@{
    Name = 'ActiveLogicPak'
    Source = Join-Path $StageRoot 'LogicMods\ZoeSupportFire.pak'
    Target = Join-Path $logicPakRoot 'ZoeSupportFire.pak'
    AllowedRoot = $logicPakRoot
})
$mappings.Add([pscustomobject]@{
    Name = 'ActiveNativePak'
    Source = Join-Path $StageRoot 'Paks\ZoeSupportFire_Native_P.pak'
    Target = Join-Path $nativePakRoot 'ZoeSupportFire_Native_P.pak'
    AllowedRoot = $nativePakRoot
})
foreach ($relative in $palSchemaRelatives) {
    $loaderRelative = $relative.Substring('PalSchema\'.Length)
    $mappings.Add([pscustomobject]@{
        Name = 'ActivePalSchema-' + $loaderRelative.Replace('\', '-')
        Source = Join-Path $StageRoot $relative
        Target = Join-Path $activePalSchemaRoot $loaderRelative
        AllowedRoot = $activePalSchemaRoot
    })
}

foreach ($mapping in $mappings) {
    $source = [IO.Path]::GetFullPath($mapping.Source)
    $target = [IO.Path]::GetFullPath($mapping.Target)
    $allowed = [IO.Path]::GetFullPath($mapping.AllowedRoot).TrimEnd('\') + '\'
    if (-not $target.StartsWith(
        $allowed,
        [StringComparison]::OrdinalIgnoreCase
    )) {
        throw "Unsafe deployment target: $target"
    }
    if (-not (Test-Path -LiteralPath $source -PathType Leaf)) {
        throw "Deployment source is missing: $source"
    }
    $targetDirectory = Split-Path -Parent $target
    if (-not (Test-Path -LiteralPath $targetDirectory -PathType Container)) {
        New-Item -ItemType Directory -Path $targetDirectory -Force | Out-Null
        if (-not (Test-Path -LiteralPath $targetDirectory -PathType Container)) {
            throw "Exact target directory could not be created: $targetDirectory"
        }
    }

    $backup = Join-Path $backupRoot ($mapping.Name + '.before')
    if (Test-Path -LiteralPath $target -PathType Leaf) {
        Copy-Item -LiteralPath $target -Destination $backup -Force
    }

    $expectedHash =
        (Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash
    $temporary = $target + '.zsf-stage-' + [Guid]::NewGuid().ToString('N')
    Copy-Item -LiteralPath $source -Destination $temporary
    $temporaryHash =
        (Get-FileHash -LiteralPath $temporary -Algorithm SHA256).Hash
    if ($temporaryHash -ne $expectedHash) {
        throw "Staging hash mismatch: $target"
    }

    if (Test-Path -LiteralPath $target -PathType Leaf) {
        $replacementBackup =
            $target + '.zsf-replaced-' + [Guid]::NewGuid().ToString('N')
        [IO.File]::Replace(
            $temporary,
            $target,
            $replacementBackup,
            $true
        )
        Move-Item `
            -LiteralPath $replacementBackup `
            -Destination ($backup + '.replace') `
            -Force
    } else {
        Move-Item -LiteralPath $temporary -Destination $target
    }
    $actualHash = (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash
    if ($actualHash -ne $expectedHash) {
        throw "Deployed hash mismatch: $target"
    }
    Write-Output "HELICOPTER_DEPLOY PASS name=$($mapping.Name) sha256=$actualHash path=$target"
}

if ($LogLevel -ne '') {
    $mainLuaTargets = @(
        $mappings |
            Where-Object { $_.Target -like '*\Scripts\main.lua' } |
            ForEach-Object { [IO.Path]::GetFullPath($_.Target) }
    )
    if ($mainLuaTargets.Count -eq 0) {
        throw 'LogLevel was requested but no deployed main.lua was found.'
    }
    foreach ($mainLua in $mainLuaTargets) {
        $content = [IO.File]::ReadAllText($mainLua)
        $updated = $content -replace 'log_level = "OFF"',
            ('log_level = "' + $LogLevel + '"')
        if ($updated -eq $content -and
            $content -notmatch ('log_level = "' + $LogLevel + '"')) {
            throw "log_level line was not found in: $mainLua"
        }
        [IO.File]::WriteAllText($mainLua, $updated)
        Write-Output "HELICOPTER_DEPLOY log_level=$LogLevel path=$mainLua"
    }
}

Write-Output "HELICOPTER_DEPLOY backup=$backupRoot files=$($mappings.Count)"
