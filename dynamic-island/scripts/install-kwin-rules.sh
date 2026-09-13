#!/usr/bin/env bash
# Merge Dynamic Island workspace rules into ~/.config/kwinrulesrc
set -euo pipefail

RULES_SRC="$(cd "$(dirname "$0")" && pwd)/kwin-desktop-rules.conf"
DEST="${XDG_CONFIG_HOME:-$HOME/.config}/kwinrulesrc"
MARKER="DynamicIsland Chrome"

if [[ ! -f "$RULES_SRC" ]]; then
  echo "Missing $RULES_SRC"
  exit 1
fi

mkdir -p "$(dirname "$DEST")"
touch "$DEST"

# Backup
cp -a "$DEST" "${DEST}.bak.$(date +%Y%m%d%H%M%S)" 2>/dev/null || true

# Remove previous Dynamic Island rule blocks (between [DynamicIsland ...] and next [ or EOF)
python3 - <<'PY' "$DEST" "$RULES_SRC"
import sys, re
dest, src = sys.argv[1], sys.argv[2]
text = open(dest).read()
# strip old DI groups
text = re.sub(
    r"\n?\[DynamicIsland[^\]]*\][^\[]*",
    "\n",
    text,
    flags=re.M,
)
# ensure trailing newline
if text and not text.endswith("\n"):
    text += "\n"
rules = open(src).read()
# drop comment-only lines at top of rules for cleaner merge (keep sections)
body = "\n".join(
    ln for ln in rules.splitlines()
    if not ln.strip().startswith("#") and ln.strip() != ""
)
text = text.rstrip() + "\n\n" + body + "\n"
open(dest, "w").write(text)
print("Wrote", dest)
PY

# Rebuild rule count if [General] count exists — KWin often ignores count and scans groups
if grep -q '^\[General\]' "$DEST" 2>/dev/null; then
  # optional: leave General alone; KWin 5/6 discovers [sections]
  true
fi

# Reload KWin rules
if command -v qdbus6 >/dev/null 2>&1; then
  qdbus6 org.kde.KWin /KWin reconfigure 2>/dev/null || true
elif command -v qdbus >/dev/null 2>&1; then
  qdbus org.kde.KWin /KWin reconfigure 2>/dev/null || true
fi

echo "KWin rules installed."
echo "  Chrome / Chromium → Desktop 1"
echo "  Spotify           → Desktop 2"
echo "  Viber             → Desktop 3"
echo "  Zoom              → Desktop 4"
echo "  Thunar            → Desktop 5"
echo ""
echo "Check: System Settings → Window Management → Window Rules"
echo "Need ≥5 virtual desktops. Re-login if a rule does not apply."
