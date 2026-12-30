package grove.blocks;

/** Pixel image used by the desktop window and the browser build. */
final class Sprite {
    final int width;
    final int height;
    final int[] pixels;

    Sprite(int width, int height) {
        this.width = width;
        this.height = height;
        this.pixels = new int[width * height];
    }

    int getWidth() {
        return width;
    }

    int getHeight() {
        return height;
    }

    int getRGB(int x, int y) {
        return pixels[x + y * width];
    }

    void setRGB(int x, int y, int color) {
        if (x < 0 || y < 0 || x >= width || y >= height) return;
        pixels[x + y * width] = color;
    }
}
