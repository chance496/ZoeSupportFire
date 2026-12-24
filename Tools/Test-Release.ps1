# Legacy P0/P1 archive comparison for Archive/0.2.6-prototype. Its stock-asset
# allowlist is historical evidence, not the production packaging contract.
# Current releases use Test-HelicopterRelease.ps1 and Test-PakCompatibility.ps1
# through Build-P2WorkshopRelease.ps1. Do not modernize this archive baseline.
[CmdletBinding()]
param(
    [string]$LuaCompiler,
    [string]$LuaInterpreter,
    [string]$ReleaseRoot,
    [switch]$CheckDeployedCopies
)

$ErrorActionPreference = 'Stop'
$sourceRoot = Split-Path -Parent $PSScriptRoot
$archiveRoot = Join-Path $sourceRoot 'Archive\0.2.6-prototype'
$testP0 = Join-Path $PSScriptRoot 'Test-P0.ps1'
$failures = [System.Collections.Generic.List[string]]::new()
$expectedPackageName = 'ZoeSupportFire'
$expectedPakName = 'ZoeSupportFire_Native_P.pak'

$expectedRuntimeFiles = @(
    'main.lua',
    'zsf/api.lua',
    'zsf/async_registry.lua',
    'zsf/bootstrap.lua',
    'zsf/capabilities.lua',
    'zsf/commands.lua',
    'zsf/combat/candidates.lua',
    'zsf/combat/fire_audit_state.lua',
    'zsf/combat/observer.lua',
    'zsf/combat/safety.lua',
    'zsf/combat/shot_evidence.lua',
    'zsf/combat/state.lua',
    'zsf/combat/trigger_audit.lua',
    'zsf/combat/weapon_preparation.lua',
    'zsf/combat/weapon_state.lua',
    'zsf/diagnostics.lua',
    'zsf/hook_registry.lua',
    'zsf/logger.lua',
    'zsf/result.lua',
    'zsf/runtime.lua',
    'zsf/ue.lua',
    'zsf/zoe_observer.lua'
)
$expectedTestFiles = @(
    'tests/mock_ue4ss.lua',
    'tests/run.lua',
    'tests/run_p1a.lua'
    'tests/run_p1b.lua'
    'tests/run_p1c0.lua'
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
$expectedPakEntries = @(
    'Pal/Content/L10N/ko/Pal/DataTable/Text/DT_PalFirstActivatedInfoText.uasset',
    'Pal/Content/L10N/ko/Pal/DataTable/Text/DT_PalFirstActivatedInfoText.uexp',
    'Pal/Content/L10N/ko/Pal/DataTable/Text/DT_SkillNameText_Common.uasset',
    'Pal/Content/L10N/ko/Pal/DataTable/Text/DT_SkillNameText_Common.uexp',
    'Pal/Content/Mods/ZoeSupportFire/Helicopter/BP_ZSFHelicopterFlightController.uasset',
    'Pal/Content/Mods/ZoeSupportFire/Helicopter/BP_ZSFHelicopterFlightController.uexp',
    'Pal/Content/Pal/Blueprint/Character/NPC/Normal/BP_NPC_GrassBoss.uasset',
    'Pal/Content/Pal/Blueprint/Character/NPC/Normal/BP_NPC_GrassBoss.uexp',
    'Pal/Content/Pal/DataTable/Character/DT_PalHumanParameter.uasset',
    'Pal/Content/Pal/DataTable/Character/DT_PalHumanParameter.uexp',
    'Pal/Content/Pal/DataTable/Character/DT_PalHumanParameter_Common.uasset',
    'Pal/Content/Pal/DataTable/Character/DT_PalHumanParameter_Common.uexp',
    'Pal/Content/Pal/DataTable/Text/DT_PalFirstActivatedInfoText.uasset',
    'Pal/Content/Pal/DataTable/Text/DT_PalFirstActivatedInfoText.uexp',
    'Pal/Content/Pal/DataTable/Text/DT_SkillNameText_Common.uasset',
    'Pal/Content/Pal/DataTable/Text/DT_SkillNameText_Common.uexp',
    'Pal/Content/Pal/Texture/UI/InGame/SkillIcon/T_icon_skill_pal_SphereSaving.uasset',
    'Pal/Content/Pal/Texture/UI/InGame/SkillIcon/T_icon_skill_pal_SphereSaving.uexp'
)

function Add-Failure {
    param([string]$Message)
    $failures.Add($Message)
    Write-Output "RELEASE_CHECK FAIL $Message"
}

function Get-Sha256 {
    param([string]$Path)
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
}

function Get-RelativeFiles {
    param(
        [string]$Root,
        [string]$Filter = '*'
    )
    if (-not (Test-Path -LiteralPath $Root -PathType Container)) {
        return @()
    }
    return @(
        Get-ChildItem -LiteralPath $Root -File -Recurse -Filter $Filter |
            ForEach-Object { $_.FullName.Substring($Root.Length + 1).Replace('\', '/') } |
            Sort-Object
    )
}

function Assert-FileSet {
    param(
        [string[]]$Expected,
        [string[]]$Actual,
        [string]$Label
    )
    $difference = @(Compare-Object @($Expected | Sort-Object) @($Actual | Sort-Object))
    if ($difference.Count -ne 0) {
        $details = @($difference | ForEach-Object { "$($_.SideIndicator)$($_.InputObject)" })
        Add-Failure "$Label file set differs: $($details -join ', ')"
        return
    }
    Write-Output "RELEASE_CHECK PASS file_set label=$Label files=$($Actual.Count)"
}

function Read-Json {
    param(
        [string]$Path,
        [string]$Label
    )
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        Add-Failure "$Label is missing: $Path"
        return $null
    }
    try {
        return Get-Content -LiteralPath $Path -Raw -Encoding utf8 | ConvertFrom-Json
    }
    catch {
        Add-Failure "$Label is invalid JSON: $($_.Exception.Message)"
        return $null
    }
}

function Assert-HashMatches {
    param(
        [string]$ExpectedPath,
        [string]$ActualPath,
        [string]$Label
    )
    if (-not (Test-Path -LiteralPath $ExpectedPath -PathType Leaf) -or
        -not (Test-Path -LiteralPath $ActualPath -PathType Leaf)) {
        Add-Failure "$Label cannot be compared because a file is missing"
        return
    }
    $expectedHash = Get-Sha256 $ExpectedPath
    $actualHash = Get-Sha256 $ActualPath
    if ($expectedHash -ne $actualHash) {
        Add-Failure "$Label hash differs: expected=$expectedHash actual=$actualHash"
        return
    }
    Write-Output "RELEASE_CHECK PASS hash label=$Label sha256=$actualHash"
}

function Assert-TreeMatches {
    param(
        [string]$ExpectedRoot,
        [string]$ActualRoot,
        [string]$Label,
        [string[]]$ExpectedFiles
    )
    $actualFiles = Get-RelativeFiles $ActualRoot
    Assert-FileSet -Expected $ExpectedFiles -Actual $actualFiles -Label $Label
    foreach ($relativePath in $ExpectedFiles) {
        Assert-HashMatches `
            -ExpectedPath (Join-Path $ExpectedRoot $relativePath) `
            -ActualPath (Join-Path $ActualRoot $relativePath) `
            -Label "$Label/$relativePath"
    }
}

Write-Output 'RELEASE_CHECK invoking=Test-P0.ps1'
& $testP0 `
    -LuaCompiler $LuaCompiler `
    -LuaInterpreter $LuaInterpreter `
    -AllowP1BWeaponPreparation `
    -AllowP1C0Observation
$p0Exit = $LASTEXITCODE
if ($p0Exit -ne 0) {
    Write-Output "RELEASE_AUDIT FAIL p0_exit=$p0Exit"
    exit $p0Exit
}
Write-Output 'RELEASE_CHECK PASS p0_suite'

$sourceInfoPath = Join-Path $sourceRoot 'Info.json'
$sourceInfo = Read-Json -Path $sourceInfoPath -Label 'source Info.json'
if ($null -eq $sourceInfo) {
    Write-Output 'RELEASE_AUDIT FAIL failures=1'
    exit 1
}
$expectedVersion = [string]$sourceInfo.Version
if ($expectedVersion -notmatch '^\d+\.\d+\.\d+(?:[-+][0-9A-Za-z.-]+)?$') {
    Add-Failure "Info.json Version is not a semantic version: $expectedVersion"
}

$candidateRoot = $sourceRoot
$sourceMode = $true
if ($ReleaseRoot) {
    if (-not (Test-Path -LiteralPath $ReleaseRoot -PathType Container)) {
        Add-Failure "ReleaseRoot is missing: $ReleaseRoot"
    } else {
        $candidateRoot = (Resolve-Path -LiteralPath $ReleaseRoot).Path
        $sourceMode = $candidateRoot -eq (Resolve-Path -LiteralPath $sourceRoot).Path
    }
}

$candidateInfoPath = Join-Path $candidateRoot 'Info.json'
$metadataFailureCount = $failures.Count
$candidateInfo = Read-Json -Path $candidateInfoPath -Label 'candidate Info.json'
if ($null -ne $candidateInfo) {
    if ([string]$candidateInfo.Version -ne $expectedVersion) {
        Add-Failure "candidate version $($candidateInfo.Version) differs from source version $expectedVersion"
    }
    if ([string]$candidateInfo.PackageName -ne $expectedPackageName) {
        Add-Failure "candidate package name must be $expectedPackageName"
    }
    if ($candidateInfo.DebugMode -ne $false) {
        Add-Failure 'candidate DebugMode must be false'
    }
    if ([string]$candidateInfo.Thumbnail -ne 'thumbnail.png') {
        Add-Failure 'candidate Thumbnail must be thumbnail.png'
    }
    if (-not $candidateInfo.MinRevision -or [int]$candidateInfo.MinRevision -le 0) {
        Add-Failure 'candidate MinRevision must be a positive integer'
    }

    $dependencies = @($candidateInfo.Dependencies | ForEach-Object { [string]$_ } | Sort-Object)
    Assert-FileSet `
        -Expected @('PalSchema', 'UE4SSExperimentalPW') `
        -Actual $dependencies `
        -Label 'dependency'

    $actualRules = @(
        $candidateInfo.InstallRule | ForEach-Object {
            $targets = @($_.Targets | ForEach-Object { [string]$_ }) -join ','
            "$($_.Type):$targets"
        }
    )
    Assert-FileSet `
        -Expected @('Lua:./Scripts', 'Paks:./Paks/', 'PalSchema:./PalSchema/') `
        -Actual $actualRules `
        -Label 'install_rule'
}

foreach ($requiredPath in @(
    'Info.json',
    'README_KO.txt',
    'thumbnail.png',
    'Scripts/main.lua',
    "Paks/$expectedPakName"
)) {
    if (-not (Test-Path -LiteralPath (Join-Path $candidateRoot $requiredPath) -PathType Leaf)) {
        Add-Failure "required package file is missing: $requiredPath"
    }
}
if ($failures.Count -eq $metadataFailureCount) {
    Write-Output "RELEASE_CHECK PASS metadata version=$expectedVersion package=$expectedPackageName"
}

$candidateScripts = Join-Path $candidateRoot 'Scripts'
$actualLuaFiles = Get-RelativeFiles -Root $candidateScripts -Filter '*.lua'
if ($sourceMode) {
    $sourceTestFiles = @($actualLuaFiles | Where-Object { $_ -like 'tests/*' })
    Assert-FileSet -Expected $expectedTestFiles -Actual $sourceTestFiles -Label 'source_test'
    $actualLuaFiles = @($actualLuaFiles | Where-Object { $_ -notlike 'tests/*' })
    Write-Output "RELEASE_CHECK PASS development_source_exclusion path=Scripts/tests files=$($sourceTestFiles.Count)"
}
Assert-FileSet -Expected $expectedRuntimeFiles -Actual $actualLuaFiles -Label 'runtime_lua'

$developmentPatterns = @(
    '(^|/)(Archive|Assets|Tools|tests|TestResults|\.zsf-test|\.git)(/|$)',
    '(^|/)(AGENTS\.md|HANDOFF\.md|RECOVERY_PLAN\.md|TEST_MATRIX\.md|\.gitignore)$',
    '\.(bak|tmp|log|pdb|ilk|obj|pyc|csproj|sln)$',
    '(^|/)__pycache__(/|$)'
)
if (-not $sourceMode) {
    $candidateRelativeFiles = Get-RelativeFiles $candidateRoot
    foreach ($relativePath in $candidateRelativeFiles) {
        foreach ($pattern in $developmentPatterns) {
            if ($relativePath -match $pattern) {
                Add-Failure "development-only release artifact: $relativePath"
                break
            }
        }
    }
    $allowedTopLevel = @(
        '.workshop.json', 'Info.json', 'Paks', 'PalSchema',
        'README_KO.txt', 'Scripts', 'thumbnail.png'
    )
    $actualTopLevel = @(
        Get-ChildItem -LiteralPath $candidateRoot -Force |
            ForEach-Object { $_.Name }
    )
    foreach ($entry in $actualTopLevel) {
        if ($entry -notin $allowedTopLevel) {
            Add-Failure "unexpected release-root entry: $entry"
        }
    }
} else {
    Write-Output 'RELEASE_CHECK PASS development_artifact_policy mode=source_projection staging_roots_are_strict'
}

$archivePak = Join-Path $archiveRoot "Paks\$expectedPakName"
$candidatePakRoot = Join-Path $candidateRoot 'Paks'
$candidatePaks = @(
    Get-ChildItem -LiteralPath $candidatePakRoot -File -Filter '*.pak' -ErrorAction SilentlyContinue
)
if ($candidatePaks.Count -ne 1 -or $candidatePaks[0].Name -ne $expectedPakName) {
    Add-Failure "Paks must contain exactly $expectedPakName"
} else {
    Assert-HashMatches -ExpectedPath $archivePak -ActualPath $candidatePaks[0].FullName -Label 'approved Pak'
}

$candidatePalSchema = Join-Path $candidateRoot 'PalSchema'
$archivePalSchema = Join-Path $archiveRoot 'PalSchema'
Assert-TreeMatches `
    -ExpectedRoot $archivePalSchema `
    -ActualRoot $candidatePalSchema `
    -Label 'PalSchema' `
    -ExpectedFiles $expectedPalSchemaFiles
foreach ($relativePath in $expectedPalSchemaFiles) {
    Read-Json `
        -Path (Join-Path $candidatePalSchema $relativePath) `
        -Label "PalSchema/$relativePath" | Out-Null
}

$partnerSkill = Read-Json `
    -Path (Join-Path $candidatePalSchema 'raw\partner_skill.json') `
    -Label 'partner_skill.json'
if ($null -ne $partnerSkill) {
    $partnerRow = $partnerSkill.DT_PartnerSkill.ZoeSupportFire
    if ($partnerRow.EffectTime -ne 0 -or $partnerRow.CoolDownTime -ne 0) {
        Add-Failure 'partner-skill duration and cooldown must both be zero'
    }
    if ($partnerRow.ActiveCost -ne 0 -or $partnerRow.IdleCost -ne 0) {
        Add-Failure 'partner-skill active and idle costs must both be zero'
    }
    if ($partnerRow.IsToggleKey -ne $true) {
        Add-Failure 'partner skill must use the native toggle-key behavior'
    }
    if ($partnerRow.TriggerType -ne
        'EPalPartnerSkillTriggerType::PlayerTrigger') {
        Add-Failure 'partner skill must remain a native player-trigger skill'
    }
}

$humanParameter = Read-Json `
    -Path (Join-Path $candidatePalSchema 'raw\human_parameter.json') `
    -Label 'human_parameter.json'
if ($null -ne $humanParameter) {
    foreach ($tableName in @('DT_PalHumanParameter_Common', 'DT_PalHumanParameter')) {
        $row = $humanParameter.$tableName.GrassBoss
        if ($row.OverridePartnerSkillNameTextID -ne 'PARTNERSKILL_ZoeSupportFire' -or
            $row.OverridePartnerSkillDescTextID -ne 'PAL_FIRST_SPAWN_DESC_ZoeSupportFire') {
            Add-Failure "$tableName does not use ZoeSupportFire text IDs"
        }
    }
}

$partnerText = Read-Json `
    -Path (Join-Path $candidatePalSchema 'raw\partner_skill_text.json') `
    -Label 'partner_skill_text.json'
if ($null -ne $partnerText -and
    $partnerText.DT_SkillNameText_Common.PARTNERSKILL_ZoeSupportFire.TextData -ne
        'Helicopter Ride') {
    Add-Failure 'raw English partner-skill name is stale'
}
$expectedKoreanName = -join @(
    [char]0xD5EC,
    [char]0xAE30,
    ' ',
    [char]0xD0D1,
    [char]0xC2B9
)
if ($null -ne $partnerText -and
    $partnerText.DT_SkillNameText.PARTNERSKILL_ZoeSupportFire.TextData -ne
        $expectedKoreanName) {
    Add-Failure 'raw Korean partner-skill name is stale'
}
$globalText = Read-Json `
    -Path (Join-Path $candidatePalSchema 'translations\global\zoe_support_fire.json') `
    -Label 'global translation'
if ($null -ne $globalText -and
    $globalText.DT_SkillNameText_Common.PARTNERSKILL_ZoeSupportFire -ne
        'Helicopter Ride') {
    Add-Failure 'global partner-skill name is stale'
}
$koreanText = Read-Json `
    -Path (Join-Path $candidatePalSchema 'translations\ko\zoe_support_fire.json') `
    -Label 'Korean translation'
if ($null -ne $koreanText -and
    $koreanText.DT_SkillNameText_Common.PARTNERSKILL_ZoeSupportFire -ne
        $expectedKoreanName) {
    Add-Failure 'Korean translated partner-skill name is stale'
}
$expectedKoreanAim = -join @(
    [char]0xAE30, [char]0xAD00, [char]0xCD1D, ' ', [char]0xC0AC, [char]0xACA9
)
$expectedKoreanDesc = -join @(
    [char]0xBB34, [char]0xC7A5, ' ', [char]0xD5EC, [char]0xB9AC,
    [char]0xCF65, [char]0xD130, [char]0xB97C, ' ', [char]0xC18C,
    [char]0xD658, [char]0xD558, [char]0xC5EC, ' ', [char]0xD0D1,
    [char]0xC2B9, [char]0xD55C, [char]0xB2E4, '.'
)
if ($null -ne $partnerText -and
    ($partnerText.DT_SkillNameText_Common.ACTION_SKILL_ZoeHelicopterMachineGun.TextData -ne
        'Machine Gun Fire' -or
     $partnerText.DT_SkillNameText.ACTION_SKILL_ZoeHelicopterMachineGun.TextData -ne
        $expectedKoreanAim -or
     $partnerText.DT_PalFirstActivatedInfoText_Common.PAL_FIRST_SPAWN_DESC_ZoeSupportFire.TextData -ne
        'Summons and boards an armed helicopter.' -or
     $partnerText.DT_PalFirstActivatedInfoText.PAL_FIRST_SPAWN_DESC_ZoeSupportFire.TextData -ne
        $expectedKoreanDesc)) {
    Add-Failure 'raw helicopter detail text is stale'
}
if ($null -ne $globalText -and
    ($globalText.DT_SkillNameText_Common.ACTION_SKILL_ZoeHelicopterMachineGun -ne
        'Machine Gun Fire' -or
     $globalText.DT_PalFirstActivatedInfoText.PAL_FIRST_SPAWN_DESC_ZoeSupportFire -ne
        'Summons and boards an armed helicopter.')) {
    Add-Failure 'global helicopter detail text is stale'
}
if ($null -ne $koreanText -and
    ($koreanText.DT_SkillNameText_Common.ACTION_SKILL_ZoeHelicopterMachineGun -ne
        $expectedKoreanAim -or
     $koreanText.DT_PalFirstActivatedInfoText.PAL_FIRST_SPAWN_DESC_ZoeSupportFire -ne
        $expectedKoreanDesc)) {
    Add-Failure 'Korean helicopter detail text is stale'
}

$modsRoot = Split-Path -Parent (Split-Path -Parent $sourceRoot)
$repak = Join-Path $modsRoot 'Tools\repak\repak.exe'
if (-not (Test-Path -LiteralPath $repak -PathType Leaf)) {
    Add-Failure "repak is required for Pak entry verification: $repak"
} elseif ($candidatePaks.Count -eq 1) {
    $actualPakEntries = @(& $repak list $candidatePaks[0].FullName | Sort-Object)
    if ($LASTEXITCODE -ne 0) {
        Add-Failure "repak list exited with $LASTEXITCODE"
    } else {
        Assert-FileSet -Expected $expectedPakEntries -Actual $actualPakEntries -Label 'Pak_entry'
    }
}

$readmePath = Join-Path $candidateRoot 'README_KO.txt'
if (Test-Path -LiteralPath $readmePath -PathType Leaf) {
    $readme = Get-Content -LiteralPath $readmePath -Raw -Encoding utf8
    foreach ($staleText in @(
        '0.2.5',
        'zsf_capabilities',
        ((-join @([char]0xBB34, [char]0xC7A5, [char]0xD5EC, [char]0xAE30, ' ', [char]0xD638, [char]0xCD9C))),
        ((-join @('28', [char]0xCD08))),
        ((-join @('75', [char]0xCD08)))
    )) {
        if ($readme.Contains($staleText)) {
            Add-Failure "README contains stale release text: $staleText"
        }
    }
    foreach ($requiredText in @(
        'zsf.status', 'zsf.reset', 'zsf.dumpcaps',
        'ZSF_LUA54_LUAC', 'ZSF_LUA54_LUA'
    )) {
        if (-not $readme.Contains($requiredText)) {
            Add-Failure "README is missing required P0 text: $requiredText"
        }
    }
}

$thumbnailPath = Join-Path $candidateRoot 'thumbnail.png'
if (Test-Path -LiteralPath $thumbnailPath -PathType Leaf) {
    $baselineThumbnailBlob = git -C $sourceRoot rev-parse 'prototype-0.2.6:thumbnail.png'
    $candidateThumbnailBlob = git -C $sourceRoot hash-object $thumbnailPath
    if ($LASTEXITCODE -ne 0 -or $baselineThumbnailBlob -ne $candidateThumbnailBlob) {
        Add-Failure 'thumbnail.png differs from the prototype baseline'
    } else {
        Write-Output "RELEASE_CHECK PASS thumbnail_blob=$candidateThumbnailBlob"
    }
}

if ($CheckDeployedCopies) {
    $gameRoot = Split-Path -Parent $modsRoot
    $steamAppsRoot = Split-Path -Parent (Split-Path -Parent $gameRoot)
    $workshopRoot = Join-Path $steamAppsRoot 'workshop\content\1623730\3774098973'
    $activeLuaRoot = Join-Path $modsRoot 'NativeMods\UE4SS\Mods\ZoeSupportFire'
    $activePalSchema = Join-Path $modsRoot 'NativeMods\UE4SS\Mods\PalSchema\mods\ZoeSupportFire'
    $activePak = Join-Path $gameRoot "Pal\Content\Paks\$expectedPakName"

    Assert-TreeMatches `
        -ExpectedRoot $candidateScripts `
        -ActualRoot (Join-Path $activeLuaRoot 'Scripts') `
        -Label 'active runtime Lua' `
        -ExpectedFiles $expectedRuntimeFiles
    Assert-TreeMatches `
        -ExpectedRoot $candidateScripts `
        -ActualRoot (Join-Path $workshopRoot 'Scripts') `
        -Label 'Workshop runtime Lua' `
        -ExpectedFiles $expectedRuntimeFiles
    if ($candidatePaks.Count -eq 1) {
        Assert-HashMatches -ExpectedPath $candidatePaks[0].FullName -ActualPath $activePak -Label 'active Pak'
        Assert-HashMatches `
            -ExpectedPath $candidatePaks[0].FullName `
            -ActualPath (Join-Path $workshopRoot "Paks\$expectedPakName") `
            -Label 'Workshop Pak'
    }
    Assert-TreeMatches `
        -ExpectedRoot $candidatePalSchema `
        -ActualRoot $activePalSchema `
        -Label 'active PalSchema' `
        -ExpectedFiles $expectedPalSchemaFiles
    Assert-TreeMatches `
        -ExpectedRoot $candidatePalSchema `
        -ActualRoot (Join-Path $workshopRoot 'PalSchema') `
        -Label 'Workshop PalSchema' `
        -ExpectedFiles $expectedPalSchemaFiles
    Write-Output 'RELEASE_CHECK deployment_comparison=enabled'
} else {
    Write-Output 'RELEASE_CHECK deployment_comparison=skipped reason=not_requested'
}

if ($failures.Count -gt 0) {
    Write-Output "RELEASE_AUDIT FAIL version=$expectedVersion failures=$($failures.Count)"
    exit 1
}

$pakHash = Get-Sha256 (Join-Path $candidatePakRoot $expectedPakName)
Write-Output "RELEASE_AUDIT PASS version=$expectedVersion package=$expectedPackageName"
Write-Output "RELEASE_AUDIT Pak_SHA256=$pakHash entries=$($expectedPakEntries.Count)"
Write-Output "RELEASE_AUDIT PalSchema_files=$($expectedPalSchemaFiles.Count) runtime_lua_files=$($expectedRuntimeFiles.Count)"
exit 0
