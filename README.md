# Dynamic Island — Quickshell (KDE Plasma / Wayland)

Pill-shaped top status bar + bottom Dynamic Island, pywal16 theming,
wallpaper carousel, system card, volume OSD, optional app dock.

## Package layout

```
dynamic-island/
├── install.sh
├── shell.qml
├── widgets/
│   ├── VolumeOsd.qml
│   ├── AppDock.qml
│   └── README.md
└── scripts/
    ├── rofi-wifi
    ├── island-notif-watch.py
    ├── dynamic-island.rasi
    ├── generate-rofi-theme.sh
    ├── generate-kde-colorscheme.sh
    └── generate-gtk-theme.sh
```

## Install

```bash
unzip dynamic-island.zip
cd dynamic-island   # or dynamic-island-pkg
chmod +x install.sh
./install.sh
```

Then:

```bash
quickshell -c dynamic-island &
```

## After install — expected paths

| Path | Role |
|------|------|
| `~/.config/quickshell/dynamic-island/shell.qml` | Main shell |
| `~/.config/quickshell/dynamic-island/widgets/` | OSD + dock |
| `~/.config/quickshell/dynamic-island/scripts/` | Wi-Fi, notif watch, generators (copies) |
| `~/.config/rofi/dynamic-island.rasi` | Rofi theme |
| `~/.config/rofi/generate-rofi-theme.sh` | Rofi color regen |
| `~/.config/dynamic-island/generate-kde-colorscheme.sh` | KDE dark scheme |
| `~/.config/dynamic-island/generate-gtk-theme.sh` | GTK dark theme |

## If pills are missing

1. Confirm files exist:
   ```bash
   ls -la ~/.config/quickshell/dynamic-island/shell.qml
   ls -la ~/.config/quickshell/dynamic-island/widgets/
   ```
2. Run in a terminal and read errors:
   ```bash
   qs kill 2>/dev/null; killall quickshell 2>/dev/null
   quickshell -c dynamic-island
   ```
3. Re-run `./install.sh` from this package (it overwrites the config tree).

## Features (high level)

- Top centered pill: workspaces, shortcuts, tray, volume, clock
- Bottom island: clock/weather ↔ media crossfade, notifications, expand panel
- Variety: prev/pause/next/trash/favorite + **wallpaper carousel**
- System card: CPU, RAM, disk, power (W when available)
- Volume OSD + optional bottom app dock
- pywal → island + rofi + KDE (dark-clamped) + GTK (dark-clamped)

## Notifications

Disable Plasma system-tray **Notifications** if you want the island to own
`org.freedesktop.Notifications`, or use the dbus watch fallback script.
