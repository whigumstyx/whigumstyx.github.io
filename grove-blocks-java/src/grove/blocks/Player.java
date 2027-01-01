package grove.blocks;

final class Player {
    static final double RADIUS = 0.28;
    static final double HEIGHT = 1.72;
    static final double EYE = 1.56;
    static final double GRAVITY = 28;
    static final double JUMP = 8.4;
    static final double WALK = 4.6;
    static final double RUN = 7.3;
    static final double FLY = 8.2;
    static final double FLY_UP = 7.2;
    static final double REACH = 8;

    double x = World.SX / 2.0 + 0.5;
    double y = 8;
    double z = World.SZ / 2.0 + 0.5;
    double vy;
    double yaw;
    double pitch = -0.42;
    boolean grounded;

    boolean overlaps(World world) {
        double minX = x - RADIUS;
        double maxX = x + RADIUS;
        double minY = y;
        double maxY = y + HEIGHT;
        double minZ = z - RADIUS;
        double maxZ = z + RADIUS;
        int x0 = (int) Math.floor(minX);
        int x1 = (int) Math.floor(maxX - 1e-4);
        int y0 = (int) Math.floor(minY);
        int y1 = (int) Math.floor(maxY - 1e-4);
        int z0 = (int) Math.floor(minZ);
        int z1 = (int) Math.floor(maxZ - 1e-4);
        for (int yy = y0; yy <= y1; yy++) {
            for (int zz = z0; zz <= z1; zz++) {
                for (int xx = x0; xx <= x1; xx++) {
                    if (world.blocksFeet(xx, yy, zz)) return true;
                }
            }
        }
        return false;
    }

    boolean intersects(int bx, int by, int bz) {
        return x + RADIUS > bx && x - RADIUS < bx + 1 && y + HEIGHT > by && y < by + 1 && z + RADIUS > bz && z - RADIUS < bz + 1;
    }

    void snapDown(World world, double dist) {
        double start = y;
        y = start - dist;
        if (!overlaps(world)) {
            y = start;
            return;
        }
        double lo = y;
        double hi = start;
        for (int i = 0; i < 12; i++) {
            double mid = (lo + hi) * 0.5;
            y = mid;
            if (overlaps(world)) lo = mid;
            else hi = mid;
        }
        y = hi;
    }

    boolean stepAxis(World world, char axis, double amount) {
        if (amount == 0) return false;
        double sign = Math.signum(amount);
        double left = Math.abs(amount);
        boolean hit = false;
        while (left > 1e-6) {
            double step = Math.min(0.2, left);
            double before = axis == 'x' ? x : axis == 'y' ? y : z;
            setAxis(axis, before + sign * step);
            if (!overlaps(world)) {
                left -= step;
                continue;
            }
            if (axis != 'y' && grounded) {
                double y0 = y;
                y = y0 + 1;
                if (!overlaps(world)) {
                    left -= step;
                    continue;
                }
                y = y0;
            }
            double lo = before;
            double hi = before + sign * step;
            for (int i = 0; i < 12; i++) {
                double mid = (lo + hi) * 0.5;
                setAxis(axis, mid);
                if (overlaps(world)) hi = mid;
                else lo = mid;
            }
            setAxis(axis, lo);
            hit = true;
            break;
        }
        return hit;
    }

    private void setAxis(char axis, double value) {
        if (axis == 'x') x = value;
        else if (axis == 'y') y = value;
        else z = value;
    }

    double[] lookDirection() {
        double cp = Math.cos(pitch);
        double sp = Math.sin(pitch);
        return new double[] {-Math.sin(yaw) * cp, sp, -Math.cos(yaw) * cp};
    }

    void rescue(World world) {
        int guard = 0;
        while (overlaps(world) && guard++ < World.SY) y += 1;
    }
}
