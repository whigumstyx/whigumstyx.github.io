package grove.blocks;

import java.util.HashSet;
import java.util.Set;

/** Shared Grove Blocks play state. The desktop window and the browser build both use this. */
class GameCore {
    static final int SHIFT_TAP = 320;
    static final int VK_SHIFT = 16;
    static final int VK_SPACE = 32;
    static final int VK_ENTER = 10;
    static final int VK_ESCAPE = 27;
    static final int VK_LEFT = 37;
    static final int VK_UP = 38;
    static final int VK_RIGHT = 39;
    static final int VK_DOWN = 40;
    static final int VK_1 = 49;
    static final int VK_9 = 57;
    static final int VK_A = 65;
    static final int VK_D = 68;
    static final int VK_E = 69;
    static final int VK_F = 70;
    static final int VK_S = 83;
    static final int VK_W = 87;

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
    boolean pressSwipe;
    boolean brokeThisPress;
    int lookTravel;
    long lastShiftTap;
    long miningStart;
    String miningKey;
    String pressTarget;
    long placeAt;
    Screen screen;
    int mouseX;
    int mouseY;
    int viewW = 960;
    int viewH = 540;
    String hoverKey = "";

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


    void bootWorld() {
        world.generate(player);
        player.rescue(world);
        inventory.stockStarter();
        renderer.rebuild(world);
    }

    void update(double dt) {
        if (dt > 0.05) dt = 0.05;
        if (screen == null) {
            if (flying) updateFly(dt);
            else updateWalk(dt);
        }
        inventory.tickFurnaces(world, dt);
        if (screen == null) {
            if (mouseRight) tryPlace();
        }
    }

    boolean shiftDown() {
        if (suppressShift) return false;
        return keys.contains(VK_SHIFT);
    }

    void updateWalk(double dt) {
        player.y -= 0.06;
        boolean supported = player.overlaps(world);
        player.y += 0.06;
        if (supported && player.vy <= 0) {
            player.snapDown(world, 0.06);
            player.grounded = true;
            player.vy = 0;
            if (keys.contains(VK_SPACE)) {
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
        if (keys.contains(VK_SPACE)) rise += Player.FLY_UP;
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
        if (keys.contains(VK_W) || keys.contains(VK_UP)) {
            mx += fx;
            mz += fz;
        }
        if (keys.contains(VK_S) || keys.contains(VK_DOWN)) {
            mx -= fx;
            mz -= fz;
        }
        if (keys.contains(VK_D) || keys.contains(VK_RIGHT)) {
            mx += rx;
            mz += rz;
        }
        if (keys.contains(VK_A) || keys.contains(VK_LEFT)) {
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
        long n = Math.round(v * 10.0);
        long whole = n / 10;
        long frac = Math.abs(n % 10);
        return whole + "." + frac;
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
        return finishBreak(hit);
    }

    boolean finishBreak(World.Hit hit) {
        if (hit == null) return false;
        if (!breakBlock(hit.x, hit.y, hit.z)) return false;
        miningKey = null;
        brokeThisPress = true;
        renderer.rebuild(world);
        saveSoon();
        return true;
    }

    void clickBreak() {
        if (pressSwipe || brokeThisPress || screen != null || pressTarget == null) return;
        World.Hit hit = aimed();
        if (hit == null) return;
        String key = hit.x + "," + hit.y + "," + hit.z;
        if (!pressTarget.equals(key)) return;
        finishBreak(hit);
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
        if (screen != null) return;
        captured = true;
    }

    void releaseMouse() {
        captured = false;
    }

    void keyDown(int code) {
        boolean repeat = !keys.add(code);
        if (repeat) return;
        if (code == VK_SHIFT) {
            long now = System.currentTimeMillis();
            if (now - lastShiftTap <= SHIFT_TAP) {
                // Same double tap starts flight, and while flying it drops the player back to the ground.
                flying = !flying;
                lastShiftTap = 0;
                player.vy = 0;
                suppressShift = true;
            } else lastShiftTap = now;
        }
        if (code == VK_E) {
            if (screen != null) closeScreen();
            else if (playing) openScreen(new Screen("inventory"));
        }
        if (code == VK_ESCAPE) {
            if (screen != null) closeScreen();
            else releaseMouse();
        }
        if (code >= VK_1 && code <= VK_9) {
            int n = code - VK_1;
            if (screen == null) selectSlot(n);
        }
        if (code == VK_F) tryPlace();
        if (!playing && (code == VK_ENTER || code == VK_SPACE)) play();
    }

    void keyUp(int code) {
        keys.remove(code);
        if (!keys.contains(VK_SHIFT)) suppressShift = false;
    }

    void pointerDown(int x, int y, int button, boolean shift) {
        mouseX = x;
        mouseY = y;
        if (!playing) {
            play();
            return;
        }
        if (screen != null) {
            Gui.SlotHit hit = gui.hitAt(x, y);
            if (hit != null) clickSlot(hit.key, button == 3 ? 3 : 1, shift);
            else if (x < gui.windowX || y < gui.windowY || x > gui.windowX + gui.windowW || y > gui.windowY + gui.windowH) {
                closeScreen();
            }
            return;
        }
        if (!captured) {
            captureMouse();
            return;
        }
        if (button == 1) {
            mouseLeft = true;
            pressSwipe = false;
            brokeThisPress = false;
            lookTravel = 0;
            World.Hit hit = aimed();
            pressTarget = hit == null ? null : hit.x + "," + hit.y + "," + hit.z;
        } else if (button == 3) {
            boolean sneak = keys.contains(VK_SHIFT);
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

    void pointerUp(int button) {
        if (button == 1) {
            if (mouseLeft) clickBreak();
            mouseLeft = false;
            miningKey = null;
            pressTarget = null;
            pressSwipe = false;
            lookTravel = 0;
        }
        if (button == 3) mouseRight = false;
    }

    void pointerMove(int x, int y) {
        mouseX = x;
        mouseY = y;
    }

    void lookDelta(int dx, int dy) {
        if (!captured || screen != null) return;
        if (dx == 0 && dy == 0) return;
        if (mouseLeft) {
            lookTravel += Math.abs(dx) + Math.abs(dy);
            if (lookTravel > 18) {
                pressSwipe = true;
                miningKey = null;
            }
        }
        player.yaw -= dx * 0.0035;
        player.pitch -= dy * 0.0035;
        if (player.pitch > 1.4) player.pitch = 1.4;
        if (player.pitch < -1.4) player.pitch = -1.4;
    }

    void wheel(int rotation) {
        if (screen != null) return;
        selectSlot(inventory.selected + (rotation > 0 ? 1 : -1));
    }

    void paintHud(PixelCanvas canvas, int width, int height) {
        viewW = width;
        viewH = height;
        renderer.resize(width, height);
        World.Hit aim = playing && screen == null ? aimed() : null;
        renderer.render(player, world, aim);
        gui.chooseScale(width, height);
        gui.hits.clear();
        gui.drawHud(canvas, this, width, height);
    }

    void saveSoon() {
        persistSave(saveText());
    }

    void persistSave(String text) {
    }

    String saveText() {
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
        return sb.toString();
    }

    private static void writeSlots(StringBuilder sb, Stack[] slots) {
        for (Stack slot : slots) sb.append(slot.id).append(':').append(slot.n).append(' ');
        sb.append('\n');
    }

    void loadSaveText(String text) {
        if (text == null || text.isEmpty()) return;
        try {
            String[] raw = text.split("\n", -1);
            java.util.List<String> lines = new java.util.ArrayList<>();
            for (String line : raw) {
                if (line.endsWith("\r")) line = line.substring(0, line.length() - 1);
                lines.add(line);
            }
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

}
