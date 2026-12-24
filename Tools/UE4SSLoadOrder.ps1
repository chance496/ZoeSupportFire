# Pure normalization: callers own backups and writes. Palworld refreshes the
# managed user entries before Keybinds; appending Zoe after that boundary
# leaves a second entry behind on the next launch.
function Get-ZoeUE4SSLoadOrder {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [AllowEmptyCollection()]
        [AllowEmptyString()]
        [string[]]$Lines
    )

    $preserved = [System.Collections.Generic.List[string]]::new()
    foreach ($line in $Lines) {
        if ($line -notmatch '^\s*(BPML_GenericFunctions|BPModLoaderMod|ZoeSupportFire)\s*:') {
            $preserved.Add($line)
        }
    }

    $boundary = $preserved.Count
    for ($index = 0; $index -lt $preserved.Count; $index++) {
        if ($preserved[$index] -match '^\s*;\s*Built-in keybinds\b' -or
            $preserved[$index] -match '^\s*Keybinds\s*:') {
            $boundary = $index
            break
        }
    }

    # Match the stock UE4SS template: loaders follow its optional built-in
    # example mods, before the managed user list and the Keybinds tail.
    $loaderIndex = 0
    for ($index = 0; $index -lt $boundary; $index++) {
        if ($preserved[$index] -match
            '^\s*(CheatManagerEnablerMod|ConsoleCommandsMod|ConsoleEnablerMod|SplitScreenMod|LineTraceMod)\s*:') {
            $loaderIndex = $index + 1
        }
    }

    $normalized = [System.Collections.Generic.List[string]]::new()
    for ($index = 0; $index -le $preserved.Count; $index++) {
        if ($index -eq $loaderIndex) {
            $normalized.Add('BPML_GenericFunctions : 1')
            $normalized.Add('BPModLoaderMod : 1')
        }
        if ($index -eq $boundary) {
            $normalized.Add('ZoeSupportFire : 1')
        }
        if ($index -lt $preserved.Count) {
            $normalized.Add($preserved[$index])
        }
    }
    return $normalized.ToArray()
}
