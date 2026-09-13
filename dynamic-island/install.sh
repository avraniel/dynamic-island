#!/bin/bash
# ============================================================
# Dynamic Island (Quickshell) — full installer
# Installs shell.qml, widgets/, scripts/, rofi + KDE + GTK theme
# generators, and optionally a systemd --user autostart unit.
# ============================================================
set -euo pipefail

GREEN='\033[0;32m'; YELLOW='\033[1;33m'; RED='\033[0;31m'; NC='\033[0m'

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
QS_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/quickshell/dynamic-island"
DI_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/dynamic-island"
ROFI_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/rofi"

echo -e "${GREEN}=== Dynamic Island (Quickshell) Setup ===${NC}"
echo -e "Source: ${SCRIPT_DIR}"
echo ""

# ---- 1. Dependencies ----
echo -e "${YELLOW}→ Checking dependencies...${NC}"

have() { command -v "$1" >/dev/null 2>&1; }

REQUIRED_OK=1
MISSING_REQ=()
MISSING_OPT=()

check_req() {
  local bin="$1" pkg="${2:-$1}"
  if have "$bin"; then
    echo -e "  ${GREEN}✓${NC} $bin  ($(command -v "$bin"))"
  else
    MISSING_REQ+=("$pkg")
    REQUIRED_OK=0
    echo -e "  ${RED}✗${NC} $bin  (required — package: $pkg)"
  fi
}

check_opt() {
  local bin="$1" pkg="${2:-$1}" note="${3:-}"
  if have "$bin"; then
    echo -e "  ${GREEN}✓${NC} $bin  ($(command -v "$bin"))"
  else
    MISSING_OPT+=("$pkg")
    if [ -n "$note" ]; then
      echo -e "  ${YELLOW}○${NC} $bin  (optional — $note)"
    else
      echo -e "  ${YELLOW}○${NC} $bin  (optional)"
    fi
  fi
}

echo -e "${YELLOW}Required for the pill:${NC}"
check_req quickshell "quickshell / quickshell-git"
check_req python3    "python"
check_req jq         "jq"
check_req bash       "bash"

echo ""
echo -e "${YELLOW}Core features (strongly recommended):${NC}"
check_opt variety        "variety"                    "wallpaper carousel + preview"
check_opt wal            "python-pywal16"             "live theme from wallpaper"
check_opt pactl          "pipewire-pulse / pulseaudio" "volume"
check_opt wpctl          "wireplumber"                "volume fallback"
check_opt pamixer        "pamixer"                    "volume fallback"
check_opt brightnessctl  "brightnessctl"              "brightness slider"
check_opt rofi           "rofi"                       "launcher + wifi picker"
check_opt curl           "curl"                       "weather location"

echo ""
echo -e "${YELLOW}Status / tray extras:${NC}"
check_opt nmcli          "networkmanager"             "Wi-Fi list/toggle"
check_opt bluetoothctl   "bluez"                      "Bluetooth toggle"
check_opt pavucontrol    "pavucontrol"                "audio mixer UI"
check_opt upower         "upower"                     "battery %"

echo ""
echo -e "${YELLOW}Compositor helpers:${NC}"
check_opt qdbus6         "qt6-tools"                  "Plasma workspace switch"
check_opt qdbus          "qt5-tools"                  "Plasma fallback"
check_opt hyprctl        "hyprland"                   "Hyprland backend"
check_opt niri           "niri"                       "niri backend"
check_opt kdotool        "kdotool"                    "active window title (Plasma)"

echo ""
echo -e "${YELLOW}Nice-to-have:${NC}"
check_opt notify-send    "libnotify"                  "fallback notifications"
check_opt spectacle      "spectacle"                  "screenshot (Plasma)"
check_opt grim           "grim"                       "screenshot (Hyprland)"
check_opt playerctl      "playerctl"                  "media fallback"

# Machine-readable deps report
mkdir -p "$DI_DIR"
python3 - "$DI_DIR/deps.json" <<'PY'
import json, shutil, sys
out = sys.argv[1]

def w(n):
    return shutil.which(n) is not None

report = {
    "version": 1,
    "variety": w("variety"),
    "quickshell": w("quickshell"),
    "wal": w("wal"),
    "rofi": w("rofi"),
    "pactl": w("pactl"),
    "wpctl": w("wpctl"),
    "pamixer": w("pamixer"),
    "brightnessctl": w("brightnessctl"),
    "nmcli": w("nmcli"),
    "bluetoothctl": w("bluetoothctl"),
    "jq": w("jq"),
    "python3": w("python3"),
    "curl": w("curl"),
    "pavucontrol": w("pavucontrol"),
    "hyprctl": w("hyprctl"),
    "niri": w("niri"),
}
with open(out, "w") as f:
    json.dump(report, f, indent=2)
    f.write("\n")
print(f"  deps report → {out}")
PY

echo ""
if [ "$REQUIRED_OK" -ne 1 ]; then
  echo -e "${RED}Missing required: ${MISSING_REQ[*]}${NC}"
  if have pacman; then
    echo -e "${YELLOW}Arch example:${NC}"
    echo "  paru -S quickshell-git python-pywal16"
    echo "  sudo pacman -S variety curl brightnessctl pavucontrol rofi jq python networkmanager bluez"
  elif have apt-get; then
    echo "  sudo apt install variety curl brightnessctl pavucontrol rofi jq python3 network-manager bluez"
  fi
  if ! have quickshell; then
    echo -e "${RED}quickshell is required — install it, then re-run.${NC}"
    exit 1
  fi
else
  echo -e "${GREEN}✓ Required tools OK${NC}"
fi

if [ ${#MISSING_OPT[@]} -ne 0 ]; then
  echo -e "${YELLOW}Optional missing (${#MISSING_OPT[@]}): ${MISSING_OPT[*]}${NC}"
  echo -e "${YELLOW}  Pill still runs; some features will be limited.${NC}"
fi

# Explicit Variety status (wallpaper pipeline)
echo ""
if have variety; then
  echo -e "${GREEN}✓ Variety installed — wallpaper carousel + preview enabled${NC}"
else
  echo -e "${YELLOW}○ Variety NOT installed${NC}"
  echo -e "${YELLOW}  Wallpaper carousel / island preview / set-wallpaper need Variety.${NC}"
  if have pacman; then
    echo -e "${YELLOW}  Install:  sudo pacman -S variety${NC}"
  elif have apt-get; then
    echo -e "${YELLOW}  Install:  sudo apt install variety${NC}"
  else
    echo -e "${YELLOW}  Install package: variety${NC}"
  fi
fi
echo ""

# ---- 2. Quickshell config (shell + widgets + scripts) ----
echo -e "${YELLOW}→ Installing Quickshell config → ${QS_DIR}${NC}"
mkdir -p "$QS_DIR/widgets" "$QS_DIR/scripts"

cp -f "$SCRIPT_DIR/shell.qml" "$QS_DIR/shell.qml"
cp -f "$SCRIPT_DIR/widgets/"*.qml "$QS_DIR/widgets/" 2>/dev/null || true
cp -f "$SCRIPT_DIR/widgets/README.md" "$QS_DIR/widgets/" 2>/dev/null || true
cp -f "$SCRIPT_DIR/scripts/"* "$QS_DIR/scripts/" 2>/dev/null || true

chmod +x "$QS_DIR/scripts/"*.sh 2>/dev/null || true
chmod +x "$QS_DIR/scripts/rofi-wifi" 2>/dev/null || true
chmod +x "$QS_DIR/scripts/island-notif-watch.py" 2>/dev/null || true

echo -e "${GREEN}✓ shell.qml + widgets/ + scripts/ installed.${NC}"

# Verify critical layout
if [ ! -f "$QS_DIR/shell.qml" ]; then
    echo -e "${RED}shell.qml missing after copy — abort.${NC}"
    exit 1
fi
if [ ! -f "$QS_DIR/widgets/VolumeOsd.qml" ] || [ ! -f "$QS_DIR/widgets/AppDock.qml" ]; then
    echo -e "${YELLOW}⚠ widgets incomplete — volume OSD / dock may fail to load.${NC}"
fi

# ---- 3. Rofi theme ----
if command -v rofi >/dev/null 2>&1; then
    echo -e "${YELLOW}→ Installing rofi theme → ${ROFI_DIR}${NC}"
    mkdir -p "$ROFI_DIR"
    if [ -f "$SCRIPT_DIR/scripts/dynamic-island.rasi" ]; then
        cp -f "$SCRIPT_DIR/scripts/dynamic-island.rasi" "$ROFI_DIR/dynamic-island.rasi"
    fi
    if [ -f "$SCRIPT_DIR/scripts/generate-rofi-theme.sh" ]; then
        cp -f "$SCRIPT_DIR/scripts/generate-rofi-theme.sh" "$ROFI_DIR/generate-rofi-theme.sh"
        chmod +x "$ROFI_DIR/generate-rofi-theme.sh"
    fi
    if command -v jq >/dev/null 2>&1 && [ -f "$HOME/.cache/wal/colors.json" ] && [ -x "$ROFI_DIR/generate-rofi-theme.sh" ]; then
        "$ROFI_DIR/generate-rofi-theme.sh" && echo -e "${GREEN}✓ rofi colors generated.${NC}" || true
    else
        echo -e "${GREEN}✓ rofi theme files installed (colors on first wal run).${NC}"
    fi
else
    echo -e "${YELLOW}→ rofi not installed — skipping rofi theme.${NC}"
fi

# ---- 4. KDE + GTK theme generators ----

# ---- Detect apps for shortcuts (clean install / portable) ----
echo -e "${YELLOW}→ Detecting installed apps...${NC}"
mkdir -p "$DI_DIR"
if [ -f "$SCRIPT_DIR/scripts/detect-apps.sh" ]; then
  install -m 755 "$SCRIPT_DIR/scripts/detect-apps.sh" "$DI_DIR/detect-apps.sh"
fi
if [ -x "$DI_DIR/detect-apps.sh" ]; then
    "$DI_DIR/detect-apps.sh" || true
elif [ -x "$SCRIPT_DIR/scripts/detect-apps.sh" ]; then
    cp -f "$SCRIPT_DIR/scripts/detect-apps.sh" "$DI_DIR/"
    chmod +x "$DI_DIR/detect-apps.sh"
    "$DI_DIR/detect-apps.sh" || true
else
    echo -e "${YELLOW}↷ detect-apps.sh not found — using shell.qml defaults.${NC}"
fi
echo ""
echo -e "${YELLOW}→ Installing theme generators → ${DI_DIR}${NC}"
mkdir -p "$DI_DIR"
for f in generate-kde-colorscheme.sh generate-gtk-theme.sh; do
    if [ -f "$SCRIPT_DIR/scripts/$f" ]; then
        cp -f "$SCRIPT_DIR/scripts/$f" "$DI_DIR/$f"
        chmod +x "$DI_DIR/$f"
    fi
done

if command -v jq >/dev/null 2>&1 && [ -f "$HOME/.cache/wal/colors.json" ]; then
    [ -x "$DI_DIR/generate-kde-colorscheme.sh" ] && \
        "$DI_DIR/generate-kde-colorscheme.sh" && echo -e "${GREEN}✓ KDE scheme applied.${NC}" || true
    # GTK theme generation disabled (keep existing Thunar/GTK look)
    echo -e "${YELLOW}↷ GTK theme generator skipped (Thunar colors unchanged).${NC}"
else
    echo -e "${GREEN}✓ Theme scripts installed (run after first wal).${NC}"
fi

# ---- 5. Seed pywal if possible ----
if command -v wal >/dev/null 2>&1; then
    WP=""
    if command -v variety >/dev/null 2>&1; then
        WP=$(variety --get-wallpaper 2>/dev/null | head -1 | tr -d '\r' || true)
    fi
    [ -z "$WP" ] && [ -f "$HOME/.config/variety/wallpaper.jpg" ] && WP="$HOME/.config/variety/wallpaper.jpg"
    if [ -n "$WP" ] && [ -f "$WP" ]; then
        echo -e "${YELLOW}→ Seeding pywal from: $WP${NC}"
        wal -i "$WP" -n -q || true
        echo -e "${GREEN}✓ Theme seeded.${NC}"
    fi
fi

# ---- 6. Variety — never spawn Preferences from installer ----
# Island will NOT start Variety on boot (that was opening Preferences).
# Autostart is fixed to a plain `variety` desktop entry.
if [ -f "$SCRIPT_DIR/scripts/fix-variety-autostart.sh" ]; then
    install -m 755 "$SCRIPT_DIR/scripts/fix-variety-autostart.sh"         "${XDG_CONFIG_HOME:-$HOME/.config}/dynamic-island/fix-variety-autostart.sh"
    bash "${XDG_CONFIG_HOME:-$HOME/.config}/dynamic-island/fix-variety-autostart.sh" || true
elif [ -f "$QS_DIR/scripts/fix-variety-autostart.sh" ]; then
    bash "$QS_DIR/scripts/fix-variety-autostart.sh" || true
else
    echo -e "${YELLOW}↷ fix-variety-autostart.sh not found — skip${NC}"
fi
echo -e "${YELLOW}  Tip: start Variety once from the app menu (not --preferences), then reboot.${NC}"

# ---- 7. Notifications (this machine must give the bus to Quickshell) ----
echo ""
echo -e "${YELLOW}→ Notifications (do this on EACH PC — Plasma often still owns the bus):${NC}"
echo "    1) Right-click Plasma panel → Edit → remove/hide System Tray"
echo "       OR System Tray settings → Entries → Notifications → Disabled"
echo "    2) System Settings → Notifications → turn off application popups if present"
echo "    3) Restart: killall quickshell; quickshell -c dynamic-island &"
echo "    4) Check owner:  busctl --user status org.freedesktop.Notifications | head -5"
echo "       Wanted: quickshell    Avoid: plasmashell"
echo "    Helper:  $QS_DIR/scripts/island-notifications-enable.sh enable"
echo "    Fallback if you must keep Plasma tray: island-notif-watch.py"
echo ""
echo ""

# ---- 8. Stop any old instance and optional autostart ----
if pgrep -f "quickshell -c dynamic-island" >/dev/null 2>&1; then
    echo -e "${YELLOW}→ Stopping existing dynamic-island instance...${NC}"
    pkill -f "quickshell -c dynamic-island" 2>/dev/null || true
    sleep 0.5
fi

read -rp "$(echo -e "${YELLOW}Set up systemd --user autostart? [y/N] ${NC}")" AUTOSTART || AUTOSTART=n
if [[ "${AUTOSTART}" =~ ^[Yy]$ ]]; then
    UNIT_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
    mkdir -p "$UNIT_DIR"
    QS_BIN="$(command -v quickshell)"
    cat > "$UNIT_DIR/dynamic-island.service" << EOF
[Unit]
Description=Quickshell Dynamic Island
PartOf=graphical-session.target
After=graphical-session.target

[Service]
ExecStart=${QS_BIN} -c dynamic-island
Restart=on-failure
RestartSec=2

[Install]
WantedBy=graphical-session.target
EOF
    systemctl --user daemon-reload
    systemctl --user enable --now dynamic-island.service
    echo -e "${GREEN}✓ systemd user unit enabled and started.${NC}"
else
    echo -e "${YELLOW}→ Launch manually:${NC}"
    echo "    quickshell -c dynamic-island &"
fi

echo ""
echo -e "${GREEN}=== Install complete ===${NC}"
echo "Config tree:"
echo "  $QS_DIR/shell.qml"
echo "  $QS_DIR/widgets/{VolumeOsd,AppDock}.qml"
echo "  $QS_DIR/scripts/..."
echo "  $DI_DIR/generate-{kde,gtk}-*.sh"
echo "  $ROFI_DIR/dynamic-island.rasi"
echo ""
echo "If pills are missing, check:"
echo "  ls -la $QS_DIR/shell.qml $QS_DIR/widgets/"
echo "  quickshell -c dynamic-island   # watch terminal for QML errors"
echo ""
