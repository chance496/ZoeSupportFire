[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$candidate = Join-Path $PSScriptRoot 'candidate/scripts/palworld-window-control.ps1'
$tokens = $null
$parseErrors = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile($candidate, [ref]$tokens, [ref]$parseErrors)
if ($parseErrors.Count) { throw ($parseErrors | Out-String) }
Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
public static class PalworldWindowNative {
    public static List<string> Events = new List<string>();
    public static int ForegroundChecks = 0;
    public static int DropAfter = 0;
    public static int ThrowDownVk = -1;
    public static IntPtr GetForegroundWindow() {
        ForegroundChecks++;
        return new IntPtr(DropAfter > 0 && ForegroundChecks >= DropAfter ? 999 : 123);
    }
    public static uint GetWindowThreadProcessId(IntPtr h, out uint p) { p = 17; return 1; }
    public static bool SetCursorPos(int x, int y) { Events.Add("cursor"); return true; }
    public static void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra) {
        Events.Add("K" + vk + ":" + flags);
        if (flags == 0 && vk == ThrowDownVk) throw new Exception("simulated native failure");
    }
    public static void mouse_event(uint flags, uint x, uint y, uint data, UIntPtr extra) { Events.Add("M" + flags); }
    public static void SendRelativeMouse(int dx, int dy) { Events.Add("R" + dx + ":" + dy); }
}
'@
$resolvedExpectedExecutable = 'E:\Test\Palworld-Win64-Shipping.exe'
$XNormalized = 0.5
$YNormalized = 0.5
$script:ownerPath = $resolvedExpectedExecutable
function Get-Process { param($Id, $ErrorAction) return @{ProcessName='Palworld-Win64-Shipping';Path=$script:ownerPath} }
function Set-PalworldForeground { param($Handle) return $true }
function Get-ClientBounds { param($Handle) return @{left=0;top=0;width=800;height=600} }
function Save-PalworldHeldCapture { param($Handle,$CapturePath) [PalworldWindowNative]::Events.Add('capture') }
foreach ($name in @('Assert-PalworldInputScope', 'Invoke-PalworldHeldInput', 'Wait-PalworldJumpGlidePhase', 'Invoke-PalworldJumpGlide', 'Invoke-PalworldRelativeLook')) {
    $functionAst = $ast.Find({param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name}, $true)
    . ([scriptblock]::Create($functionAst.Extent.Text))
}
function Reset-Fake {
    [PalworldWindowNative]::Events.Clear()
    [PalworldWindowNative]::ForegroundChecks = 0
    [PalworldWindowNative]::DropAfter = 0
    [PalworldWindowNative]::ThrowDownVk = -1
    $script:ownerPath = $resolvedExpectedExecutable
}
function Assert-Events([string]$Expected) {
    $observed = [string]::Join(',', [PalworldWindowNative]::Events)
    if ($observed -ne $Expected) { throw "Expected $Expected; got $observed" }
}
function Assert-Rejected([scriptblock]$Call) {
    $rejected = $false
    try { & $Call } catch { $rejected = $true }
    if (-not $rejected) { throw 'Expected rejection' }
}
Reset-Fake
Invoke-PalworldHeldInput -Handle 123 -Keys @('LEFTSHIFT','W') -DurationMs 20
Assert-Events 'K160:0,K87:0,K87:2,K160:2'
Reset-Fake
Invoke-PalworldHeldInput -Handle 123 -MouseButtons @('RIGHT','LEFT') -DurationMs 20
Assert-Events 'cursor,M8,M2,M4,M16'
Reset-Fake
[PalworldWindowNative]::DropAfter = 4
Assert-Rejected { Invoke-PalworldHeldInput -Handle 123 -Keys @('W','SPACE') -DurationMs 80 }
Assert-Events 'K87:0,K32:0,K32:2,K87:2'
Reset-Fake
[PalworldWindowNative]::ThrowDownVk = 67
Assert-Rejected { Invoke-PalworldHeldInput -Handle 123 -Keys @('W','C') -DurationMs 20 }
Assert-Events 'K87:0,K67:0,K67:2,K87:2'
foreach ($invalid in @(@('ALT'), @('W','W'), @('W','A','S','D'))) {
    Reset-Fake
    Assert-Rejected { Invoke-PalworldHeldInput -Handle 123 -Keys $invalid -DurationMs 20 }
    Assert-Events ''
}
Reset-Fake
Assert-Rejected { Invoke-PalworldHeldInput -Handle 123 -MouseButtons @('MIDDLE') -DurationMs 20 }
Assert-Events ''
Reset-Fake
$script:ownerPath = 'E:\Other\Palworld-Win64-Shipping.exe'
Assert-Rejected { Invoke-PalworldHeldInput -Handle 123 -Keys @('Q') -DurationMs 20 }
Assert-Events ''
Reset-Fake
Invoke-PalworldHeldInput -Handle 123 -Keys @('Q') -DurationMs 20
Assert-Events 'K81:0,K81:2'
Reset-Fake
Invoke-PalworldHeldInput -Handle 123 -Keys @('LEFTCONTROL') -DurationMs 20 -CapturePath 'mock.png'
Assert-Events 'K162:0,capture,K162:2'
Reset-Fake
Invoke-PalworldHeldInput -Handle 123 -Keys @('F') -MouseButtons @('RIGHT') -DurationMs 20 -CapturePath 'mock.png'
Assert-Events 'cursor,K70:0,M8,capture,M16,K70:2'
Reset-Fake
[PalworldWindowNative]::DropAfter = 4
Assert-Rejected { Invoke-PalworldHeldInput -Handle 123 -Keys @('F') -MouseButtons @('RIGHT') -DurationMs 80 }
Assert-Events 'cursor,K70:0,M8,M16,K70:2'
Reset-Fake
$jumpResult = Invoke-PalworldJumpGlide -Handle 123 -CapturePath 'mock.png'
Assert-Events 'K32:0,K32:2,K32:0,K32:2,capture'
if ($jumpResult.pressCount -ne 2 -or $jumpResult.pressHoldMs -ne 80 -or
    $jumpResult.betweenPressMs -ne 350 -or $jumpResult.observationMs -ne 250 -or
    $jumpResult.elapsedInputMs -lt 750 -or $jumpResult.elapsedInputMs -gt 2000) {
    throw 'Jump/glide fixed timing or deadline did not match'
}
Reset-Fake
$jumpForward = Invoke-PalworldJumpGlide -Handle 123 -MoveForward -CapturePath 'mock.png'
Assert-Events 'K87:0,K32:0,K32:2,K32:0,K32:2,K87:2,capture'
if (-not $jumpForward.moveForward) { throw 'Forward request was not recorded' }
Reset-Fake
[PalworldWindowNative]::DropAfter = 4
Assert-Rejected { Invoke-PalworldJumpGlide -Handle 123 -MoveForward -CapturePath 'mock.png' }
Assert-Events 'K87:0,K32:0,K32:2,K87:2'
Reset-Fake
[PalworldWindowNative]::ThrowDownVk = 32
Assert-Rejected { Invoke-PalworldJumpGlide -Handle 123 -MoveForward -CapturePath 'mock.png' }
Assert-Events 'K87:0,K32:0,K32:2,K87:2'
Reset-Fake
$script:ownerPath = 'E:\Other\Palworld-Win64-Shipping.exe'
Assert-Rejected { Invoke-PalworldJumpGlide -Handle 123 -MoveForward }
Assert-Events ''
Reset-Fake
Invoke-PalworldRelativeLook -Handle 123 -DeltaX 0 -DeltaY 75
Assert-Events 'R0:75'
foreach($lookDelta in @(@(401,0),@(-401,0),@(0,401),@(0,-401),@(0,0))) {
    Reset-Fake
    Assert-Rejected { Invoke-PalworldRelativeLook -Handle 123 -DeltaX $lookDelta[0] -DeltaY $lookDelta[1] }
    Assert-Events ''
}
Reset-Fake
$script:ownerPath = 'E:\Other\Palworld-Win64-Shipping.exe'
Assert-Rejected { Invoke-PalworldRelativeLook -Handle 123 -DeltaX 0 -DeltaY 75 }
Assert-Events ''
Reset-Fake
[PalworldWindowNative]::DropAfter = 1
Assert-Rejected { Invoke-PalworldRelativeLook -Handle 123 -DeltaX 0 -DeltaY 75 }
Assert-Events ''
# Compile the actual interop declaration under a distinct name without ever
# calling SendInput. Only layout and argument rejections are evaluated.
$nativeAst = $ast.Find({param($n) $n -is [System.Management.Automation.Language.StringConstantExpressionAst] -and $n.Value -match 'public static class PalworldWindowNative'}, $true)
$nativeAuditText = $nativeAst.Value.Replace('PalworldWindowNative', 'PalworldLookLayoutAudit')
Add-Type -TypeDefinition $nativeAuditText
$expectedInputSize = if([IntPtr]::Size -eq 8){40}else{28}
$expectedMouseOffset = if([IntPtr]::Size -eq 8){8}else{4}
if([System.Runtime.InteropServices.Marshal]::SizeOf([type][PalworldLookLayoutAudit+INPUT]) -ne $expectedInputSize){throw 'INPUT ABI size mismatch'}
if([System.Runtime.InteropServices.Marshal]::OffsetOf([type][PalworldLookLayoutAudit+INPUT], 'mi').ToInt32() -ne $expectedMouseOffset){throw 'INPUT mouse union offset mismatch'}
Assert-Rejected { [PalworldLookLayoutAudit]::SendRelativeMouse(401,0) }
Assert-Rejected { [PalworldLookLayoutAudit]::SendRelativeMouse(0,0) }
Write-Output 'INPUT_SAFETY PASS parse=true keys_combo=true mouse_combo=true mixed_key_mouse=true mixed_focus_loss_released=true focus_loss_released=true native_failure_released=true invalid_no_input=true exact_owner_path=true held_capture_before_release=true jump_glide_fixed_timing=true jump_glide_forward=true jump_glide_failure_releases=true jump_glide_capture_after_release=true relative_look_bounds=true relative_look_scope=true sendinput_abi=true no_live_input=true'
