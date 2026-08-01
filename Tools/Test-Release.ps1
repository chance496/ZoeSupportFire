[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$expectedVersion = '0.2.5'
$expectedPackageName = 'ZoeSupportFire'
$expectedPakName = 'ZoeSupportFire_Native_P.pak'
$expectedPakSha256 = '274E8AE76CC706802222B7D308D418259C97E0792208F25A16BD03C38ACDEEF2'
$expectedPakEntries = @(
    'Pal/Content/L10N/ko/Pal/DataTable/Text/DT_SkillDescText_Common.uasset',
    'Pal/Content/L10N/ko/Pal/DataTable/Text/DT_SkillDescText_Common.uexp',
    'Pal/Content/L10N/ko/Pal/DataTable/Text/DT_SkillNameText_Common.uasset',
    'Pal/Content/L10N/ko/Pal/DataTable/Text/DT_SkillNameText_Common.uexp',
    'Pal/Content/Pal/Blueprint/Character/NPC/Normal/BP_NPC_GrassBoss.uasset',
    'Pal/Content/Pal/Blueprint/Character/NPC/Normal/BP_NPC_GrassBoss.uexp',
    'Pal/Content/Pal/DataTable/Character/DT_PalHumanParameter.uasset',
    'Pal/Content/Pal/DataTable/Character/DT_PalHumanParameter.uexp',
    'Pal/Content/Pal/DataTable/Character/DT_PalHumanParameter_Common.uasset',
    'Pal/Content/Pal/DataTable/Character/DT_PalHumanParameter_Common.uexp',
    'Pal/Content/Pal/DataTable/Text/DT_SkillDescText_Common.uasset',
    'Pal/Content/Pal/DataTable/Text/DT_SkillDescText_Common.uexp',
    'Pal/Content/Pal/DataTable/Text/DT_SkillNameText_Common.uasset',
    'Pal/Content/Pal/DataTable/Text/DT_SkillNameText_Common.uexp',
    'Pal/Content/Pal/Texture/UI/InGame/SkillIcon/T_icon_skill_pal_SphereSaving.uasset',
    'Pal/Content/Pal/Texture/UI/InGame/SkillIcon/T_icon_skill_pal_SphereSaving.uexp'
)
$expectedPalSchemaFiles = @(
    'raw/human_parameter.json',
    'raw/partner_skill.json',
    'raw/partner_skill_icon.json',
    'raw/partner_skill_parameter.json',
    'raw/partner_skill_text.json',
    'translations/global/zoe_support_fire.json',
    'translations/ko/zoe_support_fire.json'
)

$sourceRoot = Split-Path -Parent $PSScriptRoot
$modsRoot = Split-Path -Parent (Split-Path -Parent $sourceRoot)
$gameRoot = Split-Path -Parent $modsRoot
$steamAppsRoot = Split-Path -Parent (Split-Path -Parent $gameRoot)
$workshopRoot = Join-Path $steamAppsRoot 'workshop\content\1623730\3774098973'
$activeLuaRoot = Join-Path $modsRoot 'NativeMods\UE4SS\Mods\ZoeSupportFire'
$activePalSchemaRoot = Join-Path $modsRoot 'NativeMods\UE4SS\Mods\PalSchema\mods\ZoeSupportFire'
$activePakRoot = Join-Path $gameRoot 'Pal\Content\Paks'
$repak = Join-Path $modsRoot 'Tools\repak\repak.exe'
$failures = [System.Collections.Generic.List[string]]::new()

function Add-Failure {
    param([string]$Message)
    $failures.Add($Message)
}

function Require-Path {
    param([string]$Path, [string]$Label)
    if (-not (Test-Path -LiteralPath $Path)) {
        Add-Failure "$Label is missing: $Path"
        return $false
    }
    return $true
}

function Get-Sha256 {
    param([string]$Path)
    return (Get-FileHash -Algorithm SHA256 -LiteralPath $Path).Hash
}

function Get-RelativeJsonFiles {
    param([string]$Root)
    if (-not (Test-Path -LiteralPath $Root)) {
        return @()
    }
    return @(
        Get-ChildItem -LiteralPath $Root -Recurse -File -Filter '*.json' |
            ForEach-Object {
                $_.FullName.Substring($Root.Length + 1).Replace('\', '/')
            } |
            Sort-Object
    )
}

function Assert-SameHash {
    param([string[]]$Paths, [string]$Label)
    $existing = @($Paths | Where-Object { Test-Path -LiteralPath $_ })
    if ($existing.Count -ne $Paths.Count) {
        Add-Failure "$Label cannot be compared because a file is missing"
        return
    }
    $hashes = @($existing | ForEach-Object { Get-Sha256 $_ } | Select-Object -Unique)
    if ($hashes.Count -ne 1) {
        Add-Failure "$Label hashes differ: $($hashes -join ', ')"
    }
}

function Assert-Json {
    param([string]$Path)
    try {
        Get-Content -LiteralPath $Path -Raw -Encoding utf8 |
            ConvertFrom-Json | Out-Null
    }
    catch {
        Add-Failure "Invalid JSON: $Path ($($_.Exception.Message))"
    }
}

$sourceInfo = Join-Path $sourceRoot 'Info.json'
$workshopInfo = Join-Path $workshopRoot 'Info.json'
$sourceThumbnail = Join-Path $sourceRoot 'thumbnail.png'
$workshopThumbnail = Join-Path $workshopRoot 'thumbnail.png'
$sourceLua = Join-Path $sourceRoot 'Scripts\main.lua'
$activeLua = Join-Path $activeLuaRoot 'Scripts\main.lua'
$workshopLua = Join-Path $workshopRoot 'Scripts\main.lua'
$sourceReadme = Join-Path $sourceRoot 'README_KO.txt'
$activeReadme = Join-Path $activeLuaRoot 'README_KO.txt'
$workshopReadme = Join-Path $workshopRoot 'README_KO.txt'
$sourcePalSchema = Join-Path $sourceRoot 'PalSchema'
$workshopPalSchema = Join-Path $workshopRoot 'PalSchema'
$sourcePak = Join-Path (Join-Path $sourceRoot 'Paks') $expectedPakName
$activePak = Join-Path $activePakRoot $expectedPakName
$workshopPak = Join-Path (Join-Path $workshopRoot 'Paks') $expectedPakName

$requiredPaths = @(
    @($sourceInfo, 'source Info.json'),
    @($workshopInfo, 'Workshop Info.json'),
    @($sourceThumbnail, 'source thumbnail'),
    @($workshopThumbnail, 'Workshop thumbnail'),
    @($sourceLua, 'source Lua'),
    @($activeLua, 'active Lua'),
    @($workshopLua, 'Workshop Lua'),
    @($sourceReadme, 'source README'),
    @($activeReadme, 'active README'),
    @($workshopReadme, 'Workshop README'),
    @($sourcePak, 'source Pak'),
    @($activePak, 'active Pak'),
    @($workshopPak, 'Workshop Pak'),
    @($repak, 'repak')
)
foreach ($required in $requiredPaths) {
    Require-Path -Path $required[0] -Label $required[1] | Out-Null
}

foreach ($jsonRoot in @($sourcePalSchema, $activePalSchemaRoot, $workshopPalSchema)) {
    foreach ($jsonFile in Get-RelativeJsonFiles $jsonRoot) {
        Assert-Json (Join-Path $jsonRoot $jsonFile)
    }
}
foreach ($infoPath in @($sourceInfo, $workshopInfo)) {
    if (Test-Path -LiteralPath $infoPath) {
        Assert-Json $infoPath
        $info = Get-Content -LiteralPath $infoPath -Raw -Encoding utf8 |
            ConvertFrom-Json
        if ($info.Version -ne $expectedVersion) {
            Add-Failure "$infoPath has version $($info.Version), expected $expectedVersion"
        }
        if ($info.PackageName -ne $expectedPackageName) {
            Add-Failure "$infoPath has package name $($info.PackageName)"
        }
        if ($info.DebugMode -ne $false) {
            Add-Failure "$infoPath must have DebugMode=false"
        }
        if ($info.Thumbnail -ne 'thumbnail.png') {
            Add-Failure "$infoPath must reference thumbnail.png"
        }
    }
}

Assert-SameHash @($sourceLua, $activeLua, $workshopLua) 'Lua copies'
Assert-SameHash @($sourceReadme, $activeReadme, $workshopReadme) 'README copies'
Assert-SameHash @($sourceThumbnail, $workshopThumbnail) 'thumbnail copies'
Assert-SameHash @($sourcePak, $activePak, $workshopPak) 'Pak copies'
if ((Test-Path -LiteralPath $sourcePak) -and
    (Get-Sha256 $sourcePak) -ne $expectedPakSha256) {
    Add-Failure 'source Pak hash does not match the approved 0.2.5 boarding-text build'
}

$sourcePaks = @(
    Get-ChildItem -LiteralPath (Join-Path $sourceRoot 'Paks') -File -Filter '*.pak'
)
if ($sourcePaks.Count -ne 1 -or $sourcePaks[0].Name -ne $expectedPakName) {
    Add-Failure 'source Paks must contain exactly ZoeSupportFire_Native_P.pak'
}
$workshopPaks = @(
    Get-ChildItem -LiteralPath (Join-Path $workshopRoot 'Paks') -File -Filter '*.pak'
)
if ($workshopPaks.Count -ne 1 -or $workshopPaks[0].Name -ne $expectedPakName) {
    Add-Failure 'Workshop Paks must contain exactly ZoeSupportFire_Native_P.pak'
}

$expectedPalSchemaFiles = @($expectedPalSchemaFiles | Sort-Object)
foreach ($palSchemaRoot in @($sourcePalSchema, $activePalSchemaRoot, $workshopPalSchema)) {
    $actual = Get-RelativeJsonFiles $palSchemaRoot
    $difference = @(Compare-Object $expectedPalSchemaFiles $actual)
    if ($difference.Count -ne 0) {
        Add-Failure "PalSchema file set differs at $palSchemaRoot"
    }
}
foreach ($relativePath in $expectedPalSchemaFiles) {
    Assert-SameHash @(
        (Join-Path $sourcePalSchema $relativePath),
        (Join-Path $activePalSchemaRoot $relativePath),
        (Join-Path $workshopPalSchema $relativePath)
    ) "PalSchema $relativePath"
}

$partnerSkillPath = Join-Path $sourcePalSchema 'raw\partner_skill.json'
$humanParameterPath = Join-Path $sourcePalSchema 'raw\human_parameter.json'
$partnerTextPath = Join-Path $sourcePalSchema 'raw\partner_skill_text.json'
$globalTextPath = Join-Path $sourcePalSchema 'translations\global\zoe_support_fire.json'
$koreanTextPath = Join-Path $sourcePalSchema 'translations\ko\zoe_support_fire.json'
if (Test-Path -LiteralPath $partnerSkillPath) {
    $partnerSkill = Get-Content -LiteralPath $partnerSkillPath -Raw -Encoding utf8 |
        ConvertFrom-Json
    $partnerRow = $partnerSkill.DT_PartnerSkill.ZoeSupportFire
    if ($partnerRow.EffectTime -ne 0 -or $partnerRow.CoolDownTime -ne 0) {
        Add-Failure 'partner-skill data still has a duration or cooldown'
    }
}
if (Test-Path -LiteralPath $humanParameterPath) {
    $humanParameter = Get-Content -LiteralPath $humanParameterPath -Raw -Encoding utf8 |
        ConvertFrom-Json
    foreach ($tableName in @('DT_PalHumanParameter_Common', 'DT_PalHumanParameter')) {
        $row = $humanParameter.$tableName.GrassBoss
        if ($row.OverridePartnerSkillNameTextID -ne 'PARTNERSKILL_ZoeSupportFire' -or
            $row.OverridePartnerSkillDescTextID -ne 'PARTNERSKILL_ZoeSupportFire') {
            Add-Failure "$tableName does not use the ZoeSupportFire text IDs"
        }
    }
}
if (Test-Path -LiteralPath $partnerTextPath) {
    $partnerText = Get-Content -LiteralPath $partnerTextPath -Raw -Encoding utf8 |
        ConvertFrom-Json
    if ($partnerText.DT_SkillNameText_Common.PARTNERSKILL_ZoeSupportFire.TextData -ne
        'Helicopter Boarding Request') {
        Add-Failure 'raw English partner-skill name is stale'
    }
    if ($partnerText.DT_SkillNameText.PARTNERSKILL_ZoeSupportFire.TextData -ne
        (-join @([char]0xD5EC, [char]0xAE30, ' ', [char]0xD0D1, [char]0xC2B9, ' ', [char]0xC694, [char]0xCCAD))) {
        Add-Failure 'raw Korean partner-skill name is stale'
    }
}
if (Test-Path -LiteralPath $globalTextPath) {
    $globalText = Get-Content -LiteralPath $globalTextPath -Raw -Encoding utf8 |
        ConvertFrom-Json
    if ($globalText.DT_SkillNameText_Common.PARTNERSKILL_ZoeSupportFire -ne
        'Helicopter Boarding Request') {
        Add-Failure 'global translated partner-skill name is stale'
    }
}
if (Test-Path -LiteralPath $koreanTextPath) {
    $koreanText = Get-Content -LiteralPath $koreanTextPath -Raw -Encoding utf8 |
        ConvertFrom-Json
    $expectedKoreanName = -join @(
        [char]0xD5EC,
        [char]0xAE30,
        ' ',
        [char]0xD0D1,
        [char]0xC2B9,
        ' ',
        [char]0xC694,
        [char]0xCCAD
    )
    if ($koreanText.DT_SkillNameText_Common.PARTNERSKILL_ZoeSupportFire -ne
        $expectedKoreanName) {
        Add-Failure 'Korean translated partner-skill name is stale'
    }
}

if (Test-Path -LiteralPath $sourceLua) {
    $luaText = Get-Content -LiteralPath $sourceLua -Raw -Encoding utf8
    $forbiddenLuaPatterns = @(
        ':StartGliding\s*\(',
        ':OnStartGliding\s*\(',
        ':OnRep_IsGliding\s*\(',
        ':SetGliderVisibility\s*\(',
        'GeneralAnimationParameter',
        'Key\.F10',
        'temporary_f10'
    )
    foreach ($pattern in $forbiddenLuaPatterns) {
        if ($luaText -match $pattern) {
            Add-Failure "Lua contains forbidden runtime pattern: $pattern"
        }
    }
    $requiredLuaPatterns = @(
        'OnLongPressedCoopButton',
        'GetInputKeyTimeDown',
        'IsInputKeyDown',
        'WasInputKeyJustPressed',
        'SetViewTargetWithBlend',
        'ReturnToBallEmissive',
        'LeftMouseButton',
        'RightMouseButton',
        'LeftShift',
        'maintain_zoe_auto_revive',
        'throw_grenade',
        'launch_missile_barrage',
        'get_cached_helicopter_weapon',
        'PARTNER_SKILL_DISPLAY_NAME'
    )
    foreach ($pattern in $requiredLuaPatterns) {
        if ($luaText -notmatch [regex]::Escape($pattern)) {
            Add-Failure "Lua is missing required system: $pattern"
        }
    }
}

if (Test-Path -LiteralPath $sourceReadme) {
    $readmeText = Get-Content -LiteralPath $sourceReadme -Raw -Encoding utf8
    $secondsSuffix = [char]0xCD08
    $obsoleteCallName = -join @(
        [char]0xBB34,
        [char]0xC7A5,
        [char]0xD5EC,
        [char]0xAE30,
        ' ',
        [char]0xD638,
        [char]0xCD9C
    )
    foreach ($staleText in @(
        "28$secondsSuffix",
        "75$secondsSuffix",
        $obsoleteCallName
    )) {
        if ($readmeText.Contains($staleText)) {
            Add-Failure "README still contains obsolete text: $staleText"
        }
    }
}

if ((Test-Path -LiteralPath $repak) -and (Test-Path -LiteralPath $sourcePak)) {
    $actualPakEntries = @(& $repak list $sourcePak | Sort-Object)
    if ($LASTEXITCODE -ne 0) {
        Add-Failure 'repak could not list the source Pak'
    }
    else {
        $pakDifference = @(
            Compare-Object ($expectedPakEntries | Sort-Object) $actualPakEntries
        )
        if ($pakDifference.Count -ne 0) {
            Add-Failure 'Pak entry set differs from the required 16 assets'
        }
    }
}

if ($failures.Count -gt 0) {
    Write-Host "ZoeSupportFire $expectedVersion release audit FAILED" -ForegroundColor Red
    foreach ($failure in $failures) {
        Write-Host " - $failure" -ForegroundColor Red
    }
    exit 1
}

$luaHash = Get-Sha256 $sourceLua
$pakHash = Get-Sha256 $sourcePak
Write-Host "ZoeSupportFire $expectedVersion release audit PASSED" -ForegroundColor Green
Write-Host "Lua SHA-256: $luaHash"
Write-Host "Pak SHA-256: $pakHash"
Write-Host "Pak entries: $($expectedPakEntries.Count)"
Write-Host "PalSchema JSON files: $($expectedPalSchemaFiles.Count)"
