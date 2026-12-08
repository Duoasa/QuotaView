using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;

namespace QuotaView;

// True per-pixel alpha desktop pet window using Win32 UpdateLayeredWindow (WS_EX_LAYERED).
// Zero background box, zero border, zero DWM shadow halo — authentic oneko.js sprite animation.
internal sealed class CatPetWindow : Form
{
    readonly Host host;
    readonly Bitmap? sheet;
    readonly System.Windows.Forms.Timer animTimer = new() { Interval = 240 };
    int frameCount;
    int idleTicks;
    int dir = 1; // 1 = walking right (on right of island), -1 = walking left (on left of island)
    bool walking;
    bool paused;
    bool alert;
    bool shouldShow;
    Point currentPos;
    Size currentSize = new(BaseWidth, BaseHeight);
    Rectangle islandBounds;

    // Physical window dimensions (scaled by DPI)
    const int BaseWidth = 78;
    const int BaseHeight = 56;

    internal CatPetWindow(Host host)
    {
        this.host = host;
        Text = "喵坞 · Oneko";
        FormBorderStyle = FormBorderStyle.None;
        StartPosition = FormStartPosition.Manual;
        ShowInTaskbar = false;
        TopMost = true;
        Size = new Size(BaseWidth, BaseHeight);

        var spritePath = Path.Combine(host.Bridge.AppRoot, "dist", "assets", "oneko.gif");
        if (File.Exists(spritePath))
        {
            using var raw = new Bitmap(spritePath);
            sheet = new Bitmap(raw.Width, raw.Height, PixelFormat.Format32bppPArgb);
            using var g = Graphics.FromImage(sheet);
            g.DrawImage(raw, 0, 0, raw.Width, raw.Height);
        }

        MouseClick += (_, e) =>
        {
            if (e.Button == MouseButtons.Left)
                host.Bridge.Emit(new { id = "cat-pet", type = "toggle-pause" });
        };

        animTimer.Tick += (_, _) =>
        {
            frameCount++;
            if (walking || alert)
                idleTicks = 0;
            else
                idleTicks++;
            if (Visible)
                RenderLayered();
        };

        FormClosed += (_, _) =>
        {
            animTimer.Dispose();
            sheet?.Dispose();
        };

        _ = Handle;
    }

    protected override bool ShowWithoutActivation => true;

    protected override CreateParams CreateParams
    {
        get
        {
            var cp = base.CreateParams;
            // WS_EX_LAYERED (0x80000) | WS_EX_TOOLWINDOW (0x80) | WS_EX_NOACTIVATE (0x08000000)
            cp.ExStyle |= 0x00080000 | 0x00000080 | 0x08000000;
            return cp;
        }
    }

    internal void Sync(Rectangle island, int newDir, bool isWalking, bool isPaused, bool isAlert, bool visible)
    {
        islandBounds = island;
        bool stateChanged = dir != newDir || walking != isWalking || paused != isPaused || alert != isAlert;
        if (stateChanged)
        {
            dir = newDir >= 0 ? 1 : -1;
            walking = isWalking;
            paused = isPaused;
            alert = isAlert;
            if (walking || alert) idleTicks = 0;
        }
        shouldShow = visible && sheet != null;
        if (!shouldShow)
        {
            animTimer.Stop();
            if (Visible) Hide();
            return;
        }

        float scale = ScaleAt(island.Location);
        int w = Math.Max(64, (int)Math.Round(BaseWidth * scale));
        int h = Math.Max(48, (int)Math.Round(BaseHeight * scale));
        int overlap = (int)Math.Round(8 * scale);
        int x = dir >= 0 ? island.Right - overlap : island.Left - w + overlap;
        int y = island.Top + (int)Math.Round(2 * scale);

        // Keep cat inside the target monitor's horizontal bounds
        var screenBounds = Screen.FromPoint(new Point(island.Left + island.Width / 2, island.Top + 4)).Bounds;
        x = Math.Max(screenBounds.Left, Math.Min(screenBounds.Right - w, x));

        var nextPos = new Point(x, y);
        var nextSize = new Size(w, h);
        bool sizeChanged = currentSize != nextSize;
        bool moved = currentPos != nextPos;
        currentPos = nextPos;
        currentSize = nextSize;

        if (!Visible)
        {
            RenderLayered();
            SetWindowPos(Handle, new nint(-1), x, y, w, h, 0x0010 | 0x0040); // HWND_TOPMOST | SWP_NOACTIVATE | SWP_SHOWWINDOW
            animTimer.Start();
        }
        else if (stateChanged || sizeChanged)
        {
            RenderLayered();
            SetWindowPos(Handle, new nint(-1), 0, 0, 0, 0, 0x0001 | 0x0002 | 0x0010); // Keep HWND_TOPMOST
        }
        else if (moved)
        {
            // Fast path: move layered window without reallocating GDI bitmaps
            SetWindowPos(Handle, new nint(-1), x, y, 0, 0, 0x0001 | 0x0010); // SWP_NOSIZE | SWP_NOACTIVATE
        }
    }

    (int col, int row) PickSpriteTile()
    {
        // Standard adryd325/oneko.js 32x32 tile map (8x4 grid)
        if (alert) return (7, 3);
        if (walking)
        {
            int f = frameCount % 2;
            return dir >= 0
                ? (f == 0 ? (3, 0) : (3, 1))  // Running East (right)
                : (f == 0 ? (4, 2) : (4, 3)); // Running West (left)
        }
        // Cute idle -> scratch -> tired -> sleeping loop when resting
        if (paused || idleTicks > 26)
        {
            int sf = (frameCount / 3) % 2;
            return sf == 0 ? (2, 0) : (2, 1); // Sleeping curled up
        }
        if (idleTicks > 20) return (3, 2); // Yawning / tired
        if (idleTicks > 10 && idleTicks < 17)
        {
            int sc = frameCount % 3;
            return (5 + sc, 0); // Scratching ear
        }
        return (3, 3); // Sitting idle
    }

    void RenderLayered()
    {
        if (sheet == null || IsDisposed || !IsHandleCreated) return;
        var pos = currentPos;
        var sz = currentSize;
        if (sz.Width <= 0 || sz.Height <= 0) return;

        float scale = ScaleAt(pos);
        using var canvas = new Bitmap(sz.Width, sz.Height, PixelFormat.Format32bppPArgb);
        using (var g = Graphics.FromImage(canvas))
        {
            g.Clear(Color.Transparent);
            g.SmoothingMode = SmoothingMode.AntiAlias;

            int spriteSize = (int)Math.Round(48 * scale);
            int spriteX = dir >= 0 ? sz.Width - spriteSize - (int)Math.Round(2 * scale) : (int)Math.Round(2 * scale);
            int spriteY = Math.Max(0, (sz.Height - spriteSize) / 2);

            // Draw delicate glowing pulling rope connecting island edge to the cat
            float ropeY = spriteY + spriteSize * 0.58f;
            float rStartX = dir >= 0 ? 1f : sz.Width - 1f;
            float rEndX = dir >= 0 ? spriteX + spriteSize * 0.24f : spriteX + spriteSize * 0.76f;
            float midX = (rStartX + rEndX) / 2f;
            float sag = walking ? 2.2f * scale : 5.5f * scale;

            using var ropePath = new GraphicsPath();
            ropePath.AddBezier(rStartX, ropeY, midX, ropeY + sag, midX, ropeY + sag, rEndX, ropeY + 1.5f * scale);
            using var ropeGlow = new Pen(Color.FromArgb(110, 88, 166, 255), 3.6f * scale) { StartCap = LineCap.Round, EndCap = LineCap.Round };
            using var ropeCore = new Pen(Color.FromArgb(235, 224, 236, 255), 1.8f * scale) { StartCap = LineCap.Round, EndCap = LineCap.Round };
            g.DrawPath(ropeGlow, ropePath);
            g.DrawPath(ropeCore, ropePath);

            // Draw crisp nearest-neighbor pixel-art Oneko frame
            var (col, row) = PickSpriteTile();
            var src = new Rectangle(col * 32, row * 32, 32, 32);
            var dst = new Rectangle(spriteX, spriteY, spriteSize, spriteSize);
            g.InterpolationMode = InterpolationMode.NearestNeighbor;
            g.PixelOffsetMode = PixelOffsetMode.Half;
            g.DrawImage(sheet, dst, src, GraphicsUnit.Pixel);
        }

        // Push 32-bit premultiplied alpha bitmap directly to Win32 Layered Window
        nint screenDc = GetDC(0);
        nint memDc = CreateCompatibleDC(screenDc);
        nint hBitmap = canvas.GetHbitmap(Color.FromArgb(0));
        nint oldBitmap = SelectObject(memDc, hBitmap);
        try
        {
            var ptSrc = new POINT { X = 0, Y = 0 };
            var ptDst = new POINT { X = pos.X, Y = pos.Y };
            var winSize = new SIZE { CX = sz.Width, CY = sz.Height };
            var blend = new BLENDFUNCTION
            {
                BlendOp = 0, // AC_SRC_OVER
                BlendFlags = 0,
                SourceConstantAlpha = 255,
                AlphaFormat = 1 // AC_SRC_ALPHA
            };
            UpdateLayeredWindow(Handle, screenDc, ref ptDst, ref winSize, memDc, ref ptSrc, 0, ref blend, 2 /* ULW_ALPHA */);
        }
        finally
        {
            SelectObject(memDc, oldBitmap);
            DeleteObject(hBitmap);
            DeleteDC(memDc);
            ReleaseDC(0, screenDc);
        }
    }

    [StructLayout(LayoutKind.Sequential)] struct POINT { public int X, Y; }
    [StructLayout(LayoutKind.Sequential)] struct SIZE { public int CX, CY; }
    [StructLayout(LayoutKind.Sequential, Pack = 1)]
    struct BLENDFUNCTION { public byte BlendOp, BlendFlags, SourceConstantAlpha, AlphaFormat; }

    static float ScaleAt(Point pt)
    {
        var monitor = MonitorFromPoint(pt, 2);
        return GetDpiForMonitor(monitor, 0, out uint x, out _) == 0 && x > 0 ? x / 96f : 1f;
    }

    [DllImport("user32.dll")] static extern nint MonitorFromPoint(Point p, uint flags);
    [DllImport("shcore.dll")] static extern int GetDpiForMonitor(nint monitor, int type, out uint x, out uint y);
    [DllImport("user32.dll")] static extern bool SetWindowPos(nint hWnd, nint hWndInsertAfter, int X, int Y, int cx, int cy, uint uFlags);
    [DllImport("user32.dll")] static extern bool ShowWindow(nint h, int cmd);
    [DllImport("user32.dll")] static extern nint GetDC(nint hWnd);
    [DllImport("user32.dll")] static extern int ReleaseDC(nint hWnd, nint hDC);
    [DllImport("gdi32.dll")] static extern nint CreateCompatibleDC(nint hDC);
    [DllImport("gdi32.dll")] static extern bool DeleteDC(nint hdc);
    [DllImport("gdi32.dll")] static extern nint SelectObject(nint hDC, nint hObject);
    [DllImport("gdi32.dll")] static extern bool DeleteObject(nint hObject);
    [DllImport("user32.dll")]
    static extern bool UpdateLayeredWindow(
        nint hwnd, nint hdcDst, ref POINT pptDst, ref SIZE psize,
        nint hdcSrc, ref POINT pptSrc, int crKey, ref BLENDFUNCTION pblend, int dwFlags);
}
