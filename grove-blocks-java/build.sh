#!/bin/sh
set -eu
cd "$(dirname "$0")"
mkdir -p out
find src -name '*.java' > out/sources.txt
javac --release 17 -d out @out/sources.txt
jar cfe grove-blocks.jar grove.blocks.GroveBlocks -C out .
echo "Built grove-blocks.jar"
