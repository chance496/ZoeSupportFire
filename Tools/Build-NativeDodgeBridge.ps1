[CmdletBinding()]
param(
    [string]$Configuration = 'Release',
    [string]$GameExecutable =
        'E:\SteamLibrary\steamapps\common\Palworld\Pal\Binaries\Win64\Palworld-Win64-Shipping.exe'
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$repoRoot = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$source = Join-Path $repoRoot 'NativeBridge\zoe_damage_bridge.cpp'
$outputDirectory = Join-Path $repoRoot 'dlls'
$buildDirectory = Join-Path $repoRoot 'Build\NativeDodgeBridge'
$objectDirectory = Join-Path $buildDirectory 'obj'
$output = Join-Path $outputDirectory 'main.dll'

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
if ($gameTimestamp -ne 0x6A734822 -or $gameImageSize -ne 0x09FAD000) {
    throw ('Unsupported game executable: timestamp=0x{0:X8} image_size=0x{1:X8}' -f
        $gameTimestamp, $gameImageSize)
}
$bridgeSignatures = @(
    @{ Label = 'damage_entry'; Rva = [uint32]0x2C226A0; Bytes = [byte[]]@(
        0x48,0x8B,0xC4,0x48,0x89,0x58,0x18,0x55,0x56,0x57,0x41,0x54) },
    @{ Label = 'damage_popup'; Rva = [uint32]0x2E5D6E0; Bytes = [byte[]]@(
        0x48,0x89,0x5C,0x24,0x08,0x48,0x89,0x74,0x24,0x10,0x57,
        0x48,0x81,0xEC,0x60,0x01,0x00,0x00) },
    @{ Label = 'resolve_owner'; Rva = [uint32]0x32BEC30; Bytes = [byte[]]@(
        0x40,0x53,0x48,0x83,0xEC,0x20,0x48,0x8B,0xD9,0x48,0x85,0xC9) },
    @{ Label = 'play_action'; Rva = [uint32]0x2BCC870; Bytes = [byte[]]@(
        0x40,0x55,0x48,0x8D,0xAC,0x24,0xD0,0xFE,0xFF,0xFF,
        0x48,0x81,0xEC,0x30,0x02,0x00,0x00) },
    @{ Label = 'play_action_by_type'; Rva = [uint32]0x2BCCAC0; Bytes = [byte[]]@(
        0x48,0x89,0x5C,0x24,0x10,0x48,0x89,0x7C,0x24,0x18,0x55,
        0x48,0x8D,0xAC,0x24,0xD0,0xFE,0xFF,0xFF) },
    @{ Label = 'advance_action_queue'; Rva = [uint32]0x2BD60D0; Bytes = [byte[]]@(
        0x40,0x53,0x56,0x57,0x41,0x54,0x48,0x83,0xEC,0x28,0x48,0x8B,0xF1) }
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
    'cl.exe', '/nologo', '/std:c++20', '/EHsc', '/MD', '/LD', '/W4',
    '/DUNICODE', '/D_UNICODE', $diagnostics, $optimization,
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

$dllText = [Text.Encoding]::ASCII.GetString(
    [IO.File]::ReadAllBytes($output)
)
$requiredAbiMarkers = @(
    'ZSF_NativeDamageRouteV2',
    'ZSF_NativeDamageDecisionV2',
    'ZSF_NativeBridgeOnReady'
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
$file = Get-Item -LiteralPath $output
Write-Output "NATIVE_DODGE_BRIDGE PASS configuration=$Configuration"
Write-Output "DLL $($file.FullName)"
Write-Output "DLL_SIZE $($file.Length)"
Write-Output "DLL_SHA256 $hash"
