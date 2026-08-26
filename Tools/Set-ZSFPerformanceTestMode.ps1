[CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Medium')]
param(
    [Parameter(Mandatory = $true, Position = 0)]
    [ValidateSet('Status', 'Combat', 'Helicopter', 'Off')]
    [string]$Mode,

    [string]$ModsFile =
        'E:\SteamLibrary\steamapps\common\Palworld\Mods\NativeMods\UE4SS\Mods\mods.txt',

    [ValidateSet('Object', 'Json')]
    [string]$OutputFormat = 'Object',

    # 공개 기본값은 실제 Palworld 실행 파일만 검사한다. 이 매개 변수는
    # 이름이 다른 게임 빌드와 격리된 자체 테스트를 지원하기 위한 것이다.
    [string[]]$PalworldProcessNames = @(
        'Palworld-Win64-Shipping',
        'Palworld'
    )
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$targetKeys = @(
    'PalworldRuntimeInspector',
    'BossRaidTestRoom',
    'ZoeHelicopterTestField'
)

$modeValues = @{
    Combat = [ordered]@{
        PalworldRuntimeInspector = 1
        BossRaidTestRoom = 1
        ZoeHelicopterTestField = 0
    }
    Helicopter = [ordered]@{
        PalworldRuntimeInspector = 1
        BossRaidTestRoom = 0
        ZoeHelicopterTestField = 1
    }
    Off = [ordered]@{
        PalworldRuntimeInspector = 0
        BossRaidTestRoom = 0
        ZoeHelicopterTestField = 0
    }
}

function Write-ZSFResult {
    param(
        [Parameter(Mandatory = $true)]
        [psobject]$Value
    )

    if ($OutputFormat -eq 'Json') {
        $Value | ConvertTo-Json -Depth 8
    }
    else {
        $Value
    }
}

function Get-ZSFTextFile {
    param(
        [Parameter(Mandatory = $true)]
        [string]$LiteralPath
    )

    $bytes = [IO.File]::ReadAllBytes($LiteralPath)
    $offset = 0
    $encoding = $null
    $encodingName = $null

    if (
        $bytes.Length -ge 3 -and
        $bytes[0] -eq 0xEF -and
        $bytes[1] -eq 0xBB -and
        $bytes[2] -eq 0xBF
    ) {
        $encoding = New-Object Text.UTF8Encoding($true, $true)
        $encodingName = 'utf8-bom'
        $offset = 3
    }
    elseif (
        $bytes.Length -ge 2 -and
        $bytes[0] -eq 0xFF -and
        $bytes[1] -eq 0xFE
    ) {
        $encoding = New-Object Text.UnicodeEncoding($false, $true, $true)
        $encodingName = 'utf16-le'
        $offset = 2
    }
    elseif (
        $bytes.Length -ge 2 -and
        $bytes[0] -eq 0xFE -and
        $bytes[1] -eq 0xFF
    ) {
        $encoding = New-Object Text.UnicodeEncoding($true, $true, $true)
        $encodingName = 'utf16-be'
        $offset = 2
    }
    else {
        $encoding = New-Object Text.UTF8Encoding($false, $true)
        $encodingName = 'utf8'
    }

    try {
        $text = $encoding.GetString($bytes, $offset, $bytes.Length - $offset)
    }
    catch [Text.DecoderFallbackException] {
        # UE4SS의 오래된 ANSI mods.txt도 읽을 수 있게 한다. BOM 없는 정상
        # UTF-8 파일은 위의 엄격한 디코더를 그대로 사용한다.
        $encoding = [Text.Encoding]::Default
        $encodingName = 'system-default'
        $offset = 0
        $text = $encoding.GetString($bytes)
    }

    [pscustomobject]@{
        Text = $text
        Encoding = $encoding
        EncodingName = $encodingName
    }
}

function Get-ZSFNewLine {
    param(
        [AllowEmptyString()]
        [string]$Text
    )

    $match = [Text.RegularExpressions.Regex]::Match($Text, '\r\n|\n|\r')
    if ($match.Success) {
        return $match.Value
    }

    return [Environment]::NewLine
}

function Get-ZSFSettingState {
    param(
        [AllowEmptyString()]
        [string]$Text
    )

    $values = [ordered]@{}
    $counts = [ordered]@{}
    foreach ($key in $targetKeys) {
        $values[$key] = $null
        $counts[$key] = 0
    }

    $keyPattern = ($targetKeys | ForEach-Object {
        [Text.RegularExpressions.Regex]::Escape($_)
    }) -join '|'
    $settingPattern =
        '^(?<prefix>\s*(?<key>{0})\s*:\s*)(?<value>[^#;]*?)(?<suffix>\s*(?:[#;].*)?)$' -f $keyPattern

    foreach ($match in [Text.RegularExpressions.Regex]::Matches(
        $Text,
        '^[^\r\n]*(?:\r\n|\n|\r|$)',
        [Text.RegularExpressions.RegexOptions]::Multiline
    )) {
        if ($match.Length -eq 0) {
            continue
        }

        $content = [Text.RegularExpressions.Regex]::Replace(
            $match.Value,
            '(?:\r\n|\n|\r)$',
            ''
        )
        $setting = [Text.RegularExpressions.Regex]::Match(
            $content,
            $settingPattern,
            [Text.RegularExpressions.RegexOptions]::IgnoreCase
        )
        if (-not $setting.Success) {
            continue
        }

        $matchedKey = $setting.Groups['key'].Value
        $canonicalKey = $targetKeys |
            Where-Object { $_ -ieq $matchedKey } |
            Select-Object -First 1
        $counts[$canonicalKey] = [int]$counts[$canonicalKey] + 1
        if ($counts[$canonicalKey] -eq 1) {
            $rawValue = $setting.Groups['value'].Value.Trim()
            if ($rawValue -match '^[01]$') {
                $values[$canonicalKey] = [int]$rawValue
            }
            else {
                $values[$canonicalKey] = $rawValue
            }
        }
    }

    [pscustomobject]@{
        Values = [pscustomobject]$values
        Counts = [pscustomobject]$counts
    }
}

function Get-ZSFDetectedMode {
    param(
        [Parameter(Mandatory = $true)]
        [psobject]$Values
    )

    foreach ($candidate in @('Combat', 'Helicopter', 'Off')) {
        $matches = $true
        foreach ($key in $targetKeys) {
            if ($Values.$key -ne $modeValues[$candidate][$key]) {
                $matches = $false
                break
            }
        }
        if ($matches) {
            return $candidate
        }
    }

    return 'Custom'
}

function Get-ZSFRunningProcesses {
    $wantedNames = @($PalworldProcessNames | Where-Object {
        -not [string]::IsNullOrWhiteSpace($_)
    })
    if ($wantedNames.Count -eq 0) {
        return @()
    }

    return @(
        Get-Process -ErrorAction SilentlyContinue |
            Where-Object {
                $processName = $_.ProcessName
                @($wantedNames | Where-Object {
                    $_ -ieq $processName
                }).Count -gt 0
            } |
            Sort-Object -Property Id |
            ForEach-Object {
                [pscustomobject]@{
                    Name = $_.ProcessName
                    Id = $_.Id
                }
            }
    )
}

function Set-ZSFModeText {
    param(
        [AllowEmptyString()]
        [string]$Text,

        [Parameter(Mandatory = $true)]
        [System.Collections.IDictionary]$DesiredValues
    )

    $keyPattern = ($targetKeys | ForEach-Object {
        [Text.RegularExpressions.Regex]::Escape($_)
    }) -join '|'
    $settingPattern =
        '^(?<prefix>\s*(?<key>{0})\s*:\s*)(?<value>[^#;]*?)(?<suffix>\s*(?:[#;].*)?)$' -f $keyPattern
    $seen = @{}
    $builder = New-Object Text.StringBuilder
    $originalEndsWithNewLine = $Text -match '(?:\r\n|\n|\r)$'
    $newLine = Get-ZSFNewLine -Text $Text

    foreach ($match in [Text.RegularExpressions.Regex]::Matches(
        $Text,
        '^[^\r\n]*(?:\r\n|\n|\r|$)',
        [Text.RegularExpressions.RegexOptions]::Multiline
    )) {
        if ($match.Length -eq 0) {
            continue
        }

        $wholeLine = $match.Value
        $terminatorMatch = [Text.RegularExpressions.Regex]::Match(
            $wholeLine,
            '(?:\r\n|\n|\r)$'
        )
        $terminator = if ($terminatorMatch.Success) {
            $terminatorMatch.Value
        }
        else {
            ''
        }
        $content = if ($terminator.Length -gt 0) {
            $wholeLine.Substring(0, $wholeLine.Length - $terminator.Length)
        }
        else {
            $wholeLine
        }

        $setting = [Text.RegularExpressions.Regex]::Match(
            $content,
            $settingPattern,
            [Text.RegularExpressions.RegexOptions]::IgnoreCase
        )
        if (-not $setting.Success) {
            [void]$builder.Append($wholeLine)
            continue
        }

        $matchedKey = $setting.Groups['key'].Value
        $canonicalKey = $targetKeys |
            Where-Object { $_ -ieq $matchedKey } |
            Select-Object -First 1
        if ($seen.ContainsKey($canonicalKey)) {
            # 동일 대상 키의 두 번째 줄부터는 제거한다. 다른 설정과 독립된
            # 주석 줄은 건드리지 않는다.
            continue
        }

        $seen[$canonicalKey] = $true
        $updatedContent =
            $setting.Groups['prefix'].Value +
            [string]$DesiredValues[$canonicalKey] +
            $setting.Groups['suffix'].Value
        [void]$builder.Append($updatedContent)
        [void]$builder.Append($terminator)
    }

    $missingKeys = @($targetKeys | Where-Object {
        -not $seen.ContainsKey($_)
    })
    if ($missingKeys.Count -gt 0) {
        $current = $builder.ToString()
        if (
            $current.Length -gt 0 -and
            $current -notmatch '(?:\r\n|\n|\r)$'
        ) {
            [void]$builder.Append($newLine)
        }

        for ($index = 0; $index -lt $missingKeys.Count; $index++) {
            $key = $missingKeys[$index]
            [void]$builder.Append(('{0} : {1}' -f $key, $DesiredValues[$key]))
            if (
                $index -lt ($missingKeys.Count - 1) -or
                $originalEndsWithNewLine
            ) {
                [void]$builder.Append($newLine)
            }
        }
    }

    $updatedText = $builder.ToString()
    if (
        -not $originalEndsWithNewLine -and
        $updatedText -match '(?:\r\n|\n|\r)$'
    ) {
        $updatedText = [Text.RegularExpressions.Regex]::Replace(
            $updatedText,
            '(?:\r\n|\n|\r)$',
            ''
        )
    }

    return $updatedText
}

function New-ZSFBackupPath {
    param(
        [Parameter(Mandatory = $true)]
        [string]$LiteralPath
    )

    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss-fff'
    $candidate = '{0}.zsf-backup.{1}' -f $LiteralPath, $stamp
    $suffix = 0
    while (Test-Path -LiteralPath $candidate) {
        $suffix++
        $candidate = '{0}.zsf-backup.{1}-{2:D2}' -f $LiteralPath, $stamp, $suffix
    }

    return $candidate
}

$fullModsFile = [IO.Path]::GetFullPath($ModsFile)
if (-not (Test-Path -LiteralPath $fullModsFile -PathType Leaf)) {
    throw "UE4SS mods.txt was not found: $fullModsFile"
}

$fileInfo = Get-ZSFTextFile -LiteralPath $fullModsFile
$beforeState = Get-ZSFSettingState -Text $fileInfo.Text
$runningProcesses = @(Get-ZSFRunningProcesses)

if ($Mode -eq 'Status') {
    $detectedMode = Get-ZSFDetectedMode -Values $beforeState.Values
    Write-ZSFResult -Value ([pscustomobject][ordered]@{
        Operation = 'Status'
        Mode = $detectedMode
        RequestedMode = 'Status'
        ModsFile = $fullModsFile
        Values = $beforeState.Values
        Counts = $beforeState.Counts
        DuplicateKeys = @($targetKeys | Where-Object {
            $beforeState.Counts.$_ -gt 1
        })
        GameRunning = $runningProcesses.Count -gt 0
        RunningProcesses = $runningProcesses
        Encoding = $fileInfo.EncodingName
        Changed = $false
        BackupPath = $null
        WhatIf = $false
    })
    return
}

if ($runningProcesses.Count -gt 0) {
    $description = ($runningProcesses | ForEach-Object {
        '{0} (PID {1})' -f $_.Name, $_.Id
    }) -join ', '
    throw "Palworld is running; test mode was not changed: $description"
}

$desiredValues = $modeValues[$Mode]
$updatedText = Set-ZSFModeText -Text $fileInfo.Text -DesiredValues $desiredValues
$contentChanged = $updatedText -cne $fileInfo.Text
$backupPath = $null
$didApply = $false
$shouldApply = $PSCmdlet.ShouldProcess(
    $fullModsFile,
    "Back up mods.txt and switch ZSF performance test mode to $Mode"
)

if ($shouldApply) {
    $backupPath = New-ZSFBackupPath -LiteralPath $fullModsFile
    [IO.File]::Copy($fullModsFile, $backupPath, $false)

    if ($contentChanged) {
        $temporaryPath = '{0}.zsf-tmp.{1}.{2}' -f (
            $fullModsFile,
            $PID,
            [guid]::NewGuid().ToString('N')
        )
        try {
            [IO.File]::WriteAllText(
                $temporaryPath,
                $updatedText,
                $fileInfo.Encoding
            )
            Move-Item -LiteralPath $temporaryPath -Destination $fullModsFile -Force
        }
        finally {
            if (Test-Path -LiteralPath $temporaryPath) {
                Remove-Item -LiteralPath $temporaryPath -Force
            }
        }
    }
    $didApply = $true
}

$resultText = if ($didApply) {
    (Get-ZSFTextFile -LiteralPath $fullModsFile).Text
}
else {
    $updatedText
}
$afterState = Get-ZSFSettingState -Text $resultText

Write-ZSFResult -Value ([pscustomobject][ordered]@{
    Operation = if ($didApply) { 'SetMode' } else { 'Preview' }
    Mode = Get-ZSFDetectedMode -Values $afterState.Values
    RequestedMode = $Mode
    ModsFile = $fullModsFile
    Values = $afterState.Values
    Counts = $afterState.Counts
    DuplicateKeys = @($targetKeys | Where-Object {
        $afterState.Counts.$_ -gt 1
    })
    GameRunning = $false
    RunningProcesses = @()
    Encoding = $fileInfo.EncodingName
    Changed = $contentChanged
    Applied = $didApply
    BackupPath = $backupPath
    WhatIf = -not $shouldApply
})
