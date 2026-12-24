[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
. (Join-Path $PSScriptRoot 'UE4SSLoadOrder.ps1')

function Assert-Sequence {
    param([string[]]$Actual, [string[]]$Expected, [string]$Reason)
    if (($Actual -join "`n") -cne ($Expected -join "`n")) {
        throw $Reason
    }
}

$marker = '; Built-in keybinds, do not move up!'
$broken = @(
    'CheatManagerEnablerMod : 0',
    'LineTraceMod : 0',
    '',
    'OtherDisabled : 0',
    'PalSchema : 1',
    'OtherEnabled : 1',
    'ZoeSupportFire : 1',
    $marker,
    'Keybinds : 1',
    'BPML_GenericFunctions : 1',
    'BPModLoaderMod : 1',
    'ZoeSupportFire : 1',
    '; keep this tail comment',
    'TailMod : 0'
)
$expected = @(
    'CheatManagerEnablerMod : 0',
    'LineTraceMod : 0',
    'BPML_GenericFunctions : 1',
    'BPModLoaderMod : 1',
    '',
    'OtherDisabled : 0',
    'PalSchema : 1',
    'OtherEnabled : 1',
    'ZoeSupportFire : 1',
    $marker,
    'Keybinds : 1',
    '; keep this tail comment',
    'TailMod : 0'
)
$normalized = @(Get-ZoeUE4SSLoadOrder -Lines $broken)
Assert-Sequence $normalized $expected 'Broken deployed tail was not repaired without changing other mods.'
Assert-Sequence @(Get-ZoeUE4SSLoadOrder -Lines $normalized) $expected 'Normalization must be idempotent.'

$stock = @('LineTraceMod : 0', 'BPML_GenericFunctions : 1', 'BPModLoaderMod : 1', '', $marker, 'Keybinds : 1')
Assert-Sequence @(Get-ZoeUE4SSLoadOrder -Lines $stock) @(
    'LineTraceMod : 0', 'BPML_GenericFunctions : 1', 'BPModLoaderMod : 1', '',
    'ZoeSupportFire : 1', $marker, 'Keybinds : 1'
) 'Stock loader header or Keybinds tail moved.'

Assert-Sequence @(Get-ZoeUE4SSLoadOrder -Lines @('Other : 0', 'Keybinds : 1')) @(
    'BPML_GenericFunctions : 1', 'BPModLoaderMod : 1', 'Other : 0', 'ZoeSupportFire : 1', 'Keybinds : 1'
) 'Markerless Keybinds fallback failed.'
Assert-Sequence @(Get-ZoeUE4SSLoadOrder -Lines @('Other : 0')) @(
    'BPML_GenericFunctions : 1', 'BPModLoaderMod : 1', 'Other : 0', 'ZoeSupportFire : 1'
) 'Markerless list fallback failed.'
Assert-Sequence @(Get-ZoeUE4SSLoadOrder -Lines @()) @(
    'BPML_GenericFunctions : 1', 'BPModLoaderMod : 1', 'ZoeSupportFire : 1'
) 'Empty list fallback failed.'

# Model the observed game refresh boundary. Its native implementation is not
# available here, so this checks only that a rebuilt user section cannot keep
# a second Zoe in the preserved Keybinds tail. Real launch validation is separate.
$tailIndex = [Array]::IndexOf($normalized, $marker)
$tail = @($normalized[$tailIndex..($normalized.Count - 1)])
$refreshed = @('BPML_GenericFunctions : 1', 'BPModLoaderMod : 1', 'PalSchema : 1', 'ZoeSupportFire : 1') + $tail
if (@($refreshed | Where-Object { $_ -match '^ZoeSupportFire\s*:' }).Count -ne 1) {
    throw 'Managed-list refresh retained a second Zoe in the tail.'
}
Write-Output 'UE4SS_LOAD_ORDER_TEST PASS duplicate_tail=true stock_header=true unrelated_preserved=true idempotent=true fallbacks=true'
