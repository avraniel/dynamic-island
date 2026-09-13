#!/usr/bin/env bash
# ============================================================
# Detect installed apps → ~/.config/dynamic-island/apps.json
# Used by Dynamic Island shortcuts (clean install / re-detect).
# ============================================================
set -euo pipefail

OUT="${XDG_CONFIG_HOME:-$HOME/.config}/dynamic-island/apps.json"
mkdir -p "$(dirname "$OUT")"

have() { command -v "$1" >/dev/null 2>&1; }
have_any() { for x in "$@"; do have "$x" && return 0; done; return 1; }

flatpak_app() {
  have flatpak || return 1
  flatpak list --app 2>/dev/null | grep -qi "$1"
}

# Resolve first existing binary
resolve_bin() {
  for b in "$@"; do
    if have "$b"; then command -v "$b"; return 0; fi
  done
  return 1
}

# Build JSON with python for safe escaping
python3 - <<'PY' "$OUT"
import json, os, shutil, subprocess, sys

out_path = sys.argv[1]

def which(name):
    return shutil.which(name)

def which_any(*names):
    for n in names:
        p = which(n)
        if p:
            return n, p
    return None, None

def flatpak_has(needle):
    try:
        r = subprocess.run(
            ["flatpak", "list", "--app"],
            capture_output=True, text=True, timeout=8
        )
        return needle.lower() in (r.stdout or "").lower()
    except Exception:
        return False

apps = []

# --- Browser (desktop 1) ---
name, path = which_any("google-chrome-stable", "google-chrome", "chromium", "brave", "firefox")
if name:
    icons = {
        "google-chrome-stable": ["google-chrome", "google-chrome-stable", "chromium"],
        "google-chrome": ["google-chrome", "google-chrome-stable"],
        "chromium": ["chromium", "chromium-browser"],
        "brave": ["brave-browser", "brave"],
        "firefox": ["firefox", "firefox-esr"],
    }.get(name, [name])
    apps.append({
        "id": "browser",
        "icons": icons,
        "cmd": [path],
        "desktop": 1,
        "label": name
    })
elif flatpak_has("chrome") or flatpak_has("Chromium"):
    apps.append({
        "id": "browser",
        "icons": ["google-chrome", "chromium"],
        "cmd": ["flatpak", "run", "com.google.Chrome"],
        "desktop": 1,
        "label": "chrome-flatpak"
    })

# --- Spotify / adblock (desktop 2) ---
spotify_cmd = None
if which("spotify-adblock"):
    spotify_cmd = ["spotify-adblock"]
elif os.path.isfile("/usr/local/bin/spotify-adblock"):
    spotify_cmd = ["/usr/local/bin/spotify-adblock"]
elif which("spotify"):
    spotify_cmd = ["spotify"]
elif flatpak_has("spotify"):
    spotify_cmd = ["flatpak", "run", "com.spotify.Client"]

if spotify_cmd:
    apps.append({
        "id": "spotify",
        "icons": ["spotify", "spotify-client", "com.spotify.Client"],
        "cmd": spotify_cmd,
        "desktop": 2,
        "label": " ".join(spotify_cmd[:2])
    })

# --- Viber (desktop 3) ---
name, path = which_any("viber", "Viber")
if name:
    apps.append({
        "id": "viber",
        "icons": ["viber", "com.viber.Viber", "ViberPC"],
        "cmd": [path],
        "desktop": 3,
        "label": "viber"
    })
elif flatpak_has("viber"):
    apps.append({
        "id": "viber",
        "icons": ["viber", "com.viber.Viber"],
        "cmd": ["flatpak", "run", "com.viber.Viber"],
        "desktop": 3,
        "label": "viber-flatpak"
    })

# --- Zoom (desktop 4) ---
name, path = which_any("zoom", "zoom-client")
if name:
    apps.append({
        "id": "zoom",
        "icons": ["zoom", "ZoomWorkplace", "us.zoom.Zoom"],
        "cmd": [path],
        "desktop": 4,
        "label": "zoom"
    })
elif flatpak_has("zoom"):
    apps.append({
        "id": "zoom",
        "icons": ["zoom", "us.zoom.Zoom"],
        "cmd": ["flatpak", "run", "us.zoom.Zoom"],
        "desktop": 4,
        "label": "zoom-flatpak"
    })

# --- File manager (desktop 5) ---
name, path = which_any("thunar", "dolphin", "nautilus", "nemo", "pcmanfm")
if name:
    icons = {
        "thunar": ["org.xfce.thunar", "thunar", "system-file-manager"],
        "dolphin": ["org.kde.dolphin", "dolphin", "system-file-manager"],
        "nautilus": ["org.gnome.Nautilus", "nautilus", "system-file-manager"],
        "nemo": ["nemo", "system-file-manager"],
        "pcmanfm": ["pcmanfm", "system-file-manager"],
    }.get(name, [name, "system-file-manager"])
    apps.append({
        "id": "files",
        "icons": icons,
        "cmd": [path],
        "desktop": 5,
        "label": name
    })

# --- Terminal (desktop 0 = current) ---
name, path = which_any("kitty", "alacritty", "wezterm", "foot", "konsole", "gnome-terminal", "xfce4-terminal")
if name:
    icons = {
        "kitty": ["kitty", "utilities-terminal"],
        "alacritty": ["Alacritty", "alacritty", "utilities-terminal"],
        "wezterm": ["org.wezfurlong.wezterm", "wezterm"],
        "foot": ["foot", "utilities-terminal"],
        "konsole": ["org.kde.konsole", "konsole", "utilities-terminal"],
        "gnome-terminal": ["org.gnome.Terminal", "utilities-terminal"],
        "xfce4-terminal": ["org.xfce.terminal", "utilities-terminal"],
    }.get(name, [name, "utilities-terminal"])
    apps.append({
        "id": "terminal",
        "icons": icons,
        "cmd": [path],
        "desktop": 0,
        "label": name
    })

# --- Signal ---
name, path = which_any("signal-desktop", "signal")
if name:
    apps.append({
        "id": "signal",
        "icons": ["signal-desktop", "signal", "org.signal.Signal"],
        "cmd": [path],
        "desktop": 0,
        "label": "signal"
    })
elif flatpak_has("signal"):
    apps.append({
        "id": "signal",
        "icons": ["signal-desktop", "org.signal.Signal"],
        "cmd": ["flatpak", "run", "org.signal.Signal"],
        "desktop": 0,
        "label": "signal-flatpak"
    })

# --- Settings ---
name, path = which_any("systemsettings", "systemsettings5", "gnome-control-center", "xfce4-settings-manager")
if name:
    icons = {
        "systemsettings": ["org.kde.systemsettings", "preferences-system"],
        "systemsettings5": ["org.kde.systemsettings", "preferences-system"],
        "gnome-control-center": ["preferences-system"],
        "xfce4-settings-manager": ["preferences-system"],
    }.get(name, ["preferences-system"])
    apps.append({
        "id": "settings",
        "icons": icons,
        "cmd": [path],
        "desktop": 0,
        "label": name
    })

# Compositor hint (informational)
compositor = "unknown"
if os.environ.get("HYPRLAND_INSTANCE_SIGNATURE"):
    compositor = "hyprland"
elif os.environ.get("NIRI_SOCKET"):
    compositor = "niri"
elif os.environ.get("XDG_CURRENT_DESKTOP", "").upper() in ("KDE", "PLASMA"):
    compositor = "plasma"

payload = {
    "version": 1,
    "compositor_hint": compositor,
    "apps": apps
}

with open(out_path, "w") as f:
    json.dump(payload, f, indent=2)
    f.write("\n")

print(f"Wrote {out_path}")
print(f"  compositor_hint: {compositor}")
print(f"  apps ({len(apps)}):")
for a in apps:
    desk = a.get("desktop", 0)
    print(f"    • {a['id']:10} desk={desk}  {a.get('label','')}  →  {' '.join(a['cmd'][:3])}")
PY

# ---- Runtime deps (Variety + friends) → deps.json ----
DEPS_OUT="${XDG_CONFIG_HOME:-$HOME/.config}/dynamic-island/deps.json"
python3 - "$DEPS_OUT" <<'PY'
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
    "pactl": w("pactl") or w("wpctl") or w("pamixer"),
    "brightnessctl": w("brightnessctl"),
    "nmcli": w("nmcli"),
    "bluetoothctl": w("bluetoothctl"),
    "jq": w("jq"),
    "curl": w("curl"),
    "pavucontrol": w("pavucontrol"),
    "hyprctl": w("hyprctl"),
    "niri": w("niri"),
    "qdbus": w("qdbus6") or w("qdbus"),
}
report["ok_required"] = report["quickshell"] and report["jq"]
report["ok_wallpaper"] = report["variety"]
with open(out, "w") as f:
    json.dump(report, f, indent=2)
    f.write("\n")

print("Wrote", out)
print("  variety:     " + ("yes" if report["variety"] else "NO — install variety for carousel"))
print("  wal:         " + ("yes" if report["wal"] else "no"))
print("  audio:       " + ("yes" if report["pactl"] else "no"))
print("  brightness:  " + ("yes" if report["brightnessctl"] else "no"))
print("  rofi:        " + ("yes" if report["rofi"] else "no"))
print("  network:     " + ("yes" if report["nmcli"] else "no"))
print("  bluetooth:   " + ("yes" if report["bluetoothctl"] else "no"))
PY
