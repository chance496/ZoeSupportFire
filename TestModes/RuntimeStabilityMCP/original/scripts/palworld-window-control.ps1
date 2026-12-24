[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('status', 'launch', 'capture', 'focus', 'press_key', 'click')]
    [string]$Operation,

    [Parameter(Mandatory = $true)]
    [string]$ExpectedExecutable,

    [string]$OutputPath,

    [ValidateSet(
        'ENTER', 'ESCAPE', 'SPACE', 'TAB',
        'UP', 'DOWN', 'LEFT', 'RIGHT',
        'W', 'A', 'S', 'D', 'E', 'F', 'R'
    )]
    [string]$Key,

    [ValidateRange(20, 2000)]
    [int]$HoldMs = 80,

    [ValidateRange(0.0, 1.0)]
    [double]$XNormalized = 0.5,

    [ValidateRange(0.0, 1.0)]
    [double]$YNormalized = 0.5,

    [ValidateRange(1, 2)]
    [int]$ClickCount = 1,

    [switch]$FocusBeforeCapture,

    [ValidatePattern('^[0-9]{1,12}$')]
    [string]$SteamAppId = '1623730'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Write-ControlResult {
    param([Parameter(Mandatory = $true)][hashtable]$Result)
    $Result | ConvertTo-Json -Compress -Depth 10
    exit 0
}

function Write-ControlFailure {
    param(
        [Parameter(Mandatory = $true)][string]$Code,
        [Parameter(Mandatory = $true)][string]$Message
    )
    Write-ControlResult @{
        success = $false
        operation = $Operation
        error = @{
            code = $Code
            message = $Message
        }
    }
}

Add-Type -AssemblyName System.Drawing
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

public static class PalworldWindowNative
{
    [StructLayout(LayoutKind.Sequential)]
    public struct RECT
    {
        public int Left;
        public int Top;
        public int Right;
        public int Bottom;
    }

    [StructLayout(LayoutKind.Sequential)]
    public struct POINT
    {
        public int X;
        public int Y;
    }

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static extern bool GetClientRect(IntPtr hWnd, out RECT lpRect);

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static extern bool ClientToScreen(IntPtr hWnd, ref POINT lpPoint);

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static extern bool IsWindowVisible(IntPtr hWnd);

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static extern bool IsIconic(IntPtr hWnd);

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static extern bool ShowWindowAsync(IntPtr hWnd, int nCmdShow);

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static extern bool SetForegroundWindow(IntPtr hWnd);

    [DllImport("user32.dll")]
    public static extern IntPtr GetForegroundWindow();

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static extern bool SetCursorPos(int X, int Y);

    [DllImport("user32.dll")]
    public static extern void mouse_event(
        uint dwFlags,
        uint dx,
        uint dy,
        uint dwData,
        UIntPtr dwExtraInfo
    );

    [DllImport("user32.dll")]
    public static extern void keybd_event(
        byte bVk,
        byte bScan,
        uint dwFlags,
        UIntPtr dwExtraInfo
    );

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static extern bool SetProcessDPIAware();
}
'@

[PalworldWindowNative]::SetProcessDPIAware() | Out-Null
$resolvedExpectedExecutable = [System.IO.Path]::GetFullPath($ExpectedExecutable)

function Get-PalworldProcesses {
    $matches = @()
    foreach ($candidate in @(Get-Process -Name 'Palworld-Win64-Shipping' -ErrorAction SilentlyContinue)) {
        try {
            $candidatePath = [System.IO.Path]::GetFullPath($candidate.Path)
            if ($candidatePath -ieq $resolvedExpectedExecutable) {
                $matches += $candidate
            }
        }
        catch {
            continue
        }
    }
    return @($matches | Sort-Object StartTime -Descending)
}

function Get-PrimaryPalworldProcess {
    $processes = @(Get-PalworldProcesses)
    if ($processes.Count -eq 0) {
        return $null
    }
    foreach ($candidate in $processes) {
        if ($candidate.MainWindowHandle -ne [IntPtr]::Zero) {
            return $candidate
        }
    }
    return $processes[0]
}

function Get-ClientBounds {
    param([Parameter(Mandatory = $true)][IntPtr]$Handle)

    $rect = New-Object PalworldWindowNative+RECT
    if (-not [PalworldWindowNative]::GetClientRect($Handle, [ref]$rect)) {
        throw 'GetClientRect failed for the Palworld window'
    }
    $origin = New-Object PalworldWindowNative+POINT
    $origin.X = 0
    $origin.Y = 0
    if (-not [PalworldWindowNative]::ClientToScreen($Handle, [ref]$origin)) {
        throw 'ClientToScreen failed for the Palworld window'
    }
    $width = $rect.Right - $rect.Left
    $height = $rect.Bottom - $rect.Top
    if ($width -le 0 -or $height -le 0) {
        throw "Palworld client bounds are empty ($width x $height)"
    }
    return @{
        left = $origin.X
        top = $origin.Y
        width = $width
        height = $height
    }
}

function Get-WindowState {
    param([Parameter(Mandatory = $true)]$Process)

    $handle = [IntPtr]$Process.MainWindowHandle
    $windowAvailable = $handle -ne [IntPtr]::Zero
    $client = $null
    if ($windowAvailable) {
        try {
            $client = Get-ClientBounds -Handle $handle
        }
        catch {
            $client = $null
        }
    }
    return @{
        processId = $Process.Id
        executable = $resolvedExpectedExecutable
        running = $true
        windowAvailable = $windowAvailable
        window = if ($windowAvailable) {
            @{
                handle = $handle.ToInt64().ToString()
                title = $Process.MainWindowTitle
                visible = [PalworldWindowNative]::IsWindowVisible($handle)
                minimized = [PalworldWindowNative]::IsIconic($handle)
                foreground = [PalworldWindowNative]::GetForegroundWindow() -eq $handle
                client = $client
            }
        } else {
            $null
        }
    }
}

function Set-PalworldForeground {
    param([Parameter(Mandatory = $true)][IntPtr]$Handle)

    if ([PalworldWindowNative]::IsIconic($Handle)) {
        [PalworldWindowNative]::ShowWindowAsync($Handle, 9) | Out-Null
        Start-Sleep -Milliseconds 100
    }
    [PalworldWindowNative]::SetForegroundWindow($Handle) | Out-Null
    Start-Sleep -Milliseconds 150
    return [PalworldWindowNative]::GetForegroundWindow() -eq $Handle
}

try {
    if ($Operation -eq 'launch') {
        $existing = Get-PrimaryPalworldProcess
        if ($null -ne $existing) {
            Write-ControlResult @{
                success = $true
                operation = $Operation
                changed = $false
                alreadyRunning = $true
                state = Get-WindowState -Process $existing
            }
        }
        Start-Process -FilePath "steam://rungameid/$SteamAppId"
        Write-ControlResult @{
            success = $true
            operation = $Operation
            changed = $true
            alreadyRunning = $false
            launchDispatched = $true
            steamAppId = $SteamAppId
        }
    }

    $process = Get-PrimaryPalworldProcess
    if ($Operation -eq 'status') {
        if ($null -eq $process) {
            Write-ControlResult @{
                success = $true
                operation = $Operation
                running = $false
                windowAvailable = $false
                executable = $resolvedExpectedExecutable
            }
        }
        $state = Get-WindowState -Process $process
        $state.success = $true
        $state.operation = $Operation
        Write-ControlResult $state
    }

    if ($null -eq $process -or $process.MainWindowHandle -eq [IntPtr]::Zero) {
        Write-ControlFailure -Code 'palworld_window_not_found' `
            -Message 'The configured Palworld process has no controllable window'
    }

    $handle = [IntPtr]$process.MainWindowHandle
    if ($Operation -eq 'focus') {
        $focused = Set-PalworldForeground -Handle $handle
        Write-ControlResult @{
            success = $focused
            operation = $Operation
            focused = $focused
            state = Get-WindowState -Process $process
            error = if ($focused) { $null } else {
                @{
                    code = 'palworld_focus_failed'
                    message = 'Windows refused to foreground the Palworld window'
                }
            }
        }
    }

    if ($Operation -eq 'capture') {
        if ([string]::IsNullOrWhiteSpace($OutputPath)) {
            Write-ControlFailure -Code 'capture_path_required' `
                -Message 'OutputPath is required for capture'
        }
        if ($FocusBeforeCapture -and -not (Set-PalworldForeground -Handle $handle)) {
            Write-ControlFailure -Code 'palworld_focus_failed' `
                -Message 'The Palworld window could not be foregrounded for capture'
        }
        $bounds = Get-ClientBounds -Handle $handle
        $bitmap = New-Object System.Drawing.Bitmap($bounds.width, $bounds.height)
        try {
            $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
            try {
                $graphics.CopyFromScreen(
                    $bounds.left,
                    $bounds.top,
                    0,
                    0,
                    (New-Object System.Drawing.Size($bounds.width, $bounds.height)),
                    [System.Drawing.CopyPixelOperation]::SourceCopy
                )
            }
            finally {
                $graphics.Dispose()
            }
            $resolvedOutput = [System.IO.Path]::GetFullPath($OutputPath)
            $bitmap.Save($resolvedOutput, [System.Drawing.Imaging.ImageFormat]::Png)
        }
        finally {
            $bitmap.Dispose()
        }
        Write-ControlResult @{
            success = $true
            operation = $Operation
            outputPath = $resolvedOutput
            mimeType = 'image/png'
            width = $bounds.width
            height = $bounds.height
            focused = [PalworldWindowNative]::GetForegroundWindow() -eq $handle
            state = Get-WindowState -Process $process
        }
    }

    if ($Operation -eq 'press_key') {
        if ([string]::IsNullOrWhiteSpace($Key)) {
            Write-ControlFailure -Code 'key_required' -Message 'Key is required'
        }
        $virtualKeys = @{
            ENTER = 0x0D
            ESCAPE = 0x1B
            SPACE = 0x20
            TAB = 0x09
            UP = 0x26
            DOWN = 0x28
            LEFT = 0x25
            RIGHT = 0x27
            W = 0x57
            A = 0x41
            S = 0x53
            D = 0x44
            E = 0x45
            F = 0x46
            R = 0x52
        }
        if (-not (Set-PalworldForeground -Handle $handle)) {
            Write-ControlFailure -Code 'palworld_focus_failed' `
                -Message 'No key was sent because Palworld is not foreground'
        }
        $virtualKey = [byte]$virtualKeys[$Key]
        [PalworldWindowNative]::keybd_event($virtualKey, 0, 0, [UIntPtr]::Zero)
        Start-Sleep -Milliseconds $HoldMs
        [PalworldWindowNative]::keybd_event($virtualKey, 0, 2, [UIntPtr]::Zero)
        Write-ControlResult @{
            success = $true
            operation = $Operation
            key = $Key
            holdMs = $HoldMs
            foregroundVerified = [PalworldWindowNative]::GetForegroundWindow() -eq $handle
            state = Get-WindowState -Process $process
        }
    }

    if ($Operation -eq 'click') {
        if (-not (Set-PalworldForeground -Handle $handle)) {
            Write-ControlFailure -Code 'palworld_focus_failed' `
                -Message 'No click was sent because Palworld is not foreground'
        }
        $bounds = Get-ClientBounds -Handle $handle
        $screenX = $bounds.left + [int][Math]::Round($XNormalized * ($bounds.width - 1))
        $screenY = $bounds.top + [int][Math]::Round($YNormalized * ($bounds.height - 1))
        if (-not [PalworldWindowNative]::SetCursorPos($screenX, $screenY)) {
            Write-ControlFailure -Code 'cursor_position_failed' `
                -Message 'Windows refused to position the cursor inside Palworld'
        }
        for ($index = 0; $index -lt $ClickCount; $index += 1) {
            [PalworldWindowNative]::mouse_event(0x0002, 0, 0, 0, [UIntPtr]::Zero)
            Start-Sleep -Milliseconds 40
            [PalworldWindowNative]::mouse_event(0x0004, 0, 0, 0, [UIntPtr]::Zero)
            if ($index + 1 -lt $ClickCount) {
                Start-Sleep -Milliseconds 100
            }
        }
        Write-ControlResult @{
            success = $true
            operation = $Operation
            clickCount = $ClickCount
            normalized = @{
                x = $XNormalized
                y = $YNormalized
            }
            screen = @{
                x = $screenX
                y = $screenY
            }
            foregroundVerified = [PalworldWindowNative]::GetForegroundWindow() -eq $handle
            state = Get-WindowState -Process $process
        }
    }

    Write-ControlFailure -Code 'unsupported_operation' `
        -Message "Unsupported operation: $Operation"
}
catch {
    Write-ControlFailure -Code 'palworld_window_control_failed' -Message $_.Exception.Message
}
