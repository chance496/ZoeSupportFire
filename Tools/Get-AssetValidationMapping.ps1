[CmdletBinding()]
param([Parameter(Mandatory)][string]$SourcePath)
$ErrorActionPreference = 'Stop'
$mappingRepo = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$mappingSource = (Resolve-Path -LiteralPath $SourcePath).Path
$mappingHash = (Get-FileHash -LiteralPath $mappingSource -Algorithm SHA256).Hash
$mappingRoot = Join-Path $mappingRepo 'Build/AssetValidationMappings'
$mappingCopy = Join-Path $mappingRoot ($mappingHash + '.usmap')
New-Item -ItemType Directory -Force -Path $mappingRoot | Out-Null
# UAssetAPI opens path-based mappings with read/write access even when only
# parsing. Give that reader a verified workspace copy of the read-only input.
if (-not (Test-Path -LiteralPath $mappingCopy -PathType Leaf)) {
    Copy-Item -LiteralPath $mappingSource -Destination $mappingCopy
}
if ((Get-FileHash -LiteralPath $mappingCopy -Algorithm SHA256).Hash -ne $mappingHash) {
    throw 'Asset validation mapping copy differs from the input.'
}
Write-Output $mappingCopy
