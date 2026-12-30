# Grove Blocks (Java)

Desktop version of Grove Blocks: a first-person 64×64×20 grove with caves, ore, tools, torches, slot inventory, crafting, furnace smelting, and chest storage. The character is The Dago. Drawing is original.

The browser game in `grove-blocks/` is unchanged.

## Requirements

- A JDK 17 or newer (`java` and `javac` on the PATH)
- A desktop display for the windowed game

## Build

```sh
cd grove-blocks-java
./build.sh
```

That writes `grove-blocks.jar`.

## Launch

```sh
cd grove-blocks-java
./run.sh
```

Or:

```sh
java -jar grove-blocks-java/grove-blocks.jar
```

On a Mac, DagoDesk’s Games rail launches this jar when a JDK and the built game are present.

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
- Double-tap Shift to fly. Space rises, Shift descends
- Mouse look after Play. Esc frees the mouse
- Left click breaks. Right click places, or opens a furnace, chest, or bench
- Hold Shift and right click to place against those stations
- 1–9 or the scroll wheel pick a hotbar slot
- E opens The Dago’s inventory
- F places the held block

Saves go to `~/.grove-blocks/grove-blocks-java.txt`.
