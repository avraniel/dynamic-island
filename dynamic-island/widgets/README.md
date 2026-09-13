# Dynamic Island — widgets

Reusable Quickshell pieces used by `shell.qml`.

| File | Role |
|------|------|
| `VolumeOsd.qml` | Transient volume pill (overlay) |
| `AppDock.qml` | Optional bottom app dock |

Copy this folder next to `shell.qml`:

```bash
cp -r widgets ~/.config/quickshell/dynamic-island/
```

`shell.qml` imports them with:

```qml
import "widgets" as IslandWidgets
```
