package grove.blocks;

import java.awt.image.BufferedImage;
import java.awt.image.DataBufferInt;
import java.util.ArrayList;
import java.util.List;

final class Renderer {
    static final int SKY = 0xFF8EC6E8;
    static final int FOG = 0xFFC5DFF0;

    private final Textures textures;
    private Face[] faces = new Face[0];
    int[] pixels;
    float[] depth;
    int width;
    int height;
    BufferedImage image;

    Renderer(Textures textures) {
        this.textures = textures;
    }

    void resize(int w, int h) {
        if (w < 2) w = 2;
        if (h < 2) h = 2;
        if (image != null && width == w && height == h) return;
        width = w;
        height = h;
        image = new BufferedImage(w, h, BufferedImage.TYPE_INT_RGB);
        pixels = ((DataBufferInt) image.getRaster().getDataBuffer()).getData();
        depth = new float[w * h];
    }

    int faceCount() {
        return faces.length;
    }

    void rebuild(World world) {
        world.rebuildLight();
        List<Face> list = new ArrayList<>(12000);
        int[][][] facesDef = {
            {{0, 1, 0}, {0, 1, 1}, {1, 1, 1}, {1, 1, 0}, {0, 1, 0}},
            {{0, -1, 0}, {0, 0, 0}, {1, 0, 0}, {1, 0, 1}, {0, 0, 1}},
            {{0, 0, 1}, {0, 0, 1}, {1, 0, 1}, {1, 1, 1}, {0, 1, 1}},
            {{0, 0, -1}, {1, 0, 0}, {0, 0, 0}, {0, 1, 0}, {1, 1, 0}},
            {{1, 0, 0}, {1, 0, 1}, {1, 0, 0}, {1, 1, 0}, {1, 1, 1}},
            {{-1, 0, 0}, {0, 0, 0}, {0, 0, 1}, {0, 1, 1}, {0, 1, 0}},
        };
        for (int y = 0; y < World.SY; y++) {
            for (int z = 0; z < World.SZ; z++) {
                for (int x = 0; x < World.SX; x++) {
                    int type = world.get(x, y, z);
                    if (type == Catalog.AIR) continue;
                    if (type == Catalog.TORCH) {
                        addTorch(list, x, y, z);
                        continue;
                    }
                    for (int[][] face : facesDef) {
                        int nx = face[0][0];
                        int ny = face[0][1];
                        int nz = face[0][2];
                        if (Catalog.hidesFace(world.get(x + nx, y + ny, z + nz), type)) continue;
                        float shade = (ny > 0 ? 1f : ny < 0 ? 0.72f : 0.9f) * world.faceBright(x + nx, y + ny, z + nz);
                        Face f = new Face();
                        f.tile = Catalog.tileFor(type, ny);
                        f.shade = shade;
                        f.nx = nx;
                        f.ny = ny;
                        f.nz = nz;
                        for (int i = 0; i < 4; i++) {
                            f.vx[i] = x + face[i + 1][0];
                            f.vy[i] = y + face[i + 1][1];
                            f.vz[i] = z + face[i + 1][2];
                        }
                        list.add(f);
                    }
                }
            }
        }
        faces = list.toArray(new Face[0]);
    }

    private void addTorch(List<Face> list, int x, int y, int z) {
        addBox(list, x + 0.43, y + 0.02, z + 0.43, x + 0.57, y + 0.54, z + 0.57, 0xFF8A5A30, 1f);
        addBox(list, x + 0.39, y + 0.52, z + 0.39, x + 0.61, y + 0.78, z + 0.61, 0xFFFFB13B, 1.15f);
    }

    void addFurnaceFlames(World world) {
        // Flames are drawn as extra unlit boxes during render if burning.
    }

    private void addBox(List<Face> list, double x0, double y0, double z0, double x1, double y1, double z1, int color, float shade) {
        int[][][] facesDef = {
            {{0, 1, 0}},
            {{0, -1, 0}},
            {{0, 0, 1}},
            {{0, 0, -1}},
            {{1, 0, 0}},
            {{-1, 0, 0}},
        };
        double[][][] verts = {
            {{x0, y1, z1}, {x1, y1, z1}, {x1, y1, z0}, {x0, y1, z0}},
            {{x0, y0, z0}, {x1, y0, z0}, {x1, y0, z1}, {x0, y0, z1}},
            {{x0, y0, z1}, {x1, y0, z1}, {x1, y1, z1}, {x0, y1, z1}},
            {{x1, y0, z0}, {x0, y0, z0}, {x0, y1, z0}, {x1, y1, z0}},
            {{x1, y0, z1}, {x1, y0, z0}, {x1, y1, z0}, {x1, y1, z1}},
            {{x0, y0, z0}, {x0, y0, z1}, {x0, y1, z1}, {x0, y1, z0}},
        };
        for (int i = 0; i < 6; i++) {
            Face f = new Face();
            f.solid = color;
            f.shade = shade;
            f.nx = facesDef[i][0][0];
            f.ny = facesDef[i][0][1];
            f.nz = facesDef[i][0][2];
            for (int c = 0; c < 4; c++) {
                f.vx[c] = verts[i][c][0];
                f.vy[c] = verts[i][c][1];
                f.vz[c] = verts[i][c][2];
            }
            list.add(f);
        }
    }

    void render(Player player, World world, World.Hit aim) {
        java.util.Arrays.fill(pixels, SKY);
        java.util.Arrays.fill(depth, Float.POSITIVE_INFINITY);

        Cam cam = Cam.from(player);
        double fov = Math.toRadians(72);
        double f = (height * 0.5) / Math.tan(fov * 0.5);
        double cx = width * 0.5;
        double cyScreen = height * 0.5;
        double near = 0.08;

        for (Face face : faces) {
            double mx = (face.vx[0] + face.vx[2]) * 0.5;
            double my = (face.vy[0] + face.vy[2]) * 0.5;
            double mz = (face.vz[0] + face.vz[2]) * 0.5;
            double dx = mx - cam.x;
            double dy = my - cam.y;
            double dz = mz - cam.z;
            if (dx * face.nx + dy * face.ny + dz * face.nz >= 0) continue;
            double dist2 = dx * dx + dy * dy + dz * dz;
            if (dist2 > 90 * 90) continue;

            double[][] view = new double[4][3];
            for (int i = 0; i < 4; i++) view[i] = cam.view(face.vx[i], face.vy[i], face.vz[i]);
            clipAndRaster(face, view, near, f, cx, cyScreen);
        }

        if (aim != null) drawHighlight(aim, cam, f, cx, cyScreen, near);
        applyFog();
    }

    private void clipAndRaster(Face face, double[][] view, double near, double f, double cx, double cyScreen) {
        double[][] poly = new double[8][5];
        int n = 0;
        double[] u = {0, 1, 1, 0};
        double[] v = {0, 0, 1, 1};
        for (int i = 0; i < 4; i++) {
            int j = (i + 1) % 4;
            boolean inI = view[i][2] > near;
            boolean inJ = view[j][2] > near;
            if (inI) {
                poly[n][0] = view[i][0];
                poly[n][1] = view[i][1];
                poly[n][2] = view[i][2];
                poly[n][3] = u[i];
                poly[n][4] = v[i];
                n++;
            }
            if (inI != inJ) {
                double t = (near - view[i][2]) / (view[j][2] - view[i][2]);
                poly[n][0] = view[i][0] + (view[j][0] - view[i][0]) * t;
                poly[n][1] = view[i][1] + (view[j][1] - view[i][1]) * t;
                poly[n][2] = near;
                poly[n][3] = u[i] + (u[j] - u[i]) * t;
                poly[n][4] = v[i] + (v[j] - v[i]) * t;
                n++;
            }
        }
        if (n < 3) return;
        float[] sx = new float[n];
        float[] sy = new float[n];
        float[] sz = new float[n];
        float[] su = new float[n];
        float[] sv = new float[n];
        for (int i = 0; i < n; i++) {
            sz[i] = (float) poly[i][2];
            sx[i] = (float) (cx + poly[i][0] * f / poly[i][2]);
            sy[i] = (float) (cyScreen - poly[i][1] * f / poly[i][2]);
            su[i] = (float) poly[i][3];
            sv[i] = (float) poly[i][4];
        }
        for (int i = 1; i < n - 1; i++) {
            triangle(face, sx, sy, sz, su, sv, 0, i, i + 1, near);
        }
    }

    private void triangle(
        Face face,
        float[] sx,
        float[] sy,
        float[] sz,
        float[] su,
        float[] sv,
        int ia,
        int ib,
        int ic,
        double near
    ) {
        if (sz[ia] <= near || sz[ib] <= near || sz[ic] <= near) return;
        float ax = sx[ia], ay = sy[ia], az = sz[ia];
        float bx = sx[ib], by = sy[ib], bz = sz[ib];
        float cx = sx[ic], cy = sy[ic], cz = sz[ic];
        float ua = su[ia], va = sv[ia], ub = su[ib], vb = sv[ib], uc = su[ic], vc = sv[ic];
        int minX = Math.max(0, (int) Math.floor(Math.min(ax, Math.min(bx, cx))));
        int maxX = Math.min(width - 1, (int) Math.ceil(Math.max(ax, Math.max(bx, cx))));
        int minY = Math.max(0, (int) Math.floor(Math.min(ay, Math.min(by, cy))));
        int maxY = Math.min(height - 1, (int) Math.ceil(Math.max(ay, Math.max(by, cy))));
        float area = (bx - ax) * (cy - ay) - (by - ay) * (cx - ax);
        if (Math.abs(area) < 0.01f) return;
        float invA = 1f / area;
        for (int y = minY; y <= maxY; y++) {
            for (int x = minX; x <= maxX; x++) {
                float px = x + 0.5f;
                float py = y + 0.5f;
                float w0 = ((bx - px) * (cy - py) - (by - py) * (cx - px)) * invA;
                float w1 = ((cx - px) * (ay - py) - (cy - py) * (ax - px)) * invA;
                float w2 = 1f - w0 - w1;
                if (w0 < -0.001f || w1 < -0.001f || w2 < -0.001f) continue;
                float z = w0 * az + w1 * bz + w2 * cz;
                int i = x + y * width;
                if (z >= depth[i]) continue;
                depth[i] = z;
                int color;
                if (face.solid != 0) {
                    color = shadeColor(face.solid, face.shade);
                } else {
                    float u = (w0 * ua / az + w1 * ub / bz + w2 * uc / cz) / (w0 / az + w1 / bz + w2 / cz);
                    float v = (w0 * va / az + w1 * vb / bz + w2 * vc / cz) / (w0 / az + w1 / bz + w2 / cz);
                    int tu = Math.max(0, Math.min(Textures.TILE - 1, (int) (u * (Textures.TILE - 0.01f))));
                    int tv = Math.max(0, Math.min(Textures.TILE - 1, (int) (v * (Textures.TILE - 0.01f))));
                    color = shadeColor(textures.sample(face.tile, tu, tv), face.shade);
                }
                pixels[i] = color;
            }
        }
    }

    private void drawHighlight(
        World.Hit aim,
        Cam cam,
        double f,
        double cx,
        double cyScreen,
        double near
    ) {
        double x0 = aim.x - 0.01;
        double y0 = aim.y - 0.01;
        double z0 = aim.z - 0.01;
        double x1 = aim.x + 1.01;
        double y1 = aim.y + 1.01;
        double z1 = aim.z + 1.01;
        double[][] edges = {
            {x0, y0, z0, x1, y0, z0}, {x1, y0, z0, x1, y0, z1}, {x1, y0, z1, x0, y0, z1}, {x0, y0, z1, x0, y0, z0},
            {x0, y1, z0, x1, y1, z0}, {x1, y1, z0, x1, y1, z1}, {x1, y1, z1, x0, y1, z1}, {x0, y1, z1, x0, y1, z0},
            {x0, y0, z0, x0, y1, z0}, {x1, y0, z0, x1, y1, z0}, {x1, y0, z1, x1, y1, z1}, {x0, y0, z1, x0, y1, z1},
        };
        for (double[] e : edges) {
            drawLine(e[0], e[1], e[2], e[3], e[4], e[5], cam, f, cx, cyScreen, near);
        }
    }

    private void drawLine(
        double x0, double y0, double z0, double x1, double y1, double z1,
        Cam cam, double f, double cx, double cyScreen, double near
    ) {
        float[] a = project(x0, y0, z0, cam, f, cx, cyScreen, near);
        float[] b = project(x1, y1, z1, cam, f, cx, cyScreen, near);
        if (a == null || b == null) return;
        int steps = (int) Math.max(Math.abs(b[0] - a[0]), Math.abs(b[1] - a[1])) + 1;
        for (int i = 0; i <= steps; i++) {
            float t = i / (float) steps;
            int x = Math.round(a[0] + (b[0] - a[0]) * t);
            int y = Math.round(a[1] + (b[1] - a[1]) * t);
            if (x < 0 || y < 0 || x >= width || y >= height) continue;
            pixels[x + y * width] = 0xFFF7F4EA;
        }
    }

    private float[] project(
        double wx, double wy, double wz,
        Cam cam, double f, double cx, double cyScreen, double near
    ) {
        double[] view = cam.view(wx, wy, wz);
        if (view[2] <= near) return null;
        return new float[] {(float) (cx + view[0] * f / view[2]), (float) (cyScreen - view[1] * f / view[2])};
    }

    static final class Cam {
        final double x, y, z;
        final double fx, fy, fz;
        final double rx, ry, rz;
        final double ux, uy, uz;

        Cam(double x, double y, double z, double fx, double fy, double fz, double rx, double ry, double rz, double ux, double uy, double uz) {
            this.x = x;
            this.y = y;
            this.z = z;
            this.fx = fx;
            this.fy = fy;
            this.fz = fz;
            this.rx = rx;
            this.ry = ry;
            this.rz = rz;
            this.ux = ux;
            this.uy = uy;
            this.uz = uz;
        }

        static Cam from(Player player) {
            double[] look = player.lookDirection();
            double fx = look[0], fy = look[1], fz = look[2];
            double rx = Math.cos(player.yaw);
            double ry = 0;
            double rz = -Math.sin(player.yaw);
            double ux = ry * fz - rz * fy;
            double uy = rz * fx - rx * fz;
            double uz = rx * fy - ry * fx;
            double ul = Math.sqrt(ux * ux + uy * uy + uz * uz);
            if (ul > 1e-8) {
                ux /= ul;
                uy /= ul;
                uz /= ul;
            }
            return new Cam(player.x, player.y + Player.EYE, player.z, fx, fy, fz, rx, ry, rz, ux, uy, uz);
        }

        double[] view(double wx, double wy, double wz) {
            double dx = wx - x;
            double dy = wy - y;
            double dz = wz - z;
            return new double[] {
                dx * rx + dy * ry + dz * rz,
                dx * ux + dy * uy + dz * uz,
                dx * fx + dy * fy + dz * fz,
            };
        }
    }

    private void applyFog() {
        for (int i = 0; i < pixels.length; i++) {
            float z = depth[i];
            if (!Float.isFinite(z) || z < 42) continue;
            float t = Math.min(1f, (z - 42f) / 54f);
            pixels[i] = mix(pixels[i], FOG, t);
        }
    }

    private static int shadeColor(int rgb, float shade) {
        int r = Math.max(0, Math.min(255, (int) (((rgb >> 16) & 255) * shade)));
        int g = Math.max(0, Math.min(255, (int) (((rgb >> 8) & 255) * shade)));
        int b = Math.max(0, Math.min(255, (int) ((rgb & 255) * shade)));
        return 0xFF000000 | (r << 16) | (g << 8) | b;
    }

    private static int mix(int a, int b, float t) {
        int ar = (a >> 16) & 255, ag = (a >> 8) & 255, ab = a & 255;
        int br = (b >> 16) & 255, bg = (b >> 8) & 255, bb = b & 255;
        int r = (int) (ar + (br - ar) * t);
        int g = (int) (ag + (bg - ag) * t);
        int bl = (int) (ab + (bb - ab) * t);
        return 0xFF000000 | (r << 16) | (g << 8) | bl;
    }

    static final class Face {
        final double[] vx = new double[4];
        final double[] vy = new double[4];
        final double[] vz = new double[4];
        int tile;
        int solid;
        float shade;
        int nx, ny, nz;
    }
}
