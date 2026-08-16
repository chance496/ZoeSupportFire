[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [int]$ProcessId,

    [Parameter(Mandatory = $true)]
    [string]$OutputPath,

    [int]$Seconds = 30,
    [int]$TargetHz = 20,
    [int]$CaptureX = 450,
    [int]$CaptureY = 120,
    [int]$CaptureWidth = 1000,
    [int]$CaptureHeight = 650
)

$ErrorActionPreference = "Stop"

if ($Seconds -lt 1) {
    throw "Seconds must be at least 1."
}

if ($TargetHz -lt 1 -or $TargetHz -gt 60) {
    throw "TargetHz must be between 1 and 60."
}

$outputDirectory = Split-Path -Parent $OutputPath
if ($outputDirectory) {
    New-Item -ItemType Directory -Force -Path $outputDirectory | Out-Null
}

$source = @'
using System;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
using System.Runtime.InteropServices;
using System.Threading;

public static class ZsfPalworldFrameCadenceProbe
{
    public static string Run(
        string csvPath,
        int processId,
        int captureX,
        int captureY,
        int captureWidth,
        int captureHeight,
        int seconds,
        int targetHz)
    {
        using (var bitmap = new Bitmap(captureWidth, captureHeight, PixelFormat.Format32bppArgb))
        using (var graphics = Graphics.FromImage(bitmap))
        using (var writer = new StreamWriter(csvPath, false))
        using (var process = Process.GetProcessById(processId))
        {
            writer.WriteLine("sample,elapsed_ms,interval_ms,capture_ms,frame_hash,same_as_previous,same_run,cpu_percent,working_set_mb,private_mb");

            var watch = Stopwatch.StartNew();
            var rectangle = new Rectangle(0, 0, captureWidth, captureHeight);
            var stepTicks = Stopwatch.Frequency / targetHz;
            long targetTicks = 0;
            long previousCaptureTicks = 0;
            var previousCpu = process.TotalProcessorTime;
            ulong previousHash = 0;
            byte[] pixels = null;

            int sample = 0;
            int duplicateCount = 0;
            int currentSameRun = 0;
            int maxSameRun = 0;
            int maxSameRunEndSample = -1;
            double maxIntervalMs = 0;
            double maxCaptureMs = 0;
            double minWorkingSetMb = double.MaxValue;
            double maxWorkingSetMb = 0;
            double minPrivateMb = double.MaxValue;
            double maxPrivateMb = 0;

            while (watch.Elapsed.TotalSeconds < seconds)
            {
                targetTicks += stepTicks;
                while (watch.ElapsedTicks < targetTicks)
                {
                    var remaining = targetTicks - watch.ElapsedTicks;
                    if (remaining > Stopwatch.Frequency / 500)
                    {
                        Thread.Sleep(1);
                    }
                    else
                    {
                        Thread.SpinWait(50);
                    }
                }

                var beforeCapture = watch.ElapsedTicks;
                graphics.CopyFromScreen(
                    captureX,
                    captureY,
                    0,
                    0,
                    new Size(captureWidth, captureHeight),
                    CopyPixelOperation.SourceCopy);
                var afterCapture = watch.ElapsedTicks;

                var data = bitmap.LockBits(rectangle, ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
                var byteCount = Math.Abs(data.Stride) * captureHeight;
                if (pixels == null || pixels.Length != byteCount)
                {
                    pixels = new byte[byteCount];
                }

                Marshal.Copy(data.Scan0, pixels, 0, byteCount);
                bitmap.UnlockBits(data);

                ulong frameHash = 1469598103934665603UL;
                for (var index = 0; index < byteCount; index += 32)
                {
                    frameHash ^= pixels[index];
                    frameHash *= 1099511628211UL;
                }

                process.Refresh();
                var currentCpu = process.TotalProcessorTime;
                var intervalMs = sample == 0
                    ? 0
                    : (afterCapture - previousCaptureTicks) * 1000.0 / Stopwatch.Frequency;
                var captureMs = (afterCapture - beforeCapture) * 1000.0 / Stopwatch.Frequency;
                var intervalSeconds = intervalMs / 1000.0;
                var cpuPercent = sample == 0 || intervalSeconds <= 0
                    ? 0
                    : (currentCpu - previousCpu).TotalSeconds / intervalSeconds / Environment.ProcessorCount * 100.0;
                var workingSetMb = process.WorkingSet64 / 1048576.0;
                var privateMb = process.PrivateMemorySize64 / 1048576.0;
                var sameAsPrevious = sample > 0 && frameHash == previousHash;

                if (sameAsPrevious)
                {
                    duplicateCount++;
                    currentSameRun++;
                    if (currentSameRun > maxSameRun)
                    {
                        maxSameRun = currentSameRun;
                        maxSameRunEndSample = sample;
                    }
                }
                else
                {
                    currentSameRun = 0;
                }

                if (intervalMs > maxIntervalMs) maxIntervalMs = intervalMs;
                if (captureMs > maxCaptureMs) maxCaptureMs = captureMs;
                if (workingSetMb < minWorkingSetMb) minWorkingSetMb = workingSetMb;
                if (workingSetMb > maxWorkingSetMb) maxWorkingSetMb = workingSetMb;
                if (privateMb < minPrivateMb) minPrivateMb = privateMb;
                if (privateMb > maxPrivateMb) maxPrivateMb = privateMb;

                writer.WriteLine(String.Format(
                    System.Globalization.CultureInfo.InvariantCulture,
                    "{0},{1:F3},{2:F3},{3:F3},{4:X16},{5},{6},{7:F3},{8:F3},{9:F3}",
                    sample,
                    afterCapture * 1000.0 / Stopwatch.Frequency,
                    intervalMs,
                    captureMs,
                    frameHash,
                    sameAsPrevious ? 1 : 0,
                    currentSameRun,
                    cpuPercent,
                    workingSetMb,
                    privateMb));

                previousCaptureTicks = afterCapture;
                previousCpu = currentCpu;
                previousHash = frameHash;
                sample++;
            }

            writer.Flush();
            var duplicateRatio = sample > 1 ? duplicateCount * 100.0 / (sample - 1) : 0;
            var maxSameRunMs = maxSameRun * 1000.0 / targetHz;
            var maxSameRunStartSample = maxSameRunEndSample < 0
                ? -1
                : maxSameRunEndSample - maxSameRun + 1;

            return "{" + String.Format(
                System.Globalization.CultureInfo.InvariantCulture,
                "\"samples\":{0},\"target_hz\":{1},\"duplicate_count\":{2},\"duplicate_ratio_percent\":{3:F3},\"max_same_run_frames\":{4},\"max_same_run_ms\":{5:F3},\"max_same_run_start_sample\":{6},\"max_same_run_end_sample\":{7},\"max_probe_interval_ms\":{8:F3},\"max_capture_ms\":{9:F3},\"working_set_min_mb\":{10:F3},\"working_set_max_mb\":{11:F3},\"private_min_mb\":{12:F3},\"private_max_mb\":{13:F3}",
                sample,
                targetHz,
                duplicateCount,
                duplicateRatio,
                maxSameRun,
                maxSameRunMs,
                maxSameRunStartSample,
                maxSameRunEndSample,
                maxIntervalMs,
                maxCaptureMs,
                minWorkingSetMb,
                maxWorkingSetMb,
                minPrivateMb,
                maxPrivateMb) + "}";
        }
    }
}
'@

Add-Type -TypeDefinition $source -ReferencedAssemblies @(
    "System.dll",
    "System.Core.dll",
    "System.Drawing.dll"
)

[ZsfPalworldFrameCadenceProbe]::Run(
    $OutputPath,
    $ProcessId,
    $CaptureX,
    $CaptureY,
    $CaptureWidth,
    $CaptureHeight,
    $Seconds,
    $TargetHz)
