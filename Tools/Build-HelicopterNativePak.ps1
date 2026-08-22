[CmdletBinding()]
param(
    [string]$UnrealPak = 'E:\Epic Games\UE_5.1\Engine\Binaries\Win64\UnrealPak.exe',
    [string]$PartnerIconDirectory,
    [string]$LocalizationDirectory,
    [string]$HumanParameterDirectory,
    [string]$OutputPak,
    [switch]$RefreshLocalization,
    [switch]$RefreshHumanParameter,
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot

if ([string]::IsNullOrWhiteSpace($PartnerIconDirectory)) {
    $PartnerIconDirectory = Join-Path $projectRoot `
        'NativeAssets\ZoePartnerIcon\Pal\Content\Pal\Texture\UI\InGame\SkillIcon'
}
if ([string]::IsNullOrWhiteSpace($OutputPak)) {
    $OutputPak = Join-Path $projectRoot 'Paks\ZoeSupportFire_Native_P.pak'
}
if ([string]::IsNullOrWhiteSpace($LocalizationDirectory)) {
    $LocalizationDirectory = Join-Path $projectRoot `
        'NativeAssets\ZoeHelicopterLocalization'
}
if ([string]::IsNullOrWhiteSpace($HumanParameterDirectory)) {
    $HumanParameterDirectory = Join-Path $projectRoot `
        'NativeAssets\ZoeHelicopterHumanParameter'
}
# 주먹질 소스킬(0.8.9): 조이 전용 맨손 슈터 애니 세트의 PullTrigger
# 몽타주 참조 2건을 None으로 비운 8바이트 패치본. 근거와 재생성 절차는
# NativeAssets\ZoeShooterAnimeNoPunch\README.md.
$shooterAnimeDirectory = Join-Path $projectRoot `
    'NativeAssets\ZoeShooterAnimeNoPunch'

if (-not (Test-Path -LiteralPath $UnrealPak -PathType Leaf)) {
    throw "UnrealPak is missing: $UnrealPak"
}
if ((Test-Path -LiteralPath $OutputPak -PathType Leaf) -and -not $Force) {
    throw "Output already exists; pass -Force to replace the exact target: $OutputPak"
}

$localizationBuilder = Join-Path $PSScriptRoot `
    'Build-HelicopterLocalizationAssets.ps1'
$expectedLocalizationAsset = Join-Path $LocalizationDirectory `
    'Pal\Content\Pal\DataTable\Text\DT_SkillNameText_Common.uasset'
if ($RefreshLocalization -or
    -not (Test-Path -LiteralPath $expectedLocalizationAsset -PathType Leaf)) {
    & $localizationBuilder -OutputDirectory $LocalizationDirectory -Force
    if ($LASTEXITCODE -ne 0) {
        throw "Helicopter localization build failed with exit code $LASTEXITCODE"
    }
}

$humanParameterBuilder = Join-Path $PSScriptRoot `
    'Build-HelicopterHumanParameterAssets.ps1'
$expectedHumanParameterAsset = Join-Path $HumanParameterDirectory `
    'Pal\Content\Pal\DataTable\Character\DT_PalHumanParameter_Common.uasset'
if ($RefreshHumanParameter -or
    -not (Test-Path -LiteralPath $expectedHumanParameterAsset -PathType Leaf)) {
    & $humanParameterBuilder -OutputDirectory $HumanParameterDirectory -Force
    if ($LASTEXITCODE -ne 0) {
        throw "Helicopter human-parameter build failed with exit code $LASTEXITCODE"
    }
}

$inputs = @(
    [pscustomobject]@{
        Source = Join-Path $PartnerIconDirectory 'T_icon_skill_pal_SphereSaving.uasset'
        Relative = 'Pal\Content\Pal\Texture\UI\InGame\SkillIcon\T_icon_skill_pal_SphereSaving.uasset'
    },
    [pscustomobject]@{
        Source = Join-Path $PartnerIconDirectory 'T_icon_skill_pal_SphereSaving.uexp'
        Relative = 'Pal\Content\Pal\Texture\UI\InGame\SkillIcon\T_icon_skill_pal_SphereSaving.uexp'
    },
    [pscustomobject]@{
        Source = Join-Path $HumanParameterDirectory 'Pal\Content\Pal\DataTable\Character\DT_PalHumanParameter_Common.uasset'
        Relative = 'Pal\Content\Pal\DataTable\Character\DT_PalHumanParameter_Common.uasset'
    },
    [pscustomobject]@{
        Source = Join-Path $HumanParameterDirectory 'Pal\Content\Pal\DataTable\Character\DT_PalHumanParameter_Common.uexp'
        Relative = 'Pal\Content\Pal\DataTable\Character\DT_PalHumanParameter_Common.uexp'
    },
    [pscustomobject]@{
        Source = Join-Path $HumanParameterDirectory 'Pal\Content\Pal\DataTable\Character\DT_PalHumanParameter.uasset'
        Relative = 'Pal\Content\Pal\DataTable\Character\DT_PalHumanParameter.uasset'
    },
    [pscustomobject]@{
        Source = Join-Path $HumanParameterDirectory 'Pal\Content\Pal\DataTable\Character\DT_PalHumanParameter.uexp'
        Relative = 'Pal\Content\Pal\DataTable\Character\DT_PalHumanParameter.uexp'
    },
    [pscustomobject]@{
        Source = Join-Path $LocalizationDirectory 'Pal\Content\Pal\DataTable\Text\DT_SkillNameText_Common.uasset'
        Relative = 'Pal\Content\Pal\DataTable\Text\DT_SkillNameText_Common.uasset'
    },
    [pscustomobject]@{
        Source = Join-Path $LocalizationDirectory 'Pal\Content\Pal\DataTable\Text\DT_SkillNameText_Common.uexp'
        Relative = 'Pal\Content\Pal\DataTable\Text\DT_SkillNameText_Common.uexp'
    },
    [pscustomobject]@{
        Source = Join-Path $LocalizationDirectory 'Pal\Content\Pal\DataTable\Text\DT_PalFirstActivatedInfoText.uasset'
        Relative = 'Pal\Content\Pal\DataTable\Text\DT_PalFirstActivatedInfoText.uasset'
    },
    [pscustomobject]@{
        Source = Join-Path $LocalizationDirectory 'Pal\Content\Pal\DataTable\Text\DT_PalFirstActivatedInfoText.uexp'
        Relative = 'Pal\Content\Pal\DataTable\Text\DT_PalFirstActivatedInfoText.uexp'
    },
    [pscustomobject]@{
        Source = Join-Path $LocalizationDirectory 'Pal\Content\L10N\ko\Pal\DataTable\Text\DT_SkillNameText_Common.uasset'
        Relative = 'Pal\Content\L10N\ko\Pal\DataTable\Text\DT_SkillNameText_Common.uasset'
    },
    [pscustomobject]@{
        Source = Join-Path $LocalizationDirectory 'Pal\Content\L10N\ko\Pal\DataTable\Text\DT_SkillNameText_Common.uexp'
        Relative = 'Pal\Content\L10N\ko\Pal\DataTable\Text\DT_SkillNameText_Common.uexp'
    },
    [pscustomobject]@{
        Source = Join-Path $LocalizationDirectory 'Pal\Content\L10N\ko\Pal\DataTable\Text\DT_PalFirstActivatedInfoText.uasset'
        Relative = 'Pal\Content\L10N\ko\Pal\DataTable\Text\DT_PalFirstActivatedInfoText.uasset'
    },
    [pscustomobject]@{
        Source = Join-Path $LocalizationDirectory 'Pal\Content\L10N\ko\Pal\DataTable\Text\DT_PalFirstActivatedInfoText.uexp'
        Relative = 'Pal\Content\L10N\ko\Pal\DataTable\Text\DT_PalFirstActivatedInfoText.uexp'
    },
    [pscustomobject]@{
        Source = Join-Path $shooterAnimeDirectory 'Pal\Content\Pal\Blueprint\Character\NPC\ShooterAnimeBP\BP_NPC_GrassBoss_ShooterAnime_None.uasset'
        Relative = 'Pal\Content\Pal\Blueprint\Character\NPC\ShooterAnimeBP\BP_NPC_GrassBoss_ShooterAnime_None.uasset'
    },
    [pscustomobject]@{
        Source = Join-Path $shooterAnimeDirectory 'Pal\Content\Pal\Blueprint\Character\NPC\ShooterAnimeBP\BP_NPC_GrassBoss_ShooterAnime_None.uexp'
        Relative = 'Pal\Content\Pal\Blueprint\Character\NPC\ShooterAnimeBP\BP_NPC_GrassBoss_ShooterAnime_None.uexp'
    }
)
foreach ($input in $inputs) {
    if (-not (Test-Path -LiteralPath $input.Source -PathType Leaf)) {
        throw "Required explicit native input is missing: $($input.Source)"
    }
}

$buildRoot = Join-Path $projectRoot 'Build'
New-Item -ItemType Directory -Path $buildRoot -Force | Out-Null
$suffix = '{0}-{1}' -f (Get-Date -Format 'yyyyMMdd-HHmmss'),
    ([Guid]::NewGuid().ToString('N').Substring(0, 8))
$workRoot = Join-Path $buildRoot "HelicopterNativePak-$suffix"
$stageRoot = Join-Path $workRoot 'Stage'
$responseFile = Join-Path $workRoot 'PakResponse.txt'
$temporaryPak = Join-Path $workRoot 'ZoeSupportFire_Native_P.pak'
New-Item -ItemType Directory -Path $stageRoot -Force | Out-Null

foreach ($input in $inputs) {
    $destination = Join-Path $stageRoot $input.Relative
    New-Item -ItemType Directory -Path (Split-Path -Parent $destination) -Force |
        Out-Null
    Copy-Item -LiteralPath $input.Source -Destination $destination
}

$stageRoot = (Resolve-Path -LiteralPath $stageRoot).Path.TrimEnd('\', '/')
$files = @(Get-ChildItem -LiteralPath $stageRoot -Recurse -File | Sort-Object FullName)
if ($files.Count -ne 16) {
    throw "Native PAK stage must contain exactly sixteen explicit files; got $($files.Count)."
}
$responseLines = foreach ($file in $files) {
    $relative = $file.FullName.Substring($stageRoot.Length).TrimStart('\', '/')
    $source = $file.FullName.Replace('\', '/')
    $destination = '../../../' + $relative.Replace('\', '/')
    '"{0}" "{1}" -compress' -f $source, $destination
}
[IO.File]::WriteAllLines(
    $responseFile,
    $responseLines,
    [Text.UTF8Encoding]::new($false)
)

& $UnrealPak $temporaryPak "-Create=$responseFile"
if ($LASTEXITCODE -ne 0) {
    throw "UnrealPak creation failed with exit code $LASTEXITCODE"
}
$listOutput = @(& $UnrealPak $temporaryPak -List 2>&1)
if ($LASTEXITCODE -ne 0) {
    throw "UnrealPak list verification failed with exit code $LASTEXITCODE"
}
$listText = $listOutput -join "`n"
if ($listText -notmatch 'Display: 16 files') {
    throw 'Built Native PAK does not contain exactly sixteen files.'
}
if ($listText -notmatch 'Mount point \.\./\.\./\.\./Pal/Content/') {
    throw 'Built Native PAK has an unexpected mount point.'
}
foreach ($requiredEntry in @(
    'T_icon_skill_pal_SphereSaving.uasset',
    'T_icon_skill_pal_SphereSaving.uexp',
    'Pal/DataTable/Character/DT_PalHumanParameter_Common.uasset',
    'Pal/DataTable/Character/DT_PalHumanParameter_Common.uexp',
    'Pal/DataTable/Character/DT_PalHumanParameter.uasset',
    'Pal/DataTable/Character/DT_PalHumanParameter.uexp',
    'Pal/DataTable/Text/DT_SkillNameText_Common.uasset',
    'Pal/DataTable/Text/DT_SkillNameText_Common.uexp',
    'Pal/DataTable/Text/DT_PalFirstActivatedInfoText.uasset',
    'Pal/DataTable/Text/DT_PalFirstActivatedInfoText.uexp',
    'L10N/ko/Pal/DataTable/Text/DT_SkillNameText_Common.uasset',
    'L10N/ko/Pal/DataTable/Text/DT_SkillNameText_Common.uexp',
    'L10N/ko/Pal/DataTable/Text/DT_PalFirstActivatedInfoText.uasset',
    'L10N/ko/Pal/DataTable/Text/DT_PalFirstActivatedInfoText.uexp',
    'Pal/Blueprint/Character/NPC/ShooterAnimeBP/BP_NPC_GrassBoss_ShooterAnime_None.uasset',
    'Pal/Blueprint/Character/NPC/ShooterAnimeBP/BP_NPC_GrassBoss_ShooterAnime_None.uexp'
)) {
    if ($listText -notmatch [regex]::Escape($requiredEntry)) {
        throw "Built Native PAK is missing required entry: $requiredEntry"
    }
}
# 'BP_NPC_GrassBoss'는 은퇴한 라이드 실험의 캐릭터 BP 유출을 막던
# 광역 토큰이었으나 0.8.9의 ShooterAnime_None 오버라이드 파일명과
# 충돌해 확장자 경계('.')로 좁혔다.
foreach ($forbidden in @(
    'BP_NPC_GrassBoss.',
    'RideMarker',
    'BP_ZSFHelicopterFlightController',
    'BP_ZSFHelicopterVisualProxy',
    'IA_ZSF',
    'IMC_ZSF',
    'CharacterMovement',
    'RuntimeHelicopter'
)) {
    if ($listText -match [regex]::Escape($forbidden)) {
        throw "Forbidden helicopter implementation leaked into Native PAK: $forbidden"
    }
}

New-Item -ItemType Directory -Path (Split-Path -Parent $OutputPak) -Force |
    Out-Null
Move-Item -LiteralPath $temporaryPak -Destination $OutputPak -Force
$outputFile = Get-Item -LiteralPath $OutputPak
[pscustomobject]@{
    Output = $outputFile.FullName
    Bytes = $outputFile.Length
    SHA256 = (Get-FileHash -LiteralPath $outputFile.FullName -Algorithm SHA256).Hash
    Files = 16
    Inputs = @($inputs | ForEach-Object {
        '{0}:{1}' -f $_.Relative,
            (Get-FileHash -LiteralPath $_.Source -Algorithm SHA256).Hash
    })
    WorkRoot = $workRoot
}
