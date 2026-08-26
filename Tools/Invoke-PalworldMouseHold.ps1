[CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Low')]
param(
    [Parameter(Position = 0)]
    [Alias('DurationMs')]
    [ValidateRange(50, 5000)]
    [int]$DurationMilliseconds = 1000,

    [ValidateNotNullOrEmpty()]
    [string]$ExpectedExecutablePath =
        'E:\SteamLibrary\steamapps\common\Palworld\Pal\Binaries\Win64\Palworld-Win64-Shipping.exe'
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

if (-not ('ZsfPalworldMouseInput' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

public static class ZsfPalworldMouseInput
{
    public const uint MOUSEEVENTF_LEFTDOWN = 0x0002;
    public const uint MOUSEEVENTF_LEFTUP = 0x0004;

    [DllImport("user32.dll")]
    public static extern IntPtr GetForegroundWindow();

    [DllImport("user32.dll")]
    public static extern uint GetWindowThreadProcessId(
        IntPtr windowHandle,
        out uint processId);

    [DllImport("user32.dll")]
    public static extern void mouse_event(
        uint flags,
        uint x,
        uint y,
        uint data,
        UIntPtr extraInfo);

    public static void MouseEvent(uint flags)
    {
        mouse_event(flags, 0, 0, 0, UIntPtr.Zero);
    }
}
'@
}

function Get-VerifiedPalworldWindow {
    $processes = @(
        Get-Process -Name 'Palworld-Win64-Shipping' -ErrorAction SilentlyContinue
    )
    if ($processes.Count -ne 1) {
        throw (
            'Expected exactly one Palworld-Win64-Shipping process; found {0}.' -f
            $processes.Count
        )
    }

    $process = $processes[0]
    $process.Refresh()
    if ($process.HasExited) {
        throw 'The verified Palworld process exited before input could be sent.'
    }

    $expectedPath = [IO.Path]::GetFullPath($ExpectedExecutablePath)
    if ([string]::IsNullOrWhiteSpace([string]$process.Path)) {
        throw 'Could not read the Palworld process executable path.'
    }
    $actualPath = [IO.Path]::GetFullPath([string]$process.Path)
    if (-not $actualPath.Equals(
            $expectedPath,
            [StringComparison]::OrdinalIgnoreCase
        )) {
        throw "Refusing input to an unexpected executable: $actualPath"
    }

    $windowHandle = [IntPtr]$process.MainWindowHandle
    if ($windowHandle -eq [IntPtr]::Zero) {
        throw 'The verified Palworld process has no main window.'
    }

    [uint32]$windowProcessId = 0
    [void][ZsfPalworldMouseInput]::GetWindowThreadProcessId(
        $windowHandle,
        [ref]$windowProcessId
    )
    if ($windowProcessId -ne [uint32]$process.Id) {
        throw 'The Palworld main window handle does not belong to the verified process.'
    }

    $foregroundWindow = [ZsfPalworldMouseInput]::GetForegroundWindow()
    if ($foregroundWindow -ne $windowHandle) {
        throw 'Palworld is not the foreground window; refusing to send mouse input.'
    }

    [pscustomobject][ordered]@{
        Process = $process
        ExecutablePath = $actualPath
        WindowHandle = $windowHandle
    }
}

$target = Get-VerifiedPalworldWindow
$description = 'Hold the left mouse button for {0} ms' -f $DurationMilliseconds
if (-not $PSCmdlet.ShouldProcess(
        "Palworld pid=$($target.Process.Id)",
        $description
    )) {
    Write-Output (
        'PALWORLD_MOUSE_HOLD PASS what_if=true pid={0} duration_ms={1}' -f
        $target.Process.Id,
        $DurationMilliseconds
    )
    return
}

# Revalidate the process and foreground window immediately before input. This
# closes the gap in which focus or the target process could change after the
# WhatIf/confirmation decision.
$target = Get-VerifiedPalworldWindow
$mouseDownAttempted = $false
try {
    $mouseDownAttempted = $true
    [ZsfPalworldMouseInput]::MouseEvent(
        [ZsfPalworldMouseInput]::MOUSEEVENTF_LEFTDOWN
    )
    Start-Sleep -Milliseconds $DurationMilliseconds
}
finally {
    if ($mouseDownAttempted) {
        [ZsfPalworldMouseInput]::MouseEvent(
            [ZsfPalworldMouseInput]::MOUSEEVENTF_LEFTUP
        )
    }
}

Write-Output (
    'PALWORLD_MOUSE_HOLD PASS pid={0} duration_ms={1}' -f
    $target.Process.Id,
    $DurationMilliseconds
)
