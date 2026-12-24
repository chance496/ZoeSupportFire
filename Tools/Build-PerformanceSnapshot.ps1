[CmdletBinding()]
param(
    [string]$OutputRoot,
    [string]$LuaCompiler,
    [string]$LuaInterpreter,
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$repoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$productionInfo = Get-Content -LiteralPath (Join-Path $repoRoot 'Info.json') `
    -Raw -Encoding UTF8 | ConvertFrom-Json
$productionReleaseName =
    "ZoeSupportFire-$([string]$productionInfo.Version)-Workshop"
$protectedReleaseNames = @(
    'ZoeSupportFire-0.5.2-Workshop',
    $productionReleaseName
) | Sort-Object -Unique
$buildRoot = [IO.Path]::GetFullPath((Join-Path $repoRoot 'Build')).TrimEnd('\') + '\'
if ([string]::IsNullOrWhiteSpace($OutputRoot)) {
    $OutputRoot = Join-Path $repoRoot 'Build\PerformanceSnapshot-01a00966'
}
$outputFull = [IO.Path]::GetFullPath($OutputRoot)
if (-not $outputFull.StartsWith($buildRoot, [StringComparison]::OrdinalIgnoreCase)) {
    throw "Performance snapshot output must stay under Build: $outputFull"
}

if ([string]::IsNullOrWhiteSpace($LuaCompiler)) {
    $command = Get-Command luac -ErrorAction SilentlyContinue
    if ($null -eq $command) { throw 'luac is required' }
    $LuaCompiler = $command.Source
}
if ([string]::IsNullOrWhiteSpace($LuaInterpreter)) {
    $command = Get-Command lua -ErrorAction SilentlyContinue
    if ($null -eq $command) { throw 'lua is required' }
    $LuaInterpreter = $command.Source
}
foreach ($path in @($LuaCompiler, $LuaInterpreter)) {
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        throw "Required Lua executable is missing: $path"
    }
}

function Get-FileState {
    param([string[]]$Roots)
    $state = @{}
    foreach ($root in $Roots) {
        $full = [IO.Path]::GetFullPath($root)
        if (Test-Path -LiteralPath $full -PathType Leaf) {
            $relative = $full.Substring($repoRoot.Length + 1).Replace('\', '/')
            $state[$relative] = (Get-FileHash -LiteralPath $full -Algorithm SHA256).Hash
        }
        elseif (Test-Path -LiteralPath $full -PathType Container) {
            Get-ChildItem -LiteralPath $full -Recurse -File | ForEach-Object {
                $relative = $_.FullName.Substring($repoRoot.Length + 1).Replace('\', '/')
                $state[$relative] = (Get-FileHash -LiteralPath $_.FullName `
                    -Algorithm SHA256).Hash
            }
        }
        else {
            $relative = $full.Substring($repoRoot.Length + 1).Replace('\', '/')
            $state[$relative] = '<MISSING>'
        }
    }
    return $state
}

function Assert-StateEqual {
    param([hashtable]$Before, [hashtable]$After, [string]$Label)
    $differences = [Collections.Generic.List[string]]::new()
    foreach ($key in @($Before.Keys + $After.Keys | Sort-Object -Unique)) {
        if (-not $Before.ContainsKey($key) -or -not $After.ContainsKey($key) -or
            $Before[$key] -ne $After[$key]) {
            $differences.Add([string]$key)
        }
    }
    if ($differences.Count -ne 0) {
        throw "$Label changed protected files: $($differences -join ', ')"
    }
}

function Get-TreeHashes {
    param([string]$Root)
    $rootFull = [IO.Path]::GetFullPath($Root)
    $hashes = @{}
    Get-ChildItem -LiteralPath $rootFull -Recurse -File | ForEach-Object {
        $relative = $_.FullName.Substring($rootFull.Length + 1).Replace('\', '/')
        $hashes[$relative] = (Get-FileHash -LiteralPath $_.FullName `
            -Algorithm SHA256).Hash
    }
    return $hashes
}

function Compare-Trees {
    param([hashtable]$Reference, [hashtable]$Candidate)
    $different = [Collections.Generic.List[string]]::new()
    foreach ($key in @($Reference.Keys + $Candidate.Keys | Sort-Object -Unique)) {
        if (-not $Reference.ContainsKey($key) -or
            -not $Candidate.ContainsKey($key) -or
            $Reference[$key] -ne $Candidate[$key]) {
            $different.Add([string]$key)
        }
    }
    return @($different | Sort-Object -Unique)
}

function Get-MainOptions {
    param([string]$Path)
    $options = @{}
    $insideOptions = $false
    $finishedOptions = $false
    foreach ($line in Get-Content -LiteralPath $Path -Encoding UTF8) {
        if (-not $insideOptions) {
            if ($line -match '^\s*DeferredBootstrap\.start\s*\(\s*\{\s*$') {
                $insideOptions = $true
            }
            continue
        }
        if ($line -match '^\s*}\s*(?:,\s*\{|\))') {
            $finishedOptions = $true
            break
        }
        $match = [regex]::Match(
            $line,
            '^\s*([a-z][a-z0-9_]*)\s*=\s*([^,\r\n]+),\s*$'
        )
        if ($match.Success) {
            $key = $match.Groups[1].Value
            if ($options.ContainsKey($key)) {
                throw "Duplicate DeferredBootstrap option '$key' in $Path"
            }
            $options[$key] = $match.Groups[2].Value.Trim()
        }
    }
    if (-not $insideOptions -or -not $finishedOptions -or $options.Count -eq 0) {
        throw "DeferredBootstrap.start option table was not found in $Path"
    }
    return $options
}

function Replace-ExactlyOnce {
    param([string]$Text, [string]$Old, [string]$New, [string]$Label)
    $count = [regex]::Matches($Text, [regex]::Escape($Old)).Count
    if ($count -ne 1) {
        throw "Native snapshot patch anchor '$Label' matched $count times"
    }
    return $Text.Replace($Old, $New)
}

function New-PerformanceNativeSource {
    param([string]$SourcePath, [string]$DestinationPath)
    $text = (Get-Content -LiteralPath $SourcePath -Raw -Encoding UTF8).Replace(
        "`r`n",
        "`n"
    )
    $text = Replace-ExactlyOnce $text @'
#ifndef ZSF_NATIVE_DIAGNOSTICS
#define ZSF_NATIVE_DIAGNOSTICS 0
#endif
'@ @'
#ifndef ZSF_NATIVE_DIAGNOSTICS
#define ZSF_NATIVE_DIAGNOSTICS 0
#endif
#ifndef ZSF_PERF_SNAPSHOT_PROFILE
#define ZSF_PERF_SNAPSHOT_PROFILE 0
#endif
'@ 'profile_macro'
    $text = Replace-ExactlyOnce $text @'
#if ZSF_NATIVE_DIAGNOSTICS
    constexpr char kLuaPopupEventCallback[] = "ZSF_NativeDamagePopupEvent";
#endif
'@ @'
#if ZSF_NATIVE_DIAGNOSTICS || ZSF_PERF_SNAPSHOT_PROFILE
    constexpr char kLuaPopupEventCallback[] = "ZSF_NativeDamagePopupEvent";
#endif
#if ZSF_PERF_SNAPSHOT_PROFILE
    constexpr char kLuaPerformanceOnUpdateCallback[] =
        "ZSF_NativePerformanceOnUpdateWorkV1";
#endif
'@ 'callback_names'
    $text = Replace-ExactlyOnce $text @'
    std::atomic<std::uint64_t> g_lua_failures{};
'@ @'
    std::atomic<std::uint64_t> g_lua_failures{};
#if ZSF_PERF_SNAPSHOT_PROFILE
    std::atomic<std::uint64_t> g_on_update_work{};
    std::atomic<bool> g_performance_publish_requested{};
#endif
'@ 'on_update_counter'
    $text = Replace-ExactlyOnce $text @'
    void notify_popup_event(PopupEvent event, std::uint64_t count = 1)
    {
#if ZSF_NATIVE_DIAGNOSTICS
'@ @'
    void notify_popup_event(PopupEvent event, std::uint64_t count = 1)
    {
#if ZSF_NATIVE_DIAGNOSTICS || ZSF_PERF_SNAPSHOT_PROFILE
'@ 'popup_counter_bridge'
    $text = Replace-ExactlyOnce $text @'
    void service_lua_requests_on_game_thread()
'@ @'
#if ZSF_PERF_SNAPSHOT_PROFILE
    void notify_performance_on_update_work()
    {
        std::unique_lock lua_guard(g_lua_lifetime_mutex, std::try_to_lock);
        if (!lua_guard.owns_lock()) { return; }
        if (!g_bridge_operational.load(std::memory_order_acquire)
            || g_inside_lua_callback)
        {
            return;
        }
        const void* lua = g_lua_instance.load(std::memory_order_acquire);
        if (lua == nullptr
            || !g_lua.is_global_function(lua, kLuaPerformanceOnUpdateCallback))
        {
            return;
        }
        const std::int32_t baseline = g_lua.get_stack_size(lua);
        g_inside_lua_callback = true;
        try
        {
            g_lua.prepare_function_call(lua, kLuaPerformanceOnUpdateCallback);
            g_lua.set_integer(
                lua,
                static_cast<std::int64_t>(
                    g_on_update_work.load(std::memory_order_relaxed)));
            g_lua.call_function(lua, 1, 0);
            restore_lua_stack(lua, baseline);
            g_inside_lua_callback = false;
        }
        catch (...)
        {
            restore_lua_stack(lua, baseline);
            g_inside_lua_callback = false;
        }
    }
#endif

    void service_lua_requests_on_game_thread()
'@ 'on_update_publisher'
    $text = Replace-ExactlyOnce $text @'
            if (!g_bridge_operational.load(std::memory_order_acquire))
            {
                return;
            }
'@ @'
            if (!g_bridge_operational.load(std::memory_order_acquire))
            {
                return;
            }
#if ZSF_PERF_SNAPSHOT_PROFILE
            g_on_update_work.fetch_add(1, std::memory_order_relaxed);
            g_performance_publish_requested.store(
                true, std::memory_order_release);
#endif
'@ 'on_update_work_increment'
    $text = Replace-ExactlyOnce $text @'
        if (g_ready_notify_requested.load(std::memory_order_acquire)
            && g_ready_notify_requested.exchange(
                false, std::memory_order_acq_rel))
'@ @'
#if ZSF_PERF_SNAPSHOT_PROFILE
        if (g_performance_publish_requested.load(std::memory_order_acquire)
            && g_performance_publish_requested.exchange(
                false, std::memory_order_acq_rel))
        {
            notify_performance_on_update_work();
        }
#endif
        if (g_ready_notify_requested.load(std::memory_order_acquire)
            && g_ready_notify_requested.exchange(
                false, std::memory_order_acq_rel))
'@ 'game_thread_on_update_publish_call'
    $directory = Split-Path -Parent $DestinationPath
    New-Item -ItemType Directory -Path $directory -Force | Out-Null
    [IO.File]::WriteAllText(
        $DestinationPath,
        $text,
        [Text.UTF8Encoding]::new($false)
    )
}

function Build-PerformanceNativeDll {
    param([string]$SourcePath, [string]$OutputPath, [string]$BuildDirectory)
    $vswhere = 'C:\Program Files (x86)\Microsoft Visual Studio\Installer\vswhere.exe'
    if (-not (Test-Path -LiteralPath $vswhere -PathType Leaf)) {
        throw 'Visual Studio discovery tool is missing'
    }
    $visualStudio = & $vswhere -latest -products '*' `
        -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 `
        -property installationPath
    if ([string]::IsNullOrWhiteSpace($visualStudio)) {
        throw 'Visual Studio C++ toolchain was not found'
    }
    $developerShell = Join-Path $visualStudio 'VC\Auxiliary\Build\vcvars64.bat'
    $toolsetRoot = Join-Path $visualStudio 'VC\Tools\MSVC'
    $toolset = Get-ChildItem -LiteralPath $toolsetRoot -Directory |
        Where-Object {
            Test-Path -LiteralPath (Join-Path $_.FullName 'lib\x64\msvcprt.lib')
        } |
        Sort-Object { [version]$_.Name } -Descending |
        Select-Object -First 1
    if ($null -eq $toolset) { throw 'Complete x64 MSVC toolset was not found' }
    $toolsetVersion = ([version]$toolset.Name).ToString(2)
    New-Item -ItemType Directory -Path @(
        (Split-Path -Parent $OutputPath),
        $BuildDirectory
    ) -Force | Out-Null
    $object = Join-Path $BuildDirectory 'zoe_damage_bridge_snapshot.obj'
    $pdb = Join-Path $BuildDirectory 'zoe_damage_bridge_snapshot.pdb'
    $library = Join-Path $BuildDirectory 'zoe_damage_bridge_snapshot.lib'
    $command = @(
        'set', '"PATH=C:\Windows\System32;C:\Windows;C:\Windows\System32\Wbem"', '&&',
        'set', '"INCLUDE="', '&&',
        'set', '"LIB="', '&&',
        'set', '"VSCMD_VER="', '&&',
        'set', '"VCToolsInstallDir="', '&&',
        'call', ('"{0}"' -f $developerShell),
        ('-vcvars_ver={0}' -f $toolsetVersion), '&&',
        'cl.exe', '/nologo', '/std:c++20', '/EHsc', '/MD', '/LD', '/W4', '/utf-8',
        '/DUNICODE', '/D_UNICODE',
        '/DZSF_NATIVE_DIAGNOSTICS=0',
        '/DZSF_PERF_SNAPSHOT_PROFILE=1',
        '/O2', '/GL',
        ('/I"{0}"' -f (Join-Path $repoRoot 'NativeBridge')),
        ('/Fo"{0}"' -f $object),
        ('"{0}"' -f $SourcePath),
        '/link', '/LTCG', '/OPT:REF', '/OPT:ICF',
        ('/OUT:"{0}"' -f $OutputPath),
        ('/PDB:"{0}"' -f $pdb),
        ('/IMPLIB:"{0}"' -f $library)
    ) -join ' '
    & $env:ComSpec /d /s /c $command
    if ($LASTEXITCODE -ne 0) {
        throw "Performance native DLL compilation failed: $LASTEXITCODE"
    }
    if (-not (Test-Path -LiteralPath $OutputPath -PathType Leaf)) {
        throw "Performance native DLL was not created: $OutputPath"
    }
    $bytes = [IO.File]::ReadAllBytes($OutputPath)
    if ($bytes.Length -lt 256 -or $bytes[0] -ne 0x4D -or $bytes[1] -ne 0x5A) {
        throw 'Performance native DLL is not a valid PE image'
    }
    $ascii = [Text.Encoding]::ASCII.GetString($bytes)
    $unicode = [Text.Encoding]::Unicode.GetString($bytes)
    foreach ($required in @('start_mod', 'uninstall_mod',
        'ZSF_NativePerformanceOnUpdateWorkV1')) {
        if ($ascii.IndexOf($required, [StringComparison]::Ordinal) -lt 0) {
            throw "Performance native DLL marker is missing: $required"
        }
    }
    foreach ($forbidden in @('zoe-native-dodge.log', 'LUA_CALL_BEGIN',
        'DAMAGE_ENTRY_OBSERVED')) {
        if ($ascii.IndexOf($forbidden, [StringComparison]::Ordinal) -ge 0 -or
            $unicode.IndexOf($forbidden, [StringComparison]::Ordinal) -ge 0) {
            throw "Performance native DLL contains forbidden file-log marker: $forbidden"
        }
    }
}

$protectedRoots = @(
    (Join-Path $repoRoot 'Scripts\main.lua'),
    (Join-Path $repoRoot 'Scripts\zsf\deferred_bootstrap.lua'),
    (Join-Path $repoRoot 'dlls\main.dll'),
    (Join-Path $repoRoot 'NativeBridge\zoe_damage_bridge.cpp'),
    (Join-Path $repoRoot 'Workshop\.workshop.json')
)
foreach ($releaseName in $protectedReleaseNames) {
    $protectedRoots += Join-Path $repoRoot "Release\$releaseName"
    $protectedRoots += Join-Path $repoRoot "Release\$releaseName.zip"
    $protectedRoots += Join-Path $repoRoot "Release\$releaseName.zip.sha256"
    $protectedRoots += Join-Path $repoRoot "Release\$releaseName-files.sha256"
}
$protectedBefore = Get-FileState $protectedRoots

$productionOptions = Get-MainOptions (Join-Path $repoRoot 'Scripts\main.lua')
$profileMain = Join-Path $repoRoot 'TestModes\PerformanceSnapshot\Scripts\main.lua'
$profileOptions = Get-MainOptions $profileMain
$profileMainText = Get-Content -LiteralPath $profileMain -Raw -Encoding UTF8
if ($profileMainText -notmatch 'require\s*\(\s*["'']zsf\.deferred_bootstrap["'']\s*\)' -or
    $profileMainText -notmatch 'DeferredBootstrap\.start\s*\(' -or
    $profileMainText -match 'require\s*\(\s*["'']zsf\.bootstrap["'']\s*\)' -or
    $profileMainText -match '(?<!Deferred)Bootstrap\.start\s*\(') {
    throw 'Performance profile must use only the production DeferredBootstrap.start path'
}
foreach ($key in $productionOptions.Keys) {
    if (-not $profileOptions.ContainsKey($key) -or
        $profileOptions[$key] -ne $productionOptions[$key]) {
        throw "Performance profile changed production option '$key'"
    }
}
$extraOptions = @($profileOptions.Keys | Where-Object {
    -not $productionOptions.ContainsKey($_)
})
if ($extraOptions.Count -ne 1 -or
    $extraOptions[0] -ne 'performance_metrics_enabled' -or
    $profileOptions['performance_metrics_enabled'] -ne 'true') {
    throw "Only performance_metrics_enabled=true may differ in the profile main"
}

if (Test-Path -LiteralPath $outputFull) {
    if (-not $Force) {
        throw "Output already exists; pass -Force: $outputFull"
    }
    $item = Get-Item -LiteralPath $outputFull -Force
    if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw "Refusing to replace a reparse-point output: $outputFull"
    }
    Remove-Item -LiteralPath $outputFull -Recurse -Force
}

$scratchParent = [IO.Path]::GetFullPath((Join-Path $repoRoot '.zsf-test'))
New-Item -ItemType Directory -Path $scratchParent -Force | Out-Null
$scratch = Join-Path $scratchParent (
    'performance-snapshot-' + [Guid]::NewGuid().ToString('N')
)
$scratchFull = [IO.Path]::GetFullPath($scratch)
$scratchPrefix = $scratchParent.TrimEnd('\') + '\'
if (-not $scratchFull.StartsWith($scratchPrefix,
    [StringComparison]::OrdinalIgnoreCase)) {
    throw "Unsafe scratch path: $scratchFull"
}

try {
    $releaseBuilder = Join-Path $PSScriptRoot 'Build-P2WorkshopRelease.ps1'
    & $releaseBuilder -OutputRoot (Join-Path $scratchFull 'base') `
        -LuaCompiler $LuaCompiler -LuaInterpreter $LuaInterpreter
    $baseStage = Join-Path $scratchFull "base\$productionReleaseName"
    if (-not (Test-Path -LiteralPath $baseStage -PathType Container)) {
        throw "Validated base stage is missing: $baseStage"
    }
    $baseWorkshopMetadata = Join-Path $baseStage '.workshop.json'
    if (Test-Path -LiteralPath $baseWorkshopMetadata -PathType Leaf) {
        Remove-Item -LiteralPath $baseWorkshopMetadata -Force
    }
    $baseHashes = Get-TreeHashes $baseStage

    New-Item -ItemType Directory -Path $outputFull | Out-Null
    $stage = Join-Path $outputFull 'local-readonly-snapshot'
    Copy-Item -LiteralPath $baseStage -Destination $stage -Recurse
    Copy-Item -LiteralPath $profileMain `
        -Destination (Join-Path $stage 'Scripts\main.lua') -Force
    $profileModuleDirectory = Join-Path $stage 'Scripts\zsf_test'
    New-Item -ItemType Directory -Path $profileModuleDirectory -Force | Out-Null
    Copy-Item -LiteralPath (Join-Path $repoRoot `
        'TestModes\PerformanceSnapshot\Scripts\zsf_test\performance_snapshot.lua') `
        -Destination (Join-Path $profileModuleDirectory 'performance_snapshot.lua')

    $infoPath = Join-Path $stage 'Info.json'
    $info = Get-Content -LiteralPath $infoPath -Raw -Encoding UTF8 |
        ConvertFrom-Json
    $info.ModName = '조이 강화 모드 [로컬 성능 Snapshot]'
    $info | ConvertTo-Json -Depth 20 |
        Set-Content -LiteralPath $infoPath -Encoding UTF8
    [ordered]@{
        thread_id = '01a00966-37eb-74b3-9fc0-a3e3c4a29bda'
        profile_id = 'local-readonly-snapshot'
        local_only = $true
        command = 'zsf_perf_snapshot'
        automatic_snapshot_seconds = 60
        output_lines_per_command = 1
        periodic_logging = $true
        production_install_mutated = $false
        save_mutated = $false
    } | ConvertTo-Json -Depth 10 |
        Set-Content -LiteralPath (Join-Path $stage 'TEST_PROFILE.json') `
            -Encoding UTF8

    $evidenceDirectory = Join-Path $outputFull 'evidence'
    New-Item -ItemType Directory -Path $evidenceDirectory | Out-Null
    $generatedNative = Join-Path $evidenceDirectory `
        'zoe_damage_bridge.performance_snapshot.cpp'
    New-PerformanceNativeSource `
        -SourcePath (Join-Path $repoRoot 'NativeBridge\zoe_damage_bridge.cpp') `
        -DestinationPath $generatedNative
    $testDll = Join-Path $stage 'dlls\main.dll'
    Build-PerformanceNativeDll -SourcePath $generatedNative `
        -OutputPath $testDll `
        -BuildDirectory (Join-Path $scratchFull 'native-build')

    foreach ($luaFile in Get-ChildItem -LiteralPath (Join-Path $stage 'Scripts') `
        -Recurse -File -Filter '*.lua') {
        & $LuaCompiler -p $luaFile.FullName
        if ($LASTEXITCODE -ne 0) {
            throw "Lua syntax validation failed: $($luaFile.FullName)"
        }
    }
    foreach ($testScript in @(
        'performance_snapshot_test.lua',
        'deferred_profile_main_test.lua'
    )) {
        & $LuaInterpreter (Join-Path $repoRoot `
            "TestModes\PerformanceSnapshot\tests\$testScript") $repoRoot
        if ($LASTEXITCODE -ne 0) {
            throw "Performance snapshot Lua test failed: $testScript"
        }
    }

    $candidateHashes = Get-TreeHashes $stage
    $actualDifferences = @(Compare-Trees $baseHashes $candidateHashes)
    $expectedDifferences = @(
        'Info.json',
        'Scripts/main.lua',
        'Scripts/zsf_test/performance_snapshot.lua',
        'TEST_PROFILE.json',
        'dlls/main.dll'
    )
    $allowlistDifference = @(Compare-Object `
        -ReferenceObject @($expectedDifferences | Sort-Object) `
        -DifferenceObject @($actualDifferences | Sort-Object))
    if ($allowlistDifference.Count -ne 0) {
        throw "Unexpected profile differences: $($actualDifferences -join ', ')"
    }

    $hashLines = Get-ChildItem -LiteralPath $stage -Recurse -File |
        Sort-Object FullName | ForEach-Object {
            $relative = $_.FullName.Substring($stage.Length + 1).Replace('\', '/')
            '{0}  {1}' -f (Get-FileHash -LiteralPath $_.FullName `
                -Algorithm SHA256).Hash, $relative
        }
    $hashLines | Set-Content -LiteralPath (Join-Path $outputFull 'FILES.sha256') `
        -Encoding ASCII

    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zipPath = Join-Path $outputFull `
        'ZoeSupportFire-PerformanceSnapshot-local.zip'
    [IO.Compression.ZipFile]::CreateFromDirectory(
        $stage,
        $zipPath,
        [IO.Compression.CompressionLevel]::Optimal,
        $false
    )
    $zipHash = (Get-FileHash -LiteralPath $zipPath -Algorithm SHA256).Hash
    $zipHash | Set-Content -LiteralPath ($zipPath + '.sha256') -Encoding ASCII

    Copy-Item -LiteralPath (Join-Path $repoRoot `
        'TestModes\PerformanceSnapshot\README_KO.md') `
        -Destination (Join-Path $outputFull 'README_KO.md')
    $protectedAfter = Get-FileState $protectedRoots
    Assert-StateEqual $protectedBefore $protectedAfter 'Performance snapshot build'

    [ordered]@{
        thread_id = '01a00966-37eb-74b3-9fc0-a3e3c4a29bda'
        profile = 'local-readonly-snapshot'
        local_only = $true
        command = 'zsf_perf_snapshot'
        line_prefix = 'ZSF_PERF_SNAPSHOT_V1 '
        expected_different_files = $expectedDifferences
        actual_different_files = $actualDifferences
        production_main_sha256 = $protectedAfter['Scripts/main.lua']
        production_deferred_bootstrap_sha256 =
            $protectedAfter['Scripts/zsf/deferred_bootstrap.lua']
        production_native_source_sha256 =
            $protectedAfter['NativeBridge/zoe_damage_bridge.cpp']
        production_native_dll_sha256 = $protectedAfter['dlls/main.dll']
        test_main_sha256 = $candidateHashes['Scripts/main.lua']
        test_module_sha256 =
            $candidateHashes['Scripts/zsf_test/performance_snapshot.lua']
        test_native_dll_sha256 = $candidateHashes['dlls/main.dll']
        generated_native_source_sha256 = (Get-FileHash `
            -LiteralPath $generatedNative -Algorithm SHA256).Hash
        zip_sha256 = $zipHash
        automatic_snapshot_seconds = 60
        periodic_logging = $true
        workshop_mutated = $false
        active_install_mutated = $false
        save_mutated = $false
    } | ConvertTo-Json -Depth 20 |
        Set-Content -LiteralPath (Join-Path $outputFull `
            'PROFILE_MANIFEST.json') -Encoding UTF8

    Write-Output "PERFORMANCE_SNAPSHOT_BUILD PASS output=$outputFull"
    Write-Output "PERFORMANCE_SNAPSHOT_BUILD stage=$stage"
    Write-Output "PERFORMANCE_SNAPSHOT_BUILD zip=$zipPath sha256=$zipHash"
    Write-Output "PERFORMANCE_SNAPSHOT_BUILD differences=$($actualDifferences -join ',')"
}
finally {
    if (Test-Path -LiteralPath $scratchFull) {
        $resolved = [IO.Path]::GetFullPath($scratchFull)
        if (-not $resolved.StartsWith($scratchPrefix,
            [StringComparison]::OrdinalIgnoreCase)) {
            throw "Refusing unsafe scratch cleanup: $resolved"
        }
        Remove-Item -LiteralPath $resolved -Recurse -Force
    }
}
