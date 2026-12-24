[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
$lintRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$lintDirectory = Join-Path $lintRoot '.zsf-test/tools'
$lintPath = Join-Path $lintDirectory 'luacheck.exe'
$lintExpectedHash = '0F1C69C4D09F1EBB4D8DF14C215E4553E2E639BD4CB7BF3C639B0DAA6198317B'
New-Item -ItemType Directory -Path $lintDirectory -Force | Out-Null
if (-not (Test-Path -LiteralPath $lintPath) -or
    (Get-FileHash -LiteralPath $lintPath -Algorithm SHA256).Hash -ne $lintExpectedHash) {
    $lintDownload = Join-Path $lintDirectory 'luacheck.download'
    Invoke-WebRequest -Uri 'https://github.com/lunarmodules/luacheck/releases/download/v1.2.0/luacheck.exe' -OutFile $lintDownload
    if ((Get-FileHash -LiteralPath $lintDownload -Algorithm SHA256).Hash -ne $lintExpectedHash) {
        throw 'Luacheck 1.2.0 download hash mismatch; executable was not installed.'
    }
    Move-Item -LiteralPath $lintDownload -Destination $lintPath -Force
}
& $lintPath --version
if ($LASTEXITCODE -ne 0) { throw 'Luacheck installation verification failed.' }
