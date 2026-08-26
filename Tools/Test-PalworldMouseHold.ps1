[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$target = Join-Path $PSScriptRoot 'Invoke-PalworldMouseHold.ps1'
if (-not (Test-Path -LiteralPath $target -PathType Leaf)) {
    throw "Test target is missing: $target"
}

$source = [IO.File]::ReadAllText($target)
$tokens = $null
$parseErrors = $null
$ast = [Management.Automation.Language.Parser]::ParseFile(
    $target,
    [ref]$tokens,
    [ref]$parseErrors
)

$tests = 0

function Assert-True {
    param(
        [Parameter(Mandatory = $true)]
        [bool]$Condition,

        [Parameter(Mandatory = $true)]
        [string]$Message
    )

    $script:tests++
    if (-not $Condition) {
        throw $Message
    }
}

function Assert-ParameterValidationFailure {
    param(
        [Parameter(Mandatory = $true)]
        [int]$Duration
    )

    $script:tests++
    try {
        & $target -DurationMilliseconds $Duration -WhatIf | Out-Null
    }
    catch {
        if (
            $_.Exception.GetType().FullName -eq
            'System.Management.Automation.ParameterBindingValidationException'
        ) {
            return
        }
        throw (
            'Duration {0} failed for the wrong reason: {1}' -f
            $Duration,
            $_.Exception.Message
        )
    }

    throw "Duration $Duration was not rejected by parameter validation."
}

Assert-True ($parseErrors.Count -eq 0) (
    'PowerShell parse errors: {0}' -f
    (($parseErrors | ForEach-Object Message) -join '; ')
)
Assert-True ($null -ne $ast.ParamBlock) 'The script has no parameter block.'
Assert-True (
    $source -match '(?s)ValidateRange\s*\(\s*50\s*,\s*5000\s*\).*?DurationMilliseconds'
) 'DurationMilliseconds is not constrained to 50..5000 ms.'
Assert-True (
    $source.Contains(
        'E:\SteamLibrary\steamapps\common\Palworld\Pal\Binaries\Win64\Palworld-Win64-Shipping.exe'
    )
) 'The default executable path is not the expected Palworld shipping binary.'
Assert-True (
    $source -match "Get-Process\s+-Name\s+'Palworld-Win64-Shipping'"
) 'The tool does not resolve the exact Palworld shipping process name.'
Assert-True (
    $source -match '\$processes\.Count\s+-ne\s+1'
) 'The tool does not require exactly one matching process.'
Assert-True (
    $source -match '\[StringComparison\]::OrdinalIgnoreCase'
) 'Executable-path comparison is not case-insensitive and exact.'
Assert-True (
    $source -match 'GetWindowThreadProcessId'
) 'The main window is not tied back to the verified process ID.'
Assert-True (
    $source -match '(?s)GetForegroundWindow\s*\(\s*\).*?foregroundWindow\s+-ne\s+\$windowHandle'
) 'The foreground-window fail-closed check is missing.'
Assert-True (
    $source -notmatch 'SetForegroundWindow|SwitchToThisWindow|AppActivate'
) 'The tool must not activate or foreground another application.'

$shouldProcessIndex = $source.IndexOf('$PSCmdlet.ShouldProcess(', [StringComparison]::Ordinal)
Assert-True ($shouldProcessIndex -ge 0) 'The WhatIf/ShouldProcess gate is missing.'
$leftDownCallIndex = $source.IndexOf(
    '[ZsfPalworldMouseInput]::MOUSEEVENTF_LEFTDOWN',
    $shouldProcessIndex,
    [StringComparison]::Ordinal
)
Assert-True ($leftDownCallIndex -gt $shouldProcessIndex) (
    'Left-button down is not guarded by WhatIf/ShouldProcess.'
)
Assert-True (
    $source -match '(?s)try\s*\{.*?MOUSEEVENTF_LEFTDOWN.*?\}\s*finally\s*\{.*?MOUSEEVENTF_LEFTUP.*?\}'
) 'Left-button up is not guaranteed by a finally block.'

Assert-ParameterValidationFailure -Duration 49
Assert-ParameterValidationFailure -Duration 5001

Write-Output (
    'PALWORLD_MOUSE_HOLD_TEST PASS tests={0} powershell={1}' -f
    $tests,
    $PSVersionTable.PSVersion
)
