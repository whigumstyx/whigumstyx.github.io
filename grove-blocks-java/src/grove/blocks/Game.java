package grove.blocks;

import java.awt.AWTException;
import java.awt.Cursor;
import java.awt.Graphics2D;
import java.awt.Point;
import java.awt.Robot;
import java.awt.Toolkit;
import java.awt.event.KeyEvent;
import java.awt.event.KeyListener;
import java.awt.event.MouseEvent;
import java.awt.event.MouseListener;
import java.awt.event.MouseMotionListener;
import java.awt.event.MouseWheelEvent;
import java.awt.event.MouseWheelListener;
import java.awt.image.BufferedImage;
import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import javax.imageio.ImageIO;
import javax.swing.JFrame;
import javax.swing.JPanel;
import javax.swing.SwingUtilities;
import javax.swing.Timer;

final class Game extends GameCore implements KeyListener, MouseListener, MouseMotionListener, MouseWheelListener {
    JFrame frame;
    Canvas canvas;
    Robot robot;
    boolean ignoreWarp;
    Path savePath;

    void boot() {
        bootWorld();
        savePath = Path.of(System.getProperty("user.home"), ".grove-blocks", "grove-blocks-java.txt");
        if (Files.isRegularFile(savePath)) {
            try {
                loadSaveText(Files.readString(savePath));
            } catch (IOException ignored) {
            }
        }
    }

    @Override
    void persistSave(String text) {
        if (savePath == null) return;
        try {
            Files.createDirectories(savePath.getParent());
            Files.writeString(savePath, text);
        } catch (IOException ignored) {
        }
    }

    void startWindow() {
        frame = new JFrame("Grove Blocks");
        canvas = new Canvas();
        frame.setDefaultCloseOperation(JFrame.EXIT_ON_CLOSE);
        frame.setContentPane(canvas);
        frame.setSize(960, 600);
        frame.setLocationRelativeTo(null);
        frame.setVisible(true);
        canvas.setFocusable(true);
        canvas.requestFocusInWindow();
        canvas.addKeyListener(this);
        canvas.addMouseListener(this);
        canvas.addMouseMotionListener(this);
        canvas.addMouseWheelListener(this);
        try {
            robot = new Robot();
        } catch (AWTException ignored) {
            robot = null;
        }
        Timer timer = new Timer(16, e -> tickFrame(0.016));
        timer.start();
    }

    void tickFrame(double dt) {
        if (playing) update(dt);
        if (canvas != null) canvas.repaint();
    }

    BufferedImage renderOffscreen(int w, int h) {
        viewW = w;
        viewH = h;
        renderer.resize(w, h);
        World.Hit aim = playing && screen == null ? aimed() : null;
        renderer.render(player, world, aim);
        BufferedImage out = AwtCanvas.rgbImage(renderer.pixels, w, h);
        Graphics2D g = out.createGraphics();
        gui.chooseScale(w, h);
        gui.hits.clear();
        gui.drawHud(new AwtCanvas(g), this, w, h);
        g.dispose();
        return out;
    }

    @Override
    void captureMouse() {
        if (canvas == null || screen != null) return;
        captured = true;
        canvas.setCursor(blankCursor());
    }

    @Override
    void releaseMouse() {
        captured = false;
        if (canvas != null) canvas.setCursor(Cursor.getDefaultCursor());
    }

    private Cursor blankCursor() {
        BufferedImage img = new BufferedImage(16, 16, BufferedImage.TYPE_INT_ARGB);
        return Toolkit.getDefaultToolkit().createCustomCursor(img, new Point(0, 0), "blank");
    }

    int smoke() throws IOException {
        playing = true;
        Path dir = Path.of(System.getProperty("grove.smoke.dir", "smoke-out"));
        Files.createDirectories(dir);
        BufferedImage worldShot = renderOffscreen(960, 540);
        ImageIO.write(worldShot, "png", dir.resolve("world-hotbar.png").toFile());
        openScreen(new Screen("inventory"));
        BufferedImage inv = renderOffscreen(960, 540);
        ImageIO.write(inv, "png", dir.resolve("inventory.png").toFile());
        closeScreen();

        int chestY = -1;
        int furnaceY = -1;
        int benchY = -1;
        for (int y = 1; y < World.SY; y++) {
            if (world.get(7, y, 7) == Catalog.CHEST) chestY = y;
            if (world.get(9, y, 8) == Catalog.FURNACE) furnaceY = y;
            if (world.get(8, y, 8) == Catalog.BENCH) benchY = y;
        }
        if (chestY < 0 || furnaceY < 0 || benchY < 0) {
            System.err.println("Shelter stations missing");
            return 2;
        }
        openStation(7, chestY, 7);
        ImageIO.write(renderOffscreen(960, 540), "png", dir.resolve("chest.png").toFile());
        closeScreen();
        openStation(9, furnaceY, 8);
        ImageIO.write(renderOffscreen(960, 540), "png", dir.resolve("furnace.png").toFile());
        closeScreen();
        openStation(8, benchY, 8);
        ImageIO.write(renderOffscreen(960, 540), "png", dir.resolve("bench.png").toFile());
        closeScreen();

        inventory.craft[0].id = Catalog.WOOD;
        inventory.craft[0].n = 1;
        Catalog.CraftHit hit = inventory.gridResult(inventory.craft, 2);
        if (hit == null || hit.recipe.out != Catalog.PLANKS) {
            System.err.println("Plank recipe failed");
            return 3;
        }
        inventory.craftOnce(inventory.craft, 2);
        if (inventory.cursor.id != Catalog.PLANKS || inventory.cursor.n != 4) {
            System.err.println("Craft output failed");
            return 4;
        }

        boolean cave = false;
        boolean ore = false;
        int stoneFloor = 0;
        for (int z = 0; z < World.SZ; z++) {
            for (int x = 0; x < World.SX; x++) {
                if (world.get(x, 0, z) == Catalog.STONE) stoneFloor++;
                for (int y = 1; y < 8; y++) {
                    if (world.get(x, y, z) == Catalog.AIR && world.columnTop(x, z) > y) cave = true;
                    int t = world.get(x, y, z);
                    if (t == Catalog.COAL_ORE || t == Catalog.IRON_ORE || t == Catalog.COPPER_ORE || t == Catalog.GOLD_ORE) ore = true;
                }
            }
        }
        if (stoneFloor != World.SX * World.SZ) {
            System.err.println("Stone floor missing");
            return 5;
        }
        if (!cave || !ore) {
            System.err.println("Caves or ore missing cave=" + cave + " ore=" + ore);
            return 6;
        }

        for (int i = 0; i < 30; i++) update(0.016);
        ImageIO.write(renderOffscreen(960, 540), "png", dir.resolve("after-ticks.png").toFile());
        System.out.println("smoke ok faces=" + "ready cave=" + cave + " ore=" + ore);
        return 0;
    }

    @Override
    public void keyPressed(KeyEvent e) {
        keyDown(e.getKeyCode());
    }

    @Override
    public void keyReleased(KeyEvent e) {
        keyUp(e.getKeyCode());
    }

    @Override
    public void keyTyped(KeyEvent e) {}

    @Override
    public void mousePressed(MouseEvent e) {
        canvas.requestFocusInWindow();
        pointerDown(e.getX(), e.getY(), e.getButton() == MouseEvent.BUTTON3 ? 3 : 1, e.isShiftDown());
    }

    @Override
    public void mouseReleased(MouseEvent e) {
        pointerUp(e.getButton() == MouseEvent.BUTTON3 ? 3 : e.getButton() == MouseEvent.BUTTON1 ? 1 : 0);
    }

    @Override
    public void mouseMoved(MouseEvent e) {
        look(e);
    }

    @Override
    public void mouseDragged(MouseEvent e) {
        look(e);
        pointerMove(e.getX(), e.getY());
    }

    private void look(MouseEvent e) {
        pointerMove(e.getX(), e.getY());
        if (!captured || screen != null || robot == null || canvas == null) return;
        if (ignoreWarp) {
            ignoreWarp = false;
            return;
        }
        int cx = canvas.getWidth() / 2;
        int cy = canvas.getHeight() / 2;
        int dx = e.getX() - cx;
        int dy = e.getY() - cy;
        if (dx == 0 && dy == 0) return;
        lookDelta(dx, dy);
        Point loc = canvas.getLocationOnScreen();
        ignoreWarp = true;
        robot.mouseMove(loc.x + cx, loc.y + cy);
    }

    @Override
    public void mouseWheelMoved(MouseWheelEvent e) {
        wheel(e.getWheelRotation());
    }

    @Override public void mouseClicked(MouseEvent e) {}
    @Override public void mouseEntered(MouseEvent e) {}
    @Override public void mouseExited(MouseEvent e) {}

    final class Canvas extends JPanel {
        @Override
        protected void paintComponent(java.awt.Graphics g) {
            super.paintComponent(g);
            viewW = getWidth();
            viewH = getHeight();
            renderer.resize(viewW, viewH);
            World.Hit aim = playing && screen == null ? aimed() : null;
            renderer.render(player, world, aim);
            g.drawImage(AwtCanvas.rgbImage(renderer.pixels, viewW, viewH), 0, 0, null);
            Graphics2D g2 = (Graphics2D) g;
            gui.chooseScale(viewW, viewH);
            gui.hits.clear();
            gui.drawHud(new AwtCanvas(g2), Game.this, viewW, viewH);
        }
    }

    static void launchWindow() {
        SwingUtilities.invokeLater(() -> {
            Game game = new Game();
            game.boot();
            game.startWindow();
        });
    }
}
