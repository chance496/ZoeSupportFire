[CmdletBinding()]
param(
    # UE4SS 로그. 생략하면 게임에 설치된 기본 경로를 쓴다.
    [string]$LogPath,

    [string]$GameRoot = 'E:\SteamLibrary\steamapps\common\Palworld',

    # 이 serial 이상만 본다. 구간을 나눠 잰 뒤 뒤쪽만 보고 싶을 때 쓴다.
    [int]$FromSerial = 0,

    # 이 serial 이하만 본다.
    [int]$ToSerial = [int]::MaxValue,

    # 윈도우별 상세 대신 합산만 낸다.
    [switch]$SummaryOnly,

    # 스코프 상위 몇 개를 낼지.
    [int]$Top = 12
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

if ([string]::IsNullOrWhiteSpace($LogPath)) {
    $LogPath = Join-Path $GameRoot 'Mods\NativeMods\UE4SS\UE4SS.log'
}
if (-not (Test-Path -LiteralPath $LogPath -PathType Leaf)) {
    throw "UE4SS log was not found: $LogPath"
}
$resolvedLog = (Resolve-Path -LiteralPath $LogPath).Path

# UE4SS 는 한 물리 줄에 여러 레코드를 이어 붙이고 그 사이에 자기 타임스탬프를
# 끼워 넣는다. 'ZSFPERF|' 부터 다음 '[' 직전까지가 레코드 하나다.
$content = [IO.File]::ReadAllText($resolvedLog)
$matches = [regex]::Matches($content, 'ZSFPERF\|[^\[\r\n]*')
if ($matches.Count -eq 0) {
    Write-Output "PERF_CP0_READ EMPTY log=$resolvedLog"
    Write-Output 'PERF_CP0_READ HINT profiler did not run; deploy with Deploy-PerformanceCP0.ps1 and play once'
    exit 2
}

function ConvertTo-Record {
    param([string]$Text)
    $fields = [ordered]@{}
    foreach ($pair in $Text.TrimEnd().Split('|')) {
        $split = $pair.IndexOf('=')
        if ($split -gt 0) {
            $fields[$pair.Substring(0, $split)] = $pair.Substring($split + 1)
        }
    }
    return $fields
}

$records = foreach ($match in $matches) { ConvertTo-Record $match.Value }

$armed = @($records | Where-Object { $_.Contains('event') -and $_['event'] -eq 'profiler_armed' })
foreach ($record in $armed) {
    Write-Output ("PERF_CP0_READ ARMED report_seconds={0} clock={1} gc_probe={2}" -f `
        $record['report_seconds'], $record['clock'], $record['gc_probe'])
}

# 윈도우 단위로 묶는다. serial 은 게임을 다시 켜면 1부터 다시 시작하므로
# window_begin 이 나올 때마다 새 윈도우를 연다.
$windows = [System.Collections.Generic.List[object]]::new()
$current = $null
foreach ($record in $records) {
    if (-not $record.Contains('event')) { continue }
    switch ($record['event']) {
        'window_begin' {
            $current = [pscustomobject]@{
                Serial        = [int]$record['serial']
                Reason        = $record['reason']
                WindowSeconds = [double]$record['window_s']
                HeapKb        = $record['heap_kb']
                HeapDeltaKb   = $record['heap_delta_kb']
                Scopes        = [System.Collections.Generic.List[object]]::new()
                Tallies       = [System.Collections.Generic.List[object]]::new()
            }
            $windows.Add($current)
        }
        'scope' {
            if ($null -eq $current) { break }
            $current.Scopes.Add([pscustomobject]@{
                Key           = $record['key']
                Count         = [int]$record['count']
                TotalMs       = [double]$record['total_ms']
                MsPerSecond   = [double]$record['ms_per_second']
                PerSecond     = [double]$record['per_second']
                AvgUs         = [double]$record['avg_us']
                MaxMs         = [double]$record['max_ms']
                AllocKb       = [double]$record['alloc_kb']
            })
        }
        'tally' {
            if ($null -eq $current) { break }
            $current.Tallies.Add([pscustomobject]@{
                Name      = $record['name']
                Count     = [int]$record['count']
                PerSecond = [double]$record['per_second']
            })
        }
    }
}

$selected = @($windows | Where-Object {
    $_.Serial -ge $FromSerial -and $_.Serial -le $ToSerial
})
if ($selected.Count -eq 0) {
    Write-Output "PERF_CP0_READ EMPTY windows=0 from_serial=$FromSerial to_serial=$ToSerial"
    exit 2
}

$totalSeconds = ($selected | Measure-Object -Property WindowSeconds -Sum).Sum
Write-Output ("PERF_CP0_READ LOG path={0} records={1} windows={2} seconds={3:F1}" -f `
    $resolvedLog, $matches.Count, $selected.Count, $totalSeconds)

if (-not $SummaryOnly) {
    foreach ($window in $selected) {
        $windowMs = ($window.Scopes | Measure-Object -Property MsPerSecond -Sum).Sum
        Write-Output ("PERF_CP0_WINDOW serial={0} window_s={1:F2} heap_kb={2} heap_delta_kb={3} scopes={4} lua_ms_per_second={5:F3}" -f `
            $window.Serial, $window.WindowSeconds, $window.HeapKb,
            $window.HeapDeltaKb, $window.Scopes.Count, $windowMs)
    }
}

# 합산. 윈도우 길이가 다르므로 비율은 총 시간으로 나눈다.
$scopeTotals = @{}
foreach ($window in $selected) {
    foreach ($scope in $window.Scopes) {
        if (-not $scopeTotals.ContainsKey($scope.Key)) {
            $scopeTotals[$scope.Key] = [pscustomobject]@{
                Key     = $scope.Key
                Count   = 0
                TotalMs = 0.0
                MaxMs   = 0.0
                AllocKb = 0.0
            }
        }
        $entry = $scopeTotals[$scope.Key]
        $entry.Count += $scope.Count
        $entry.TotalMs += $scope.TotalMs
        $entry.AllocKb += $scope.AllocKb
        if ($scope.MaxMs -gt $entry.MaxMs) { $entry.MaxMs = $scope.MaxMs }
    }
}

$ranked = @($scopeTotals.Values | Sort-Object -Property TotalMs -Descending)
$luaMsPerSecond = 0.0
foreach ($entry in $ranked) { $luaMsPerSecond += $entry.TotalMs / $totalSeconds }

$shown = 0
foreach ($entry in $ranked) {
    if ($shown -ge $Top) { break }
    $shown++
    $avgUs = 0.0
    if ($entry.Count -gt 0) { $avgUs = ($entry.TotalMs * 1000) / $entry.Count }
    # 호출 수가 적으면 os.clock() 해상도(1 ms) 때문에 1회 비용이 못 믿을 값이다.
    $trust = if ($entry.Count -ge 500) { 'ok' } else { 'low_sample' }
    Write-Output ("PERF_CP0_SCOPE key={0} count={1} per_second={2:F1} total_ms={3:F2} ms_per_second={4:F3} avg_us={5:F1} max_ms={6:F2} alloc_kb={7:F1} avg_trust={8}" -f `
        $entry.Key, $entry.Count, ($entry.Count / $totalSeconds), $entry.TotalMs,
        ($entry.TotalMs / $totalSeconds), $avgUs, $entry.MaxMs, $entry.AllocKb, $trust)
}
if ($ranked.Count -gt $shown) {
    Write-Output "PERF_CP0_SCOPE omitted=$($ranked.Count - $shown) reason=top_$Top"
}

$tallyTotals = @{}
foreach ($window in $selected) {
    foreach ($tally in $window.Tallies) {
        if (-not $tallyTotals.ContainsKey($tally.Name)) {
            $tallyTotals[$tally.Name] = 0
        }
        $tallyTotals[$tally.Name] += $tally.Count
    }
}
foreach ($name in ($tallyTotals.Keys | Sort-Object { -$tallyTotals[$_] })) {
    Write-Output ("PERF_CP0_TALLY name={0} count={1} per_second={2:F1}" -f `
        $name, $tallyTotals[$name], ($tallyTotals[$name] / $totalSeconds))
}

# 60 fps 한 프레임은 16.67 ms 다. Lua 가 초당 쓰는 ms 를 프레임 예산 대비로 낸다.
$frameBudgetPercent = ($luaMsPerSecond / 1000.0) * 100.0
Write-Output ("PERF_CP0_TOTAL lua_ms_per_second={0:F3} frame_budget_percent={1:F3} seconds={2:F1}" -f `
    $luaMsPerSecond, $frameBudgetPercent, $totalSeconds)

# CP2 가설의 대상인 AI 훅이 실제로 등록되어 발화했는지 확인한다. 스코프가
# 하나도 없으면 그 훅은 이 측정에서 비용이 0 이므로 CP2 판단 근거가 없다.
$aiBoundaries = @(
    'p2_zoe_otomo_battle_target_boundary',
    'p2_zoe_otomo_attack_command_boundary',
    'p2_zoe_npc_kill_target_boundary'
)
foreach ($boundary in $aiBoundaries) {
    $hits = @($ranked | Where-Object { $_.Key -like "hook:$boundary*" })
    if ($hits.Count -eq 0) {
        Write-Output "PERF_CP0_BOUNDARY key=$boundary status=never_fired"
    } else {
        $count = ($hits | Measure-Object -Property Count -Sum).Sum
        $ms = ($hits | Measure-Object -Property TotalMs -Sum).Sum
        Write-Output ("PERF_CP0_BOUNDARY key={0} status=fired count={1} ms_per_second={2:F3}" -f `
            $boundary, $count, ($ms / $totalSeconds))
    }
}

Write-Output 'PERF_CP0_READ PASS'
exit 0
