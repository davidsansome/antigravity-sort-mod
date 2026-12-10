<#
.SYNOPSIS
    Generates a distinct emerald-green + orange descending-sort-badge AppIcon.ico
    from the installed Antigravity.exe icon (Windows equivalent of make-icon.py).
#>
param(
    [string]$AntigravityExe = "",
    [string]$OutputIco = ""
)

$ErrorActionPreference = "Stop"

$RepoDir = Split-Path -Parent $PSScriptRoot
$BuildDir = Join-Path $RepoDir "build"
if (-not (Test-Path $BuildDir)) {
    New-Item -ItemType Directory -Path $BuildDir -Force | Out-Null
}

if (-not $OutputIco) {
    $OutputIco = Join-Path $BuildDir "AppIcon.ico"
}

if (-not $AntigravityExe) {
    $candidates = @(
        $env:AGY_EXE,
        (Join-Path $env:LOCALAPPDATA "Programs\antigravity\Antigravity.exe"),
        (Join-Path $env:LOCALAPPDATA "Programs\Antigravity\Antigravity.exe"),
        (Join-Path $env:ProgramFiles "Antigravity\Antigravity.exe")
    ) | Where-Object { $_ -and (Test-Path $_) }
    $AntigravityExe = $candidates | Select-Object -First 1
}

if (-not $AntigravityExe -or -not (Test-Path $AntigravityExe)) {
    throw "Could not find Antigravity.exe. Pass -AntigravityExe <path> or set AGY_EXE."
}

Add-Type -AssemblyName System.Drawing

$helperSource = @"
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.IO;
using System.Runtime.InteropServices;

public static class IconBuilder
{
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern uint PrivateExtractIcons(
        string lpszFile,
        int nIconIndex,
        int cxIcon,
        int cyIcon,
        IntPtr[] phicon,
        uint[] piconid,
        uint nIcons,
        uint flags);

    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool DestroyIcon(IntPtr hIcon);

    private static Bitmap ExtractHighResIcon(string exePath)
    {
        IntPtr[] handles = new IntPtr[1];
        uint[] ids = new uint[1];
        uint count = PrivateExtractIcons(exePath, 0, 256, 256, handles, ids, 1, 0);
        if (count > 0 && handles[0] != IntPtr.Zero)
        {
            try
            {
                using (Icon ic = Icon.FromHandle(handles[0]))
                {
                    return new Bitmap(ic.ToBitmap());
                }
            }
            finally
            {
                DestroyIcon(handles[0]);
            }
        }

        using (Icon fallback = Icon.ExtractAssociatedIcon(exePath))
        {
            if (fallback == null)
                throw new InvalidOperationException("Failed to extract icon from " + exePath);
            return new Bitmap(fallback.ToBitmap());
        }
    }

    private static GraphicsPath RoundedRect(float x, float y, float w, float h, float r)
    {
        float d = Math.Min(r * 2f, Math.Min(w, h));
        GraphicsPath path = new GraphicsPath();
        path.AddArc(x, y, d, d, 180, 90);
        path.AddArc(x + w - d, y, d, d, 270, 90);
        path.AddArc(x + w - d, y + h - d, d, d, 0, 90);
        path.AddArc(x, y + h - d, d, d, 90, 90);
        path.CloseFigure();
        return path;
    }

    private static byte LerpByte(byte a, byte b, float t)
    {
        int v = (int)Math.Round(a + (b - a) * t);
        if (v < 0) return 0;
        if (v > 255) return 255;
        return (byte)v;
    }

    private static Color Colorize3(float gray01, Color black, Color mid, Color white)
    {
        if (gray01 <= 0.5f)
        {
            float t = gray01 * 2f;
            return Color.FromArgb(255,
                LerpByte(black.R, mid.R, t),
                LerpByte(black.G, mid.G, t),
                LerpByte(black.B, mid.B, t));
        }
        else
        {
            float t = (gray01 - 0.5f) * 2f;
            return Color.FromArgb(255,
                LerpByte(mid.R, white.R, t),
                LerpByte(mid.G, white.G, t),
                LerpByte(mid.B, white.B, t));
        }
    }

    public static void BuildIcon(string exePath, string outIcoPath)
    {
        const int Size = 1024;
        Color cBlack = Color.FromArgb(0x06, 0x3B, 0x2C);
        Color cMid   = Color.FromArgb(0x10, 0xB9, 0x81);
        Color cWhite = Color.FromArgb(0xEC, 0xFD, 0xF5);

        using (Bitmap raw = ExtractHighResIcon(exePath))
        using (Bitmap canvas = new Bitmap(Size, Size, PixelFormat.Format32bppArgb))
        {
            using (Graphics g = Graphics.FromImage(canvas))
            {
                g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                g.SmoothingMode = SmoothingMode.HighQuality;
                g.PixelOffsetMode = PixelOffsetMode.HighQuality;
                g.CompositingQuality = CompositingQuality.HighQuality;
                g.Clear(Color.Transparent);
                g.DrawImage(raw, 0, 0, Size, Size);
            }

            // Recolor to emerald/teal (matches make-icon.py: 82% blend, original alpha preserved)
            Rectangle rect = new Rectangle(0, 0, Size, Size);
            BitmapData bd = canvas.LockBits(rect, ImageLockMode.ReadWrite, PixelFormat.Format32bppArgb);
            try
            {
                int byteCount = Math.Abs(bd.Stride) * Size;
                byte[] pixels = new byte[byteCount];
                Marshal.Copy(bd.Scan0, pixels, 0, byteCount);

                const float blend = 0.82f;
                const float invBlend = 1f - blend;

                for (int i = 0; i < byteCount; i += 4)
                {
                    byte b = pixels[i];
                    byte g = pixels[i + 1];
                    byte r = pixels[i + 2];
                    byte a = pixels[i + 3];
                    if (a == 0) continue;

                    float gray = (0.299f * r + 0.587f * g + 0.114f * b) / 255f;
                    Color tinted = Colorize3(gray, cBlack, cMid, cWhite);

                    pixels[i]     = (byte)Math.Round(b * invBlend + tinted.B * blend);
                    pixels[i + 1] = (byte)Math.Round(g * invBlend + tinted.G * blend);
                    pixels[i + 2] = (byte)Math.Round(r * invBlend + tinted.R * blend);
                }

                Marshal.Copy(pixels, 0, bd.Scan0, byteCount);
            }
            finally
            {
                canvas.UnlockBits(bd);
            }

            // Draw orange circular descending-sort badge in bottom-right corner
            using (Graphics g = Graphics.FromImage(canvas))
            {
                g.SmoothingMode = SmoothingMode.AntiAlias;
                g.PixelOffsetMode = PixelOffsetMode.HighQuality;

                float cx = 755f, cy = 755f, rad = 200f;
                using (Brush whiteBrush = new SolidBrush(Color.White))
                using (Brush orangeBrush = new SolidBrush(Color.FromArgb(255, 245, 130, 11)))
                {
                    float outerR = rad + 18f;
                    g.FillEllipse(whiteBrush, cx - outerR, cy - outerR, outerR * 2f, outerR * 2f);
                    g.FillEllipse(orangeBrush, cx - rad, cy - rad, rad * 2f, rad * 2f);

                    float barX = cx - 108f;
                    float barH = 28f;
                    float barR = 14f;
                    float[][] bars = new float[][] {
                        new float[] { cy - 82f, 135f },
                        new float[] { cy - 14f, 95f },
                        new float[] { cy + 54f, 55f }
                    };
                    foreach (var bar in bars)
                    {
                        using (GraphicsPath p = RoundedRect(barX, bar[0], bar[1], barH, barR))
                            g.FillPath(whiteBrush, p);
                    }

                    float ax = cx + 68f;
                    using (GraphicsPath stem = RoundedRect(ax - 14f, cy - 84f, 28f, 136f, 12f))
                        g.FillPath(whiteBrush, stem);

                    PointF[] arrow = new PointF[] {
                        new PointF(ax - 44f, cy + 28f),
                        new PointF(ax + 44f, cy + 28f),
                        new PointF(ax, cy + 88f)
                    };
                    g.FillPolygon(whiteBrush, arrow);
                }
            }

            // Write multi-resolution PNG-encoded ICO (supported natively by Windows Vista+)
            int[] sizes = new int[] { 16, 24, 32, 48, 64, 128, 256 };
            List<byte[]> pngChunks = new List<byte[]>();
            foreach (int sz in sizes)
            {
                using (Bitmap resized = new Bitmap(sz, sz, PixelFormat.Format32bppArgb))
                using (Graphics g = Graphics.FromImage(resized))
                using (MemoryStream ms = new MemoryStream())
                {
                    g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                    g.SmoothingMode = SmoothingMode.HighQuality;
                    g.PixelOffsetMode = PixelOffsetMode.HighQuality;
                    g.CompositingQuality = CompositingQuality.HighQuality;
                    g.Clear(Color.Transparent);
                    g.DrawImage(canvas, 0, 0, sz, sz);
                    resized.Save(ms, ImageFormat.Png);
                    pngChunks.Add(ms.ToArray());
                }
            }

            string outDir = Path.GetDirectoryName(Path.GetFullPath(outIcoPath));
            if (!string.IsNullOrEmpty(outDir) && !Directory.Exists(outDir))
                Directory.CreateDirectory(outDir);

            using (FileStream fs = new FileStream(outIcoPath, FileMode.Create, FileAccess.Write))
            using (BinaryWriter bw = new BinaryWriter(fs))
            {
                // ICONDIR header
                bw.Write((ushort)0);                  // reserved
                bw.Write((ushort)1);                  // type = ICO
                bw.Write((ushort)sizes.Length);       // count

                int offset = 6 + 16 * sizes.Length;
                for (int i = 0; i < sizes.Length; i++)
                {
                    int sz = sizes[i];
                    byte[] data = pngChunks[i];
                    bw.Write((byte)(sz >= 256 ? 0 : sz)); // width (0 = 256)
                    bw.Write((byte)(sz >= 256 ? 0 : sz)); // height (0 = 256)
                    bw.Write((byte)0);                    // color palette
                    bw.Write((byte)0);                    // reserved
                    bw.Write((ushort)1);                  // color planes
                    bw.Write((ushort)32);                 // bits per pixel
                    bw.Write((uint)data.Length);          // image data size
                    bw.Write((uint)offset);               // image data offset
                    offset += data.Length;
                }

                for (int i = 0; i < pngChunks.Count; i++)
                {
                    bw.Write(pngChunks[i]);
                }
            }
        }
    }
}
"@

Add-Type -TypeDefinition $helperSource -ReferencedAssemblies System.Drawing
[IconBuilder]::BuildIcon($AntigravityExe, $OutputIco)
Write-Host "Generated $OutputIco"
