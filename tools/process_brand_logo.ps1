param(
  [string]$Source = 'E:\luoxiaohei-logo-assets\logo-master-1254x1254-transparent-corners.png'
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$pngPath = Join-Path $root 'assets\images\heiyao_logo.png'
$iconPaths = @(
  (Join-Path $root 'assets\heiyao.ico'),
  (Join-Path $root 'windows\runner\resources\app_icon.ico')
)
New-Item -ItemType Directory -Force -Path (Split-Path -Parent $pngPath) | Out-Null

Add-Type -AssemblyName System.Drawing
Add-Type -TypeDefinition @'
using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.IO;
using System.Linq;

public static class HeiyaoBrandAssets {
    public static void Build(string sourcePath, string pngPath, string[] icoPaths) {
        using (var source = new Bitmap(sourcePath)) {
            int minX = source.Width, minY = source.Height, maxX = -1, maxY = -1;
            for (int y = 0; y < source.Height; y++) {
                for (int x = 0; x < source.Width; x++) {
                    if (source.GetPixel(x, y).A > 4) {
                        if (x < minX) minX = x;
                        if (x > maxX) maxX = x;
                        if (y < minY) minY = y;
                        if (y > maxY) maxY = y;
                    }
                }
            }
            if (maxX < minX || maxY < minY) throw new InvalidDataException("Logo contains no visible pixels.");
            int side = Math.Min(maxX - minX + 1, maxY - minY + 1);
            int left = minX + ((maxX - minX + 1) - side) / 2;
            int top = minY + ((maxY - minY + 1) - side) / 2;
            var sourceRect = new Rectangle(left, top, side, side);
            using (var output = new Bitmap(512, 512, PixelFormat.Format32bppArgb)) {
                using (var graphics = Graphics.FromImage(output)) {
                    graphics.Clear(Color.Transparent);
                    graphics.CompositingMode = CompositingMode.SourceCopy;
                    graphics.CompositingQuality = CompositingQuality.HighQuality;
                    graphics.InterpolationMode = InterpolationMode.HighQualityBicubic;
                    graphics.PixelOffsetMode = PixelOffsetMode.HighQuality;
                    graphics.SmoothingMode = SmoothingMode.HighQuality;
                    graphics.DrawImage(source, new Rectangle(0, 0, 512, 512), sourceRect, GraphicsUnit.Pixel);
                }
                // Trim near-transparent white matte pixels and unmatte the remaining antialiased edge.
                for (int y = 0; y < 512; y++) {
                    for (int x = 0; x < 512; x++) {
                        Color c = output.GetPixel(x, y);
                        if (c.A == 0) continue;
                        if (c.A < 5) {
                            output.SetPixel(x, y, Color.Transparent);
                            continue;
                        }
                        if (c.A < 255) {
                            int a = c.A;
                            int r = Math.Max(0, Math.Min(255, (c.R * 255 - 255 * (255 - a)) / a));
                            int g = Math.Max(0, Math.Min(255, (c.G * 255 - 255 * (255 - a)) / a));
                            int b = Math.Max(0, Math.Min(255, (c.B * 255 - 255 * (255 - a)) / a));
                            output.SetPixel(x, y, Color.FromArgb(a, r, g, b));
                        }
                    }
                }
                output.Save(pngPath, ImageFormat.Png);
                int[] sizes = new int[] { 16, 24, 32, 48, 64, 128, 256 };
                byte[][] frames = sizes.Select(size => {
                    using (var frame = new Bitmap(size, size, PixelFormat.Format32bppArgb))
                    using (var graphics = Graphics.FromImage(frame))
                    using (var memory = new MemoryStream()) {
                        graphics.Clear(Color.Transparent);
                        graphics.CompositingMode = CompositingMode.SourceCopy;
                        graphics.CompositingQuality = CompositingQuality.HighQuality;
                        graphics.InterpolationMode = InterpolationMode.HighQualityBicubic;
                        graphics.PixelOffsetMode = PixelOffsetMode.HighQuality;
                        graphics.SmoothingMode = SmoothingMode.HighQuality;
                        graphics.DrawImage(output, new Rectangle(0, 0, size, size));
                        frame.Save(memory, ImageFormat.Png);
                        return memory.ToArray();
                    }
                }).ToArray();
                foreach (string icoPath in icoPaths) {
                    using (var stream = File.Create(icoPath))
                    using (var writer = new BinaryWriter(stream)) {
                        writer.Write((ushort)0); writer.Write((ushort)1); writer.Write((ushort)frames.Length);
                        int offset = 6 + frames.Length * 16;
                        for (int i = 0; i < frames.Length; i++) {
                            byte sizeByte = sizes[i] == 256 ? (byte)0 : (byte)sizes[i];
                            writer.Write(sizeByte); writer.Write(sizeByte); writer.Write((byte)0); writer.Write((byte)0);
                            writer.Write((ushort)1); writer.Write((ushort)32);
                            writer.Write((uint)frames[i].Length); writer.Write((uint)offset);
                            offset += frames[i].Length;
                        }
                        foreach (byte[] frame in frames) writer.Write(frame);
                    }
                }
            }
        }
    }
}
'@ -ReferencedAssemblies @('System.dll', 'System.Core.dll', 'System.Drawing.dll')

[HeiyaoBrandAssets]::Build($Source, $pngPath, $iconPaths)
$allOutputs = @($pngPath) + $iconPaths
Get-Item -LiteralPath $allOutputs | Select-Object FullName, Length
