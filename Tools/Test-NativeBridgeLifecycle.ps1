[CmdletBinding()]
param(
    [ValidateSet('lifecycle_contract', 'hardening_contract', 'promotion_contract', 'glider_contract', 'glider_trace_contract', 'native_game_contract', 'stamina_contract', 'hook_abi_contract')]
    [string]$Case = 'lifecycle_contract',
    [string]$GameExecutable = 'E:/SteamLibrary/steamapps/common/Palworld/Pal/Binaries/Win64/Palworld-Win64-Shipping.exe'
)
$ErrorActionPreference = 'Stop'
$contractRepo = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$contractSource = Join-Path $contractRepo "NativeBridge/tests/$Case.cpp"
$contractBuild = Join-Path $contractRepo "Build/NativeContracts/$Case"
New-Item -ItemType Directory -Force -Path $contractBuild | Out-Null
$contractVswhere = 'C:\Program Files (x86)\Microsoft Visual Studio\Installer\vswhere.exe'
$contractVs = & $contractVswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
if ([string]::IsNullOrWhiteSpace($contractVs)) { throw 'MSVC installation is missing' }
$contractToolset = Get-ChildItem -LiteralPath (Join-Path $contractVs 'VC/Tools/MSVC') -Directory |
    Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'lib/x64/msvcprt.lib') } |
    Sort-Object { [version]$_.Name } -Descending | Select-Object -First 1
if ($null -eq $contractToolset) { throw 'Complete MSVC toolset is missing' }
$contractShell = Join-Path $contractVs 'VC/Auxiliary/Build/vcvars64.bat'
$contractExe = Join-Path $contractBuild "$Case.exe"
$contractCommand = @(
    'set "PATH=C:\Windows\System32;C:\Windows;C:\Windows\System32\Wbem;C:\Program Files (x86)\Microsoft Visual Studio\Installer" &&',
    'set "INCLUDE=" && set "LIB=" && set "VSCMD_VER=" && set "VCToolsInstallDir=" &&',
    'call', ('"{0}"' -f $contractShell),
    ('-vcvars_ver={0}' -f ([version]$contractToolset.Name).ToString(2)), '&&',
    'cl.exe /nologo /std:c++20 /EHsc /MD /O2 /utf-8 /DZSF_NATIVE_DIAGNOSTICS=0',
    ('/Fo"{0}"' -f (Join-Path $contractBuild 'lifecycle_contract.obj')),
    ('"{0}"' -f $contractSource), '/link', ('/OUT:"{0}"' -f $contractExe),
    ('/IMPLIB:"{0}"' -f (Join-Path $contractBuild 'lifecycle_contract.lib'))
) -join ' '
$contractOutput = @(& $env:ComSpec /d /s /c $contractCommand 2>&1)
if ($LASTEXITCODE -ne 0) { throw "Lifecycle contract compilation failed: $($contractOutput -join ' | ')" }
if ($Case -in @('glider_contract', 'glider_trace_contract', 'native_game_contract')) { & $contractExe $GameExecutable }
else { & $contractExe }
if ($LASTEXITCODE -ne 0) { throw 'Lifecycle behavioral contract failed' }
