#!/usr/bin/env bash
# whisk installer, downloads whisk.sh into ~/.local/bin and makes it executable.
# Usage: curl -fsSL https://raw.githubusercontent.com/vishwaksena-dingari/whisk/main/install.sh | bash
set -euo pipefail

REPO_RAW="https://raw.githubusercontent.com/vishwaksena-dingari/whisk/main/whisk.sh"
DEST_DIR="${HOME}/.local/bin"
DEST="${DEST_DIR}/whisk"

if [[ "$(uname)" != "Darwin" ]]; then
  echo "whisk is macOS-only. Aborting." >&2
  exit 1
fi

mkdir -p "$DEST_DIR"
echo "Downloading whisk → $DEST"
curl -fsSL "$REPO_RAW" -o "$DEST"
chmod +x "$DEST"

echo "✅ Installed. Make sure ~/.local/bin is on your PATH, then run:"
echo "     whisk --report      # see what's eating your disk (deletes nothing)"
echo "     whisk               # preview the safe cleanup"
echo "     whisk --apply       # actually reclaim space"
echo "     whisk --uninstall   # remove whisk's logs + script (keeps your ignore list; --purge removes that too)"
