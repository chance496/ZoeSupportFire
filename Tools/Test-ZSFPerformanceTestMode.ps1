[CmdletBinding()]
param(
    [ValidateSet('Object', 'Json')]
    [string]$OutputFormat = 'Object',

    [switch]$KeepTemp
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$setter = Join-Path $PSScriptRoot 'Set-ZSFPerformanceTestMode.ps1'
if (-not (Test-Path -LiteralPath $setter -PathType Leaf)) {
    throw "Test target is missing: $setter"
}

$testRoot = Join-Path (
    [IO.Path]::GetTempPath()
) ('ZSF-PerformanceTestMode-{0}' -f [guid]::NewGuid().ToString('N'))
[void](New-Item -ItemType Directory -Path $testRoot)

$results = New-Object System.Collections.Generic.List[object]

function Add-TestResult {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Name,

        [Parameter(Mandatory = $true)]
        [scriptblock]$Test
    )

    $started = Get-Date
    try {
        & $Test
        $results.Add([pscustomobject][ordered]@{
            Name = $Name
            Passed = $true
            DurationMs = [math]::Round(
                ((Get-Date) - $started).TotalMilliseconds,
                1
            )
            Error = $null
        })
    }
    catch {
        $results.Add([pscustomobject][ordered]@{
            Name = $Name
            Passed = $false
            DurationMs = [math]::Round(
                ((Get-Date) - $started).TotalMilliseconds,
                1
            )
            Error = $_.Exception.Message
        })
    }
}

function Assert-True {
    param(
        [Parameter(Mandatory = $true)]
        [bool]$Condition,

        [Parameter(Mandatory = $true)]
        [string]$Message
    )

    if (-not $Condition) {
        throw $Message
    }
}

function Assert-Equal {
    param(
        $Actual,
        $Expected,
        [Parameter(Mandatory = $true)]
        [string]$Message
    )

    if ($Actual -cne $Expected) {
        throw ('{0} (expected={1}; actual={2})' -f (
            $Message,
            [string]$Expected,
            [string]$Actual
        ))
    }
}

function Invoke-Setter {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Mode,

        [Parameter(Mandatory = $true)]
        [string]$ModsFile,

        [string[]]$ProcessNames = @(
            '__ZSF_TEST_PROCESS_THAT_DOES_NOT_EXIST__'
        ),

        [switch]$WhatIf
    )

    $arguments = @{
        Mode = $Mode
        ModsFile = $ModsFile
        OutputFormat = 'Object'
        PalworldProcessNames = $ProcessNames
    }
    if ($WhatIf) {
        $arguments.WhatIf = $true
    }

    $output = @(& $setter @arguments)
    $objects = @($output | Where-Object {
        $_ -is [psobject] -and
        $_.PSObject.Properties.Name -contains 'Operation'
    })
    if ($objects.Count -ne 1) {
        throw "Setter returned $($objects.Count) result objects."
    }

    return $objects[0]
}

try {
    $preserveFile = Join-Path $testRoot 'preserve-mods.txt'
    $originalPreserveText = @'
# keep this comment
OtherMod : 1

PalworldRuntimeInspector : 0 ; keep inspector note
BossRaidTestRoom: 0
PalworldRuntimeInspector : 1 # duplicate target line
ZoeHelicopterTestField : 1
TailMod : 1
'@ -replace '\n', "`r`n"
    [IO.File]::WriteAllText(
        $preserveFile,
        $originalPreserveText,
        (New-Object Text.UTF8Encoding($false))
    )

    Add-TestResult -Name 'Combat preserves unrelated content and removes duplicates' -Test {
        $result = Invoke-Setter -Mode Combat -ModsFile $preserveFile
        Assert-Equal $result.Mode 'Combat' 'Combat mode was not detected'
        Assert-Equal $result.Values.PalworldRuntimeInspector 1 'Inspector value differs'
        Assert-Equal $result.Values.BossRaidTestRoom 1 'Boss room value differs'
        Assert-Equal $result.Values.ZoeHelicopterTestField 0 'Helicopter field value differs'
        Assert-Equal $result.Counts.PalworldRuntimeInspector 1 'Duplicate inspector key remains'
        Assert-True ($result.DuplicateKeys.Count -eq 0) 'Duplicate target keys were reported'

        $updated = [IO.File]::ReadAllText($preserveFile)
        Assert-True ($updated.Contains('# keep this comment')) 'Standalone comment changed'
        Assert-True ($updated.Contains('OtherMod : 1')) 'Unrelated setting changed'
        Assert-True ($updated.Contains('TailMod : 1')) 'Tail setting changed'
        Assert-True (
            $updated.Contains('PalworldRuntimeInspector : 1 ; keep inspector note')
        ) 'First inspector line formatting or inline comment changed'
        Assert-True (
            $updated.IndexOf('OtherMod : 1') -lt
            $updated.IndexOf('PalworldRuntimeInspector : 1')
        ) 'Unrelated line order changed'

        Assert-True (
            -not [string]::IsNullOrWhiteSpace([string]$result.BackupPath)
        ) 'Backup path was not returned'
        Assert-True (
            Test-Path -LiteralPath $result.BackupPath -PathType Leaf
        ) 'Backup file was not created'
        $backupText = [IO.File]::ReadAllText($result.BackupPath)
        Assert-Equal $backupText $originalPreserveText 'Backup is not byte-content equivalent'
    }

    Add-TestResult -Name 'Helicopter mode creates a new backup' -Test {
        $beforeBackups = @(
            Get-ChildItem -LiteralPath $testRoot -Filter 'preserve-mods.txt.zsf-backup.*'
        ).Count
        $result = Invoke-Setter -Mode Helicopter -ModsFile $preserveFile
        Assert-Equal $result.Mode 'Helicopter' 'Helicopter mode was not detected'
        Assert-Equal $result.Values.PalworldRuntimeInspector 1 'Inspector value differs'
        Assert-Equal $result.Values.BossRaidTestRoom 0 'Boss room value differs'
        Assert-Equal $result.Values.ZoeHelicopterTestField 1 'Test field value differs'
        $afterBackups = @(
            Get-ChildItem -LiteralPath $testRoot -Filter 'preserve-mods.txt.zsf-backup.*'
        ).Count
        Assert-Equal $afterBackups ($beforeBackups + 1) 'Unique backup was not added'
    }

    Add-TestResult -Name 'Off mode disables all three target mods' -Test {
        $result = Invoke-Setter -Mode Off -ModsFile $preserveFile
        Assert-Equal $result.Mode 'Off' 'Off mode was not detected'
        Assert-Equal $result.Values.PalworldRuntimeInspector 0 'Inspector was not disabled'
        Assert-Equal $result.Values.BossRaidTestRoom 0 'Boss room was not disabled'
        Assert-Equal $result.Values.ZoeHelicopterTestField 0 'Test field was not disabled'
    }

    Add-TestResult -Name 'Repeated mode still creates a timestamped backup' -Test {
        $beforeText = [IO.File]::ReadAllText($preserveFile)
        $beforeBackups = @(
            Get-ChildItem -LiteralPath $testRoot -Filter 'preserve-mods.txt.zsf-backup.*'
        ).Count
        $result = Invoke-Setter -Mode Off -ModsFile $preserveFile
        Assert-True (-not $result.Changed) 'Repeated Off mode unexpectedly changed text'
        Assert-True $result.Applied 'Repeated Off mode was not applied'
        $afterBackups = @(
            Get-ChildItem -LiteralPath $testRoot -Filter 'preserve-mods.txt.zsf-backup.*'
        ).Count
        Assert-Equal $afterBackups ($beforeBackups + 1) 'No-op invocation did not add a backup'
        Assert-Equal ([IO.File]::ReadAllText($preserveFile)) $beforeText 'No-op invocation changed text'
    }

    $upsertFile = Join-Path $testRoot 'upsert-mods.txt'
    $upsertOriginal = "# untouched`nUnrelatedBefore : 1`nUnrelatedAfter : 0`n"
    [IO.File]::WriteAllText(
        $upsertFile,
        $upsertOriginal,
        (New-Object Text.UTF8Encoding($false))
    )

    Add-TestResult -Name 'Missing target keys are appended once' -Test {
        $result = Invoke-Setter -Mode Combat -ModsFile $upsertFile
        foreach ($key in @(
            'PalworldRuntimeInspector',
            'BossRaidTestRoom',
            'ZoeHelicopterTestField'
        )) {
            Assert-Equal $result.Counts.$key 1 "Upsert count differs for $key"
        }
        $updated = [IO.File]::ReadAllText($upsertFile)
        Assert-True (
            $updated.StartsWith($upsertOriginal)
        ) 'Existing text was not preserved as a prefix'
        Assert-True (
            $updated.IndexOf('PalworldRuntimeInspector : 1') -lt
            $updated.IndexOf('BossRaidTestRoom : 1') -and
            $updated.IndexOf('BossRaidTestRoom : 1') -lt
            $updated.IndexOf('ZoeHelicopterTestField : 0')
        ) 'Appended key order differs'
    }

    Add-TestResult -Name 'Status is read-only and supports JSON' -Test {
        $beforeText = [IO.File]::ReadAllText($upsertFile)
        $beforeBackups = @(
            Get-ChildItem -LiteralPath $testRoot -Filter 'upsert-mods.txt.zsf-backup.*'
        ).Count
        $json = & $setter `
            -Mode Status `
            -ModsFile $upsertFile `
            -OutputFormat Json `
            -PalworldProcessNames '__ZSF_TEST_PROCESS_THAT_DOES_NOT_EXIST__'
        $result = $json | ConvertFrom-Json
        Assert-Equal $result.Operation 'Status' 'JSON status operation differs'
        Assert-Equal $result.Mode 'Combat' 'JSON status mode differs'
        Assert-Equal ([IO.File]::ReadAllText($upsertFile)) $beforeText 'Status changed the file'
        $afterBackups = @(
            Get-ChildItem -LiteralPath $testRoot -Filter 'upsert-mods.txt.zsf-backup.*'
        ).Count
        Assert-Equal $afterBackups $beforeBackups 'Status created a backup'
    }

    Add-TestResult -Name 'WhatIf previews without changing or backing up' -Test {
        $beforeText = [IO.File]::ReadAllText($upsertFile)
        $beforeBackups = @(
            Get-ChildItem -LiteralPath $testRoot -Filter 'upsert-mods.txt.zsf-backup.*'
        ).Count
        $result = Invoke-Setter -Mode Off -ModsFile $upsertFile -WhatIf
        Assert-Equal $result.Operation 'Preview' 'WhatIf operation differs'
        Assert-True $result.WhatIf 'WhatIf result flag was not set'
        Assert-Equal $result.Mode 'Off' 'WhatIf did not preview the requested mode'
        Assert-Equal ([IO.File]::ReadAllText($upsertFile)) $beforeText 'WhatIf changed the file'
        $afterBackups = @(
            Get-ChildItem -LiteralPath $testRoot -Filter 'upsert-mods.txt.zsf-backup.*'
        ).Count
        Assert-Equal $afterBackups $beforeBackups 'WhatIf created a backup'
    }

    Add-TestResult -Name 'Running process refusal happens before backup or write' -Test {
        $beforeText = [IO.File]::ReadAllText($upsertFile)
        $beforeBackups = @(
            Get-ChildItem -LiteralPath $testRoot -Filter 'upsert-mods.txt.zsf-backup.*'
        ).Count
        $currentProcessName = [Diagnostics.Process]::GetCurrentProcess().ProcessName
        $didThrow = $false
        try {
            & $setter `
                -Mode Off `
                -ModsFile $upsertFile `
                -PalworldProcessNames $currentProcessName `
                -OutputFormat Object | Out-Null
        }
        catch {
            $didThrow = $true
            Assert-True (
                $_.Exception.Message -like 'Palworld is running;*'
            ) 'Refusal error was not explicit'
        }
        Assert-True $didThrow 'A matching running process was not refused'
        Assert-Equal ([IO.File]::ReadAllText($upsertFile)) $beforeText 'Refusal changed the file'
        $afterBackups = @(
            Get-ChildItem -LiteralPath $testRoot -Filter 'upsert-mods.txt.zsf-backup.*'
        ).Count
        Assert-Equal $afterBackups $beforeBackups 'Refusal created a backup'
    }
}
finally {
    $resultArray = $results.ToArray()
    $failedCount = @($resultArray | Where-Object { -not $_.Passed }).Count
    $summary = [pscustomobject][ordered]@{
        Suite = 'ZSFPerformanceTestMode'
        Passed = $failedCount -eq 0
        PassedCount = @($resultArray | Where-Object { $_.Passed }).Count
        FailedCount = $failedCount
        Tests = $resultArray
        TempPath = if ($KeepTemp) { $testRoot } else { $null }
    }

    if ($OutputFormat -eq 'Json') {
        $summary | ConvertTo-Json -Depth 8
    }
    else {
        $summary
    }

    if (-not $KeepTemp -and (Test-Path -LiteralPath $testRoot)) {
        Remove-Item -LiteralPath $testRoot -Recurse -Force
    }

    if ($failedCount -gt 0) {
        exit 1
    }
}
