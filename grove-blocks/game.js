import * as THREE from "three";
import {
  AIR,
  GRASS,
  DIRT,
  STONE,
  WOOD,
  PLANKS,
  COBBLE,
  SAND,
  GRAVEL,
  LEAVES,
  SNOW,
  CLAY,
  ICE,
  COAL_ORE,
  IRON_ORE,
  COPPER_ORE,
  GOLD_ORE,
  OBSIDIAN,
  TORCH,
  BOOKSHELF,
  BENCH,
  FURNACE,
  CHEST,
  WOOL_IDS,
  AXE,
  PICK,
  SHOVEL,
  HOE,
  STICK,
  COAL,
  STARTER_HOTBAR,
  RECIPES,
  SMELT,
  FUEL,
  SMELT_MS,
  CHEST_STACKS,
  STACK_MAX,
  PAINTERS,
  ATLAS_COLS,
  ATLAS_ROWS,
  ATLAS_W,
  ATLAS_H,
  isBlock,
  nameOf,
  swatchOf,
  opaque,
  passable,
  hidesFace,
  tileFor,
  dropFor,
  breakMs,
  catalogIds,
} from "./catalog.js";

const SX = 64;
const SY = 20;
const SZ = 64;
const HOTBAR_SLOTS = 9;

const RADIUS = 0.28;
const HEIGHT = 1.72;
const EYE = 1.56;
const GRAVITY = 28;
const JUMP = 8.4;
const WALK = 4.6;
const RUN = 7.3;
const FLY = 8.2;
const FLY_UP = 7.2;
const REACH = 8;
const SHIFT_TAP = 320;
const SAVE_NAME = "grove-blocks.json";

const blocks = new Uint8Array(SX * SY * SZ);
const baseline = new Uint8Array(SX * SY * SZ);
const light = new Uint8Array(SX * SY * SZ);
const edits = new Map();
const stations = new Map();
const counts = Object.create(null);
const hotbarSlots = STARTER_HOTBAR.slice();
const player = {
  x: SX / 2 + 0.5,
  y: 8,
  z: SZ / 2 + 0.5,
  vy: 0,
  yaw: 0,
  pitch: -0.42,
  grounded: false,
};

const keys = new Set();
const mouse = { left: false, right: false };
let selected = 0;
let breakAt = 0;
let placeAt = 0;
let mining = null;
let bagOpen = false;
let stationOpen = null;
let stationUiAt = 0;
let furnaceDirty = false;
let audioCtx = null;
let flying = false;
let lastShiftTap = 0;
let suppressShift = false;
let folderHandle = null;
let saveTimer = 0;
let saveChain = Promise.resolve();

const view = document.getElementById("view");
const statusEl = document.getElementById("status");
const saveStateEl = document.getElementById("save-state");
const saveNoteEl = document.getElementById("save-note");
const playBtn = document.getElementById("play");
const folderBtn = document.getElementById("folder");
const hotbar = document.getElementById("hotbar");
const bagEl = document.getElementById("bag");
const packEl = document.getElementById("pack");
const recipesEl = document.getElementById("recipes");
const stationEl = document.getElementById("station");
const stationTitleEl = document.getElementById("station-title");
const stationBodyEl = document.getElementById("station-body");

function idx(x, y, z) {
  return x + SX * (z + SZ * y);
}

function cellKey(x, y, z) {
  return x + "," + y + "," + z;
}

function inBounds(x, y, z) {
  return x >= 0 && y >= 0 && z >= 0 && x < SX && y < SY && z < SZ;
}

function get(x, y, z) {
  if (!inBounds(x, y, z)) return AIR;
  return blocks[idx(x, y, z)];
}

function set(x, y, z, type) {
  if (!inBounds(x, y, z)) return;
  blocks[idx(x, y, z)] = type;
}

function blocksFeet(x, y, z) {
  if (y >= SY) return false;
  if (y < 0 || x < 0 || z < 0 || x >= SX || z >= SZ) return true;
  return !passable(blocks[idx(x, y, z)]);
}

function hash(x, z) {
  let n = Math.imul(x | 0, 374761393) + Math.imul(z | 0, 668265263);
  n = Math.imul(n ^ (n >>> 13), 1274126177);
  return ((n ^ (n >>> 16)) >>> 0) / 4294967296;
}

function terrainHeight(x, z) {
  const n =
    Math.sin(x * 0.37 + 1.7) * Math.cos(z * 0.31) * 2.1 +
    Math.sin((x + z) * 0.17) * 1.5 +
    Math.cos(x * 0.11 - z * 0.13) * 1.05;
  let h = Math.round(7 + n);
  if (h < 4) h = 4;
  if (h > 11) h = 11;
  return h;
}

function columnTop(x, z) {
  for (let y = SY - 1; y >= 0; y--) {
    if (get(x, y, z) !== AIR) return y;
  }
  return 0;
}

function generateWorld() {
  blocks.fill(0);
  for (let z = 0; z < SZ; z++) {
    for (let x = 0; x < SX; x++) {
      const h = terrainHeight(x, z);
      for (let y = 0; y <= h; y++) {
        let type = STONE;
        if (y === h) type = GRASS;
        else if (y > h - 3) type = DIRT;
        if (y === 0) type = STONE;
        set(x, y, z, type);
      }
    }
  }

  const x0 = 6;
  const z0 = 7;
  const w = 5;
  const d = 4;
  let pad = 0;
  for (let z = z0; z < z0 + d; z++) {
    for (let x = x0; x < x0 + w; x++) pad = Math.max(pad, columnTop(x, z));
  }
  for (let z = z0; z < z0 + d; z++) {
    for (let x = x0; x < x0 + w; x++) {
      const h = columnTop(x, z);
      for (let y = h; y < pad; y++) set(x, y, z, y === 0 ? STONE : DIRT);
      set(x, pad, z, GRASS);
    }
  }
  const postBase = pad + 1;
  const posts = [
    [x0, z0],
    [x0 + w - 1, z0],
    [x0, z0 + d - 1],
    [x0 + w - 1, z0 + d - 1],
  ];
  for (const [x, z] of posts) {
    for (let y = postBase; y < postBase + 4; y++) set(x, y, z, WOOD);
  }
  for (let z = z0; z < z0 + d; z++) {
    for (let x = x0; x < x0 + w; x++) set(x, postBase + 4, z, WOOD);
  }

  for (let z = 2; z < SZ - 2; z++) {
    for (let x = 2; x < SX - 2; x++) {
      const inShelter = x >= x0 && x < x0 + w && z >= z0 && z < z0 + d;
      const nearSpawn = Math.abs(x - 16) <= 3 && Math.abs(z - 16) <= 3;
      if (inShelter || nearSpawn) continue;
      const h = columnTop(x, z);
      const flat =
        Math.abs(columnTop(x + 1, z) - h) +
          Math.abs(columnTop(x - 1, z) - h) +
          Math.abs(columnTop(x, z + 1) - h) +
          Math.abs(columnTop(x, z - 1) - h) <=
        1;
      if (!flat || get(x, h + 1, z) !== AIR) continue;
      const n = hash(x, z);
      if (n < 0.03 && h + 3 < SY) {
        const tall = 2 + (hash(x + 5, z) > 0.55 ? 1 : 0);
        for (let i = 1; i <= tall; i++) set(x, h + i, z, WOOD);
      } else if (n > 0.97 && h + 2 < SY) {
        set(x, h + 1, z, STONE);
        if (hash(z, x) > 0.5) set(x, h + 2, z, STONE);
      }
    }
  }

  const ox = 13;
  const oz = 12;
  const oh = columnTop(ox, oz);
  set(ox, oh + 1, oz, STONE);
  set(ox, oh + 2, oz, STONE);
  set(ox + 1, oh + 1, oz, STONE);
  carveCaves();
  decorateGrove();

  const sx = 16;
  const sz = 16;
  player.x = sx + 0.5;
  player.z = sz + 0.5;
  player.y = columnTop(sx, sz) + 1;
  player.vy = 0;
  player.yaw = Math.atan2(16.5 - 8, 16.5 - 8.5);
  player.pitch = -0.42;
  let guard = 0;
  while (overlaps() && guard++ < 6) player.y += 1;
  baseline.set(blocks);
  edits.clear();
  stations.clear();
  stockShelter();
  stockStarter();
}

function shelterBox(x, z) {
  return (x >= 4 && x <= 12 && z >= 5 && z <= 13) || (Math.abs(x - 16) <= 4 && Math.abs(z - 16) <= 4);
}

function holdsWood(x, y, z) {
  for (let yy = y + 1; yy < SY; yy++) {
    const type = get(x, yy, z);
    if (type === WOOD) return true;
    if (type !== AIR && type !== LEAVES && type !== TORCH) return false;
  }
  return false;
}

function carveCaves() {
  const tops = new Uint8Array(SX * SZ);
  for (let z = 0; z < SZ; z++) {
    for (let x = 0; x < SX; x++) tops[x + z * SX] = columnTop(x, z);
  }
  for (let n = 0; n < 8; n++) {
    let x = 4 + hash(n, 21) * (SX - 8);
    let y = 2 + hash(n, 22) * 4;
    let z = 4 + hash(n, 23) * (SZ - 8);
    let yaw = hash(n, 24) * Math.PI * 2;
    const steps = 34 + ((hash(n, 25) * 28) | 0);
    for (let i = 0; i < steps; i++) {
      yaw += (hash(n * 40 + i, 26) - 0.5) * 0.75;
      const pitch = (hash(n * 40 + i, 27) - 0.5) * 0.4;
      x += Math.cos(yaw);
      z += Math.sin(yaw);
      y += pitch;
      if (y < 2) y = 2;
      if (y > 7) y = 7;
      const rad = 1.4 + hash(n, 28 + (i % 5)) * 0.85;
      const ix = Math.round(x);
      const iy = Math.round(y);
      const iz = Math.round(z);
      for (let dz = -2; dz <= 2; dz++) {
        for (let dy = -2; dy <= 2; dy++) {
          for (let dx = -2; dx <= 2; dx++) {
            if (dx * dx + dy * dy + dz * dz > rad * rad) continue;
            const cx = ix + dx;
            const cy = iy + dy;
            const cz = iz + dz;
            if (!inBounds(cx, cy, cz) || cy <= 0) continue;
            if (shelterBox(cx, cz) || holdsWood(cx, cy, cz)) continue;
            const top = tops[cx + cz * SX];
            if (cy > top - 2) continue;
            const type = get(cx, cy, cz);
            if (type !== STONE && type !== DIRT && type !== GRAVEL) continue;
            set(cx, cy, cz, AIR);
          }
        }
      }
    }
  }
  let opened = 0;
  for (let z = 2; z < SZ - 2 && opened < 6; z++) {
    for (let x = 2; x < SX - 2 && opened < 6; x++) {
      if (shelterBox(x, z) || hash(x, z + 50) < 0.72) continue;
      const top = tops[x + z * SX];
      if (get(x, top, z) !== GRASS || holdsWood(x, top, z)) continue;
      const beside =
        get(x + 1, top - 2, z) === AIR ||
        get(x - 1, top - 2, z) === AIR ||
        get(x, top - 2, z + 1) === AIR ||
        get(x, top - 2, z - 1) === AIR ||
        get(x, top - 2, z) === AIR;
      if (!beside) continue;
      set(x, top, z, AIR);
      if (get(x, top - 1, z) === DIRT || get(x, top - 1, z) === GRASS) set(x, top - 1, z, AIR);
      opened++;
    }
  }
}

function floorUnder(x, z) {
  let seenAir = false;
  for (let y = SY - 1; y >= 0; y--) {
    const type = get(x, y, z);
    if (passable(type) || type === LEAVES) {
      seenAir = true;
      continue;
    }
    if (seenAir) return y;
  }
  return columnTop(x, z);
}

function decorateGrove() {
  for (let z = 0; z < SZ; z++) {
    for (let x = 0; x < SX; x++) {
      const h = columnTop(x, z);
      const surface = get(x, h, z);
      if (surface === GRASS && h <= 5) {
        set(x, h, z, SAND);
        if (get(x, h - 1, z) === DIRT) set(x, h - 1, z, SAND);
      } else if (surface === GRASS && h >= 10) {
        set(x, h, z, hash(x, z + 9) > 0.55 ? ICE : SNOW);
      } else if (surface === GRASS && hash(x + 4, z) > 0.9 && hash(x + 4, z) < 0.94) {
        set(x, h, z, GRAVEL);
      } else if (surface === GRASS && hash(x, z + 20) > 0.92) {
        set(x, h, z, CLAY);
      }
      if (get(x, h, z) === GRASS && hash(x + 11, z + 3) < 0.008 && get(x, h + 1, z) === AIR) {
        set(x, h + 1, z, WOOL_IDS[(hash(z, x) * WOOL_IDS.length) | 0]);
      }
      for (let y = 1; y < h - 2; y++) {
        if (get(x, y, z) !== STONE) continue;
        const ore = hash(x + y * 13, z - y);
        const exposed =
          get(x + 1, y, z) === AIR ||
          get(x - 1, y, z) === AIR ||
          get(x, y + 1, z) === AIR ||
          get(x, y - 1, z) === AIR ||
          get(x, y, z + 1) === AIR ||
          get(x, y, z - 1) === AIR;
        if (exposed) {
          if (ore > 0.992 && y < 3) set(x, y, z, OBSIDIAN);
          else if (ore > 0.97 && y < 5) set(x, y, z, GOLD_ORE);
          else if (ore > 0.93 && y < 7) set(x, y, z, IRON_ORE);
          else if (ore > 0.9 && y < 9) set(x, y, z, COPPER_ORE);
          else if (ore < 0.1) set(x, y, z, COAL_ORE);
        } else if (ore > 0.998 && y < 3) set(x, y, z, OBSIDIAN);
        else if (ore > 0.992 && y < 4) set(x, y, z, GOLD_ORE);
        else if (ore > 0.975 && y < 6) set(x, y, z, IRON_ORE);
        else if (ore > 0.96 && y < 8) set(x, y, z, COPPER_ORE);
        else if (ore < 0.04) set(x, y, z, COAL_ORE);
      }
    }
  }
  for (let z = 1; z < SZ - 1; z++) {
    for (let x = 1; x < SX - 1; x++) {
      for (let y = 1; y < SY - 2; y++) {
        if (get(x, y, z) !== WOOD || get(x, y + 1, z) !== AIR) continue;
        const below = get(x, y - 1, z);
        if (below !== WOOD && below !== GRASS && below !== DIRT && below !== SAND && below !== SNOW) continue;
        for (let dy = 0; dy <= 1; dy++) {
          for (let dz = -1; dz <= 1; dz++) {
            for (let dx = -1; dx <= 1; dx++) {
              if (dx === 0 && dz === 0 && dy === 0) continue;
              if (get(x + dx, y + dy, z + dz) === AIR) set(x + dx, y + dy, z + dz, LEAVES);
            }
          }
        }
      }
    }
  }
  const floor = interiorFloor(8, 8);
  if (get(7, floor + 1, 8) === AIR) set(7, floor + 1, 8, TORCH);
  if (get(9, floor + 1, 9) === AIR) set(9, floor + 1, 9, TORCH);
  if (get(8, floor + 1, 8) === AIR) set(8, floor + 1, 8, BENCH);
  if (get(8, floor + 1, 9) === AIR) set(8, floor + 1, 9, BOOKSHELF);
  if (get(9, floor + 1, 8) === AIR) set(9, floor + 1, 8, FURNACE);
  if (get(7, floor + 1, 7) === AIR) set(7, floor + 1, 7, CHEST);
}

function stockShelter() {
  for (let y = 1; y < SY; y++) {
    if (get(7, y, 7) !== CHEST) continue;
    stations.set(cellKey(7, y, 7), {
      kind: "chest",
      stacks: [
        [IRON_ORE, 8],
        [COPPER_ORE, 4],
      ],
    });
    return;
  }
}

function interiorFloor(x, z) {
  let roof = -1;
  for (let y = SY - 1; y >= 0; y--) {
    if (get(x, y, z) === WOOD) {
      roof = y;
      break;
    }
  }
  if (roof < 0) return columnTop(x, z);
  for (let y = roof - 1; y >= 0; y--) {
    const type = get(x, y, z);
    if (!passable(type) && type !== LEAVES) return y;
  }
  return columnTop(x, z);
}

function stockStarter() {
  for (const key of Object.keys(counts)) delete counts[key];
  counts[AXE] = 1;
  counts[PICK] = 1;
  counts[SHOVEL] = 1;
  counts[HOE] = 1;
  counts[TORCH] = 16;
  counts[STICK] = 8;
  counts[COAL] = 8;
  for (let i = 0; i < HOTBAR_SLOTS; i++) hotbarSlots[i] = STARTER_HOTBAR[i] || 0;
  selected = 0;
}

function overlaps() {
  const minX = player.x - RADIUS;
  const maxX = player.x + RADIUS;
  const minY = player.y;
  const maxY = player.y + HEIGHT;
  const minZ = player.z - RADIUS;
  const maxZ = player.z + RADIUS;
  const x0 = Math.floor(minX);
  const x1 = Math.floor(maxX - 1e-4);
  const y0 = Math.floor(minY);
  const y1 = Math.floor(maxY - 1e-4);
  const z0 = Math.floor(minZ);
  const z1 = Math.floor(maxZ - 1e-4);
  for (let y = y0; y <= y1; y++) {
    for (let z = z0; z <= z1; z++) {
      for (let x = x0; x <= x1; x++) {
        if (blocksFeet(x, y, z)) return true;
      }
    }
  }
  return false;
}

function intersectsPlayer(bx, by, bz) {
  return (
    player.x + RADIUS > bx &&
    player.x - RADIUS < bx + 1 &&
    player.y + HEIGHT > by &&
    player.y < by + 1 &&
    player.z + RADIUS > bz &&
    player.z - RADIUS < bz + 1
  );
}

function snapDown(dist) {
  const start = player.y;
  player.y = start - dist;
  if (!overlaps()) {
    player.y = start;
    return;
  }
  let lo = player.y;
  let hi = start;
  for (let i = 0; i < 12; i++) {
    const mid = (lo + hi) * 0.5;
    player.y = mid;
    if (overlaps()) lo = mid;
    else hi = mid;
  }
  player.y = hi;
}

function stepAxis(axis, amount) {
  if (amount === 0) return false;
  const sign = Math.sign(amount);
  let left = Math.abs(amount);
  let hit = false;
  while (left > 1e-6) {
    const step = Math.min(0.2, left);
    const before = player[axis];
    player[axis] = before + sign * step;
    if (!overlaps()) {
      left -= step;
      continue;
    }
    if (axis !== "y" && player.grounded) {
      const y0 = player.y;
      player.y = y0 + 1;
      if (!overlaps()) {
        left -= step;
        continue;
      }
      player.y = y0;
    }
    let lo = before;
    let hi = before + sign * step;
    for (let i = 0; i < 12; i++) {
      const mid = (lo + hi) * 0.5;
      player[axis] = mid;
      if (overlaps()) hi = mid;
      else lo = mid;
    }
    player[axis] = lo;
    hit = true;
    break;
  }
  return hit;
}

function noteEdit(x, y, z) {
  const key = x + "," + y + "," + z;
  const type = get(x, y, z);
  if (type === baseline[idx(x, y, z)]) edits.delete(key);
  else edits.set(key, [x, y, z, type]);
  scheduleSave();
}

function heldId() {
  return hotbarSlots[selected] || 0;
}

function give(id, n) {
  if (!id || n <= 0) return;
  counts[id] = (counts[id] || 0) + n;
  if (!hotbarSlots.includes(id)) {
    const empty = hotbarSlots.findIndex((slot) => !slot);
    if (empty >= 0) hotbarSlots[empty] = id;
  }
}

function take(id, n) {
  if ((counts[id] || 0) < n) return false;
  counts[id] -= n;
  if (counts[id] <= 0) {
    delete counts[id];
    for (let i = 0; i < HOTBAR_SLOTS; i++) {
      if (hotbarSlots[i] === id) hotbarSlots[i] = 0;
    }
  }
  return true;
}

function breakBlock(x, y, z) {
  if (!inBounds(x, y, z) || y === 0) return false;
  const type = get(x, y, z);
  if (type === AIR) return false;
  const drop = dropFor(type);
  spillStation(x, y, z);
  set(x, y, z, AIR);
  noteEdit(x, y, z);
  if (drop) give(drop, 1);
  renderHotbar();
  if (bagOpen) renderBag();
  return true;
}

function placeBlock(x, y, z, type) {
  if (!isBlock(type) || (counts[type] || 0) < 1) return false;
  if (!inBounds(x, y, z) || get(x, y, z) !== AIR) return false;
  if (intersectsPlayer(x, y, z)) return false;
  set(x, y, z, type);
  take(type, 1);
  noteEdit(x, y, z);
  renderHotbar();
  if (bagOpen) renderBag();
  return true;
}

function craft(recipe) {
  for (const [id, n] of recipe.need) {
    if ((counts[id] || 0) < n) return false;
  }
  for (const [id, n] of recipe.need) take(id, n);
  give(recipe.out, recipe.n);
  renderHotbar();
  if (bagOpen) renderBag();
  if (stationOpen) renderStation();
  scheduleSave();
  return true;
}

function emptyFurnace() {
  return { kind: "furnace", input: 0, inputN: 0, fuel: 0, fuelN: 0, output: 0, outputN: 0, burn: 0, cook: 0 };
}

function emptyChest() {
  return { kind: "chest", stacks: [] };
}

function stationWorth(st) {
  if (!st) return false;
  if (st.kind === "chest") return st.stacks.some((stack) => stack[0] && stack[1] > 0);
  return st.inputN > 0 || st.fuelN > 0 || st.outputN > 0 || st.burn > 0;
}

function spillStation(x, y, z) {
  const key = cellKey(x, y, z);
  const st = stations.get(key);
  if (!st) return;
  if (st.kind === "furnace") {
    if (st.input && st.inputN) give(st.input, st.inputN);
    if (st.fuel && st.fuelN) give(st.fuel, st.fuelN);
    if (st.output && st.outputN) give(st.output, st.outputN);
  } else if (st.kind === "chest") {
    for (const stack of st.stacks) {
      if (stack[0] && stack[1] > 0) give(stack[0], stack[1]);
    }
  }
  stations.delete(key);
  furnaceDirty = true;
  if (stationOpen && stationOpen.x === x && stationOpen.y === y && stationOpen.z === z) closeStation();
}

function ensureStation(x, y, z, kind) {
  const key = cellKey(x, y, z);
  let st = stations.get(key);
  if (!st || st.kind !== kind) {
    st = kind === "furnace" ? emptyFurnace() : emptyChest();
    stations.set(key, st);
  }
  return st;
}

function openStation(x, y, z) {
  const type = get(x, y, z);
  if (type !== FURNACE && type !== CHEST) return false;
  if (bagOpen) toggleBag();
  const kind = type === FURNACE ? "furnace" : "chest";
  stationOpen = { x, y, z, kind };
  ensureStation(x, y, z, kind);
  if (stationEl) stationEl.hidden = false;
  if (document.pointerLockElement) document.exitPointerLock();
  mouse.left = false;
  mouse.right = false;
  renderStation();
  return true;
}

function closeStation() {
  if (stationOpen) {
    const st = stations.get(cellKey(stationOpen.x, stationOpen.y, stationOpen.z));
    if (!stationWorth(st)) stations.delete(cellKey(stationOpen.x, stationOpen.y, stationOpen.z));
  }
  stationOpen = null;
  if (stationEl) stationEl.hidden = true;
}

function furnaceLoad(id) {
  if (!stationOpen || stationOpen.kind !== "furnace") return false;
  const n = counts[id] || 0;
  if (n < 1) return false;
  const st = ensureStation(stationOpen.x, stationOpen.y, stationOpen.z, "furnace");
  const asFuel = !!FUEL[id];
  const asInput = !!SMELT[id];
  let slot = "";
  if (asInput && !asFuel) slot = "input";
  else if (asFuel && !asInput) slot = "fuel";
  else return false;
  const cur = st[slot] || 0;
  const curN = st[slot + "N"] || 0;
  if (cur && cur !== id) return false;
  const add = Math.min(STACK_MAX - curN, n);
  if (add <= 0) return false;
  take(id, add);
  st[slot] = id;
  st[slot + "N"] = curN + add;
  scheduleSave();
  renderHotbar();
  renderStation();
  return true;
}

function furnaceTake(slot) {
  if (!stationOpen || stationOpen.kind !== "furnace") return false;
  if (slot !== "input" && slot !== "fuel" && slot !== "output") return false;
  const st = ensureStation(stationOpen.x, stationOpen.y, stationOpen.z, "furnace");
  const id = st[slot] || 0;
  const n = st[slot + "N"] || 0;
  if (!id || n < 1) return false;
  give(id, n);
  st[slot] = 0;
  st[slot + "N"] = 0;
  if (slot === "input") st.cook = 0;
  scheduleSave();
  renderHotbar();
  renderStation();
  return true;
}

function chestPut(id) {
  if (!stationOpen || stationOpen.kind !== "chest") return false;
  const n = counts[id] || 0;
  if (n < 1) return false;
  const st = ensureStation(stationOpen.x, stationOpen.y, stationOpen.z, "chest");
  let left = n;
  for (const stack of st.stacks) {
    if (stack[0] === id && stack[1] < STACK_MAX) {
      const add = Math.min(STACK_MAX - stack[1], left);
      stack[1] += add;
      left -= add;
    }
  }
  while (left > 0 && st.stacks.length < CHEST_STACKS) {
    const add = Math.min(STACK_MAX, left);
    st.stacks.push([id, add]);
    left -= add;
  }
  const moved = n - left;
  if (!moved) return false;
  take(id, moved);
  scheduleSave();
  renderHotbar();
  if (bagOpen) renderBag();
  renderStation();
  return true;
}

function chestTake(index) {
  if (!stationOpen || stationOpen.kind !== "chest") return false;
  const st = ensureStation(stationOpen.x, stationOpen.y, stationOpen.z, "chest");
  const stack = st.stacks[index];
  if (!stack) return false;
  give(stack[0], stack[1]);
  st.stacks.splice(index, 1);
  scheduleSave();
  renderHotbar();
  renderStation();
  return true;
}

function tickStations(dt) {
  let leftBudget = dt * 1000;
  if (leftBudget < 0) leftBudget = 0;
  let changed = false;
  for (const [key, st] of stations) {
    if (st.kind !== "furnace") continue;
    const parts = key.split(",");
    const x = parts[0] | 0;
    const y = parts[1] | 0;
    const z = parts[2] | 0;
    if (get(x, y, z) !== FURNACE) {
      stations.delete(key);
      changed = true;
      continue;
    }
    let left = leftBudget;
    let guard = 0;
    while (left > 0 && guard++ < 96) {
      const product = st.input ? SMELT[st.input] : 0;
      const room = !st.output || (st.output === product && st.outputN < STACK_MAX);
      const canCook = !!(product && st.inputN > 0 && room);
      if (st.burn <= 0) {
        if (!(canCook && st.fuelN > 0 && FUEL[st.fuel])) {
          if (st.cook) st.cook = 0;
          break;
        }
        const burns = FUEL[st.fuel];
        st.fuelN -= 1;
        if (st.fuelN <= 0) {
          st.fuel = 0;
          st.fuelN = 0;
        }
        st.burn = burns * SMELT_MS;
        furnaceDirty = true;
        changed = true;
      }
      const untilDone = canCook ? SMELT_MS - st.cook : left;
      const step = Math.min(left, st.burn, Math.max(0, untilDone));
      if (step <= 0) break;
      st.burn -= step;
      left -= step;
      if (st.burn <= 0) furnaceDirty = true;
      if (!canCook) {
        st.cook = 0;
        continue;
      }
      st.cook += step;
      if (st.cook < SMELT_MS) continue;
      st.cook -= SMELT_MS;
      st.inputN -= 1;
      if (st.inputN <= 0) {
        st.input = 0;
        st.inputN = 0;
        st.cook = 0;
      }
      st.output = product;
      st.outputN += 1;
      changed = true;
    }
  }
  if (changed) {
    scheduleSave();
    if (stationOpen) renderStation();
  }
}

function stationLine(label, id, n, slot) {
  const button = document.createElement("button");
  button.type = "button";
  button.className = "slot";
  button.style.background = id ? swatchOf(id) : "#24302b";
  button.textContent = id ? label + " · " + nameOf(id) + " " + n : label;
  button.addEventListener("click", () => furnaceTake(slot));
  return button;
}

function renderStation() {
  if (!stationBodyEl || !stationOpen) return;
  const st = ensureStation(stationOpen.x, stationOpen.y, stationOpen.z, stationOpen.kind);
  stationBodyEl.innerHTML = "";
  if (stationTitleEl) stationTitleEl.textContent = stationOpen.kind === "furnace" ? "Furnace" : "Chest";
  if (stationOpen.kind === "furnace") {
    const row = document.createElement("div");
    row.className = "slots";
    row.appendChild(stationLine("Ore", st.input, st.inputN, "input"));
    row.appendChild(stationLine("Fuel", st.fuel, st.fuelN, "fuel"));
    row.appendChild(stationLine("Out", st.output, st.outputN, "output"));
    stationBodyEl.appendChild(row);
    const meter = document.createElement("div");
    meter.className = "meter";
    const fill = document.createElement("div");
    const cook = st.input && SMELT[st.input] ? Math.max(0, Math.min(1, st.cook / SMELT_MS)) : 0;
    fill.style.width = Math.round(cook * 100) + "%";
    meter.appendChild(fill);
    stationBodyEl.appendChild(meter);
    const note = document.createElement("p");
    note.className = "fine";
    if (st.burn > 0 && st.input && SMELT[st.input]) note.textContent = "Smelting " + nameOf(st.input) + ".";
    else if (st.input && !st.fuelN && st.burn <= 0) note.textContent = "Add coal, wood, or sticks for fuel.";
    else if (!st.input) note.textContent = "Click ore, sand, clay, or cobble in the pack.";
    else note.textContent = "The furnace is ready.";
    stationBodyEl.appendChild(note);
    const pack = document.createElement("div");
    pack.className = "pack-row";
    const owned = catalogIds().filter((id) => (counts[id] || 0) > 0 && (SMELT[id] || FUEL[id]));
    if (!owned.length) pack.textContent = "Nothing in the pack can go in the furnace.";
    for (const id of owned) {
      const button = document.createElement("button");
      button.type = "button";
      button.style.background = swatchOf(id);
      button.textContent = nameOf(id) + "  " + counts[id];
      button.addEventListener("click", () => furnaceLoad(id));
      pack.appendChild(button);
    }
    stationBodyEl.appendChild(pack);
    return;
  }
  const inside = document.createElement("div");
  inside.className = "pack-row";
  if (!st.stacks.length) inside.textContent = "The chest is empty.";
  st.stacks.forEach((stack, index) => {
    const button = document.createElement("button");
    button.type = "button";
    button.style.background = swatchOf(stack[0]);
    button.textContent = nameOf(stack[0]) + "  " + stack[1];
    button.addEventListener("click", () => chestTake(index));
    inside.appendChild(button);
  });
  stationBodyEl.appendChild(inside);
  const label = document.createElement("h2");
  label.textContent = "Pack";
  stationBodyEl.appendChild(label);
  const pack = document.createElement("div");
  pack.className = "pack-row";
  const owned = catalogIds().filter((id) => (counts[id] || 0) > 0);
  if (!owned.length) pack.textContent = "The pack is empty.";
  for (const id of owned) {
    const button = document.createElement("button");
    button.type = "button";
    button.style.background = swatchOf(id);
    button.textContent = nameOf(id) + "  " + counts[id];
    button.addEventListener("click", () => chestPut(id));
    pack.appendChild(button);
  }
  stationBodyEl.appendChild(pack);
}

function raycast(ox, oy, oz, dx, dy, dz, maxDist) {
  let x = Math.floor(ox);
  let y = Math.floor(oy);
  let z = Math.floor(oz);
  const stepX = dx >= 0 ? 1 : -1;
  const stepY = dy >= 0 ? 1 : -1;
  const stepZ = dz >= 0 ? 1 : -1;
  const tDeltaX = dx === 0 ? Infinity : Math.abs(1 / dx);
  const tDeltaY = dy === 0 ? Infinity : Math.abs(1 / dy);
  const tDeltaZ = dz === 0 ? Infinity : Math.abs(1 / dz);
  const frac = (v) => v - Math.floor(v);
  let tMaxX = dx === 0 ? Infinity : (dx > 0 ? 1 - frac(ox) : frac(ox)) * tDeltaX;
  let tMaxY = dy === 0 ? Infinity : (dy > 0 ? 1 - frac(oy) : frac(oy)) * tDeltaY;
  let tMaxZ = dz === 0 ? Infinity : (dz > 0 ? 1 - frac(oz) : frac(oz)) * tDeltaZ;
  let face = [0, 0, 0];
  let dist = 0;
  for (let i = 0; i < 64; i++) {
    if (get(x, y, z) !== AIR) return { x, y, z, face, dist };
    if (tMaxX <= tMaxY && tMaxX <= tMaxZ) {
      if (tMaxX > maxDist) return null;
      x += stepX;
      dist = tMaxX;
      tMaxX += tDeltaX;
      face = [-stepX, 0, 0];
    } else if (tMaxY <= tMaxZ) {
      if (tMaxY > maxDist) return null;
      y += stepY;
      dist = tMaxY;
      tMaxY += tDeltaY;
      face = [0, -stepY, 0];
    } else {
      if (tMaxZ > maxDist) return null;
      z += stepZ;
      dist = tMaxZ;
      tMaxZ += tDeltaZ;
      face = [0, 0, -stepZ];
    }
  }
  return null;
}

function lookDirection() {
  const cp = Math.cos(player.pitch);
  const sp = Math.sin(player.pitch);
  return [
    -Math.sin(player.yaw) * cp,
    sp,
    -Math.cos(player.yaw) * cp,
  ];
}

function aimedBlock() {
  const [dx, dy, dz] = lookDirection();
  return raycast(player.x, player.y + EYE, player.z, dx, dy, dz, REACH);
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
  return [
    clampByte(118 + vary(n, 26)),
    clampByte(76 + vary(n, 18)),
    clampByte(40 + vary(n, 14)),
  ];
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

function makeAtlas() {
  const canvas = document.createElement("canvas");
  canvas.width = ATLAS_W;
  canvas.height = ATLAS_H;
  const ctx = canvas.getContext("2d", { willReadFrequently: true });
  PAINTERS.forEach((paint, tile) => {
    const col = tile % ATLAS_COLS;
    const row = (tile / ATLAS_COLS) | 0;
    const image = ctx.createImageData(64, 64);
    const data = image.data;
    for (let y = 0; y < 64; y++) {
      for (let x = 0; x < 64; x++) {
        const [r, g, b] = paint(x, y);
        const i = (y * 64 + x) * 4;
        data[i] = r;
        data[i + 1] = g;
        data[i + 2] = b;
        data[i + 3] = 255;
      }
    }
    ctx.putImageData(image, col * 64, row * 64);
  });
  const texture = new THREE.CanvasTexture(canvas);
  texture.magFilter = THREE.NearestFilter;
  texture.minFilter = THREE.NearestFilter;
  texture.generateMipmaps = false;
  texture.colorSpace = THREE.SRGBColorSpace;
  texture.needsUpdate = true;
  return texture;
}

const FACES = [
  { n: [0, 1, 0], v: [[0, 1, 1], [1, 1, 1], [1, 1, 0], [0, 1, 0]] },
  { n: [0, -1, 0], v: [[0, 0, 0], [1, 0, 0], [1, 0, 1], [0, 0, 1]] },
  { n: [0, 0, 1], v: [[0, 0, 1], [1, 0, 1], [1, 1, 1], [0, 1, 1]] },
  { n: [0, 0, -1], v: [[1, 0, 0], [0, 0, 0], [0, 1, 0], [1, 1, 0]] },
  { n: [1, 0, 0], v: [[1, 0, 1], [1, 0, 0], [1, 1, 0], [1, 1, 1]] },
  { n: [-1, 0, 0], v: [[0, 0, 0], [0, 0, 1], [0, 1, 1], [0, 1, 0]] },
];

function faceUvs(tile) {
  const col = tile % ATLAS_COLS;
  const row = (tile / ATLAS_COLS) | 0;
  const du = 0.5 / ATLAS_W;
  const dv = 0.5 / ATLAS_H;
  const u0 = col / ATLAS_COLS + du;
  const u1 = (col + 1) / ATLAS_COLS - du;
  const v1 = 1 - row / ATLAS_ROWS - dv;
  const v0 = 1 - (row + 1) / ATLAS_ROWS + dv;
  return [u0, v0, u1, v0, u1, v1, u0, v1];
}

function shadeFor(ny) {
  if (ny > 0) return 1;
  if (ny < 0) return 0.72;
  return 0.9;
}

let renderer;
let scene;
let camera;
let worldMesh;
let highlight;
let material;
let torchPost;
let torchFlame;
const torchPostGeo = new THREE.BoxGeometry(0.14, 0.52, 0.14);
const torchFlameGeo = new THREE.BoxGeometry(0.22, 0.22, 0.22);
const torchPostMat = new THREE.MeshLambertMaterial({ color: 0x8a5a30 });
const torchFlameMat = new THREE.MeshBasicMaterial({ color: 0xffb13b });
const furnaceFlameGeo = new THREE.BoxGeometry(0.22, 0.28, 0.22);
const furnaceFlameMat = new THREE.MeshBasicMaterial({ color: 0xff6a24 });
let furnaceFlame = null;

function rebuildLight() {
  light.fill(0);
  for (let z = 0; z < SZ; z++) {
    for (let x = 0; x < SX; x++) {
      let sun = 15;
      for (let y = SY - 1; y >= 0; y--) {
        const type = get(x, y, z);
        if (opaque(type)) {
          sun = 0;
          continue;
        }
        if (type === LEAVES && sun > 0) sun = Math.max(0, sun - 2);
        if (sun > 0) light[idx(x, y, z)] = sun;
      }
    }
  }
  const qx = [];
  const qy = [];
  const qz = [];
  let head = 0;
  const push = (x, y, z, level) => {
    if (!inBounds(x, y, z) || level <= 0) return;
    const i = idx(x, y, z);
    if (opaque(blocks[i]) || level <= light[i]) return;
    light[i] = level;
    qx.push(x);
    qy.push(y);
    qz.push(z);
  };
  for (let i = 0; i < blocks.length; i++) {
    if (blocks[i] !== TORCH) continue;
    const y = (i / (SX * SZ)) | 0;
    const rem = i % (SX * SZ);
    const z = (rem / SX) | 0;
    const x = rem % SX;
    push(x, y, z, 14);
  }
  while (head < qx.length) {
    const x = qx[head];
    const y = qy[head];
    const z = qz[head];
    head++;
    const next = light[idx(x, y, z)] - 1;
    if (next <= 0) continue;
    push(x + 1, y, z, next);
    push(x - 1, y, z, next);
    push(x, y + 1, z, next);
    push(x, y - 1, z, next);
    push(x, y, z + 1, next);
    push(x, y, z - 1, next);
  }
}

function faceBright(x, y, z) {
  if (y >= SY) return 1;
  if (!inBounds(x, y, z)) return 0.4;
  if (opaque(get(x, y, z))) return 0.16;
  return Math.max(0.07, light[idx(x, y, z)] / 15);
}

function rebuildMesh() {
  rebuildLight();
  const pos = [];
  const nrm = [];
  const uv = [];
  const col = [];
  for (let y = 0; y < SY; y++) {
    for (let z = 0; z < SZ; z++) {
      for (let x = 0; x < SX; x++) {
        const type = get(x, y, z);
        if (type === AIR || type === TORCH) continue;
        for (const face of FACES) {
          const nx = face.n[0];
          const ny = face.n[1];
          const nz = face.n[2];
          if (hidesFace(get(x + nx, y + ny, z + nz), type)) continue;
          const uvs = faceUvs(tileFor(type, ny));
          const shade = shadeFor(ny) * faceBright(x + nx, y + ny, z + nz);
          const corners = [0, 1, 2, 0, 2, 3];
          for (const c of corners) {
            const vert = face.v[c];
            pos.push(x + vert[0], y + vert[1], z + vert[2]);
            nrm.push(nx, ny, nz);
            uv.push(uvs[c * 2], uvs[c * 2 + 1]);
            col.push(shade, shade, shade);
          }
        }
      }
    }
  }
  const geo = new THREE.BufferGeometry();
  geo.setAttribute("position", new THREE.Float32BufferAttribute(pos, 3));
  geo.setAttribute("normal", new THREE.Float32BufferAttribute(nrm, 3));
  geo.setAttribute("uv", new THREE.Float32BufferAttribute(uv, 2));
  geo.setAttribute("color", new THREE.Float32BufferAttribute(col, 3));
  geo.computeBoundingSphere();
  if (!worldMesh) {
    worldMesh = new THREE.Mesh(geo, material);
    scene.add(worldMesh);
  } else {
    worldMesh.geometry.dispose();
    worldMesh.geometry = geo;
  }
  rebuildTorches();
}

function rebuildTorches() {
  if (torchPost) {
    scene.remove(torchPost);
    torchPost = null;
  }
  if (torchFlame) {
    scene.remove(torchFlame);
    torchFlame = null;
  }
  const spots = [];
  for (let y = 0; y < SY; y++) {
    for (let z = 0; z < SZ; z++) {
      for (let x = 0; x < SX; x++) {
        if (get(x, y, z) === TORCH) spots.push([x, y, z]);
      }
    }
  }
  if (!spots.length || !scene) return;
  torchPost = new THREE.InstancedMesh(torchPostGeo, torchPostMat, spots.length);
  torchFlame = new THREE.InstancedMesh(torchFlameGeo, torchFlameMat, spots.length);
  const matrix = new THREE.Matrix4();
  spots.forEach((spot, i) => {
    matrix.makeTranslation(spot[0] + 0.5, spot[1] + 0.28, spot[2] + 0.5);
    torchPost.setMatrixAt(i, matrix);
    matrix.makeTranslation(spot[0] + 0.5, spot[1] + 0.66, spot[2] + 0.5);
    torchFlame.setMatrixAt(i, matrix);
  });
  scene.add(torchPost);
  scene.add(torchFlame);
}

function rebuildFurnaceFlames() {
  if (furnaceFlame && scene) {
    scene.remove(furnaceFlame);
    furnaceFlame = null;
  }
  if (!scene) return;
  const spots = [];
  for (const [key, st] of stations) {
    if (st.kind !== "furnace" || st.burn <= 0) continue;
    const parts = key.split(",");
    const x = parts[0] | 0;
    const y = parts[1] | 0;
    const z = parts[2] | 0;
    if (get(x, y, z) === FURNACE) spots.push([x, y, z]);
  }
  if (!spots.length) return;
  furnaceFlame = new THREE.InstancedMesh(furnaceFlameGeo, furnaceFlameMat, spots.length);
  const matrix = new THREE.Matrix4();
  for (let i = 0; i < spots.length; i++) {
    const spot = spots[i];
    matrix.makeTranslation(spot[0] + 0.5, spot[1] + 1.12, spot[2] + 0.5);
    furnaceFlame.setMatrixAt(i, matrix);
  }
  scene.add(furnaceFlame);
}

function addCloud(x, y, z, parts) {
  const geo = new THREE.BoxGeometry(1, 0.7, 1);
  const mat = new THREE.MeshLambertMaterial({ color: 0xf5f8fc });
  const mesh = new THREE.InstancedMesh(geo, mat, parts.length);
  const matrix = new THREE.Matrix4();
  parts.forEach((part, i) => {
    matrix.makeTranslation(x + part[0], y + part[1], z + part[2]);
    mesh.setMatrixAt(i, matrix);
  });
  scene.add(mesh);
}

function bootGraphics() {
  renderer = new THREE.WebGLRenderer({ antialias: true, alpha: false });
  renderer.setPixelRatio(Math.min(window.devicePixelRatio || 1, 2));
  renderer.setSize(window.innerWidth, window.innerHeight);
  renderer.outputColorSpace = THREE.SRGBColorSpace;
  renderer.setClearColor(0x8ec6e8, 1);
  view.appendChild(renderer.domElement);

  scene = new THREE.Scene();
  scene.background = new THREE.Color(0x8ec6e8);
  scene.fog = new THREE.Fog(0xc5dff0, 42, 96);
  camera = new THREE.PerspectiveCamera(72, window.innerWidth / window.innerHeight, 0.08, 220);

  scene.add(new THREE.HemisphereLight(0xd7ecff, 0x5d7a3a, 0.42));
  scene.add(new THREE.AmbientLight(0xffffff, 0.08));
  const sun = new THREE.DirectionalLight(0xfff2d0, 1.12);
  sun.position.set(48, 70, 24);
  scene.add(sun);
  const sunBall = new THREE.Mesh(
    new THREE.SphereGeometry(3.2, 18, 12),
    new THREE.MeshBasicMaterial({ color: 0xfff4c4, fog: false })
  );
  sunBall.position.set(42, 36, 16);
  scene.add(sunBall);

  material = new THREE.MeshLambertMaterial({ map: makeAtlas(), vertexColors: true });
  rebuildMesh();

  highlight = new THREE.LineSegments(
    new THREE.EdgesGeometry(new THREE.BoxGeometry(1, 1, 1)),
    new THREE.LineBasicMaterial({ color: 0xf7f4ea })
  );
  highlight.scale.set(1.02, 1.02, 1.02);
  highlight.visible = false;
  scene.add(highlight);

  addCloud(4, 15, 6, [[0, 0, 0], [1, 0.2, 0], [2, 0, 0.2], [1, 0.15, 1]]);
  addCloud(22, 16, 8, [[0, 0, 0], [1, 0.1, 0], [-1, 0.05, 0.4]]);
  addCloud(24, 15, 22, [[0, 0, 0], [1, 0.2, -0.2], [0.4, 0.1, 1], [1.6, 0, 0.6]]);
  addCloud(8, 16, 24, [[0, 0, 0], [1, 0, 0], [0.5, 0.2, 0.8]]);

  window.addEventListener("resize", () => {
    camera.aspect = window.innerWidth / window.innerHeight;
    camera.updateProjectionMatrix();
    renderer.setSize(window.innerWidth, window.innerHeight);
  });
}

function syncCamera() {
  camera.rotation.order = "YXZ";
  camera.rotation.y = player.yaw;
  camera.rotation.x = player.pitch;
  camera.position.set(player.x, player.y + EYE, player.z);
  camera.updateMatrixWorld();
}

function updateHud(target) {
  const mode = flying ? "Flying" : "Walking";
  const held = nameOf(heldId());
  const text = target
    ? `${mode}  ·  ${held}  ·  ${nameOf(get(target.x, target.y, target.z))}  ·  ${target.x} ${target.y} ${target.z}`
    : `${mode}  ·  ${held}  ·  Open sky  ·  ${player.x.toFixed(1)} ${player.y.toFixed(1)} ${player.z.toFixed(1)}`;
  if (statusEl.textContent !== text) statusEl.textContent = text;
  const flyFlag = flying ? "1" : "0";
  if (document.body.dataset.flying !== flyFlag) document.body.dataset.flying = flyFlag;
  if (!highlight) return;
  if (!target) {
    highlight.visible = false;
    return;
  }
  highlight.visible = true;
  highlight.position.set(target.x + 0.5, target.y + 0.5, target.z + 0.5);
}

function blip(freq, dur, gain) {
  try {
    if (!audioCtx) audioCtx = new AudioContext();
    if (audioCtx.state === "suspended") audioCtx.resume();
    const osc = audioCtx.createOscillator();
    const amp = audioCtx.createGain();
    osc.type = "square";
    osc.frequency.value = freq;
    amp.gain.setValueAtTime(gain, audioCtx.currentTime);
    amp.gain.exponentialRampToValueAtTime(0.001, audioCtx.currentTime + dur);
    osc.connect(amp);
    amp.connect(audioCtx.destination);
    osc.start();
    osc.stop(audioCtx.currentTime + dur);
  } catch {
    /* sound is optional */
  }
}

function tryBreak() {
  const hit = aimedBlock();
  if (!hit) {
    mining = null;
    return false;
  }
  const key = hit.x + "," + hit.y + "," + hit.z;
  const now = performance.now();
  if (!mining || mining.key !== key) mining = { key, start: now };
  if (now - mining.start < breakMs(get(hit.x, hit.y, hit.z), heldId())) return false;
  if (!breakBlock(hit.x, hit.y, hit.z)) return false;
  mining = null;
  rebuildMesh();
  blip(140, 0.04, 0.03);
  return true;
}

function tryPlace() {
  const now = performance.now();
  if (now < placeAt) return false;
  const held = heldId();
  if (!isBlock(held)) return false;
  const hit = aimedBlock();
  if (!hit) return false;
  const x = hit.x + hit.face[0];
  const y = hit.y + hit.face[1];
  const z = hit.z + hit.face[2];
  if (!placeBlock(x, y, z, held)) return false;
  placeAt = now + 170;
  rebuildMesh();
  blip(320, 0.045, 0.028);
  return true;
}

function shiftDown() {
  if (suppressShift) return false;
  return keys.has("ShiftLeft") || keys.has("ShiftRight");
}

function horizontalMove(dt, speed) {
  let mx = 0;
  let mz = 0;
  const fx = -Math.sin(player.yaw);
  const fz = -Math.cos(player.yaw);
  const rx = Math.cos(player.yaw);
  const rz = -Math.sin(player.yaw);
  if (keys.has("KeyW") || keys.has("ArrowUp")) {
    mx += fx;
    mz += fz;
  }
  if (keys.has("KeyS") || keys.has("ArrowDown")) {
    mx -= fx;
    mz -= fz;
  }
  if (keys.has("KeyD") || keys.has("ArrowRight")) {
    mx += rx;
    mz += rz;
  }
  if (keys.has("KeyA") || keys.has("ArrowLeft")) {
    mx -= rx;
    mz -= rz;
  }
  const len = Math.hypot(mx, mz);
  if (len === 0) return;
  mx = (mx / len) * speed * dt;
  mz = (mz / len) * speed * dt;
  stepAxis("x", mx);
  stepAxis("z", mz);
}

function updateWalk(dt) {
  player.y -= 0.06;
  const supported = overlaps();
  player.y += 0.06;
  if (supported && player.vy <= 0) {
    snapDown(0.06);
    player.grounded = true;
    player.vy = 0;
    if (keys.has("Space")) {
      player.vy = JUMP;
      player.grounded = false;
    }
  } else {
    player.grounded = false;
  }
  if (!player.grounded) {
    player.vy -= GRAVITY * dt;
    if (player.vy < -36) player.vy = -36;
  }
  if (player.vy !== 0) {
    const hit = stepAxis("y", player.vy * dt);
    if (hit) {
      if (player.vy < 0) player.grounded = true;
      player.vy = 0;
    }
  }
  horizontalMove(dt, shiftDown() ? RUN : WALK);
}

function updateFly(dt) {
  player.grounded = false;
  player.vy = 0;
  let rise = 0;
  if (keys.has("Space")) rise += FLY_UP;
  if (shiftDown()) rise -= FLY_UP;
  if (rise !== 0) stepAxis("y", rise * dt);
  horizontalMove(dt, FLY);
}

function update(dt) {
  dt = Math.min(dt, 0.05);
  if (!stationOpen) {
    if (flying) updateFly(dt);
    else updateWalk(dt);
  }
  tickStations(dt);
  if (furnaceDirty) {
    furnaceDirty = false;
    rebuildFurnaceFlames();
  }

  if (!stationOpen && !bagOpen) {
    if (mouse.left) tryBreak();
    if (mouse.right) tryPlace();
  }

  if (camera) {
    syncCamera();
    if (!stationOpen) updateHud(aimedBlock());
  }
  if (stationOpen && stationOpen.kind === "furnace" && performance.now() - stationUiAt > 250) {
    stationUiAt = performance.now();
    paintFurnaceMeter();
  }
}

function paintFurnaceMeter() {
  if (!stationBodyEl || !stationOpen) return;
  const st = stations.get(cellKey(stationOpen.x, stationOpen.y, stationOpen.z));
  const fill = stationBodyEl.querySelector(".meter > div");
  const note = stationBodyEl.querySelector("p.fine");
  if (!st || st.kind !== "furnace" || !fill) return;
  const cook = st.input && SMELT[st.input] ? Math.max(0, Math.min(1, st.cook / SMELT_MS)) : 0;
  fill.style.width = Math.round(cook * 100) + "%";
  if (!note) return;
  if (st.burn > 0 && st.input && SMELT[st.input]) note.textContent = "Smelting " + nameOf(st.input) + ".";
  else if (st.input && !st.fuelN && st.burn <= 0) note.textContent = "Add coal, wood, or sticks for fuel.";
  else if (!st.input) note.textContent = "Click ore, sand, clay, or cobble in the pack.";
  else note.textContent = "The furnace is ready.";
}

function renderHotbar() {
  if (!hotbar) return;
  hotbar.innerHTML = "";
  for (let i = 0; i < HOTBAR_SLOTS; i++) {
    const id = hotbarSlots[i] || 0;
    const button = document.createElement("button");
    button.type = "button";
    button.dataset.slot = String(i);
    button.style.background = id ? swatchOf(id) : "#24302b";
    const count = id ? String(counts[id] || 0) : "";
    button.innerHTML = `<span class="count">${count}</span><span class="label">${id ? nameOf(id) : ""}</span>`;
    button.classList.toggle("on", i === selected);
    button.setAttribute("aria-pressed", i === selected ? "true" : "false");
    hotbar.appendChild(button);
  }
}

function renderBag() {
  if (!packEl || !recipesEl) return;
  packEl.innerHTML = "";
  const owned = catalogIds().filter((id) => (counts[id] || 0) > 0);
  if (!owned.length) packEl.textContent = "The pack is empty.";
  for (const id of owned) {
    const button = document.createElement("button");
    button.type = "button";
    button.style.background = swatchOf(id);
    button.textContent = nameOf(id) + "  " + counts[id];
    button.addEventListener("click", () => {
      hotbarSlots[selected] = id;
      renderHotbar();
      scheduleSave();
    });
    packEl.appendChild(button);
  }
  recipesEl.innerHTML = "";
  for (const recipe of RECIPES) {
    const button = document.createElement("button");
    button.type = "button";
    const cost = recipe.need.map(([id, n]) => n + " " + nameOf(id)).join(" + ");
    button.textContent = recipe.n + " " + nameOf(recipe.out) + "  ·  " + cost;
    button.disabled = recipe.need.some(([id, n]) => (counts[id] || 0) < n);
    button.addEventListener("click", () => craft(recipe));
    recipesEl.appendChild(button);
  }
}

function toggleBag() {
  bagOpen = !bagOpen;
  if (bagEl) bagEl.hidden = !bagOpen;
  if (bagOpen) {
    if (document.pointerLockElement) document.exitPointerLock();
    renderBag();
  }
}

function selectSlot(slot) {
  selected = ((slot % HOTBAR_SLOTS) + HOTBAR_SLOTS) % HOTBAR_SLOTS;
  renderHotbar();
}

function onPointerMove(event) {
  const locked = document.pointerLockElement === renderer.domElement;
  if (!locked && !mouse.dragging) return;
  const sens = 0.0025;
  player.yaw -= (event.movementX || 0) * sens;
  player.pitch -= (event.movementY || 0) * sens;
  const limit = Math.PI / 2 - 0.05;
  if (player.pitch > limit) player.pitch = limit;
  if (player.pitch < -limit) player.pitch = -limit;
}

function bindInput() {
  const canvas = renderer.domElement;
  window.addEventListener("keydown", (event) => {
    if (event.code === "Space" || event.code.startsWith("Arrow")) event.preventDefault();
    if ((event.code === "ShiftLeft" || event.code === "ShiftRight") && !event.repeat) {
      const now = performance.now();
      if (now - lastShiftTap <= SHIFT_TAP) {
        flying = !flying;
        lastShiftTap = 0;
        player.vy = 0;
        suppressShift = true;
      } else {
        lastShiftTap = now;
      }
    }
    keys.add(event.code);
    if (event.code === "KeyE" && !event.repeat) {
      event.preventDefault();
      if (stationOpen) closeStation();
      else toggleBag();
    }
    if (event.code === "Escape" && !event.repeat) {
      if (stationOpen) {
        closeStation();
        event.preventDefault();
      } else if (bagOpen) {
        toggleBag();
        event.preventDefault();
      }
    }
    if (event.code.startsWith("Digit")) {
      const n = Number(event.code.slice(5));
      if (n >= 1 && n <= HOTBAR_SLOTS) selectSlot(n - 1);
    }
    if (event.code === "KeyF") tryPlace();
  });
  window.addEventListener("keyup", (event) => {
    keys.delete(event.code);
    if (!keys.has("ShiftLeft") && !keys.has("ShiftRight")) suppressShift = false;
  });
  window.addEventListener("blur", () => {
    keys.clear();
    suppressShift = false;
    mouse.left = false;
    mouse.right = false;
    mouse.dragging = false;
  });
  document.addEventListener("visibilitychange", () => {
    if (document.visibilityState !== "hidden" || !folderHandle) return;
    clearTimeout(saveTimer);
    saveChain = saveChain.then(() => writeSave()).catch(() => {
      setSaveState("The folder could not be written.");
    });
  });

  playBtn.addEventListener("click", async () => {
    if (playBtn.dataset.busy === "1") return;
    playBtn.dataset.busy = "1";
    try {
      await loadChosenSave();
    } catch {
      setSaveNote("The save could not be read. Starting a fresh grove.");
      setSaveState("The save could not be read.");
    }
    document.body.dataset.playing = "1";
    playBtn.dataset.busy = "0";
    const lock = canvas.requestPointerLock();
    if (lock && typeof lock.catch === "function") lock.catch(() => {});
  });
  if (folderBtn) {
    folderBtn.addEventListener("click", async () => {
      try {
        const picked = await window.showDirectoryPicker({ mode: "readwrite", id: "grove-blocks" });
        folderHandle = picked;
        await rememberFolder(picked);
        const label = picked.name ? "“" + picked.name + "”" : "the folder you chose";
        setSaveNote("Play loads " + SAVE_NAME + " from " + label + ".");
        setSaveState("Folder ready. Edits will be written to " + SAVE_NAME + ".");
      } catch (error) {
        if (error && error.name === "AbortError") return;
        setSaveState("The folder was not chosen.");
      }
    });
  }
  const bagClose = document.getElementById("bag-close");
  if (bagClose) bagClose.addEventListener("click", () => { if (bagOpen) toggleBag(); });
  const stationClose = document.getElementById("station-close");
  if (stationClose) stationClose.addEventListener("click", () => { if (stationOpen) closeStation(); });
  const packBtn = document.getElementById("pack-btn");
  if (packBtn) packBtn.addEventListener("click", () => toggleBag());
  document.addEventListener("pointerlockchange", () => {
    if (document.pointerLockElement === canvas) document.body.dataset.playing = "1";
  });

  canvas.addEventListener("mousedown", (event) => {
    const locked = document.pointerLockElement === canvas;
    if (document.body.dataset.playing === "1" && !locked && !stationOpen && !bagOpen) {
      const lock = canvas.requestPointerLock();
      if (lock && typeof lock.catch === "function") lock.catch(() => {});
      return;
    }
    if (stationOpen || bagOpen) return;
    if (event.button === 0) {
      mouse.left = true;
      mouse.dragging = !locked;
      tryBreak();
    } else if (event.button === 2) {
      const sneak = keys.has("ShiftLeft") || keys.has("ShiftRight");
      const hit = aimedBlock();
      if (!sneak && hit && (get(hit.x, hit.y, hit.z) === FURNACE || get(hit.x, hit.y, hit.z) === CHEST)) {
        openStation(hit.x, hit.y, hit.z);
        return;
      }
      mouse.right = true;
      tryPlace();
    }
  });
  window.addEventListener("mouseup", (event) => {
    if (event.button === 0) {
      mouse.left = false;
      mouse.dragging = false;
      mining = null;
    }
    if (event.button === 2) mouse.right = false;
  });
  canvas.addEventListener("contextmenu", (event) => event.preventDefault());
  window.addEventListener("mousemove", onPointerMove);
  window.addEventListener(
    "wheel",
    (event) => {
      selectSlot(selected + (event.deltaY > 0 ? 1 : -1));
      event.preventDefault();
    },
    { passive: false }
  );
  hotbar.addEventListener("click", (event) => {
    const button = event.target.closest("button");
    if (!button) return;
    selectSlot(Number(button.dataset.slot));
  });
}

function frame(now) {
  const dt = last === 0 ? 1 / 60 : (now - last) / 1000;
  last = now;
  update(dt);
  renderer.render(scene, camera);
  requestAnimationFrame(frame);
}

let last = 0;

function showError(error) {
  const note = document.querySelector("#gate .fine");
  if (note) note.textContent = "The yard could not start in this browser.";
  statusEl.textContent = String(error && error.message ? error.message : error);
}

function setSaveNote(text) {
  if (saveNoteEl) saveNoteEl.textContent = text;
}

function setSaveState(text) {
  if (saveStateEl) saveStateEl.textContent = text;
}

function canWriteFolder() {
  return typeof window.showDirectoryPicker === "function";
}

function idbOpen() {
  return new Promise((resolve, reject) => {
    const req = indexedDB.open("grove-blocks", 1);
    req.onupgradeneeded = () => {
      if (!req.result.objectStoreNames.contains("kv")) req.result.createObjectStore("kv");
    };
    req.onsuccess = () => resolve(req.result);
    req.onerror = () => reject(req.error);
  });
}

function rememberFolder(handle) {
  return idbOpen().then(
    (db) =>
      new Promise((resolve, reject) => {
        const tx = db.transaction("kv", "readwrite");
        tx.objectStore("kv").put(handle, "folder");
        tx.oncomplete = () => {
          db.close();
          resolve();
        };
        tx.onerror = () => reject(tx.error);
      })
  );
}

function recalledFolder() {
  return idbOpen().then(
    (db) =>
      new Promise((resolve, reject) => {
        const tx = db.transaction("kv", "readonly");
        const req = tx.objectStore("kv").get("folder");
        req.onsuccess = () => {
          db.close();
          resolve(req.result || null);
        };
        req.onerror = () => reject(req.error);
      })
  );
}

function snapshotStation(st) {
  if (st.kind === "chest") {
    return {
      kind: "chest",
      stacks: st.stacks.filter((stack) => stack[0] && stack[1] > 0).map((stack) => [stack[0] | 0, stack[1] | 0]),
    };
  }
  return {
    kind: "furnace",
    input: st.input | 0,
    inputN: st.inputN | 0,
    fuel: st.fuel | 0,
    fuelN: st.fuelN | 0,
    output: st.output | 0,
    outputN: st.outputN | 0,
    burn: Math.max(0, Math.round(st.burn)),
    cook: Math.max(0, Math.round(st.cook)),
  };
}

function serializeEdits() {
  const savedStations = [];
  for (const [key, st] of stations) {
    if (!stationWorth(st)) continue;
    savedStations.push([key, snapshotStation(st)]);
  }
  return {
    version: 3,
    sx: SX,
    sy: SY,
    sz: SZ,
    edits: [...edits.values()],
    counts: Object.entries(counts).map(([id, n]) => [Number(id), n]),
    hotbar: hotbarSlots.slice(),
    selected,
    stations: savedStations,
  };
}

function applyStation(x, y, z, raw) {
  if (!raw || !inBounds(x, y, z)) return;
  if (raw.kind === "furnace" && get(x, y, z) === FURNACE) {
    stations.set(cellKey(x, y, z), {
      kind: "furnace",
      input: raw.input | 0,
      inputN: Math.max(0, raw.inputN | 0),
      fuel: raw.fuel | 0,
      fuelN: Math.max(0, raw.fuelN | 0),
      output: raw.output | 0,
      outputN: Math.max(0, raw.outputN | 0),
      burn: Math.max(0, raw.burn | 0),
      cook: Math.max(0, raw.cook | 0),
    });
    if ((raw.burn | 0) > 0) furnaceDirty = true;
  } else if (raw.kind === "chest" && get(x, y, z) === CHEST && Array.isArray(raw.stacks)) {
    const stacks = [];
    for (const stack of raw.stacks) {
      if (!Array.isArray(stack)) continue;
      const id = stack[0] | 0;
      const n = stack[1] | 0;
      if (!id || n < 1) continue;
      stacks.push([id, Math.min(STACK_MAX, n)]);
      if (stacks.length >= CHEST_STACKS) break;
    }
    if (stacks.length) stations.set(cellKey(x, y, z), { kind: "chest", stacks });
  }
}

function applySave(data) {
  if (!data || (data.version !== 1 && data.version !== 2 && data.version !== 3) || !Array.isArray(data.edits)) return false;
  for (const edit of data.edits) {
    if (!Array.isArray(edit) || edit.length < 4) continue;
    const x = edit[0] | 0;
    const y = edit[1] | 0;
    const z = edit[2] | 0;
    const type = edit[3] | 0;
    if (!inBounds(x, y, z)) continue;
    if (y === 0 && type === AIR) continue;
    if (type !== AIR && !isBlock(type)) continue;
    set(x, y, z, type);
  }
  if (data.version === 3) {
    stations.clear();
    if (Array.isArray(data.stations)) {
      for (const entry of data.stations) {
        if (!Array.isArray(entry) || entry.length < 2) continue;
        const parts = String(entry[0]).split(",");
        if (parts.length !== 3) continue;
        applyStation(parts[0] | 0, parts[1] | 0, parts[2] | 0, entry[1]);
      }
    }
  }
  if ((data.version === 2 || data.version === 3) && Array.isArray(data.counts)) {
    for (const key of Object.keys(counts)) delete counts[key];
    for (const pair of data.counts) {
      if (Array.isArray(pair)) counts[pair[0]] = pair[1];
    }
    if (Array.isArray(data.hotbar)) {
      for (let i = 0; i < HOTBAR_SLOTS; i++) hotbarSlots[i] = data.hotbar[i] || 0;
    }
    if (Number.isInteger(data.selected)) selected = ((data.selected % HOTBAR_SLOTS) + HOTBAR_SLOTS) % HOTBAR_SLOTS;
    renderHotbar();
  }
  return true;
}

function refreshEdits() {
  edits.clear();
  for (let y = 0; y < SY; y++) {
    for (let z = 0; z < SZ; z++) {
      for (let x = 0; x < SX; x++) {
        const type = get(x, y, z);
        if (type !== baseline[idx(x, y, z)]) edits.set(x + "," + y + "," + z, [x, y, z, type]);
      }
    }
  }
}

function rescuePlayer() {
  let guard = 0;
  while (overlaps() && guard++ < SY) player.y += 1;
}

async function permissionGranted(handle) {
  if (!handle.queryPermission) return true;
  return (await handle.queryPermission({ mode: "readwrite" })) === "granted";
}

async function ensurePermission(handle) {
  if (await permissionGranted(handle)) return true;
  if (!handle.requestPermission) return false;
  return (await handle.requestPermission({ mode: "readwrite" })) === "granted";
}

async function writeSave() {
  if (!folderHandle) return false;
  if (!(await permissionGranted(folderHandle))) {
    setSaveState("Play once so this page can write the folder.");
    return false;
  }
  const handle = await folderHandle.getFileHandle(SAVE_NAME, { create: true });
  const writable = await handle.createWritable();
  await writable.write(JSON.stringify(serializeEdits()));
  await writable.close();
  setSaveState("Saved " + SAVE_NAME);
  return true;
}

function scheduleSave() {
  if (!folderHandle) return;
  clearTimeout(saveTimer);
  saveTimer = setTimeout(() => {
    saveChain = saveChain.then(() => writeSave()).catch(() => {
      setSaveState("The folder could not be written.");
    });
  }, 250);
}

async function loadChosenSave() {
  if (!folderHandle) folderHandle = await recalledFolder();
  if (!folderHandle) return false;
  if (!(await ensurePermission(folderHandle))) {
    setSaveNote("The folder could not be opened. Edits stay in this tab.");
    setSaveState("The folder could not be opened.");
    return false;
  }
  let fileHandle;
  try {
    fileHandle = await folderHandle.getFileHandle(SAVE_NAME);
  } catch (error) {
    if (error && error.name === "NotFoundError") {
      setSaveState("Folder ready. Edits will be written to " + SAVE_NAME + ".");
      return false;
    }
    throw error;
  }
  const data = JSON.parse(await (await fileHandle.getFile()).text());
  if (!applySave(data)) throw new Error("The save file is not a Grove Blocks save.");
  refreshEdits();
  if (worldMesh) rebuildMesh();
  rescuePlayer();
  syncCamera();
  setSaveState("Loaded " + SAVE_NAME);
  return true;
}

async function prepareSaveUi() {
  if (!canWriteFolder()) {
    setSaveNote("This browser cannot write a folder. Edits stay in this tab.");
    setSaveState("This browser cannot write a folder.");
    if (folderBtn) folderBtn.hidden = true;
    return;
  }
  if (folderBtn) folderBtn.hidden = false;
  try {
    folderHandle = await recalledFolder();
  } catch {
    folderHandle = null;
  }
  if (folderHandle) {
    const label = folderHandle.name ? "“" + folderHandle.name + "”" : "the folder you chose";
    setSaveNote("Play loads " + SAVE_NAME + " from " + label + ".");
    setSaveState("A save folder is chosen.");
  } else {
    setSaveNote("Choose a folder to keep edits in " + SAVE_NAME + ". Play loads that file.");
    setSaveState("");
  }
}

try {
  if (matchMedia("(pointer: coarse)").matches) {
    document.getElementById("touch-note").hidden = false;
  }
  generateWorld();
  bootGraphics();
  bindInput();
  selectSlot(0);
  syncCamera();
  updateHud(aimedBlock());
  document.body.dataset.ready = "1";
  requestAnimationFrame(frame);
  prepareSaveUi()
    .catch(() => {
      setSaveNote("This browser cannot write a folder. Edits stay in this tab.");
      setSaveState("This browser cannot write a folder.");
    })
    .then(() => {
      document.body.dataset.saveReady = "1";
    });
} catch (error) {
  showError(error);
}

if (new URLSearchParams(location.search).has("test")) {
  window.__grove = {
    SX,
    SY,
    SZ,
    get flying() {
      return flying;
    },
    player() {
      return {
        x: player.x,
        y: player.y,
        z: player.z,
        vy: player.vy,
        yaw: player.yaw,
        pitch: player.pitch,
        grounded: player.grounded,
      };
    },
    get(x, y, z) {
      return get(x, y, z);
    },
    edits() {
      return [...edits.values()];
    },
    place(x, y, z, yaw, pitch) {
      player.x = x;
      player.y = y;
      player.z = z;
      player.vy = 0;
      if (yaw !== undefined) player.yaw = yaw;
      if (pitch !== undefined) player.pitch = pitch;
    },
    breakAt(x, y, z) {
      const ok = breakBlock(x, y, z);
      if (ok && worldMesh) rebuildMesh();
      return ok;
    },
    async remember(handle) {
      folderHandle = handle;
      await rememberFolder(handle);
    },
    async load() {
      return loadChosenSave();
    },
    async save() {
      return writeSave();
    },
    light(x, y, z) {
      return inBounds(x, y, z) ? light[idx(x, y, z)] : -1;
    },
    count(id) {
      return counts[id] || 0;
    },
    breakTime(type, tool) {
      return breakMs(type, tool || 0);
    },
    ids() {
      return catalogIds();
    },
    held() {
      return heldId();
    },
    give(id, n) {
      give(id, n);
      renderHotbar();
    },
    craft(outName) {
      const recipe = RECIPES.find((item) => nameOf(item.out) === outName || item.name === outName);
      return recipe ? craft(recipe) : false;
    },
    setBlock(x, y, z, type) {
      if (!inBounds(x, y, z)) return false;
      set(x, y, z, type);
      noteEdit(x, y, z);
      if (worldMesh) rebuildMesh();
      return true;
    },
    caveAir() {
      let n = 0;
      for (let z = 0; z < SZ; z++) {
        for (let x = 0; x < SX; x++) {
          for (let y = 1; y < SY - 1; y++) {
            if (get(x, y, z) === AIR && opaque(get(x, y + 1, z))) n++;
          }
        }
      }
      return n;
    },
    mouths() {
      let n = 0;
      for (let z = 1; z < SZ - 1; z++) {
        for (let x = 1; x < SX - 1; x++) {
          for (let y = 2; y < SY - 1; y++) {
            if (get(x, y, z) !== AIR || get(x, y - 1, z) !== AIR) continue;
            if (y + 1 < SY && get(x, y + 1, z) !== AIR) continue;
            const lip =
              get(x + 1, y, z) === GRASS ||
              get(x - 1, y, z) === GRASS ||
              get(x, y, z + 1) === GRASS ||
              get(x, y, z - 1) === GRASS;
            if (lip) n++;
          }
        }
      }
      return n;
    },
    openStation(x, y, z) {
      return openStation(x, y, z);
    },
    closeStation() {
      closeStation();
    },
    ui() {
      return stationOpen ? stationOpen.kind : "";
    },
    station(x, y, z) {
      const st = stations.get(cellKey(x, y, z));
      return st ? JSON.parse(JSON.stringify(st)) : null;
    },
    furnaceLoad(id) {
      return furnaceLoad(id);
    },
    furnaceTake(slot) {
      return furnaceTake(slot);
    },
    chestPut(id) {
      return chestPut(id);
    },
    chestTake(index) {
      return chestTake(index);
    },
    tick(ms) {
      tickStations(ms / 1000);
      if (furnaceDirty) {
        furnaceDirty = false;
        rebuildFurnaceFlames();
      }
      if (stationOpen) renderStation();
    },
    serialize() {
      return serializeEdits();
    },
    apply(data) {
      const ok = applySave(data);
      if (ok) {
        refreshEdits();
        if (worldMesh) rebuildMesh();
        if (furnaceDirty) {
          furnaceDirty = false;
          rebuildFurnaceFlames();
        }
      }
      return ok;
    },
    find(type) {
      for (let y = 0; y < SY; y++) {
        for (let z = 0; z < SZ; z++) {
          for (let x = 0; x < SX; x++) {
            if (get(x, y, z) === type) return [x, y, z];
          }
        }
      }
      return null;
    },
  };
}
