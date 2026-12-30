package grove.blocks;

import java.awt.Color;
import java.awt.Font;
import java.awt.Graphics2D;
import java.awt.RenderingHints;
import java.awt.image.BufferedImage;
import java.util.ArrayList;
import java.util.List;

final class Gui {
    final Textures textures;
    final List<SlotHit> hits = new ArrayList<>();
    int scale = 3;
    int windowX;
    int windowY;
    int windowW;
    int windowH;

    Gui(Textures textures) {
        this.textures = textures;
    }

    void chooseScale(int width, int height) {
        int s = 4;
        while (s > 1 && (176 * s > width - 16 || 168 * s > height - 24)) s -= 1;
        scale = s;
    }

    void drawHud(Graphics2D g, Game game, int width, int height) {
        g.setRenderingHint(RenderingHints.KEY_INTERPOLATION, RenderingHints.VALUE_INTERPOLATION_NEAREST_NEIGHBOR);
        drawCrosshair(g, width, height);
        drawStatus(g, game);
        if (game.screen == null) {
            drawHeldName(g, game, width, height);
            drawHotbar(g, game, width, height);
        } else {
            drawScreen(g, game, width, height);
            drawCursorItem(g, game);
        }
        if (!game.playing) drawGate(g, width, height);
    }

    private void drawCrosshair(Graphics2D g, int width, int height) {
        int cx = width / 2;
        int cy = height / 2;
        g.setColor(new Color(0, 0, 0, 120));
        g.fillRect(cx - 1, cy - 8, 4, 16);
        g.fillRect(cx - 8, cy - 1, 16, 4);
        g.setColor(Color.WHITE);
        g.fillRect(cx, cy - 7, 2, 14);
        g.fillRect(cx - 7, cy, 14, 2);
    }

    private void drawStatus(Graphics2D g, Game game) {
        g.setFont(new Font(Font.SANS_SERIF, Font.PLAIN, 13));
        g.setColor(new Color(0xF0D48A));
        g.drawString(game.statusText(), 12, 48);
    }

    private void drawHeldName(Graphics2D g, Game game, int width, int height) {
        String name = Catalog.nameOf(game.inventory.heldId());
        g.setFont(new Font(Font.MONOSPACED, Font.BOLD, scale * 8));
        int tw = g.getFontMetrics().stringWidth(name);
        int x = (width - tw) / 2;
        int y = height - scale * 26;
        g.setColor(new Color(0x3F3F3F));
        g.drawString(name, x + scale, y + scale);
        g.setColor(Color.WHITE);
        g.drawString(name, x, y);
    }

    void drawHotbar(Graphics2D g, Game game, int width, int height) {
        int barW = 182 * scale;
        int barH = 22 * scale;
        int x0 = (width - barW) / 2;
        int y0 = height - barH;
        g.setColor(new Color(0x1A1A1A));
        g.fillRect(x0, y0, barW, barH);
        hits.removeIf(hit -> hit.key.startsWith("bar:"));
        for (int i = 0; i < 9; i++) {
            int x = x0 + (1 + i * 20) * scale;
            int y = y0 + scale;
            drawSlotFace(g, x, y, 20 * scale);
            Stack slot = game.inventory.hot[i];
            drawStack(g, slot, x + 2 * scale, y + 2 * scale, 16 * scale);
            if (i == game.inventory.selected) {
                g.setColor(Color.WHITE);
                g.drawRect(x - scale, y - scale, 20 * scale + scale, 20 * scale + scale);
                g.drawRect(x - 2 * scale, y - 2 * scale, 20 * scale + 3 * scale, 20 * scale + 3 * scale);
            }
            hits.add(new SlotHit("bar:" + i, x, y, 20 * scale, 20 * scale));
        }
    }

    private void drawGate(Graphics2D g, int width, int height) {
        int w = Math.min(520, width - 28);
        int h = 280;
        int x = (width - w) / 2;
        int y = (height - h) / 2 - 20;
        g.setColor(new Color(10, 16, 14, 200));
        g.fillRoundRect(x, y, w, h, 18, 18);
        g.setColor(new Color(0xF6ECD2));
        g.setFont(new Font(Font.SANS_SERIF, Font.BOLD, 32));
        g.drawString("Grove Blocks", x + 28, y + 48);
        g.setFont(new Font(Font.SANS_SERIF, Font.PLAIN, 15));
        g.drawString("A small first-person block yard. Click Play to look around.", x + 28, y + 78);
        String[] lines = {
            "WASD move, Shift run, Space jump",
            "Double-tap Shift to fly",
            "Left click breaks. Right click places, or opens a furnace, chest, or bench",
            "E inventory. 1-9 slots. Esc frees the mouse",
            "One 64x64 grove, 20 blocks tall. The stone floor stays.",
        };
        int ly = y + 112;
        for (String line : lines) {
            g.setColor(new Color(0xF0D48A));
            g.fillRect(x + 28, ly - 8, 6, 6);
            g.setColor(new Color(0xF6ECD2));
            g.drawString(line, x + 42, ly);
            ly += 22;
        }
        g.setColor(new Color(0xF0D48A));
        g.fillRoundRect(x + w / 2 - 50, y + h - 52, 100, 32, 16, 16);
        g.setColor(new Color(0x102018));
        g.setFont(new Font(Font.SANS_SERIF, Font.BOLD, 16));
        g.drawString("Play", x + w / 2 - 18, y + h - 30);
        hits.removeIf(hit -> hit.key.equals("play"));
        hits.add(new SlotHit("play", x + w / 2 - 50, y + h - 52, 100, 32));
    }

    void drawScreen(Graphics2D g, Game game, int width, int height) {
        hits.clear();
        g.setColor(new Color(16, 16, 16, 186));
        g.fillRect(0, 0, width, height);
        String kind = game.screen.kind;
        int gh = kind.equals("chest") ? 168 : 166;
        windowW = 176 * scale;
        windowH = gh * scale;
        windowX = (width - windowW) / 2;
        windowY = (height - windowH) / 2;
        for (int y = 0; y < windowH; y += 16 * scale) {
            for (int x = 0; x < windowW; x += 16 * scale) {
                g.drawImage(textures.stone, windowX + x, windowY + y, 16 * scale, 16 * scale, null);
            }
        }
        g.setColor(Color.WHITE);
        g.fillRect(windowX, windowY, windowW, 2 * scale);
        g.fillRect(windowX, windowY, 2 * scale, windowH);
        g.setColor(new Color(0x555555));
        g.fillRect(windowX, windowY + windowH - 2 * scale, windowW, 2 * scale);
        g.fillRect(windowX + windowW - 2 * scale, windowY, 2 * scale, windowH);

        if (kind.equals("inventory")) {
            addGhost(g, "armor:0", 8, 8, textures.ghostHelm);
            addGhost(g, "armor:1", 8, 26, textures.ghostChest);
            addGhost(g, "armor:2", 8, 44, textures.ghostLegs);
            addGhost(g, "armor:3", 8, 62, textures.ghostBoots);
            g.drawImage(textures.dago, px(42), py(8), 32 * scale, 64 * scale, null);
            label(g, "Crafting", 98, 6);
            for (int row = 0; row < 2; row++) {
                for (int col = 0; col < 2; col++) {
                    int index = row * 2 + col;
                    addSlot(g, "craft:" + index, 98 + col * 18, 18 + row * 18, game.inventory.craft[index]);
                }
            }
            g.drawImage(textures.arrowGray, px(136), py(28), 16 * scale, 12 * scale, null);
            Catalog.CraftHit hit = game.inventory.gridResult(game.inventory.craft, 2);
            addSlot(g, "result", 154, 28, hit == null ? null : new Stack(hit.recipe.out, hit.recipe.n));
            addPlayerSlots(g, game, 84, 142, false);
        } else if (kind.equals("chest")) {
            label(g, "Chest", 8, 8);
            Station st = game.ensureStation(game.screen.x, game.screen.y, game.screen.z, "chest");
            for (int row = 0; row < 3; row++) {
                for (int col = 0; col < 9; col++) {
                    int index = row * 9 + col;
                    addSlot(g, "chest:" + index, 8 + col * 18, 18 + row * 18, st.slots[index]);
                }
            }
            addPlayerSlots(g, game, 85, 143, true);
        } else if (kind.equals("furnace")) {
            label(g, "Furnace", 8, 8);
            Station st = game.ensureStation(game.screen.x, game.screen.y, game.screen.z, "furnace");
            addSlot(g, "in", 56, 17, new Stack(st.input, st.inputN));
            addSlot(g, "fuel", 56, 53, new Stack(st.fuel, st.fuelN));
            float burn = st.burnMax > 0 ? Math.max(0, Math.min(1, st.burn / (float) st.burnMax)) : 0;
            int flameH = Math.round(14 * scale * burn);
            if (flameH > 0) {
                g.drawImage(
                    textures.flame,
                    px(57),
                    py(36) + 14 * scale - flameH,
                    px(57) + 14 * scale,
                    py(36) + 14 * scale,
                    0,
                    14 - Math.round(14 * burn),
                    14,
                    14,
                    null
                );
            }
            g.drawImage(textures.arrowGray, px(80), py(35), 22 * scale, 16 * scale, null);
            float cook = st.input != 0 && Catalog.smeltOf(st.input) != 0 ? Math.max(0, Math.min(1, st.cook / (float) Catalog.SMELT_MS)) : 0;
            int arrowW = Math.round(22 * scale * cook);
            if (arrowW > 0) {
                g.drawImage(textures.arrowLit, px(80), py(35), px(80) + arrowW, py(35) + 16 * scale, 0, 0, Math.max(1, Math.round(22 * cook)), 16, null);
            }
            addSlot(g, "out", 116, 35, new Stack(st.output, st.outputN));
            addPlayerSlots(g, game, 84, 142, true);
        } else if (kind.equals("bench")) {
            label(g, "Crafting", 8, 8);
            for (int row = 0; row < 3; row++) {
                for (int col = 0; col < 3; col++) {
                    int index = row * 3 + col;
                    addSlot(g, "bench:" + index, 30 + col * 18, 17 + row * 18, game.inventory.bench[index]);
                }
            }
            g.drawImage(textures.arrowGray, px(96), py(36), 22 * scale, 16 * scale, null);
            Catalog.CraftHit hit = game.inventory.gridResult(game.inventory.bench, 3);
            addSlot(g, "result", 124, 35, hit == null ? null : new Stack(hit.recipe.out, hit.recipe.n));
            addPlayerSlots(g, game, 84, 142, true);
        }
    }

    private void addPlayerSlots(Graphics2D g, Game game, int invY, int hotY, boolean label) {
        if (label) label(g, "Inventory", 8, invY - 11);
        for (int row = 0; row < 3; row++) {
            for (int col = 0; col < 9; col++) {
                int index = row * 9 + col;
                addSlot(g, "main:" + index, 8 + col * 18, invY + row * 18, game.inventory.main[index]);
            }
        }
        for (int col = 0; col < 9; col++) addSlot(g, "hot:" + col, 8 + col * 18, hotY, game.inventory.hot[col]);
    }

    private void addSlot(Graphics2D g, String key, int x, int y, Stack stack) {
        int sx = px(x);
        int sy = py(y);
        int size = 18 * scale;
        drawSlotFace(g, sx, sy, size);
        if (stack != null && stack.n > 0) drawStack(g, stack, sx + scale, sy + scale, 16 * scale);
        hits.add(new SlotHit(key, sx, sy, size, size));
    }

    private void addGhost(Graphics2D g, String key, int x, int y, BufferedImage ghost) {
        addSlot(g, key, x, y, null);
        g.drawImage(ghost, px(x) + scale, py(y) + scale, 16 * scale, 16 * scale, null);
    }

    private void drawSlotFace(Graphics2D g, int x, int y, int size) {
        g.setColor(new Color(0x8B8B8B));
        g.fillRect(x, y, size, size);
        g.setColor(new Color(0x373737));
        g.fillRect(x, y, size, scale);
        g.fillRect(x, y, scale, size);
        g.setColor(new Color(0xC6C6C6));
        g.fillRect(x, y + size - scale, size, scale);
        g.fillRect(x + size - scale, y, scale, size);
    }

    private void drawStack(Graphics2D g, Stack slot, int x, int y, int size) {
        if (slot == null || slot.n <= 0) return;
        g.drawImage(textures.icon(slot.id), x, y, size, size, null);
        if (slot.n > 1) {
            String text = String.valueOf(slot.n);
            g.setFont(new Font(Font.MONOSPACED, Font.BOLD, Math.max(10, scale * 8)));
            int tw = g.getFontMetrics().stringWidth(text);
            int tx = x + size - tw;
            int ty = y + size - 1;
            g.setColor(new Color(0x3F3F3F));
            g.drawString(text, tx + 1, ty + 1);
            g.setColor(Color.WHITE);
            g.drawString(text, tx, ty);
        }
    }

    private void label(Graphics2D g, String text, int x, int y) {
        g.setFont(new Font(Font.MONOSPACED, Font.BOLD, Math.max(11, scale * 8)));
        g.setColor(new Color(0x404040));
        g.drawString(text, px(x), py(y) + scale * 8);
    }

    private void drawCursorItem(Graphics2D g, Game game) {
        if (game.inventory.cursor.n <= 0) return;
        int size = 16 * scale;
        g.drawImage(textures.icon(game.inventory.cursor.id), game.mouseX - size / 2, game.mouseY - size / 2, size, size, null);
        if (game.inventory.cursor.n > 1) {
            g.setColor(Color.WHITE);
            g.setFont(new Font(Font.MONOSPACED, Font.BOLD, Math.max(10, scale * 8)));
            g.drawString(String.valueOf(game.inventory.cursor.n), game.mouseX, game.mouseY + size / 2);
        }
    }

    SlotHit hitAt(int x, int y) {
        for (int i = hits.size() - 1; i >= 0; i--) {
            SlotHit hit = hits.get(i);
            if (x >= hit.x && y >= hit.y && x < hit.x + hit.w && y < hit.y + hit.h) return hit;
        }
        return null;
    }

    private int px(int n) {
        return windowX + n * scale;
    }

    private int py(int n) {
        return windowY + n * scale;
    }

    static final class SlotHit {
        final String key;
        final int x, y, w, h;

        SlotHit(String key, int x, int y, int w, int h) {
            this.key = key;
            this.x = x;
            this.y = y;
            this.w = w;
            this.h = h;
        }
    }
}
