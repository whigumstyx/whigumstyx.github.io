package grove.blocks;

/** Drawing surface for the Grove Blocks HUD. Desktop uses AWT; the browser build paints pixels. */
interface PixelCanvas {
    void setRGB(int rgb);

    void fillRect(int x, int y, int w, int h);

    void drawRect(int x, int y, int w, int h);

    void fillRoundRect(int x, int y, int w, int h, int arcW, int arcH);

    void drawImage(Sprite image, int x, int y, int w, int h);

    void drawImage(Sprite image, int dx1, int dy1, int dx2, int dy2, int sx1, int sy1, int sx2, int sy2);

    void setFont(int style, int size, boolean mono);

    int stringWidth(String text);

    void drawString(String text, int x, int y);
}
