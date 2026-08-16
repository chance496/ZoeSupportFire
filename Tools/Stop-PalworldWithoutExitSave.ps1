[CmdletBinding()]
param(
    [string]$GameExecutable =
        'E:\SteamLibrary\steamapps\common\Palworld\Pal\Binaries\Win64\Palworld-Win64-Shipping.exe'
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$expectedExecutable = [IO.Path]::GetFullPath($GameExecutable)
$processes = @(Get-Process 'Palworld-Win64-Shipping' `
    -ErrorAction SilentlyContinue)
if ($processes.Count -eq 0) {
    Write-Output 'PALWORLD_FORCE_CLOSE no_op=already_stopped'
    exit 0
}
if ($processes.Count -ne 1) {
    throw "Expected one Palworld shipping process; found $($processes.Count)"
}
$process = $processes[0]
$actualExecutable = [IO.Path]::GetFullPath($process.Path)
if (-not $actualExecutable.Equals(
        $expectedExecutable,
        [StringComparison]::OrdinalIgnoreCase
    )) {
    throw "Refusing to stop an unexpected process: $actualExecutable"
}

Stop-Process -Id $process.Id -Force
$process.WaitForExit(10000) | Out-Null
if (Get-Process -Id $process.Id -ErrorAction SilentlyContinue) {
    throw "Palworld process did not exit: pid=$($process.Id)"
}
Write-Output "PALWORLD_FORCE_CLOSE PASS pid=$($process.Id) title_return=false"
