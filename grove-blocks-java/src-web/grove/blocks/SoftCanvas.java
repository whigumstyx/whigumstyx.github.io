package grove.blocks;

/** Browser HUD painter. Draws into the same pixel buffer as the 3D view. */
final class SoftCanvas implements PixelCanvas {
    int[] pixels;
    int width;
    int height;
    int color = 0xFFFFFFFF;
    int fontSize = 13;
    boolean bold;
    boolean mono;

    void begin(int[] world, int width, int height) {
        this.width = width;
        this.height = height;
        if (pixels == null || pixels.length != width * height) pixels = new int[width * height];
        System.arraycopy(world, 0, pixels, 0, width * height);
    }

    @Override
    public void setRGB(int rgb) {
        color = rgb;
    }

    @Override
    public void fillRect(int x, int y, int w, int h) {
        int x0 = Math.max(0, x);
        int y0 = Math.max(0, y);
        int x1 = Math.min(width, x + w);
        int y1 = Math.min(height, y + h);
        for (int yy = y0; yy < y1; yy++) {
            int row = yy * width;
            for (int xx = x0; xx < x1; xx++) blend(row + xx, color);
        }
    }

    @Override
    public void drawRect(int x, int y, int w, int h) {
        fillRect(x, y, w + 1, 1);
        fillRect(x, y + h, w + 1, 1);
        fillRect(x, y, 1, h + 1);
        fillRect(x + w, y, 1, h + 1);
    }

    @Override
    public void fillRoundRect(int x, int y, int w, int h, int arcW, int arcH) {
        fillRect(x, y, w, h);
    }

    @Override
    public void drawImage(Sprite image, int x, int y, int w, int h) {
        drawImage(image, x, y, x + w, y + h, 0, 0, image.width, image.height);
    }

    @Override
    public void drawImage(Sprite image, int dx1, int dy1, int dx2, int dy2, int sx1, int sy1, int sx2, int sy2) {
        int dw = dx2 - dx1;
        int dh = dy2 - dy1;
        int sw = Math.max(1, sx2 - sx1);
        int sh = Math.max(1, sy2 - sy1);
        if (dw == 0 || dh == 0) return;
        for (int y = 0; y < dh; y++) {
            int sy = sy1 + y * sh / dh;
            int dy = dy1 + y;
            if (dy < 0 || dy >= height || sy < 0 || sy >= image.height) continue;
            for (int x = 0; x < dw; x++) {
                int sx = sx1 + x * sw / dw;
                int dx = dx1 + x;
                if (dx < 0 || dx >= width || sx < 0 || sx >= image.width) continue;
                blend(dx + dy * width, image.pixels[sx + sy * image.width]);
            }
        }
    }

    @Override
    public void setFont(int style, int size, boolean mono) {
        this.bold = style == Gui.BOLD;
        this.fontSize = Math.max(8, size);
        this.mono = mono;
    }

    @Override
    public int stringWidth(String text) {
        return text.length() * glyphWidth();
    }

    @Override
    public void drawString(String text, int x, int y) {
        int gw = glyphWidth();
        int gh = Math.max(7, fontSize);
        int top = y - gh + 2;
        for (int i = 0; i < text.length(); i++) {
            drawGlyph(text.charAt(i), x + i * gw, top, gw, gh);
        }
    }

    private int glyphWidth() {
        return Math.max(5, (fontSize * (mono ? 6 : 5)) / 10);
    }

    private void drawGlyph(char ch, int x, int y, int gw, int gh) {
        long bits = glyph(ch);
        for (int row = 0; row < 7; row++) {
            int line = (int) ((bits >> ((6 - row) * 5)) & 31);
            for (int col = 0; col < 5; col++) {
                if (((line >> (4 - col)) & 1) == 0) continue;
                int px = x + col * gw / 5;
                int py = y + row * gh / 7;
                int pw = Math.max(1, gw / 5);
                int ph = Math.max(1, gh / 7);
                fillRect(px, py, bold ? pw + 1 : pw, ph);
            }
        }
    }

    private void blend(int index, int src) {
        int a = (src >>> 24) & 255;
        if (a == 0) return;
        if (a == 255) {
            pixels[index] = src | 0xFF000000;
            return;
        }
        int dst = pixels[index];
        int ia = 255 - a;
        int r = (((src >> 16) & 255) * a + ((dst >> 16) & 255) * ia) / 255;
        int g = (((src >> 8) & 255) * a + ((dst >> 8) & 255) * ia) / 255;
        int b = ((src & 255) * a + (dst & 255) * ia) / 255;
        pixels[index] = 0xFF000000 | (r << 16) | (g << 8) | b;
    }

    private static long glyph(char ch) {
        if (ch >= 'a' && ch <= 'z') ch = (char) (ch - 32);
        switch (ch) {
            case ' ': return 0;
            case '!': return 0b00100_00100_00100_00100_00100_00000_00100L;
            case '"': return 0b01010_01010_00000_00000_00000_00000_00000L;
            case '#': return 0b01010_11111_01010_01010_11111_01010_00000L;
            case '\'': return 0b00100_00100_00000_00000_00000_00000_00000L;
            case '(': return 0b00010_00100_01000_01000_01000_00100_00010L;
            case ')': return 0b01000_00100_00010_00010_00010_00100_01000L;
            case '+': return 0b00000_00100_00100_11111_00100_00100_00000L;
            case ',': return 0b00000_00000_00000_00000_00100_00100_01000L;
            case '-': return 0b00000_00000_00000_11111_00000_00000_00000L;
            case '.': return 0b00000_00000_00000_00000_00000_00000_00100L;
            case '/': return 0b00001_00010_00010_00100_01000_01000_10000L;
            case '0': return 0b01110_10001_10011_10101_11001_10001_01110L;
            case '1': return 0b00100_01100_00100_00100_00100_00100_01110L;
            case '2': return 0b01110_10001_00001_00010_00100_01000_11111L;
            case '3': return 0b11110_00001_00001_01110_00001_00001_11110L;
            case '4': return 0b00010_00110_01010_10010_11111_00010_00010L;
            case '5': return 0b11111_10000_11110_00001_00001_10001_01110L;
            case '6': return 0b01110_10000_10000_11110_10001_10001_01110L;
            case '7': return 0b11111_00001_00010_00100_01000_01000_01000L;
            case '8': return 0b01110_10001_10001_01110_10001_10001_01110L;
            case '9': return 0b01110_10001_10001_01111_00001_00001_01110L;
            case ':': return 0b00000_00100_00000_00000_00100_00000_00000L;
            case 'A': return 0b01110_10001_10001_11111_10001_10001_10001L;
            case 'B': return 0b11110_10001_10001_11110_10001_10001_11110L;
            case 'C': return 0b01110_10001_10000_10000_10000_10001_01110L;
            case 'D': return 0b11110_10001_10001_10001_10001_10001_11110L;
            case 'E': return 0b11111_10000_10000_11110_10000_10000_11111L;
            case 'F': return 0b11111_10000_10000_11110_10000_10000_10000L;
            case 'G': return 0b01110_10001_10000_10111_10001_10001_01110L;
            case 'H': return 0b10001_10001_10001_11111_10001_10001_10001L;
            case 'I': return 0b01110_00100_00100_00100_00100_00100_01110L;
            case 'J': return 0b00111_00010_00010_00010_00010_10010_01100L;
            case 'K': return 0b10001_10010_10100_11000_10100_10010_10001L;
            case 'L': return 0b10000_10000_10000_10000_10000_10000_11111L;
            case 'M': return 0b10001_11011_10101_10101_10001_10001_10001L;
            case 'N': return 0b10001_11001_10101_10011_10001_10001_10001L;
            case 'O': return 0b01110_10001_10001_10001_10001_10001_01110L;
            case 'P': return 0b11110_10001_10001_11110_10000_10000_10000L;
            case 'Q': return 0b01110_10001_10001_10001_10101_10010_01101L;
            case 'R': return 0b11110_10001_10001_11110_10100_10010_10001L;
            case 'S': return 0b01111_10000_10000_01110_00001_00001_11110L;
            case 'T': return 0b11111_00100_00100_00100_00100_00100_00100L;
            case 'U': return 0b10001_10001_10001_10001_10001_10001_01110L;
            case 'V': return 0b10001_10001_10001_10001_10001_01010_00100L;
            case 'W': return 0b10001_10001_10001_10101_10101_10101_01010L;
            case 'X': return 0b10001_10001_01010_00100_01010_10001_10001L;
            case 'Y': return 0b10001_10001_01010_00100_00100_00100_00100L;
            case 'Z': return 0b11111_00001_00010_00100_01000_10000_11111L;
            default: return 0b11111_10001_10001_10001_10001_10001_11111L;
        }
    }
}
