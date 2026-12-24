[CmdletBinding()]
param(
    [string]$OutputRoot,
    [string]$LuaCompiler,
    [string]$LuaInterpreter,
    [string]$UnrealPak =
        'E:\Epic Games\UE_5.1\Engine\Binaries\Win64\UnrealPak.exe'
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

function Read-ReleaseJson {
    param([Parameter(Mandatory)][string]$Path)
    $bytes = [System.IO.File]::ReadAllBytes($Path)
    if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and
        $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) {
        throw "Release JSON must be UTF-8 without BOM: $Path"
    }
    $strictUtf8 = [System.Text.UTF8Encoding]::new($false, $true)
    return $strictUtf8.GetString($bytes) | ConvertFrom-Json
}

$forbiddenReleaseMarkerPattern = [regex]::new(
    'motorcycle|motorbike|bike|moto|\uC624\uD1A0\uBC14\uC774|\u30D0\u30A4\u30AF|\u6469\u6258\u8F66|\u041C\u043E\u0442\u043E\u0446\u0438\u043A\u043B',
    [System.Text.RegularExpressions.RegexOptions]::IgnoreCase -bor
        [System.Text.RegularExpressions.RegexOptions]::CultureInvariant
)

function Get-PakEntryPaths {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $UnrealPak -PathType Leaf)) {
        throw "UnrealPak is missing: $UnrealPak"
    }
    $listOutput = @(& $UnrealPak $Path -List 2>&1)
    if ($LASTEXITCODE -ne 0) {
        throw "PAK list failed: path=$Path exit=$LASTEXITCODE"
    }
    $listText = $listOutput -join "`n"
    return @(
        [regex]::Matches(
            $listText,
            '(?m)^LogPakFile: Display: "(?<path>[^"]+)" offset:'
        ) | ForEach-Object { $_.Groups['path'].Value }
    )
}

function Assert-NoForbiddenPakEntries {
    param([string]$Path)
    foreach ($entry in @(Get-PakEntryPaths -Path $Path)) {
        $match = $forbiddenReleaseMarkerPattern.Match($entry)
        if ($match.Success) {
            throw "Release PAK contains excluded entry: pak=$Path entry=$entry"
        }
    }
}

$repoRoot = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
if ([string]::IsNullOrWhiteSpace($OutputRoot)) {
    $OutputRoot = Join-Path $repoRoot 'Release'
}
$outputFull = [System.IO.Path]::GetFullPath($OutputRoot)
$infoPath = Join-Path $repoRoot 'Info.json'
$info = Read-ReleaseJson -Path $infoPath

if ($info.PackageName -ne 'ZoeSupportFire') {
    throw "Unexpected PackageName: $($info.PackageName)"
}
if ($info.ModName -ne 'ZOE Overhaul') {
    throw "Unexpected ModName: $($info.ModName)"
}
if ($info.MinRevision -ne 102642) {
    throw 'MinRevision must match the audited Palworld 1.0.4.102642 native profile.'
}
$packageVersion = $null
if ([string]$info.Version -notmatch '^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$' -or
    -not [version]::TryParse([string]$info.Version, [ref]$packageVersion)) {
    throw "Workshop package version must be a valid major.minor.patch: $($info.Version)"
}

$helicopterReleaseCheck = Join-Path $PSScriptRoot 'Test-HelicopterRelease.ps1'
if (-not (Test-Path -LiteralPath $helicopterReleaseCheck -PathType Leaf)) {
    throw "Helicopter release checker is missing: $helicopterReleaseCheck"
}
if ([string]::IsNullOrWhiteSpace($LuaInterpreter) -and
    -not [string]::IsNullOrWhiteSpace($LuaCompiler)) {
    $compilerDirectory = Split-Path -Parent $LuaCompiler
    $siblingInterpreter = Join-Path $compilerDirectory 'lua.exe'
    if (Test-Path -LiteralPath $siblingInterpreter -PathType Leaf) {
        $LuaInterpreter = $siblingInterpreter
    }
}
& $helicopterReleaseCheck -SourceOnly -LuaInterpreter $LuaInterpreter

$expectedDependencies = @('PalSchema', 'UE4SSExperimentalPW')
$dependencyDifference = @(
    Compare-Object `
        -ReferenceObject @($expectedDependencies | Sort-Object) `
        -DifferenceObject @(@($info.Dependencies) | Sort-Object)
)
if ($dependencyDifference.Count -ne 0) {
    throw "Unexpected dependencies: $(@($info.Dependencies) -join ', ')"
}
if (@($info.Tags) -notcontains 'Native') {
    throw 'Release metadata must disclose its native DLL with the Native tag.'
}

$installRules = @(
    $info.InstallRule | ForEach-Object {
        $rule = $_
        @($rule.Targets | ForEach-Object { "$($rule.Type):$_" })
    }
)
$expectedRules = @(
    'Lua:./Scripts',
    'Lua:./dlls',
    'Lua:./enabled.txt',
    'LogicMods:./LogicMods/',
    'Paks:./Paks/',
    'PalSchema:./PalSchema/'
)
$ruleDifference = @(
    Compare-Object `
        -ReferenceObject @($expectedRules | Sort-Object) `
        -DifferenceObject @($installRules | Sort-Object)
)
if ($ruleDifference.Count -ne 0) {
    throw "Unexpected install rules: $($installRules -join ', ')"
}

$trackerPath = Join-Path $repoRoot 'Workshop\.workshop.json'
$tracker = Read-ReleaseJson -Path $trackerPath
if ([string]$tracker.publishedfileid -ne '3774098973') {
    throw "Unexpected Workshop item id: $($tracker.publishedfileid)"
}
if ([string]$tracker.last_published_version -notmatch '^\d+\.\d+\.\d+$' -or
    [version]$tracker.last_published_version -gt [version]$info.Version) {
    throw "Workshop tracker version must be valid and no newer than the package: $($tracker.last_published_version)"
}
$supportNotesPath = Join-Path $repoRoot 'Workshop\README.txt'
if (-not (Test-Path -LiteralPath $supportNotesPath -PathType Leaf)) {
    throw "Release installation and support notes are missing: $supportNotesPath"
}

$releaseName = "ZoeSupportFire-$($info.Version)-Workshop"
$stageRoot = [System.IO.Path]::GetFullPath((Join-Path $outputFull $releaseName))
$outputPrefix = $outputFull.TrimEnd('\') + '\'
if (-not $stageRoot.StartsWith(
        $outputPrefix,
        [System.StringComparison]::OrdinalIgnoreCase
    )) {
    throw "Unsafe staging path: $stageRoot"
}

$sourceDll = Join-Path $repoRoot 'dlls\main.dll'
if (-not (Test-Path -LiteralPath $sourceDll -PathType Leaf)) {
    throw "Native dodge bridge is missing: $sourceDll"
}
$nativeContractCheck =
    Join-Path $PSScriptRoot 'Test-NativeBridgeUE4SSContract.ps1'
& $nativeContractCheck -BridgeDll $sourceDll

New-Item -ItemType Directory -Force -Path $outputFull | Out-Null
if (Test-Path -LiteralPath $stageRoot) {
    Remove-Item -LiteralPath $stageRoot -Recurse -Force
}
New-Item -ItemType Directory -Path $stageRoot | Out-Null

foreach ($file in @('Info.json', 'enabled.txt', 'thumbnail.png')) {
    Copy-Item `
        -LiteralPath (Join-Path $repoRoot $file) `
        -Destination (Join-Path $stageRoot $file)
}
Copy-Item `
    -LiteralPath $trackerPath `
    -Destination (Join-Path $stageRoot '.workshop.json')
Copy-Item `
    -LiteralPath $supportNotesPath `
    -Destination (Join-Path $stageRoot 'README.txt')

$dllBytes = [System.IO.File]::ReadAllBytes($sourceDll)
if ($dllBytes.Length -lt 256) {
    throw "Native dodge bridge is unexpectedly small: $($dllBytes.Length) bytes"
}
if ($dllBytes[0] -ne 0x4D -or $dllBytes[1] -ne 0x5A) {
    throw 'Native dodge bridge does not have an MZ executable header'
}
$peOffset = [System.BitConverter]::ToInt32($dllBytes, 0x3C)
if ($peOffset -lt 0x40 -or $peOffset -gt ($dllBytes.Length - 6)) {
    throw "Native dodge bridge has an invalid PE offset: $peOffset"
}
if (
    $dllBytes[$peOffset] -ne 0x50 -or
    $dllBytes[$peOffset + 1] -ne 0x45 -or
    $dllBytes[$peOffset + 2] -ne 0x00 -or
    $dllBytes[$peOffset + 3] -ne 0x00
) {
    throw 'Native dodge bridge does not have a valid PE signature'
}
$peMachine = [System.BitConverter]::ToUInt16($dllBytes, $peOffset + 4)
if ($peMachine -ne 0x8664) {
    throw ('Native dodge bridge is not x64: machine=0x{0:X4}' -f $peMachine)
}
$dllAscii = [System.Text.Encoding]::ASCII.GetString($dllBytes)
$dllUnicode = [System.Text.Encoding]::Unicode.GetString($dllBytes)
foreach ($requiredExport in @('start_mod', 'uninstall_mod')) {
    if ($dllAscii.IndexOf($requiredExport, [System.StringComparison]::Ordinal) -lt 0) {
        throw "Native dodge bridge export is missing: $requiredExport"
    }
}
foreach ($requiredGuardMarker in @('STALE_BLOCKED', 'CURRENT_ALLOWED', 'DISABLED_UNVERIFIED_CAPTURE')) {
    if (-not $dllAscii.Contains($requiredGuardMarker)) {
        throw "Release native bridge is missing the common glider guard: $requiredGuardMarker"
    }
}
foreach ($forbiddenNativeMarker in @(
    'zoe-native-dodge.log',
    'ZSF_NativeDamagePopupEvent',
    'ZSF_NativePerformanceOnUpdateWorkV1',
    'ZSF_PERF_SNAPSHOT_V1',
    'zsf_perf_snapshot',
    'REQUEST_BEGIN',
    'CAPTURE_COPY',
    'glider-cause-trace.log',
    'STANDALONE_ONLY',
    'ZSF_GliderStandaloneV1'
)) {
    if ($dllAscii.IndexOf(
            $forbiddenNativeMarker,
            [System.StringComparison]::Ordinal
        ) -ge 0 -or
        $dllUnicode.IndexOf(
            $forbiddenNativeMarker,
            [System.StringComparison]::Ordinal
        ) -ge 0) {
        throw "Release native bridge contains test/diagnostic marker: $forbiddenNativeMarker"
    }
}
$sourceDllHash = (Get-FileHash -Algorithm SHA256 -LiteralPath $sourceDll).Hash
$stageDlls = Join-Path $stageRoot 'dlls'
New-Item -ItemType Directory -Path $stageDlls | Out-Null
Copy-Item `
    -LiteralPath $sourceDll `
    -Destination (Join-Path $stageDlls 'main.dll')

$sourceScripts = Join-Path $repoRoot 'Scripts'
$stageScripts = Join-Path $stageRoot 'Scripts'
$sourceMainText = Get-Content -LiteralPath (Join-Path $sourceScripts 'main.lua') -Raw -Encoding UTF8
foreach ($entrypointOption in @(
    'diagnostics_enabled\s*=\s*false',
    'glider_probe_enabled\s*=\s*false',
    'party_roster_hook_enabled\s*=\s*false',
    'party_watchdog_profile\s*=\s*"CONTROL"',
    'log_level\s*=\s*"WARN"'
)) {
    if ([regex]::Matches($sourceMainText,
        ('(?m)^\s*' + $entrypointOption + ',\s*$')).Count -ne 1) {
        throw "Release main.lua violates the slot-safe production contract: $entrypointOption"
    }
}
$pending = [System.Collections.Generic.Queue[string]]::new()
$seen = [System.Collections.Generic.HashSet[string]]::new(
    [System.StringComparer]::OrdinalIgnoreCase
)
$releaseExcludedModules = [System.Collections.Generic.HashSet[string]]::new(
    [System.StringComparer]::OrdinalIgnoreCase
)
@(
    'zsf\commands.lua',
    'zsf\diagnostics.lua',
    'zsf\motorcycle\service.lua'
) | ForEach-Object {
    [void]$releaseExcludedModules.Add($_)
}
$pending.Enqueue('main.lua')
# Mod Options Framework 소비자 SDK(0.9.8, MIT/배포 지시에 따른 동봉).
# require 걷기는 zsf.* 패턴만 따라가므로 루트 파일 2종은 명시 등재한다.
$pending.Enqueue('PalModOptionsClient.lua')
$pending.Enqueue('pmo_json.lua')
$pending.Enqueue('VoiceFrameworkClient.lua')
$requirePattern = '\brequire\s*(?:\(\s*)?["''](?<module>zsf(?:\.[A-Za-z0-9_]+)+)["'']\s*\)?'

while ($pending.Count -gt 0) {
    $relativePath = $pending.Dequeue().Replace('/', '\')
    if (-not $seen.Add($relativePath)) {
        continue
    }

    $sourcePath = [System.IO.Path]::GetFullPath(
        (Join-Path $sourceScripts $relativePath)
    )
    $scriptsPrefix = [System.IO.Path]::GetFullPath($sourceScripts).TrimEnd('\') + '\'
    if (-not $sourcePath.StartsWith(
            $scriptsPrefix,
            [System.StringComparison]::OrdinalIgnoreCase
        )) {
        throw "Lua dependency escaped Scripts: $relativePath"
    }
    if (-not (Test-Path -LiteralPath $sourcePath -PathType Leaf)) {
        throw "Required Lua module is missing: $relativePath"
    }

    $sourceText = Get-Content -LiteralPath $sourcePath -Raw -Encoding UTF8
    foreach ($match in [regex]::Matches($sourceText, $requirePattern)) {
        $moduleName = $match.Groups['module'].Value
        $modulePath = $moduleName.Replace('.', '\') + '.lua'
        if (-not $releaseExcludedModules.Contains($modulePath) -and
            -not $seen.Contains($modulePath)) {
            $pending.Enqueue($modulePath)
        }
    }
}

foreach ($relativePath in @($seen | Sort-Object)) {
    $sourcePath = Join-Path $sourceScripts $relativePath
    $destinationPath = Join-Path $stageScripts $relativePath
    $destinationDirectory = Split-Path -Parent $destinationPath
    New-Item -ItemType Directory -Force -Path $destinationDirectory | Out-Null
    Copy-Item -LiteralPath $sourcePath -Destination $destinationPath
}

$stageLogicMods = Join-Path $stageRoot 'LogicMods'
New-Item -ItemType Directory -Path $stageLogicMods | Out-Null
$pakName = 'ZoeSupportFire.pak'
$sourcePak = Join-Path $repoRoot (Join-Path 'LogicMods' $pakName)
if (-not (Test-Path -LiteralPath $sourcePak -PathType Leaf)) {
    throw "Logic Mod package is missing: $sourcePak"
}
Copy-Item `
    -LiteralPath $sourcePak `
    -Destination (Join-Path $stageLogicMods $pakName)

$nativePakName = 'ZoeSupportFire_Native_P.pak'
$sourceNativePak = Join-Path $repoRoot (Join-Path 'Paks' $nativePakName)
if (-not (Test-Path -LiteralPath $sourceNativePak -PathType Leaf)) {
    throw "Native partner-icon PAK is missing: $sourceNativePak"
}
$stagePaks = Join-Path $stageRoot 'Paks'
New-Item -ItemType Directory -Path $stagePaks | Out-Null
Copy-Item `
    -LiteralPath $sourceNativePak `
    -Destination (Join-Path $stagePaks $nativePakName)

# Entry names are a release surface even when their package bytes are opaque.
# Reject every excluded standalone-feature marker in both staged PAK indexes.
Assert-NoForbiddenPakEntries -Path (Join-Path $stageLogicMods $pakName)
Assert-NoForbiddenPakEntries -Path (Join-Path $stagePaks $nativePakName)
& (Join-Path $PSScriptRoot 'Test-PakCompatibility.ps1') `
    -LogicPak (Join-Path $stageLogicMods $pakName) `
    -NativePak (Join-Path $stagePaks $nativePakName) -UnrealPak $UnrealPak

$sourcePalSchema = Join-Path $repoRoot 'PalSchema'
$stagePalSchema = Join-Path $stageRoot 'PalSchema'
$palSchemaFiles = @(Get-ChildItem -LiteralPath $sourcePalSchema -Recurse -File)
if ($palSchemaFiles.Count -ne 13) {
    throw "Expected exactly 13 ZoeSupportFire PalSchema files; found $($palSchemaFiles.Count)"
}
foreach ($file in $palSchemaFiles) {
    $relativePath = $file.FullName.Substring($sourcePalSchema.Length + 1)
    $destination = Join-Path $stagePalSchema $relativePath
    New-Item -ItemType Directory -Path (Split-Path -Parent $destination) -Force |
        Out-Null
    Copy-Item -LiteralPath $file.FullName -Destination $destination
}

# The stage is an exact allowlist, not a broad directory copy. This catches
# forgotten tests, diagnostic DLLs, obsolete Lua modules and duplicate payload
# files even when each individual required-file check below still succeeds.
$expectedStageFiles = [System.Collections.Generic.List[string]]::new()
foreach ($path in @(
    '.workshop.json',
    'enabled.txt',
    'Info.json',
    'README.txt',
    'thumbnail.png',
    'dlls/main.dll',
    'LogicMods/ZoeSupportFire.pak',
    'Paks/ZoeSupportFire_Native_P.pak'
)) {
    $expectedStageFiles.Add($path)
}
foreach ($relativePath in @($seen)) {
    $expectedStageFiles.Add(
        ('Scripts/' + $relativePath.Replace('\', '/'))
    )
}
foreach ($file in $palSchemaFiles) {
    $relativePath = $file.FullName.Substring(
        $sourcePalSchema.Length + 1
    ).Replace('\', '/')
    $expectedStageFiles.Add('PalSchema/' + $relativePath)
}
$actualStageFiles = @(
    Get-ChildItem -LiteralPath $stageRoot -Recurse -File |
        ForEach-Object {
            $_.FullName.Substring($stageRoot.Length + 1).Replace('\', '/')
        }
)
$stageDifference = @(
    Compare-Object `
        -ReferenceObject @($expectedStageFiles | Sort-Object -Unique) `
        -DifferenceObject @($actualStageFiles | Sort-Object -Unique)
)
if ($stageDifference.Count -ne 0) {
    $details = @(
        $stageDifference | ForEach-Object {
            "$($_.SideIndicator)$($_.InputObject)"
        }
    )
    throw "Release payload differs from exact allowlist: $($details -join ', ')"
}

# Every non-binary staged file is part of the public release surface. Scan the
# completed allowlist case-insensitively so wiring, options, metrics, comments,
# translations, and metadata cannot retain an excluded feature marker.
$binaryStageExtensions = @('.dll', '.pak', '.png')
foreach ($file in @(
        Get-ChildItem -LiteralPath $stageRoot -Recurse -File |
            Where-Object {
                $binaryStageExtensions -notcontains $_.Extension.ToLowerInvariant()
            }
    )) {
    $text = [System.IO.File]::ReadAllText($file.FullName)
    $match = $forbiddenReleaseMarkerPattern.Match($text)
    if ($match.Success) {
        $relativePath = $file.FullName.Substring(
            $stageRoot.Length + 1
        ).Replace('\', '/')
        throw "Release text contains excluded marker: file=$relativePath value=$($match.Value)"
    }
}

$requiredFiles = @(
    '.workshop.json',
    'enabled.txt',
    'Info.json',
    'README.txt',
    'thumbnail.png',
    'dlls\main.dll',
    'LogicMods\ZoeSupportFire.pak',
    'Paks\ZoeSupportFire_Native_P.pak',
    'PalSchema\items\zoe_assault_rifle.json',
    'PalSchema\items\zoe_multi_guided_missile_launcher.json',
    'PalSchema\raw\human_parameter.json',
    'PalSchema\raw\partner_skill.json',
    'PalSchema\raw\partner_skill_icon.json',
    'PalSchema\raw\partner_skill_parameter.json',
    'PalSchema\raw\partner_skill_text.json',
    'PalSchema\translations\global\zoe_support_fire.json',
    'PalSchema\translations\en\zoe_support_fire.json',
    'PalSchema\translations\ja\zoe_support_fire.json',
    'PalSchema\translations\ko\zoe_support_fire.json',
    'PalSchema\translations\ru\zoe_support_fire.json',
    'PalSchema\translations\zh-Hans\zoe_support_fire.json',
    'Scripts\main.lua',
    'Scripts\VoiceFrameworkClient.lua',
    'Scripts\zsf\bootstrap.lua',
    'Scripts\zsf\partner_data.lua',
    'Scripts\zsf\async_registry.lua',
    'Scripts\zsf\lifecycle_dispatcher.lua',
    'Scripts\zsf\glider_probe.lua',
    'Scripts\zsf\party_recovery.lua',
    'Scripts\zsf\combat\dodge_counter.lua',
    'Scripts\zsf\combat\missile_salvo.lua',
    'Scripts\zsf\combat\shot_observer.lua',
    'Scripts\zsf\hook_registry.lua',
    'Scripts\zsf\logger.lua',
    'Scripts\zsf\result.lua',
    'Scripts\zsf\voice\catalog.lua',
    'Scripts\zsf\voice\director.lua'
)
foreach ($relativePath in $requiredFiles) {
    if (-not (Test-Path -LiteralPath (Join-Path $stageRoot $relativePath) -PathType Leaf)) {
        throw "Missing release file: $relativePath"
    }
}

foreach ($forbiddenPath in @(
        'P2PalSchema',
        'Scripts\tests',
        'Scripts\zsf_test',
        'Scripts\zsf\commands.lua',
        'Scripts\zsf\diagnostics.lua',
        'Scripts\zsf\combat\missile_action.lua',
        'Scripts\zsf\combat\missile_action_proof.lua',
        'Scripts\zsf\motorcycle',
        'Tools',
        'NativeBridge',
        'Build',
        'Archive'
    )) {
    if (Test-Path -LiteralPath (Join-Path $stageRoot $forbiddenPath)) {
        throw "Development or incorrectly deployed content in release: $forbiddenPath"
    }
}

$forbiddenNativeArtifacts = @(
    Get-ChildItem -LiteralPath $stageRoot -Recurse -File |
        Where-Object {
            $_.Extension -in @('.cpp', '.h', '.hpp', '.obj', '.lib', '.pdb', '.exp')
        }
)
if ($forbiddenNativeArtifacts.Count -ne 0) {
    throw "Native development artifacts in release: $($forbiddenNativeArtifacts.FullName -join ', ')"
}
$stageDllFiles = @(Get-ChildItem -LiteralPath $stageDlls -File)
if ($stageDllFiles.Count -ne 1 -or $stageDllFiles[0].Name -ne 'main.dll') {
    throw "Unexpected DLL payload: $($stageDllFiles.Name -join ', ')"
}
$stageDllHash = (Get-FileHash -Algorithm SHA256 -LiteralPath $stageDllFiles[0].FullName).Hash
if ($stageDllHash -ne $sourceDllHash) {
    throw 'Staged native dodge bridge hash does not match the source DLL'
}

Get-ChildItem -LiteralPath $stageRoot -Recurse -File -Filter '*.json' |
    ForEach-Object {
        Read-ReleaseJson -Path $_.FullName | Out-Null
    }

if ([string]::IsNullOrWhiteSpace($LuaCompiler)) {
    $compilerCommand = Get-Command 'luac' -ErrorAction SilentlyContinue
    if ($null -eq $compilerCommand) {
        throw 'luac is required to validate the Workshop Lua package'
    }
    $LuaCompiler = $compilerCommand.Source
}
if (-not (Test-Path -LiteralPath $LuaCompiler -PathType Leaf)) {
    throw "Lua compiler is missing: $LuaCompiler"
}
foreach ($luaFile in Get-ChildItem -LiteralPath $stageScripts -Recurse -File -Filter '*.lua') {
    & $LuaCompiler -p $luaFile.FullName
    if ($LASTEXITCODE -ne 0) {
        throw "Lua syntax validation failed: $($luaFile.FullName)"
    }
}

# Validate the actual allowlisted payload, including optional client adapters.
& (Join-Path $PSScriptRoot 'Test-LuaLint.ps1') -ScriptsRoot $stageScripts
if ([string]::IsNullOrWhiteSpace($LuaInterpreter)) {
    $interpreterCommand = Get-Command 'lua' -ErrorAction SilentlyContinue
    if ($null -eq $interpreterCommand) { throw 'lua is required for staged bootstrap validation' }
    $LuaInterpreter = $interpreterCommand.Source
}
& $LuaInterpreter (Join-Path $PSScriptRoot 'Test-WorkshopBootstrap.lua') `
    $stageScripts (Join-Path $sourceScripts 'tests/mock_ue4ss.lua')
if ($LASTEXITCODE -ne 0) { throw 'Published payload bootstrap validation failed' }

$allSourceModules = @(
    Get-ChildItem -LiteralPath (Join-Path $sourceScripts 'zsf') -Recurse -File -Filter '*.lua' |
        ForEach-Object { $_.FullName.Substring($sourceScripts.Length + 1) }
)
$excludedModules = @(
    $allSourceModules |
        Where-Object { -not $seen.Contains($_) } |
        Sort-Object
)

$manifestPath = Join-Path $outputFull "$releaseName-files.sha256"
$manifestLines = Get-ChildItem -LiteralPath $stageRoot -Recurse -File |
    Sort-Object FullName |
    ForEach-Object {
        $relativePath = $_.FullName.Substring($stageRoot.Length + 1).Replace('\', '/')
        $hash = (Get-FileHash -Algorithm SHA256 -LiteralPath $_.FullName).Hash
        "$hash  $relativePath"
    }
$manifestLines | Set-Content -LiteralPath $manifestPath -Encoding UTF8

$zipPath = Join-Path $outputFull "$releaseName.zip"
if (Test-Path -LiteralPath $zipPath) {
    Remove-Item -LiteralPath $zipPath -Force
}
Add-Type -AssemblyName System.IO.Compression.FileSystem
[System.IO.Compression.ZipFile]::CreateFromDirectory(
    $stageRoot,
    $zipPath,
    [System.IO.Compression.CompressionLevel]::Optimal,
    $false
)
$zipHash = (Get-FileHash -Algorithm SHA256 -LiteralPath $zipPath).Hash
$zipHash | Set-Content -LiteralPath "$zipPath.sha256" -Encoding ASCII

$fileCount = @(Get-ChildItem -LiteralPath $stageRoot -Recurse -File).Count
$luaCount = @(Get-ChildItem -LiteralPath $stageScripts -Recurse -File -Filter '*.lua').Count
Write-Output "WORKSHOP_RELEASE PASS version=$($info.Version) files=$fileCount lua=$luaCount"
Write-Output "WORKSHOP_RELEASE install_types=Lua,LogicMods,Paks,PalSchema"
Write-Output "WORKSHOP_RELEASE paks=LogicMods/ZoeSupportFire.pak,Paks/ZoeSupportFire_Native_P.pak"
Write-Output "WORKSHOP_RELEASE native_bridge=dlls/main.dll sha256=$stageDllHash"
Write-Output "WORKSHOP_RELEASE excluded_modules=$($excludedModules -join ',')"
Write-Output "STAGING $stageRoot"
Write-Output "ZIP $zipPath"
Write-Output "ZIP_SHA256 $zipHash"
