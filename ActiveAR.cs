using System;

// The frame is gray8. DAR includes source SAR, so raster resize does not change the reported ratio.
public static class TrailerNamerActiveAR
{
    public sealed class Result
    {
        public string Kind = "UNCERTAIN";
        public string Reason = "";
        public double Ratio;
        public int Left, Top, Right, Bottom;
    }

    private static bool IsMatte(byte[] image, int offset, int count, int step)
    {
        long sum = 0, squares = 0;
        int lit = 0;
        for (int i = 0; i < count; i++, offset += step)
        {
            int level = image[offset];
            sum += level;
            squares += level * level;
            if (level > 16) lit++;
        }
        double mean = (double)sum / count;
        double variance = (double)squares / count - mean * mean;
        // Full-range conversion makes encoded black close to zero. A dark scene
        // still has a luminance floor or texture above this narrow matte range.
        return mean <= 8 && variance <= 18 && lit * 50 <= count;
    }

    private static int MatteDepth(int length, Func<int, bool> isMatte)
    {
        int depth = 0;
        while (depth < length && isMatte(depth)) depth++;
        return depth;
    }

    private static int TexturedTiles(byte[] image, int width, int left, int top,
        int right, int bottom, int columns, int rows)
    {
        int tiles = 0;
        for (int row = 0; row < rows; row++)
        for (int col = 0; col < columns; col++)
        {
            int x0 = left + (right - left) * col / columns;
            int x1 = left + (right - left) * (col + 1) / columns;
            int y0 = top + (bottom - top) * row / rows;
            int y1 = top + (bottom - top) * (row + 1) / rows;
            int lit = 0, textured = 0;
            int count = (x1 - x0) * (y1 - y0);
            for (int y = y0; y < y1; y++)
            for (int x = x0; x < x1; x++)
            {
                int i = y * width + x;
                int level = image[i];
                if (level > 19) lit++;
                if ((x > x0 && Math.Abs(level - image[i - 1]) >= 4) ||
                    (y > y0 && Math.Abs(level - image[i - width]) >= 4))
                    textured++;
            }
            if (lit * 8 >= count && textured * 20 >= count) tiles++;
        }
        return tiles;
    }

    public static Result Inspect(byte[] image, int w, int h, double dar)
    {
        var r = new Result();
        if (image == null || w < 32 || h < 32 || image.Length != w * h || dar <= 0)
        {
            r.Reason = "invalid sample";
            return r;
        }

        int inset = Math.Max(2, w / 25);
        int rowLength = w - 2 * inset;
        int top = MatteDepth(h / 3, y => IsMatte(image, y * w + inset, rowLength, 1));
        int bottom = MatteDepth(h / 3, y => IsMatte(image, (h - 1 - y) * w + inset, rowLength, 1));
        int middle = h / 4;
        int left = MatteDepth(w / 4, x => IsMatte(image, middle * w + x, h - 2 * middle, w));
        int right = MatteDepth(w / 4, x => IsMatte(image, middle * w + w - 1 - x, h - 2 * middle, w));
        r.Left = left;
        r.Right = w - 1 - right;
        r.Top = top;
        r.Bottom = h - 1 - bottom;
        r.Ratio = dar * ((double)(w - left - right) / w) / ((double)(h - top - bottom) / h);
        // True side mattes occupy both edges. A dark patch at one edge is common in normal shots.
        if ((Math.Min(left, right) >= w * .035 && left + right >= w * .09) ||
            Math.Max(left, right) >= w * .14)
        {
            r.Reason = "pillarbox or substantial lateral matte";
            return r;
        }

        // A few dark border pixels can come from encoding, resizing or the source aperture.
        if (Math.Max(top, bottom) >= h / 3 || Math.Abs(top - bottom) > Math.Max(4, h * .035))
        {
            r.Reason = "asymmetric or indeterminate horizontal matte";
            return r;
        }
        // Limit the effect of dark side content on the reported aspect unless both sides are coherent.
        r.Ratio = dar / ((double)(h - top - bottom) / h);
        int pictureTop = top + 2, pictureBottom = h - bottom - 2;
        if (r.Ratio >= 1.74 && r.Ratio <= 2.07)
        {
            int band = Math.Max(4, (pictureBottom - pictureTop) / 5);
            if (TexturedTiles(image, w, inset, pictureTop, w - inset, pictureBottom, 4, 3) < 6 ||
                TexturedTiles(image, w, inset, pictureTop, w - inset, pictureTop + band, 6, 1) < 2 ||
                TexturedTiles(image, w, inset, pictureBottom - band, w - inset, pictureBottom, 6, 1) < 2)
            {
                r.Reason = "insufficient picture texture across both bands";
                return r;
            }
            r.Kind = "TALL";
            r.Reason = "picture texture in both upper and lower bands";
        }
        else if (r.Ratio >= 2.10 && r.Ratio <= 2.75 &&
            Math.Min(top, bottom) >= h * .025 && top + bottom >= h * .07)
        {
            // The mattes establish the boundary even in a backlit or dark shot.
            // Require scene detail in both halves, away from the bars themselves.
            int mid = (pictureTop + pictureBottom) / 2;
            int upper = TexturedTiles(image, w, inset, pictureTop, w - inset, mid, 4, 2);
            int lower = TexturedTiles(image, w, inset, mid, w - inset, pictureBottom, 4, 2);
            if (upper == 0 || lower == 0 || upper + lower < 4)
            {
                r.Reason = "insufficient picture detail inside the horizontal mattes";
                return r;
            }
            r.Kind = "WIDE";
            r.Reason = "picture bounded by two horizontal mattes";
        }
        else r.Reason = "other effective aspect ratio";
        return r;
    }
}

