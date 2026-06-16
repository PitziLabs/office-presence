#!/usr/bin/env bash
# Install the office-presence CLIs onto PATH by symlinking into ~/.local/bin
# (which is already on PATH). Symlinks, so a `git pull` updates them in place.
set -euo pipefail
DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
BIN="${HOME}/.local/bin"
mkdir -p "$BIN"
# Retire the legacy 'kiosk' symlink (the CLI is now 'surface').
[ -L "$BIN/kiosk" ] && rm -f "$BIN/kiosk" || true
for tool in "$DIR"/bin/*; do
  name="$(basename "$tool")"
  ln -sf "$tool" "${BIN}/${name}"
  echo "installed: ${BIN}/${name} -> ${tool}"
done
case ":$PATH:" in
  *":$BIN:"*) ;;
  *) echo "NOTE: $BIN is not on PATH — add it to your shell profile." >&2 ;;
esac

# Symlink any bundled Claude skills into the user skills dir so every local
# Claude session inherits them (same git-pull-updates-in-place trick as bin/).
if [ -d "$DIR/skills" ]; then
  SKILLS="${HOME}/.claude/skills"
  mkdir -p "$SKILLS"
  for skill in "$DIR"/skills/*/; do
    name="$(basename "$skill")"
    ln -sfn "${skill%/}" "${SKILLS}/${name}"
    echo "installed skill: ${SKILLS}/${name} -> ${skill%/}"
  done
fi
