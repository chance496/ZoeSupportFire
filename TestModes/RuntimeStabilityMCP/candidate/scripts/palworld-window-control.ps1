[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('status', 'launch', 'capture', 'focus', 'press_key', 'press_keys', 'hold_mouse', 'hold_input', 'jump_glide', 'look_mouse', 'click')]
    [string]$Operation,

    [Parameter(Mandatory = $true)]
    [string]$ExpectedExecutable,

    [string]$OutputPath,

    [ValidateSet(
        'ENTER', 'ESCAPE', 'SPACE', 'TAB',
        'UP', 'DOWN', 'LEFT', 'RIGHT',
        'W', 'A', 'S', 'D', 'E', 'F', 'R', 'Q', 'C', 'LEFTSHIFT', 'LEFTCONTROL'
    )]
    [string]$Key,

    [string]$KeysCsv,

    [string]$MouseButtonsCsv,

    [switch]$MoveForward,

    [ValidateRange(-400, 400)]
    [int]$DeltaX = 0,

    [ValidateRange(-400, 400)]
    [int]$DeltaY = 0,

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
    public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint processId);

    [StructLayout(LayoutKind.Sequential)]
    public struct MOUSEINPUT
    {
        public int dx;
        public int dy;
        public uint mouseData;
        public uint dwFlags;
        public uint time;
        public UIntPtr dwExtraInfo;
    }

    [StructLayout(LayoutKind.Sequential)]
    public struct INPUT
    {
        public uint type;
        public MOUSEINPUT mi;
    }

    [DllImport("user32.dll", SetLastError = true)]
    private static extern uint SendInput(uint count, INPUT[] inputs, int size);

    public static void SendRelativeMouse(int dx, int dy)
    {
        if (dx < -400 || dx > 400 || dy < -400 || dy > 400 || (dx == 0 && dy == 0))
            throw new ArgumentOutOfRangeException("Relative look must be nonzero and within +/-400 pixels");
        INPUT input = new INPUT();
        input.type = 0;
        input.mi.dx = dx;
        input.mi.dy = dy;
        input.mi.dwFlags = 0x0001; // MOUSEEVENTF_MOVE, relative (never absolute).
        if (SendInput(1, new INPUT[] { input }, Marshal.SizeOf(typeof(INPUT))) != 1)
            throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
    }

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

function Assert-PalworldInputScope {
    param([Parameter(Mandatory = $true)][IntPtr]$Handle)
    if ([PalworldWindowNative]::GetForegroundWindow() -ne $Handle) {
        throw 'Palworld lost foreground; held input was released'
    }
    [uint32]$ownerProcessId = 0
    [PalworldWindowNative]::GetWindowThreadProcessId($Handle, [ref]$ownerProcessId) | Out-Null
    $ownerProcess = Get-Process -Id $ownerProcessId -ErrorAction Stop
    $ownerPath = [System.IO.Path]::GetFullPath($ownerProcess.Path)
    if ($ownerProcess.ProcessName -ine 'Palworld-Win64-Shipping' -or
        $ownerPath -ine $resolvedExpectedExecutable) {
        throw 'The foreground window no longer belongs to the configured Palworld executable'
    }
}

function Save-PalworldHeldCapture {
    param([IntPtr]$Handle, [string]$CapturePath)
    Assert-PalworldInputScope -Handle $Handle
    $bounds = Get-ClientBounds -Handle $Handle
    $bitmap = New-Object System.Drawing.Bitmap($bounds.width, $bounds.height)
    try {
        $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
        try {
            $graphics.CopyFromScreen($bounds.left, $bounds.top, 0, 0,
                (New-Object System.Drawing.Size($bounds.width, $bounds.height)),
                [System.Drawing.CopyPixelOperation]::SourceCopy)
        }
        finally { $graphics.Dispose() }
        Assert-PalworldInputScope -Handle $Handle
        $bitmap.Save([System.IO.Path]::GetFullPath($CapturePath),
            [System.Drawing.Imaging.ImageFormat]::Png)
    }
    finally { $bitmap.Dispose() }
}

function Invoke-PalworldRelativeLook {
    param([IntPtr]$Handle, [ValidateRange(-400,400)][int]$DeltaX,
        [ValidateRange(-400,400)][int]$DeltaY)
    if ($DeltaX -eq 0 -and $DeltaY -eq 0) { throw 'Relative look requires a nonzero delta' }
    if (-not (Set-PalworldForeground -Handle $Handle)) {
        throw 'No mouse movement was sent because Palworld is not foreground'
    }
    Assert-PalworldInputScope -Handle $Handle
    [PalworldWindowNative]::SendRelativeMouse($DeltaX, $DeltaY)
    Assert-PalworldInputScope -Handle $Handle
}

function Wait-PalworldJumpGlidePhase {
    param([IntPtr]$Handle, [System.Diagnostics.Stopwatch]$Clock, [int]$UntilMs)
    if ($UntilMs -gt 2000) { throw 'Jump/glide sequence exceeded its fixed 2-second bound' }
    do {
        Assert-PalworldInputScope -Handle $Handle
        if ($Clock.ElapsedMilliseconds -gt 2000) {
            throw 'Jump/glide sequence deadline expired; all held keys were released'
        }
        $remaining = $UntilMs - $Clock.ElapsedMilliseconds
        if ($remaining -gt 0) { Start-Sleep -Milliseconds ([Math]::Min(25, $remaining)) }
    } while ($Clock.ElapsedMilliseconds -lt $UntilMs)
    Assert-PalworldInputScope -Handle $Handle
}

function Invoke-PalworldJumpGlide {
    param([IntPtr]$Handle, [switch]$MoveForward, [string]$CapturePath)
    if (-not (Set-PalworldForeground -Handle $Handle)) {
        throw 'No jump/glide input was sent because Palworld is not foreground'
    }
    Assert-PalworldInputScope -Handle $Handle
    $sequenceClock = [System.Diagnostics.Stopwatch]::StartNew()
    $spaceHeld = $false
    $forwardHeld = $false
    try {
        if ($MoveForward) {
            Assert-PalworldInputScope -Handle $Handle
            $forwardHeld = $true
            [PalworldWindowNative]::keybd_event(0x57, 0, 0, [UIntPtr]::Zero)
        }
        foreach ($press in 1..2) {
            Assert-PalworldInputScope -Handle $Handle
            if ($sequenceClock.ElapsedMilliseconds -ge 1900) {
                throw 'Jump/glide sequence had insufficient time for another press'
            }
            $spaceHeld = $true
            [PalworldWindowNative]::keybd_event(0x20, 0, 0, [UIntPtr]::Zero)
            Wait-PalworldJumpGlidePhase -Handle $Handle -Clock $sequenceClock -UntilMs ($sequenceClock.ElapsedMilliseconds + 80)
            [PalworldWindowNative]::keybd_event(0x20, 0, 2, [UIntPtr]::Zero)
            $spaceHeld = $false
            Assert-PalworldInputScope -Handle $Handle
            $gapMs = if ($press -eq 1) { 350 } else { 250 }
            Wait-PalworldJumpGlidePhase -Handle $Handle -Clock $sequenceClock -UntilMs ($sequenceClock.ElapsedMilliseconds + $gapMs)
        }
    }
    finally {
        if ($spaceHeld) { [PalworldWindowNative]::keybd_event(0x20, 0, 2, [UIntPtr]::Zero) }
        if ($forwardHeld) { [PalworldWindowNative]::keybd_event(0x57, 0, 2, [UIntPtr]::Zero) }
    }
    $inputElapsedMs = $sequenceClock.ElapsedMilliseconds
    # All keys are already up: image encoding can never prolong an input hold.
    if (-not [string]::IsNullOrWhiteSpace($CapturePath)) {
        Save-PalworldHeldCapture -Handle $Handle -CapturePath $CapturePath
    }
    return @{ pressCount = 2; pressHoldMs = 80; betweenPressMs = 350; observationMs = 250;
        moveForward = $MoveForward.IsPresent; elapsedInputMs = $inputElapsedMs }
}

function Invoke-PalworldHeldInput {
    param(
        [Parameter(Mandatory = $true)][IntPtr]$Handle,
        [string[]]$Keys = @(),
        [string[]]$MouseButtons = @(),
        [ValidateRange(20, 2000)][int]$DurationMs = 80,
        [string]$CapturePath
    )
    $virtualKeys = @{
        ENTER = 0x0D; ESCAPE = 0x1B; SPACE = 0x20; TAB = 0x09
        UP = 0x26; DOWN = 0x28; LEFT = 0x25; RIGHT = 0x27
        W = 0x57; A = 0x41; S = 0x53; D = 0x44; E = 0x45
        F = 0x46; R = 0x52; Q = 0x51; C = 0x43; LEFTSHIFT = 0xA0; LEFTCONTROL = 0xA2
    }
    $mouseFlags = @{ LEFT = @(0x0002, 0x0004); RIGHT = @(0x0008, 0x0010) }
    if ($Keys.Count -gt 3 -or $MouseButtons.Count -gt 2 -or
        ($Keys.Count + $MouseButtons.Count) -eq 0 -or
        @($Keys | Select-Object -Unique).Count -ne $Keys.Count -or
        @($MouseButtons | Select-Object -Unique).Count -ne $MouseButtons.Count) {
        throw 'Input requires 1-3 unique allowlisted keys or 1-2 unique mouse buttons'
    }
    foreach ($inputKey in $Keys) {
        if (-not $virtualKeys.ContainsKey($inputKey)) { throw 'Key is not allowlisted' }
    }
    foreach ($button in $MouseButtons) {
        if (-not $mouseFlags.ContainsKey($button)) { throw 'Mouse button is not allowlisted' }
    }
    if (-not (Set-PalworldForeground -Handle $Handle)) {
        throw 'No input was sent because Palworld is not foreground'
    }
    Assert-PalworldInputScope -Handle $Handle
    if ($MouseButtons.Count -gt 0) {
        $bounds = Get-ClientBounds -Handle $Handle
        $screenX = $bounds.left + [int][Math]::Round($XNormalized * ($bounds.width - 1))
        $screenY = $bounds.top + [int][Math]::Round($YNormalized * ($bounds.height - 1))
        if (-not [PalworldWindowNative]::SetCursorPos($screenX, $screenY)) {
            throw 'Windows refused to position the cursor inside Palworld'
        }
    }
    $pressedKeys = New-Object 'System.Collections.Generic.List[byte]'
    $pressedMouse = New-Object 'System.Collections.Generic.List[uint32]'
    try {
        foreach ($inputKey in $Keys) {
            Assert-PalworldInputScope -Handle $Handle
            $vk = [byte]$virtualKeys[$inputKey]
            $pressedKeys.Add($vk)
            [PalworldWindowNative]::keybd_event($vk, 0, 0, [UIntPtr]::Zero)
        }
        foreach ($button in $MouseButtons) {
            Assert-PalworldInputScope -Handle $Handle
            $pressedMouse.Add([uint32]$mouseFlags[$button][1])
            [PalworldWindowNative]::mouse_event($mouseFlags[$button][0], 0, 0, 0, [UIntPtr]::Zero)
        }
        $holdClock = [System.Diagnostics.Stopwatch]::StartNew()
        while ($holdClock.ElapsedMilliseconds -lt $DurationMs) {
            Start-Sleep -Milliseconds ([Math]::Min(25, $DurationMs - $holdClock.ElapsedMilliseconds))
            Assert-PalworldInputScope -Handle $Handle
        }
        if (-not [string]::IsNullOrWhiteSpace($CapturePath)) {
            Save-PalworldHeldCapture -Handle $Handle -CapturePath $CapturePath
        }
    }
    finally {
        # Release every attempted input even after focus loss or native dispatch failure.
        # No new key/button-down event is issued during cleanup.
        for ($index = $pressedMouse.Count - 1; $index -ge 0; $index--) {
            [PalworldWindowNative]::mouse_event($pressedMouse[$index], 0, 0, 0, [UIntPtr]::Zero)
        }
        for ($index = $pressedKeys.Count - 1; $index -ge 0; $index--) {
            [PalworldWindowNative]::keybd_event($pressedKeys[$index], 0, 2, [UIntPtr]::Zero)
        }
    }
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
        Start-Process -FilePath "steam://rungameid/$SteamAppId" -WindowStyle Hidden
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

    if ($Operation -eq 'look_mouse') {
        Invoke-PalworldRelativeLook -Handle $handle -DeltaX $DeltaX -DeltaY $DeltaY
        Write-ControlResult @{
            success = $true
            operation = $Operation
            deltaX = $DeltaX
            deltaY = $DeltaY
            relative = $true
            foregroundVerified = [PalworldWindowNative]::GetForegroundWindow() -eq $handle
            state = Get-WindowState -Process $process
        }
    }

    if ($Operation -eq 'jump_glide') {
        $sequence = Invoke-PalworldJumpGlide -Handle $handle -MoveForward:$MoveForward -CapturePath $OutputPath
        Write-ControlResult @{
            success = $true
            operation = $Operation
            sequence = $sequence
            outputPath = if ([string]::IsNullOrWhiteSpace($OutputPath)) { $null } else { [System.IO.Path]::GetFullPath($OutputPath) }
            capturePhase = if ([string]::IsNullOrWhiteSpace($OutputPath)) { $null } else { 'after_second_space_observation_all_keys_released' }
            foregroundVerified = [PalworldWindowNative]::GetForegroundWindow() -eq $handle
            state = Get-WindowState -Process $process
        }
    }

    if ($Operation -in @('press_key', 'press_keys', 'hold_mouse', 'hold_input')) {
        $inputKeys = @()
        $inputMouse = @()
        if ($Operation -eq 'press_key') { $inputKeys = @($Key) }
        elseif ($Operation -eq 'press_keys') { $inputKeys = @($KeysCsv -split ',') }
        elseif ($Operation -eq 'hold_mouse') { $inputMouse = @($MouseButtonsCsv -split ',') }
        else {
            if (-not [string]::IsNullOrWhiteSpace($KeysCsv)) { $inputKeys = @($KeysCsv -split ',') }
            if (-not [string]::IsNullOrWhiteSpace($MouseButtonsCsv)) { $inputMouse = @($MouseButtonsCsv -split ',') }
        }
        Invoke-PalworldHeldInput -Handle $handle -Keys $inputKeys -MouseButtons $inputMouse -DurationMs $HoldMs -CapturePath $OutputPath
        Write-ControlResult @{
            success = $true
            operation = $Operation
            keys = $inputKeys
            key = $Key
            mouseButtons = $inputMouse
            holdMs = $HoldMs
            outputPath = if ([string]::IsNullOrWhiteSpace($OutputPath)) { $null } else { [System.IO.Path]::GetFullPath($OutputPath) }
            capturePhase = if ([string]::IsNullOrWhiteSpace($OutputPath)) { $null } else { 'held_before_release' }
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
