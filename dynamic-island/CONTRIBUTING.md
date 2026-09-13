# Contributing

Thanks for improving the Dynamic Island.

## Dev loop

```bash
# Edit shell.qml / widgets / scripts in this repo
./install.sh          # copies into ~/.config/quickshell/dynamic-island
killall quickshell 2>/dev/null
quickshell -c dynamic-island
```

Keep changes small and testable:

1. Top pill / tray  
2. Bottom island expand  
3. Toast notifications (right, bottom→top)  
4. Variety carousel (without launching Preferences)  
5. pywal path after wallpaper change  

## Style notes

- Prefer **input masks** on layer shells so transparent regions do not steal mouse/scroll.  
- Do not call `variety` unless `pgrep -x variety` succeeds (starts the GUI otherwise).  
- Route all notifications through `enqueueNotif` / `normalizeNotif`.  
- Avoid growing the main island for toasts — use `notifToast`.  

## Pull requests

- Describe compositor (Plasma / Hyprland / niri) and screen resolution.  
- Include a short before/after note or screenshot when UI changes.  
