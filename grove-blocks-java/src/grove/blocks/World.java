package grove.blocks;

import java.util.HashMap;
import java.util.Map;

final class World {
    static final int SX = 64;
    static final int SY = 20;
    static final int SZ = 64;

    final byte[] blocks = new byte[SX * SY * SZ];
    final byte[] baseline = new byte[SX * SY * SZ];
    final byte[] light = new byte[SX * SY * SZ];
    final Map<String, Station> stations = new HashMap<>();

    static int idx(int x, int y, int z) {
        return x + SX * (z + SZ * y);
    }

    static String cellKey(int x, int y, int z) {
        return x + "," + y + "," + z;
    }

    static boolean inBounds(int x, int y, int z) {
        return x >= 0 && y >= 0 && z >= 0 && x < SX && y < SY && z < SZ;
    }

    int get(int x, int y, int z) {
        if (!inBounds(x, y, z)) return Catalog.AIR;
        return blocks[idx(x, y, z)] & 0xFF;
    }

    void set(int x, int y, int z, int type) {
        if (!inBounds(x, y, z)) return;
        blocks[idx(x, y, z)] = (byte) type;
    }

    boolean blocksFeet(int x, int y, int z) {
        if (y >= SY) return false;
        if (y < 0 || x < 0 || z < 0 || x >= SX || z >= SZ) return true;
        return !Catalog.passable(blocks[idx(x, y, z)] & 0xFF);
    }

    static double hash(int x, int z) {
        int n = x * 374761393 + z * 668265263;
        n = (n ^ (n >>> 13)) * 1274126177;
        return Integer.toUnsignedLong(n ^ (n >>> 16)) / 4294967296.0;
    }

    static int terrainHeight(int x, int z) {
        double n =
            Math.sin(x * 0.37 + 1.7) * Math.cos(z * 0.31) * 2.1
                + Math.sin((x + z) * 0.17) * 1.5
                + Math.cos(x * 0.11 - z * 0.13) * 1.05;
        int h = (int) Math.round(7 + n);
        if (h < 4) h = 4;
        if (h > 11) h = 11;
        return h;
    }

    int columnTop(int x, int z) {
        for (int y = SY - 1; y >= 0; y--) {
            if (get(x, y, z) != Catalog.AIR) return y;
        }
        return 0;
    }

    void generate(Player player) {
        java.util.Arrays.fill(blocks, (byte) 0);
        for (int z = 0; z < SZ; z++) {
            for (int x = 0; x < SX; x++) {
                int h = terrainHeight(x, z);
                for (int y = 0; y <= h; y++) {
                    int type = Catalog.STONE;
                    if (y == h) type = Catalog.GRASS;
                    else if (y > h - 3) type = Catalog.DIRT;
                    if (y == 0) type = Catalog.STONE;
                    set(x, y, z, type);
                }
            }
        }

        int x0 = 6;
        int z0 = 7;
        int w = 5;
        int d = 4;
        int pad = 0;
        for (int z = z0; z < z0 + d; z++) {
            for (int x = x0; x < x0 + w; x++) pad = Math.max(pad, columnTop(x, z));
        }
        for (int z = z0; z < z0 + d; z++) {
            for (int x = x0; x < x0 + w; x++) {
                int h = columnTop(x, z);
                for (int y = h; y < pad; y++) set(x, y, z, y == 0 ? Catalog.STONE : Catalog.DIRT);
                set(x, pad, z, Catalog.GRASS);
            }
        }
        int postBase = pad + 1;
        int[][] posts = {{x0, z0}, {x0 + w - 1, z0}, {x0, z0 + d - 1}, {x0 + w - 1, z0 + d - 1}};
        for (int[] post : posts) {
            for (int y = postBase; y < postBase + 4; y++) set(post[0], y, post[1], Catalog.WOOD);
        }
        for (int z = z0; z < z0 + d; z++) {
            for (int x = x0; x < x0 + w; x++) set(x, postBase + 4, z, Catalog.WOOD);
        }

        for (int z = 2; z < SZ - 2; z++) {
            for (int x = 2; x < SX - 2; x++) {
                boolean inShelter = x >= x0 && x < x0 + w && z >= z0 && z < z0 + d;
                boolean nearSpawn = Math.abs(x - 16) <= 3 && Math.abs(z - 16) <= 3;
                if (inShelter || nearSpawn) continue;
                int h = columnTop(x, z);
                int flat =
                    Math.abs(columnTop(x + 1, z) - h)
                        + Math.abs(columnTop(x - 1, z) - h)
                        + Math.abs(columnTop(x, z + 1) - h)
                        + Math.abs(columnTop(x, z - 1) - h);
                if (flat > 1 || get(x, h + 1, z) != Catalog.AIR) continue;
                double n = hash(x, z);
                if (n < 0.03 && h + 3 < SY) {
                    int tall = 2 + (hash(x + 5, z) > 0.55 ? 1 : 0);
                    for (int i = 1; i <= tall; i++) set(x, h + i, z, Catalog.WOOD);
                } else if (n > 0.97 && h + 2 < SY) {
                    set(x, h + 1, z, Catalog.STONE);
                    if (hash(z, x) > 0.5) set(x, h + 2, z, Catalog.STONE);
                }
            }
        }

        int ox = 13;
        int oz = 12;
        int oh = columnTop(ox, oz);
        set(ox, oh + 1, oz, Catalog.STONE);
        set(ox, oh + 2, oz, Catalog.STONE);
        set(ox + 1, oh + 1, oz, Catalog.STONE);
        carveCaves();
        decorateGrove();

        int sx = 16;
        int sz = 16;
        player.x = sx + 0.5;
        player.z = sz + 0.5;
        player.y = columnTop(sx, sz) + 1;
        player.vy = 0;
        player.yaw = Math.atan2(16.5 - 8, 16.5 - 8.5);
        player.pitch = -0.42;
        System.arraycopy(blocks, 0, baseline, 0, blocks.length);
        stations.clear();
        stockShelter();
    }

    static boolean shelterBox(int x, int z) {
        return (x >= 4 && x <= 12 && z >= 5 && z <= 13) || (Math.abs(x - 16) <= 4 && Math.abs(z - 16) <= 4);
    }

    boolean holdsWood(int x, int y, int z) {
        for (int yy = y + 1; yy < SY; yy++) {
            int type = get(x, yy, z);
            if (type == Catalog.WOOD) return true;
            if (type != Catalog.AIR && type != Catalog.LEAVES && type != Catalog.TORCH) return false;
        }
        return false;
    }

    void carveCaves() {
        int[] tops = new int[SX * SZ];
        for (int z = 0; z < SZ; z++) {
            for (int x = 0; x < SX; x++) tops[x + z * SX] = columnTop(x, z);
        }
        for (int n = 0; n < 8; n++) {
            double x = 4 + hash(n, 21) * (SX - 8);
            double y = 2 + hash(n, 22) * 4;
            double z = 4 + hash(n, 23) * (SZ - 8);
            double yaw = hash(n, 24) * Math.PI * 2;
            int steps = 34 + (int) (hash(n, 25) * 28);
            for (int i = 0; i < steps; i++) {
                yaw += (hash(n * 40 + i, 26) - 0.5) * 0.75;
                double pitch = (hash(n * 40 + i, 27) - 0.5) * 0.4;
                x += Math.cos(yaw);
                z += Math.sin(yaw);
                y += pitch;
                if (y < 2) y = 2;
                if (y > 7) y = 7;
                double rad = 1.4 + hash(n, 28 + (i % 5)) * 0.85;
                int ix = (int) Math.round(x);
                int iy = (int) Math.round(y);
                int iz = (int) Math.round(z);
                for (int dz = -2; dz <= 2; dz++) {
                    for (int dy = -2; dy <= 2; dy++) {
                        for (int dx = -2; dx <= 2; dx++) {
                            if (dx * dx + dy * dy + dz * dz > rad * rad) continue;
                            int cx = ix + dx;
                            int cy = iy + dy;
                            int cz = iz + dz;
                            if (!inBounds(cx, cy, cz) || cy <= 0) continue;
                            if (shelterBox(cx, cz) || holdsWood(cx, cy, cz)) continue;
                            int top = tops[cx + cz * SX];
                            if (cy > top - 2) continue;
                            int type = get(cx, cy, cz);
                            if (type != Catalog.STONE && type != Catalog.DIRT && type != Catalog.GRAVEL) continue;
                            set(cx, cy, cz, Catalog.AIR);
                        }
                    }
                }
            }
        }
        int opened = 0;
        for (int z = 2; z < SZ - 2 && opened < 6; z++) {
            for (int x = 2; x < SX - 2 && opened < 6; x++) {
                if (shelterBox(x, z) || hash(x, z + 50) < 0.72) continue;
                int top = tops[x + z * SX];
                if (get(x, top, z) != Catalog.GRASS || holdsWood(x, top, z)) continue;
                boolean beside =
                    get(x + 1, top - 2, z) == Catalog.AIR
                        || get(x - 1, top - 2, z) == Catalog.AIR
                        || get(x, top - 2, z + 1) == Catalog.AIR
                        || get(x, top - 2, z - 1) == Catalog.AIR
                        || get(x, top - 2, z) == Catalog.AIR;
                if (!beside) continue;
                set(x, top, z, Catalog.AIR);
                int under = get(x, top - 1, z);
                if (under == Catalog.DIRT || under == Catalog.GRASS) set(x, top - 1, z, Catalog.AIR);
                opened++;
            }
        }
    }

    int interiorFloor(int x, int z) {
        int roof = -1;
        for (int y = SY - 1; y >= 0; y--) {
            if (get(x, y, z) == Catalog.WOOD) {
                roof = y;
                break;
            }
        }
        if (roof < 0) return columnTop(x, z);
        for (int y = roof - 1; y >= 0; y--) {
            int type = get(x, y, z);
            if (!Catalog.passable(type) && type != Catalog.LEAVES) return y;
        }
        return columnTop(x, z);
    }

    void decorateGrove() {
        for (int z = 0; z < SZ; z++) {
            for (int x = 0; x < SX; x++) {
                int h = columnTop(x, z);
                int surface = get(x, h, z);
                if (surface == Catalog.GRASS && h <= 5) {
                    set(x, h, z, Catalog.SAND);
                    if (get(x, h - 1, z) == Catalog.DIRT) set(x, h - 1, z, Catalog.SAND);
                } else if (surface == Catalog.GRASS && h >= 10) {
                    set(x, h, z, hash(x, z + 9) > 0.55 ? Catalog.ICE : Catalog.SNOW);
                } else if (surface == Catalog.GRASS && hash(x + 4, z) > 0.9 && hash(x + 4, z) < 0.94) {
                    set(x, h, z, Catalog.GRAVEL);
                } else if (surface == Catalog.GRASS && hash(x, z + 20) > 0.92) {
                    set(x, h, z, Catalog.CLAY);
                }
                if (get(x, h, z) == Catalog.GRASS && hash(x + 11, z + 3) < 0.008 && get(x, h + 1, z) == Catalog.AIR) {
                    set(x, h + 1, z, Catalog.WOOL_IDS[(int) (hash(z, x) * Catalog.WOOL_IDS.length)]);
                }
                for (int y = 1; y < h - 2; y++) {
                    if (get(x, y, z) != Catalog.STONE) continue;
                    double ore = hash(x + y * 13, z - y);
                    boolean exposed =
                        get(x + 1, y, z) == Catalog.AIR
                            || get(x - 1, y, z) == Catalog.AIR
                            || get(x, y + 1, z) == Catalog.AIR
                            || get(x, y - 1, z) == Catalog.AIR
                            || get(x, y, z + 1) == Catalog.AIR
                            || get(x, y, z - 1) == Catalog.AIR;
                    if (exposed) {
                        if (ore > 0.992 && y < 3) set(x, y, z, Catalog.OBSIDIAN);
                        else if (ore > 0.97 && y < 5) set(x, y, z, Catalog.GOLD_ORE);
                        else if (ore > 0.93 && y < 7) set(x, y, z, Catalog.IRON_ORE);
                        else if (ore > 0.9 && y < 9) set(x, y, z, Catalog.COPPER_ORE);
                        else if (ore < 0.1) set(x, y, z, Catalog.COAL_ORE);
                    } else if (ore > 0.998 && y < 3) set(x, y, z, Catalog.OBSIDIAN);
                    else if (ore > 0.992 && y < 4) set(x, y, z, Catalog.GOLD_ORE);
                    else if (ore > 0.975 && y < 6) set(x, y, z, Catalog.IRON_ORE);
                    else if (ore > 0.96 && y < 8) set(x, y, z, Catalog.COPPER_ORE);
                    else if (ore < 0.04) set(x, y, z, Catalog.COAL_ORE);
                }
            }
        }
        for (int z = 1; z < SZ - 1; z++) {
            for (int x = 1; x < SX - 1; x++) {
                for (int y = 1; y < SY - 2; y++) {
                    if (get(x, y, z) != Catalog.WOOD || get(x, y + 1, z) != Catalog.AIR) continue;
                    int below = get(x, y - 1, z);
                    if (below != Catalog.WOOD && below != Catalog.GRASS && below != Catalog.DIRT && below != Catalog.SAND && below != Catalog.SNOW) {
                        continue;
                    }
                    for (int dy = 0; dy <= 1; dy++) {
                        for (int dz = -1; dz <= 1; dz++) {
                            for (int dx = -1; dx <= 1; dx++) {
                                if (dx == 0 && dz == 0 && dy == 0) continue;
                                if (get(x + dx, y + dy, z + dz) == Catalog.AIR) set(x + dx, y + dy, z + dz, Catalog.LEAVES);
                            }
                        }
                    }
                }
            }
        }
        int floor = interiorFloor(8, 8);
        if (get(7, floor + 1, 8) == Catalog.AIR) set(7, floor + 1, 8, Catalog.TORCH);
        if (get(9, floor + 1, 9) == Catalog.AIR) set(9, floor + 1, 9, Catalog.TORCH);
        if (get(8, floor + 1, 8) == Catalog.AIR) set(8, floor + 1, 8, Catalog.BENCH);
        if (get(8, floor + 1, 9) == Catalog.AIR) set(8, floor + 1, 9, Catalog.BOOKSHELF);
        if (get(9, floor + 1, 8) == Catalog.AIR) set(9, floor + 1, 8, Catalog.FURNACE);
        if (get(7, floor + 1, 7) == Catalog.AIR) set(7, floor + 1, 7, Catalog.CHEST);
    }

    void stockShelter() {
        for (int y = 1; y < SY; y++) {
            if (get(7, y, 7) != Catalog.CHEST) continue;
            Station chest = Station.chest();
            chest.slots[0].id = Catalog.IRON_ORE;
            chest.slots[0].n = 8;
            chest.slots[1].id = Catalog.COPPER_ORE;
            chest.slots[1].n = 4;
            stations.put(cellKey(7, y, 7), chest);
            return;
        }
    }

    void rebuildLight() {
        java.util.Arrays.fill(light, (byte) 0);
        for (int z = 0; z < SZ; z++) {
            for (int x = 0; x < SX; x++) {
                int sun = 15;
                for (int y = SY - 1; y >= 0; y--) {
                    int type = get(x, y, z);
                    if (Catalog.opaque(type)) {
                        sun = 0;
                        continue;
                    }
                    if (type == Catalog.LEAVES && sun > 0) sun = Math.max(0, sun - 2);
                    if (sun > 0) light[idx(x, y, z)] = (byte) sun;
                }
            }
        }
        int[] qx = new int[SX * SY * SZ];
        int[] qy = new int[SX * SY * SZ];
        int[] qz = new int[SX * SY * SZ];
        int tail = 0;
        for (int i = 0; i < blocks.length; i++) {
            if ((blocks[i] & 0xFF) != Catalog.TORCH) continue;
            int y = i / (SX * SZ);
            int rem = i % (SX * SZ);
            int z = rem / SX;
            int x = rem % SX;
            tail = pushLight(qx, qy, qz, tail, x, y, z, 14);
        }
        int head = 0;
        while (head < tail) {
            int x = qx[head];
            int y = qy[head];
            int z = qz[head];
            head++;
            int next = (light[idx(x, y, z)] & 0xFF) - 1;
            if (next <= 0) continue;
            tail = pushLight(qx, qy, qz, tail, x + 1, y, z, next);
            tail = pushLight(qx, qy, qz, tail, x - 1, y, z, next);
            tail = pushLight(qx, qy, qz, tail, x, y + 1, z, next);
            tail = pushLight(qx, qy, qz, tail, x, y - 1, z, next);
            tail = pushLight(qx, qy, qz, tail, x, y, z + 1, next);
            tail = pushLight(qx, qy, qz, tail, x, y, z - 1, next);
        }
    }

    private int pushLight(int[] qx, int[] qy, int[] qz, int tail, int x, int y, int z, int level) {
        if (!inBounds(x, y, z) || level <= 0) return tail;
        int i = idx(x, y, z);
        if (Catalog.opaque(blocks[i] & 0xFF) || level <= (light[i] & 0xFF)) return tail;
        light[i] = (byte) level;
        qx[tail] = x;
        qy[tail] = y;
        qz[tail] = z;
        return tail + 1;
    }

    float faceBright(int x, int y, int z) {
        if (y >= SY) return 1f;
        if (!inBounds(x, y, z)) return 0.4f;
        if (Catalog.opaque(get(x, y, z))) return 0.16f;
        return Math.max(0.07f, (light[idx(x, y, z)] & 0xFF) / 15f);
    }

    static final class Hit {
        final int x, y, z;
        final int fx, fy, fz;
        final double dist;

        Hit(int x, int y, int z, int fx, int fy, int fz, double dist) {
            this.x = x;
            this.y = y;
            this.z = z;
            this.fx = fx;
            this.fy = fy;
            this.fz = fz;
            this.dist = dist;
        }
    }

    Hit raycast(double ox, double oy, double oz, double dx, double dy, double dz, double maxDist) {
        int x = (int) Math.floor(ox);
        int y = (int) Math.floor(oy);
        int z = (int) Math.floor(oz);
        int stepX = dx >= 0 ? 1 : -1;
        int stepY = dy >= 0 ? 1 : -1;
        int stepZ = dz >= 0 ? 1 : -1;
        double tDeltaX = dx == 0 ? Double.POSITIVE_INFINITY : Math.abs(1 / dx);
        double tDeltaY = dy == 0 ? Double.POSITIVE_INFINITY : Math.abs(1 / dy);
        double tDeltaZ = dz == 0 ? Double.POSITIVE_INFINITY : Math.abs(1 / dz);
        double tMaxX = dx == 0 ? Double.POSITIVE_INFINITY : (dx > 0 ? 1 - frac(ox) : frac(ox)) * tDeltaX;
        double tMaxY = dy == 0 ? Double.POSITIVE_INFINITY : (dy > 0 ? 1 - frac(oy) : frac(oy)) * tDeltaY;
        double tMaxZ = dz == 0 ? Double.POSITIVE_INFINITY : (dz > 0 ? 1 - frac(oz) : frac(oz)) * tDeltaZ;
        int fx = 0, fy = 0, fz = 0;
        double dist = 0;
        for (int i = 0; i < 64; i++) {
            if (get(x, y, z) != Catalog.AIR) return new Hit(x, y, z, fx, fy, fz, dist);
            if (tMaxX <= tMaxY && tMaxX <= tMaxZ) {
                if (tMaxX > maxDist) return null;
                x += stepX;
                dist = tMaxX;
                tMaxX += tDeltaX;
                fx = -stepX;
                fy = 0;
                fz = 0;
            } else if (tMaxY <= tMaxZ) {
                if (tMaxY > maxDist) return null;
                y += stepY;
                dist = tMaxY;
                tMaxY += tDeltaY;
                fx = 0;
                fy = -stepY;
                fz = 0;
            } else {
                if (tMaxZ > maxDist) return null;
                z += stepZ;
                dist = tMaxZ;
                tMaxZ += tDeltaZ;
                fx = 0;
                fy = 0;
                fz = -stepZ;
            }
        }
        return null;
    }

    private static double frac(double v) {
        return v - Math.floor(v);
    }
}
