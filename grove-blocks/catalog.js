export const AIR = 0;
export const GRASS = 1;
export const DIRT = 2;
export const STONE = 3;
export const WOOD = 4;
export const PLANKS = 5;
export const COBBLE = 6;
export const SAND = 7;
export const GRAVEL = 8;
export const LEAVES = 9;
export const GLASS = 10;
export const BRICKS = 11;
export const STONE_BRICKS = 12;
export const SANDSTONE = 13;
export const CLAY = 14;
export const MOSS = 15;
export const SNOW = 16;
export const ICE = 17;
export const OBSIDIAN = 18;
export const COAL_ORE = 19;
export const IRON_ORE = 20;
export const COPPER_ORE = 21;
export const GOLD_ORE = 22;
export const COAL_BLOCK = 23;
export const IRON_BLOCK = 24;
export const COPPER_BLOCK = 25;
export const GOLD_BLOCK = 26;
export const BOOKSHELF = 27;
export const BENCH = 28;
export const WOOL_WHITE = 29;
export const WOOL_ORANGE = 30;
export const WOOL_YELLOW = 31;
export const WOOL_RED = 32;
export const WOOL_GREEN = 33;
export const WOOL_BLUE = 34;
export const WOOL_PURPLE = 35;
export const WOOL_BLACK = 36;
export const TORCH = 37;
export const FURNACE = 38;
export const CHEST = 39;

export const STICK = 100;
export const COAL = 101;
export const AXE = 102;
export const PICK = 103;
export const SHOVEL = 104;
export const HOE = 105;
export const STONE_AXE = 106;
export const STONE_PICK = 107;
export const STONE_SHOVEL = 108;
export const STONE_HOE = 109;
export const IRON = 110;
export const COPPER_INGOT = 111;
export const GOLD_INGOT = 112;
export const IRON_AXE = 113;
export const IRON_PICK = 114;
export const IRON_SHOVEL = 115;
export const IRON_HOE = 116;

export const ATLAS_COLS = 8;
export const ATLAS_ROWS = 5;
export const ATLAS_W = 512;
export const ATLAS_H = 320;

const WOOL = [WOOL_WHITE, WOOL_ORANGE, WOOL_YELLOW, WOOL_RED, WOOL_GREEN, WOOL_BLUE, WOOL_PURPLE, WOOL_BLACK];

const BLOCKS = {
  [GRASS]: { name: "Grass", swatch: "#4e9e3e", hard: 320, tool: "shovel", drop: DIRT, tile: { top: 0, side: 1, bottom: 2 } },
  [DIRT]: { name: "Dirt", swatch: "#7a5230", hard: 280, tool: "shovel", drop: DIRT, tile: { all: 2 } },
  [STONE]: { name: "Stone", swatch: "#8b8e93", hard: 780, tool: "pick", drop: COBBLE, tile: { all: 3 } },
  [WOOD]: { name: "Log", swatch: "#8d5a30", hard: 560, tool: "axe", drop: WOOD, tile: { top: 5, side: 4, bottom: 5 } },
  [PLANKS]: { name: "Planks", swatch: "#c4a36a", hard: 420, tool: "axe", drop: PLANKS, tile: { all: 6 } },
  [COBBLE]: { name: "Cobble", swatch: "#6e7278", hard: 740, tool: "pick", drop: COBBLE, tile: { all: 7 } },
  [SAND]: { name: "Sand", swatch: "#e4d39a", hard: 260, tool: "shovel", drop: SAND, tile: { all: 8 } },
  [GRAVEL]: { name: "Gravel", swatch: "#8d8a84", hard: 280, tool: "shovel", drop: GRAVEL, tile: { all: 9 } },
  [LEAVES]: { name: "Leaves", swatch: "#3f8f32", hard: 160, tool: "hoe", drop: 0, tile: { all: 10 } },
  [GLASS]: { name: "Glass", swatch: "#c5e4ee", hard: 240, tool: "pick", drop: 0, tile: { all: 11 } },
  [BRICKS]: { name: "Bricks", swatch: "#a85a48", hard: 760, tool: "pick", drop: BRICKS, tile: { all: 12 } },
  [STONE_BRICKS]: { name: "Stone bricks", swatch: "#7d8288", hard: 760, tool: "pick", drop: STONE_BRICKS, tile: { all: 13 } },
  [SANDSTONE]: { name: "Sandstone", swatch: "#e0c98a", hard: 620, tool: "pick", drop: SANDSTONE, tile: { all: 14 } },
  [CLAY]: { name: "Clay", swatch: "#9aa4ae", hard: 320, tool: "shovel", drop: CLAY, tile: { all: 15 } },
  [MOSS]: { name: "Mossy cobble", swatch: "#5d6e48", hard: 720, tool: "pick", drop: MOSS, tile: { all: 16 } },
  [SNOW]: { name: "Snow", swatch: "#f4f7fb", hard: 180, tool: "shovel", drop: SNOW, tile: { all: 17 } },
  [ICE]: { name: "Ice", swatch: "#b9e4f2", hard: 360, tool: "pick", drop: ICE, tile: { all: 18 } },
  [OBSIDIAN]: { name: "Obsidian", swatch: "#241432", hard: 1600, tool: "pick", drop: OBSIDIAN, tile: { all: 19 } },
  [COAL_ORE]: { name: "Coal ore", swatch: "#4a4e52", hard: 820, tool: "pick", drop: COAL, tile: { all: 20 } },
  [IRON_ORE]: { name: "Iron ore", swatch: "#a08a78", hard: 860, tool: "pick", drop: IRON_ORE, tile: { all: 21 } },
  [COPPER_ORE]: { name: "Copper ore", swatch: "#b86a3c", hard: 820, tool: "pick", drop: COPPER_ORE, tile: { all: 22 } },
  [GOLD_ORE]: { name: "Gold ore", swatch: "#c6a24a", hard: 860, tool: "pick", drop: GOLD_ORE, tile: { all: 23 } },
  [COAL_BLOCK]: { name: "Coal block", swatch: "#1c1c1c", hard: 740, tool: "pick", drop: COAL_BLOCK, tile: { all: 24 } },
  [IRON_BLOCK]: { name: "Iron block", swatch: "#d9dde2", hard: 900, tool: "pick", drop: IRON_BLOCK, tile: { all: 25 } },
  [COPPER_BLOCK]: { name: "Copper block", swatch: "#c46a3a", hard: 860, tool: "pick", drop: COPPER_BLOCK, tile: { all: 26 } },
  [GOLD_BLOCK]: { name: "Gold block", swatch: "#f0c84a", hard: 860, tool: "pick", drop: GOLD_BLOCK, tile: { all: 27 } },
  [BOOKSHELF]: { name: "Bookshelf", swatch: "#8d5a34", hard: 420, tool: "axe", drop: BOOKSHELF, tile: { top: 6, side: 28, bottom: 6 } },
  [BENCH]: { name: "Bench", swatch: "#b88848", hard: 420, tool: "axe", drop: BENCH, tile: { top: 29, side: 6, bottom: 6 } },
  [WOOL_WHITE]: { name: "White wool", swatch: "#f3f1ea", hard: 240, tool: "", drop: WOOL_WHITE, tile: { all: 30 } },
  [WOOL_ORANGE]: { name: "Orange wool", swatch: "#e28a32", hard: 240, tool: "", drop: WOOL_ORANGE, tile: { all: 31 } },
  [WOOL_YELLOW]: { name: "Yellow wool", swatch: "#ecd24a", hard: 240, tool: "", drop: WOOL_YELLOW, tile: { all: 32 } },
  [WOOL_RED]: { name: "Red wool", swatch: "#b83838", hard: 240, tool: "", drop: WOOL_RED, tile: { all: 33 } },
  [WOOL_GREEN]: { name: "Green wool", swatch: "#3e8a3a", hard: 240, tool: "", drop: WOOL_GREEN, tile: { all: 34 } },
  [WOOL_BLUE]: { name: "Blue wool", swatch: "#3a5eae", hard: 240, tool: "", drop: WOOL_BLUE, tile: { all: 35 } },
  [WOOL_PURPLE]: { name: "Purple wool", swatch: "#6a3a8a", hard: 240, tool: "", drop: WOOL_PURPLE, tile: { all: 36 } },
  [WOOL_BLACK]: { name: "Black wool", swatch: "#2a2c30", hard: 240, tool: "", drop: WOOL_BLACK, tile: { all: 37 } },
  [TORCH]: { name: "Torch", swatch: "#e6a23c", hard: 40, tool: "", drop: TORCH, tile: { all: 4 } },
  [FURNACE]: { name: "Furnace", swatch: "#5c5f64", hard: 820, tool: "pick", drop: FURNACE, tile: { all: 38 } },
  [CHEST]: { name: "Chest", swatch: "#a66a32", hard: 420, tool: "axe", drop: CHEST, tile: { all: 39 } },
};

const GOODS = {
  [STICK]: { name: "Stick", swatch: "#c2a06a" },
  [COAL]: { name: "Coal", swatch: "#2a2a2a" },
  [AXE]: { name: "Wood axe", swatch: "#d7b07a", tool: "axe", tier: 1 },
  [PICK]: { name: "Wood pick", swatch: "#c49a6c", tool: "pick", tier: 1 },
  [SHOVEL]: { name: "Wood shovel", swatch: "#b89068", tool: "shovel", tier: 1 },
  [HOE]: { name: "Wood hoe", swatch: "#c8a060", tool: "hoe", tier: 1 },
  [STONE_AXE]: { name: "Stone axe", swatch: "#8e9398", tool: "axe", tier: 2 },
  [STONE_PICK]: { name: "Stone pick", swatch: "#7e848a", tool: "pick", tier: 2 },
  [STONE_SHOVEL]: { name: "Stone shovel", swatch: "#8a9096", tool: "shovel", tier: 2 },
  [STONE_HOE]: { name: "Stone hoe", swatch: "#90969c", tool: "hoe", tier: 2 },
  [IRON]: { name: "Iron", swatch: "#d5dbe2" },
  [COPPER_INGOT]: { name: "Copper", swatch: "#d4844e" },
  [GOLD_INGOT]: { name: "Gold", swatch: "#f2d15a" },
  [IRON_AXE]: { name: "Iron axe", swatch: "#c5ccd4", tool: "axe", tier: 3 },
  [IRON_PICK]: { name: "Iron pick", swatch: "#b7c0c8", tool: "pick", tier: 3 },
  [IRON_SHOVEL]: { name: "Iron shovel", swatch: "#c0c8d0", tool: "shovel", tier: 3 },
  [IRON_HOE]: { name: "Iron hoe", swatch: "#ccd2d8", tool: "hoe", tier: 3 },
};

export const SMELT_MS = 2800;

export const SMELT = {
  [IRON_ORE]: IRON,
  [COPPER_ORE]: COPPER_INGOT,
  [GOLD_ORE]: GOLD_INGOT,
  [SAND]: GLASS,
  [COBBLE]: STONE,
  [CLAY]: BRICKS,
};

export const FUEL = {
  [COAL]: 8,
  [COAL_BLOCK]: 72,
  [WOOD]: 3,
  [PLANKS]: 2,
  [STICK]: 1,
};

export const CHEST_STACKS = 12;
export const STACK_MAX = 64;

export const RECIPES = [
  { name: "Planks", out: PLANKS, n: 4, need: [[WOOD, 1]] },
  { name: "Sticks", out: STICK, n: 4, need: [[PLANKS, 2]] },
  { name: "Torch", out: TORCH, n: 4, need: [[COAL, 1], [STICK, 1]] },
  { name: "Wood axe", out: AXE, n: 1, need: [[PLANKS, 3], [STICK, 2]] },
  { name: "Wood pick", out: PICK, n: 1, need: [[PLANKS, 3], [STICK, 2]] },
  { name: "Wood shovel", out: SHOVEL, n: 1, need: [[PLANKS, 1], [STICK, 2]] },
  { name: "Wood hoe", out: HOE, n: 1, need: [[PLANKS, 2], [STICK, 2]] },
  { name: "Stone axe", out: STONE_AXE, n: 1, need: [[COBBLE, 3], [STICK, 2]] },
  { name: "Stone pick", out: STONE_PICK, n: 1, need: [[COBBLE, 3], [STICK, 2]] },
  { name: "Stone shovel", out: STONE_SHOVEL, n: 1, need: [[COBBLE, 1], [STICK, 2]] },
  { name: "Stone hoe", out: STONE_HOE, n: 1, need: [[COBBLE, 2], [STICK, 2]] },
  { name: "Stone bricks", out: STONE_BRICKS, n: 4, need: [[COBBLE, 4]] },
  { name: "Sandstone", out: SANDSTONE, n: 4, need: [[SAND, 4]] },
  { name: "Bricks", out: BRICKS, n: 4, need: [[CLAY, 4]] },
  { name: "Bookshelf", out: BOOKSHELF, n: 1, need: [[PLANKS, 6]] },
  { name: "Bench", out: BENCH, n: 1, need: [[PLANKS, 4]] },
  { name: "Glass", out: GLASS, n: 1, need: [[SAND, 4]] },
  { name: "Mossy cobble", out: MOSS, n: 1, need: [[COBBLE, 1], [LEAVES, 1]] },
  { name: "Furnace", out: FURNACE, n: 1, need: [[COBBLE, 8]] },
  { name: "Chest", out: CHEST, n: 1, need: [[PLANKS, 8]] },
  { name: "Coal block", out: COAL_BLOCK, n: 1, need: [[COAL, 9]] },
  { name: "Coal", out: COAL, n: 9, need: [[COAL_BLOCK, 1]] },
  { name: "Iron block", out: IRON_BLOCK, n: 1, need: [[IRON, 9]] },
  { name: "Iron", out: IRON, n: 9, need: [[IRON_BLOCK, 1]] },
  { name: "Copper block", out: COPPER_BLOCK, n: 1, need: [[COPPER_INGOT, 9]] },
  { name: "Copper", out: COPPER_INGOT, n: 9, need: [[COPPER_BLOCK, 1]] },
  { name: "Gold block", out: GOLD_BLOCK, n: 1, need: [[GOLD_INGOT, 9]] },
  { name: "Gold", out: GOLD_INGOT, n: 9, need: [[GOLD_BLOCK, 1]] },
  { name: "Iron axe", out: IRON_AXE, n: 1, need: [[IRON, 3], [STICK, 2]] },
  { name: "Iron pick", out: IRON_PICK, n: 1, need: [[IRON, 3], [STICK, 2]] },
  { name: "Iron shovel", out: IRON_SHOVEL, n: 1, need: [[IRON, 1], [STICK, 2]] },
  { name: "Iron hoe", out: IRON_HOE, n: 1, need: [[IRON, 2], [STICK, 2]] },
];

export const WOOL_IDS = WOOL;
export const STARTER_HOTBAR = [AXE, PICK, SHOVEL, HOE, TORCH, 0, 0, 0, 0];

function shaped(name, out, n, w, grid, mirror) {
  return { name, out, n, w, h: grid.length / w, grid, mirror: !!mirror };
}

function tool(name, out, mat, w, grid) {
  return shaped(name, out, 1, w, grid.map((cell) => (cell === 1 ? mat : cell === 2 ? STICK : 0)), true);
}

const PICK_GRID = [1, 1, 1, 0, 2, 0, 0, 2, 0];
const AXE_GRID = [1, 1, 1, 2, 0, 2];
const SHOVEL_GRID = [1, 2, 2];
const HOE_GRID = [1, 1, 0, 2, 0, 2];

export const GRID_RECIPES = [
  shaped("Planks", PLANKS, 4, 1, [WOOD]),
  shaped("Sticks", STICK, 4, 1, [PLANKS, PLANKS]),
  shaped("Torch", TORCH, 4, 1, [COAL, STICK]),
  shaped("Bench", BENCH, 1, 2, [PLANKS, PLANKS, PLANKS, PLANKS]),
  shaped("Stone bricks", STONE_BRICKS, 4, 2, [COBBLE, COBBLE, COBBLE, COBBLE]),
  shaped("Sandstone", SANDSTONE, 4, 2, [SAND, SAND, SAND, SAND]),
  shaped("Bricks", BRICKS, 4, 2, [CLAY, CLAY, CLAY, CLAY]),
  { name: "Mossy cobble", out: MOSS, n: 1, shapeless: [[COBBLE, 1], [LEAVES, 1]] },
  shaped("Bookshelf", BOOKSHELF, 1, 3, [PLANKS, PLANKS, PLANKS, 0, 0, 0, PLANKS, PLANKS, PLANKS]),
  shaped("Furnace", FURNACE, 1, 3, [COBBLE, COBBLE, COBBLE, COBBLE, 0, COBBLE, COBBLE, COBBLE, COBBLE]),
  shaped("Chest", CHEST, 1, 3, [PLANKS, PLANKS, PLANKS, PLANKS, 0, PLANKS, PLANKS, PLANKS, PLANKS]),
  shaped("Coal block", COAL_BLOCK, 1, 3, Array(9).fill(COAL)),
  shaped("Coal", COAL, 9, 1, [COAL_BLOCK]),
  shaped("Iron block", IRON_BLOCK, 1, 3, Array(9).fill(IRON)),
  shaped("Iron", IRON, 9, 1, [IRON_BLOCK]),
  shaped("Copper block", COPPER_BLOCK, 1, 3, Array(9).fill(COPPER_INGOT)),
  shaped("Copper", COPPER_INGOT, 9, 1, [COPPER_BLOCK]),
  shaped("Gold block", GOLD_BLOCK, 1, 3, Array(9).fill(GOLD_INGOT)),
  shaped("Gold", GOLD_INGOT, 9, 1, [GOLD_BLOCK]),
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
];

function mirrorGrid(grid, w, h) {
  const out = [];
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) out.push(grid[w - 1 - x + y * w]);
  }
  return out;
}

function matchShaped(ids, width, height, recipe) {
  const patterns = [recipe.grid];
  if (recipe.mirror) patterns.push(mirrorGrid(recipe.grid, recipe.w, recipe.h));
  for (const grid of patterns) {
    for (let oy = 0; oy <= height - recipe.h; oy++) {
      for (let ox = 0; ox <= width - recipe.w; ox++) {
        const cells = [];
        let ok = true;
        for (let y = 0; y < height && ok; y++) {
          for (let x = 0; x < width; x++) {
            const id = ids[x + y * width] || 0;
            const inside = x >= ox && x < ox + recipe.w && y >= oy && y < oy + recipe.h;
            const expect = inside ? grid[x - ox + (y - oy) * recipe.w] || 0 : 0;
            if (id !== expect) ok = false;
            else if (expect) cells.push(x + y * width);
          }
        }
        if (ok && cells.length) return cells;
      }
    }
  }
  return null;
}

function matchShapeless(ids, recipe) {
  const have = [];
  ids.forEach((id, i) => {
    if (id) have.push([id, i]);
  });
  const need = recipe.shapeless.reduce((sum, pair) => sum + pair[1], 0);
  if (have.length !== need) return null;
  const bag = Object.create(null);
  for (const [id] of have) bag[id] = (bag[id] || 0) + 1;
  for (const [id, n] of recipe.shapeless) {
    if ((bag[id] || 0) !== n) return null;
  }
  return have.map((pair) => pair[1]);
}

export function matchCraft(ids, width, height) {
  for (const recipe of GRID_RECIPES) {
    if (recipe.shapeless) {
      const cells = matchShapeless(ids, recipe);
      if (cells) return { recipe, cells };
      continue;
    }
    if (recipe.w > width || recipe.h > height) continue;
    const cells = matchShaped(ids, width, height, recipe);
    if (cells) return { recipe, cells };
  }
  return null;
}

export function isBlock(id) {
  return !!BLOCKS[id];
}

export function isTool(id) {
  return !!(GOODS[id] && GOODS[id].tool);
}

export function nameOf(id) {
  if (!id) return "Empty";
  return (BLOCKS[id] || GOODS[id] || {}).name || "Item";
}

export function swatchOf(id) {
  return (BLOCKS[id] || GOODS[id] || {}).swatch || "#666";
}

export function opaque(type) {
  return type !== AIR && type !== TORCH && type !== LEAVES && type !== GLASS && type !== ICE;
}

export function passable(type) {
  return type === AIR || type === TORCH;
}

export function hidesFace(neighbor, self) {
  if (neighbor === AIR || neighbor === TORCH) return false;
  if (neighbor === self && (self === GLASS || self === LEAVES || self === ICE)) return true;
  return opaque(neighbor);
}

export function tileFor(type, ny) {
  const spec = BLOCKS[type] && BLOCKS[type].tile;
  if (!spec) return 3;
  if (ny > 0) return spec.top ?? spec.all;
  if (ny < 0) return spec.bottom ?? spec.all;
  return spec.side ?? spec.all;
}

export function dropFor(type) {
  const block = BLOCKS[type];
  if (!block) return 0;
  return block.drop;
}

export function breakMs(type, heldId) {
  const block = BLOCKS[type];
  if (!block) return 400;
  const held = GOODS[heldId];
  let ms = block.hard;
  if (held && block.tool && held.tool === block.tool) {
    const tier = held.tier || 1;
    ms *= tier >= 3 ? 0.12 : tier >= 2 ? 0.2 : 0.34;
  }
  return ms;
}

export function catalogIds() {
  return [...Object.keys(BLOCKS), ...Object.keys(GOODS)].map(Number);
}

function noise(x, y, seed) {
  let n = Math.imul(x | 0, 374761393) + Math.imul(y | 0, 668265263) + Math.imul(seed | 0, 144067);
  n = Math.imul(n ^ (n >>> 13), 1274126177);
  return ((n ^ (n >>> 16)) >>> 0) / 4294967296;
}

function clampByte(v) {
  if (v < 0) return 0;
  if (v > 255) return 255;
  return v | 0;
}

function vary(n, amt) {
  return (n - 0.5) * amt;
}

function speck(r, g, b, amt, seed) {
  return (x, y) => {
    const n = noise(x, y, seed);
    return [clampByte(r + vary(n, amt)), clampByte(g + vary(n, amt * 0.85)), clampByte(b + vary(n, amt * 0.7))];
  };
}

function ore(r, g, b, seed) {
  const base = speck(138, 140, 144, 22, 5);
  return (x, y) => {
    if (noise(x, y, seed) > 0.84) return [r, g, b];
    return base(x, y);
  };
}

function wool(r, g, b, seed) {
  return (x, y) => {
    const n = noise(x, y, seed);
    const fiber = (x + y) % 7 === 0 ? -18 : 0;
    return [clampByte(r + vary(n, 16) + fiber), clampByte(g + vary(n, 16) + fiber), clampByte(b + vary(n, 16) + fiber)];
  };
}

function grassTopPixel(x, y) {
  const n = noise(x, y, 1);
  const n2 = noise(x, y, 2);
  let r = 74 + vary(n, 30);
  let g = 158 + vary(n, 40);
  let b = 58 + vary(n2, 22);
  if (n2 > 0.86) {
    r -= 18;
    g -= 34;
    b -= 12;
  }
  return [clampByte(r), clampByte(g), clampByte(b)];
}

function dirtPixel(x, y) {
  const n = noise(x, y, 4);
  return [clampByte(118 + vary(n, 26)), clampByte(76 + vary(n, 18)), clampByte(40 + vary(n, 14))];
}

function grassSidePixel(x, y) {
  const edge = 9 + noise(x, 3, 3) * 8;
  if (y < edge) return grassTopPixel(x, y);
  return dirtPixel(x, y);
}

function stonePixel(x, y) {
  const n = noise(x, y, 5);
  let r = 138 + vary(n, 24);
  let g = 140 + vary(n, 24);
  let b = 144 + vary(n, 18);
  if (noise(x, y, 6) > 0.92) {
    r -= 40;
    g -= 40;
    b -= 36;
  }
  return [clampByte(r), clampByte(g), clampByte(b)];
}

function woodSidePixel(x, y) {
  const stripe = (x / 5) | 0;
  const n = noise(x, y, 7);
  const base = stripe % 2 ? [164, 108, 56] : [126, 80, 38];
  return base.map((c) => clampByte(c + vary(n, 14)));
}

function woodTopPixel(x, y) {
  const dx = x - 31.5;
  const dy = y - 31.5;
  const ring = (Math.sqrt(dx * dx + dy * dy) / 4.5) | 0;
  const n = noise(x, y, 8);
  const base = ring % 2 ? [176, 128, 72] : [138, 92, 48];
  return base.map((c) => clampByte(c + vary(n, 12)));
}

function plankPixel(x, y) {
  const band = (y / 10) | 0;
  const n = noise(x, y, 9);
  const base = band % 2 ? [196, 154, 92] : [164, 122, 68];
  const seam = y % 10 < 1 ? -30 : 0;
  return base.map((c) => clampByte(c + vary(n, 12) + seam));
}

function cobblePixel(x, y) {
  const n = noise((x / 8) | 0, (y / 7) | 0, 11);
  const crack = x % 8 === 0 || y % 7 === 0;
  const base = crack ? 70 : 120 + n * 40;
  return [clampByte(base), clampByte(base + 2), clampByte(base + 6)];
}

function gravelPixel(x, y) {
  const cell = noise((x / 6) | 0, (y / 6) | 0, 13);
  const shade = 90 + cell * 70;
  return [clampByte(shade), clampByte(shade - 2), clampByte(shade - 6)];
}

function leafPixel(x, y) {
  const n = noise(x, y, 14);
  let r = 48 + vary(n, 24);
  let g = 120 + vary(n, 36);
  let b = 42 + vary(n, 16);
  if (n > 0.9) {
    r = 30;
    g = 70;
    b = 28;
  }
  return [clampByte(r), clampByte(g), clampByte(b)];
}

function glassPixel(x, y) {
  const pane = x < 3 || y < 3 || x > 60 || y > 60;
  const shine = Math.abs(x - y) < 3;
  if (pane) return [210, 230, 236];
  if (shine) return [236, 248, 252];
  return [176, 214, 224];
}

function brickPixel(x, y) {
  const row = (y / 14) | 0;
  const shift = row % 2 ? 16 : 0;
  const mortar = y % 14 < 2 || (x + shift) % 32 < 2;
  if (mortar) return [168, 160, 150];
  const n = noise(x, y, 15);
  return [clampByte(168 + vary(n, 18)), clampByte(78 + vary(n, 12)), clampByte(62 + vary(n, 10))];
}

function stoneBrickPixel(x, y) {
  const row = (y / 16) | 0;
  const shift = row % 2 ? 16 : 0;
  const mortar = y % 16 < 2 || (x + shift) % 32 < 2;
  if (mortar) return [90, 92, 96];
  return stonePixel(x, y);
}

function sandstonePixel(x, y) {
  const band = (y / 8) | 0;
  const n = noise(x, y, 16);
  const base = band % 2 ? [224, 196, 130] : [206, 176, 112];
  return base.map((c) => clampByte(c + vary(n, 10)));
}

function mossPixel(x, y) {
  const rock = cobblePixel(x, y);
  if (noise(x, y, 17) > 0.45) return [clampByte(70 + vary(noise(x, y, 18), 20)), clampByte(110 + vary(noise(x, y, 19), 24)), 48];
  return rock;
}

function bookshelfPixel(x, y) {
  if (x < 6 || x > 57) return plankPixel(x, y);
  const shelf = y % 16 < 2;
  if (shelf) return plankPixel(x, y);
  const book = (x / 7) | 0;
  const colors = [
    [150, 48, 42],
    [48, 78, 150],
    [48, 120, 64],
    [120, 86, 40],
    [90, 50, 120],
  ];
  return colors[book % colors.length];
}

function benchPixel(x, y) {
  const grid = x % 21 < 2 || y % 21 < 2;
  const base = plankPixel(x, y);
  if (grid) return base.map((c) => clampByte(c - 40));
  return base;
}

function furnacePixel(x, y) {
  const mouth = x > 18 && x < 46 && y > 22 && y < 46;
  if (mouth) return [40, 36, 34];
  if (mouth && false) return [0, 0, 0];
  const lip = x > 16 && x < 48 && y > 20 && y < 48 && (x < 20 || x > 44 || y < 24 || y > 44);
  if (lip) return [70, 68, 66];
  return stonePixel(x, y);
}

function chestPixel(x, y) {
  const band = y > 28 && y < 34;
  if (band) return [92, 64, 32];
  const latch = x > 28 && x < 36 && y > 24 && y < 40;
  if (latch) return [230, 190, 70];
  return plankPixel(x, y);
}

export const PAINTERS = [
  grassTopPixel,
  grassSidePixel,
  dirtPixel,
  stonePixel,
  woodSidePixel,
  woodTopPixel,
  plankPixel,
  cobblePixel,
  speck(214, 196, 120, 28, 20),
  gravelPixel,
  leafPixel,
  glassPixel,
  brickPixel,
  stoneBrickPixel,
  sandstonePixel,
  speck(150, 158, 168, 18, 21),
  mossPixel,
  speck(236, 240, 244, 12, 22),
  speck(170, 214, 228, 16, 23),
  speck(28, 16, 42, 14, 24),
  ore(30, 30, 30, 30),
  ore(196, 174, 156, 31),
  ore(196, 112, 64, 32),
  ore(230, 186, 64, 33),
  speck(28, 28, 28, 10, 34),
  speck(210, 214, 218, 14, 35),
  speck(196, 106, 58, 16, 36),
  speck(230, 186, 60, 16, 37),
  bookshelfPixel,
  benchPixel,
  wool(236, 234, 226, 40),
  wool(214, 122, 48, 41),
  wool(224, 196, 64, 42),
  wool(176, 52, 48, 43),
  wool(52, 130, 54, 44),
  wool(48, 78, 168, 45),
  wool(104, 52, 140, 46),
  wool(36, 38, 42, 47),
  furnacePixel,
  chestPixel,
];
