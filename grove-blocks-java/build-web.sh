#!/bin/sh
set -eu
cd "$(dirname "$0")"
# Compile the shared Java game sources, plus the browser entry, to web/classes.js.
# Desktop Game.java, AwtCanvas.java, and GroveBlocks.java stay out of this build.
mkdir -p web-build/src/grove/blocks
cp src/grove/blocks/Catalog.java src/grove/blocks/World.java src/grove/blocks/Player.java \
  src/grove/blocks/Inventory.java src/grove/blocks/Stack.java src/grove/blocks/Station.java \
  src/grove/blocks/Sprite.java src/grove/blocks/Textures.java src/grove/blocks/Renderer.java \
  src/grove/blocks/PixelCanvas.java src/grove/blocks/Gui.java src/grove/blocks/GameCore.java \
  web-build/src/grove/blocks/
cp src-web/grove/blocks/SoftCanvas.java src-web/grove/blocks/WebGrove.java web-build/src/grove/blocks/
mvn -f web-build/pom.xml -q package
echo "Built web/classes.js from the Java Grove Blocks sources"
