[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
if (Get-Process 'Palworld-Win64-Shipping','Palworld' -ErrorAction SilentlyContinue) {
    throw 'Exit Palworld before deploying the five-file repair.'
}
$repairRepo = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$repairFiles = @('Scripts/zsf/bootstrap.lua','Scripts/zsf/runtime.lua',
    'Scripts/zsf/zoe_observer.lua','Scripts/zsf/helicopter/service.lua',
    'Scripts/zsf/party_recovery.lua')
$repairRoots = @(
    'E:/SteamLibrary/steamapps/common/Palworld/Mods/NativeMods/UE4SS/Mods/ZoeSupportFire',
    'E:/SteamLibrary/steamapps/common/Palworld/Pal/Binaries/Win64/Mods/ZoeSupportFire',
    'E:/SteamLibrary/steamapps/workshop/content/1623730/3774098973'
)
foreach ($repairRoot in $repairRoots) {
    if (-not (Test-Path -LiteralPath (Join-Path $repairRoot 'Scripts/main.lua'))) {
        throw "Expected existing installation missing: $repairRoot"
    }
}
foreach ($repairFile in $repairFiles) {
    & luac -p (Join-Path $repairRepo $repairFile)
    if ($LASTEXITCODE -ne 0) { throw "Invalid Lua: $repairFile" }
}
$repairBackup = Join-Path $repairRepo ('Build/PartyReturnRepair-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
New-Item -ItemType Directory -Path $repairBackup | Out-Null
$repairChanged = 0
for ($index = 0; $index -lt $repairRoots.Count; $index++) {
    foreach ($repairFile in $repairFiles) {
        $repairDestination = Join-Path $repairRoots[$index] $repairFile
        $repairSource = Join-Path $repairRepo $repairFile
        if (Test-Path -LiteralPath $repairDestination) {
            if ((Get-FileHash -LiteralPath $repairSource).Hash -eq
                (Get-FileHash -LiteralPath $repairDestination).Hash) { continue }
            $repairBefore = Join-Path $repairBackup ("Root$index/" + $repairFile)
            New-Item -ItemType Directory -Path (Split-Path -Parent $repairBefore) -Force | Out-Null
            Copy-Item -LiteralPath $repairDestination -Destination $repairBefore
        }
        Copy-Item -LiteralPath $repairSource -Destination $repairDestination -Force
        $repairChanged++
        if ((Get-FileHash -LiteralPath $repairSource).Hash -ne
            (Get-FileHash -LiteralPath $repairDestination).Hash) {
            throw "Installed repair hash mismatch: $repairDestination"
        }
    }
}
Write-Output "PARTY_RETURN_DEPLOY PASS checked=5 roots=3 changed=$repairChanged backup=$repairBackup"
