[CmdletBinding()]
param([string]$FixtureParent)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$toolsRoot = Split-Path -Parent $PSScriptRoot
$repoRoot = Split-Path -Parent $toolsRoot
$gate = Join-Path $toolsRoot 'Test-PartnerTextRoute.ps1'
if ([string]::IsNullOrWhiteSpace($FixtureParent)) {
    $FixtureParent = Join-Path $repoRoot 'Build\StartupRouteRewrite-20260912'
}
$fixtureRoot = Join-Path $FixtureParent ('TextRouteGate-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $fixtureRoot -Force | Out-Null
$utf8 = [Text.UTF8Encoding]::new($false)

function New-TextRouteFixture {
    param([string]$Name)
    $root = Join-Path $fixtureRoot $Name
    $stubs = @(
        'raw\human_parameter.json',
        'raw\partner_skill.json',
        'raw\partner_skill_icon.json',
        'raw\partner_skill_parameter.json',
        'raw\partner_skill_text.json'
    )
    foreach ($language in @('global', 'en', 'ja', 'ko', 'ru', 'zh-Hans')) {
        $stubs += "translations\$language\zoe_support_fire.json"
    }
    foreach ($relative in $stubs) {
        $path = Join-Path $root $relative
        New-Item -ItemType Directory -Path (Split-Path -Parent $path) -Force | Out-Null
        [IO.File]::WriteAllText($path, "{}`n", $utf8)
    }
    return $root
}

function Assert-TextRouteRejected {
    param([string]$Root, [string]$Reason)
    try { & $gate -PalSchemaRoot $Root | Out-Null }
    catch {
        if ($_.Exception.Message -notmatch $Reason) { throw }
        return
    }
    throw "Partner text route unsafe fixture accepted: $Root"
}

$valid = New-TextRouteFixture 'valid'
& $gate -PalSchemaRoot $valid | Out-Null

$oldRaw = '{"DT_SkillNameText_Common":{"PARTNERSKILL_ZoeSupportFire":{"TextData":"Helicopter Ride"}}}'
$old = New-TextRouteFixture 'old-raw-text'
[IO.File]::WriteAllText((Join-Path $old 'raw\partner_skill_text.json'), $oldRaw, $utf8)
Assert-TextRouteRejected $old 'must be an empty object'

$partner = New-TextRouteFixture 'old-partner-data'
[IO.File]::WriteAllText((Join-Path $partner 'raw\partner_skill.json'),
    '{"DT_PartnerSkill":{"ZoeSupportFire":{"DevName":"ZoeSupportFire"}}}', $utf8)
Assert-TextRouteRejected $partner 'must be an empty object'

$moved = New-TextRouteFixture 'moved-raw-data'
[IO.File]::WriteAllText((Join-Path $moved 'raw\other.json'),
    '{"DT_Other":{"Row":{"Enabled":true}}}', $utf8)
Assert-TextRouteRejected $moved 'must be an empty object'

$nested = New-TextRouteFixture 'nested-raw-jsonc'
$nestedDirectory = Join-Path $nested 'raw\nested'
New-Item -ItemType Directory -Path $nestedDirectory | Out-Null
[IO.File]::WriteAllText((Join-Path $nestedDirectory 'other.jsonc'), $oldRaw, $utf8)
Assert-TextRouteRejected $nested 'must be an empty object'

$missingRaw = New-TextRouteFixture 'missing-raw-stub'
Remove-Item -LiteralPath (Join-Path $missingRaw 'raw\human_parameter.json')
Assert-TextRouteRejected $missingRaw 'file missing'

$missingLanguage = New-TextRouteFixture 'missing-language-stub'
Remove-Item -LiteralPath (Join-Path $missingLanguage 'translations\ja\zoe_support_fire.json')
Assert-TextRouteRejected $missingLanguage 'file missing'

$translation = New-TextRouteFixture 'old-translation'
[IO.File]::WriteAllText((Join-Path $translation 'translations\ko\zoe_support_fire.json'),
    '{"DT_SkillNameText_Common":{"PARTNERSKILL_ZoeSupportFire":"Helicopter Ride"}}', $utf8)
Assert-TextRouteRejected $translation 'must be an empty object'

$movedTranslation = New-TextRouteFixture 'moved-translation-jsonc'
$translationDirectory = Join-Path $movedTranslation 'translations\en\nested'
New-Item -ItemType Directory -Path $translationDirectory | Out-Null
[IO.File]::WriteAllText((Join-Path $translationDirectory 'other.jsonc'),
    '{"DT_Other":{"Row":"Moved text"}}', $utf8)
Assert-TextRouteRejected $movedTranslation 'must be an empty object'

$arrayStub = New-TextRouteFixture 'array-stub'
[IO.File]::WriteAllText((Join-Path $arrayStub 'raw\partner_skill_text.json'), '[]', $utf8)
Assert-TextRouteRejected $arrayStub 'requires a JSON object'

$invalid = New-TextRouteFixture 'invalid-json'
[IO.File]::WriteAllText((Join-Path $invalid 'translations\ru\zoe_support_fire.json'), '{invalid}', $utf8)
Assert-TextRouteRejected $invalid 'invalid JSON'

$nullStub = New-TextRouteFixture 'null-stub'
[IO.File]::WriteAllText((Join-Path $nullStub 'translations\zh-Hans\zoe_support_fire.json'), 'null', $utf8)
Assert-TextRouteRejected $nullStub 'requires a JSON object'

Write-Output "PARTNER_TEXT_ROUTE_TEST PASS accepted=1 rejected=11 fixtures=$fixtureRoot"
