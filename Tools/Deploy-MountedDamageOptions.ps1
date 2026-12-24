$ErrorActionPreference = 'Stop'
$repo = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$target = 'E:/SteamLibrary/steamapps/common/Palworld/Mods/NativeMods/UE4SS/Mods/ZoeSupportFire'
$files = @('Scripts/zsf/user_config.lua', 'Scripts/zsf/mod_options_bridge.lua',
    'Scripts/zsf/combat/dodge_counter.lua', 'Scripts/zsf/helicopter/service.lua', 'dlls/main.dll')
if (Get-Process Palworld,Palworld-Win64-Shipping -ErrorAction SilentlyContinue) {
    throw 'Exit Palworld before installing.'
}
$backup = Join-Path $repo ('Build/MountedDamageInstall-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
$manifest = @()
foreach ($file in $files) {
    $source = Join-Path $repo $file
    $destination = Join-Path $target $file
    $saved = Join-Path $backup $file
    if (!(Test-Path -LiteralPath $destination -PathType Leaf)) { throw "Missing installed file: $destination" }
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $saved) | Out-Null
    Copy-Item -LiteralPath $destination -Destination $saved
    $manifest += [pscustomobject]@{ File=$file; Before=(Get-FileHash $destination).Hash; After=(Get-FileHash $source).Hash }
}
$manifest | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $backup 'manifest.json') -Encoding UTF8
foreach ($file in $files) {
    $source = Join-Path $repo $file
    $destination = Join-Path $target $file
    Copy-Item -LiteralPath $source -Destination $destination -Force
    if ((Get-FileHash $source).Hash -ne (Get-FileHash $destination).Hash) { throw "Hash mismatch: $file" }
}
Write-Output "MOUNTED_DAMAGE_INSTALL PASS files=$($files.Count) backup=$backup"
