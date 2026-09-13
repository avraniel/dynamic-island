#!/bin/bash
# ============================================================
# Regenerates a KDE Plasma color scheme from pywal16 — always DARK.
# Even if wal extracts a light palette from a bright wallpaper, we
# clamp backgrounds to a dark range so Dolphin / Plasma stay dark.
# ============================================================
set -euo pipefail

COLORS_JSON="$HOME/.cache/wal/colors.json"
SCHEME_NAME="DynamicIsland"
SCHEME_DIR="$HOME/.local/share/color-schemes"
OUT="$SCHEME_DIR/${SCHEME_NAME}.colors"

# Luminance ceiling for "dark" backgrounds (0–255 perceived)
# Raise slightly (e.g. 55) if you want a bit more lift from the wallpaper.
MAX_BG_LUMA=48
# Minimum relative luminance gap between bg and fg for readability
MIN_CONTRAST_LUMA=90

if [ ! -f "$COLORS_JSON" ]; then
    echo "No pywal colors.json yet — run 'wal -i <wallpaper>' first." >&2
    exit 1
fi

if ! command -v jq >/dev/null 2>&1; then
    echo "jq is required (pacman -S jq)." >&2
    exit 1
fi

# --- color helpers (bash + printf only) ---
hex2rgb() {
    local hex="${1#\#}"
    printf "%d,%d,%d" "0x${hex:0:2}" "0x${hex:2:2}" "0x${hex:4:2}"
}

# Approximate relative luminance 0–255
luma_of() {
    local hex="${1#\#}"
    local r=$((16#${hex:0:2}))
    local g=$((16#${hex:2:2}))
    local b=$((16#${hex:4:2}))
    # 0.2126 R + 0.7152 G + 0.0722 B  (integer approx)
    echo $(( (r * 54 + g * 183 + b * 19) / 256 ))
}

# Darken hex toward black until luma <= MAX_BG_LUMA
clamp_dark() {
    local hex="${1#\#}"
    local r=$((16#${hex:0:2}))
    local g=$((16#${hex:2:2}))
    local b=$((16#${hex:4:2}))
    local i
    for i in $(seq 1 12); do
        local L=$(( (r * 54 + g * 183 + b * 19) / 256 ))
        if [ "$L" -le "$MAX_BG_LUMA" ]; then
            break
        fi
        # multiply by ~0.82 each step
        r=$(( r * 82 / 100 ))
        g=$(( g * 82 / 100 ))
        b=$(( b * 82 / 100 ))
    done
    printf "#%02x%02x%02x" "$r" "$g" "$b"
}

# Ensure foreground is light enough vs a dark bg
clamp_light_fg() {
    local hex="${1#\#}"
    local r=$((16#${hex:0:2}))
    local g=$((16#${hex:2:2}))
    local b=$((16#${hex:4:2}))
    local L=$(( (r * 54 + g * 183 + b * 19) / 256 ))
    if [ "$L" -lt "$MIN_CONTRAST_LUMA" ]; then
        # blend toward white
        r=$(( (r + 255 * 2) / 3 ))
        g=$(( (g + 255 * 2) / 3 ))
        b=$(( (b + 255 * 2) / 3 ))
    fi
    printf "#%02x%02x%02x" "$r" "$g" "$b"
}

# Soft alternate surface: slightly lighter than bg, still dark
lift_alt() {
    local hex="${1#\#}"
    local r=$((16#${hex:0:2}))
    local g=$((16#${hex:2:2}))
    local b=$((16#${hex:4:2}))
    r=$(( r + 18 )); [ "$r" -gt 70 ] && r=70
    g=$(( g + 18 )); [ "$g" -gt 70 ] && g=70
    b=$(( b + 18 )); [ "$b" -gt 70 ] && b=70
    printf "#%02x%02x%02x" "$r" "$g" "$b"
}

raw_bg=$(jq -r '.special.background' "$COLORS_JSON")
raw_fg=$(jq -r '.special.foreground' "$COLORS_JSON")
raw_c1=$(jq -r '.colors.color1' "$COLORS_JSON")
raw_c2=$(jq -r '.colors.color2' "$COLORS_JSON")
raw_c3=$(jq -r '.colors.color3' "$COLORS_JSON")
raw_c4=$(jq -r '.colors.color4' "$COLORS_JSON")
raw_c5=$(jq -r '.colors.color5' "$COLORS_JSON")
raw_c7=$(jq -r '.colors.color7' "$COLORS_JSON")
raw_c8=$(jq -r '.colors.color8' "$COLORS_JSON")

bg_hex=$(clamp_dark "$raw_bg")
fg_hex=$(clamp_light_fg "$raw_fg")
c8_hex=$(clamp_dark "$raw_c8")
# If c8 ended up too close to bg, lift it for alternate rows
if [ "$(luma_of "$c8_hex")" -le "$(luma_of "$bg_hex")" ]; then
    c8_hex=$(lift_alt "$bg_hex")
fi
c7_hex=$(clamp_light_fg "$raw_c7")

bg=$(hex2rgb "$bg_hex")
fg=$(hex2rgb "$fg_hex")
c1=$(hex2rgb "$raw_c1")
c2=$(hex2rgb "$raw_c2")
c3=$(hex2rgb "$raw_c3")
c4=$(hex2rgb "$raw_c4")
c5=$(hex2rgb "$raw_c5")
c7=$(hex2rgb "$c7_hex")
c8=$(hex2rgb "$c8_hex")

mkdir -p "$SCHEME_DIR"
cat > "$OUT" << EOF
[ColorScheme]
Name=${SCHEME_NAME}

[General]
Name=${SCHEME_NAME}
ColorScheme=${SCHEME_NAME}
shadeSortColumn=true

# Force Plasma to treat this as a dark scheme
ColorSchemeIsDark=true

[KDE]
contrast=7

[Colors:Window]
BackgroundNormal=${bg}
BackgroundAlternate=${c8}
ForegroundNormal=${fg}
ForegroundInactive=${c7}
ForegroundLink=${c4}
ForegroundVisited=${c5}
ForegroundActive=${fg}
ForegroundNegative=${c1}
ForegroundNeutral=${c3}
ForegroundPositive=${c2}
DecorationFocus=${c4}
DecorationHover=${c4}

[Colors:View]
BackgroundNormal=${bg}
BackgroundAlternate=${c8}
ForegroundNormal=${fg}
ForegroundInactive=${c7}
ForegroundLink=${c4}
ForegroundVisited=${c5}
ForegroundActive=${fg}
ForegroundNegative=${c1}
ForegroundNeutral=${c3}
ForegroundPositive=${c2}
DecorationFocus=${c4}
DecorationHover=${c4}

[Colors:Button]
BackgroundNormal=${c8}
BackgroundAlternate=${bg}
ForegroundNormal=${fg}
ForegroundInactive=${c7}
ForegroundActive=${fg}
ForegroundNegative=${c1}
ForegroundNeutral=${c3}
ForegroundPositive=${c2}
DecorationFocus=${c4}
DecorationHover=${c4}

[Colors:Selection]
BackgroundNormal=${c4}
BackgroundAlternate=${c4}
ForegroundNormal=${bg}
ForegroundInactive=${bg}
ForegroundActive=${bg}
ForegroundNegative=${bg}
ForegroundNeutral=${bg}
ForegroundPositive=${bg}
DecorationFocus=${c4}
DecorationHover=${c4}

[Colors:Tooltip]
BackgroundNormal=${c8}
BackgroundAlternate=${bg}
ForegroundNormal=${fg}
ForegroundInactive=${c7}

[Colors:Complementary]
BackgroundNormal=${c8}
BackgroundAlternate=${bg}
ForegroundNormal=${fg}
ForegroundInactive=${c7}
ForegroundLink=${c4}
ForegroundVisited=${c5}
ForegroundActive=${fg}
ForegroundNegative=${c1}
ForegroundNeutral=${c3}
ForegroundPositive=${c2}
DecorationFocus=${c4}
DecorationHover=${c4}

[Colors:Header]
BackgroundNormal=${bg}
BackgroundAlternate=${c8}
ForegroundNormal=${fg}
ForegroundInactive=${c7}

[WM]
activeBackground=${bg}
activeForeground=${fg}
inactiveBackground=${c8}
inactiveForeground=${c7}
activeBlend=${bg}
inactiveBlend=${c8}
frame=${c8}
inactiveFrame=${c8}
activeTitleBar=${bg}
inactiveTitleBar=${c8}
EOF

if command -v plasma-apply-colorscheme >/dev/null 2>&1; then
    plasma-apply-colorscheme "$SCHEME_NAME" >/dev/null 2>&1 || \
        echo "plasma-apply-colorscheme failed — apply: System Settings → Colors → ${SCHEME_NAME}" >&2
else
    echo "Apply manually: System Settings → Appearance → Colors → ${SCHEME_NAME}" >&2
fi

echo "KDE scheme ${SCHEME_NAME} written (dark-clamped bg=${bg_hex} fg=${fg_hex})"
