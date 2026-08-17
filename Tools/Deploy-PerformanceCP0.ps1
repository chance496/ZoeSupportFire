[CmdletBinding()]
param(
    # 기준이 되는 검증된 릴리스 스테이지. 생략하면 Info.json의 Version으로
    # Release\ZoeSupportFire-<Version>-Workshop 을 쓴다.
    [string]$StageSource,

    [string]$GameRoot = 'E:\SteamLibrary\steamapps\common\Palworld',

    # 계측을 끄고 원래 릴리스 스테이지를 그대로 재배포한다.
    [switch]$Restore
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$repoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$deployScript = Join-Path $PSScriptRoot 'Deploy-HelicopterTestBuild.ps1'
if (-not (Test-Path -LiteralPath $deployScript -PathType Leaf)) {
    throw "Deploy script is missing: $deployScript"
}

$info = Get-Content -LiteralPath (Join-Path $repoRoot 'Info.json') `
    -Raw -Encoding UTF8 | ConvertFrom-Json
if ([string]::IsNullOrWhiteSpace($StageSource)) {
    $StageSource = Join-Path $repoRoot (
        'Release\ZoeSupportFire-{0}-Workshop' -f [string]$info.Version
    )
}
$StageSource = [IO.Path]::GetFullPath($StageSource)
if (-not (Test-Path -LiteralPath $StageSource -PathType Container)) {
    throw "Validated release stage is missing: $StageSource"
}

# 되돌리기: 검증된 릴리스 스테이지를 그대로 재배포한다. 계측이 들어간
# 스테이지는 남겨두되 게임에는 원본만 올라간다.
if ($Restore) {
    & $deployScript -StageRoot $StageSource -GameRoot $GameRoot
    Write-Output "PERF_CP0_RESTORE PASS stage=$StageSource"
    return
}

foreach ($required in @(
    'Scripts\main.lua',
    'Scripts\zsf',
    'Info.json',
    'enabled.txt',
    'dlls\main.dll',
    'PalSchema'
)) {
    if (-not (Test-Path -LiteralPath (Join-Path $StageSource $required))) {
        throw "Release stage is incomplete: $required"
    }
}

$repoScripts = Join-Path $repoRoot 'Scripts'
$repoProfiler = Join-Path $repoScripts 'zsf\profiler.lua'
if (-not (Test-Path -LiteralPath $repoProfiler -PathType Leaf)) {
    throw "CP0 profiler is missing from the repository: $repoProfiler"
}

$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$stageRoot = Join-Path $repoRoot "Build\PerformanceCP0-$stamp"
if (Test-Path -LiteralPath $stageRoot) {
    throw "CP0 stage already exists: $stageRoot"
}

# 1. 검증된 스테이지를 통째로 복제한다. Paks, PalSchema, dll 은 손대지 않는다.
Copy-Item -LiteralPath $StageSource -Destination $stageRoot -Recurse -Force

# 2. Lua 런타임만 현재 저장소 내용으로 교체한다. tests 는 배포 대상이 아니므로
#    main.lua 와 zsf 트리만 옮긴다.
$stageScripts = Join-Path $stageRoot 'Scripts'
$stageZsf = Join-Path $stageScripts 'zsf'
if (Test-Path -LiteralPath $stageZsf) {
    Remove-Item -LiteralPath $stageZsf -Recurse -Force
}
Copy-Item -LiteralPath (Join-Path $repoScripts 'zsf') `
    -Destination $stageZsf -Recurse -Force
Copy-Item -LiteralPath (Join-Path $repoScripts 'main.lua') `
    -Destination (Join-Path $stageScripts 'main.lua') -Force

if (Test-Path -LiteralPath (Join-Path $stageScripts 'tests')) {
    throw 'Test modules must not reach a deployed stage.'
}
if (-not (Test-Path -LiteralPath (Join-Path $stageZsf 'profiler.lua'))) {
    throw 'CP0 profiler did not reach the stage.'
}

# 3. 스테이지의 main.lua 에서만 계측을 켠다. 저장소의 main.lua 는 false 로
#    남으므로 계측이 켜진 채로 릴리스가 나갈 수 없다.
$stageMain = Join-Path $stageScripts 'main.lua'
$mainText = [IO.File]::ReadAllText($stageMain)
$pattern = 'performance_profiler_enabled\s*=\s*false'
if ($mainText -notmatch $pattern) {
    throw "main.lua does not contain the CP0 flag: $stageMain"
}
$mainText = [Text.RegularExpressions.Regex]::Replace(
    $mainText,
    $pattern,
    'performance_profiler_enabled = true',
    [Text.RegularExpressions.RegexOptions]::None
)
if ($mainText -notmatch 'performance_profiler_enabled\s*=\s*true') {
    throw 'Failed to enable the CP0 profiler in the staged main.lua.'
}
[IO.File]::WriteAllText(
    $stageMain,
    $mainText,
    (New-Object Text.UTF8Encoding($false))
)

# 4. 기존 배포 경로를 그대로 쓴다. 백업과 stale 정리는 그쪽이 담당한다.
& $deployScript -StageRoot $stageRoot -GameRoot $GameRoot

# 5. 게임에 실제로 올라간 파일이 스테이지와 같은지 확인한다.
$installRoots = @(
    (Join-Path $GameRoot 'Pal\Binaries\Win64\Mods\ZoeSupportFire'),
    (Join-Path $GameRoot 'Mods\NativeMods\UE4SS\Mods\ZoeSupportFire')
)
foreach ($installRoot in $installRoots) {
    foreach ($relative in @('Scripts\main.lua', 'Scripts\zsf\profiler.lua')) {
        $installed = Join-Path $installRoot $relative
        $staged = Join-Path $stageRoot $relative
        if (-not (Test-Path -LiteralPath $installed -PathType Leaf)) {
            throw "Installed file is missing: $installed"
        }
        $installedHash =
            (Get-FileHash -LiteralPath $installed -Algorithm SHA256).Hash
        $stagedHash =
            (Get-FileHash -LiteralPath $staged -Algorithm SHA256).Hash
        if ($installedHash -ne $stagedHash) {
            throw "Installed file differs from the stage: $installed"
        }
    }
}

Write-Output "PERF_CP0_DEPLOY PASS stage=$stageRoot source=$StageSource"
Write-Output 'PERF_CP0_DEPLOY NEXT profiler=on log_prefix=ZSFPERF'
