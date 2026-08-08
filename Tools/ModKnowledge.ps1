[CmdletBinding()]
param(
    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$KnowledgeArgs
)

$toolPath = Join-Path $PSScriptRoot 'mod_knowledge.py'
$runtimeCandidates = @()

if ($env:ZSF_PYTHON) {
    $runtimeCandidates += $env:ZSF_PYTHON
}

if ($env:USERPROFILE) {
    $runtimeCandidates += Join-Path $env:USERPROFILE '.cache\codex-runtimes\codex-primary-runtime\dependencies\python\python.exe'
}

foreach ($commandName in @('python.exe', 'python3.exe')) {
    $command = Get-Command $commandName -ErrorAction SilentlyContinue
    if ($command) {
        $runtimeCandidates += $command.Source
    }
}

$pythonRuntime = $null
foreach ($runtimeCandidate in $runtimeCandidates | Select-Object -Unique) {
    if (-not (Test-Path -LiteralPath $runtimeCandidate -PathType Leaf)) {
        continue
    }

    & $runtimeCandidate -c "import sqlite3; sqlite3.connect(':memory:').execute('create virtual table x using fts5(v)')" 2>$null
    if ($LASTEXITCODE -eq 0) {
        $pythonRuntime = $runtimeCandidate
        break
    }
}

if (-not $pythonRuntime) {
    throw 'SQLite FTS5를 지원하는 Python 런타임을 찾지 못했습니다. ZSF_PYTHON에 python.exe 경로를 지정하세요.'
}

& $pythonRuntime $toolPath @KnowledgeArgs
exit $LASTEXITCODE
