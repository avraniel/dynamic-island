#!/usr/bin/env bash
# Stop Variety Preferences from opening on every login / reboot.
#
# Common causes:
#   1) Something runs `variety` or `variety --get-wallpaper` while the daemon
#      is not up — Variety starts and opens Preferences (esp. on Wayland).
#   2) Autostart desktop file uses a bad Exec line.
#   3) Duplicate autostart entries.
#
# The Dynamic Island no longer starts Variety itself on boot; it only talks to
# an already-running daemon (or reads last-wallpaper / history files).
set -euo pipefail

GREEN='\033[0;32m'; YELLOW='\033[1;33m'; NC='\033[0m'
AUTO="${XDG_CONFIG_HOME:-$HOME/.config}/autostart"
mkdir -p "$AUTO"

echo -e "${YELLOW}→ Fixing Variety autostart…${NC}"

# Preferred silent-ish autostart (daemon only; no --preferences)
cat > "$AUTO/variety.desktop" << 'EOF'
[Desktop Entry]
Type=Application
Name=Variety
Comment=Wallpaper changer (background only — no Preferences window)
Exec=variety
Terminal=false
Icon=variety
StartupNotify=false
X-GNOME-Autostart-enabled=true
X-KDE-autostart-after=panel
OnlyShowIn=KDE;GNOME;XFCE;LXQt;Hyprland;niri;
EOF

echo -e "${GREEN}✓ Wrote $AUTO/variety.desktop${NC}"

# Remove duplicate / preferences-forcing entries if present
for f in "$AUTO"/variety*.desktop "$HOME/.config/autostart/variety-indicator.desktop"; do
  [ -f "$f" ] || continue
  base=$(basename "$f")
  if [ "$base" = "variety.desktop" ]; then
    continue
  fi
  if grep -qi 'preferences\|--preferences' "$f" 2>/dev/null; then
    echo -e "${YELLOW}  Disabling $f (contained preferences)${NC}"
    mv -f "$f" "$f.disabled-by-dynamic-island" 2>/dev/null || true
  fi
done

# System-wide copy can also autostart — user override already written above
if [ -f /etc/xdg/autostart/variety.desktop ]; then
  echo -e "${YELLOW}  Note: system autostart exists at /etc/xdg/autostart/variety.desktop${NC}"
  echo -e "${YELLOW}  Your user file overrides it for this account.${NC}"
fi

# If Variety is running with a prefs window open, leave daemon but tip user
if pgrep -x variety >/dev/null 2>&1; then
  echo -e "${GREEN}✓ Variety daemon is already running${NC}"
  if command -v wmctrl >/dev/null 2>&1; then
    wmctrl -c "Variety Preferences" 2>/dev/null || true
    wmctrl -c "Preferences" 2>/dev/null || true
  fi
else
  echo -e "${YELLOW}  Variety not running yet — will start at next login via autostart${NC}"
  echo -e "${YELLOW}  Or start once:  variety &${NC}"
  echo -e "${YELLOW}  (Do not use: variety --preferences in autostart)${NC}"
fi

echo ""
echo "Checklist if Preferences still opens after reboot:"
echo "  1) System Settings → Autostart — only one Variety entry, Exec=variety"
echo "  2) No script/cron calling: variety --preferences"
echo "  3) Island updated so --get-wallpaper runs only if variety is already up"
echo "  4) Log out / in (or reboot) once after this fix"
echo ""
echo -e "${GREEN}Done.${NC}"
