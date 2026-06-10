#!/usr/bin/env bash
# Install the office-presence CLIs onto PATH by symlinking into ~/.local/bin
# (which is already on PATH). Symlinks, so a `git pull` updates them in place.
set -euo pipefail
DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
BIN="${HOME}/.local/bin"
mkdir -p "$BIN"
for tool in "$DIR"/bin/*; do
  name="$(basename "$tool")"
  ln -sf "$tool" "${BIN}/${name}"
  echo "installed: ${BIN}/${name} -> ${tool}"
done
case ":$PATH:" in
  *":$BIN:"*) ;;
  *) echo "NOTE: $BIN is not on PATH — add it to your shell profile." >&2 ;;
esac
