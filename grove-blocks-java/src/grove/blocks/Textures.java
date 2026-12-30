package grove.blocks;

import java.awt.image.BufferedImage;
import java.util.HashMap;
import java.util.Map;

final class Textures {
    static final int TILE = 16;
    final int[][] tiles = new int[40][TILE * TILE];
    final Map<Integer, BufferedImage> icons = new HashMap<>();
    BufferedImage dago;
    BufferedImage stone;
    BufferedImage flame;
    BufferedImage arrowGray;
    BufferedImage arrowLit;
    BufferedImage ghostHelm;
    BufferedImage ghostChest;
    BufferedImage ghostLegs;
    BufferedImage ghostBoots;

    Textures() {
        for (int tile = 0; tile < 40; tile++) {
            for (int y = 0; y < TILE; y++) {
                for (int x = 0; x < TILE; x++) {
                    tiles[tile][x + y * TILE] = Catalog.paint(tile, x * 4, y * 4);
                }
            }
        }
        stone = makeStone();
        dago = makeDago();
        flame = makeFlame();
        arrowGray = makeArrow(false);
        arrowLit = makeArrow(true);
        ghostHelm = ghost("helm");
        ghostChest = ghost("chest");
        ghostLegs = ghost("legs");
        ghostBoots = ghost("boots");
    }

    int sample(int tile, int u, int v) {
        int x = Math.max(0, Math.min(TILE - 1, u));
        int y = Math.max(0, Math.min(TILE - 1, v));
        if (tile < 0 || tile >= tiles.length) tile = 3;
        return tiles[tile][x + y * TILE];
    }

    BufferedImage icon(int id) {
        return icons.computeIfAbsent(id, this::drawIcon);
    }

    private BufferedImage drawIcon(int id) {
        BufferedImage img = new BufferedImage(16, 16, BufferedImage.TYPE_INT_ARGB);
        if (Catalog.isBlock(id) && id != Catalog.TORCH) {
            drawBlockIcon(img, id);
        } else if (id == Catalog.TORCH) {
            sprite(img, TORCH_ART, Map.of('Y', 0xFFFFE36B, 'O', 0xFFE07020, 'S', 0xFF6B3A1F));
        } else if (id == Catalog.STICK) {
            sprite(img, STICK_ART, Map.of('S', 0xFFB8884A));
        } else if (id == Catalog.COAL) {
            sprite(img, COAL_ART, Map.of('C', 0xFF2A2A2A));
        } else if (id == Catalog.IRON || id == Catalog.COPPER_INGOT || id == Catalog.GOLD_INGOT) {
            int face = id == Catalog.IRON ? 0xFFD5DBE2 : id == Catalog.COPPER_INGOT ? 0xFFD4844E : 0xFFF2D15A;
            int edge = id == Catalog.IRON ? 0xFF8D97A3 : id == Catalog.COPPER_INGOT ? 0xFF8A4A28 : 0xFFA88420;
            sprite(img, INGOT_ART, Map.of('I', edge, '+', face));
        } else if (Catalog.isTool(id)) {
            sprite(img, toolArt(id), Map.of('H', toolHead(id), 'S', 0xFF6B3A1F));
        } else {
            for (int y = 2; y < 14; y++) {
                for (int x = 2; x < 14; x++) img.setRGB(x, y, 0xFF666666);
            }
        }
        return img;
    }

    private void drawBlockIcon(BufferedImage img, int id) {
        int topTile = Catalog.tileFor(id, 1);
        int sideTile = Catalog.tileFor(id, 0);
        double[] A = {8, 0.6};
        double[] B = {15.2, 4.3};
        double[] C = {8, 8};
        double[] D = {0.8, 4.3};
        double[] BL = {0.8, 11.5};
        double[] BF = {8, 15.3};
        double[] BR = {15.2, 11.5};
        for (int y = 0; y < 16; y++) {
            for (int x = 0; x < 16; x++) {
                double px = x + 0.5;
                double py = y + 0.5;
                Integer rgb = null;
                double[] topA = bary(px, py, A, B, C);
                double[] topB = bary(px, py, A, C, D);
                if (topA != null) {
                    double uu = topA[0] * 0.5 + topA[1] * 1 + topA[2] * 0.5;
                    double vv = topA[0] * 0 + topA[1] * 0.5 + topA[2] * 1;
                    rgb = shade(samplePaint(topTile, uu, vv), 1);
                } else if (topB != null) {
                    double uu = topB[0] * 0.5 + topB[1] * 0.5 + topB[2] * 0;
                    double vv = topB[0] * 0 + topB[1] * 1 + topB[2] * 0.5;
                    rgb = shade(samplePaint(topTile, uu, vv), 1);
                } else {
                    double[] leftA = bary(px, py, D, C, BF);
                    double[] leftB = bary(px, py, D, BF, BL);
                    double[] rightA = bary(px, py, C, B, BR);
                    double[] rightB = bary(px, py, C, BR, BF);
                    if (leftA != null || leftB != null) {
                        double[] w = leftA != null ? leftA : leftB;
                        double uu = leftA != null ? w[1] + w[2] : w[2];
                        double vv = leftA != null ? w[2] : w[1] + w[2];
                        rgb = shade(samplePaint(sideTile, uu, vv), 0.62);
                    } else if (rightA != null || rightB != null) {
                        double[] w = rightA != null ? rightA : rightB;
                        double uu = rightA != null ? w[1] + w[2] : w[1];
                        double vv = rightA != null ? w[2] : w[1] + w[2];
                        rgb = shade(samplePaint(sideTile, uu, vv), 0.84);
                    }
                }
                if (rgb != null) img.setRGB(x, y, rgb);
            }
        }
    }

    private int samplePaint(int tile, double u, double v) {
        int x = Math.max(0, Math.min(63, (int) (u * 63)));
        int y = Math.max(0, Math.min(63, (int) (v * 63)));
        return Catalog.paint(tile, x, y);
    }

    private static double[] bary(double px, double py, double[] a, double[] b, double[] c) {
        double den = (b[1] - c[1]) * (a[0] - c[0]) + (c[0] - b[0]) * (a[1] - c[1]);
        if (den == 0) return null;
        double u = ((b[1] - c[1]) * (px - c[0]) + (c[0] - b[0]) * (py - c[1])) / den;
        double v = ((c[1] - a[1]) * (px - c[0]) + (a[0] - c[0]) * (py - c[1])) / den;
        double w = 1 - u - v;
        if (u < -0.02 || v < -0.02 || w < -0.02) return null;
        return new double[] {u, v, w};
    }

    private static int shade(int rgb, double mul) {
        int r = Math.max(0, Math.min(255, (int) (((rgb >> 16) & 255) * mul)));
        int g = Math.max(0, Math.min(255, (int) (((rgb >> 8) & 255) * mul)));
        int b = Math.max(0, Math.min(255, (int) ((rgb & 255) * mul)));
        return 0xFF000000 | (r << 16) | (g << 8) | b;
    }

    private static void sprite(BufferedImage img, String[] rows, Map<Character, Integer> map) {
        boolean[][] filled = new boolean[16][16];
        for (int y = 0; y < rows.length; y++) {
            String row = rows[y];
            for (int x = 0; x < row.length() && x < 16; x++) {
                if (map.containsKey(row.charAt(x))) filled[y][x] = true;
            }
        }
        for (int y = 0; y < 16; y++) {
            for (int x = 0; x < 16; x++) {
                if (!filled[y][x]) continue;
                int[][] dirs = {{1, 0}, {-1, 0}, {0, 1}, {0, -1}};
                for (int[] d : dirs) {
                    int nx = x + d[0];
                    int ny = y + d[1];
                    if (nx < 0 || ny < 0 || nx > 15 || ny > 15 || filled[ny][nx]) continue;
                    img.setRGB(nx, ny, 0xFF1A120C);
                }
            }
        }
        for (int y = 0; y < rows.length; y++) {
            String row = rows[y];
            for (int x = 0; x < row.length() && x < 16; x++) {
                Integer color = map.get(row.charAt(x));
                if (color != null) img.setRGB(x, y, color);
            }
        }
    }

    private static int toolHead(int id) {
        if (id == Catalog.AXE || id == Catalog.PICK || id == Catalog.SHOVEL || id == Catalog.HOE) return 0xFFC4A36A;
        if (id == Catalog.STONE_AXE || id == Catalog.STONE_PICK || id == Catalog.STONE_SHOVEL || id == Catalog.STONE_HOE) return 0xFF8E9398;
        return 0xFFD5DBE2;
    }

    private static String[] toolArt(int id) {
        if (id == Catalog.AXE || id == Catalog.STONE_AXE || id == Catalog.IRON_AXE) return AXE_ART;
        if (id == Catalog.SHOVEL || id == Catalog.STONE_SHOVEL || id == Catalog.IRON_SHOVEL) return SHOVEL_ART;
        if (id == Catalog.HOE || id == Catalog.STONE_HOE || id == Catalog.IRON_HOE) return HOE_ART;
        return PICK_ART;
    }

    private static BufferedImage makeStone() {
        BufferedImage img = new BufferedImage(16, 16, BufferedImage.TYPE_INT_RGB);
        for (int y = 0; y < 16; y++) {
            for (int x = 0; x < 16; x++) {
                double n = Catalog.noise(x, y, 11);
                int v = Catalog.clampByte(186 + (n - 0.5) * 34);
                img.setRGB(x, y, 0xFF000000 | (v << 16) | (v << 8) | v);
            }
        }
        return img;
    }

    private static BufferedImage makeDago() {
        BufferedImage img = new BufferedImage(32, 64, BufferedImage.TYPE_INT_ARGB);
        box(img, 8, 2, 16, 6, 0xFF2A2118);
        box(img, 8, 8, 16, 12, 0xFFE0B088);
        box(img, 8, 8, 2, 8, 0xFF2A2118);
        box(img, 22, 8, 2, 8, 0xFF2A2118);
        box(img, 12, 12, 2, 2, 0xFF2A2118);
        box(img, 18, 12, 2, 2, 0xFF2A2118);
        box(img, 14, 16, 4, 1, 0xFFC48868);
        box(img, 4, 22, 6, 14, 0xFF3E6B3A);
        box(img, 22, 22, 6, 14, 0xFF3E6B3A);
        box(img, 10, 22, 12, 16, 0xFF3E6B3A);
        box(img, 10, 22, 12, 2, 0xFF4E7E48);
        box(img, 4, 34, 6, 4, 0xFFE0B088);
        box(img, 22, 34, 6, 4, 0xFFE0B088);
        box(img, 10, 38, 6, 16, 0xFF3A342C);
        box(img, 16, 38, 6, 16, 0xFF2E2923);
        box(img, 10, 52, 6, 8, 0xFF241C16);
        box(img, 16, 52, 6, 8, 0xFF1A1410);
        return img;
    }

    private static void box(BufferedImage img, int x, int y, int w, int h, int color) {
        for (int yy = y; yy < y + h; yy++) {
            for (int xx = x; xx < x + w; xx++) {
                if (xx >= 0 && yy >= 0 && xx < img.getWidth() && yy < img.getHeight()) img.setRGB(xx, yy, color);
            }
        }
    }

    private static BufferedImage makeArrow(boolean lit) {
        BufferedImage img = new BufferedImage(22, 16, BufferedImage.TYPE_INT_ARGB);
        int color = lit ? 0xFFFFFFFF : 0xFF555555;
        box(img, 0, 6, 14, 4, color);
        for (int y = 2; y <= 14; y++) {
            int span = y <= 8 ? y - 2 : 14 - y;
            for (int x = 12; x <= 12 + span + 8 && x < 22; x++) {
                int dist = Math.abs(y - 8);
                if (x >= 12 && x <= 21 - dist) img.setRGB(x, y, color);
            }
        }
        if (!lit) box(img, 0, 6, 14, 1, 0xFF373737);
        return img;
    }

    private static BufferedImage makeFlame() {
        String[] rows = {
            "......YY......",
            ".....YYYY.....",
            "....YYYYYY....",
            "...YYYYYYYY...",
            "...YYYOOYYY...",
            "..YYYOOOOYYY..",
            "..YYOOOOOOYY..",
            ".YYYOO##OOYYY.",
            ".YYOO####OOYY.",
            "..YO######OY..",
            "...O######O...",
            "....######....",
            ".....##..#....",
            "......##......",
        };
        BufferedImage img = new BufferedImage(14, 14, BufferedImage.TYPE_INT_ARGB);
        for (int y = 0; y < rows.length; y++) {
            for (int x = 0; x < rows[y].length(); x++) {
                char c = rows[y].charAt(x);
                int color = c == 'Y' ? 0xFFFFE36B : c == 'O' ? 0xFFF09020 : c == '#' ? 0xFFC04818 : 0;
                if (color != 0) img.setRGB(x, y, color);
            }
        }
        return img;
    }

    private static BufferedImage ghost(String kind) {
        String[] art;
        switch (kind) {
            case "helm":
                art = new String[] {"..######..", ".########.", "##......##", "##......##", ".########.", "..######.."};
                break;
            case "chest":
                art = new String[] {"##......##", "##########", "##########", "##########", "##########", "..######.."};
                break;
            case "legs":
                art = new String[] {"##########", "##......##", "##......##", "##......##", "##......##", "##......##"};
                break;
            default:
                art = new String[] {"##......##", "##......##", "###....###", "###....###"};
                break;
        }
        BufferedImage img = new BufferedImage(16, 16, BufferedImage.TYPE_INT_ARGB);
        int y0 = (16 - art.length) / 2;
        for (int y = 0; y < art.length; y++) {
            int x0 = (16 - art[y].length()) / 2;
            for (int x = 0; x < art[y].length(); x++) {
                if (art[y].charAt(x) == '#') img.setRGB(x0 + x, y0 + y, 0xFF373737);
            }
        }
        return img;
    }

    private static final String[] PICK_ART = {
        "......HHHHHHH...",
        ".....HHHHH.HHH..",
        "....HHH.....HH..",
        "...HHH.......HH.",
        "..HHH........HH.",
        ".HHH..........H.",
        "HHH.............",
        "HH......S.......",
        "H......SS.......",
        "......SS........",
        ".....SS.........",
        "....SS..........",
        "...SS...........",
        "..SS............",
        ".SS.............",
        "SS..............",
    };
    private static final String[] AXE_ART = {
        "......HHHHHH....",
        "....HHHH..HHH...",
        "...HHHH....HH...",
        "..HHHH.....HH...",
        ".HHHH......HH...",
        "HHHH......HH....",
        ".HHH.....SS.....",
        "..HHH...SS......",
        "...H...SS.......",
        "......SS........",
        ".....SS.........",
        "....SS..........",
        "...SS...........",
        "..SS............",
        ".SS.............",
        "SS..............",
    };
    private static final String[] SHOVEL_ART = {
        ".......HHH......",
        "......HHHHH.....",
        ".....HHHHHHH....",
        ".....HHHHHHH....",
        ".....HHH.HHH....",
        "......HHHHH.....",
        ".......HHH......",
        ".......SS.......",
        ".......SS.......",
        ".......SS.......",
        ".......SS.......",
        ".......SS.......",
        ".......SS.......",
        ".......SS.......",
        "................",
        "................",
    };
    private static final String[] HOE_ART = {
        "......HHHHHHH...",
        ".....HHHHHHHH...",
        "....HHH....HH...",
        "...HHH.....H....",
        "..HHH....SS.....",
        ".HHH....SS......",
        "HHH....SS.......",
        "......SS........",
        ".....SS.........",
        "....SS..........",
        "...SS...........",
        "..SS............",
        ".SS.............",
        "SS..............",
        "................",
        "................",
    };
    private static final String[] STICK_ART = {
        ".......SS.......",
        "......SSS.......",
        "......SSS.......",
        ".....SSS........",
        ".....SSS........",
        "....SSS.........",
        "....SSS.........",
        "...SSS..........",
        "...SSS..........",
        "..SSS...........",
        "..SSS...........",
        ".SSS............",
        ".SSS............",
        "SSS.............",
        "................",
        "................",
    };
    private static final String[] COAL_ART = {
        "................",
        "................",
        "......CCCC......",
        "....CCCCCCCC....",
        "...CCCCCCCCCC...",
        "...CCCCCCCCCC...",
        "....CCCCCCCC....",
        ".....CCCCCC.....",
        "......CCCC......",
        "................",
        "................",
        "................",
        "................",
        "................",
        "................",
        "................",
    };
    private static final String[] INGOT_ART = {
        "................",
        "......IIIIII....",
        "....II++++++I...",
        "...II++++++++I..",
        "...II++++++++I..",
        "....II++++++I...",
        "......IIIIII....",
        "................",
        "................",
        "................",
        "................",
        "................",
        "................",
        "................",
        "................",
        "................",
    };
    private static final String[] TORCH_ART = {
        "......YY........",
        ".....YYYY.......",
        "......OO........",
        "......SS........",
        "......SS........",
        ".....SS.........",
        ".....SS.........",
        "....SS..........",
        "....SS..........",
        "...SS...........",
        "...SS...........",
        "..SS............",
        "................",
        "................",
        "................",
        "................",
    };
}
