# Grove Blocks (Java)

Desktop version of Grove Blocks: a first-person 64×64×20 grove with caves, ore, tools, torches, slot inventory, crafting, furnace smelting, and chest storage. The character is The Dago. Drawing is original.

The browser game in `grove-blocks/` is unchanged. The page in `grove-blocks-java/web/` is a TeaVM build of these Java sources, not that Three.js page.

## Requirements

- A JDK 17 or newer (`java` and `javac` on the PATH)
- A desktop display for the windowed game
- Maven, only when rebuilding the browser page (`./build-web.sh`)

## Build

```sh
cd grove-blocks-java
./build.sh
```

That writes `grove-blocks.jar`.

## Browser build

```sh
cd grove-blocks-java
./build-web.sh
```

That compiles the shared Java game sources to `grove-blocks-java/web/classes.js`. Serve that folder over HTTP and open `index.html`. The DagoDesk web viewer should load:

`grove-blocks-java/web/index.html`

## Launch

```sh
cd grove-blocks-java
./run.sh
```

Or:

```sh
java -jar grove-blocks-java/grove-blocks.jar
```

## Headless check

This paints the world, hotbar, inventory, chest, furnace, and bench without opening a window:

```sh
cd grove-blocks-java
./build.sh
java -jar grove-blocks.jar --smoke
```

Screenshots land in `grove-blocks-java/smoke-out/`.

## Controls

- WASD move, Shift run, Space jump
- Double-tap Shift to fly. Space rises, Shift descends. Double-tap Shift again to stop flying and fall back to the ground
- Mouse look after Play. Esc frees the mouse
- Left click breaks the targeted block. Dragging or swiping looks around and does not break blocks. Right click places, or opens a furnace, chest, or bench
- Hold Shift and right click to place against those stations
- 1–9 or the scroll wheel pick a hotbar slot
- E opens The Dago’s inventory
- F places the held block

Desktop saves go to `~/.grove-blocks/grove-blocks-java.txt`. The browser build keeps the same save text in `localStorage` under `grove-blocks-java`.
