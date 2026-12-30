#!/bin/sh
set -eu
cd "$(dirname "$0")"
if [ ! -f grove-blocks.jar ]; then
  ./build.sh
fi
exec java -jar grove-blocks.jar "$@"
