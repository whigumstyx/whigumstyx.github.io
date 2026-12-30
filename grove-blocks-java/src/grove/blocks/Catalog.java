package grove.blocks;

/**
 * Blocks, goods, recipes, smelting, and original pixel painters for Grove Blocks.
 * Names and drawing are original to this game.
 */
final class Catalog {
    static final int AIR = 0;
    static final int GRASS = 1;
    static final int DIRT = 2;
    static final int STONE = 3;
    static final int WOOD = 4;
    static final int PLANKS = 5;
    static final int COBBLE = 6;
    static final int SAND = 7;
    static final int GRAVEL = 8;
    static final int LEAVES = 9;
    static final int GLASS = 10;
    static final int BRICKS = 11;
    static final int STONE_BRICKS = 12;
    static final int SANDSTONE = 13;
    static final int CLAY = 14;
    static final int MOSS = 15;
    static final int SNOW = 16;
    static final int ICE = 17;
    static final int OBSIDIAN = 18;
    static final int COAL_ORE = 19;
    static final int IRON_ORE = 20;
    static final int COPPER_ORE = 21;
    static final int GOLD_ORE = 22;
    static final int COAL_BLOCK = 23;
    static final int IRON_BLOCK = 24;
    static final int COPPER_BLOCK = 25;
    static final int GOLD_BLOCK = 26;
    static final int BOOKSHELF = 27;
    static final int BENCH = 28;
    static final int WOOL_WHITE = 29;
    static final int WOOL_ORANGE = 30;
    static final int WOOL_YELLOW = 31;
    static final int WOOL_RED = 32;
    static final int WOOL_GREEN = 33;
    static final int WOOL_BLUE = 34;
    static final int WOOL_PURPLE = 35;
    static final int WOOL_BLACK = 36;
    static final int TORCH = 37;
    static final int FURNACE = 38;
    static final int CHEST = 39;

    static final int STICK = 100;
    static final int COAL = 101;
    static final int AXE = 102;
    static final int PICK = 103;
    static final int SHOVEL = 104;
    static final int HOE = 105;
    static final int STONE_AXE = 106;
    static final int STONE_PICK = 107;
    static final int STONE_SHOVEL = 108;
    static final int STONE_HOE = 109;
    static final int IRON = 110;
    static final int COPPER_INGOT = 111;
    static final int GOLD_INGOT = 112;
    static final int IRON_AXE = 113;
    static final int IRON_PICK = 114;
    static final int IRON_SHOVEL = 115;
    static final int IRON_HOE = 116;

    static final int STACK_MAX = 64;
    static final int SMELT_MS = 2800;
    static final int[] WOOL_IDS = {
        WOOL_WHITE, WOOL_ORANGE, WOOL_YELLOW, WOOL_RED, WOOL_GREEN, WOOL_BLUE, WOOL_PURPLE, WOOL_BLACK
    };

    static final class Block {
        final String name;
        final int hard;
        final String tool;
        final int drop;
        final int top;
        final int side;
        final int bottom;

        Block(String name, int hard, String tool, int drop, int top, int side, int bottom) {
            this.name = name;
            this.hard = hard;
            this.tool = tool;
            this.drop = drop;
            this.top = top;
            this.side = side;
            this.bottom = bottom;
        }
    }

    static final class Good {
        final String name;
        final String tool;
        final int tier;

        Good(String name, String tool, int tier) {
            this.name = name;
            this.tool = tool;
            this.tier = tier;
        }
    }

    static final class Recipe {
        final String name;
        final int out;
        final int n;
        final int w;
        final int h;
        final int[] grid;
        final boolean mirror;
        final int[][] shapeless;

        Recipe(String name, int out, int n, int w, int[] grid, boolean mirror, int[][] shapeless) {
            this.name = name;
            this.out = out;
            this.n = n;
            this.w = w;
            this.grid = grid;
            this.h = grid == null ? 0 : grid.length / w;
            this.mirror = mirror;
            this.shapeless = shapeless;
        }
    }

    static final class CraftHit {
        final Recipe recipe;
        final int[] cells;

        CraftHit(Recipe recipe, int[] cells) {
            this.recipe = recipe;
            this.cells = cells;
        }
    }

    private static final Block[] BLOCKS = new Block[40];
    private static final Good[] GOODS = new Good[117];

    static {
        block(GRASS, "Grass", 320, "shovel", DIRT, 0, 1, 2);
        block(DIRT, "Dirt", 280, "shovel", DIRT, 2, 2, 2);
        block(STONE, "Stone", 780, "pick", COBBLE, 3, 3, 3);
        block(WOOD, "Log", 560, "axe", WOOD, 5, 4, 5);
        block(PLANKS, "Planks", 420, "axe", PLANKS, 6, 6, 6);
        block(COBBLE, "Cobble", 740, "pick", COBBLE, 7, 7, 7);
        block(SAND, "Sand", 260, "shovel", SAND, 8, 8, 8);
        block(GRAVEL, "Gravel", 280, "shovel", GRAVEL, 9, 9, 9);
        block(LEAVES, "Leaves", 160, "hoe", 0, 10, 10, 10);
        block(GLASS, "Glass", 240, "pick", 0, 11, 11, 11);
        block(BRICKS, "Bricks", 760, "pick", BRICKS, 12, 12, 12);
        block(STONE_BRICKS, "Stone bricks", 760, "pick", STONE_BRICKS, 13, 13, 13);
        block(SANDSTONE, "Sandstone", 620, "pick", SANDSTONE, 14, 14, 14);
        block(CLAY, "Clay", 320, "shovel", CLAY, 15, 15, 15);
        block(MOSS, "Mossy cobble", 720, "pick", MOSS, 16, 16, 16);
        block(SNOW, "Snow", 180, "shovel", SNOW, 17, 17, 17);
        block(ICE, "Ice", 360, "pick", ICE, 18, 18, 18);
        block(OBSIDIAN, "Obsidian", 1600, "pick", OBSIDIAN, 19, 19, 19);
        block(COAL_ORE, "Coal ore", 820, "pick", COAL, 20, 20, 20);
        block(IRON_ORE, "Iron ore", 860, "pick", IRON_ORE, 21, 21, 21);
        block(COPPER_ORE, "Copper ore", 820, "pick", COPPER_ORE, 22, 22, 22);
        block(GOLD_ORE, "Gold ore", 860, "pick", GOLD_ORE, 23, 23, 23);
        block(COAL_BLOCK, "Coal block", 740, "pick", COAL_BLOCK, 24, 24, 24);
        block(IRON_BLOCK, "Iron block", 900, "pick", IRON_BLOCK, 25, 25, 25);
        block(COPPER_BLOCK, "Copper block", 860, "pick", COPPER_BLOCK, 26, 26, 26);
        block(GOLD_BLOCK, "Gold block", 860, "pick", GOLD_BLOCK, 27, 27, 27);
        block(BOOKSHELF, "Bookshelf", 420, "axe", BOOKSHELF, 6, 28, 6);
        block(BENCH, "Bench", 420, "axe", BENCH, 29, 6, 6);
        block(WOOL_WHITE, "White wool", 240, "", WOOL_WHITE, 30, 30, 30);
        block(WOOL_ORANGE, "Orange wool", 240, "", WOOL_ORANGE, 31, 31, 31);
        block(WOOL_YELLOW, "Yellow wool", 240, "", WOOL_YELLOW, 32, 32, 32);
        block(WOOL_RED, "Red wool", 240, "", WOOL_RED, 33, 33, 33);
        block(WOOL_GREEN, "Green wool", 240, "", WOOL_GREEN, 34, 34, 34);
        block(WOOL_BLUE, "Blue wool", 240, "", WOOL_BLUE, 35, 35, 35);
        block(WOOL_PURPLE, "Purple wool", 240, "", WOOL_PURPLE, 36, 36, 36);
        block(WOOL_BLACK, "Black wool", 240, "", WOOL_BLACK, 37, 37, 37);
        block(TORCH, "Torch", 40, "", TORCH, 4, 4, 4);
        block(FURNACE, "Furnace", 820, "pick", FURNACE, 38, 38, 38);
        block(CHEST, "Chest", 420, "axe", CHEST, 39, 39, 39);

        good(STICK, "Stick", null, 0);
        good(COAL, "Coal", null, 0);
        good(AXE, "Wood axe", "axe", 1);
        good(PICK, "Wood pick", "pick", 1);
        good(SHOVEL, "Wood shovel", "shovel", 1);
        good(HOE, "Wood hoe", "hoe", 1);
        good(STONE_AXE, "Stone axe", "axe", 2);
        good(STONE_PICK, "Stone pick", "pick", 2);
        good(STONE_SHOVEL, "Stone shovel", "shovel", 2);
        good(STONE_HOE, "Stone hoe", "hoe", 2);
        good(IRON, "Iron", null, 0);
        good(COPPER_INGOT, "Copper", null, 0);
        good(GOLD_INGOT, "Gold", null, 0);
        good(IRON_AXE, "Iron axe", "axe", 3);
        good(IRON_PICK, "Iron pick", "pick", 3);
        good(IRON_SHOVEL, "Iron shovel", "shovel", 3);
        good(IRON_HOE, "Iron hoe", "hoe", 3);
    }

    private static void block(int id, String name, int hard, String tool, int drop, int top, int side, int bottom) {
        BLOCKS[id] = new Block(name, hard, tool, drop, top, side, bottom);
    }

    private static void good(int id, String name, String tool, int tier) {
        GOODS[id] = new Good(name, tool, tier);
    }

    static boolean isBlock(int id) {
        return id > 0 && id < BLOCKS.length && BLOCKS[id] != null;
    }

    static boolean isTool(int id) {
        return id >= 0 && id < GOODS.length && GOODS[id] != null && GOODS[id].tool != null;
    }

    static String nameOf(int id) {
        if (id == 0) return "Empty";
        if (isBlock(id)) return BLOCKS[id].name;
        if (id >= 0 && id < GOODS.length && GOODS[id] != null) return GOODS[id].name;
        return "Item";
    }

    static boolean opaque(int type) {
        return type != AIR && type != TORCH && type != LEAVES && type != GLASS && type != ICE;
    }

    static boolean passable(int type) {
        return type == AIR || type == TORCH;
    }

    static boolean hidesFace(int neighbor, int self) {
        if (neighbor == AIR || neighbor == TORCH) return false;
        if (neighbor == self && (self == GLASS || self == LEAVES || self == ICE)) return true;
        return opaque(neighbor);
    }

    static int tileFor(int type, int ny) {
        if (!isBlock(type)) return 3;
        Block spec = BLOCKS[type];
        if (ny > 0) return spec.top;
        if (ny < 0) return spec.bottom;
        return spec.side;
    }

    static int dropFor(int type) {
        return isBlock(type) ? BLOCKS[type].drop : 0;
    }

    static int breakMs(int type, int heldId) {
        if (!isBlock(type)) return 400;
        Block block = BLOCKS[type];
        int ms = block.hard;
        if (isTool(heldId) && !block.tool.isEmpty() && block.tool.equals(GOODS[heldId].tool)) {
            int tier = GOODS[heldId].tier;
            ms = (int) (ms * (tier >= 3 ? 0.12 : tier >= 2 ? 0.2 : 0.34));
        }
        return ms;
    }

    static int smeltOf(int id) {
        if (id == IRON_ORE) return IRON;
        if (id == COPPER_ORE) return COPPER_INGOT;
        if (id == GOLD_ORE) return GOLD_INGOT;
        if (id == SAND) return GLASS;
        if (id == COBBLE) return STONE;
        if (id == CLAY) return BRICKS;
        return 0;
    }

    static int fuelOf(int id) {
        if (id == COAL) return 8;
        if (id == COAL_BLOCK) return 72;
        if (id == WOOD) return 3;
        if (id == PLANKS) return 2;
        if (id == STICK) return 1;
        return 0;
    }

    static int stackLimit(int id) {
        return isTool(id) ? 1 : STACK_MAX;
    }

    private static Recipe shaped(String name, int out, int n, int w, int[] grid) {
        return new Recipe(name, out, n, w, grid, false, null);
    }

    private static Recipe tool(String name, int out, int mat, int w, int[] grid) {
        int[] mapped = new int[grid.length];
        for (int i = 0; i < grid.length; i++) {
            mapped[i] = grid[i] == 1 ? mat : grid[i] == 2 ? STICK : 0;
        }
        return new Recipe(name, out, 1, w, mapped, true, null);
    }

    private static final int[] PICK_GRID = {1, 1, 1, 0, 2, 0, 0, 2, 0};
    private static final int[] AXE_GRID = {1, 1, 1, 2, 0, 2};
    private static final int[] SHOVEL_GRID = {1, 2, 2};
    private static final int[] HOE_GRID = {1, 1, 0, 2, 0, 2};

    static final Recipe[] GRID_RECIPES = {
        shaped("Planks", PLANKS, 4, 1, new int[] {WOOD}),
        shaped("Sticks", STICK, 4, 1, new int[] {PLANKS, PLANKS}),
        shaped("Torch", TORCH, 4, 1, new int[] {COAL, STICK}),
        shaped("Bench", BENCH, 1, 2, new int[] {PLANKS, PLANKS, PLANKS, PLANKS}),
        shaped("Stone bricks", STONE_BRICKS, 4, 2, new int[] {COBBLE, COBBLE, COBBLE, COBBLE}),
        shaped("Sandstone", SANDSTONE, 4, 2, new int[] {SAND, SAND, SAND, SAND}),
        shaped("Bricks", BRICKS, 4, 2, new int[] {CLAY, CLAY, CLAY, CLAY}),
        new Recipe("Mossy cobble", MOSS, 1, 0, null, false, new int[][] {{COBBLE, 1}, {LEAVES, 1}}),
        shaped("Bookshelf", BOOKSHELF, 1, 3, new int[] {PLANKS, PLANKS, PLANKS, 0, 0, 0, PLANKS, PLANKS, PLANKS}),
        shaped("Furnace", FURNACE, 1, 3, new int[] {COBBLE, COBBLE, COBBLE, COBBLE, 0, COBBLE, COBBLE, COBBLE, COBBLE}),
        shaped("Chest", CHEST, 1, 3, new int[] {PLANKS, PLANKS, PLANKS, PLANKS, 0, PLANKS, PLANKS, PLANKS, PLANKS}),
        shaped("Coal block", COAL_BLOCK, 1, 3, fill(9, COAL)),
        shaped("Coal", COAL, 9, 1, new int[] {COAL_BLOCK}),
        shaped("Iron block", IRON_BLOCK, 1, 3, fill(9, IRON)),
        shaped("Iron", IRON, 9, 1, new int[] {IRON_BLOCK}),
        shaped("Copper block", COPPER_BLOCK, 1, 3, fill(9, COPPER_INGOT)),
        shaped("Copper", COPPER_INGOT, 9, 1, new int[] {COPPER_BLOCK}),
        shaped("Gold block", GOLD_BLOCK, 1, 3, fill(9, GOLD_INGOT)),
        shaped("Gold", GOLD_INGOT, 9, 1, new int[] {GOLD_BLOCK}),
        tool("Wood pick", PICK, PLANKS, 3, PICK_GRID),
        tool("Wood axe", AXE, PLANKS, 2, AXE_GRID),
        tool("Wood shovel", SHOVEL, PLANKS, 1, SHOVEL_GRID),
        tool("Wood hoe", HOE, PLANKS, 2, HOE_GRID),
        tool("Stone pick", STONE_PICK, COBBLE, 3, PICK_GRID),
        tool("Stone axe", STONE_AXE, COBBLE, 2, AXE_GRID),
        tool("Stone shovel", STONE_SHOVEL, COBBLE, 1, SHOVEL_GRID),
        tool("Stone hoe", STONE_HOE, COBBLE, 2, HOE_GRID),
        tool("Iron pick", IRON_PICK, IRON, 3, PICK_GRID),
        tool("Iron axe", IRON_AXE, IRON, 2, AXE_GRID),
        tool("Iron shovel", IRON_SHOVEL, IRON, 1, SHOVEL_GRID),
        tool("Iron hoe", IRON_HOE, IRON, 2, HOE_GRID),
    };

    private static int[] fill(int n, int id) {
        int[] out = new int[n];
        java.util.Arrays.fill(out, id);
        return out;
    }

    static CraftHit matchCraft(int[] ids, int width, int height) {
        for (Recipe recipe : GRID_RECIPES) {
            if (recipe.shapeless != null) {
                int[] cells = matchShapeless(ids, recipe);
                if (cells != null) return new CraftHit(recipe, cells);
                continue;
            }
            if (recipe.w > width || recipe.h > height) continue;
            int[] cells = matchShaped(ids, width, height, recipe);
            if (cells != null) return new CraftHit(recipe, cells);
        }
        return null;
    }

    private static int[] mirrorGrid(int[] grid, int w, int h) {
        int[] out = new int[grid.length];
        for (int y = 0; y < h; y++) {
            for (int x = 0; x < w; x++) out[x + y * w] = grid[w - 1 - x + y * w];
        }
        return out;
    }

    private static int[] matchShaped(int[] ids, int width, int height, Recipe recipe) {
        int[][] patterns = recipe.mirror
            ? new int[][] {recipe.grid, mirrorGrid(recipe.grid, recipe.w, recipe.h)}
            : new int[][] {recipe.grid};
        for (int[] grid : patterns) {
            for (int oy = 0; oy <= height - recipe.h; oy++) {
                for (int ox = 0; ox <= width - recipe.w; ox++) {
                    int[] cells = new int[recipe.w * recipe.h];
                    int count = 0;
                    boolean ok = true;
                    for (int y = 0; y < height && ok; y++) {
                        for (int x = 0; x < width; x++) {
                            int id = ids[x + y * width];
                            boolean inside = x >= ox && x < ox + recipe.w && y >= oy && y < oy + recipe.h;
                            int expect = inside ? grid[x - ox + (y - oy) * recipe.w] : 0;
                            if (id != expect) {
                                ok = false;
                                break;
                            }
                            if (expect != 0) cells[count++] = x + y * width;
                        }
                    }
                    if (ok && count > 0) {
                        int[] trimmed = new int[count];
                        System.arraycopy(cells, 0, trimmed, 0, count);
                        return trimmed;
                    }
                }
            }
        }
        return null;
    }

    private static int[] matchShapeless(int[] ids, Recipe recipe) {
        int have = 0;
        for (int id : ids) if (id != 0) have++;
        int need = 0;
        for (int[] pair : recipe.shapeless) need += pair[1];
        if (have != need) return null;
        int[] bag = new int[128];
        int[] cells = new int[have];
        int n = 0;
        for (int i = 0; i < ids.length; i++) {
            if (ids[i] == 0) continue;
            bag[ids[i]]++;
            cells[n++] = i;
        }
        for (int[] pair : recipe.shapeless) {
            if (bag[pair[0]] != pair[1]) return null;
        }
        return cells;
    }

    static double noise(int x, int y, int seed) {
        int n = x * 374761393 + y * 668265263 + seed * 144067;
        n = (n ^ (n >>> 13)) * 1274126177;
        return unsignedUnit(n ^ (n >>> 16));
    }

    static double unsignedUnit(int n) {
        double value = n < 0 ? n + 4294967296.0 : n;
        return value / 4294967296.0;
    }

    static int clampByte(double v) {
        if (v < 0) return 0;
        if (v > 255) return 255;
        return (int) v;
    }

    static double vary(double n, double amt) {
        return (n - 0.5) * amt;
    }

    static int rgb(int r, int g, int b) {
        return 0xFF000000 | (clampByte(r) << 16) | (clampByte(g) << 8) | clampByte(b);
    }

    static int paint(int tile, int x, int y) {
        switch (tile) {
            case 0: return grassTop(x, y);
            case 1: return grassSide(x, y);
            case 2: return dirt(x, y);
            case 3: return stone(x, y);
            case 4: return woodSide(x, y);
            case 5: return woodTop(x, y);
            case 6: return plank(x, y);
            case 7: return cobble(x, y);
            case 8: return speck(x, y, 214, 196, 120, 28, 20);
            case 9: return gravel(x, y);
            case 10: return leaf(x, y);
            case 11: return glass(x, y);
            case 12: return brick(x, y);
            case 13: return stoneBrick(x, y);
            case 14: return sandstone(x, y);
            case 15: return speck(x, y, 150, 158, 168, 18, 21);
            case 16: return moss(x, y);
            case 17: return speck(x, y, 236, 240, 244, 12, 22);
            case 18: return speck(x, y, 170, 214, 228, 16, 23);
            case 19: return speck(x, y, 28, 16, 42, 14, 24);
            case 20: return ore(x, y, 30, 30, 30, 30);
            case 21: return ore(x, y, 196, 174, 156, 31);
            case 22: return ore(x, y, 196, 112, 64, 32);
            case 23: return ore(x, y, 230, 186, 64, 33);
            case 24: return speck(x, y, 28, 28, 28, 10, 34);
            case 25: return speck(x, y, 210, 214, 218, 14, 35);
            case 26: return speck(x, y, 196, 106, 58, 16, 36);
            case 27: return speck(x, y, 230, 186, 60, 16, 37);
            case 28: return bookshelf(x, y);
            case 29: return bench(x, y);
            case 30: return wool(x, y, 236, 234, 226, 40);
            case 31: return wool(x, y, 214, 122, 48, 41);
            case 32: return wool(x, y, 224, 196, 64, 42);
            case 33: return wool(x, y, 176, 52, 48, 43);
            case 34: return wool(x, y, 52, 130, 54, 44);
            case 35: return wool(x, y, 48, 78, 168, 45);
            case 36: return wool(x, y, 104, 52, 140, 46);
            case 37: return wool(x, y, 36, 38, 42, 47);
            case 38: return furnace(x, y);
            case 39: return chest(x, y);
            default: return stone(x, y);
        }
    }

    private static int speck(int x, int y, int r, int g, int b, int amt, int seed) {
        double n = noise(x, y, seed);
        return rgb(clampByte(r + vary(n, amt)), clampByte(g + vary(n, amt * 0.85)), clampByte(b + vary(n, amt * 0.7)));
    }

    private static int ore(int x, int y, int r, int g, int b, int seed) {
        if (noise(x, y, seed) > 0.84) return rgb(r, g, b);
        return speck(x, y, 138, 140, 144, 22, 5);
    }

    private static int wool(int x, int y, int r, int g, int b, int seed) {
        double n = noise(x, y, seed);
        int fiber = (x + y) % 7 == 0 ? -18 : 0;
        return rgb(clampByte(r + vary(n, 16) + fiber), clampByte(g + vary(n, 16) + fiber), clampByte(b + vary(n, 16) + fiber));
    }

    private static int grassTop(int x, int y) {
        double n = noise(x, y, 1);
        double n2 = noise(x, y, 2);
        double r = 74 + vary(n, 30);
        double g = 158 + vary(n, 40);
        double b = 58 + vary(n2, 22);
        if (n2 > 0.86) {
            r -= 18;
            g -= 34;
            b -= 12;
        }
        return rgb(clampByte(r), clampByte(g), clampByte(b));
    }

    private static int dirt(int x, int y) {
        double n = noise(x, y, 4);
        return rgb(clampByte(118 + vary(n, 26)), clampByte(76 + vary(n, 18)), clampByte(40 + vary(n, 14)));
    }

    private static int grassSide(int x, int y) {
        double edge = 9 + noise(x, 3, 3) * 8;
        return y < edge ? grassTop(x, y) : dirt(x, y);
    }

    private static int stone(int x, int y) {
        double n = noise(x, y, 5);
        double r = 138 + vary(n, 24);
        double g = 140 + vary(n, 24);
        double b = 144 + vary(n, 18);
        if (noise(x, y, 6) > 0.92) {
            r -= 40;
            g -= 40;
            b -= 36;
        }
        return rgb(clampByte(r), clampByte(g), clampByte(b));
    }

    private static int woodSide(int x, int y) {
        int stripe = x / 5;
        double n = noise(x, y, 7);
        int[] base = stripe % 2 != 0 ? new int[] {164, 108, 56} : new int[] {126, 80, 38};
        return rgb(clampByte(base[0] + vary(n, 14)), clampByte(base[1] + vary(n, 14)), clampByte(base[2] + vary(n, 14)));
    }

    private static int woodTop(int x, int y) {
        double dx = x - 31.5;
        double dy = y - 31.5;
        int ring = (int) (Math.sqrt(dx * dx + dy * dy) / 4.5);
        double n = noise(x, y, 8);
        int[] base = ring % 2 != 0 ? new int[] {176, 128, 72} : new int[] {138, 92, 48};
        return rgb(clampByte(base[0] + vary(n, 12)), clampByte(base[1] + vary(n, 12)), clampByte(base[2] + vary(n, 12)));
    }

    private static int plank(int x, int y) {
        int band = y / 10;
        double n = noise(x, y, 9);
        int[] base = band % 2 != 0 ? new int[] {196, 154, 92} : new int[] {164, 122, 68};
        int seam = y % 10 < 1 ? -30 : 0;
        return rgb(clampByte(base[0] + vary(n, 12) + seam), clampByte(base[1] + vary(n, 12) + seam), clampByte(base[2] + vary(n, 12) + seam));
    }

    private static int cobble(int x, int y) {
        double n = noise(x / 8, y / 7, 11);
        boolean crack = x % 8 == 0 || y % 7 == 0;
        double base = crack ? 70 : 120 + n * 40;
        return rgb(clampByte(base), clampByte(base + 2), clampByte(base + 6));
    }

    private static int gravel(int x, int y) {
        double cell = noise(x / 6, y / 6, 13);
        double shade = 90 + cell * 70;
        return rgb(clampByte(shade), clampByte(shade - 2), clampByte(shade - 6));
    }

    private static int leaf(int x, int y) {
        double n = noise(x, y, 14);
        double r = 48 + vary(n, 24);
        double g = 120 + vary(n, 36);
        double b = 42 + vary(n, 16);
        if (n > 0.9) {
            r = 30;
            g = 70;
            b = 28;
        }
        return rgb(clampByte(r), clampByte(g), clampByte(b));
    }

    private static int glass(int x, int y) {
        boolean pane = x < 3 || y < 3 || x > 60 || y > 60;
        boolean shine = Math.abs(x - y) < 3;
        if (pane) return rgb(210, 230, 236);
        if (shine) return rgb(236, 248, 252);
        return rgb(176, 214, 224);
    }

    private static int brick(int x, int y) {
        int row = y / 14;
        int shift = row % 2 != 0 ? 16 : 0;
        boolean mortar = y % 14 < 2 || (x + shift) % 32 < 2;
        if (mortar) return rgb(168, 160, 150);
        double n = noise(x, y, 15);
        return rgb(clampByte(168 + vary(n, 18)), clampByte(78 + vary(n, 12)), clampByte(62 + vary(n, 10)));
    }

    private static int stoneBrick(int x, int y) {
        int row = y / 16;
        int shift = row % 2 != 0 ? 16 : 0;
        boolean mortar = y % 16 < 2 || (x + shift) % 32 < 2;
        if (mortar) return rgb(90, 92, 96);
        return stone(x, y);
    }

    private static int sandstone(int x, int y) {
        int band = y / 8;
        double n = noise(x, y, 16);
        int[] base = band % 2 != 0 ? new int[] {224, 196, 130} : new int[] {206, 176, 112};
        return rgb(clampByte(base[0] + vary(n, 10)), clampByte(base[1] + vary(n, 10)), clampByte(base[2] + vary(n, 10)));
    }

    private static int moss(int x, int y) {
        if (noise(x, y, 17) > 0.45) {
            return rgb(clampByte(70 + vary(noise(x, y, 18), 20)), clampByte(110 + vary(noise(x, y, 19), 24)), 48);
        }
        return cobble(x, y);
    }

    private static int bookshelf(int x, int y) {
        if (x < 6 || x > 57) return plank(x, y);
        if (y % 16 < 2) return plank(x, y);
        int book = x / 7;
        int[][] colors = {{150, 48, 42}, {48, 78, 150}, {48, 120, 64}, {120, 86, 40}, {90, 50, 120}};
        int[] c = colors[book % colors.length];
        return rgb(c[0], c[1], c[2]);
    }

    private static int bench(int x, int y) {
        boolean grid = x % 21 < 2 || y % 21 < 2;
        int base = plank(x, y);
        if (!grid) return base;
        int r = ((base >> 16) & 255) - 40;
        int g = ((base >> 8) & 255) - 40;
        int b = (base & 255) - 40;
        return rgb(r, g, b);
    }

    private static int furnace(int x, int y) {
        boolean mouth = x > 18 && x < 46 && y > 22 && y < 46;
        if (mouth) return rgb(40, 36, 34);
        boolean lip = x > 16 && x < 48 && y > 20 && y < 48 && (x < 20 || x > 44 || y < 24 || y > 44);
        if (lip) return rgb(70, 68, 66);
        return stone(x, y);
    }

    private static int chest(int x, int y) {
        if (y > 28 && y < 34) return rgb(92, 64, 32);
        if (x > 28 && x < 36 && y > 24 && y < 40) return rgb(230, 190, 70);
        return plank(x, y);
    }

    private Catalog() {}
}
