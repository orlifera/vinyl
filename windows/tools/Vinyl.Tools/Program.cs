using SkiaSharp;
using Vinyl.Core;

// Usage:
//   vinyl-tools dump <dir>                 plates (+ composited frames) as PNGs, like VINYL_DUMP_PLATES
//   vinyl-tools frame <scene> <out.png> [artwork.png] [width height]
//   vinyl-tools diff <dirA> <dirB>         compare same-named PNGs (e.g. against the Mac app's dump)

// Never read the developer's own scene folder.
SceneAssets.UserRoot = Path.Combine(Path.GetTempPath(), "vinyl-tools-empty");

switch (args.FirstOrDefault())
{
    case "dump" when args.Length >= 2:
        PlaceholderPlates.Dump(args[1]);
        PlateDump.Frames(args[1]);
        Console.WriteLine($"wrote {args[1]}");
        return 0;

    case "frame" when args.Length >= 3:
    {
        var id = SceneIDs.FromRaw(args[1]) ?? throw new ArgumentException($"unknown scene {args[1]}");
        using var art = args.Length >= 4 ? SKImage.FromEncodedData(args[3]) : null;
        int w = args.Length >= 6 ? int.Parse(args[4]) : 1920, h = args.Length >= 6 ? int.Parse(args[5]) : 1080;
        var config = SceneConfig.Load(id);
        var baker = new SceneBaker(id, config, PlaceholderPlates.Plates(id, config), false,
                                   (float)Math.Clamp(Math.Max(w / 1920.0, h / 1080.0), 0.75, 2.0));
        using var frame = FrameRenderer.Render(baker, art, Array.Empty<SKImage>(), w, h);
        PlateDump.Write(frame, args[2]);
        Console.WriteLine($"wrote {args[2]}");
        return 0;
    }

    case "diff" when args.Length >= 3:
    {
        int worst = 0;
        foreach (var a in Directory.GetFiles(args[1], "*.png").OrderBy(p => p))
        {
            var b = Path.Combine(args[2], Path.GetFileName(a));
            if (!File.Exists(b)) continue;
            using var ia = SKBitmap.Decode(a);
            using var ib = SKBitmap.Decode(b);
            if (ia.Width != ib.Width || ia.Height != ib.Height)
            {
                Console.WriteLine($"{Path.GetFileName(a),-36} SIZE {ia.Width}x{ia.Height} vs {ib.Width}x{ib.Height}");
                worst = 2;
                continue;
            }
            double sum = 0; int max = 0; long off = 0;
            for (int y = 0; y < ia.Height; y++)
                for (int x = 0; x < ia.Width; x++)
                {
                    var p = ia.GetPixel(x, y); var q = ib.GetPixel(x, y);
                    int d = Math.Max(Math.Max(Math.Abs(p.Red - q.Red), Math.Abs(p.Green - q.Green)),
                                     Math.Max(Math.Abs(p.Blue - q.Blue), Math.Abs(p.Alpha - q.Alpha)));
                    sum += d; max = Math.Max(max, d);
                    if (d > 16) off++;
                }
            double mean = sum / (ia.Width * (double)ia.Height);
            double pct = 100.0 * off / (ia.Width * (double)ia.Height);
            Console.WriteLine($"{Path.GetFileName(a),-36} mean {mean,6:F2}  max {max,3}  >16: {pct,6:F2}%");
            if (mean > 4) worst = Math.Max(worst, 1);
        }
        return worst;
    }

    default:
        Console.Error.WriteLine("usage: vinyl-tools dump <dir> | frame <scene> <out.png> [art.png] [w h] | diff <dirA> <dirB>");
        return 64;
}
