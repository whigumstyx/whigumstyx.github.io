package grove.blocks;

import java.nio.file.Path;

public final class GroveBlocks {
    public static void main(String[] args) throws Exception {
        boolean smoke = false;
        boolean headless = false;
        Path shot = null;
        for (int i = 0; i < args.length; i++) {
            if ("--smoke".equals(args[i]) || "--headless".equals(args[i])) {
                smoke = true;
                headless = true;
            } else if ("--screenshot".equals(args[i]) && i + 1 < args.length) {
                shot = Path.of(args[++i]);
                headless = true;
            }
        }
        if (headless) {
            System.setProperty("java.awt.headless", "true");
            Game game = new Game();
            game.boot();
            if (smoke) {
                int code = game.smoke();
                if (code != 0) System.exit(code);
            }
            if (shot != null) {
                game.playing = true;
                javax.imageio.ImageIO.write(game.renderOffscreen(960, 540), "png", shot.toFile());
            }
            return;
        }
        Game.launchWindow();
    }
}
