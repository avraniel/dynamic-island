#!/usr/bin/env bash
# Route desktop notifications to Quickshell Dynamic Island (not Plasma / mako).
#
# Only ONE process can own org.freedesktop.Notifications.
# This PC may use: plasmashell, mako, dunst, swaync, quickshell, …
#
# Usage:
#   island-notifications-enable.sh status
#   island-notifications-enable.sh enable
#   island-notifications-enable.sh disable
set -euo pipefail

action="${1:-status}"

owner_hint() {
  echo "=== org.freedesktop.Notifications owner ==="
  if command -v busctl >/dev/null 2>&1; then
    busctl --user status org.freedesktop.Notifications 2>&1 | head -12 || true
    pid=$(busctl --user status org.freedesktop.Notifications 2>/dev/null | awk -F= '/^PID=/{print $2; exit}' || true)
    if [ -n "${pid:-}" ] && [ -r "/proc/$pid/cmdline" ]; then
      echo -n "Process: "
      tr '\0' ' ' < "/proc/$pid/cmdline"; echo
    fi
  fi
  echo ""
  echo "Wanted: quickshell"
  echo "Avoid:  plasmashell | mako | dunst | swaync"
}

case "$action" in
  enable)
    echo "=== Prefer island toast notifications ==="
    echo ""
    # Stop common alternate daemons so Quickshell can claim the bus
    for p in mako dunst swaync; do
      if pgrep -x "$p" >/dev/null 2>&1; then
        echo "Stopping $p …"
        killall "$p" 2>/dev/null || true
      fi
    done
    # Disable mako user unit if present
    if systemctl --user list-unit-files 2>/dev/null | grep -q mako; then
      systemctl --user disable --now mako.service 2>/dev/null || true
      systemctl --user mask mako.service 2>/dev/null || true
      echo "Masked mako.service (user)"
    fi
    # Plasma popups
    if command -v kwriteconfig6 >/dev/null 2>&1; then
      kwriteconfig6 --file plasmanotifyrc --group Notifications --key PopupsEnabled false 2>/dev/null || true
    fi
    echo ""
    echo "Also check:"
    echo "  • Plasma panel System Tray → Notifications → Disabled (or remove tray)"
    echo "  • Autostart: disable mako / dunst if listed"
    echo ""
    echo "Restart island:"
    echo "  killall quickshell 2>/dev/null; quickshell -c dynamic-island &"
    echo "  notify-send 'Island' 'Toast from the sliding pill'"
    echo ""
    owner_hint
    ;;
  disable)
    if command -v kwriteconfig6 >/dev/null 2>&1; then
      kwriteconfig6 --file plasmanotifyrc --group Notifications --key PopupsEnabled true 2>/dev/null || true
    fi
    systemctl --user unmask mako.service 2>/dev/null || true
    echo "Restored keys. Start mako/Plasma tray again if you want their toasts."
    ;;
  status|*)
    owner_hint
    if pgrep -x mako >/dev/null 2>&1; then
      echo ""
      echo "⚠ mako is running — that matches System Settings: 'provided by emersion mako'."
      echo "  Run:  $0 enable   (stops/masks mako so Quickshell can own the bus)"
    fi
    ;;
esac
