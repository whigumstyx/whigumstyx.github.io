package grove.blocks;

import java.awt.Color;
import java.awt.Font;
import java.awt.Graphics2D;
import java.awt.RenderingHints;
import java.awt.image.BufferedImage;

/** Desktop HUD painter. */
final class AwtCanvas implements PixelCanvas {
    private final Graphics2D g;

    AwtCanvas(Graphics2D g) {
        this.g = g;
        g.setRenderingHint(RenderingHints.KEY_INTERPOLATION, RenderingHints.VALUE_INTERPOLATION_NEAREST_NEIGHBOR);
    }

    @Override
    public void setRGB(int rgb) {
        g.setColor(new Color(rgb, true));
    }

    @Override
    public void fillRect(int x, int y, int w, int h) {
        g.fillRect(x, y, w, h);
    }

    @Override
    public void drawRect(int x, int y, int w, int h) {
        g.drawRect(x, y, w, h);
    }

    @Override
    public void fillRoundRect(int x, int y, int w, int h, int arcW, int arcH) {
        g.fillRoundRect(x, y, w, h, arcW, arcH);
    }

    @Override
    public void drawImage(Sprite image, int x, int y, int w, int h) {
        g.drawImage(toImage(image), x, y, w, h, null);
    }

    @Override
    public void drawImage(Sprite image, int dx1, int dy1, int dx2, int dy2, int sx1, int sy1, int sx2, int sy2) {
        g.drawImage(toImage(image), dx1, dy1, dx2, dy2, sx1, sy1, sx2, sy2, null);
    }

    @Override
    public void setFont(int style, int size, boolean mono) {
        g.setFont(new Font(mono ? Font.MONOSPACED : Font.SANS_SERIF, style, size));
    }

    @Override
    public int stringWidth(String text) {
        return g.getFontMetrics().stringWidth(text);
    }

    @Override
    public void drawString(String text, int x, int y) {
        g.drawString(text, x, y);
    }

    static BufferedImage toImage(Sprite sprite) {
        BufferedImage image = new BufferedImage(sprite.width, sprite.height, BufferedImage.TYPE_INT_ARGB);
        image.setRGB(0, 0, sprite.width, sprite.height, sprite.pixels, 0, sprite.width);
        return image;
    }

    static BufferedImage rgbImage(int[] pixels, int width, int height) {
        BufferedImage image = new BufferedImage(width, height, BufferedImage.TYPE_INT_RGB);
        image.setRGB(0, 0, width, height, pixels, 0, width);
        return image;
    }
}
