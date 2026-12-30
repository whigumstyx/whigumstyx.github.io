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
import java.util.HashSet;
import java.util.Set;
import javax.imageio.ImageIO;
import javax.swing.JFrame;
import javax.swing.JPanel;
import javax.swing.SwingUtilities;
import javax.swing.Timer;

final class Game implements KeyListener, MouseListener, MouseMotionListener, MouseWheelListener {
    static final int SHIFT_TAP = 320;

    final World world = new World();
    final Player player = new Player();
    final Inventory inventory = new Inventory();
    final Textures textures = new Textures();
    final Renderer renderer = new Renderer(textures);
    final Gui gui = new Gui(textures);
    final Set<Integer> keys = new HashSet<>();

    boolean playing;
    boolean flying;
    boolean mouseLeft;
    boolean mouseRight;
    boolean captured;
    boolean suppressShift;
    long lastShiftTap;
    long miningStart;
    String miningKey;
    long placeAt;
    Screen screen;
    int mouseX;
    int mouseY;
    int viewW = 960;
    int viewH = 540;
    String hoverKey = "";
    JFrame frame;
    Canvas canvas;
    Robot robot;
    boolean ignoreWarp;
    Path savePath;

    static final class Screen {
        final String kind;
        final int x, y, z;

        Screen(String kind) {
            this(kind, -1, -1, -1);
        }

        Screen(String kind, int x, int y, int z) {
            this.kind = kind;
            this.x = x;
            this.y = y;
            this.z = z;
        }
    }

    void boot() {
        world.generate(player);
        player.rescue(world);
        inventory.stockStarter();
        renderer.rebuild(world);
        savePath = Path.of(System.getProperty("user.home"), ".grove-blocks", "grove-blocks-java.txt");
        loadSave();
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
        BufferedImage out = new BufferedImage(w, h, BufferedImage.TYPE_INT_RGB);
        Graphics2D g = out.createGraphics();
        g.drawImage(renderer.image, 0, 0, null);
        gui.chooseScale(w, h);
        gui.drawHud(g, this, w, h);
        g.dispose();
        return out;
    }

    void update(double dt) {
        if (dt > 0.05) dt = 0.05;
        if (screen == null) {
            if (flying) updateFly(dt);
            else updateWalk(dt);
        }
        inventory.tickFurnaces(world, dt);
        if (screen == null) {
            if (mouseLeft) tryBreak();
            if (mouseRight) tryPlace();
        }
    }

    boolean shiftDown() {
        if (suppressShift) return false;
        return keys.contains(KeyEvent.VK_SHIFT);
    }

    void updateWalk(double dt) {
        player.y -= 0.06;
        boolean supported = player.overlaps(world);
        player.y += 0.06;
        if (supported && player.vy <= 0) {
            player.snapDown(world, 0.06);
            player.grounded = true;
            player.vy = 0;
            if (keys.contains(KeyEvent.VK_SPACE)) {
                player.vy = Player.JUMP;
                player.grounded = false;
            }
        } else {
            player.grounded = false;
        }
        if (!player.grounded) {
            player.vy -= Player.GRAVITY * dt;
            if (player.vy < -36) player.vy = -36;
        }
        if (player.vy != 0) {
            boolean hit = player.stepAxis(world, 'y', player.vy * dt);
            if (hit) {
                if (player.vy < 0) player.grounded = true;
                player.vy = 0;
            }
        }
        horizontalMove(dt, shiftDown() ? Player.RUN : Player.WALK);
    }

    void updateFly(double dt) {
        player.grounded = false;
        player.vy = 0;
        double rise = 0;
        if (keys.contains(KeyEvent.VK_SPACE)) rise += Player.FLY_UP;
        if (shiftDown()) rise -= Player.FLY_UP;
        if (rise != 0) player.stepAxis(world, 'y', rise * dt);
        horizontalMove(dt, Player.FLY);
    }

    void horizontalMove(double dt, double speed) {
        double mx = 0;
        double mz = 0;
        double fx = -Math.sin(player.yaw);
        double fz = -Math.cos(player.yaw);
        double rx = Math.cos(player.yaw);
        double rz = -Math.sin(player.yaw);
        if (keys.contains(KeyEvent.VK_W) || keys.contains(KeyEvent.VK_UP)) {
            mx += fx;
            mz += fz;
        }
        if (keys.contains(KeyEvent.VK_S) || keys.contains(KeyEvent.VK_DOWN)) {
            mx -= fx;
            mz -= fz;
        }
        if (keys.contains(KeyEvent.VK_D) || keys.contains(KeyEvent.VK_RIGHT)) {
            mx += rx;
            mz += rz;
        }
        if (keys.contains(KeyEvent.VK_A) || keys.contains(KeyEvent.VK_LEFT)) {
            mx -= rx;
            mz -= rz;
        }
        double len = Math.hypot(mx, mz);
        if (len == 0) return;
        mx = (mx / len) * speed * dt;
        mz = (mz / len) * speed * dt;
        player.stepAxis(world, 'x', mx);
        player.stepAxis(world, 'z', mz);
    }

    World.Hit aimed() {
        double[] dir = player.lookDirection();
        return world.raycast(player.x, player.y + Player.EYE, player.z, dir[0], dir[1], dir[2], Player.REACH);
    }

    String statusText() {
        if (!playing) return "Grove Blocks";
        World.Hit target = aimed();
        String mode = flying ? "Flying" : "Walking";
        String held = Catalog.nameOf(inventory.heldId());
        if (target == null) {
            return mode + "  ·  " + held + "  ·  Open sky  ·  " + fmt(player.x) + " " + fmt(player.y) + " " + fmt(player.z);
        }
        return mode + "  ·  " + held + "  ·  " + Catalog.nameOf(world.get(target.x, target.y, target.z)) + "  ·  " + target.x + " " + target.y + " " + target.z;
    }

    private static String fmt(double v) {
        return String.format(java.util.Locale.US, "%.1f", v);
    }

    boolean tryBreak() {
        if (screen != null) return false;
        World.Hit hit = aimed();
        if (hit == null) {
            miningKey = null;
            return false;
        }
        String key = hit.x + "," + hit.y + "," + hit.z;
        long now = System.currentTimeMillis();
        if (!key.equals(miningKey)) {
            miningKey = key;
            miningStart = now;
        }
        if (now - miningStart < Catalog.breakMs(world.get(hit.x, hit.y, hit.z), inventory.heldId())) return false;
        if (!breakBlock(hit.x, hit.y, hit.z)) return false;
        miningKey = null;
        renderer.rebuild(world);
        saveSoon();
        return true;
    }

    boolean tryPlace() {
        if (screen != null) return false;
        long now = System.currentTimeMillis();
        if (now < placeAt) return false;
        int held = inventory.heldId();
        if (!Catalog.isBlock(held)) return false;
        World.Hit hit = aimed();
        if (hit == null) return false;
        int x = hit.x + hit.fx;
        int y = hit.y + hit.fy;
        int z = hit.z + hit.fz;
        if (!placeBlock(x, y, z, held)) return false;
        placeAt = now + 170;
        renderer.rebuild(world);
        saveSoon();
        return true;
    }

    boolean breakBlock(int x, int y, int z) {
        if (!World.inBounds(x, y, z) || y == 0) return false;
        int type = world.get(x, y, z);
        if (type == Catalog.AIR) return false;
        int drop = Catalog.dropFor(type);
        if (drop != 0 && !inventory.canFit(drop, 1)) return false;
        spillStation(x, y, z);
        world.set(x, y, z, Catalog.AIR);
        if (drop != 0) inventory.give(drop, 1);
        return true;
    }

    boolean placeBlock(int x, int y, int z, int type) {
        Stack held = inventory.hot[inventory.selected];
        if (!Catalog.isBlock(type) || held.id != type || held.n < 1) return false;
        if (!World.inBounds(x, y, z) || world.get(x, y, z) != Catalog.AIR) return false;
        if (player.intersects(x, y, z)) return false;
        world.set(x, y, z, type);
        held.n -= 1;
        if (held.n <= 0) held.clear();
        return true;
    }

    void spillStation(int x, int y, int z) {
        String key = World.cellKey(x, y, z);
        Station st = world.stations.get(key);
        if (st == null) return;
        if ("furnace".equals(st.kind)) {
            if (st.input != 0 && st.inputN > 0) inventory.give(st.input, st.inputN);
            if (st.fuel != 0 && st.fuelN > 0) inventory.give(st.fuel, st.fuelN);
            if (st.output != 0 && st.outputN > 0) inventory.give(st.output, st.outputN);
        } else if ("chest".equals(st.kind)) {
            for (Stack slot : st.slots) {
                if (slot.id != 0 && slot.n > 0) inventory.give(slot.id, slot.n);
            }
        }
        world.stations.remove(key);
        if (screen != null && screen.x == x && screen.y == y && screen.z == z) closeScreen();
    }

    Station ensureStation(int x, int y, int z, String kind) {
        String key = World.cellKey(x, y, z);
        Station st = world.stations.get(key);
        if (st == null || !kind.equals(st.kind)) {
            st = "furnace".equals(kind) ? Station.furnace() : Station.chest();
            world.stations.put(key, st);
        }
        return st;
    }

    void openScreen(Screen next) {
        if (screen != null) closeScreen();
        screen = next;
        if ("furnace".equals(next.kind) || "chest".equals(next.kind)) {
            ensureStation(next.x, next.y, next.z, next.kind);
        }
        mouseLeft = false;
        mouseRight = false;
        releaseMouse();
    }

    void closeScreen() {
        if (screen == null) return;
        Screen open = screen;
        if ("bench".equals(open.kind)) {
            for (Stack slot : inventory.bench) {
                if (slot.n == 0) continue;
                int moved = inventory.give(slot.id, slot.n);
                slot.n -= moved;
                if (slot.n <= 0) slot.clear();
            }
        }
        if (("furnace".equals(open.kind) || "chest".equals(open.kind)) && open.x >= 0) {
            String key = World.cellKey(open.x, open.y, open.z);
            Station st = world.stations.get(key);
            if (st != null && !st.worth()) world.stations.remove(key);
        }
        if (inventory.cursor.n > 0) {
            int moved = inventory.give(inventory.cursor.id, inventory.cursor.n);
            inventory.cursor.n -= moved;
            if (inventory.cursor.n <= 0) inventory.cursor.clear();
        }
        screen = null;
        hoverKey = "";
        saveSoon();
    }

    boolean openStation(int x, int y, int z) {
        int type = world.get(x, y, z);
        if (type != Catalog.FURNACE && type != Catalog.CHEST && type != Catalog.BENCH) return false;
        String kind = type == Catalog.FURNACE ? "furnace" : type == Catalog.CHEST ? "chest" : "bench";
        openScreen(new Screen(kind, x, y, z));
        return true;
    }

    Stack slotRef(String key) {
        if (key == null) return null;
        if (key.startsWith("hot:")) return inventory.hot[Integer.parseInt(key.substring(4))];
        if (key.startsWith("main:")) return inventory.main[Integer.parseInt(key.substring(5))];
        if (key.startsWith("craft:")) return inventory.craft[Integer.parseInt(key.substring(6))];
        if (key.startsWith("bench:")) return inventory.bench[Integer.parseInt(key.substring(6))];
        if (key.startsWith("chest:")) {
            Station st = currentStation();
            return st == null ? null : st.slots[Integer.parseInt(key.substring(6))];
        }
        if (key.equals("in") || key.equals("fuel") || key.equals("out")) {
            Station st = currentStation();
            if (st == null) return null;
            return new StationSlot(st, key);
        }
        return null;
    }

    Station currentStation() {
        if (screen == null || (!"furnace".equals(screen.kind) && !"chest".equals(screen.kind))) return null;
        return ensureStation(screen.x, screen.y, screen.z, screen.kind);
    }

    void clickSlot(String key, int button, boolean shift) {
        if (key == null || key.startsWith("armor") || key.startsWith("bar:") || key.equals("play")) return;
        if (key.equals("result")) {
            Stack[] slots = screen != null && "bench".equals(screen.kind) ? inventory.bench : inventory.craft;
            int width = screen != null && "bench".equals(screen.kind) ? 3 : 2;
            if (shift) inventory.craftAll(slots, width);
            else inventory.craftOnce(slots, width);
            saveSoon();
            return;
        }
        Stack stack = slotRef(key);
        if (stack == null) return;
        if (shift) quickMove(key, stack);
        else if (key.equals("out")) inventory.takeOutput(stack, button);
        else if (button == 3) inventory.rightClick(stack);
        else inventory.leftClick(stack);
        if (stack instanceof StationSlot) ((StationSlot) stack).flush();
        saveSoon();
    }

    void quickMove(String key, Stack stack) {
        if (stack.n == 0 || screen == null) return;
        Stack[] playerSlots = concat(inventory.hot, inventory.main);
        if (key.startsWith("chest:") || key.equals("in") || key.equals("fuel") || key.equals("out") || key.startsWith("craft:") || key.startsWith("bench:")) {
            Inventory.moveInto(stack, playerSlots);
            if (stack instanceof StationSlot) ((StationSlot) stack).flush();
            return;
        }
        if ("chest".equals(screen.kind) && (key.startsWith("main:") || key.startsWith("hot:"))) {
            Station st = currentStation();
            if (st != null) Inventory.moveInto(stack, st.slots);
            return;
        }
        if ("furnace".equals(screen.kind) && (key.startsWith("main:") || key.startsWith("hot:"))) {
            moveToFurnace(stack);
            return;
        }
        if ("bench".equals(screen.kind) && (key.startsWith("main:") || key.startsWith("hot:"))) {
            Inventory.moveInto(stack, inventory.bench);
            return;
        }
        if (key.startsWith("main:")) Inventory.moveInto(stack, inventory.hot);
        else if (key.startsWith("hot:")) Inventory.moveInto(stack, inventory.main);
    }

    void moveToFurnace(Stack from) {
        Station st = currentStation();
        if (st == null || from.n == 0) return;
        int id = from.id;
        boolean asInput = Catalog.smeltOf(id) != 0;
        boolean asFuel = Catalog.fuelOf(id) != 0;
        if (asInput == asFuel) return;
        if (asInput) {
            if (st.input != 0 && st.input != id) return;
            int room = Catalog.STACK_MAX - st.inputN;
            int add = Math.min(room, from.n);
            if (add <= 0) return;
            st.input = id;
            st.inputN += add;
            from.n -= add;
        } else {
            if (st.fuel != 0 && st.fuel != id) return;
            int room = Catalog.STACK_MAX - st.fuelN;
            int add = Math.min(room, from.n);
            if (add <= 0) return;
            st.fuel = id;
            st.fuelN += add;
            from.n -= add;
        }
        if (from.n == 0) from.id = 0;
    }

    static Stack[] concat(Stack[] a, Stack[] b) {
        Stack[] out = new Stack[a.length + b.length];
        System.arraycopy(a, 0, out, 0, a.length);
        System.arraycopy(b, 0, out, a.length, b.length);
        return out;
    }

    void selectSlot(int slot) {
        inventory.selected = ((slot % 9) + 9) % 9;
    }

    void play() {
        playing = true;
        captureMouse();
    }

    void captureMouse() {
        if (canvas == null || screen != null) return;
        captured = true;
        canvas.setCursor(blankCursor());
    }

    void releaseMouse() {
        captured = false;
        if (canvas != null) canvas.setCursor(Cursor.getDefaultCursor());
    }

    private Cursor blankCursor() {
        BufferedImage img = new BufferedImage(16, 16, BufferedImage.TYPE_INT_ARGB);
        return Toolkit.getDefaultToolkit().createCustomCursor(img, new Point(0, 0), "blank");
    }

    void saveSoon() {
        try {
            save();
        } catch (IOException ignored) {
        }
    }

    void save() throws IOException {
        if (savePath == null) return;
        Files.createDirectories(savePath.getParent());
        StringBuilder sb = new StringBuilder();
        sb.append("v1\n");
        sb.append(player.x).append(' ').append(player.y).append(' ').append(player.z).append(' ').append(player.yaw).append(' ').append(player.pitch).append('\n');
        sb.append(inventory.selected).append('\n');
        writeSlots(sb, inventory.hot);
        writeSlots(sb, inventory.main);
        for (int y = 0; y < World.SY; y++) {
            for (int z = 0; z < World.SZ; z++) {
                for (int x = 0; x < World.SX; x++) {
                    int type = world.get(x, y, z);
                    if (type != (world.baseline[World.idx(x, y, z)] & 0xFF)) {
                        sb.append("e ").append(x).append(' ').append(y).append(' ').append(z).append(' ').append(type).append('\n');
                    }
                }
            }
        }
        Files.writeString(savePath, sb.toString());
    }

    private static void writeSlots(StringBuilder sb, Stack[] slots) {
        for (Stack slot : slots) sb.append(slot.id).append(':').append(slot.n).append(' ');
        sb.append('\n');
    }

    void loadSave() {
        if (savePath == null || !Files.isRegularFile(savePath)) return;
        try {
            java.util.List<String> lines = Files.readAllLines(savePath);
            if (lines.isEmpty() || !lines.get(0).equals("v1")) return;
            String[] p = lines.get(1).split(" ");
            player.x = Double.parseDouble(p[0]);
            player.y = Double.parseDouble(p[1]);
            player.z = Double.parseDouble(p[2]);
            player.yaw = Double.parseDouble(p[3]);
            player.pitch = Double.parseDouble(p[4]);
            inventory.selected = Integer.parseInt(lines.get(2).trim());
            readSlots(lines.get(3), inventory.hot);
            readSlots(lines.get(4), inventory.main);
            for (int i = 5; i < lines.size(); i++) {
                String[] e = lines.get(i).split(" ");
                if (e.length == 5 && e[0].equals("e")) {
                    int x = Integer.parseInt(e[1]);
                    int y = Integer.parseInt(e[2]);
                    int z = Integer.parseInt(e[3]);
                    int type = Integer.parseInt(e[4]);
                    if (y == 0 && type == Catalog.AIR) continue;
                    world.set(x, y, z, type);
                }
            }
            player.rescue(world);
            renderer.rebuild(world);
        } catch (Exception ignored) {
        }
    }

    private static void readSlots(String line, Stack[] slots) {
        String[] parts = line.trim().split(" ");
        for (int i = 0; i < slots.length && i < parts.length; i++) {
            String[] pair = parts[i].split(":");
            slots[i].id = Integer.parseInt(pair[0]);
            slots[i].n = Integer.parseInt(pair[1]);
        }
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
        keys.add(e.getKeyCode());
        if (e.getKeyCode() == KeyEvent.VK_SHIFT) {
            long now = System.currentTimeMillis();
            if (now - lastShiftTap <= SHIFT_TAP) {
                flying = !flying;
                lastShiftTap = 0;
                player.vy = 0;
                suppressShift = true;
            } else lastShiftTap = now;
        }
        if (e.getKeyCode() == KeyEvent.VK_E) {
            if (screen != null) closeScreen();
            else if (playing) openScreen(new Screen("inventory"));
        }
        if (e.getKeyCode() == KeyEvent.VK_ESCAPE) {
            if (screen != null) closeScreen();
            else releaseMouse();
        }
        if (e.getKeyCode() >= KeyEvent.VK_1 && e.getKeyCode() <= KeyEvent.VK_9) {
            int n = e.getKeyCode() - KeyEvent.VK_1;
            if (screen != null) {
                // number keys swap hovered slot into the hotbar when a screen is open
            } else selectSlot(n);
        }
        if (e.getKeyCode() == KeyEvent.VK_F) tryPlace();
        if (!playing && (e.getKeyCode() == KeyEvent.VK_ENTER || e.getKeyCode() == KeyEvent.VK_SPACE)) play();
    }

    @Override
    public void keyReleased(KeyEvent e) {
        keys.remove(e.getKeyCode());
        if (!keys.contains(KeyEvent.VK_SHIFT)) suppressShift = false;
    }

    @Override
    public void keyTyped(KeyEvent e) {}

    @Override
    public void mousePressed(MouseEvent e) {
        mouseX = e.getX();
        mouseY = e.getY();
        canvas.requestFocusInWindow();
        if (!playing) {
            Gui.SlotHit hit = gui.hitAt(e.getX(), e.getY());
            if (hit != null && hit.key.equals("play")) play();
            else play();
            return;
        }
        if (screen != null) {
            Gui.SlotHit hit = gui.hitAt(e.getX(), e.getY());
            if (hit != null) clickSlot(hit.key, e.getButton() == MouseEvent.BUTTON3 ? 3 : 1, e.isShiftDown());
            else if (e.getX() < gui.windowX || e.getY() < gui.windowY || e.getX() > gui.windowX + gui.windowW || e.getY() > gui.windowY + gui.windowH) {
                closeScreen();
            }
            return;
        }
        if (!captured) {
            captureMouse();
            return;
        }
        if (e.getButton() == MouseEvent.BUTTON1) {
            mouseLeft = true;
            tryBreak();
        } else if (e.getButton() == MouseEvent.BUTTON3) {
            boolean sneak = keys.contains(KeyEvent.VK_SHIFT);
            World.Hit hit = aimed();
            int type = hit == null ? 0 : world.get(hit.x, hit.y, hit.z);
            if (!sneak && hit != null && (type == Catalog.FURNACE || type == Catalog.CHEST || type == Catalog.BENCH)) {
                openStation(hit.x, hit.y, hit.z);
                return;
            }
            mouseRight = true;
            tryPlace();
        }
    }

    @Override
    public void mouseReleased(MouseEvent e) {
        if (e.getButton() == MouseEvent.BUTTON1) {
            mouseLeft = false;
            miningKey = null;
        }
        if (e.getButton() == MouseEvent.BUTTON3) mouseRight = false;
    }

    @Override
    public void mouseMoved(MouseEvent e) {
        look(e);
    }

    @Override
    public void mouseDragged(MouseEvent e) {
        look(e);
        mouseX = e.getX();
        mouseY = e.getY();
    }

    private void look(MouseEvent e) {
        mouseX = e.getX();
        mouseY = e.getY();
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
        player.yaw -= dx * 0.0035;
        player.pitch -= dy * 0.0035;
        if (player.pitch > 1.4) player.pitch = 1.4;
        if (player.pitch < -1.4) player.pitch = -1.4;
        Point loc = canvas.getLocationOnScreen();
        ignoreWarp = true;
        robot.mouseMove(loc.x + cx, loc.y + cy);
    }

    @Override
    public void mouseWheelMoved(MouseWheelEvent e) {
        if (screen != null) return;
        selectSlot(inventory.selected + (e.getWheelRotation() > 0 ? 1 : -1));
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
            g.drawImage(renderer.image, 0, 0, null);
            Graphics2D g2 = (Graphics2D) g;
            gui.chooseScale(viewW, viewH);
            gui.hits.clear();
            gui.drawHud(g2, Game.this, viewW, viewH);
        }
    }

    static final class StationSlot extends Stack {
        final Station st;
        final String key;

        StationSlot(Station st, String key) {
            this.st = st;
            this.key = key;
            if (key.equals("in")) {
                id = st.input;
                n = st.inputN;
            } else if (key.equals("fuel")) {
                id = st.fuel;
                n = st.fuelN;
            } else {
                id = st.output;
                n = st.outputN;
            }
        }

        void flush() {
            if (n <= 0) {
                id = 0;
                n = 0;
            }
            if (key.equals("in")) {
                st.input = id;
                st.inputN = n;
                if (n == 0) st.cook = 0;
            } else if (key.equals("fuel")) {
                st.fuel = id;
                st.fuelN = n;
            } else {
                st.output = id;
                st.outputN = n;
            }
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
