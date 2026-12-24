[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$standaloneRepo = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$standaloneBuild = Join-Path $standaloneRepo 'Build/GliderStandaloneTrace'
$standaloneSource = Join-Path $standaloneRepo 'TestModes/GliderStandaloneTrace/main.cpp'
$standaloneNative = Join-Path $standaloneRepo 'NativeBridge'
$standaloneGame = 'E:/SteamLibrary/steamapps/common/Palworld/Pal/Binaries/Win64/Palworld-Win64-Shipping.exe'
New-Item -ItemType Directory -Force -Path $standaloneBuild,(Join-Path $standaloneBuild 'dlls'),(Join-Path $standaloneBuild 'tests') | Out-Null
$standaloneHostContract = Join-Path $standaloneRepo 'TestModes/GliderStandaloneTrace/host_contract.cpp'
$standaloneInputs = @(foreach ($path in @($standaloneSource, $standaloneHostContract, $PSCommandPath) + @(
    'zoe_damage_bridge.cpp','ue4ss_lifecycle.hpp','glider_load_guard.hpp','glider_load_signatures.hpp',
    'glider_guard_runtime.inl','glider_cause_trace.hpp','glider_cause_runtime.inl',
    'tests/glider_contract.cpp','tests/glider_trace_contract.cpp') | ForEach-Object {
        if ([IO.Path]::IsPathRooted($_)) { $_ } else { Join-Path $standaloneNative $_ }
    }) { [pscustomobject]@{Path=$path;Hash=(Get-FileHash -LiteralPath $path).Hash} })

# Copy only these three exact, bounded utility sections. No production init,
# combat callbacks, Lua APIs or metadata enter this translation unit.
$standaloneBridge = [IO.File]::ReadAllText((Join-Path $standaloneNative 'zoe_damage_bridge.cpp'))
$standaloneFragments = @(
    @('    struct InlineHook', '    struct LuaApi'),
    @('    bool is_readable_region(', '    bool is_valid_game_object('),
    @('    bool write_absolute_jump(', '    // Kept separate from combat routing:')
)
$standaloneParts = @(); $standaloneProvenance = @()
foreach ($bounds in $standaloneFragments) {
    if ([regex]::Matches($standaloneBridge,[regex]::Escape($bounds[0])).Count -ne 1 -or
        [regex]::Matches($standaloneBridge,[regex]::Escape($bounds[1])).Count -ne 1) { throw 'Utility boundaries changed; review before extracting.' }
    $begin = $standaloneBridge.IndexOf($bounds[0]); $end = $standaloneBridge.IndexOf($bounds[1], $begin)
    if ($end -le $begin) { throw 'Invalid utility boundaries' }
    $part = $standaloneBridge.Substring($begin, $end-$begin)
    $standaloneParts += $part
    $digest = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($part)))
    $standaloneProvenance += [pscustomobject]@{Start=$bounds[0];EndExclusive=$bounds[1];Hash=$digest}
}
$standaloneUtilities = Join-Path $standaloneBuild 'standalone_hook_utilities.inl'
[IO.File]::WriteAllText($standaloneUtilities,($standaloneParts -join "`n"),[Text.UTF8Encoding]::new($false))
$standaloneProvenance | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $standaloneBuild 'utility-provenance.json') -Encoding utf8

# Run the existing behavioral guard and trace contracts against this actual
# standalone translation unit; alter only their one include target.
$standaloneContract = [IO.File]::ReadAllText((Join-Path $standaloneNative 'tests/glider_contract.cpp'))
$standaloneInclude = '#include "../zoe_damage_bridge.cpp"'
if ([regex]::Matches($standaloneContract,[regex]::Escape($standaloneInclude)).Count -ne 1) { throw 'Guard test include changed' }
$standaloneContract = $standaloneContract.Replace($standaloneInclude,('#include "' + $standaloneSource.Replace('\','/') + '"'))
[IO.File]::WriteAllText((Join-Path $standaloneBuild 'tests/glider_contract.cpp'),$standaloneContract,[Text.UTF8Encoding]::new($false))
Copy-Item -LiteralPath (Join-Path $standaloneNative 'tests/glider_trace_contract.cpp') -Destination (Join-Path $standaloneBuild 'tests/glider_trace_contract.cpp') -Force

$standaloneVswhere = 'C:/Program Files (x86)/Microsoft Visual Studio/Installer/vswhere.exe'
$standaloneVs = & $standaloneVswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
$standaloneToolset = Get-ChildItem -LiteralPath (Join-Path $standaloneVs 'VC/Tools/MSVC') -Directory |
    Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'lib/x64/msvcprt.lib') } |
    Sort-Object { [version]$_.Name } -Descending | Select-Object -First 1
if ($null -eq $standaloneToolset) { throw 'Complete MSVC toolset is missing' }
$standaloneShell = Join-Path $standaloneVs 'VC/Auxiliary/Build/vcvars64.bat'
$standaloneCommon = @('/nologo','/std:c++20','/EHsc','/MD','/O2','/W4','/utf-8','/DUNICODE','/D_UNICODE',
    ('/I"{0}"' -f $standaloneNative),('/I"{0}"' -f $standaloneBuild))
$standaloneDll = Join-Path $standaloneBuild 'dlls/main.dll'
$standaloneCommands = @(
    '@set "PATH=C:\Windows\System32;C:\Windows;C:\Windows\System32\Wbem"',
    '@set "INCLUDE="','@set "LIB="','@set "VSCMD_VER="','@set "VCToolsInstallDir="',
    ('@call "{0}" -vcvars_ver={1} >nul' -f $standaloneShell,([version]$standaloneToolset.Name).ToString(2)),
    '@if errorlevel 1 exit /b %errorlevel%',
    ('@cl.exe {0} /LD /Fo"{1}" "{2}" /link /OUT:"{3}" /IMPLIB:"{4}"' -f ($standaloneCommon -join ' '),(Join-Path $standaloneBuild 'main.obj'),$standaloneSource,$standaloneDll,(Join-Path $standaloneBuild 'main.lib')),
    '@if errorlevel 1 exit /b %errorlevel%'
)
foreach ($case in @('glider_contract','glider_trace_contract')) {
    $standaloneCommands += ('@cl.exe {0} /Fo"{1}" "{2}" /link /OUT:"{3}" /IMPLIB:"{4}"' -f ($standaloneCommon -join ' '),(Join-Path $standaloneBuild "$case.obj"),(Join-Path $standaloneBuild "tests/$case.cpp"),(Join-Path $standaloneBuild "$case.exe"),(Join-Path $standaloneBuild "$case.lib"))
    $standaloneCommands += '@if errorlevel 1 exit /b %errorlevel%'
    $standaloneCommands += ('@"{0}" "{1}"' -f (Join-Path $standaloneBuild "$case.exe"),$standaloneGame)
    $standaloneCommands += '@if errorlevel 1 exit /b %errorlevel%'
}
$standaloneCommands += ('@cl.exe {0} /Fo"{1}" "{2}" /link /OUT:"{3}"' -f ($standaloneCommon -join ' '),(Join-Path $standaloneBuild 'host_contract.obj'),$standaloneHostContract,(Join-Path $standaloneBuild 'host_contract.exe'))
$standaloneCommands += '@if errorlevel 1 exit /b %errorlevel%'
$standaloneCommands += ('@"{0}" "{1}"' -f (Join-Path $standaloneBuild 'host_contract.exe'),$standaloneDll)
$standaloneCommands += '@if errorlevel 1 exit /b %errorlevel%'
$standaloneCommands += '@exit /b 0'
$standaloneCmd = Join-Path $standaloneBuild 'build.cmd'
[IO.File]::WriteAllLines($standaloneCmd,$standaloneCommands,[Text.Encoding]::ASCII)
& $env:ComSpec /d /c $standaloneCmd 2>&1 | Tee-Object -FilePath (Join-Path $standaloneBuild 'build-test.log')
if ($LASTEXITCODE -ne 0) { throw 'Standalone build or behavior contract failed' }
$standaloneBytes = [IO.File]::ReadAllBytes($standaloneDll)
$standaloneText = [Text.Encoding]::ASCII.GetString($standaloneBytes)
foreach ($required in @('ZSF_GliderStandaloneV1','STANDALONE_ONLY','REQUEST_BEGIN','CAPTURE_COPY','COMPLETE','blocked_stale')) {
    if (-not $standaloneText.Contains($required)) { throw "Missing standalone marker: $required" }
}
foreach ($forbidden in @('ZSF_NativeDamageRouteV2','ZSF_NativeDamageDecisionV2','ZSF_NativeBridgeOnReady','ZoeSupportFire','get_lua_state_by_mod_name','BRIDGE_START')) {
    if ($standaloneText.Contains($forbidden)) { throw "Production feature leaked into standalone DLL: $forbidden" }
}
foreach ($input in $standaloneInputs) {
    if ((Get-FileHash -LiteralPath $input.Path).Hash -ne $input.Hash) { throw 'Standalone input changed during build' }
}
$standaloneInputs += [pscustomobject]@{Path=$standaloneUtilities;Hash=(Get-FileHash -LiteralPath $standaloneUtilities).Hash}
$standaloneInputs | Export-Clixml -LiteralPath (Join-Path $standaloneBuild 'build-inputs.xml')
[IO.File]::WriteAllText((Join-Path $standaloneBuild 'enabled.txt'),'',[Text.UTF8Encoding]::new($false))
[pscustomobject]@{BuiltAt=(Get-Date -Format o);DllHash=(Get-FileHash -LiteralPath $standaloneDll).Hash;GuardAndTrace='unchanged current shared source';UtilityFragments=3;Contracts='guard and trace against standalone host; actual DLL host lifecycle';ProductionFeatureCodeIncluded=$false;LuaIncluded=$false;GameExecutableHash=(Get-FileHash -LiteralPath $standaloneGame).Hash;LiveVerified=$false} |
    ConvertTo-Json | Set-Content -LiteralPath (Join-Path $standaloneBuild 'verification.json') -Encoding utf8
Write-Output "GLIDER_STANDALONE_BUILD PASS dll=$standaloneDll"
