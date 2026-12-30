#!/bin/bash
# Puts a Python and an ffmpeg the sandboxed app can launch inside DagoDesk.app.
# The official yt-dlp macOS binary cannot start in the App Sandbox, so page links
# run the official yt-dlp zipimport with this Python. Neither binary is stored in git.
set -euo pipefail

RES="${TARGET_BUILD_DIR}/${UNLOCALIZED_RESOURCES_FOLDER_PATH}"
CACHE="${HOME}/Library/Caches/DagoDeskDownloadRuntime"
mkdir -p "$CACHE" "$RES"

ARCH="${CURRENT_ARCH:-}"
if [[ -z "$ARCH" || "$ARCH" == "undefined_arch" ]]; then
  ARCH="$(uname -m)"
fi
case "$ARCH" in
  arm64) PYARCH="aarch64"; FFARCH="arm64" ;;
  x86_64) PYARCH="x86_64"; FFARCH="amd64" ;;
  *) echo "Unsupported architecture: $ARCH" >&2; exit 1 ;;
esac

PY_TAG="20261215"
PY_VER="3.12.16"
PY_NAME="cpython-${PY_VER}+${PY_TAG}-${PYARCH}-apple-darwin-install_only_stripped.tar.gz"
PY_URL="https://github.com/astral-sh/python-build-standalone/releases/download/${PY_TAG}/${PY_NAME}"
PY_DEST="$RES/DagoDeskPython"

if [[ ! -x "$PY_DEST/bin/python3" ]]; then
  echo "Embedding Python ${PY_VER} for page-link downloads"
  if [[ ! -f "$CACHE/$PY_NAME" ]]; then
    curl -fL --retry 3 -o "$CACHE/$PY_NAME.partial" "$PY_URL"
    mv "$CACHE/$PY_NAME.partial" "$CACHE/$PY_NAME"
  fi
  rm -rf "$CACHE/python-${PYARCH}" "$PY_DEST"
  mkdir -p "$CACHE/python-${PYARCH}"
  tar -xzf "$CACHE/$PY_NAME" -C "$CACHE/python-${PYARCH}"
  mv "$CACHE/python-${PYARCH}/python" "$PY_DEST"
fi

FF_DIR="$RES/DagoDeskFFmpeg"
FF_DEST="$FF_DIR/ffmpeg"
if [[ ! -x "$FF_DEST" ]]; then
  echo "Embedding ffmpeg for page-link downloads"
  FF_ZIP="$CACHE/ffmpeg-${FFARCH}.zip"
  if [[ ! -f "$FF_ZIP" ]]; then
    curl -fL --retry 3 -o "$FF_ZIP.partial" "https://ffmpeg.martin-riedl.de/redirect/latest/macos/${FFARCH}/release/ffmpeg.zip"
    mv "$FF_ZIP.partial" "$FF_ZIP"
  fi
  rm -rf "$CACHE/ffmpeg-${FFARCH}"
  mkdir -p "$CACHE/ffmpeg-${FFARCH}" "$FF_DIR"
  unzip -o -q "$FF_ZIP" -d "$CACHE/ffmpeg-${FFARCH}"
  FF_BIN="$(find "$CACHE/ffmpeg-${FFARCH}" -type f -name ffmpeg | head -n 1)"
  if [[ -z "$FF_BIN" ]]; then
    echo "The ffmpeg download did not contain ffmpeg." >&2
    exit 1
  fi
  cp "$FF_BIN" "$FF_DEST"
  chmod 755 "$FF_DEST"
fi

sign_macho() {
  local path="$1"
  if file "$path" | grep -q "Mach-O"; then
    codesign --force --sign - --timestamp=none "$path" >/dev/null
  fi
}

sign_macho "$PY_DEST/bin/python3"
sign_macho "$PY_DEST/bin/python${PY_VER%.*}"
sign_macho "$FF_DEST"
while IFS= read -r macho; do
  sign_macho "$macho"
done < <(find "$PY_DEST" -type f \( -name "*.so" -o -name "*.dylib" -o -perm -111 \))

"$PY_DEST/bin/python3" -c "import sys; assert sys.version_info >= (3, 11)"
"$FF_DEST" -version >/dev/null
