[CmdletBinding()]
param(
    [string]$BridgeSource,
    [string]$BridgeDll,
    [string]$UE4SSDll,
    [string]$Dumpbin
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$repoRoot = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$modsRoot = Split-Path -Parent (Split-Path -Parent $repoRoot)
if ([string]::IsNullOrWhiteSpace($BridgeSource)) {
    $BridgeSource = Join-Path $repoRoot 'NativeBridge\zoe_damage_bridge.cpp'
}
if ([string]::IsNullOrWhiteSpace($BridgeDll)) {
    $BridgeDll = Join-Path $repoRoot 'dlls\main.dll'
}
if ([string]::IsNullOrWhiteSpace($UE4SSDll)) {
    $UE4SSDll = Join-Path $modsRoot 'NativeMods\UE4SS\UE4SS.dll'
}

$requiredExports = @(
    'get_lua_state_by_mod_name',
    '?is_global_function@Lua@LuaMadeSimple@RC@@QEBA_NV?$basic_string_view@DU?$char_traits@D@std@@@std@@@Z',
    '?prepare_function_call@Lua@LuaMadeSimple@RC@@QEBAXV?$basic_string_view@DU?$char_traits@D@std@@@std@@@Z',
    '?call_function@Lua@LuaMadeSimple@RC@@QEBAXHH@Z',
    '?get_stack_size@Lua@LuaMadeSimple@RC@@QEBAHXZ',
    '?discard_value@Lua@LuaMadeSimple@RC@@QEBAXH@Z',
    '?set_integer@Lua@LuaMadeSimple@RC@@QEBAX_J@Z',
    '?set_bool@Lua@LuaMadeSimple@RC@@QEBAX_N@Z',
    '?is_bool@Lua@LuaMadeSimple@RC@@QEBA_NH@Z',
    '?get_bool@Lua@LuaMadeSimple@RC@@QEBA_NH@Z',
    '?is_integer@Lua@LuaMadeSimple@RC@@QEBA_NH@Z',
    '?get_integer@Lua@LuaMadeSimple@RC@@QEBA_JH@Z',
    '?auto_construct_object@LuaType@RC@@YAXAEBVLua@LuaMadeSimple@2@PEAVUObject@Unreal@2@@Z',
    '?register_function@Lua@LuaMadeSimple@RC@@QEBAXAEBV?$basic_string@DU?$char_traits@D@std@@V?$allocator@D@2@@std@@AEBQ6AHAEBV123@@Z@Z',
    '?get_mod_ref@RC@@YAPEAVLuaMod@1@AEBVLua@LuaMadeSimple@1@@Z',
    '?IsInGameThreadRaw@Unreal@RC@@YA_NXZ'
)

foreach ($path in @($BridgeSource, $BridgeDll, $UE4SSDll)) {
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        throw "Native bridge contract input is missing: $path"
    }
}

$sourceText = Get-Content -LiteralPath $BridgeSource -Raw
if ($sourceText -match '\bexport_by_ordinal\b' -or
    $sourceText -match 'GetProcAddress\s*\([^,]+,\s*reinterpret_cast') {
    throw 'Ordinal-based UE4SS API resolution is forbidden'
}
if ($sourceText -notmatch '\bexport_by_name\b') {
    throw 'Named UE4SS API resolver is missing from the native bridge source'
}

# Join adjacent C++ string literals so the check sees the final symbol even
# when a long decorated name is wrapped across source lines.
$normalizedSource = $sourceText -replace '"\s*"', ''
foreach ($exportName in $requiredExports) {
    if (-not $normalizedSource.Contains($exportName)) {
        throw "Native bridge source is missing named export: $exportName"
    }
}

$bridgeBytes = [System.IO.File]::ReadAllBytes($BridgeDll)
$bridgeAscii = [System.Text.Encoding]::ASCII.GetString($bridgeBytes)
foreach ($marker in @('ZSF_NativeMountedSPGuardV1', 'ZSF_NativeMountedSPAcquireV1',
    'ZSF_NativeMountedSPReleaseV1', 'ZSF_NativeMountedSPValidateV1')) {
    if (-not $bridgeAscii.Contains($marker)) { throw "Native bridge DLL is missing mounted SP prevention: $marker" }
}
if (-not $bridgeAscii.Contains('ZSF_NativeLifecycleV1')) {
    throw 'Native bridge DLL predates the lifecycle safety contract'
}
if (-not $bridgeAscii.Contains('ZSF_NativeHookLifetimeV1')) {
    throw 'Native bridge DLL predates the process-lifetime hook safety contract'
}
$gameProfile = 'Palworld_1.0.4_PE_6A97E443_0A011000'
if (-not $sourceText.Contains($gameProfile) -or
    -not $bridgeAscii.Contains('ZSF_NativeGameProfileV1') -or
    -not $bridgeAscii.Contains($gameProfile)) {
    throw 'Native bridge DLL is stale or targets an unsupported Palworld game profile; rebuild for 1.0.4.'
}
foreach ($exportName in $requiredExports) {
    if (-not $bridgeAscii.Contains($exportName)) {
        throw "Native bridge DLL is stale or missing named export: $exportName"
    }
}

if ([string]::IsNullOrWhiteSpace($Dumpbin)) {
    $command = Get-Command dumpbin.exe -ErrorAction SilentlyContinue
    if ($null -ne $command) {
        $Dumpbin = $command.Source
    }
}
if ([string]::IsNullOrWhiteSpace($Dumpbin)) {
    $vswhere =
        'C:\Program Files (x86)\Microsoft Visual Studio\Installer\vswhere.exe'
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
    $toolsetRoot = Join-Path $visualStudio 'VC\Tools\MSVC'
    $toolset = Get-ChildItem -LiteralPath $toolsetRoot -Directory |
        Sort-Object { [version]$_.Name } -Descending |
        Where-Object {
            Test-Path -LiteralPath (
                Join-Path $_.FullName 'bin\Hostx64\x64\dumpbin.exe'
            )
        } |
        Select-Object -First 1
    if ($null -eq $toolset) {
        throw 'An x64 dumpbin.exe was not found'
    }
    $Dumpbin = Join-Path $toolset.FullName 'bin\Hostx64\x64\dumpbin.exe'
}
if (-not (Test-Path -LiteralPath $Dumpbin -PathType Leaf)) {
    throw "dumpbin.exe is missing: $Dumpbin"
}

$dumpOutput = @(& $Dumpbin /nologo /exports $UE4SSDll 2>&1)
if ($LASTEXITCODE -ne 0) {
    throw "dumpbin failed for UE4SS.dll with exit code $LASTEXITCODE"
}
# dumpbin wraps long decorated names. Whitespace is not legal inside these
# export names, so flattening it is lossless for exact membership checks.
$flatExports = (($dumpOutput -join '') -replace '\s', '')
foreach ($exportName in $requiredExports) {
    if (-not $flatExports.Contains($exportName)) {
        throw "Installed UE4SS is ABI-incompatible; export is missing: $exportName"
    }
}

$bridgeHash = (Get-FileHash -LiteralPath $BridgeDll -Algorithm SHA256).Hash
& (Join-Path $PSScriptRoot 'Test-NativeBridgeLifecycle.ps1')
$ue4ssHash = (Get-FileHash -LiteralPath $UE4SSDll -Algorithm SHA256).Hash
Write-Output (
    'NATIVE_UE4SS_CONTRACT PASS exports={0} bridge_sha256={1} ue4ss_sha256={2}' -f
        $requiredExports.Count,
        $bridgeHash,
        $ue4ssHash
)
