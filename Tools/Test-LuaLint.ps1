[CmdletBinding()]
param(
    [string]$ScriptsRoot,
    [string]$Luacheck
)
$ErrorActionPreference = 'Stop'
$lintRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
if ([string]::IsNullOrWhiteSpace($ScriptsRoot)) {
    $ScriptsRoot = Join-Path $lintRoot 'Scripts'
}
$ScriptsRoot = [IO.Path]::GetFullPath($ScriptsRoot)
if ([string]::IsNullOrWhiteSpace($Luacheck)) {
    $Luacheck = Join-Path $lintRoot '.zsf-test/tools/luacheck.exe'
    if (-not (Test-Path -LiteralPath $Luacheck -PathType Leaf)) {
        $lintCommand = Get-Command 'luacheck' -ErrorAction SilentlyContinue
        if ($null -eq $lintCommand) {
            throw 'Luacheck is required. Run Tools/Install-LuaLint.ps1 once, or pass -Luacheck.'
        }
        $Luacheck = $lintCommand.Source
    }
}
$lintFiles = @(Get-ChildItem -LiteralPath $ScriptsRoot -Recurse -File -Filter '*.lua' |
    Where-Object { $_.FullName.Substring($ScriptsRoot.Length + 1) -notmatch '^tests[\\/]' } |
    Sort-Object FullName | ForEach-Object { $_.FullName })
if ($lintFiles.Count -eq 0) { throw "No Lua files found: $ScriptsRoot" }
& $Luacheck --config (Join-Path $lintRoot '.luacheckrc') --no-color --codes @lintFiles
if ($LASTEXITCODE -ne 0) { throw "Lua release lint failed: $ScriptsRoot" }
Write-Output "LUA_LINT PASS files=$($lintFiles.Count) root=$ScriptsRoot"
