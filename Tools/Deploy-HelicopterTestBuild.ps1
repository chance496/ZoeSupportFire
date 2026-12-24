[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$StageRoot,
    [string]$GameRoot = 'E:\SteamLibrary\steamapps\common\Palworld',
    # 스테이지 main.lua 는 운영 WARN 레벨로 출하된다. 진단 세션은 이
    # 스위치로 배포 직후 모든 설치본의 현재 허용 레벨을 원자적으로
    # 재기록한다(수동 재활성 단계의 근본 대체).
    [ValidateSet('', 'ERROR', 'WARN', 'INFO', 'DEBUG')]
    [string]$LogLevel = '',
    # Local, clean-start A/B only. Stock roster UFunction is left unhooked;
    # existing 500ms observation preserves party UI and bounded snapshots.
    [switch]$GliderIsolation
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'UE4SSLoadOrder.ps1')
$projectRoot = Split-Path -Parent $PSScriptRoot
$StageRoot = [IO.Path]::GetFullPath($StageRoot)
if (-not (Test-Path -LiteralPath $StageRoot -PathType Container)) {
    throw "Validated release stage is missing: $StageRoot"
}
if (Get-Process 'Palworld-Win64-Shipping', 'Palworld' -ErrorAction SilentlyContinue) {
    throw 'Palworld is running; exact-file deployment was refused.'
}
$stageInfo = Get-Content -LiteralPath (Join-Path $StageRoot 'Info.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$sourceInfo = Get-Content -LiteralPath (Join-Path $projectRoot 'Info.json') -Raw -Encoding UTF8 | ConvertFrom-Json
if ($stageInfo.PackageName -ne 'ZoeSupportFire' -or
    $stageInfo.MinRevision -ne 106792 -or
    $stageInfo.MinRevision -ne $sourceInfo.MinRevision -or
    $stageInfo.Version -ne $sourceInfo.Version) {
    throw 'Stage metadata is stale or does not match the audited Palworld 1.1.1.106792 source release.'
}
if ($GliderIsolation -and $LogLevel -notin @('INFO', 'DEBUG')) {
    throw 'GliderIsolation requires INFO or DEBUG for its bounded diagnostic evidence.'
}

# Reject an old A/B entrypoint before touching activation or installed files.
# Diagnostics, when requested, are enabled only after this production check.
$stageMainText = Get-Content -LiteralPath (Join-Path $StageRoot 'Scripts\main.lua') -Raw -Encoding UTF8
foreach ($entrypointOption in @(
    'diagnostics_enabled\s*=\s*false',
    'glider_probe_enabled\s*=\s*false',
    'party_roster_hook_enabled\s*=\s*false',
    'party_watchdog_profile\s*=\s*"CONTROL"',
    'log_level\s*=\s*"WARN"'
)) {
    if ([regex]::Matches($stageMainText,
        ('(?m)^\s*' + $entrypointOption + ',\s*$')).Count -ne 1) {
        throw "Deployment stage violates the slot-safe production contract: $entrypointOption"
    }
}

# Reject a stale ordinal-bound DLL before changing activation, backups, or any
# installed payload. Export reordering is supported; missing ABI names fail
# closed and require a bridge rebuild.
$nativeContractCheck =
    Join-Path $PSScriptRoot 'Test-NativeBridgeUE4SSContract.ps1'
$stageBridgeDll = Join-Path $StageRoot 'dlls\main.dll'
$ue4ssDll = Join-Path $GameRoot 'Mods\NativeMods\UE4SS\UE4SS.dll'
& $nativeContractCheck `
    -BridgeSource (Join-Path $projectRoot 'NativeBridge\zoe_damage_bridge.cpp') `
    -BridgeDll $stageBridgeDll `
    -UE4SSDll $ue4ssDll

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
$updatedModLines = @(Get-ZoeUE4SSLoadOrder -Lines @(
    Get-Content -LiteralPath $ue4ssModsFile
))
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
$gameRootFull = [IO.Path]::GetFullPath($GameRoot)
$steamAppsRoot = Split-Path -Parent (Split-Path -Parent $gameRootFull)
$workshopAppRoot = [IO.Path]::GetFullPath(
    (Join-Path $steamAppsRoot 'workshop\content\1623730')
)
$workshopContentRoot = [IO.Path]::GetFullPath(
    (Join-Path $workshopAppRoot '3774098973')
)
$allowedWorkshopPrefix = $workshopAppRoot.TrimEnd('\') + '\'
if (-not $workshopContentRoot.StartsWith(
    $allowedWorkshopPrefix,
    [StringComparison]::OrdinalIgnoreCase
)) {
    throw "Unsafe Workshop content root: $workshopContentRoot"
}
if ((Test-Path -LiteralPath $workshopContentRoot -PathType Container) -and
    @(Get-ChildItem -LiteralPath $workshopContentRoot -Recurse -File -Force).Count -gt 0) {
    # Steam can leave empty directory trees after an unsubscribe. Those have
    # no installable payload and are not a subscribed source to overwrite.
    # A subscribed package is reinstalled into NativeMods immediately before
    # UE4SS starts. Include that exact local Workshop source in the reversible
    # deployment or the game silently replaces the diagnostic candidate.
    $workshopMarker = Join-Path $workshopContentRoot '.workshop.json'
    if (-not (Test-Path -LiteralPath $workshopMarker -PathType Leaf)) {
        throw "Subscribed Workshop marker is missing: $workshopMarker"
    }
    $workshopMetadata =
        Get-Content -Raw -Encoding UTF8 -LiteralPath $workshopMarker |
            ConvertFrom-Json
    if ([string]$workshopMetadata.publishedfileid -ne '3774098973') {
        throw "Unexpected Workshop source identity: $workshopContentRoot"
    }
    $installRoots += [pscustomobject]@{
        Name = 'WorkshopSource'
        Root = $workshopContentRoot
    }
    Write-Output (
        "HELICOPTER_DEPLOY PASS workshop_source=included " +
        "path=$workshopContentRoot"
    )
}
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
    'Scripts\zsf\lifecycle_dispatcher.lua',
    'Scripts\zsf\glider_probe.lua',
    'Scripts\zsf\party_recovery.lua',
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
    '.workshop.json',
    'Info.json',
    'enabled.txt',
    'thumbnail.png',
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

# Keep the staged DLL and per-install PalSchema payload exact as well. These
# directories previously accumulated timestamped DLL backups and retired schema
# files even though the active global PalSchema mirror was already clean. Move
# only files outside the validated allowlist into this deployment's backup.
$staleInstallPayloadCount = 0
$installPayloadPolicies = @(
    [pscustomobject]@{
        Directory = 'dlls'
        Expected = @('dlls\main.dll')
    },
    [pscustomobject]@{
        Directory = 'PalSchema'
        Expected = @($palSchemaRelatives)
    }
)
foreach ($install in $installRoots) {
    $installRootFull = [IO.Path]::GetFullPath($install.Root).TrimEnd('\')
    foreach ($policy in $installPayloadPolicies) {
        $payloadRoot = Join-Path $installRootFull $policy.Directory
        if (-not (Test-Path -LiteralPath $payloadRoot -PathType Container)) {
            continue
        }
        $allowedPayloadRoot =
            [IO.Path]::GetFullPath($payloadRoot).TrimEnd('\') + '\'
        foreach ($installedFile in @(
                Get-ChildItem -LiteralPath $payloadRoot -Recurse -File |
                    Sort-Object FullName
            )) {
            $installedPath = [IO.Path]::GetFullPath($installedFile.FullName)
            if (-not $installedPath.StartsWith(
                $allowedPayloadRoot,
                [StringComparison]::OrdinalIgnoreCase
            )) {
                throw "Unsafe installed payload path: $installedPath"
            }
            $relative = $installedPath.Substring($installRootFull.Length + 1)
            if (@($policy.Expected) -contains $relative) {
                continue
            }
            $staleBackup = Join-Path $backupRoot (
                'stale-install-payload\' + $install.Name + '\' + $relative
            )
            $staleBackupDirectory = Split-Path -Parent $staleBackup
            New-Item `
                -ItemType Directory `
                -Path $staleBackupDirectory `
                -Force |
                Out-Null
            Move-Item -LiteralPath $installedPath -Destination $staleBackup
            $staleInstallPayloadCount++
            Write-Output (
                "HELICOPTER_DEPLOY CLEAN name=$($install.Name) " +
                "relative=$relative backup=$staleBackup"
            )
        }
    }
}
Write-Output (
    "HELICOPTER_DEPLOY CLEAN stale_install_payload=" +
    $staleInstallPayloadCount
)

$deploymentRelatives = @(
    '.workshop.json',
    'Info.json',
    'enabled.txt',
    'thumbnail.png',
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

    $expectedHash =
        (Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash
    $backup = Join-Path $backupRoot ($mapping.Name + '.before')
    if (Test-Path -LiteralPath $target -PathType Leaf) {
        $currentHash =
            (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash
        if ($currentHash -eq $expectedHash) {
            Write-Output (
                "HELICOPTER_DEPLOY PASS name=$($mapping.Name) " +
                "sha256=$currentHash unchanged=true path=$target"
            )
            continue
        }
        Copy-Item -LiteralPath $target -Destination $backup -Force
    }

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

# The release stage is an exact allowlist. Refuse to report a successful local
# deployment if any install root still has a missing or extra payload file.
$expectedInstallRelatives = @($deploymentRelatives | Sort-Object -Unique)
foreach ($install in $installRoots) {
    $installRootFull = [IO.Path]::GetFullPath($install.Root).TrimEnd('\')
    $actualInstallRelatives = @(
        Get-ChildItem -LiteralPath $installRootFull -Recurse -File |
            ForEach-Object {
                [IO.Path]::GetFullPath($_.FullName).Substring(
                    $installRootFull.Length + 1
                )
            } |
            Sort-Object -Unique
    )
    $installDifference = @(
        Compare-Object `
            -ReferenceObject $expectedInstallRelatives `
            -DifferenceObject $actualInstallRelatives
    )
    if ($installDifference.Count -ne 0) {
        $details = @(
            $installDifference |
                ForEach-Object {
                    "$($_.SideIndicator)$($_.InputObject)"
                }
        )
        throw (
            "Installed payload differs from release stage: " +
            "name=$($install.Name) details=$($details -join ',')"
        )
    }
    Write-Output (
        "HELICOPTER_DEPLOY PASS exact_file_set " +
        "name=$($install.Name) files=$($actualInstallRelatives.Count)"
    )
}

if ($LogLevel -ne '') {
    $mainLuaTargets = @(
        $installRoots |
            ForEach-Object {
                [IO.Path]::GetFullPath(
                    (Join-Path $_.Root 'Scripts\main.lua')
                )
            }
    )
    $uniqueMainLuaTargets = @($mainLuaTargets | Sort-Object -Unique)
    if ($mainLuaTargets.Count -ne $installRoots.Count -or
        $uniqueMainLuaTargets.Count -ne $installRoots.Count) {
        throw 'LogLevel target enumeration did not cover every install root.'
    }
    foreach ($mainLua in $mainLuaTargets) {
        if (-not (Test-Path -LiteralPath $mainLua -PathType Leaf)) {
            throw "Deployed main.lua is missing: $mainLua"
        }
        $content = [IO.File]::ReadAllText($mainLua)
        $updated = $content -replace
            'log_level = "(?:OFF|ERROR|WARN|INFO|DEBUG)"',
            ('log_level = "' + $LogLevel + '"')
        if ($updated -eq $content -and
            $content -notmatch ('log_level = "' + $LogLevel + '"')) {
            throw "log_level line was not found in: $mainLua"
        }
        [IO.File]::WriteAllText($mainLua, $updated)
        $verified = [IO.File]::ReadAllText($mainLua)
        $levelMatches = @(
            [regex]::Matches(
                $verified,
                'log_level = "(?<level>OFF|ERROR|WARN|INFO|DEBUG)"'
            )
        )
        if ($levelMatches.Count -ne 1 -or
            $levelMatches[0].Groups['level'].Value -ne $LogLevel) {
            throw "log_level verification failed in: $mainLua"
        }
        Write-Output "HELICOPTER_DEPLOY log_level=$LogLevel path=$mainLua"
    }
}

if ($GliderIsolation) {
    foreach ($install in $installRoots) {
        $mainLua = Join-Path $install.Root 'Scripts\main.lua'
        $content = [IO.File]::ReadAllText($mainLua)
        $changes = [ordered]@{
            'glider_probe_enabled = false' = 'glider_probe_enabled = true'
            'party_roster_hook_enabled = true' = 'party_roster_hook_enabled = false'
            'party_watchdog_profile = "IDLE_AFTER_INITIAL_RECOVERY"' =
                'party_watchdog_profile = "CONTROL"'
        }
        foreach ($before in $changes.Keys) {
            $after = $changes[$before]
            $beforeCount = [regex]::Matches($content, [regex]::Escape($before)).Count
            $afterCount = [regex]::Matches($content, [regex]::Escape($after)).Count
            if ($beforeCount -eq 1 -and $afterCount -eq 0) {
                $content = $content.Replace($before, $after)
            } elseif ($beforeCount -ne 0 -or $afterCount -ne 1) {
                throw "Glider isolation option is not unique: $before in $mainLua"
            }
        }
        [IO.File]::WriteAllText($mainLua, $content)
        $verified = [IO.File]::ReadAllText($mainLua)
        foreach ($after in $changes.Values) {
            if ([regex]::Matches($verified, [regex]::Escape($after)).Count -ne 1) {
                throw "Glider isolation readback failed: $after in $mainLua"
            }
        }
        Write-Output "HELICOPTER_DEPLOY glider_isolation=true roster_hook=false observer_ms=500 probe=bounded path=$mainLua"
    }
}

Write-Output "HELICOPTER_DEPLOY backup=$backupRoot files=$($mappings.Count)"
