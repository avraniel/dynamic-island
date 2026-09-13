#!/bin/bash
# ============================================================
# Apply pywal16 colors to GTK3/GTK4 apps — always DARK surfaces.
# Writes:
#   ~/.config/gtk-3.0/gtk.css
#   ~/.config/gtk-4.0/gtk.css
#   ~/.config/gtk-3.0/settings.ini  (prefer dark)
#   ~/.config/gtk-4.0/settings.ini
# And sets color-scheme via gsettings / xdg-desktop-portal when available.
# ============================================================
set -euo pipefail

COLORS_JSON="${HOME}/.cache/wal/colors.json"
GTK3_DIR="${HOME}/.config/gtk-3.0"
GTK4_DIR="${HOME}/.config/gtk-4.0"
MAX_BG_LUMA=36
MIN_FG_LUMA=90

if [ ! -f "$COLORS_JSON" ]; then
    echo "No pywal colors.json — run wal first." >&2
    exit 1
fi
command -v jq >/dev/null 2>&1 || { echo "jq required"; exit 1; }

luma_of() {
    local hex="${1#\#}"
    local r=$((16#${hex:0:2})) g=$((16#${hex:2:2})) b=$((16#${hex:4:2}))
    echo $(( (r * 54 + g * 183 + b * 19) / 256 ))
}

clamp_dark() {
    local hex="${1#\#}"
    local r=$((16#${hex:0:2})) g=$((16#${hex:2:2})) b=$((16#${hex:4:2}))
    local i
    for i in $(seq 1 12); do
        local L=$(( (r * 54 + g * 183 + b * 19) / 256 ))
        [ "$L" -le "$MAX_BG_LUMA" ] && break
        r=$(( r * 82 / 100 )); g=$(( g * 82 / 100 )); b=$(( b * 82 / 100 ))
    done
    printf "#%02x%02x%02x" "$r" "$g" "$b"
}

clamp_light() {
    local hex="${1#\#}"
    local r=$((16#${hex:0:2})) g=$((16#${hex:2:2})) b=$((16#${hex:4:2}))
    local L=$(( (r * 54 + g * 183 + b * 19) / 256 ))
    if [ "$L" -lt "$MIN_FG_LUMA" ]; then
        r=$(( (r + 255 * 2) / 3 ))
        g=$(( (g + 255 * 2) / 3 ))
        b=$(( (b + 255 * 2) / 3 ))
    fi
    printf "#%02x%02x%02x" "$r" "$g" "$b"
}

lift() {
    local hex="${1#\#}"
    local r=$((16#${hex:0:2})) g=$((16#${hex:2:2})) b=$((16#${hex:4:2}))
    r=$(( r + 16 )); [ "$r" -gt 72 ] && r=72
    g=$(( g + 16 )); [ "$g" -gt 72 ] && g=72
    b=$(( b + 16 )); [ "$b" -gt 72 ] && b=72
    printf "#%02x%02x%02x" "$r" "$g" "$b"
}

raw_bg=$(jq -r '.special.background' "$COLORS_JSON")
raw_fg=$(jq -r '.special.foreground' "$COLORS_JSON")
raw_c4=$(jq -r '.colors.color4' "$COLORS_JSON")
raw_c1=$(jq -r '.colors.color1' "$COLORS_JSON")
raw_c8=$(jq -r '.colors.color8' "$COLORS_JSON")
raw_c7=$(jq -r '.colors.color7' "$COLORS_JSON")

bg=$(clamp_dark "$raw_bg")
fg=$(clamp_light "$raw_fg")
accent="$raw_c4"
neg="$raw_c1"
surface=$(clamp_dark "$raw_c8")
if [ "$(luma_of "$surface")" -le "$(luma_of "$bg")" ]; then
    surface=$(lift "$bg")
fi
muted=$(clamp_light "$raw_c7")

# Shared CSS (GTK3 + GTK4 subset)
# Using @define-color for GTK3; GTK4 prefers CSS variables but define-color still helps many themes.
read -r -d '' CSS << EOF || true
/* Dynamic Island — pywal dark (auto-generated, do not edit) */
@define-color theme_bg_color ${bg};
@define-color theme_fg_color ${fg};
@define-color theme_selected_bg_color ${accent};
@define-color theme_selected_fg_color ${bg};
@define-color theme_base_color ${bg};
@define-color theme_text_color ${fg};
@define-color theme_tooltip_bg_color ${surface};
@define-color theme_tooltip_fg_color ${fg};
@define-color insensitive_bg_color ${surface};
@define-color insensitive_fg_color ${muted};
@define-color borders ${surface};
@define-color warning_color ${neg};
@define-color error_color ${neg};
@define-color success_color ${accent};

/* Base chrome */
* {
  color: ${fg};
}

window,
dialog,
messagedialog,
decoration,
headerbar,
.titlebar,
toolbox,
paned,
scrolledwindow,
viewport,
frame,
list,
listview,
gridview,
treeview,
iconview,
notebook,
stack,
revealer > *,
popover,
popover.background,
menu,
menubar,
toolbar,
statusbar,
.search-bar,
.background,
.view,
.content-view,
.sidebar,
.navigation-sidebar {
  background-color: ${bg};
  background-image: none;
  color: ${fg};
  border-color: ${surface};
}

/* Force dark base/text (overrides light Adwaita panes) */
@define-color theme_unfocused_bg_color ${bg};
@define-color theme_unfocused_fg_color ${fg};
@define-color theme_unfocused_base_color ${bg};
@define-color theme_unfocused_text_color ${fg};
@define-color theme_unfocused_selected_bg_color ${accent};
@define-color theme_unfocused_selected_fg_color ${bg};
@define-color content_view_bg ${bg};
@define-color sidebar_bg ${bg};
@define-color sidebar_fg ${fg};
@define-color sidebar_backdrop_color ${bg};

headerbar, .titlebar, menubar, toolbar {
  background-image: none;
  background-color: ${surface};
  color: ${fg};
  border-color: ${surface};
}

entry, spinbutton, combobox, combobox > box,
textview, textview > text,
.search-entry {
  background-color: ${surface};
  color: ${fg};
  border-color: ${surface};
  caret-color: ${fg};
}

button, button.titlebutton {
  background-image: none;
  background-color: ${surface};
  color: ${fg};
  border-color: ${surface};
}
button:hover, button.suggested-action:hover {
  background-color: ${accent};
  color: ${bg};
}
button:checked, button.suggested-action {
  background-color: ${accent};
  color: ${bg};
}
button.destructive-action {
  background-color: ${neg};
  color: ${fg};
}

*:selected, row:selected, list row:selected,
treeview:selected, treeview.view:selected,
.view:selected, calendar:selected {
  background-color: ${accent};
  color: ${bg};
}

/* ---- Thunar / file managers: side pane + view ---- */
.thunar,
window.thunar,
.thunar .sidebar,
.thunar .standard-view,
.thunar treeview,
.thunar treeview.view,
.thunar .view,
.thunar scrolledwindow,
.thunar viewport,
.thunar paned,
.thunar paned > *,
.thunar .frame,
XfceShortcutDialog,
/* Generic GTK file chooser / places */
placessidebar,
placessidebar .sidebar,
placessidebar list,
placessidebar row,
.navigation-sidebar,
.navigation-sidebar row,
filechooser,
filechooser .sidebar,
filechooser widget {
  background-color: ${bg};
  background-image: none;
  color: ${fg};
}

.thunar treeview.view,
.thunar .standard-view .view,
.thunar iconview,
.thunar iconview.view {
  background-color: ${bg};
  color: ${fg};
}

.thunar .sidebar row:hover,
placessidebar row:hover,
.navigation-sidebar row:hover {
  background-color: ${surface};
}

.thunar .sidebar row:selected,
placessidebar row:selected,
.navigation-sidebar row:selected {
  background-color: ${accent};
  color: ${bg};
}

scrollbar, scrollbar trough {
  background-color: ${bg};
}
scrollbar slider {
  background-color: ${surface};
}
scrollbar slider:hover {
  background-color: ${accent};
}

switch:checked {
  background-color: ${accent};
}
progressbar trough {
  background-color: ${surface};
}
progressbar progress {
  background-color: ${accent};
}

tooltip, tooltip.background {
  background-color: ${surface};
  color: ${fg};
  border-color: ${surface};
}

separator {
  background-color: ${surface};
  min-height: 1px;
  min-width: 1px;
}
EOF

mkdir -p "$GTK3_DIR" "$GTK4_DIR"
printf '%s\n' "$CSS" > "$GTK3_DIR/gtk.css"
printf '%s\n' "$CSS" > "$GTK4_DIR/gtk.css"

# Prefer dark + a sensible base theme name if none set
write_settings() {
    local dir="$1"
    local ini="$dir/settings.ini"
    mkdir -p "$dir"
    if [ -f "$ini" ]; then
        # Update keys in place if present, else append
        if grep -q '^\[Settings\]' "$ini" 2>/dev/null; then
            grep -v -E '^(gtk-application-prefer-dark-theme|gtk-theme-name)=' "$ini" > "$ini.tmp" || true
            mv "$ini.tmp" "$ini"
            # ensure [Settings] block gets our keys — append under Settings
            if grep -q '^\[Settings\]' "$ini"; then
                awk -v p=1 '
                  /^\[Settings\]/ { print; print "gtk-application-prefer-dark-theme=1"; next }
                  { print }
                ' "$ini" > "$ini.tmp" && mv "$ini.tmp" "$ini"
            fi
        else
            printf '\n[Settings]\ngtk-application-prefer-dark-theme=1\n' >> "$ini"
        fi
    else
        cat > "$ini" << INI
[Settings]
gtk-application-prefer-dark-theme=1
gtk-theme-name=Adwaita-dark
INI
    fi
}

write_settings "$GTK3_DIR"
write_settings "$GTK4_DIR"

# Portal / GNOME color-scheme (also respected by many GTK apps on Plasma)
if command -v gsettings >/dev/null 2>&1; then
    gsettings set org.gnome.desktop.interface color-scheme prefer-dark 2>/dev/null || true
    gsettings set org.gnome.desktop.interface gtk-theme Adwaita-dark 2>/dev/null || true
fi

# Hint for libadwaita
mkdir -p "${HOME}/.config"
printf 'prefer-dark=true\n' > "${HOME}/.config/darkman.txt" 2>/dev/null || true

echo "GTK dark theme applied (bg=${bg} fg=${fg} accent=${accent})"
echo "Restart Thunar/GTK apps to pick up gtk.css (or open a new window)."
