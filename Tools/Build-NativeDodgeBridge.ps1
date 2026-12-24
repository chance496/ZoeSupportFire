[CmdletBinding()]
param(
    [string]$Configuration = 'Release',
    [string]$GameExecutable =
        'E:\SteamLibrary\steamapps\common\Palworld\Pal\Binaries\Win64\Palworld-Win64-Shipping.exe',
    [string]$UE4SSDll,
    [switch]$GliderCauseTrace,
    [string]$ArtifactDirectory
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$repoRoot = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$modsRoot = Split-Path -Parent (Split-Path -Parent $repoRoot)
$source = Join-Path $repoRoot 'NativeBridge\zoe_damage_bridge.cpp'
$outputDirectory = Join-Path $repoRoot 'dlls'
$buildDirectory = Join-Path $repoRoot 'Build\NativeDodgeBridge'
if ($GliderCauseTrace) {
    if ([string]::IsNullOrWhiteSpace($ArtifactDirectory)) { throw 'Diagnostic trace requires an isolated ArtifactDirectory.' }
    $outputDirectory = [IO.Path]::GetFullPath($ArtifactDirectory)
    $allowedTraceRoot = [IO.Path]::GetFullPath((Join-Path $repoRoot 'Build/GliderCauseTrace')) + [IO.Path]::DirectorySeparatorChar
    if (-not ($outputDirectory + [IO.Path]::DirectorySeparatorChar).StartsWith($allowedTraceRoot, [StringComparison]::OrdinalIgnoreCase)) {
        throw 'Diagnostic trace output must stay inside Build/GliderCauseTrace.'
    }
    $buildDirectory = Join-Path $repoRoot 'Build/GliderCauseTrace/native-objects'
} elseif (-not [string]::IsNullOrWhiteSpace($ArtifactDirectory)) {
    $outputDirectory = [IO.Path]::GetFullPath($ArtifactDirectory)
    $allowedCandidateRoot = [IO.Path]::GetFullPath((Join-Path $repoRoot 'Build')) + [IO.Path]::DirectorySeparatorChar
    if (-not ($outputDirectory + [IO.Path]::DirectorySeparatorChar).StartsWith($allowedCandidateRoot, [StringComparison]::OrdinalIgnoreCase)) {
        throw 'Candidate output must stay inside the repository Build directory.'
    }
    $buildDirectory = Join-Path $outputDirectory 'native-objects'
}
$objectDirectory = Join-Path $buildDirectory 'obj'
$output = Join-Path $outputDirectory 'main.dll'
$contractTest = Join-Path $PSScriptRoot 'Test-NativeBridgeUE4SSContract.ps1'
$traceInputs = @()
if ($GliderCauseTrace) {
    $traceInputs = @(foreach ($name in @('zoe_damage_bridge.cpp','ue4ss_lifecycle.hpp',
        'glider_load_guard.hpp','glider_load_signatures.hpp','glider_guard_runtime.inl',
        'glider_cause_trace.hpp','glider_cause_runtime.inl')) {
        $path = Join-Path $repoRoot ('NativeBridge/' + $name)
        [pscustomobject]@{ Path=$path; Hash=(Get-FileHash -LiteralPath $path).Hash }
    })
}
if ([string]::IsNullOrWhiteSpace($UE4SSDll)) {
    $UE4SSDll = Join-Path $modsRoot 'NativeMods\UE4SS\UE4SS.dll'
}

function Get-PeRvaOffset {
    param(
        [byte[]]$Bytes,
        [int]$PeOffset,
        [uint32]$Rva
    )

    $sectionCount = [BitConverter]::ToUInt16($Bytes, $PeOffset + 6)
    $optionalSize = [BitConverter]::ToUInt16($Bytes, $PeOffset + 20)
    $sectionTable = $PeOffset + 24 + $optionalSize
    for ($index = 0; $index -lt $sectionCount; $index++) {
        $section = $sectionTable + ($index * 40)
        $virtualSize = [BitConverter]::ToUInt32($Bytes, $section + 8)
        $virtualAddress = [BitConverter]::ToUInt32($Bytes, $section + 12)
        $rawSize = [BitConverter]::ToUInt32($Bytes, $section + 16)
        $rawAddress = [BitConverter]::ToUInt32($Bytes, $section + 20)
        $mappedSize = [Math]::Max([uint64]$virtualSize, [uint64]$rawSize)
        if ([uint64]$Rva -ge [uint64]$virtualAddress -and
            [uint64]$Rva -lt ([uint64]$virtualAddress + $mappedSize)) {
            return [int]([uint64]$rawAddress +
                ([uint64]$Rva - [uint64]$virtualAddress))
        }
    }
    throw ('RVA 0x{0:X} is outside every PE section' -f $Rva)
}

function Assert-PeSignature {
    param(
        [byte[]]$Bytes,
        [int]$PeOffset,
        [uint32]$Rva,
        [byte[]]$Signature,
        [string]$Label
    )

    $offset = Get-PeRvaOffset -Bytes $Bytes -PeOffset $PeOffset -Rva $Rva
    if ($offset -lt 0 -or $offset + $Signature.Length -gt $Bytes.Length) {
        throw "$Label signature is outside the game executable"
    }
    for ($index = 0; $index -lt $Signature.Length; $index++) {
        if ($Bytes[$offset + $index] -ne $Signature[$index]) {
            throw ('{0} signature mismatch at RVA 0x{1:X}' -f $Label, $Rva)
        }
    }
}

if (-not (Test-Path -LiteralPath $GameExecutable -PathType Leaf)) {
    throw "Current game executable is missing: $GameExecutable"
}
$gameBytes = [IO.File]::ReadAllBytes($GameExecutable)
$gamePeOffset = [BitConverter]::ToInt32($gameBytes, 0x3C)
if ($gamePeOffset -lt 0x40 -or
    $gamePeOffset + 0x100 -gt $gameBytes.Length -or
    $gameBytes[$gamePeOffset] -ne 0x50 -or
    $gameBytes[$gamePeOffset + 1] -ne 0x45) {
    throw 'Current game executable has an invalid PE header'
}
$gameTimestamp = [BitConverter]::ToUInt32($gameBytes, $gamePeOffset + 8)
$gameImageSize = [BitConverter]::ToUInt32($gameBytes, $gamePeOffset + 24 + 56)
if ($gameTimestamp -ne 0x6B20E3DB -or $gameImageSize -ne 0x09C95000) {
    throw ('Unsupported game executable: timestamp=0x{0:X8} image_size=0x{1:X8}' -f
        $gameTimestamp, $gameImageSize)
}
$bridgeSignatures = @(
    @{ Label = 'damage_entry'; Rva = [uint32]0x2C56100; Bytes = [byte[]]@(
        0x48,0x8B,0xC4,0x48,0x89,0x58,0x20,0x55,0x56,0x57,0x41,0x54) },
    @{ Label = 'damage_popup'; Rva = [uint32]0x2EE7400; Bytes = [byte[]]@(
        0x4C,0x8B,0xDC,0x49,0x89,0x5B,0x10,0x45,0x88,0x4B,0x20,
        0x49,0x89,0x4B,0x08,0x55) },
    @{ Label = 'resolve_owner'; Rva = [uint32]0x33C8AC0; Bytes = [byte[]]@(
        0x40,0x53,0x48,0x83,0xEC,0x20,0x48,0x8B,0xD9,0x48,0x85,0xC9) },
    @{ Label = 'play_action'; Rva = [uint32]0x2BF0D80; Bytes = [byte[]]@(
        0x48,0x89,0x5C,0x24,0x10,0x48,0x89,0x7C,0x24,0x18,0x55,
        0x48,0x8D,0xAC,0x24,0xE0,0xFE,0xFF,0xFF) },
    @{ Label = 'play_action_by_type'; Rva = [uint32]0x2BF0F70; Bytes = [byte[]]@(
        0x48,0x89,0x5C,0x24,0x10,0x48,0x89,0x74,0x24,0x18,
        0x48,0x89,0x7C,0x24,0x20,0x55,
        0x48,0x8D,0xAC,0x24,0xE0,0xFE,0xFF,0xFF) },
    @{ Label = 'advance_action_queue'; Rva = [uint32]0x2BF5490; Bytes = [byte[]]@(
        0x40,0x53,0x56,0x41,0x54,0x48,0x83,0xEC,0x50,0x48,0x8B,0xF1) }
)
foreach ($entry in $bridgeSignatures) {
    Assert-PeSignature `
        -Bytes $gameBytes `
        -PeOffset $gamePeOffset `
        -Rva $entry.Rva `
        -Signature $entry.Bytes `
        -Label $entry.Label
}
Write-Output ('NATIVE_DODGE_BRIDGE PASS game_timestamp=0x{0:X8} game_image_size=0x{1:X8}' -f
    $gameTimestamp, $gameImageSize)

# Reject unsupported glider callback layouts before replacing the output DLL.
# This relocates a read-only image in a private test process, never calls game code.
& (Join-Path $PSScriptRoot 'Test-NativeBridgeLifecycle.ps1') -Case native_game_contract -GameExecutable $GameExecutable
& (Join-Path $PSScriptRoot 'Test-NativeBridgeLifecycle.ps1') -Case glider_contract -GameExecutable $GameExecutable
if ($GliderCauseTrace) {
    & (Join-Path $PSScriptRoot 'Test-NativeBridgeLifecycle.ps1') -Case glider_trace_contract -GameExecutable $GameExecutable
}

foreach ($path in @($source, $repoRoot)) {
    if (-not (Test-Path -LiteralPath $path)) {
        throw "Required native bridge input is missing: $path"
    }
}
New-Item -ItemType Directory -Force -Path @(
    $outputDirectory,
    $buildDirectory,
    $objectDirectory
) | Out-Null

$vswhere = 'C:\Program Files (x86)\Microsoft Visual Studio\Installer\vswhere.exe'
if (-not (Test-Path -LiteralPath $vswhere -PathType Leaf)) {
    throw 'Visual Studio discovery tool is missing'
}
$visualStudio = & $vswhere `
    -latest `
    -products '*' `
    -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 `
    -property installationPath
if ([string]::IsNullOrWhiteSpace($visualStudio)) {
    throw 'Visual Studio C++ toolchain was not found'
}
$developerShell = Join-Path $visualStudio 'VC\Auxiliary\Build\vcvars64.bat'
if (-not (Test-Path -LiteralPath $developerShell -PathType Leaf)) {
    throw "Visual Studio developer shell is missing: $developerShell"
}
$toolsetRoot = Join-Path $visualStudio 'VC\Tools\MSVC'
$toolset = Get-ChildItem -LiteralPath $toolsetRoot -Directory |
    Where-Object {
        Test-Path -LiteralPath (Join-Path $_.FullName 'lib\x64\msvcprt.lib')
    } |
    Sort-Object { [version]$_.Name } -Descending |
    Select-Object -First 1
if ($null -eq $toolset) {
    throw 'No complete x64 MSVC toolset was found'
}
$toolsetVersion = ([version]$toolset.Name).ToString(2)

$optimization = if ($Configuration -eq 'Debug') { '/Od /Zi' } else { '/O2 /GL' }
$linkOptimization = if ($Configuration -eq 'Debug') { '/DEBUG' } else { '/LTCG /OPT:REF /OPT:ICF' }
$diagnostics = if ($Configuration -eq 'Debug') {
    '/DZSF_NATIVE_DIAGNOSTICS=1'
} else {
    '/DZSF_NATIVE_DIAGNOSTICS=0'
}
$traceDefinition = if ($GliderCauseTrace) { '/DZSF_GLIDER_CAUSE_TRACE=1' } else { '/DZSF_GLIDER_CAUSE_TRACE=0' }
$object = Join-Path $objectDirectory 'zoe_damage_bridge.obj'
$pdb = Join-Path $buildDirectory 'zoe_damage_bridge.pdb'
$importLibrary = Join-Path $buildDirectory 'zoe_damage_bridge.lib'
$vsInstallerDirectory = Split-Path -Parent $vswhere
$command = @(
    'set',
    ('"PATH=C:\Windows\System32;C:\Windows;C:\Windows\System32\Wbem;{0}"' -f
        $vsInstallerDirectory),
    '&&',
    'set', '"INCLUDE="', '&&',
    'set', '"LIB="', '&&',
    'set', '"VSCMD_VER="', '&&',
    'set', '"VCToolsInstallDir="', '&&',
    'call', ('"{0}"' -f $developerShell),
    ('-vcvars_ver={0}' -f $toolsetVersion), '&&',
    'cl.exe', '/nologo', '/std:c++20', '/EHsc', '/MD', '/LD', '/W4', '/utf-8',
    '/DUNICODE', '/D_UNICODE', $diagnostics, $traceDefinition, $optimization,
    ('/Fo"{0}"' -f $object),
    ('"{0}"' -f $source),
    '/link', $linkOptimization,
    ('/OUT:"{0}"' -f $output),
    ('/PDB:"{0}"' -f $pdb),
    ('/IMPLIB:"{0}"' -f $importLibrary)
) -join ' '

& $env:ComSpec /d /s /c $command
if ($LASTEXITCODE -ne 0) {
    throw "Native dodge bridge compilation failed with exit code $LASTEXITCODE"
}
if (-not (Test-Path -LiteralPath $output -PathType Leaf)) {
    throw "Native dodge bridge output is missing: $output"
}

& $contractTest `
    -BridgeSource $source `
    -BridgeDll $output `
    -UE4SSDll $UE4SSDll

& (Join-Path $PSScriptRoot 'Test-NativeBridgeLifecycle.ps1') -Case hardening_contract
& (Join-Path $PSScriptRoot 'Test-NativeBridgeLifecycle.ps1') -Case promotion_contract
& (Join-Path $PSScriptRoot 'Test-NativeBridgeLifecycle.ps1') -Case stamina_contract
& (Join-Path $PSScriptRoot 'Test-NativeBridgeLifecycle.ps1') -Case hook_abi_contract

$dllText = [Text.Encoding]::ASCII.GetString(
    [IO.File]::ReadAllBytes($output)
)
if ($GliderCauseTrace -ne $dllText.Contains('REQUEST_BEGIN')) {
    throw 'Diagnostic trace marker does not match the requested build type.'
}
$requiredAbiMarkers = @(
    'ZSF_NativeDamageRouteV2',
    'ZSF_NativeDamageDecisionV2',
    'ZSF_NativeBridgeOnReady',
    'ZSF_NativeMountedSPGuardV1',
    'ZSF_NativeMountedSPAcquireV1',
    'ZSF_NativeMountedSPReleaseV1',
    'ZSF_NativeMountedSPValidateV1'
)
foreach ($marker in $requiredAbiMarkers) {
    if (-not $dllText.Contains($marker)) {
        throw "Native bridge ABI marker is missing from the DLL: $marker"
    }
}
if ($Configuration -ne 'Debug') {
    $forbiddenReleaseMarkers = @(
        'ZSF_NativeShouldRejectDamage',
        'ZSF_NativeIsMountedHelicopterDamage',
        'ZSF_NativeDamagePopupEvent',
        'zoe-native-dodge.log'
    )
    foreach ($marker in $forbiddenReleaseMarkers) {
        if ($dllText.Contains($marker)) {
            throw "Diagnostic or legacy marker leaked into the release DLL: $marker"
        }
    }
}

$hash = (Get-FileHash -Algorithm SHA256 -LiteralPath $output).Hash
if ($GliderCauseTrace) {
    foreach ($traceInput in $traceInputs) {
        if ((Get-FileHash -LiteralPath $traceInput.Path).Hash -ne $traceInput.Hash) {
            throw 'Native source changed during diagnostic build; do not install this artifact.'
        }
    }
    $traceInputs | Export-Clixml -LiteralPath (Join-Path $outputDirectory 'build-inputs.xml')
}
$file = Get-Item -LiteralPath $output
Write-Output "NATIVE_DODGE_BRIDGE PASS configuration=$Configuration"
Write-Output "DLL $($file.FullName)"
Write-Output "DLL_SIZE $($file.Length)"
Write-Output "DLL_SHA256 $hash"
