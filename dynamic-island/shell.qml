//@ pragma UseQApplication
//@ pragma IconTheme neo-candy-papirus-carmine
//@ pragma Env QT_QUICK_CONTROLS_STYLE=Basic
//@ pragma Env QS_NO_RELOAD_POPUP=1
// Icons: neo-candy-papirus-carmine (match Dolphin / Thunar)
//=============================================================
// Dynamic Island — Quickshell native shell (KDE Plasma / Wayland)
//
// BOTTOM: Dynamic Island · TOP: status pill · SIDE: glass dock
// Theming: pywal16 · Icons: neo-candy-papirus-carmine
// Efficient defaults: slower polls when idle, lighter shadows, LazyLoader OSD
//=============================================================
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import QtQuick.Effects
import Quickshell
import Quickshell.Io
import Quickshell.Services.Mpris
import Quickshell.Services.Notifications
import Quickshell.Services.SystemTray
import Quickshell.Services.UPower
import Quickshell.Wayland
import "widgets" as IslandWidgets

ShellRoot {
    id: root

    // Optional side/bottom dock (same shortcuts as top pill)
    property bool enableAppDock: true
    property string appDockEdge: "left"   // "left" | "right" | "bottom"
    property bool appDockAutoHide: true   // control center toggle

    // Main island position on bottom edge + optional autohide
    property string islandAlign: "center" // "center" | "left" | "right"
    property bool islandAutoHide: false
    property bool islandHovering: false
    readonly property bool islandRevealed: !root.islandAutoHide || root.islandHovering

    // Transient volume OSD
    property bool showVolumeOsd: false

    // ---- Theme ----
    property var theme: ({
        background: "#0d0d0f",
        border: "#242428",
        divider: "#202024",
        primary: "#3b82f6",
        onSurface: "#e4e4e7"
    })
    property bool themeBusy: false

    // ---- Notifications ----
    property var notifQueue: []
    property var currentNotif: null
    property bool notifying: false
    property real toastY: 0
    property real toastOpacity: 0
    property int toastScreenH: 1440
    property bool toastLeaving: false

    property var notifHistory: []
    property int notifSeenCount: 0
    property bool notifHistoryOpen: false
    readonly property int notifUnreadCount: Math.max(0, notifHistory.length - notifSeenCount)

    // Strip HTML, control chars, OSC palette dumps, binary-looking bodies
    function sanitizeNotifText(s, maxLen) {
        if (s === undefined || s === null) return ""
        let t = ("" + s)
        // HTML tags
        t = t.replace(/<[^>]*>/g, " ")
        // ESC / CSI / OSC (including BEL- and ST-terminated)
        t = t.replace(/\u001b\[[0-9;?]*[ -/]*[@-~]/g, "")
        t = t.replace(/\u001b\][^\u0007\u001b]*(?:\u0007|\u001b\\)/g, "")
        t = t.replace(/[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f]/g, "")
        // Replacement chars from binary (as in the palette popup)
        t = t.replace(/\uFFFD/g, "")
        // Visible OSC palette form: ]4;0;#0c050a or []4;1;#hex
        t = t.replace(/\]?\]?4;\d+;#[0-9A-Fa-f]{3,8}/g, " ")
        t = t.replace(/\]\d+;[^\s]*/g, " ")
        // Collapse whitespace
        t = t.replace(/\s+/g, " ").trim()
        // Many hex colors → palette dump
        const hexCols = (t.match(/#[0-9a-fA-F]{3,8}/g) || []).length
        if (hexCols >= 2) {
            const cut = t.search(/#[0-9a-fA-F]{3,8}/)
            if (cut > 10) t = t.substring(0, cut).trim()
            else return ""
        }
        if (/\[\]?\d+;/.test(t) || /rgb:/i.test(t))
            return ""
        // Mostly non-letter noise
        const letters = (t.match(/[A-Za-z\u00C0-\u024F0-9]/g) || []).length
        if (t.length > 8 && letters / Math.max(t.length, 1) < 0.3) return ""
        if (maxLen && t.length > maxLen) t = t.substring(0, maxLen - 1) + "…"
        return t
    }

    function normalizeNotif(n) {
        if (!n) return null
        const rawApp = (n.appName || "") + ""
        const rawBody = (n.body || "") + ""
        const rawSum = (n.summary || "") + ""
        // Hard-drop terminal / palette system noise
        if (/local system message/i.test(rawApp))
            return null
        if (/\]?\]?4;\d+;#[0-9A-Fa-f]{3,8}/.test(rawBody + rawSum))
            return null
        if ((rawBody.match(/#[0-9A-Fa-f]{6}/g) || []).length >= 3)
            return null

        const appName = sanitizeNotifText(rawApp, 40)
        let summary = sanitizeNotifText(rawSum, 80)
        let body = sanitizeNotifText(rawBody, 120)
        if (!summary && !body) return null
        if (!summary) { summary = body; body = "" }
        return {
            appName: appName || "Notification",
            appIcon: n.appIcon || "",
            summary: summary,
            body: body,
            urgency: n.urgency,
            actions: n.actions,
            dismiss: (typeof n.dismiss === "function") ? n.dismiss.bind(n) : null,
            _raw: n
        }
    }

    function recordNotifHistory(notification) {
        const n = notification.summary !== undefined ? notification : notification
        let hist = root.notifHistory.slice();
        hist.unshift({
            icon: root.notifIconFor(n),
            title: n.summary || n.appName || "Notification",
            body: n.body || "",
            timestamp: Qt.formatTime(new Date(), "HH:mm")
        });
        if (hist.length > 15) hist = hist.slice(0, 15);
        root.notifHistory = hist;
    }

    function notifIconFor(n) {
        if (!n) return "🔔";
        try {
            if (typeof NotificationUrgency !== "undefined" && n.urgency === NotificationUrgency.Critical)
                return "⚠️";
        } catch (e) {}
        return "🔔";
    }

    // Accept either a NotificationServer object or a plain {appName,summary,body,appIcon}
    function enqueueNotif(n) {
        if (!n) return
        const clean = root.normalizeNotif(n)
        if (!clean) return
        root.recordNotifHistory(clean)
        root.notifQueue = root.notifQueue.concat([clean])
        if (!root.notifying) {
            if (island.expanded) {
                island.expanded = false
                root.calendarOpen = false
                root.powerOpen = false
                root.notifHistoryOpen = false
            }
            Qt.callLater(() => root.showNextNotif())
        }
    }

    function showNextNotif() {
        if (root.notifQueue.length === 0) {
            root.notifying = false
            root.currentNotif = null
            root.toastOpacity = 0
            root.toastLeaving = false
            return
        }
        const next = root.notifQueue[0]
        root.notifQueue = root.notifQueue.slice(1)
        root.currentNotif = next
        root.toastLeaving = false

        const h = root.toastScreenH > 0 ? root.toastScreenH : 1440
        const fromY = h - 110
        const toY = 56

        // Snap to bottom without animation, then run explicit slide
        toastSlideAnim.stop()
        root.toastY = fromY
        root.toastOpacity = 0
        root.notifying = true

        Qt.callLater(() => {
            root.toastOpacity = 1
            toastSlideAnim.from = fromY
            toastSlideAnim.to = toY
            toastSlideAnim.start()
        })

        const duration = 7000
        notifDismissTimer.interval = duration
        notifDismissTimer.restart()
        Qt.callLater(() => {
            if (typeof toastNotifBar !== "undefined" && toastNotifBar && toastNotifTrack) {
                toastNotifBar.width = Math.max(1, toastNotifTrack.width)
                toastNotifCountdown.duration = duration
                toastNotifCountdown.restart()
            }
        })
    }

    function dismissCurrentNotif() {
        if (root.currentNotif && root.currentNotif.dismiss) {
            try { root.currentNotif.dismiss(); } catch (e) {}
        }
        notifDismissTimer.stop()
        root.toastLeaving = true
        root.toastOpacity = 0
        toastSlideAnim.stop()
        toastSlideAnim.from = root.toastY
        toastSlideAnim.to = -120
        toastSlideAnim.start()
        toastClearTimer.restart()
    }

    function invokeDefaultAction() {
        if (!root.currentNotif || !root.currentNotif.actions) return;
        for (let i = 0; i < root.currentNotif.actions.length; i++) {
            const a = root.currentNotif.actions[i];
            if (a.identifier === "default") { a.invoke(); break; }
        }
        dismissCurrentNotif();
    }

    // ---- Clock ----
    property date now: new Date()
    Timer {
        interval: 1000; running: true; repeat: true
        onTriggered: root.now = new Date()
    }
    function pad(n) { return n < 10 ? "0" + n : "" + n }
    property string timeStr: pad(now.getHours()) + ":" + pad(now.getMinutes()) + ":" + pad(now.getSeconds())
    property string clockRichText:
        "<b>" + pad(now.getHours()) + ":" + pad(now.getMinutes()) + "</b>" +
        "<b><font color=\"#ef4444\">:" + pad(now.getSeconds()) + "</font></b>"
    property string dateStr: Qt.formatDate(now, "ddd, MMM d")

    // ---- Location ----
    property real lat: 0
    property real lon: 0
    property string cityName: ""
    property bool locationReady: false

    // ---- Weather ----
    property string weatherGlyph: "…"
    property string weatherText: "Loading weather…"
    property real tempC: 0
    property bool weatherBusy: false

    // ---- Equalizer ----
    property real eq1: 4
    property real eq2: 4
    property real eq3: 4
    property real eq4: 4

    Timer {
        interval: 400
        repeat: true
        running: root.activePlayer !== null && root.activePlayer.isPlaying
        onTriggered: {
            root.eq1 = 3 + Math.random() * 10;
            root.eq2 = 3 + Math.random() * 10;
            root.eq3 = 3 + Math.random() * 10;
            root.eq4 = 3 + Math.random() * 10;
        }
    }


    // ---- Animation tuning — snappy ----
    property int animExpandMs: 280
    property int animCollapseMs: 220
    property int animCrossfadeMs: 280
    property int animTopHideMs: 160
    property int animMicroMs: 90
    property int animEqMs: 220

    // ---- Idle-pill phase cycling (crossfade clock/weather ↔ media) ----
    // idleMediaPhase true  → show media layer
    // idleMediaPhase false → show clock + weather
    property bool idleMediaPhase: false
    readonly property bool mediaPlaying:
        root.activePlayer !== null && root.activePlayer.isPlaying
    // Kept for panelWidth / any older bindings
    readonly property bool mediaPhaseActive:
        root.mediaPlaying && root.idleMediaPhase

    // Opacity targets for the two collapsed layers (0..1)
    readonly property real idleClockOpacity:
        (!root.mediaPlaying || !root.idleMediaPhase) ? 1 : 0
    readonly property real idleMediaOpacity:
        (root.mediaPlaying && root.idleMediaPhase) ? 1 : 0

    // While music plays:
    //   media phase  → dwell 10s, then clock/weather
    //   clock phase  → dwell 15s, then media again
    Timer {
        id: idleMediaCycleTimer
        interval: 12000
        repeat: true
        running: root.mediaPlaying && !island.expanded && !root.notifying
        property bool started: false
        onTriggered: {
            // Flip clock ↔ media
            root.idleMediaPhase = !root.idleMediaPhase
            // Media shows 10s, clock shows 14s
            idleMediaCycleTimer.interval = root.idleMediaPhase ? 10000 : 14000
        }
        onRunningChanged: {
            if (!running) {
                started = false
                root.idleMediaPhase = false   // clock visible when not cycling
            } else if (!started) {
                started = true
                // First show media for 8s, then clock will appear
                root.idleMediaPhase = true
                idleMediaCycleTimer.interval = 8000
            }
        }
    }

    // ---- Variety wallpaper state ----
    property string wallpaperPath: ""
    property string lastThemedWallpaper: ""
    property bool varietyPaused: false
    property bool varietyRunning: false
    property bool cmdBusy: false

    // ---- System status (expanded card) ----
    property real sysCpu: 0
    property real sysRamUsedGb: 0
    property real sysRamTotalGb: 0
    property real sysRamPercent: 0
    property real sysDiskPercent: 0
    property string sysDiskLabel: "—"
    property real sysPowerWatts: -1          // -1 = unavailable
    property string sysCpuModel: ""

    function sysBarColor(pct) {
        if (pct >= 90) return "#ef4444"
        if (pct >= 75) return "#f59e0b"
        return root.theme.primary
    }

    // Wallpaper carousel picker
    property bool wallpaperPickerOpen: false
    property var wallpaperList: []   // array of absolute paths
    property int wallpaperPickerIndex: 0

    // Safe file:// URL for Image.source (spaces / unicode)
    function fileUrl(path) {
        if (!path) return ""
        let s = String(path)
        if (s.startsWith("file://")) return s
        const parts = s.split("/")
        const enc = parts.map(function(seg) {
            if (seg === "") return ""
            try { return encodeURIComponent(seg) } catch (e) { return seg }
        }).join("/")
        return "file://" + enc
    }

    function openWallpaperPicker() {
        root.calendarOpen = false
        root.powerOpen = false
        root.notifHistoryOpen = false
        // Full-screen overlay — keep the island collapsed
        island.expanded = false
        root.wallpaperPickerOpen = true
        wallpaperListProc.run()
    }

    function closeWallpaperPicker() {
        root.wallpaperPickerOpen = false
    }

    function selectWallpaperAt(index) {
        if (index < 0 || index >= root.wallpaperList.length) return
        const path = root.wallpaperList[index]
        if (!path) return
        root.wallpaperPath = path
        lastWallpaperWriteProc.run(path)
        root.lastThemedWallpaper = path
        pywalProc.run(path)
        varietySetProc.run(path)
        root.closeWallpaperPicker()
    }

    // ---- Media (MPRIS) ----
    property var activePlayer: {
        const list = Mpris.players.values;
        for (let i = 0; i < list.length; i++) {
            if (list[i].isPlaying) return list[i];
        }
        return list.length > 0 ? list[0] : null;
    }

    // ---- Volume ----
    property int volumePercent: 0
    property bool volumeMuted: false
    property bool volumeBusy: false
    property bool muteBusy: false
    property int _lastOsdVolume: -1

    function pingVolumeOsd() {
        // Avoid spam on first poll
        if (root._lastOsdVolume < 0) {
            root._lastOsdVolume = root.volumePercent
            return
        }
        if (root._lastOsdVolume === root.volumePercent && !root.volumeMuted)
            return
        root._lastOsdVolume = root.volumePercent
        root.showVolumeOsd = true
        volOsdHideTimer.restart()
    }

    Timer {
        id: volOsdHideTimer
        interval: 1400
        onTriggered: root.showVolumeOsd = false
    }

    onVolumePercentChanged: root.pingVolumeOsd()
    onVolumeMutedChanged: {
        root.showVolumeOsd = true
        volOsdHideTimer.restart()
    }

    // ---- Wi-Fi / Bluetooth ----
    property bool wifiOn: false
    property string wifiSSID: ""
    property bool wifiBusy: false

    property bool btOn: false
    property bool btBusy: false

    // ---- Brightness ----
    property int brightnessPercent: 0
    property bool brightnessBusy: false

    function volumeGlyph() {
        // Emoji fallback (expanded island, etc.)
        if (volumeMuted) return "🔇";
        if (volumePercent <= 0) return "🔈";
        if (volumePercent < 60) return "🔉";
        return "🔊";
    }
    function volumeIconName() {
        if (volumeMuted || volumePercent <= 0) return "audio-volume-muted"
        if (volumePercent < 30) return "audio-volume-low"
        if (volumePercent < 70) return "audio-volume-medium"
        return "audio-volume-high"
    }
    function networkIconName() {
        return root.wifiOn ? "network-wireless" : "network-wireless-offline"
    }
    function btIconName() {
        return root.btOn ? "bluetooth-active" : "bluetooth-disabled"
    }

    function weatherIconFor(code) {
        if (code === 0) return "☀️";
        if (code <= 2) return "⛅";
        if (code === 3) return "☁️";
        if (code >= 45 && code <= 48) return "🌫️";
        if (code >= 51 && code <= 67) return "🌧️";
        if (code >= 71 && code <= 77) return "❄️";
        if (code >= 80 && code <= 82) return "🌦️";
        if (code >= 95) return "⛈️";
        return "🌡️";
    }

    // ---- Calendar ----
    property bool calendarOpen: false
    property int calYear: now.getFullYear()
    property int calMonth: now.getMonth()
    property var calendarDays: []
    property string calMonthLabel: Qt.formatDate(new Date(calYear, calMonth, 1), "MMMM yyyy")
    readonly property var weekdayLabels: ["Su", "Mo", "Tu", "We", "Th", "Fr", "Sa"]

    function updateCalendarDays() {
        const firstWeekday = new Date(calYear, calMonth, 1).getDay();
        const daysInMonth = new Date(calYear, calMonth + 1, 0).getDate();
        const daysInPrevMonth = new Date(calYear, calMonth, 0).getDate();
        const todayY = now.getFullYear(), todayM = now.getMonth(), todayD = now.getDate();

        let days = [];
        for (let i = firstWeekday - 1; i >= 0; i--) {
            days.push({ day: daysInPrevMonth - i, current: false, today: false });
        }
        for (let d = 1; d <= daysInMonth; d++) {
            days.push({
                day: d,
                current: true,
                today: (calYear === todayY && calMonth === todayM && d === todayD)
            });
        }
        let nextDay = 1;
        while (days.length < 42) {
            days.push({ day: nextDay, current: false, today: false });
            nextDay++;
        }
        calendarDays = days;
    }

    function calNextMonth() {
        calMonth++;
        if (calMonth > 11) { calMonth = 0; calYear++; }
        updateCalendarDays();
    }
    function calPrevMonth() {
        calMonth--;
        if (calMonth < 0) { calMonth = 11; calYear--; }
        updateCalendarDays();
    }
    property bool calFlashToday: false
    Timer {
        id: calFlashTimer
        interval: 700
        onTriggered: root.calFlashToday = false
    }
    function calJumpToday() {
        root.now = new Date()
        calYear = root.now.getFullYear()
        calMonth = root.now.getMonth()
        updateCalendarDays()
        // Brief highlight so it is obvious even when already on this month
        calFlashToday = false
        calFlashToday = true
        calFlashTimer.restart()
    }

    function openBtop() {
        btopLaunchProc.running = false
        btopLaunchProc.running = true
        island.expanded = false
    }

    Process {
        id: btopLaunchProc
        // Prefer kitty; fall back to other terminals
        command: ["bash", "-c",
            "if command -v kitty >/dev/null 2>&1; then exec kitty -e btop; "
            + "elif command -v alacritty >/dev/null 2>&1; then exec alacritty -e btop; "
            + "elif command -v konsole >/dev/null 2>&1; then exec konsole -e btop; "
            + "elif command -v gnome-terminal >/dev/null 2>&1; then exec gnome-terminal -- btop; "
            + "else btop; fi"]
    }

    // ---- Power menu ----
    property bool powerOpen: false
    property string pendingPowerAction: ""
    property bool powerBusy: false

    // ---- Top panel: launcher + workspaces + active title + status ----
    // Compact full-width bar; bottom island stays the Dynamic Island pill.
    // Auto-detected compositor: "plasma" | "hyprland" | "niri" | "unknown"
    property string compositor: "unknown"
    property int kwinDesktopCurrent: 1
    property int kwinDesktopCount: 1
    property string defaultSinkName: ""
    property int batteryPercent: -1
    property bool batteryCharging: false
    property bool hasBattery: false
    property string activeWindowTitle: ""

    // App shortcuts — freedesktop / app-id icon names (theme via IconTheme pragma).
    // Try several names per app; first that resolves wins.
    // desktop: KWin virtual desktop number (1-based). 0 = current desktop.
    property var appShortcuts: [
        { icons: ["google-chrome", "google-chrome-stable", "chromium", "web-browser"],
          cmd: ["google-chrome-stable"], desktop: 1 },
        { icons: ["spotify", "spotify-client", "com.spotify.Client", "Spotify"],
          cmd: ["bash", "-c",
                "if command -v spotify-adblock >/dev/null 2>&1; then exec spotify-adblock; "
                + "elif [ -x /usr/local/bin/spotify-adblock ]; then exec /usr/local/bin/spotify-adblock; "
                + "elif command -v spotify >/dev/null 2>&1; then exec spotify; "
                + "elif command -v flatpak >/dev/null 2>&1 && flatpak list --app 2>/dev/null | grep -qi spotify; then exec flatpak run com.spotify.Client; "
                + "else exec notify-send 'Spotify' 'Not installed' -i spotify; fi"],
          desktop: 2 },
        { icons: ["viber", "com.viber.Viber", "ViberPC"],
          cmd: ["viber"], desktop: 3 },
        { icons: ["zoom", "ZoomWorkplace", "zoom-workplace", "us.zoom.Zoom", "application-x-zoom"],
          cmd: ["zoom"], desktop: 4 },
        { icons: ["org.xfce.thunar", "thunar", "system-file-manager", "folder"],
          cmd: ["thunar"], desktop: 5 },
        { icons: ["kitty", "kitty-terminal", "utilities-terminal", "terminal"],
          cmd: ["kitty"], desktop: 0 },
        { icons: ["signal-desktop", "signal", "org.signal.Signal", "network-workgroup"],
          cmd: ["signal-desktop"], desktop: 0 },
        { icons: ["org.kde.systemsettings", "preferences-system", "settings"],
          cmd: ["systemsettings"], desktop: 0 }
    ]

    function resolveShortcutIcon(icons) {
        if (!icons || icons.length === 0)
            return Quickshell.iconPath("application-x-executable")
        for (let i = 0; i < icons.length; i++) {
            const p = Quickshell.iconPath(icons[i], true)
            if (p && p.length > 0)
                return p
        }
        // Last resort: force first name (may show missing texture) then generic
        const fb = Quickshell.iconPath(icons[0], "application-x-executable")
        return fb || Quickshell.iconPath("application-x-executable")
    }

    // Soft fills for top-panel chips (end-4 / MD3-inspired)
    readonly property color topHoverFill: "#28ffffff"
    readonly property color topActiveFill: "#403b82f6"   // overridden live when theme loads


    function batteryGlyph() {
        if (!root.hasBattery) return ""
        if (root.batteryCharging) return "⚡"
        if (root.batteryPercent >= 80) return "🔋"
        if (root.batteryPercent >= 40) return "🔋"
        if (root.batteryPercent >= 15) return "🪫"
        return "🪫"
    }

    function networkGlyph() {
        return root.wifiOn ? "📶" : "📴"
    }

    function btGlyph() {
        return root.btOn ? "🔵" : "⚪"
    }

    function networkTooltip() {
        const state = root.wifiOn
            ? (root.wifiSSID ? root.wifiSSID : "Connected")
            : "Off"
        return "Wi‑Fi · " + state + "\nLeft-click: networks\nRight-click: radio on/off"
    }

    function btTooltip() {
        return root.btOn
            ? "Bluetooth · On\nClick to turn off"
            : "Bluetooth · Off\nClick to turn on"
    }

    function volumeTooltip() {
        const mute = root.volumeMuted ? " (muted)" : ""
        const sink = root.defaultSinkName ? "\n" + root.defaultSinkName : ""
        return "Volume · " + root.volumePercent + "%" + mute + sink
            + "\nClick icon: mixer · Right: mute\nDrag / scroll slider: adjust"
    }

    function batteryTooltip() {
        if (!root.hasBattery) return "Battery"
        const ch = root.batteryCharging ? " · charging" : ""
        return "Battery · " + root.batteryPercent + "%" + ch
    }

    function clipboardTooltip() {
        return "Clipboard history\nOpens Klipper, CopyQ, or rofi picker"
    }

    function screenshotTooltip() {
        return "Screenshot · region select"
    }

    function notifTooltip() {
        if (root.notifUnreadCount > 0)
            return "Notifications · " + root.notifUnreadCount + " unread\nClick: history"
        return "Notifications\nClick: history"
    }

    function launcherTooltip() {
        return "App launcher\nRofi · search and run"
    }

    function powerLabel(action) {
        switch (action) {
            case "lock": return "Lock the screen";
            case "logout": return "Log out";
            case "suspend": return "Suspend";
            case "reboot": return "Restart the system";
            case "shutdown": return "Shut down the system";
            default: return "";
        }
    }

    PanelWindow {
        id: island

        property string islandEdge: "bottom"

        // Bottom edge: full span when centered; left-only / right-only when aligned
        anchors {
            top: islandEdge === "top"
            bottom: islandEdge === "bottom"
            left: islandEdge === "left"
                  || (islandEdge === "bottom" && root.islandAlign !== "right")
                  || (islandEdge === "top" && root.islandAlign !== "right")
            right: islandEdge === "right"
                   || (islandEdge === "bottom" && root.islandAlign !== "left")
                   || (islandEdge === "top" && root.islandAlign !== "left")
        }
        margins.top: islandEdge === "top" ? 10 : 0
        margins.bottom: islandEdge === "bottom"
            ? ((root.enableAppDock && root.appDockEdge === "bottom") ? 78 : 16)
            : 0
        margins.left: {
            if (islandEdge === "left") return 10
            if (islandEdge === "bottom" && root.islandAlign === "left") return 24
            return 0
        }
        margins.right: {
            if (islandEdge === "right") return 10
            if (islandEdge === "bottom" && root.islandAlign === "right") return 24
            return 0
        }

        exclusiveZone: 0
        color: "transparent"

        property bool expanded: false

        WlrLayershell.keyboardFocus: expanded ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None

        // When autohidden, only the bottom peek strip is interactive
        mask: Region {
            item: (root.islandAutoHide && !root.islandRevealed) ? islandEdgeStrip : pill
        }

        Timer {
            id: islandHideTimer
            interval: 700
            onTriggered: root.islandHovering = false
        }

        // Bottom peek strip to reveal autohidden island
        MouseArea {
            id: islandEdgeStrip
            visible: root.islandAutoHide && island.islandEdge === "bottom"
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            width: {
                if (root.islandAlign === "left") return 220
                if (root.islandAlign === "right") return 220
                return Math.max(pill.width + 60, 200)
            }
            height: 14
            z: 0
            hoverEnabled: true
            acceptedButtons: Qt.NoButton
            anchors.left: root.islandAlign === "left" ? parent.left : undefined
            anchors.right: root.islandAlign === "right" ? parent.right : undefined
            onContainsMouseChanged: {
                if (containsMouse) {
                    islandHideTimer.stop()
                    root.islandHovering = true
                } else if (!islandHoverCatch.containsMouse) {
                    islandHideTimer.restart()
                }
            }
        }

        onExpandedChanged: {
            if (expanded) {
                Qt.callLater(() => pill.forceActiveFocus())
                Qt.callLater(() => sysStatProc.run())
            }
        }

        Component.onCompleted: {
            try {
                if (island.window && island.window.output) {
                    const g = island.window.output.geometry
                    if (g.width > 0) island.screenW = g.width
                    if (g.height > 0) {
                        island.screenH = g.height
                        root.toastScreenH = g.height
                    }
                }
            } catch (e) {}
        }

        property int screenW: 2560
        property int screenH: 1440

        readonly property int pillW: {
            if (expanded) return 680
            if (root.mediaPhaseActive) return 300
            if (root.mediaPlaying) return 210
            return 190
        }
        readonly property int pillH: {
            if (expanded) {
                if (root.calendarOpen) return 340
                if (root.powerOpen) return 280
                if (root.notifHistoryOpen) return 300
                return 310
            }
            return 36
        }
        readonly property real pillR: expanded ? 18 : 18

        // Height tracks pill; width spans anchors when left+right set
        implicitWidth: Math.max(pillW + 48, 240)
        implicitHeight: Math.max(pillH + 24, 48)

        Rectangle {
            id: pill

            width: island.pillW
            height: island.pillH
            anchors.left: {
                if (island.islandEdge === "left") return parent.left
                if ((island.islandEdge === "bottom" || island.islandEdge === "top")
                        && root.islandAlign === "left")
                    return parent.left
                return undefined
            }
            anchors.right: {
                if (island.islandEdge === "right") return parent.right
                if ((island.islandEdge === "bottom" || island.islandEdge === "top")
                        && root.islandAlign === "right")
                    return parent.right
                return undefined
            }
            anchors.horizontalCenter: {
                if (island.islandEdge === "left" || island.islandEdge === "right")
                    return undefined
                if (root.islandAlign === "center")
                    return parent.horizontalCenter
                return undefined
            }
            anchors.top: island.islandEdge === "top" ? parent.top : undefined
            anchors.bottom: island.islandEdge === "bottom" ? parent.bottom : undefined
            anchors.verticalCenter: (island.islandEdge === "left" || island.islandEdge === "right")
                ? parent.verticalCenter : undefined

            // Main pill autohide: slide down off the bottom edge
            opacity: root.islandRevealed ? 0.97 : 0.0
            transform: Translate {
                y: root.islandRevealed ? 0 : (island.pillH + 28)
                Behavior on y {
                    NumberAnimation {
                        duration: root.animCollapseMs
                        easing.type: Easing.OutCubic
                    }
                }
            }
            Behavior on opacity {
                NumberAnimation { duration: 180; easing.type: Easing.OutCubic }
            }

            Behavior on width {
                NumberAnimation {
                    duration: island.expanded ? root.animExpandMs : root.animCollapseMs
                    easing.type: Easing.OutCubic
                }
            }
            Behavior on height {
                NumberAnimation {
                    duration: island.expanded ? root.animExpandMs : root.animCollapseMs
                    easing.type: Easing.OutCubic
                }
            }

            radius: island.pillR
            color: root.theme.background
            border.color: root.theme.border
            border.width: 1

            MouseArea {
                id: islandHoverCatch
                anchors.fill: parent
                z: -1
                hoverEnabled: true
                acceptedButtons: Qt.NoButton
                onContainsMouseChanged: {
                    if (containsMouse) {
                        islandHideTimer.stop()
                        root.islandHovering = true
                    } else if (root.islandAutoHide) {
                        islandHideTimer.restart()
                    }
                }
            }

            focus: true
            Keys.onEscapePressed: {
                if (root.wallpaperPickerOpen) { root.closeWallpaperPicker(); return; }
                if (root.calendarOpen) { root.calendarOpen = false; return; }
                if (root.powerOpen) { root.powerOpen = false; root.pendingPowerAction = ""; return; }
                if (root.notifHistoryOpen) { root.notifHistoryOpen = false; return; }
                if (root.settingsOpen) { root.settingsOpen = false; return; }
                if (island.expanded) { island.expanded = false; return; }
            }

            Behavior on radius {
                NumberAnimation {
                    duration: island.expanded ? root.animExpandMs : root.animCollapseMs
                    easing.type: Easing.OutCubic
                }
            }

            layer.enabled: true
            layer.effect: MultiEffect {
                shadowEnabled: true
                shadowColor: "#000000"
                shadowOpacity: 0.28
                shadowBlur: 0.35
                shadowVerticalOffset: 4
            }

            // ---- Collapsed row (crossfade: clock/weather ↔ media) ----
            Item {
                anchors.fill: parent
                anchors.leftMargin: 12
                anchors.rightMargin: 12
                visible: !island.expanded
                clip: true

                MouseArea {
                    anchors.fill: parent
                    z: 0
                    onClicked: island.expanded = true
                }

                // ===== Layer A: clock + weather (+ tiny eq when media plays but clock shown) =====
                Item {
                    id: idleClockLayer
                    anchors.fill: parent
                    opacity: root.idleClockOpacity
                    visible: opacity > 0.01
                    z: 1
                    Behavior on opacity {
                        NumberAnimation {
                            duration: root.animCrossfadeMs
                            easing.type: Easing.InOutCubic
                        }
                    }

                    Item {
                        id: eqContainer
                        width: 18
                        height: 13
                        anchors.left: parent.left
                        anchors.verticalCenter: parent.verticalCenter
                        visible: root.mediaPlaying
                        opacity: 0.9

                        Rectangle {
                            x: 0; width: 3; radius: 1.5; color: "#f87171"
                            anchors.bottom: parent.bottom
                            height: root.eq1
                            Behavior on height { NumberAnimation { duration: root.animEqMs; easing.type: Easing.InOutSine } }
                        }
                        Rectangle {
                            x: 5; width: 3; radius: 1.5; color: "#fbbf24"
                            anchors.bottom: parent.bottom
                            height: root.eq2
                            Behavior on height { NumberAnimation { duration: root.animEqMs; easing.type: Easing.InOutSine } }
                        }
                        Rectangle {
                            x: 10; width: 3; radius: 1.5; color: "#4ade80"
                            anchors.bottom: parent.bottom
                            height: root.eq3
                            Behavior on height { NumberAnimation { duration: root.animEqMs; easing.type: Easing.InOutSine } }
                        }
                        Rectangle {
                            x: 15; width: 3; radius: 1.5; color: "#60a5fa"
                            anchors.bottom: parent.bottom
                            height: root.eq4
                            Behavior on height { NumberAnimation { duration: root.animEqMs; easing.type: Easing.InOutSine } }
                        }
                    }

                    Text {
                        text: root.clockRichText
                        textFormat: Text.StyledText
                        color: root.theme.onSurface
                        font.pixelSize: 12
                        font.weight: Font.DemiBold
                        font.family: "monospace"
                        anchors.centerIn: parent
                    }

                    Row {
                        spacing: 4
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        Text { text: root.weatherGlyph; font.pixelSize: 13 }
                        Text {
                            text: root.tempC !== 0 || !root.weatherBusy ? Math.round(root.tempC) + "°" : ""
                            color: "#a1a1aa"
                            font.pixelSize: 11
                        }
                    }
                }

                // ===== Layer B: now playing =====
                Item {
                    id: mediaPhaseRow
                    anchors.fill: parent
                    opacity: root.idleMediaOpacity
                    visible: opacity > 0.01
                    z: 2
                    Behavior on opacity {
                        NumberAnimation {
                            duration: root.animCrossfadeMs
                            easing.type: Easing.InOutCubic
                        }
                    }

                    Item {
                        id: eqMini
                        width: 14
                        height: 13
                        anchors.left: parent.left
                        anchors.verticalCenter: parent.verticalCenter

                        Rectangle {
                            x: 0; width: 3; radius: 1.5; color: "#f87171"
                            anchors.bottom: parent.bottom
                            height: root.eq1
                            Behavior on height { NumberAnimation { duration: root.animEqMs; easing.type: Easing.InOutSine } }
                        }
                        Rectangle {
                            x: 5; width: 3; radius: 1.5; color: "#4ade80"
                            anchors.bottom: parent.bottom
                            height: root.eq3
                            Behavior on height { NumberAnimation { duration: root.animEqMs; easing.type: Easing.InOutSine } }
                        }
                        Rectangle {
                            x: 10; width: 3; radius: 1.5; color: "#60a5fa"
                            anchors.bottom: parent.bottom
                            height: root.eq4
                            Behavior on height { NumberAnimation { duration: root.animEqMs; easing.type: Easing.InOutSine } }
                        }
                    }

                    Text {
                        text: root.activePlayer
                              ? ((root.activePlayer.trackTitle || "Unknown")
                                 + (root.activePlayer.trackArtist
                                    ? " — " + root.activePlayer.trackArtist : ""))
                              : ""
                        color: root.theme.onSurface
                        font.pixelSize: 11
                        elide: Text.ElideRight
                        anchors.left: eqMini.right
                        anchors.leftMargin: 10
                        anchors.right: mediaPhaseControls.left
                        anchors.rightMargin: 8
                        anchors.verticalCenter: parent.verticalCenter
                    }

                    Row {
                        id: mediaPhaseControls
                        spacing: 6
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        z: 3

                        Text {
                            text: "⏮"
                            font.pixelSize: 11
                            color: "#a1a1aa"
                            MouseArea {
                                anchors.fill: parent
                                anchors.margins: -4
                                onClicked: {
                                    if (root.activePlayer && root.activePlayer.canGoPrevious)
                                        root.activePlayer.previous()
                                }
                            }
                        }
                        Text {
                            text: root.activePlayer && root.activePlayer.isPlaying ? "⏸" : "▶"
                            font.pixelSize: 11
                            color: root.theme.onSurface
                            MouseArea {
                                anchors.fill: parent
                                anchors.margins: -4
                                onClicked: {
                                    if (root.activePlayer && root.activePlayer.canTogglePlaying)
                                        root.activePlayer.togglePlaying()
                                }
                            }
                        }
                        Text {
                            text: "⏭"
                            font.pixelSize: 11
                            color: "#a1a1aa"
                            MouseArea {
                                anchors.fill: parent
                                anchors.margins: -4
                                onClicked: {
                                    if (root.activePlayer && root.activePlayer.canGoNext)
                                        root.activePlayer.next()
                                }
                            }
                        }
                    }
                }
            }

            // ---- Notification bubble (phone Dynamic Island style) ----
            // Progress bar is pinned to the bottom edge so it never escapes the pill.
            Item {
                anchors.fill: parent
                visible: false /* notifs are toast-only */
                clip: true

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 14
                    anchors.rightMargin: 12
                    anchors.topMargin: 8
                    anchors.bottomMargin: 10
                    spacing: 10

                    // App icon
                    Rectangle {
                        width: 36; height: 36; radius: 10
                        color: "#222226"
                        Layout.alignment: Qt.AlignVCenter
                        Text {
                            anchors.centerIn: parent
                            text: root.notifIconFor(root.currentNotif)
                            font.pixelSize: 18
                            visible: !(iconImg.status === Image.Ready)
                        }
                        Image {
                            id: iconImg
                            anchors.centerIn: parent
                            width: 24; height: 24
                            visible: status === Image.Ready
                            source: {
                                if (!root.currentNotif) return ""
                                const a = root.currentNotif.appIcon || ""
                                if (a.startsWith("file:") || a.startsWith("image:") || a.startsWith("/"))
                                    return a
                                return Quickshell.iconPath(a, true) || ""
                            }
                            fillMode: Image.PreserveAspectFit
                            smooth: true
                            asynchronous: true
                        }
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        Layout.alignment: Qt.AlignVCenter
                        spacing: 1

                        Text {
                            text: root.currentNotif
                                  ? (root.currentNotif.appName || "Notification") : ""
                            color: "#a1a1aa"
                            font.pixelSize: 9
                            font.weight: Font.Medium
                            elide: Text.ElideRight
                            Layout.fillWidth: true
                        }
                        Text {
                            text: root.currentNotif
                                  ? (root.currentNotif.summary || "") : ""
                            color: root.theme.onSurface
                            font.pixelSize: 12
                            font.weight: Font.DemiBold
                            elide: Text.ElideRight
                            Layout.fillWidth: true
                            maximumLineCount: 1
                        }
                        Text {
                            visible: !!(root.currentNotif && root.currentNotif.body)
                            text: root.currentNotif ? (root.currentNotif.body || "") : ""
                            color: "#a1a1aa"
                            font.pixelSize: 10
                            elide: Text.ElideRight
                            maximumLineCount: 1
                            Layout.fillWidth: true
                        }
                    }

                    Text {
                        text: "✕"
                        color: "#71717a"
                        font.pixelSize: 13
                        Layout.alignment: Qt.AlignVCenter
                        MouseArea {
                            anchors.fill: parent
                            anchors.margins: -8
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.dismissCurrentNotif()
                        }
                    }
                }

                // Bottom-edge countdown — always inside the rounded pill
                Rectangle {
                    id: notifTrack
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    anchors.leftMargin: 16
                    anchors.rightMargin: 16
                    anchors.bottomMargin: 5
                    height: 2
                    radius: 1
                    color: "#232327"
                    Rectangle {
                        id: notifBar
                        height: parent.height
                        radius: 1
                        color: root.theme.primary
                        width: parent.width
                    }
                    NumberAnimation {
                        id: notifCountdownAnim
                        target: notifBar
                        property: "width"
                        to: 0
                        easing.type: Easing.Linear
                    }
                }

                MouseArea {
                    anchors.fill: parent
                    z: -1
                    onClicked: {
                        root.invokeDefaultAction()
                        island.expanded = true
                        root.notifHistoryOpen = true
                        root.notifSeenCount = root.notifHistory.length
                    }
                }
            }

            // ---- EXPANDED CONTENT — dense compact ----
            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 8
                spacing: 5
                visible: island.expanded && !root.calendarOpen && !root.powerOpen
                         && !root.notifHistoryOpen && !root.wallpaperPickerOpen
                opacity: island.expanded ? 1 : 0
                Behavior on opacity {
                    NumberAnimation {
                        duration: root.animExpandMs * 0.55
                        easing.type: Easing.OutCubic
                    }
                }

                // ===== Header: clock · weather · close =====
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    ColumnLayout {
                        spacing: 2
                        Text {
                            text: root.clockRichText
                            textFormat: Text.StyledText
                            color: root.theme.onSurface
                            font.family: "monospace"
                            font.pixelSize: 13
                            font.weight: Font.DemiBold
                        }
                        Text {
                            text: root.dateStr
                            color: "#71717a"
                            font.pixelSize: 9
                        }
                    }

                    Item { Layout.fillWidth: true }

                    ColumnLayout {
                        spacing: 2
                        Layout.alignment: Qt.AlignVCenter
                        RowLayout {
                            spacing: 8
                            Layout.alignment: Qt.AlignRight
                            Text { text: root.weatherGlyph; font.pixelSize: 13 }
                            Text {
                                text: root.tempC !== 0 || !root.weatherBusy
                                      ? (Math.round(root.tempC) + "°C") : "…"
                                color: root.theme.onSurface
                                font.pixelSize: 12
                                font.weight: Font.DemiBold
                            }
                        }
                        Text {
                            text: root.cityName
                                  ? ((root.weatherText && root.weatherText !== "Loading weather…"
                                      ? root.weatherText + " · " : "") + root.cityName)
                                  : (root.weatherText || "")
                            color: "#71717a"
                            font.pixelSize: 10
                            elide: Text.ElideRight
                            Layout.alignment: Qt.AlignRight
                            horizontalAlignment: Text.AlignRight
                        }
                    }

                    Text {
                        text: "✕"
                        color: "#71717a"
                        font.pixelSize: 13
                        Layout.alignment: Qt.AlignTop
                        MouseArea {
                            anchors.fill: parent
                            anchors.margins: -6
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                island.expanded = false
                                root.calendarOpen = false
                                root.powerOpen = false
                                root.pendingPowerAction = ""
                                root.notifHistoryOpen = false
                                root.settingsOpen = false
                            }
                        }
                    }
                }

                // ===== Three cards: Controls · Media · Wallpaper =====
                RowLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    spacing: 6

                    // ----- Controls -----
                    Rectangle {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        Layout.preferredWidth: 1
                        Layout.minimumHeight: 110
                        radius: 10
                        color: "#121214"
                        border.color: root.theme.border
                        border.width: 1
                        clip: true

                        ColumnLayout {
                            anchors.fill: parent
                            anchors.margins: 5
                            spacing: 3
                            clip: true

                            ColumnLayout {
                                spacing: 2
                                Layout.alignment: Qt.AlignHCenter
                                Text {
                                    text: "☀"
                                    font.pixelSize: 14
                                    color: root.theme.primary
                                    Layout.alignment: Qt.AlignHCenter
                                }
                                Text {
                                    text: "Controls"
                                    color: root.theme.onSurface
                                    font.pixelSize: 11
                                    font.weight: Font.DemiBold
                                    Layout.alignment: Qt.AlignHCenter
                                }
                                Rectangle {
                                    width: 24; height: 2; radius: 1
                                    color: root.theme.primary
                                    Layout.alignment: Qt.AlignHCenter
                                }
                            }

                            // Wi-Fi
                            Item {
                                Layout.fillWidth: true
                                implicitHeight: 22
                                RowLayout {
                                    anchors.fill: parent
                                    spacing: 8
                                    Text { text: "📶"; font.pixelSize: 13 }
                                    Text {
                                        text: root.wifiOn ? (root.wifiSSID || "On") : "Off"
                                        color: root.wifiOn ? root.theme.onSurface : "#71717a"
                                        font.pixelSize: 11
                                        Layout.fillWidth: true
                                        elide: Text.ElideRight
                                    }
                                }
                                MouseArea {
                                    anchors.fill: parent
                                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: (m) => {
                                        if (m.button === Qt.RightButton) wifiToggleProc.run()
                                        else wifiPickerProc.run()
                                    }
                                }
                            }

                            // Bluetooth
                            Item {
                                Layout.fillWidth: true
                                implicitHeight: 22
                                RowLayout {
                                    anchors.fill: parent
                                    spacing: 8
                                    Text { text: "🔵"; font.pixelSize: 13 }
                                    Text {
                                        text: root.btOn ? "On" : "Off"
                                        color: root.btOn ? root.theme.onSurface : "#71717a"
                                        font.pixelSize: 11
                                        Layout.fillWidth: true
                                    }
                                }
                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: btToggleProc.run()
                                }
                            }

                            // Volume
                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 6
                                Text { text: root.volumeGlyph(); font.pixelSize: 13 }
                                IslandSlider {
                                    id: volumeSlider
                                    Layout.fillWidth: true
                                    fillColor: root.theme.primary
                                    onCommitted: (v) => volumeSetProc.run(Math.round(v * 100))
                                }
                                Text {
                                    text: root.volumePercent + "%"
                                    color: "#a1a1aa"
                                    font.pixelSize: 9
                                    Layout.preferredWidth: 28
                                }
                            }
                            Connections {
                                target: root
                                function onVolumePercentChanged() {
                                    if (!volumeSlider.dragging)
                                        volumeSlider.value = root.volumePercent / 100
                                }
                            }

                            // Brightness
                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 6
                                Text { text: "🔆"; font.pixelSize: 13 }
                                IslandSlider {
                                    id: brightnessSlider
                                    Layout.fillWidth: true
                                    fillColor: "#f5b942"
                                    onCommitted: (v) => brightnessSetProc.run(Math.round(v * 100))
                                }
                                Text {
                                    text: root.brightnessPercent + "%"
                                    color: "#a1a1aa"
                                    font.pixelSize: 9
                                    Layout.preferredWidth: 28
                                }
                            }
                            Connections {
                                target: root
                                function onBrightnessPercentChanged() {
                                    if (!brightnessSlider.dragging)
                                        brightnessSlider.value = root.brightnessPercent / 100
                                }
                            }

                            Item { Layout.fillHeight: true }

                            // Quick links
                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 6
                                Rectangle {
                                    Layout.fillWidth: true
                                    height: 28; radius: 8
                                    color: powerMouse.containsMouse ? "#1c1c1f" : "transparent"
                                    border.color: root.theme.border; border.width: 1
                                    Text {
                                        anchors.centerIn: parent
                                        text: "⏻ Power"
                                        color: root.theme.onSurface
                                        font.pixelSize: 10
                                    }
                                    MouseArea {
                                        id: powerMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            root.powerOpen = true
                                            root.pendingPowerAction = ""
                                            root.calendarOpen = false
                                            root.notifHistoryOpen = false
                                        }
                                    }
                                }
                                Rectangle {
                                    Layout.fillWidth: true
                                    height: 28; radius: 8
                                    color: notifOpenMouse.containsMouse ? "#1c1c1f" : "transparent"
                                    border.color: root.theme.border; border.width: 1
                                    Row {
                                        anchors.centerIn: parent
                                        spacing: 4
                                        Text { text: "🔔"; font.pixelSize: 10 }
                                        Text {
                                            text: root.notifUnreadCount > 0
                                                  ? String(root.notifUnreadCount) : "Notifs"
                                            color: root.theme.onSurface
                                            font.pixelSize: 10
                                        }
                                    }
                                    MouseArea {
                                        id: notifOpenMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            root.notifHistoryOpen = true
                                            root.notifSeenCount = root.notifHistory.length
                                            root.calendarOpen = false
                                            root.powerOpen = false
                                        }
                                    }
                                }
                                Rectangle {
                                    Layout.fillWidth: true
                                    height: 28; radius: 8
                                    color: calOpenMouse.containsMouse ? "#1c1c1f" : "transparent"
                                    border.color: root.theme.border; border.width: 1
                                    Text {
                                        anchors.centerIn: parent
                                        text: "📅"
                                        font.pixelSize: 12
                                    }
                                    MouseArea {
                                        id: calOpenMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            if (!root.calendarOpen) root.calJumpToday()
                                            root.calendarOpen = true
                                            root.powerOpen = false
                                            root.notifHistoryOpen = false
                                            root.settingsOpen = false
                                        }
                                    }
                                }
                                Rectangle {
                                    Layout.fillWidth: true
                                    height: 28; radius: 8
                                    color: settingsOpenMouse.containsMouse ? "#1c1c1f" : "transparent"
                                    border.color: root.theme.border; border.width: 1
                                    Text {
                                        anchors.centerIn: parent
                                        text: "⚙"
                                        color: "#e4e4e7"
                                        font.pixelSize: 13
                                    }
                                    MouseArea {
                                        id: settingsOpenMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            root.settingsOpen = !root.settingsOpen
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // ----- Media -----
                    Rectangle {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        Layout.preferredWidth: 1
                        Layout.minimumHeight: 110
                        radius: 12
                        color: "#121214"
                        border.color: root.theme.border
                        border.width: 1
                        clip: true

                        ColumnLayout {
                            anchors.fill: parent
                            anchors.margins: 10
                            spacing: 6

                            Text {
                                text: "Media"
                                color: "#71717a"
                                font.pixelSize: 11
                                font.weight: Font.Medium
                                Layout.alignment: Qt.AlignHCenter
                            }

                            Rectangle {
                                Layout.alignment: Qt.AlignHCenter
                                width: 56; height: 56; radius: 10
                                color: "#1a1a1d"
                                border.color: "#2c2c30"; border.width: 1
                                clip: true
                                Image {
                                    anchors.fill: parent
                                    source: (root.activePlayer && root.activePlayer.trackArtUrl)
                                            ? root.activePlayer.trackArtUrl : ""
                                    visible: !!(root.activePlayer && root.activePlayer.trackArtUrl)
                                    fillMode: Image.PreserveAspectCrop
                                    asynchronous: true
                                }
                                Text {
                                    anchors.centerIn: parent
                                    text: "🎵"
                                    font.pixelSize: 20
                                    visible: !(root.activePlayer && root.activePlayer.trackArtUrl)
                                }
                            }

                            Text {
                                text: root.activePlayer
                                      ? (root.activePlayer.trackTitle || "Nothing playing")
                                      : "Nothing playing"
                                color: root.theme.onSurface
                                font.pixelSize: 12
                                font.weight: Font.DemiBold
                                elide: Text.ElideRight
                                Layout.fillWidth: true
                                horizontalAlignment: Text.AlignHCenter
                            }
                            Text {
                                text: root.activePlayer ? (root.activePlayer.trackArtist || "") : ""
                                color: "#71717a"
                                font.pixelSize: 10
                                elide: Text.ElideRight
                                Layout.fillWidth: true
                                horizontalAlignment: Text.AlignHCenter
                            }

                            Item { Layout.fillHeight: true }

                            RowLayout {
                                Layout.alignment: Qt.AlignHCenter
                                spacing: 14
                                Text {
                                    text: "⏮"
                                    font.pixelSize: 16
                                    color: "#a1a1aa"
                                    MouseArea {
                                        anchors.fill: parent
                                        anchors.margins: -6
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: if (root.activePlayer && root.activePlayer.canGoPrevious)
                                                       root.activePlayer.previous()
                                    }
                                }
                                Rectangle {
                                    width: 40; height: 40; radius: 20
                                    color: root.theme.primary
                                    Text {
                                        anchors.centerIn: parent
                                        text: root.activePlayer && root.activePlayer.isPlaying ? "⏸" : "▶"
                                        color: "#ffffff"
                                        font.pixelSize: 14
                                    }
                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: if (root.activePlayer && root.activePlayer.canTogglePlaying)
                                                       root.activePlayer.togglePlaying()
                                    }
                                }
                                Text {
                                    text: "⏭"
                                    font.pixelSize: 16
                                    color: "#a1a1aa"
                                    MouseArea {
                                        anchors.fill: parent
                                        anchors.margins: -6
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: if (root.activePlayer && root.activePlayer.canGoNext)
                                                       root.activePlayer.next()
                                    }
                                }
                            }
                        }
                    }

                    // ----- Wallpaper -----
                    Rectangle {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        Layout.preferredWidth: 1
                        Layout.minimumHeight: 110
                        radius: 12
                        color: "#121214"
                        border.color: root.theme.border
                        border.width: 1
                        clip: true

                        ColumnLayout {
                            anchors.fill: parent
                            anchors.margins: 10
                            spacing: 6

                            ColumnLayout {
                                spacing: 2
                                Layout.alignment: Qt.AlignHCenter
                                Text {
                                    text: "🖼"
                                    font.pixelSize: 14
                                    color: root.theme.primary
                                    Layout.alignment: Qt.AlignHCenter
                                }
                                Text {
                                    text: "Wallpaper"
                                    color: root.theme.onSurface
                                    font.pixelSize: 11
                                    font.weight: Font.DemiBold
                                    Layout.alignment: Qt.AlignHCenter
                                }
                                Rectangle {
                                    width: 24; height: 2; radius: 1
                                    color: root.theme.primary
                                    Layout.alignment: Qt.AlignHCenter
                                }
                            }

                            Rectangle {
                                Layout.alignment: Qt.AlignHCenter
                                width: 96; height: 60; radius: 10
                                color: "#1a1a1d"
                                border.color: wpCardMouse.containsMouse ? root.theme.primary : "#2c2c30"
                                border.width: 1
                                clip: true
                                Image {
                                    anchors.fill: parent
                                    source: root.fileUrl(root.wallpaperPath)
                                    fillMode: Image.PreserveAspectCrop
                                    asynchronous: true
                                    visible: root.wallpaperPath !== ""
                                    cache: false
                                }
                                Text {
                                    anchors.centerIn: parent
                                    text: "🎨"
                                    visible: root.wallpaperPath === ""
                                    font.pixelSize: 20
                                }
                                MouseArea {
                                    id: wpCardMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.openWallpaperPicker()
                                }
                            }

                            Row {
                                Layout.alignment: Qt.AlignHCenter
                                spacing: 6
                                Rectangle {
                                    width: 8; height: 8; radius: 4
                                    color: root.varietyRunning ? "#4ade80" : "#f87171"
                                }
                                Text {
                                    text: root.varietyRunning ? "Variety on" : "Variety off"
                                    color: "#71717a"
                                    font.pixelSize: 9
                                }
                            }

                            Item { Layout.fillHeight: true }

                            RowLayout {
                                Layout.alignment: Qt.AlignHCenter
                                spacing: 8
                                IslandButton {
                                    label: "◀"; width: 28; height: 28
                                    onActivated: varietyCmd.run("--previous")
                                }
                                IslandButton {
                                    label: root.varietyPaused ? "▶" : "⏸"; width: 28; height: 28
                                    onActivated: varietyCmd.run(root.varietyPaused ? "--resume" : "--pause")
                                }
                                IslandButton {
                                    label: "▶"; width: 28; height: 28
                                    onActivated: varietyCmd.run("--next")
                                }
                                IslandButton {
                                    label: "🗑"; width: 28; height: 28
                                    onActivated: varietyCmd.run("--trash")
                                }
                                IslandButton {
                                    label: "★"; width: 28; height: 28
                                    onActivated: varietyCmd.run("--favorite")
                                }
                            }
                        }
                    }
                }

                // ===== System strip (click → kitty + btop) =====
                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 28
                    radius: 14
                    color: sysStripMouse.containsMouse ? "#1a1a1e" : "#121214"
                    border.color: root.theme.border
                    border.width: 1
                    Behavior on color { ColorAnimation { duration: 120 } }

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 14
                        anchors.rightMargin: 14
                        spacing: 12
                        z: 0

                        Text { text: "🖥"; font.pixelSize: 13 }
                        Text {
                            text: "System"
                            color: root.theme.onSurface
                            font.pixelSize: 11
                            font.weight: Font.DemiBold
                        }
                        Rectangle { width: 1; height: 14; color: root.theme.divider; opacity: 0.5 }

                        RowLayout {
                            spacing: 6
                            Text { text: "CPU"; color: "#71717a"; font.pixelSize: 10 }
                            Rectangle {
                                Layout.preferredWidth: 48; height: 4; radius: 2; color: "#232327"
                                Rectangle {
                                    width: parent.width * Math.min(1, root.sysCpu / 100)
                                    height: parent.height; radius: 2
                                    color: root.sysBarColor(root.sysCpu)
                                    Behavior on width { NumberAnimation { duration: 350 } }
                                }
                            }
                            Text {
                                text: Math.round(root.sysCpu) + "%"
                                color: root.theme.onSurface
                                font.pixelSize: 10
                                font.family: "monospace"
                            }
                        }
                        RowLayout {
                            spacing: 6
                            Text { text: "RAM"; color: "#71717a"; font.pixelSize: 10 }
                            Rectangle {
                                Layout.preferredWidth: 48; height: 4; radius: 2; color: "#232327"
                                Rectangle {
                                    width: parent.width * Math.min(1, root.sysRamPercent / 100)
                                    height: parent.height; radius: 2
                                    color: root.sysBarColor(root.sysRamPercent)
                                    Behavior on width { NumberAnimation { duration: 350 } }
                                }
                            }
                            Text {
                                text: Math.round(root.sysRamPercent) + "%"
                                color: root.theme.onSurface
                                font.pixelSize: 10
                                font.family: "monospace"
                            }
                        }
                        RowLayout {
                            spacing: 6
                            Text { text: "Disk"; color: "#71717a"; font.pixelSize: 10 }
                            Rectangle {
                                Layout.preferredWidth: 48; height: 4; radius: 2; color: "#232327"
                                Rectangle {
                                    width: parent.width * Math.min(1, root.sysDiskPercent / 100)
                                    height: parent.height; radius: 2
                                    color: root.sysBarColor(root.sysDiskPercent)
                                    Behavior on width { NumberAnimation { duration: 350 } }
                                }
                            }
                            Text {
                                text: Math.round(root.sysDiskPercent) + "%"
                                color: root.theme.onSurface
                                font.pixelSize: 10
                                font.family: "monospace"
                            }
                        }
                        Item { Layout.fillWidth: true }
                        Text {
                            visible: root.sysPowerWatts >= 0
                            text: "⚡ " + root.sysPowerWatts.toFixed(1) + " W"
                            color: "#a1a1aa"
                            font.pixelSize: 10
                            font.family: "monospace"
                        }
                        Text {
                            text: "↗"
                            color: "#52525b"
                            font.pixelSize: 11
                        }
                    }

                    MouseArea {
                        id: sysStripMouse
                        anchors.fill: parent
                        z: 2
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.openBtop()
                    }
                }
            }

            // ---- POWER MENU PAGE — large circular actions + confirm ----
            Item {
                anchors.fill: parent
                anchors.margins: 16
                visible: island.expanded && root.powerOpen

                ColumnLayout {
                    anchors.fill: parent
                    spacing: 14

                    RowLayout {
                        Layout.fillWidth: true
                        Text {
                            text: "Power"
                            color: root.theme.onSurface
                            font.pixelSize: 15
                            font.weight: Font.DemiBold
                            Layout.fillWidth: true
                        }
                        Text {
                            text: "✕"
                            color: "#71717a"
                            font.pixelSize: 14
                            MouseArea {
                                anchors.fill: parent
                                anchors.margins: -8
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    root.powerOpen = false
                                    root.pendingPowerAction = ""
                                }
                            }
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        height: 1
                        color: root.theme.divider
                        opacity: 0.8
                    }

                    Item {
                        Layout.fillWidth: true
                        Layout.fillHeight: true

                        // Action grid
                        ColumnLayout {
                            anchors.centerIn: parent
                            spacing: 18
                            visible: root.pendingPowerAction === ""
                            width: parent.width

                            Text {
                                text: "What do you want to do?"
                                color: "#71717a"
                                font.pixelSize: 11
                                Layout.alignment: Qt.AlignHCenter
                            }

                            // Row 1: session
                            RowLayout {
                                Layout.alignment: Qt.AlignHCenter
                                spacing: 16
                                PowerOption {
                                    icon: "🔒"; optLabel: "Lock"; accent: root.theme.primary
                                    onActivated: root.pendingPowerAction = "lock"
                                }
                                PowerOption {
                                    icon: "🚪"; optLabel: "Logout"; accent: root.theme.primary
                                    onActivated: root.pendingPowerAction = "logout"
                                }
                                PowerOption {
                                    icon: "💤"; optLabel: "Suspend"; accent: root.theme.primary
                                    onActivated: root.pendingPowerAction = "suspend"
                                }
                            }

                            // Row 2: machine (destructive)
                            RowLayout {
                                Layout.alignment: Qt.AlignHCenter
                                spacing: 16
                                PowerOption {
                                    icon: "🔄"; optLabel: "Reboot"; accent: "#f59e0b"
                                    onActivated: root.pendingPowerAction = "reboot"
                                }
                                PowerOption {
                                    icon: "⏻"; optLabel: "Shutdown"; accent: "#ef4444"
                                    onActivated: root.pendingPowerAction = "shutdown"
                                }
                            }
                        }

                        // Confirm step
                        ColumnLayout {
                            anchors.centerIn: parent
                            spacing: 18
                            visible: root.pendingPowerAction !== ""
                            width: Math.min(parent.width, 320)

                            Rectangle {
                                Layout.alignment: Qt.AlignHCenter
                                width: 72; height: 72; radius: 36
                                color: "#1a1a1d"
                                border.width: 2
                                border.color: {
                                    const a = root.pendingPowerAction
                                    if (a === "shutdown") return "#ef4444"
                                    if (a === "reboot") return "#f59e0b"
                                    return root.theme.primary
                                }
                                Text {
                                    anchors.centerIn: parent
                                    font.pixelSize: 20
                                    text: {
                                        switch (root.pendingPowerAction) {
                                        case "lock": return "🔒"
                                        case "logout": return "🚪"
                                        case "suspend": return "💤"
                                        case "reboot": return "🔄"
                                        case "shutdown": return "⏻"
                                        default: return "⏻"
                                        }
                                    }
                                }
                            }

                            Text {
                                text: root.powerLabel(root.pendingPowerAction) + "?"
                                color: root.theme.onSurface
                                font.pixelSize: 16
                                font.weight: Font.DemiBold
                                Layout.alignment: Qt.AlignHCenter
                                horizontalAlignment: Text.AlignHCenter
                            }

                            Text {
                                text: root.pendingPowerAction === "shutdown" || root.pendingPowerAction === "reboot"
                                      ? "Unsaved work may be lost."
                                      : "You can cancel and go back."
                                color: "#71717a"
                                font.pixelSize: 11
                                Layout.alignment: Qt.AlignHCenter
                            }

                            RowLayout {
                                spacing: 12
                                Layout.alignment: Qt.AlignHCenter

                                Rectangle {
                                    width: 120; height: 40; radius: 20
                                    color: confirmCancel.containsMouse ? "#252528" : "#19191c"
                                    border.color: root.theme.border
                                    border.width: 1
                                    Behavior on color { ColorAnimation { duration: 120 } }
                                    Text {
                                        anchors.centerIn: parent
                                        text: "Cancel"
                                        color: "#a1a1aa"
                                        font.pixelSize: 13
                                    }
                                    MouseArea {
                                        id: confirmCancel
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: root.pendingPowerAction = ""
                                    }
                                }
                                Rectangle {
                                    width: 120; height: 40; radius: 20
                                    color: {
                                        if (root.powerBusy) return "#3f3f46"
                                        if (root.pendingPowerAction === "shutdown") return "#7f1d1d"
                                        if (root.pendingPowerAction === "reboot") return "#92400e"
                                        return root.theme.primary
                                    }
                                    border.color: {
                                        if (root.pendingPowerAction === "shutdown") return "#991b1b"
                                        if (root.pendingPowerAction === "reboot") return "#b45309"
                                        return "transparent"
                                    }
                                    border.width: 1
                                    opacity: root.powerBusy ? 0.6 : 1.0
                                    Text {
                                        anchors.centerIn: parent
                                        text: root.powerBusy ? "…" : "Confirm"
                                        color: "#ffffff"
                                        font.pixelSize: 13
                                        font.weight: Font.DemiBold
                                    }
                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        enabled: !root.powerBusy
                                        onClicked: powerActionProc.run(root.pendingPowerAction)
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // Wallpaper carousel lives in full-screen overlay (see WallpaperPicker)

            
            // ---- CALENDAR PAGE - Centered ----
            Item {
                anchors.fill: parent
                anchors.margins: 14
                visible: island.expanded && root.calendarOpen

                ColumnLayout {
                    anchors.fill: parent
                    spacing: 10

                    // Single clean header: ‹  Month Year  › …… ✕
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        IslandButton {
                            label: "‹"
                            width: 32
                            height: 32
                            onActivated: root.calPrevMonth()
                        }

                        Item {
                            Layout.fillWidth: true
                            height: 32
                            Row {
                                anchors.centerIn: parent
                                spacing: 8
                                Text {
                                    text: "📅"
                                    font.pixelSize: 14
                                    anchors.verticalCenter: parent.verticalCenter
                                }
                                Text {
                                    text: root.calMonthLabel
                                    color: root.theme.onSurface
                                    font.pixelSize: 15
                                    font.weight: Font.DemiBold
                                    anchors.verticalCenter: parent.verticalCenter
                                }
                            }
                        }

                        IslandButton {
                            label: "›"
                            width: 32
                            height: 32
                            onActivated: root.calNextMonth()
                        }

                        Text {
                            text: "✕"
                            color: "#71717a"
                            font.pixelSize: 14
                            Layout.leftMargin: 4
                            MouseArea {
                                anchors.fill: parent
                                anchors.margins: -8
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.calendarOpen = false
                            }
                        }
                    }

                    Rectangle { Layout.fillWidth: true; height: 1; color: root.theme.divider }

                    // Calendar grid
                    Item {
                        Layout.fillWidth: true
                        Layout.fillHeight: true

                        ColumnLayout {
                            anchors.centerIn: parent
                            spacing: 10

                            // Weekday header — same cell size as day grid (Row not RowLayout)
                            Row {
                                Layout.alignment: Qt.AlignHCenter
                                spacing: 6
                                Repeater {
                                    model: root.weekdayLabels
                                    delegate: Item {
                                        width: 36
                                        height: 20
                                        Text {
                                            anchors.centerIn: parent
                                            text: modelData
                                            color: "#71717a"
                                            font.pixelSize: 11
                                            font.weight: Font.Medium
                                        }
                                    }
                                }
                            }

                            // Day grid — fixed 36px cells, 6px gaps (matches header)
                            Grid {
                                Layout.alignment: Qt.AlignHCenter
                                columns: 7
                                rowSpacing: 6
                                columnSpacing: 6

                                Repeater {
                                    model: root.calendarDays
                                    delegate: Rectangle {
                                        required property var modelData
                                        width: 36
                                        height: 32
                                        radius: 8
                                        color: {
                                            if (modelData.today)
                                                return root.theme.primary
                                            if (root.calFlashToday && modelData.today)
                                                return root.theme.primary
                                            return "transparent"
                                        }
                                        border.width: (modelData.today && root.calFlashToday) ? 2 : 0
                                        border.color: "#ffffff"
                                        scale: (modelData.today && root.calFlashToday) ? 1.08 : 1.0
                                        Behavior on scale {
                                            NumberAnimation { duration: 180; easing.type: Easing.OutCubic }
                                        }

                                        Text {
                                            anchors.centerIn: parent
                                            text: modelData.day
                                            font.pixelSize: 12
                                            font.weight: modelData.today ? Font.DemiBold : Font.Normal
                                            color: modelData.today
                                                   ? "#ffffff"
                                                   : (modelData.current ? root.theme.onSurface : "#52525b")
                                        }
                                    }
                                }
                            }

                            // Jump to today button
                            Rectangle {
                                Layout.alignment: Qt.AlignHCenter
                                width: 100
                                height: 30
                                radius: 8
                                color: jumpMouse.pressed ? "#2a2a2e" : (jumpMouse.containsMouse ? "#222226" : "#19191c")
                                border.color: root.theme.border
                                border.width: 1

                                Text {
                                    anchors.centerIn: parent
                                    text: "Today"
                                    color: root.theme.onSurface
                                    font.pixelSize: 11
                                }

                                MouseArea {
                                    id: jumpMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    onClicked: root.calJumpToday()
                                }
                            }
                        }
                    }
                }
            }

            // ---- NOTIFICATION HISTORY PAGE - Centered ----
            Item {
                anchors.fill: parent
                anchors.margins: 14
                visible: island.expanded && root.notifHistoryOpen

                ColumnLayout {
                    anchors.fill: parent
                    spacing: 12

                    // Header row
                    RowLayout {
                        Layout.fillWidth: true
                        Text {
                            text: "🔔 Notifications"
                            color: root.theme.onSurface
                            font.pixelSize: 16
                            font.weight: Font.Medium
                            Layout.fillWidth: true
                            horizontalAlignment: Text.AlignHCenter
                        }
                        Text {
                            text: "Clear All"
                            color: "#71717a"
                            font.pixelSize: 10
                            visible: root.notifHistory.length > 0
                            MouseArea {
                                anchors.fill: parent
                                anchors.margins: -6
                                onClicked: {
                                    root.notifHistory = [];
                                    root.notifSeenCount = 0;
                                }
                            }
                        }
                        Text {
                            text: "✕"
                            color: "#71717a"
                            font.pixelSize: 13
                            MouseArea {
                                anchors.fill: parent
                                anchors.margins: -6
                                onClicked: {
                                    root.notifHistoryOpen = false;
                                }
                            }
                        }
                    }

                    Rectangle { Layout.fillWidth: true; height: 1; color: root.theme.divider }

                    // Notification list
                    Item {
                        Layout.fillWidth: true
                        Layout.fillHeight: true

                        Text {
                            anchors.centerIn: parent
                            text: "No notifications yet"
                            color: "#71717a"
                            font.pixelSize: 13
                            visible: root.notifHistory.length === 0
                        }

                        ListView {
                            anchors.fill: parent
                            anchors.margins: 4
                            clip: true
                            visible: root.notifHistory.length > 0
                            model: root.notifHistory
                            spacing: 6

                            delegate: Rectangle {
                                id: histRow
                                width: ListView.view.width
                                height: 56
                                radius: 10
                                color: "#141416"

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.margins: 10
                                    spacing: 10

                                    Text { text: modelData.icon; font.pixelSize: 18 }

                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 2
                                        RowLayout {
                                            Layout.fillWidth: true
                                            Text {
                                                text: modelData.title
                                                color: root.theme.onSurface
                                                font.pixelSize: 12
                                                font.weight: Font.Medium
                                                elide: Text.ElideRight
                                                Layout.fillWidth: true
                                            }
                                            Text {
                                                text: modelData.timestamp
                                                color: "#71717a"
                                                font.pixelSize: 9
                                            }
                                        }
                                        Text {
                                            text: modelData.body
                                            color: "#a1a1aa"
                                            font.pixelSize: 10
                                            elide: Text.ElideRight
                                            Layout.fillWidth: true
                                        }
                                    }

                                    Text {
                                        text: "✕"
                                        color: "#71717a"
                                        font.pixelSize: 12
                                        MouseArea {
                                            anchors.fill: parent
                                            anchors.margins: -6
                                            onClicked: {
                                                let hist = root.notifHistory.slice();
                                                hist.splice(index, 1);
                                                root.notifHistory = hist;
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // ============================================================
    // Top pill — centered floating bar (independent of Plasma panel).
    // Autohide: peeks at top edge, slides down on hover.
    // ============================================================
    property bool topPillAutoHide: true
    property bool settingsOpen: false
    // 0=snappy 1=normal 2=soft
    property int animProfile: 0

    function applyAnimProfile(p) {
        root.animProfile = p
        if (p === 0) { // snappy
            root.animExpandMs = 280; root.animCollapseMs = 220
            root.animCrossfadeMs = 280; root.animTopHideMs = 160
            root.animMicroMs = 90; root.animEqMs = 220
        } else if (p === 1) { // normal
            root.animExpandMs = 420; root.animCollapseMs = 340
            root.animCrossfadeMs = 450; root.animTopHideMs = 240
            root.animMicroMs = 120; root.animEqMs = 320
        } else { // soft
            root.animExpandMs = 560; root.animCollapseMs = 460
            root.animCrossfadeMs = 620; root.animTopHideMs = 320
            root.animMicroMs = 160; root.animEqMs = 400
        }
        root.saveIslandSettings()
    }

    function saveIslandSettings() {
        settingsWriteProc.run()
    }

    function loadIslandSettings() {
        settingsReadProc.running = true
    }

    property bool topPillHovering: false
    readonly property bool topPillRevealed: !root.topPillAutoHide || root.topPillHovering

    Timer {
        id: topPillHideTimer
        interval: 600
        onTriggered: root.topPillHovering = false
    }

    PanelWindow {
        id: topPill

        // Full-width layer only for centering; input is masked to the pill
        anchors {
            top: true
            left: true
            right: true
        }
        margins {
            top: 0
            left: 0
            right: 0
        }

        exclusiveZone: root.topPillAutoHide ? 0 : 48
        color: "transparent"
        implicitHeight: root.topPillAutoHide ? 52 : 48
        // Critical: only the pill body receives mouse/scroll (not the full top strip)
        mask: Region { item: topPillRect }

        // Center top-edge hit strip only (full-width stole mouse across desktop)
        MouseArea {
            id: topPillEdgeStrip
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.top: parent.top
            width: Math.max(topPillRect.width + 80, 280)
            height: 12
            z: 0
            hoverEnabled: true
            acceptedButtons: Qt.NoButton
            onContainsMouseChanged: {
                if (containsMouse) {
                    topPillHideTimer.stop()
                    root.topPillHovering = true
                } else if (!topPillHoverCatch.containsMouse) {
                    topPillHideTimer.restart()
                }
            }
        }

        Rectangle {
            id: topPillRect
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.top: parent.top
            anchors.topMargin: root.topPillAutoHide ? 6 : 8
            height: 40
            width: topContent.implicitWidth + 28
            radius: height / 2
            color: root.theme.background
            border.color: root.theme.border
            border.width: 1
            z: 1

            // Keep revealed while pointer is over the pill
            MouseArea {
                id: topPillHoverCatch
                anchors.fill: parent
                z: -1
                hoverEnabled: true
                acceptedButtons: Qt.NoButton
                onContainsMouseChanged: {
                    if (containsMouse) {
                        topPillHideTimer.stop()
                        root.topPillHovering = true
                    } else if (!topPillEdgeStrip.containsMouse) {
                        topPillHideTimer.restart()
                    }
                }
            }

            // Slide up when hidden (peek a few px)
            opacity: root.topPillRevealed ? 0.97 : 0.35
            transform: Translate {
                y: {
                    if (!root.topPillAutoHide || root.topPillRevealed)
                        return 0
                    return -(topPillRect.height - 5)
                }
                Behavior on y {
                    NumberAnimation {
                        duration: root.animTopHideMs
                        easing.type: Easing.OutCubic
                    }
                }
            }
            Behavior on opacity {
                NumberAnimation { duration: root.animTopHideMs - 40; easing.type: Easing.OutCubic }
            }
            Behavior on width {
                NumberAnimation { duration: root.animMicroMs + 80; easing.type: Easing.OutCubic }
            }

            layer.enabled: true
            layer.effect: MultiEffect {
                shadowEnabled: true
                shadowColor: "#000000"
                shadowOpacity: root.topPillRevealed ? 0.28 : 0.12
                shadowBlur: 0.35
                shadowVerticalOffset: 3
            }

            RowLayout {
                id: topContent
                anchors.centerIn: parent
                anchors.leftMargin: 14
                anchors.rightMargin: 14
                height: parent.height
                spacing: 8
                // Do not fill the screen — size to children
                Layout.preferredWidth: implicitWidth

                // ===== LEFT: Launcher (rofi) then workspaces then active title =====
                Rectangle {
                    Layout.alignment: Qt.AlignVCenter
                    width: 24; height: 24; radius: 8
                    color: launcherMouse.containsMouse ? root.topHoverFill : "#19191c"
                    border.color: root.theme.border
                    border.width: 1
                    Behavior on color { ColorAnimation { duration: 100 } }

                    Text {
                        anchors.centerIn: parent
                        text: "🔍"
                        font.pixelSize: 12
                        color: "#ffffff"
                        opacity: 0.92
                    }
                    MouseArea {
                        id: launcherMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: rofiLauncherProc.run()
                    }
                }

                // Workspaces
                Rectangle {
                    Layout.alignment: Qt.AlignVCenter
                    height: 24
                    radius: 8
                    color: "#19191c"
                    border.color: root.theme.border
                    border.width: 1
                    implicitWidth: wsRow.implicitWidth + 10

                    Row {
                        id: wsRow
                        anchors.centerIn: parent
                        spacing: 3

                        Repeater {
                            model: root.kwinDesktopCount
                            delegate: Rectangle {
                                id: deskDot
                                required property int index
                                readonly property int deskNum: index + 1

                                width: deskNum === root.kwinDesktopCurrent ? 18 : 16
                                height: 16
                                radius: 8
                                color: deskNum === root.kwinDesktopCurrent
                                       ? root.theme.primary : "transparent"

                                Behavior on width { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
                                Behavior on color { ColorAnimation { duration: 100 } }

                                Text {
                                    anchors.centerIn: parent
                                    text: deskDot.deskNum
                                    font.pixelSize: 9
                                    font.weight: Font.Medium
                                    color: deskDot.deskNum === root.kwinDesktopCurrent
                                           ? "#ffffff" : root.theme.onSurface
                                    opacity: deskDot.deskNum === root.kwinDesktopCurrent ? 1.0 : 0.5
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: kwinSetDesktopProc.run(deskDot.deskNum)
                                }
                            }
                        }
                    }
                }

                // Active window title
                Text {
                    Layout.alignment: Qt.AlignVCenter
                    Layout.maximumWidth: 180
                    text: root.activeWindowTitle
                    color: root.theme.onSurface
                    font.pixelSize: 11
                    elide: Text.ElideRight
                    opacity: root.activeWindowTitle !== "" ? 0.85 : 0.0
                    visible: root.activeWindowTitle !== ""
                }

                // Divider before shortcuts
                Rectangle {
                    visible: root.appShortcuts.length > 0
                    width: 1; height: 14
                    color: root.theme.divider
                    Layout.alignment: Qt.AlignVCenter
                }

                // ===== App shortcuts (system icon theme) =====
                Row {
                    Layout.alignment: Qt.AlignVCenter
                    spacing: 4

                    Repeater {
                        model: root.appShortcuts
                        delegate: Rectangle {
                            required property var modelData
                            width: 28
                            height: 28
                            radius: 10
                            color: shortcutMouse.containsMouse ? root.topHoverFill : "transparent"
                            Behavior on color { ColorAnimation { duration: 100 } }

                            Image {
                                id: shortcutIcon
                                anchors.centerIn: parent
                                width: 18
                                height: 18
                                source: root.resolveShortcutIcon(modelData.icons)
                                sourceSize.width: 18
                                sourceSize.height: 18
                                fillMode: Image.PreserveAspectFit
                                smooth: true
                                mipmap: true
                                asynchronous: true
                                // Force monochrome white on top pill only
                                layer.enabled: true
                                layer.effect: MultiEffect {
                                    colorization: 1.0
                                    colorizationColor: "#ffffff"
                                    brightness: 0.15
                                    contrast: 0.1
                                }
                                opacity: shortcutMouse.containsMouse ? 1.0 : 0.88
                            }

                            MouseArea {
                                id: shortcutMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: shortcutLaunchProc.run(modelData.cmd, modelData.desktop)
                            }
                        }
                    }
                }

                // Divider before status
                Rectangle {
                    width: 1; height: 14
                    color: root.theme.divider
                    Layout.alignment: Qt.AlignVCenter
                }

                // ===== RIGHT: Status chips + tray + clock =====
                RowLayout {
                    spacing: 2
                    Layout.alignment: Qt.AlignVCenter

                    // --- Network — left: list APs · right: radio toggle ---
                    Rectangle {
                        width: 24; height: 24; radius: 8
                        color: netMouse.containsMouse
                               ? root.topHoverFill
                               : (root.wifiOn ? root.topActiveFill : "transparent")
                        Behavior on color { ColorAnimation { duration: 100 } }

                        Image {
                            anchors.centerIn: parent
                            width: 16; height: 16
                            source: Quickshell.iconPath(root.networkIconName(), true)
                                      || Quickshell.iconPath(root.wifiOn ? "network-wireless-symbolic" : "network-offline", true)
                            sourceSize.width: 16; sourceSize.height: 16
                            smooth: true
                            layer.enabled: true
                            layer.effect: MultiEffect {
                                colorization: 1.0
                                colorizationColor: "#ffffff"
                                brightness: 0.15
                            }
                            opacity: root.wifiOn ? 1.0 : 0.4
                        }
                        MouseArea {
                            id: netMouse
                            anchors.fill: parent
                            z: 1
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            acceptedButtons: Qt.LeftButton | Qt.RightButton
                            onClicked: (mouse) => {
                                if (mouse.button === Qt.RightButton) wifiToggleProc.run()
                                else wifiPickerProc.run()
                            }
                        }
                    }

                    // --- Bluetooth ---
                    Rectangle {
                        width: 24; height: 24; radius: 8
                        color: btMouse.containsMouse
                               ? root.topHoverFill
                               : (root.btOn ? root.topActiveFill : "transparent")
                        Behavior on color { ColorAnimation { duration: 100 } }

                        Image {
                            anchors.centerIn: parent
                            width: 15; height: 15
                            source: Quickshell.iconPath(root.btIconName(), true)
                                      || Quickshell.iconPath("bluetooth", true)
                            sourceSize.width: 15; sourceSize.height: 15
                            smooth: true
                            layer.enabled: true
                            layer.effect: MultiEffect {
                                colorization: 1.0
                                colorizationColor: "#ffffff"
                                brightness: 0.15
                            }
                            opacity: root.btOn ? 1.0 : 0.4
                        }
                        MouseArea {
                            id: btMouse
                            anchors.fill: parent
                            z: 1
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: btToggleProc.run()
                        }
                    }

                    // --- Volume: icon + mini slider + % ---
                    RowLayout {
                        spacing: 4
                        Layout.alignment: Qt.AlignVCenter

                        Item {
                            Layout.preferredWidth: 18
                            Layout.preferredHeight: 18
                            Layout.alignment: Qt.AlignVCenter
                            Image {
                                anchors.centerIn: parent
                                width: 16; height: 16
                                source: Quickshell.iconPath(root.volumeIconName(), true)
                                          || Quickshell.iconPath("audio-volume-high", true)
                                sourceSize.width: 16; sourceSize.height: 16
                                smooth: true
                                layer.enabled: true
                                layer.effect: MultiEffect {
                                    colorization: 1.0
                                    colorizationColor: "#ffffff"
                                    brightness: 0.15
                                }
                                opacity: root.volumeMuted ? 0.4 : 0.95
                            }
                            MouseArea {
                                anchors.fill: parent
                                anchors.margins: -4
                                acceptedButtons: Qt.LeftButton | Qt.RightButton
                                cursorShape: Qt.PointingHandCursor
                                onClicked: (mouse) => {
                                    if (mouse.button === Qt.RightButton) muteToggleProc.run()
                                    else pavucontrolProc.running = true
                                }
                            }
                        }

                        // Compact volume slider
                        Item {
                            id: topVolSlider
                            Layout.preferredWidth: 56
                            Layout.preferredHeight: 16
                            Layout.alignment: Qt.AlignVCenter
                            property real value: root.volumePercent / 100

                            Rectangle {
                                anchors.verticalCenter: parent.verticalCenter
                                width: parent.width
                                height: 4
                                radius: 2
                                color: "#232327"
                                Rectangle {
                                    width: parent.width * topVolSlider.value
                                    height: parent.height
                                    radius: 2
                                    color: root.volumeMuted ? "#71717a" : root.theme.primary
                                }
                            }
                            Rectangle {
                                width: 10; height: 10; radius: 5
                                color: "#f4f4f5"
                                anchors.verticalCenter: parent.verticalCenter
                                x: Math.max(0, Math.min(parent.width - width,
                                    parent.width * topVolSlider.value - width / 2))
                            }
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onPressed: (mouse) => {
                                    topVolSlider.value = Math.max(0, Math.min(1, mouse.x / width))
                                    root.volumePercent = Math.round(topVolSlider.value * 100)
                                    volumeSetProc.run(root.volumePercent)
                                }
                                onPositionChanged: (mouse) => {
                                    if (pressed) {
                                        topVolSlider.value = Math.max(0, Math.min(1, mouse.x / width))
                                        root.volumePercent = Math.round(topVolSlider.value * 100)
                                    }
                                }
                                onReleased: (mouse) => {
                                    topVolSlider.value = Math.max(0, Math.min(1, mouse.x / width))
                                    root.volumePercent = Math.round(topVolSlider.value * 100)
                                    volumeSetProc.run(root.volumePercent)
                                }
                                onWheel: (wheel) => {
                                    const step = wheel.angleDelta.y > 0 ? 5 : -5
                                    const next = Math.max(0, Math.min(100, root.volumePercent + step))
                                    root.volumePercent = next
                                    topVolSlider.value = next / 100
                                    volumeSetProc.run(next)
                                }
                            }
                            // Keep handle in sync when volume changes elsewhere
                            Connections {
                                target: root
                                function onVolumePercentChanged() {
                                    if (!topVolSlider.parent) return
                                    topVolSlider.value = root.volumePercent / 100
                                }
                            }
                        }

                        Text {
                            text: root.volumePercent + "%"
                            color: root.theme.onSurface
                            font.pixelSize: 9
                            font.family: "monospace"
                            opacity: 0.8
                            Layout.alignment: Qt.AlignVCenter
                        }
                    }

                    // --- Battery ---
                    Row {
                        visible: root.hasBattery
                        spacing: 2
                        Layout.alignment: Qt.AlignVCenter
                        Text { text: root.batteryGlyph(); font.pixelSize: 11; color: "#ffffff"; opacity: 0.9 }
                        Text {
                            text: root.batteryPercent + "%"
                            color: "#ffffff"
                            font.pixelSize: 9
                            font.family: "monospace"
                            opacity: 0.85
                            anchors.verticalCenter: parent.verticalCenter
                        }
                    }

                    Rectangle {
                        width: 1; height: 12
                        color: root.theme.divider
                        Layout.leftMargin: 3
                        Layout.rightMargin: 3
                        Layout.alignment: Qt.AlignVCenter
                    }

                    // --- Screenshot ---
                    Rectangle {
                        width: 24; height: 24; radius: 8
                        color: shotMouse.containsMouse ? root.topHoverFill : "transparent"
                        Text { anchors.centerIn: parent; text: "📷"; font.pixelSize: 12; color: "#ffffff"; opacity: 0.9 }
                        MouseArea {
                            id: shotMouse
                            anchors.fill: parent
                            z: 1
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                island.expanded = false
                                root.calendarOpen = false
                                root.powerOpen = false
                                root.notifHistoryOpen = false
                                screenshotProc.running = true
                            }
                        }
                    }

                    // --- Clipboard ---
                    Rectangle {
                        width: 24; height: 24; radius: 8
                        color: clipMouse.containsMouse ? root.topHoverFill : "transparent"
                        Text { anchors.centerIn: parent; text: "📋"; font.pixelSize: 12; color: "#ffffff"; opacity: 0.9 }
                        MouseArea {
                            id: clipMouse
                            anchors.fill: parent
                            z: 1
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: clipboardProc.run()
                        }
                    }

                    // --- Notifications ---
                    Rectangle {
                        width: 24; height: 24; radius: 8
                        color: notifMouse.containsMouse ? root.topHoverFill : "transparent"
                        Text { anchors.centerIn: parent; text: "🔔"; font.pixelSize: 12; color: "#ffffff"; opacity: 0.9 }
                        Rectangle {
                            visible: root.notifUnreadCount > 0
                            width: 12; height: 12; radius: 6
                            color: "#ef4444"
                            border.color: root.theme.background
                            border.width: 1
                            anchors.top: parent.top
                            anchors.right: parent.right
                            anchors.topMargin: -2
                            anchors.rightMargin: -2
                            Text {
                                anchors.centerIn: parent
                                text: root.notifUnreadCount > 9 ? "9+" : root.notifUnreadCount
                                font.pixelSize: 7
                                font.weight: Font.Bold
                                color: "#ffffff"
                            }
                        }
                        MouseArea {
                            id: notifMouse
                            anchors.fill: parent
                            z: 1
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                island.expanded = true
                                root.notifHistoryOpen = true
                                root.calendarOpen = false
                                root.powerOpen = false
                                root.notifSeenCount = root.notifHistory.length
                            }
                        }
                    }

                    // Divider before tray
                    Rectangle {
                        width: 1; height: 14
                        color: root.theme.divider
                        Layout.leftMargin: 4
                        Layout.rightMargin: 4
                        Layout.alignment: Qt.AlignVCenter
                    }

                    // --- System tray ---
                    Repeater {
                        model: SystemTray.items
                        delegate: Item {
                            id: trayDelegate
                            required property var modelData
                            width: 26; height: 26
                            Layout.alignment: Qt.AlignVCenter

                            Image {
                                anchors.centerIn: parent
                                width: 16; height: 16
                                source: modelData.icon
                                sourceSize.width: 16
                                sourceSize.height: 16
                                fillMode: Image.PreserveAspectFit
                                smooth: true
                                layer.enabled: true
                                layer.effect: MultiEffect {
                                    colorization: 1.0
                                    colorizationColor: "#ffffff"
                                    brightness: 0.12
                                }
                                opacity: 0.9
                            }
                            MouseArea {
                                id: trayMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
                                onClicked: (mouse) => {
                                    if (mouse.button === Qt.LeftButton) {
                                        if (modelData.onlyMenu && modelData.hasMenu)
                                            modelData.display(topPill, width / 2, height)
                                        else
                                            modelData.activate()
                                    } else if (mouse.button === Qt.RightButton && modelData.hasMenu) {
                                        modelData.display(topPill, width / 2, height)
                                    } else if (mouse.button === Qt.MiddleButton) {
                                        modelData.secondaryActivate()
                                    }
                                }
                                onWheel: (wheel) => modelData.scroll(wheel.angleDelta.y, false)
                            }
                        }
                    }

                    Rectangle {
                        width: 1; height: 12
                        color: root.theme.divider
                        Layout.leftMargin: 3
                        Layout.rightMargin: 3
                        Layout.alignment: Qt.AlignVCenter
                    }

                    // --- Clock (same as main island: red seconds) ---
                    Rectangle {
                        height: 28; radius: 14
                        implicitWidth: clockLabel.implicitWidth + 14
                        color: clockMouse.containsMouse ? root.topHoverFill : "transparent"
                        Behavior on color { ColorAnimation { duration: 100 } }

                        Text {
                            id: clockLabel
                            anchors.centerIn: parent
                            textFormat: Text.RichText
                            text: root.clockRichText
                            font.family: "monospace"
                            font.pixelSize: 12
                            color: root.theme.onSurface
                        }
                        MouseArea {
                            id: clockMouse
                            anchors.fill: parent
                            z: 1
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                island.expanded = true
                                root.notifHistoryOpen = false
                                root.calendarOpen = false
                                root.powerOpen = false
                            }
                        }
                    }
                }
            }
        }
    }

    component TogglePill: Rectangle {
        id: pillRoot
        signal activated()
        property string icon: ""
        property string pillLabel: ""
        property string statusText: ""
        property bool active: false
        property bool busy: false

        Layout.fillWidth: true
        Layout.preferredHeight: 44
        radius: 14
        color: pillRoot.active ? root.theme.primary : "#19191c"
        opacity: pillRoot.busy ? 0.6 : 1.0
        border.color: pillRoot.active ? "transparent" : root.theme.border
        border.width: pillRoot.active ? 0 : 1

        Behavior on color { ColorAnimation { duration: 150 } }

        RowLayout {
            anchors.fill: parent
            anchors.margins: 8
            spacing: 8

            Text {
                text: pillRoot.icon
                font.pixelSize: 15
                color: pillRoot.active ? "#ffffff" : "#a1a1aa"
            }

            ColumnLayout {
                spacing: 0
                Layout.fillWidth: true
                Text {
                    text: pillRoot.pillLabel
                    font.pixelSize: 11
                    font.weight: Font.Medium
                    color: pillRoot.active ? "#ffffff" : root.theme.onSurface
                }
                Text {
                    text: pillRoot.statusText
                    font.pixelSize: 9
                    color: pillRoot.active ? "#e5e7eb" : "#71717a"
                    elide: Text.ElideRight
                    Layout.fillWidth: true
                }
            }
        }

        MouseArea {
            anchors.fill: parent
            onClicked: pillRoot.activated()
        }
    }

    component SysMeter: ColumnLayout {
        property string label: ""
        property string valueText: ""
        property real fraction: 0
        property color barColor: root.theme.primary
        spacing: 3

        RowLayout {
            Layout.fillWidth: true
            Text {
                text: label
                color: "#71717a"
                font.pixelSize: 10
                font.weight: Font.Medium
                Layout.preferredWidth: 36
            }
            Text {
                text: valueText
                color: root.theme.onSurface
                font.pixelSize: 10
                font.family: "monospace"
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignRight
            }
        }
        Rectangle {
            Layout.fillWidth: true
            height: 4
            radius: 2
            color: "#232327"
            Rectangle {
                width: Math.max(0, Math.min(1, fraction)) * parent.width
                height: parent.height
                radius: 2
                color: barColor
                Behavior on width { NumberAnimation { duration: 400; easing.type: Easing.OutCubic } }
            }
        }
    }

    component PowerOption: ColumnLayout {
        id: optRoot
        signal activated()
        property string icon: ""
        property string optLabel: ""
        property color accent: root.theme.primary
        spacing: 8

        Rectangle {
            Layout.alignment: Qt.AlignHCenter
            width: 64
            height: 64
            radius: 32
            color: powerMouse.pressed
                   ? Qt.rgba(optRoot.accent.r, optRoot.accent.g, optRoot.accent.b, 0.28)
                   : (powerMouse.containsMouse
                      ? Qt.rgba(optRoot.accent.r, optRoot.accent.g, optRoot.accent.b, 0.16)
                      : "#19191c")
            border.color: powerMouse.containsMouse ? optRoot.accent : root.theme.border
            border.width: powerMouse.containsMouse ? 2 : 1
            Behavior on color { ColorAnimation { duration: 140 } }
            Behavior on border.color { ColorAnimation { duration: 140 } }

            // Soft scale on hover
            scale: powerMouse.containsMouse ? 1.06 : 1.0
            Behavior on scale { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }

            Text {
                anchors.centerIn: parent
                text: optRoot.icon
                font.pixelSize: 26
            }

            MouseArea {
                id: powerMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: optRoot.activated()
            }
        }
        Text {
            text: optRoot.optLabel
            color: powerMouse.containsMouse ? root.theme.onSurface : "#a1a1aa"
            font.pixelSize: 11
            font.weight: Font.Medium
            Layout.alignment: Qt.AlignHCenter
            Behavior on color { ColorAnimation { duration: 120 } }
        }
    }

    component IslandButton: Rectangle {
        signal activated()
        property string label: ""
        property int badgeCount: 0
        width: 26; height: 26; radius: 13
        color: btnMouse.pressed ? "#2a2a2e" : (btnMouse.containsMouse ? "#222226" : "#19191c")
        border.color: "#2c2c30"
        border.width: 1

        Text {
            anchors.centerIn: parent
            text: parent.label
            font.pixelSize: 11
            color: root.theme.onSurface
        }

        Rectangle {
            visible: parent.badgeCount > 0
            width: 14; height: 14; radius: 7
            color: "#ef4444"
            border.color: root.theme.background
            border.width: 1.5
            anchors.top: parent.top
            anchors.right: parent.right
            anchors.topMargin: -3
            anchors.rightMargin: -3

            Text {
                anchors.centerIn: parent
                text: parent.parent.badgeCount > 9 ? "9+" : parent.parent.badgeCount
                font.pixelSize: 8
                font.weight: Font.Bold
                color: "#ffffff"
            }
        }

        MouseArea {
            id: btnMouse
            anchors.fill: parent
            hoverEnabled: true
            onClicked: parent.activated()
        }
    }

    component IslandSlider: Item {
        id: sliderRoot
        property real value: 0
        property color fillColor: root.theme.primary
        property bool dragging: false
        signal committed(real v)

        implicitHeight: 18

        function updateFromX(x) {
            value = Math.max(0, Math.min(1, x / width));
        }

        Rectangle {
            id: track
            anchors.verticalCenter: parent.verticalCenter
            anchors.left: parent.left
            anchors.right: parent.right
            height: 4
            radius: 2
            color: "#232327"

            Rectangle {
                width: track.width * sliderRoot.value
                height: parent.height
                radius: 2
                color: sliderRoot.fillColor
            }
        }

        Rectangle {
            width: 10; height: 10; radius: 5
            color: "#f4f4f5"
            anchors.verticalCenter: parent.verticalCenter
            x: Math.max(0, Math.min(sliderRoot.width - width, sliderRoot.width * sliderRoot.value - width / 2))
        }

        MouseArea {
            anchors.fill: parent
            onPressed: (mouse) => {
                sliderRoot.dragging = true
                sliderRoot.updateFromX(mouse.x)
                dragCommitTimer.restart()
            }
            onPositionChanged: (mouse) => {
                if (pressed) {
                    sliderRoot.updateFromX(mouse.x)
                    dragCommitTimer.restart()
                }
            }
            onReleased: (mouse) => {
                sliderRoot.updateFromX(mouse.x)
                sliderRoot.dragging = false
                dragCommitTimer.stop()
                sliderRoot.committed(sliderRoot.value)
            }
            onWheel: (wheel) => {
                const step = 0.05
                const delta = wheel.angleDelta.y > 0 ? step : -step
                sliderRoot.value = Math.max(0, Math.min(1, sliderRoot.value + delta))
                sliderRoot.dragging = true
                dragCommitTimer.restart()
            }
        }

        property real _lastCommitted: -1
        // Live volume while dragging (and wheel) — throttle
        Timer {
            id: dragCommitTimer
            interval: 100
            repeat: false
            onTriggered: {
                if (Math.abs(sliderRoot.value - sliderRoot._lastCommitted) < 0.005)
                    return
                sliderRoot._lastCommitted = sliderRoot.value
                sliderRoot.committed(sliderRoot.value)
            }
        }
    }

    //=========================================================
    // Variety integration
    //=========================================================
    Process {
        id: varietyCmd
        property string pendingArg: ""

        function run(arg) {
            if (root.cmdBusy) return;
            root.cmdBusy = true;
            pendingArg = arg;
            running = false
            // Only talk to an existing daemon — launching variety opens Preferences
            command = ["bash", "-c",
                "if ! pgrep -x variety >/dev/null 2>&1; then "
                + "echo 'Variety is not running' >&2; exit 1; fi; "
                + "exec variety " + arg]
            running = true;
        }

        onExited: {
            root.cmdBusy = false;
            if (pendingArg === "--pause") root.varietyPaused = true;
            else if (pendingArg === "--resume") root.varietyPaused = false;
            // Trash/next/prev change the image — refresh path + theme pipeline
            if (pendingArg === "--trash" || pendingArg === "--next"
                || pendingArg === "--previous" || pendingArg === "--favorite") {
                varietyWallpaperGetProc.run()
            }
            refreshTimer.restart();
        }
    }

    // Preferences only on user action — never auto-run (was opening on some restarts)
    Process {
        id: openVariety
        function run() {
            running = false
            command = ["variety", "--preferences"]
            running = true
        }
    }

    // List Variety image folders (Downloaded, Favorites, Fetched)
    Process {
        id: wallpaperListProc
        function run() {
            running = false
            const home = Quickshell.env("HOME") || ""
            // Newest first; include common Variety + Plasma wallpaper dirs
            command = ["bash", "-c",
                "set +e; "
                + "dirs=(\"" + home + "/.config/variety/Downloaded\" "
                + "\"" + home + "/.config/variety/Favorites\" "
                + "\"" + home + "/.config/variety/Fetched\" "
                + "\"" + home + "/.local/share/wallpapers\" "
                + "\"" + home + "/Pictures/Wallpapers\"); "
                + "for d in \"${dirs[@]}\"; do "
                + "  [ -d \"$d\" ] || continue; "
                + "  find -L \"$d\" -type f \\( -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.png' "
                + "    -o -iname '*.webp' -o -iname '*.bmp' -o -iname '*.jxl' \\) 2>/dev/null; "
                + "done | awk 'NF && !seen[$0]++' | while read -r f; do "
                + "  printf '%s\\t%s\\n' \"$(stat -c '%Y' \"$f\" 2>/dev/null || echo 0)\" \"$f\"; "
                + "done | sort -nr | cut -f2- | head -n 150"]
            running = true
        }
        stdout: StdioCollector {
            onStreamFinished: {
                const raw = (text || "").trim()
                const lines = raw.length ? raw.split("\n").filter(function(l) { return l.length > 0 }) : []
                console.log("wallpaper list:", lines.length, "files")
                // New array reference so ListView always refreshes
                root.wallpaperList = lines.slice()
                let idx = 0
                if (root.wallpaperPath) {
                    const i = lines.indexOf(root.wallpaperPath)
                    if (i >= 0) idx = i
                }
                root.wallpaperPickerIndex = idx
                Qt.callLater(function() {
                    if (typeof wpList !== "undefined" && wpList)
                        wpList.currentIndex = idx
                })
            }
        }
    }
    Process {
        id: varietySetProc
        function run(path) {
            if (!path) return
            running = false
            // Quote path for safety
            const q = "'" + String(path).replace(/'/g, "'\\''") + "'"
            command = ["bash", "-c",
                "if pgrep -x variety >/dev/null 2>&1; then variety --set " + q + "; "
                + "else echo 'Variety not running — wallpaper path saved only' >&2; fi"]
            running = true
        }
        onExited: {
            varietyWallpaperGetProc.run()
            refreshTimer.restart()
        }
    }

    //=========================================================
    // Spotify theming - Auto-applied on wallpaper change
    //=========================================================
    Process {
        id: spotifyProc
        property bool busy: false
        
        function run() {
            if (busy) return;
            busy = true;
            command = ["bash", "-c",
                "if [ -f ~/.cache/wal/colors.json ]; then " +
                "  bg=$(jq -r '.special.background' ~/.cache/wal/colors.json); " +
                "  fg=$(jq -r '.special.foreground' ~/.cache/wal/colors.json); " +
                "  accent=$(jq -r '.colors.color4' ~/.cache/wal/colors.json); " +
                "  color1=$(jq -r '.colors.color1' ~/.cache/wal/colors.json); " +
                "  color8=$(jq -r '.colors.color8' ~/.cache/wal/colors.json); " +
                "  " +
                "  mkdir -p ~/.config/spotify; " +
                "  cat > ~/.config/spotify/theme.css << 'EOF' " +
                "/* Dynamic Island pywal16 theme for Spotify */" +
                ".Root__main-view { background-color: $bg !important; }" +
                ".main-view-container { background-color: $bg !important; }" +
                ".main-trackList-trackList { background-color: $bg !important; }" +
                ".main-trackList-trackListRow { color: $fg !important; }" +
                ".main-trackList-trackListRow:hover { background-color: $accent !important; }" +
                ".main-nowPlayingBar-nowPlayingBar { background-color: $bg !important; }" +
                ".main-nowPlayingBar-button { color: $fg !important; }" +
                ".main-nowPlayingBar-button:hover { color: $accent !important; }" +
                ".main-playbackBar-playbackBar { background: $accent !important; }" +
                ".main-playbackBar-progressBar { background: $accent !important; }" +
                ".main-playbackBar-progressBarBg { background: $color8 !important; }" +
                ".main-button-button { color: $fg !important; }" +
                ".main-button-button:hover { color: $accent !important; }" +
                ".main-contextMenu-menu { background-color: $bg !important; }" +
                ".main-contextMenu-menuItem { color: $fg !important; }" +
                ".main-contextMenu-menuItem:hover { background-color: $accent !important; }" +
                "EOF" +
                "  " +
                "  if command -v spicetify >/dev/null 2>&1; then " +
                "    mkdir -p ~/.config/spicetify/Themes/pywal; " +
                "    cat > ~/.config/spicetify/Themes/pywal/color.ini << 'EOF2' " +
                "[pywal]" +
                "text = $fg" +
                "subtext = $color8" +
                "main = $bg" +
                "sidebar = $bg" +
                "player = $bg" +
                "card = $bg" +
                "shadow = $bg" +
                "selected = $accent" +
                "button = $accent" +
                "button-disabled = $color8" +
                "tab-active = $accent" +
                "notification = $accent" +
                "notification-error = $color1" +
                "misc = $color8" +
                "playback-bar = $accent" +
                "playback-bar-bg = $color8" +
                "EOF2" +
                "    spicetify config current_theme pywal 2>/dev/null; " +
                "    spicetify config color_scheme pywal 2>/dev/null; " +
                "    spicetify apply 2>/dev/null; " +
                "  fi; " +
                "fi"];
            running = true;
        }
        onExited: {
            busy = false;
        }
    }

    //=========================================================
    // Wi-Fi (nmcli)
    //=========================================================
    Process {
        id: wifiStatusProc
        command: ["bash", "-c",
            "nmcli -t -f WIFI g 2>/dev/null || nmcli radio wifi 2>/dev/null"]
        stdout: StdioCollector {
            onStreamFinished: {
                const t = text.trim().toLowerCase()
                root.wifiOn = t.startsWith("enabled") || t === "enabled" || t.indexOf("enabled") === 0
            }
        }
    }

    Process {
        id: wifiSSIDProc
        command: ["bash", "-c",
            "nmcli -t -f active,ssid dev wifi 2>/dev/null | awk -F: '$1==\"yes\"{print $2; exit}'"]
        stdout: StdioCollector {
            onStreamFinished: {
                root.wifiSSID = text.trim()
            }
        }
    }

    Process {
        id: wifiToggleProc
        function run() {
            if (root.wifiBusy) return
            root.wifiBusy = true
            const next = root.wifiOn ? "off" : "on"
            root.wifiOn = !root.wifiOn   // optimistic
            running = false
            command = ["bash", "-c",
                "nmcli radio wifi " + next + " 2>/dev/null; " +
                "nmcli -t -f WIFI g 2>/dev/null"]
            running = true
        }
        onExited: {
            root.wifiBusy = false
            wifiStatusProc.running = true
            wifiSSIDProc.running = true
        }
    }

    // Wi-Fi network picker — scripts/rofi-wifi (list, password, saved, toggle)
    Process {
        id: wifiPickerProc
        function run() {
            if (running) return
            running = false
            const home = Quickshell.env("HOME") || ""
            const shellDir = (typeof Quickshell.shellDir !== "undefined" && Quickshell.shellDir)
                             ? Quickshell.shellDir
                             : (home + "/.config/quickshell/dynamic-island")
            command = ["bash", "-c",
                "for s in " +
                "\"" + shellDir + "/scripts/rofi-wifi\" " +
                "\"" + home + "/.config/quickshell/dynamic-island/scripts/rofi-wifi\" " +
                "\"" + home + "/.local/bin/rofi-wifi\"; do " +
                "  if [ -f \"$s\" ]; then bash \"$s\"; exit $?; fi; " +
                "done; " +
                "notify-send 'Wi-Fi' 'Install scripts/rofi-wifi next to shell.qml' 2>/dev/null || true"]
            running = true
        }
        onExited: {
            wifiStatusProc.running = true
            wifiSSIDProc.running = true
        }
    }

    //=========================================================
    // Bluetooth (bluetoothctl / rfkill fallback)
    //=========================================================
    Process {
        id: btStatusProc
        command: ["bash", "-c",
            "bluetoothctl show 2>/dev/null | grep -i 'Powered:' || " +
            "rfkill list bluetooth 2>/dev/null"]
        stdout: StdioCollector {
            onStreamFinished: {
                const t = text
                if (/Powered:\s*yes/i.test(t)) root.btOn = true
                else if (/Powered:\s*no/i.test(t)) root.btOn = false
                else if (/Soft blocked:\s*no/i.test(t)) root.btOn = true
                else if (/Soft blocked:\s*yes/i.test(t)) root.btOn = false
            }
        }
    }

    Process {
        id: btToggleProc
        function run() {
            if (root.btBusy) return
            root.btBusy = true
            const next = root.btOn ? "off" : "on"
            root.btOn = !root.btOn
            running = false
            command = ["bash", "-c",
                "bluetoothctl power " + next + " 2>/dev/null || " +
                "rfkill " + (next === "on" ? "unblock" : "block") + " bluetooth 2>/dev/null"]
            running = true
        }
        onExited: {
            root.btBusy = false
            // Re-read real state after a short delay (adapter needs time)
            Qt.callLater(() => { btStatusProc.running = true })
        }
    }

    Process {
        id: pgrepVariety
        command: ["pgrep", "-x", "variety"]
        onExited: (exitCode) => { root.varietyRunning = (exitCode === 0); }
    }

    Process {
        id: varietyWallpaperGetProc
        property bool busy: false
        function run() {
            if (busy) return
            busy = true
            // NEVER call `variety` unless already running — starting it opens Preferences on many setups
            command = ["bash", "-c",
                "set +e; "
                + "if pgrep -x variety >/dev/null 2>&1; then "
                + "  W=$(variety --get-wallpaper 2>/dev/null | head -1); "
                + "  if [ -n \"$W\" ] && [ -f \"$W\" ]; then printf '%s' \"$W\"; exit 0; fi; "
                + "fi; "
                + "if [ -f \"$HOME/.config/dynamic-island/last-wallpaper\" ]; then "
                + "  W=$(cat \"$HOME/.config/dynamic-island/last-wallpaper\"); "
                + "  [ -f \"$W\" ] && { printf '%s' \"$W\"; exit 0; }; "
                + "fi; "
                + "if [ -f \"$HOME/.config/variety/history.txt\" ]; then "
                + "  W=$(grep -E '^/' \"$HOME/.config/variety/history.txt\" | tail -1); "
                + "  [ -f \"$W\" ] && { printf '%s' \"$W\"; exit 0; }; "
                + "fi; "
                + "if command -v hyprctl >/dev/null 2>&1; then "
                + "  W=$(hyprctl hyprpaper listactive 2>/dev/null | head -1 | awk '{print $NF}'); "
                + "  [ -f \"$W\" ] && { printf '%s' \"$W\"; exit 0; }; "
                + "fi; "
                + "find \"$HOME/.config/variety/Downloaded\" -type f \\( -iname '*.jpg' -o -iname '*.png' -o -iname '*.webp' \\) 2>/dev/null | head -1"]
            running = true
        }
        stdout: StdioCollector {
            onStreamFinished: {
                const p = text.trim()
                if (p.length > 0) {
                    if (p !== root.wallpaperPath)
                        root.wallpaperPath = p
                    // Persist so preview works after reboot even if Variety is late
                    lastWallpaperWriteProc.run(p)
                    if (p !== root.lastThemedWallpaper) {
                        root.lastThemedWallpaper = p
                        // Extract palette whenever the wallpaper path changes
                        pywalProc.run(p)
                    }
                }
            }
        }
        onExited: { busy = false }
    }

    Process {
        id: lastWallpaperWriteProc
        function run(path) {
            if (!path) return
            const home = Quickshell.env("HOME") || ""
            const q = String(path).replace(/'/g, "'\''")
            running = false
            command = ["bash", "-c",
                "mkdir -p '" + home + "/.config/dynamic-island' && "
                + "printf '%s' '" + q + "' > '" + home + "/.config/dynamic-island/last-wallpaper'"]
            running = true
        }
    }

    // Retry wallpaper path a few times after login (Variety starts late)
    Timer {
        id: wallpaperBootRetry
        interval: 2500
        repeat: true
        property int tries: 0
        running: true
        onTriggered: {
            tries++
            varietyWallpaperGetProc.run()
            if (root.wallpaperPath !== "" || tries >= 8)
                running = false
        }
    }

    FileView {
        id: pywalColorsFile
        path: Quickshell.env("HOME") + "/.cache/wal/colors.json"
        watchChanges: true
        onFileChanged: reload()
        onLoaded: {
            try {
                const raw = text()
                if (!raw || !String(raw).trim()) return
                const p = JSON.parse(raw)
                const bg = (p.special && p.special.background) || (p.colors && p.colors.color0) || root.theme.background
                const fg = (p.special && p.special.foreground) || (p.colors && p.colors.color7) || root.theme.onSurface
                const primary = (p.colors && (p.colors.color4 || p.colors.color1)) || root.theme.primary
                const mute = (p.colors && p.colors.color8) || root.theme.border
                root.theme = Object.assign({}, root.theme, {
                    background: bg,
                    onSurface: fg,
                    primary: primary,
                    divider: mute,
                    border: mute
                })
                console.log("🎨 theme loaded from colors.json", bg, primary)
            } catch (e) {
                console.log("🎨 colors.json parse error", e)
            }
        }
    }

    Process {
        id: pywalProc
        property bool busy: false
        property string lastPath: ""
        function run(path) {
            if (!path) return
            if (busy && path === lastPath) return
            busy = true
            lastPath = path
            // Quote path; -n = don't set wallpaper (Variety already did); -q quiet
            // pywal16 and classic pywal both ship `wal`
            const q = "'" + String(path).replace(/'/g, "'\''") + "'"
            command = ["bash", "-c",
                "set +e; "
                + "WAL=$(command -v wal || true); "
                + "if [ -z \"$WAL\" ]; then "
                + "  echo 'pywal: wal not found (install python-pywal16)' >&2; exit 127; "
                + "fi; "
                + "echo \"pywal: $WAL -i \"$q\"\"; "
                + "\"$WAL\" -i " + q + " -n -q; "
                + "ec=$?; "
                + "if [ ! -f \"$HOME/.cache/wal/colors.json\" ]; then "
                + "  echo 'pywal: colors.json missing after wal' >&2; exit 2; "
                + "fi; "
                + "exit $ec"]
            running = false
            running = true
            console.log("🎨 pywal run", path)
        }
        onExited: (code) => {
            busy = false
            console.log("🎨 pywal exit", code)
            // Force re-read palette into island theme
            pywalColorsFile.reload()
            if (code === 0 || code === undefined) {
                rofiThemeGenProc.run()
                kdeColorSchemeGenProc.run()
                // gtkThemeGenProc intentionally skipped
                spotifyProc.run()
            }
        }
    }

    Process {
        id: rofiThemeGenProc
        property bool busy: false
        function run() {
            if (busy) return;
            busy = true;
            command = ["bash", Quickshell.env("HOME") + "/.config/rofi/generate-rofi-theme.sh"];
            running = true;
        }
        onExited: { busy = false; }
    }

    Process {
        id: kdeColorSchemeGenProc
        property bool busy: false
        function run() {
            if (busy) return;
            busy = true;
            command = ["bash", Quickshell.env("HOME") + "/.config/dynamic-island/generate-kde-colorscheme.sh"];
            running = true;
        }
        onExited: { busy = false; }
    }

    Process {
        id: gtkThemeGenProc
        property bool busy: false
        function run() {
            if (busy) return;
            busy = true;
            command = ["bash", "-c", "true"]; // GTK theme generation disabled — leave Thunar/GTK as-is
            running = true;
        }
        onExited: { busy = false; }
    }

    // System stats via scripts/sys-stats.sh
    Process {
        id: sysStatProc
        property bool busy: false
        function run() {
            if (busy) return
            busy = true
            const home = Quickshell.env("HOME") || ""
            const script = home + "/.config/quickshell/dynamic-island/scripts/sys-stats.sh"
            command = ["bash", script]
            running = true
        }
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const raw = (text || "").trim()
                    const line = raw.split("\n").filter(function(l) { return l.length > 0 }).pop()
                    if (!line) {
                        console.log("sys-stats: empty output")
                        return
                    }
                    const j = JSON.parse(line)
                    root.sysCpu = Number(j.cpu) || 0
                    root.sysRamUsedGb = Number(j.ram_used) || 0
                    root.sysRamTotalGb = Number(j.ram_total) || 0
                    root.sysRamPercent = Number(j.ram_pct) || 0
                    root.sysDiskPercent = Number(j.disk_pct) || 0
                    root.sysDiskLabel = j.disk_label || "—"
                    const w = Number(j.watts)
                    root.sysPowerWatts = (isFinite(w) ? w : -1)
                    console.log("sys-stats ok", root.sysCpu, root.sysRamPercent, root.sysDiskPercent)
                } catch (e) {
                    console.log("sys-stats parse error:", e, text)
                }
            }
        }
        onExited: {
            busy = false
        }
    }

    Timer {
        id: sysStatTimer
        interval: 3000
        repeat: true
        running: island.expanded && !root.wallpaperPickerOpen && !root.calendarOpen
                 && !root.powerOpen && !root.notifHistoryOpen
        onTriggered: sysStatProc.run()
        onRunningChanged: if (running) sysStatProc.run()
    }

    Process {
        id: rofiLauncherProc
        property bool busy: false
        function run() {
            if (busy) return
            busy = true
            command = ["rofi", "-show", "drun", "-theme",
                Quickshell.env("HOME") + "/.config/rofi/dynamic-island.rasi"]
            running = true
        }
        onExited: { busy = false }
    }

    Timer {
        id: refreshTimer
        interval: 400
        repeat: false
        onTriggered: {
            pgrepVariety.running = true
            varietyWallpaperGetProc.run()
        }
    }

    Timer {
        id: pollTimer
        interval: 12000
        repeat: true
        running: true
        onTriggered: {
            if (!root.cmdBusy) pgrepVariety.running = true
            varietyWallpaperGetProc.run()
        }
    }

    //=========================================================
    // Location + weather
    //=========================================================
    Process {
        id: ipLookup
        command: ["curl", "-s", "--max-time", "5", "http://ip-api.com/json"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const data = JSON.parse(text)
                    if (data && data.lat !== undefined) {
                        root.lat = data.lat
                        root.lon = data.lon
                        root.cityName = data.city || ""
                        root.locationReady = true
                        weatherTimer.triggerNow()
                    }
                } catch (e) {}
            }
        }
    }

    Process {
        id: weatherProc
        stdout: StdioCollector {
            onStreamFinished: {
                root.weatherBusy = false
                try {
                    const data = JSON.parse(text)
                    const cur = data.current
                    root.tempC = cur.temperature_2m
                    root.weatherGlyph = root.weatherIconFor(cur.weather_code)
                    root.weatherText = root.cityName || "Current conditions"
                } catch (e) {}
            }
        }
    }

    Timer {
        id: weatherTimer
        interval: 900000
        repeat: true
        running: false
        function triggerNow() {
            if (root.weatherBusy || !root.locationReady) return
            root.weatherBusy = true
            weatherProc.command = ["curl", "-s", "--max-time", "5",
                "https://api.open-meteo.com/v1/forecast?latitude=" + root.lat +
                "&longitude=" + root.lon + "&current=temperature_2m,weather_code"]
            weatherProc.running = true
            running = true
        }
        onTriggered: triggerNow()
    }

    //=========================================================
    // Volume
    //=========================================================
    Process {
        id: volumeGetProc
        command: ["bash", "-c",
            "pactl get-sink-volume @DEFAULT_SINK@ 2>/dev/null || wpctl get-volume @DEFAULT_AUDIO_SINK@ 2>/dev/null"]
        stdout: StdioCollector {
            onStreamFinished: {
                if (root.volumeBusy)
                    return
                if (volumeSlider && volumeSlider.dragging)
                    return
                let m = text.match(/(\d+)%/)
                if (m) {
                    const n = parseInt(m[1])
                    if (n !== root.volumePercent)
                        root.volumePercent = n
                    return
                }
                m = text.match(/Volume:\s*([0-9.]+)/)
                if (m) {
                    const n = Math.round(parseFloat(m[1]) * 100)
                    if (n !== root.volumePercent)
                        root.volumePercent = n
                }
            }
        }
    }

    Process {
        id: muteGetProc
        command: ["pactl", "get-sink-mute", "@DEFAULT_SINK@"]
        stdout: StdioCollector {
            onStreamFinished: { root.volumeMuted = /yes/i.test(text) }
        }
    }

    Process {
        id: volumeSetProc
        property int pending: -1
        function run(percent) {
            percent = Math.max(0, Math.min(150, Math.round(Number(percent))))
            root.volumePercent = percent
            root.volumeBusy = true
            pending = percent
            running = false
            // Resolve default sink by name; try pactl, wpctl (%), pamixer
            const frac = (percent / 100.0).toFixed(3)
            command = ["bash", "-c",
                "set +e; "
                + "SINK=$(pactl get-default-sink 2>/dev/null); "
                + "if [ -n \"$SINK\" ]; then pactl set-sink-volume \"$SINK\" " + percent + "% && exit 0; fi; "
                + "pactl set-sink-volume @DEFAULT_SINK@ " + percent + "% 2>/dev/null && exit 0; "
                + "wpctl set-volume @DEFAULT_AUDIO_SINK@ " + percent + "% 2>/dev/null && exit 0; "
                + "wpctl set-volume @DEFAULT_AUDIO_SINK@ " + frac + " 2>/dev/null && exit 0; "
                + "pamixer --set-volume " + percent + " 2>/dev/null && exit 0; "
                + "true"]
            running = true
        }
        onExited: (code) => {
            root.volumeBusy = false
            pending = -1
            if (code !== 0)
                console.log("volumeSet exit", code)
            if (!(volumeSlider && volumeSlider.dragging))
                volumeGetProc.running = true
        }
    }

    Process {
        id: muteToggleProc
        function run() {
            if (running) return
            root.volumeMuted = !root.volumeMuted
            command = ["pactl", "set-sink-mute", "@DEFAULT_SINK@", "toggle"]
            running = true
        }
        onExited: { root.muteBusy = false; muteGetProc.running = true }
    }

    //=========================================================
    // Brightness
    //=========================================================
    Process {
        id: brightnessGetProc
        command: ["brightnessctl", "-m"]
        stdout: StdioCollector {
            onStreamFinished: {
                const parts = text.trim().split(",")
                if (parts.length >= 4) {
                    const pct = parseInt(parts[3])
                    if (!isNaN(pct)) root.brightnessPercent = pct
                }
            }
        }
    }

    Process {
        id: brightnessSetProc
        function run(percent) {
            if (root.brightnessBusy) return
            root.brightnessBusy = true
            command = ["brightnessctl", "set", percent + "%"]
            running = true
        }
        onExited: { root.brightnessBusy = false }
    }

    //=========================================================
    // Power menu
    //=========================================================
    Process {
        id: powerActionProc
        function run(action) {
            if (root.powerBusy) return
            root.powerBusy = true
            switch (action) {
                case "lock":
                    command = ["loginctl", "lock-session"]; break
                case "logout":
                    command = ["bash", "-c",
                        "qdbus6 org.kde.ksmserver /KSMServer logout 1 0 0 2>/dev/null || " +
                        "qdbus org.kde.ksmserver /KSMServer logout 1 0 0 2>/dev/null || " +
                        "loginctl terminate-session \"$XDG_SESSION_ID\""]
                    break
                case "suspend":
                    command = ["systemctl", "suspend"]; break
                case "reboot":
                    command = ["systemctl", "reboot"]; break
                case "shutdown":
                    command = ["systemctl", "poweroff"]; break
                default:
                    root.powerBusy = false
                    return
            }
            running = true
        }
        onExited: {
            root.powerBusy = false
            root.pendingPowerAction = ""
            root.powerOpen = false
        }
    }

    Timer {
        id: sysPollTimer
        // Slower when island collapsed — expand still feels snappy via onExpandedChanged
        interval: island.expanded ? 3500 : 8000
        repeat: true
        running: true
        onTriggered: {
            if (!root.volumeBusy) volumeGetProc.running = true
            if (!root.muteBusy) muteGetProc.running = true
            if (!root.brightnessBusy) brightnessGetProc.running = true
            if (!root.wifiBusy) { wifiStatusProc.running = true; wifiSSIDProc.running = true }
            if (!root.btBusy) btStatusProc.running = true
            defaultSinkProc.running = true
            updateBatteryFromUPower()
        }
    }

    Process {
        id: defaultSinkProc
        command: ["pactl", "get-default-sink"]
        stdout: StdioCollector {
            onStreamFinished: {
                const name = text.trim()
                if (name.length > 0) root.defaultSinkName = name
            }
        }
    }

    Process {
        id: pavucontrolProc
        command: ["pavucontrol"]
    }

    Process {
        id: screenshotProc
        command: ["spectacle", "-r", "-b"]
    }

    Process {
        id: clipboardProc
        function run() {
            if (running) return
            command = ["bash", "-c",
                "qdbus6 org.kde.klipper /klipper org.kde.klipper.klipper.showKlipperPopup 2>/dev/null || " +
                "qdbus org.kde.klipper /klipper org.kde.klipper.klipper.showKlipperPopup 2>/dev/null || " +
                "copyq toggle 2>/dev/null || " +
                "cliphist list 2>/dev/null | rofi -dmenu -p Clipboard 2>/dev/null | cliphist decode 2>/dev/null | wl-copy 2>/dev/null || " +
                "true"]
            running = true
        }
    }

    Process {
        id: activeWindowProc
        function refreshCmd() {
            // Never call KWin.activeCaption — it does not exist on modern Plasma
            // and dumps D-Bus errors into the title label.
            if (root.compositor === "hyprland")
                command = ["bash", "-c",
                    "hyprctl activewindow -j 2>/dev/null | jq -r '.title // empty' 2>/dev/null"]
            else if (root.compositor === "niri")
                command = ["bash", "-c",
                    "niri msg -j focused-window 2>/dev/null | jq -r '.title // empty' 2>/dev/null"]
            else
                command = ["bash", "-c",
                    "set +e; "
                    + "T=$(kdotool getactivewindow getwindowname 2>/dev/null); "
                    + "if [ -n \"$T\" ]; then printf '%s' \"$T\"; exit 0; fi; "
                    + "T=$(xdotool getactivewindow getwindowname 2>/dev/null); "
                    + "if [ -n \"$T\" ]; then printf '%s' \"$T\"; exit 0; fi; "
                    + "printf ''"]
        }
        command: ["bash", "-c", "echo ''"]
        stdout: StdioCollector {
            onStreamFinished: {
                let t = (text || "").trim()
                // Drop D-Bus / tool error strings
                if (!t || /^Error:/i.test(t) || /UnknownMethod/i.test(t)
                        || /No such method/i.test(t) || /org\.freedesktop/i.test(t))
                    t = ""
                if (t !== root.activeWindowTitle)
                    root.activeWindowTitle = t.length > 80 ? t.substring(0, 77) + "…" : t
            }
        }
        onRunningChanged: {
            if (running) refreshCmd()
        }
    }

    Timer {
        interval: 3000
        repeat: true
        running: true
        onTriggered: activeWindowProc.running = true
    }

    function updateBatteryFromUPower() {
        try {
            const dev = UPower.displayDevice
            if (dev && dev.isLaptopBattery && dev.isPresent) {
                root.hasBattery = true
                const p = dev.percentage
                root.batteryPercent = p <= 1.0 ? Math.round(p * 100) : Math.round(p)
                const st = dev.state
                root.batteryCharging = (st === 1 || st === 4 || st === 5) || !UPower.onBattery
            } else {
                root.hasBattery = false
                root.batteryPercent = -1
                root.batteryCharging = false
            }
        } catch (e) {
            root.hasBattery = false
        }
    }

    // Detect Plasma (KWin) vs Hyprland vs niri once at startup
    Process {
        id: compositorDetectProc
        command: ["bash", "-c",
            "if [ -n \"$HYPRLAND_INSTANCE_SIGNATURE\" ] || command -v hyprctl >/dev/null 2>&1 && hyprctl monitors -j >/dev/null 2>&1; then echo hyprland; "
            + "elif [ -n \"$NIRI_SOCKET\" ] || command -v niri >/dev/null 2>&1 && niri msg version >/dev/null 2>&1; then echo niri; "
            + "elif qdbus6 org.kde.KWin /KWin >/dev/null 2>&1 || qdbus org.kde.KWin /KWin >/dev/null 2>&1; then echo plasma; "
            + "elif [ \"$XDG_CURRENT_DESKTOP\" = KDE ] || [ \"$XDG_SESSION_DESKTOP\" = plasma ]; then echo plasma; "
            + "else echo unknown; fi"]
        running: true
        stdout: StdioCollector {
            onStreamFinished: {
                const c = (text || "").trim().toLowerCase()
                if (c === "hyprland" || c === "niri" || c === "plasma")
                    root.compositor = c
                else
                    root.compositor = "unknown"
                console.log("🖥️ compositor:", root.compositor)
                kwinCurrentDesktopProc.running = true
                kwinDesktopCountProc.running = true
                activeWindowProc.running = true
            }
        }
    }

    Process {
        id: kwinCurrentDesktopProc
        function refreshCmd() {
            if (root.compositor === "hyprland")
                command = ["bash", "-c",
                    "hyprctl activeworkspace -j 2>/dev/null | jq -r '.id // empty'"]
            else if (root.compositor === "niri")
                command = ["bash", "-c",
                    "niri msg -j focused-workspace 2>/dev/null | jq -r '.idx // .id // empty'"]
            else
                command = ["bash", "-c",
                    "qdbus6 org.kde.KWin /KWin org.kde.KWin.currentDesktop 2>/dev/null || "
                    + "qdbus org.kde.KWin /KWin org.kde.KWin.currentDesktop 2>/dev/null"]
        }
        command: ["bash", "-c", "echo 1"]
        stdout: StdioCollector {
            onStreamFinished: {
                const n = parseInt(text.trim())
                if (!isNaN(n) && n > 0) root.kwinDesktopCurrent = n
            }
        }
        onRunningChanged: {
            if (running) refreshCmd()
        }
    }

    Process {
        id: kwinDesktopCountProc
        function refreshCmd() {
            if (root.compositor === "hyprland")
                command = ["bash", "-c",
                    "hyprctl workspaces -j 2>/dev/null | jq '[.[] | select(.id > 0)] | length'"]
            else if (root.compositor === "niri")
                command = ["bash", "-c",
                    "niri msg -j workspaces 2>/dev/null | jq 'length // 0'"]
            else
                command = ["bash", "-c",
                    "qdbus6 org.kde.KWin /VirtualDesktopManager org.kde.KWin.VirtualDesktopManager.count 2>/dev/null || "
                    + "qdbus org.kde.KWin /VirtualDesktopManager org.kde.KWin.VirtualDesktopManager.count 2>/dev/null"]
        }
        command: ["bash", "-c", "echo 1"]
        stdout: StdioCollector {
            onStreamFinished: {
                const n = parseInt(text.trim())
                if (!isNaN(n) && n > 0) root.kwinDesktopCount = n
            }
        }
        onRunningChanged: {
            if (running) refreshCmd()
        }
    }

    Process {
        id: kwinSetDesktopProc
        property bool busy: false
        function run(n) {
            if (busy) return
            busy = true
            n = Math.max(1, Math.round(Number(n)))
            if (root.compositor === "hyprland")
                command = ["bash", "-c", "hyprctl dispatch workspace " + n]
            else if (root.compositor === "niri")
                command = ["bash", "-c",
                    "niri msg action focus-workspace " + n + " 2>/dev/null || "
                    + "niri msg action focus-workspace-index " + n + " 2>/dev/null"]
            else
                command = ["bash", "-c",
                    "qdbus6 org.kde.KWin /KWin org.kde.KWin.setCurrentDesktop " + n + " 2>/dev/null || "
                    + "qdbus org.kde.KWin /KWin org.kde.KWin.setCurrentDesktop " + n + " 2>/dev/null"]
            running = true
        }
        onExited: { busy = false; kwinCurrentDesktopProc.running = true }
    }

    Timer {
        interval: 5000
        repeat: true
        running: true
        onTriggered: {
            if (!kwinSetDesktopProc.busy) {
                kwinCurrentDesktopProc.running = true
                kwinDesktopCountProc.running = true
            }
        }
    }

    // Detached shortcut launches (do not block)
    Process {
        id: shortcutLaunchProc
        property bool busy: false
        function run(cmd, desktop) {
            if (!cmd || !cmd.length) return
            let parts = []
            for (let i = 0; i < cmd.length; i++) {
                const s = String(cmd[i]).replace(/'/g, "'\''")
                parts.push("'" + s + "'")
            }
            const app = parts.join(" ")
            const desk = Number(desktop) || 0
            let script
            if (desk > 0) {
                if (root.compositor === "hyprland") {
                    // Switch workspace then exec (window lands on focused WS)
                    script =
                        "hyprctl dispatch workspace " + desk + "; sleep 0.12; "
                        + "exec " + app + " >/dev/null 2>&1 &"
                } else if (root.compositor === "niri") {
                    script =
                        "niri msg action focus-workspace " + desk + " 2>/dev/null; sleep 0.12; "
                        + "exec " + app + " >/dev/null 2>&1 &"
                } else {
                    script =
                        "qdbus6 org.kde.KWin /KWin org.kde.KWin.setCurrentDesktop " + desk
                        + " 2>/dev/null || "
                        + "qdbus org.kde.KWin /KWin org.kde.KWin.setCurrentDesktop " + desk
                        + " 2>/dev/null; sleep 0.15; "
                        + "exec " + app + " >/dev/null 2>&1 &"
                }
            } else {
                script = "exec " + app + " >/dev/null 2>&1 &"
            }
            command = ["bash", "-c", script]
            running = false
            running = true
            busy = false
        }
        onExited: { busy = false }
    }


    // Load detected shortcuts from apps.json (written by install / detect-apps.sh)
    Process {
        id: appsReadProc
        command: ["bash", "-c",
            "f=\"$HOME/.config/dynamic-island/apps.json\"; "
            + "[ -f \"$f\" ] && cat \"$f\" || echo ''"]
        stdout: StdioCollector {
            onStreamFinished: {
                const raw = (text || "").trim()
                if (!raw) return
                try {
                    const j = JSON.parse(raw)
                    const list = j.apps || j
                    if (!list || !list.length) return
                    const mapped = []
                    for (let i = 0; i < list.length; i++) {
                        const a = list[i]
                        if (!a || !a.cmd || !a.cmd.length) continue
                        mapped.push({
                            icons: a.icons || ["application-x-executable"],
                            cmd: a.cmd,
                            desktop: Number(a.desktop) || 0
                        })
                    }
                    if (mapped.length > 0) {
                        root.appShortcuts = mapped
                        console.log("📦 apps.json loaded:", mapped.length, "shortcuts")
                    }
                } catch (e) {
                    console.log("apps.json parse error", e)
                }
            }
        }
    }

    Process {
        id: settingsReadProc
        command: ["bash", "-c",
            "f=\"$HOME/.config/dynamic-island/settings.json\"; "
            + "[ -f \"$f\" ] && cat \"$f\" || echo '{}'"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const j = JSON.parse((text || "{}").trim() || "{}")
                    if (typeof j.topPillAutoHide === "boolean")
                        root.topPillAutoHide = j.topPillAutoHide
                    if (typeof j.islandAutoHide === "boolean")
                        root.islandAutoHide = j.islandAutoHide
                    if (typeof j.appDockAutoHide === "boolean")
                        root.appDockAutoHide = j.appDockAutoHide
                    if (typeof j.enableAppDock === "boolean")
                        root.enableAppDock = j.enableAppDock
                    if (typeof j.islandAlign === "string"
                            && (j.islandAlign === "center" || j.islandAlign === "left"
                                || j.islandAlign === "right"))
                        root.islandAlign = j.islandAlign
                    if (typeof j.appDockEdge === "string")
                        root.appDockEdge = j.appDockEdge
                    if (typeof j.animProfile === "number")
                        root.applyAnimProfile(j.animProfile)
                } catch (e) {
                    console.log("settings read", e)
                }
            }
        }
    }

    Process {
        id: settingsWriteProc
        function run() {
            const home = Quickshell.env("HOME") || ""
            const json = JSON.stringify({
                topPillAutoHide: root.topPillAutoHide,
                islandAutoHide: root.islandAutoHide,
                appDockAutoHide: root.appDockAutoHide,
                enableAppDock: root.enableAppDock,
                islandAlign: root.islandAlign,
                appDockEdge: root.appDockEdge,
                animProfile: root.animProfile
            })
            running = false
            command = ["bash", "-c",
                "mkdir -p \"" + home + "/.config/dynamic-island\" && "
                + "cat > \"" + home + "/.config/dynamic-island/settings.json\" << 'EOF'\n"
                + json + "\nEOF"]
            running = true
        }
    }


    //=========================================================
    // Notification toast — right side only; slides bottom → top
    //=========================================================
    NumberAnimation {
        id: toastSlideAnim
        target: root
        property: "toastY"
        duration: 680
        easing.type: Easing.OutCubic
    }

    PanelWindow {
        id: notifToast
        visible: root.notifying || root.toastLeaving || root.toastOpacity > 0.02
        color: "transparent"
        exclusiveZone: 0
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

        anchors {
            top: true
            bottom: true
            right: true
        }
        margins.right: 20

        implicitWidth: 400
        mask: Region { item: toastPill }

        Component.onCompleted: {
            try {
                if (notifToast.window && notifToast.window.output) {
                    const g = notifToast.window.output.geometry
                    if (g.height > 0) root.toastScreenH = g.height
                }
            } catch (e) {}
        }

        Rectangle {
            id: toastPill
            anchors.right: parent.right
            width: 360
            height: 76
            y: root.toastY
            radius: 38
            color: root.theme.background
            border.color: root.theme.border
            border.width: 1
            opacity: root.toastOpacity
            clip: true

            Behavior on opacity {
                NumberAnimation { duration: 280; easing.type: Easing.OutCubic }
            }

            layer.enabled: true
            layer.effect: MultiEffect {
                shadowEnabled: true
                shadowColor: "#000000"
                shadowOpacity: 0.5
                shadowBlur: 0.7
                shadowVerticalOffset: 10
            }

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 16
                anchors.rightMargin: 12
                anchors.topMargin: 12
                anchors.bottomMargin: 16
                spacing: 12

                Item {
                    Layout.preferredWidth: 36
                    Layout.preferredHeight: 36
                    Text {
                        anchors.centerIn: parent
                        text: root.notifIconFor(root.currentNotif)
                        font.pixelSize: 20
                        visible: toastAppIcon.status !== Image.Ready
                    }
                    Image {
                        id: toastAppIcon
                        anchors.centerIn: parent
                        width: 28; height: 28
                        source: {
                            if (!root.currentNotif) return ""
                            const a = root.currentNotif.appIcon || ""
                            if (a.startsWith("file:") || a.startsWith("image:") || a.startsWith("/"))
                                return a
                            return Quickshell.iconPath(a, true) || ""
                        }
                        fillMode: Image.PreserveAspectFit
                        smooth: true
                        asynchronous: true
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 2
                    Text {
                        text: root.currentNotif ? (root.currentNotif.appName || "Notification") : ""
                        color: "#a1a1aa"
                        font.pixelSize: 10
                        font.weight: Font.Medium
                        elide: Text.ElideRight
                        Layout.fillWidth: true
                    }
                    Text {
                        text: root.currentNotif ? (root.currentNotif.summary || "") : ""
                        color: root.theme.onSurface
                        font.pixelSize: 13
                        font.weight: Font.DemiBold
                        elide: Text.ElideRight
                        Layout.fillWidth: true
                        maximumLineCount: 1
                    }
                    Text {
                        visible: !!(root.currentNotif && root.currentNotif.body)
                        text: root.currentNotif ? (root.currentNotif.body || "") : ""
                        color: "#a1a1aa"
                        font.pixelSize: 11
                        elide: Text.ElideRight
                        maximumLineCount: 1
                        Layout.fillWidth: true
                    }
                }

                Text {
                    text: "✕"
                    color: "#71717a"
                    font.pixelSize: 14
                    Layout.alignment: Qt.AlignVCenter
                    MouseArea {
                        anchors.fill: parent
                        anchors.margins: -10
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.dismissCurrentNotif()
                    }
                }
            }

            Item {
                id: toastNotifTrack
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                anchors.margins: 12
                height: 3
                Rectangle {
                    anchors.fill: parent
                    radius: 2
                    color: "#2a2a2e"
                }
                Rectangle {
                    id: toastNotifBar
                    anchors.left: parent.left
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    width: parent.width
                    radius: 2
                    color: root.theme.primary
                }
                NumberAnimation {
                    id: toastNotifCountdown
                    target: toastNotifBar
                    property: "width"
                    to: 0
                    easing.type: Easing.Linear
                }
            }

            MouseArea {
                anchors.fill: parent
                z: -1
                onClicked: root.invokeDefaultAction()
            }
        }
    }

    NotificationServer {
        id: notifServer
        keepOnReload: false
        onNotification: (notification) => {
            // Always sanitize — blocks terminal palette dumps / OSC noise
            root.enqueueNotif(notification)
        }
    }

    Timer {
        id: notifDismissTimer
        repeat: false
        onTriggered: root.dismissCurrentNotif()
    }

    Timer {
        id: advanceTimer
        interval: 400
        repeat: false
        onTriggered: root.showNextNotif()
    }

    Timer {
        id: toastClearTimer
        interval: 420
        repeat: false
        onTriggered: {
            root.notifying = false
            root.currentNotif = null
            root.toastLeaving = false
            advanceTimer.restart()
        }
    }

    // Clock tick
    Timer {
        interval: 1000
        repeat: true
        running: true
        onTriggered: root.now = new Date()
    }


    //=========================================================
    // Volume OSD + optional dock + control center
    //=========================================================

    LazyLoader {
        active: root.showVolumeOsd
        IslandWidgets.VolumeOsd {
            volumePercent: root.volumePercent
            volumeMuted: root.volumeMuted
            accent: root.theme.primary
            surface: root.theme.background
            textColor: root.theme.onSurface
        }
    }

    //=========================================================
    // Full-screen wallpaper carousel (NOT inside the island pill)
    //=========================================================
    PanelWindow {
        id: wallpaperPicker
        visible: root.wallpaperPickerOpen
        color: "transparent"
        exclusiveZone: 0
        // Cover entire output
        anchors {
            left: true
            right: true
            top: true
            bottom: true
        }
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand

        // Capture keys on the overlay
        Item {
            anchors.fill: parent
            focus: root.wallpaperPickerOpen
            Keys.onEscapePressed: root.closeWallpaperPicker()
            Keys.onPressed: (event) => {
                const n = root.wallpaperList.length
                if (n <= 0) return
                if (event.key === Qt.Key_Left || event.key === Qt.Key_H) {
                    wpList.currentIndex = Math.max(0, wpList.currentIndex - 1)
                    event.accepted = true
                } else if (event.key === Qt.Key_Right || event.key === Qt.Key_L) {
                    wpList.currentIndex = Math.min(n - 1, wpList.currentIndex + 1)
                    event.accepted = true
                } else if (event.key === Qt.Key_Home) {
                    wpList.currentIndex = 0
                    event.accepted = true
                } else if (event.key === Qt.Key_End) {
                    wpList.currentIndex = n - 1
                    event.accepted = true
                } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter
                           || event.key === Qt.Key_Space) {
                    root.selectWallpaperAt(wpList.currentIndex)
                    event.accepted = true
                } else if (event.key === Qt.Key_PageDown) {
                    wpList.currentIndex = Math.min(n - 1, wpList.currentIndex + 5)
                    event.accepted = true
                } else if (event.key === Qt.Key_PageUp) {
                    wpList.currentIndex = Math.max(0, wpList.currentIndex - 5)
                    event.accepted = true
                }
            }

            // Blurred desktop backdrop
            Image {
                anchors.fill: parent
                source: root.fileUrl(root.wallpaperPath)
                fillMode: Image.PreserveAspectCrop
                asynchronous: true
                visible: status === Image.Ready
                layer.enabled: true
                layer.effect: MultiEffect {
                    blurEnabled: true
                    blurMax: 64
                    blur: 1.0
                    saturation: 0.55
                }
            }
            // Heavy dim + edge vignette (match cover-flow reference)
            Rectangle {
                anchors.fill: parent
                color: "#e006060a"
            }
            Rectangle {
                anchors.fill: parent
                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0.0; color: "#f0000000" }
                    GradientStop { position: 0.18; color: "#00000000" }
                    GradientStop { position: 0.82; color: "#00000000" }
                    GradientStop { position: 1.0; color: "#f0000000" }
                }
            }
            // Click empty dim to close
            MouseArea {
                anchors.fill: parent
                z: 0
                onClicked: root.closeWallpaperPicker()
            }

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 48
                spacing: 18
                z: 1

                RowLayout {
                    Layout.fillWidth: true
                    Text {
                        text: "Wallpapers"
                        color: "#f4f4f5"
                        font.pixelSize: 22
                        font.weight: Font.DemiBold
                        Layout.fillWidth: true
                    }
                    Text {
                        text: root.wallpaperList.length
                              ? ((wpList.currentIndex + 1) + " / " + root.wallpaperList.length)
                              : "…"
                        color: "#a1a1aa"
                        font.pixelSize: 14
                        font.family: "monospace"
                    }
                    Text {
                        text: "✕"
                        color: "#d4d4d8"
                        font.pixelSize: 20
                        MouseArea {
                            anchors.fill: parent
                            anchors.margins: -10
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.closeWallpaperPicker()
                        }
                    }
                }

                // Cover-flow style carousel (angled side cards, large center)
                ListView {
                    id: wpList
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    orientation: ListView.Horizontal
                    clip: false
                    // Negative spacing = cards sit close / overlap (cover-flow)
                    spacing: -90
                    model: root.wallpaperList
                    currentIndex: root.wallpaperPickerIndex
                    highlightRangeMode: ListView.StrictlyEnforceRange
                    preferredHighlightBegin: width * 0.5 - 200
                    preferredHighlightEnd: width * 0.5 + 200
                    highlightMoveDuration: 360
                    highlightMoveVelocity: -1
                    snapMode: ListView.SnapToItem
                    boundsBehavior: Flickable.DragOverBounds
                    maximumFlickVelocity: 3200
                    flickDeceleration: 2000
                    focus: true
                    keyNavigationEnabled: true
                    cacheBuffer: 2800
                    reuseItems: false

                    onCurrentIndexChanged: {
                        if (currentIndex >= 0)
                            root.wallpaperPickerIndex = currentIndex
                    }

                    delegate: Item {
                        id: card
                        required property int index
                        required property var modelData

                        readonly property int dist: Math.abs(index - wpList.currentIndex)
                        // Landscape preview cards, close together
                        readonly property real cardW: Math.min(wpList.width * 0.42, 560)
                        readonly property real cardH: Math.min(wpList.height * 0.78, cardW * 0.62)

                        // Narrow cell so negative spacing pulls neighbors in
                        width: cardW * 0.55
                        height: wpList.height
                        z: 100 - dist
                        scale: dist === 0 ? 1.08 : Math.max(0.62, 0.9 - dist * 0.09)
                        opacity: dist === 0 ? 1.0 : Math.max(0.4, 0.88 - dist * 0.11)

                        Behavior on scale { NumberAnimation { duration: 300; easing.type: Easing.OutCubic } }
                        Behavior on opacity { NumberAnimation { duration: 300; easing.type: Easing.OutCubic } }

                        Rectangle {
                            id: frame
                            anchors.centerIn: parent
                            width: card.cardW
                            height: card.cardH
                            radius: 8
                            color: "#0a0a0c"
                            border.width: card.dist === 0 ? 2 : 0
                            border.color: root.theme.primary
                            clip: true

                            transform: Rotation {
                                origin.x: frame.width / 2
                                origin.y: frame.height / 2
                                angle: card.dist === 0 ? 0
                                       : (card.index < wpList.currentIndex ? -8 : 8) * Math.min(card.dist, 3)
                                Behavior on angle { NumberAnimation { duration: 300; easing.type: Easing.OutCubic } }
                            }

                            layer.enabled: card.dist === 0
                            layer.effect: MultiEffect {
                                shadowEnabled: true
                                shadowColor: "#000000"
                                shadowOpacity: 0.55
                                shadowBlur: 0.7
                                shadowVerticalOffset: 12
                            }

                            Image {
                                id: wpImg
                                anchors.fill: parent
                                source: root.fileUrl(card.modelData)
                                fillMode: Image.PreserveAspectCrop
                                asynchronous: true
                                cache: true
                                smooth: true
                                mipmap: true
                            }

                            Rectangle {
                                anchors.fill: parent
                                color: "#1a1a1e"
                                visible: wpImg.status !== Image.Ready
                                Text {
                                    anchors.centerIn: parent
                                    text: wpImg.status === Image.Error ? "Failed" : "…"
                                    color: "#71717a"
                                    font.pixelSize: 12
                                }
                            }

                            Rectangle {
                                anchors.fill: parent
                                color: "#80000000"
                                visible: card.dist > 0
                                opacity: Math.min(0.55, 0.15 + card.dist * 0.12)
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    if (wpList.currentIndex === card.index)
                                        root.selectWallpaperAt(card.index)
                                    else
                                        wpList.currentIndex = card.index
                                }
                            }
                        }
                    }

                    Text {
                        anchors.centerIn: parent
                        visible: root.wallpaperList.length === 0
                        text: "No wallpapers found\\n~/.config/variety/Downloaded"
                        color: "#a1a1aa"
                        font.pixelSize: 14
                        horizontalAlignment: Text.AlignHCenter
                    }
                }

                Text {
                    Layout.alignment: Qt.AlignHCenter
                    text: "← → browse   ·   Enter set   ·   Esc close"
                    color: "#71717a"
                    font.pixelSize: 12
                }

                RowLayout {
                    Layout.alignment: Qt.AlignHCenter
                    spacing: 16
                    Rectangle {
                        width: 140; height: 42; radius: 21
                        color: "#1c1c1f"
                        border.color: "#3f3f46"
                        border.width: 1
                        Text {
                            anchors.centerIn: parent
                            text: "Cancel"
                            color: "#d4d4d8"
                            font.pixelSize: 13
                        }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.closeWallpaperPicker()
                        }
                    }
                    Rectangle {
                        width: 160; height: 42; radius: 21
                        color: root.theme.primary
                        opacity: root.wallpaperList.length ? 1 : 0.4
                        Text {
                            anchors.centerIn: parent
                            text: "Set wallpaper"
                            color: "#ffffff"
                            font.pixelSize: 13
                            font.weight: Font.DemiBold
                        }
                        MouseArea {
                            anchors.fill: parent
                            enabled: root.wallpaperList.length > 0
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.selectWallpaperAt(wpList.currentIndex)
                        }
                    }
                }
            }
        }
    }

    // Control center — floating card (does NOT resize the island pill)
    PanelWindow {
        id: settingsPopup
        visible: root.settingsOpen
        color: "transparent"
        exclusiveZone: 0
        implicitWidth: 400
        implicitHeight: 520
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand
        // Don't let the full bottom band steal scroll when open
        mask: Region { item: settingsCard }

        anchors {
            bottom: true
            left: true
            right: true
        }
        margins {
            bottom: 96
            left: 0
            right: 0
        }

        // Click outside disabled when masked to card — use ✕ to close
        // (full-window MouseArea was eating desktop scroll)


        Rectangle {
            id: settingsCard
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            width: 340
            height: 460
            radius: 18
            color: root.theme.background
            border.color: root.theme.border
            border.width: 1

            MouseArea {
                anchors.fill: parent
                // absorb clicks so dimmer does not close when clicking card
                onClicked: {}
            }

            layer.enabled: true
            layer.effect: MultiEffect {
                shadowEnabled: true
                shadowColor: "#000000"
                shadowOpacity: 0.5
                shadowBlur: 0.75
                shadowVerticalOffset: 12
            }

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 16
                spacing: 12

                RowLayout {
                    Layout.fillWidth: true
                    Text {
                        text: "Control center"
                        color: root.theme.onSurface
                        font.pixelSize: 15
                        font.weight: Font.DemiBold
                        Layout.fillWidth: true
                    }
                    Text {
                        text: "✕"
                        color: "#a1a1aa"
                        font.pixelSize: 16
                        MouseArea {
                            anchors.fill: parent
                            anchors.margins: -10
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.settingsOpen = false
                        }
                    }
                }

                Text {
                    text: "Animation"
                    color: "#71717a"
                    font.pixelSize: 11
                    font.weight: Font.Medium
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8
                    Repeater {
                        model: [
                            { label: "Snappy", id: 0 },
                            { label: "Normal", id: 1 },
                            { label: "Soft", id: 2 }
                        ]
                        delegate: Rectangle {
                            required property var modelData
                            Layout.fillWidth: true
                            height: 36
                            radius: 12
                            color: root.animProfile === modelData.id
                                   ? root.theme.primary : "#1a1a1e"
                            border.color: "#2a2a2e"
                            border.width: root.animProfile === modelData.id ? 0 : 1
                            Text {
                                anchors.centerIn: parent
                                text: modelData.label
                                color: root.animProfile === modelData.id ? "#ffffff" : "#d4d4d8"
                                font.pixelSize: 12
                                font.weight: Font.Medium
                            }
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.applyAnimProfile(modelData.id)
                            }
                        }
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    height: 1
                    color: "#2a2a2e"
                }

                Text {
                    text: "Main pill position"
                    color: "#71717a"
                    font.pixelSize: 11
                    font.weight: Font.Medium
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8
                    Repeater {
                        model: [
                            { label: "Left", id: "left" },
                            { label: "Center", id: "center" },
                            { label: "Right", id: "right" }
                        ]
                        delegate: Rectangle {
                            required property var modelData
                            Layout.fillWidth: true
                            height: 34
                            radius: 12
                            color: root.islandAlign === modelData.id
                                   ? root.theme.primary : "#1a1a1e"
                            border.color: "#2a2a2e"
                            border.width: root.islandAlign === modelData.id ? 0 : 1
                            Text {
                                anchors.centerIn: parent
                                text: modelData.label
                                color: root.islandAlign === modelData.id ? "#ffffff" : "#d4d4d8"
                                font.pixelSize: 12
                                font.weight: Font.Medium
                            }
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    root.islandAlign = modelData.id
                                    root.saveIslandSettings()
                                }
                            }
                        }
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    height: 1
                    color: "#2a2a2e"
                }

                Text {
                    text: "Autohide"
                    color: "#71717a"
                    font.pixelSize: 11
                    font.weight: Font.Medium
                }

                // Top pill
                RowLayout {
                    Layout.fillWidth: true
                    Text {
                        text: "Top pill"
                        color: root.theme.onSurface
                        font.pixelSize: 13
                        Layout.fillWidth: true
                    }
                    Rectangle {
                        width: 48; height: 28; radius: 14
                        color: root.topPillAutoHide ? root.theme.primary : "#2a2a2e"
                        Behavior on color { ColorAnimation { duration: 120 } }
                        Rectangle {
                            width: 22; height: 22; radius: 11
                            color: "#ffffff"
                            anchors.verticalCenter: parent.verticalCenter
                            x: root.topPillAutoHide ? parent.width - width - 3 : 3
                            Behavior on x {
                                NumberAnimation { duration: 140; easing.type: Easing.OutCubic }
                            }
                        }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                root.topPillAutoHide = !root.topPillAutoHide
                                root.saveIslandSettings()
                            }
                        }
                    }
                }

                // Main island
                RowLayout {
                    Layout.fillWidth: true
                    Text {
                        text: "Main pill"
                        color: root.theme.onSurface
                        font.pixelSize: 13
                        Layout.fillWidth: true
                    }
                    Rectangle {
                        width: 48; height: 28; radius: 14
                        color: root.islandAutoHide ? root.theme.primary : "#2a2a2e"
                        Behavior on color { ColorAnimation { duration: 120 } }
                        Rectangle {
                            width: 22; height: 22; radius: 11
                            color: "#ffffff"
                            anchors.verticalCenter: parent.verticalCenter
                            x: root.islandAutoHide ? parent.width - width - 3 : 3
                            Behavior on x {
                                NumberAnimation { duration: 140; easing.type: Easing.OutCubic }
                            }
                        }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                root.islandAutoHide = !root.islandAutoHide
                                if (!root.islandAutoHide)
                                    root.islandHovering = true
                                root.saveIslandSettings()
                            }
                        }
                    }
                }

                // App dock enable
                RowLayout {
                    Layout.fillWidth: true
                    Text {
                        text: "Side dock"
                        color: root.theme.onSurface
                        font.pixelSize: 13
                        Layout.fillWidth: true
                    }
                    Rectangle {
                        width: 48; height: 28; radius: 14
                        color: root.enableAppDock ? root.theme.primary : "#2a2a2e"
                        Behavior on color { ColorAnimation { duration: 120 } }
                        Rectangle {
                            width: 22; height: 22; radius: 11
                            color: "#ffffff"
                            anchors.verticalCenter: parent.verticalCenter
                            x: root.enableAppDock ? parent.width - width - 3 : 3
                            Behavior on x {
                                NumberAnimation { duration: 140; easing.type: Easing.OutCubic }
                            }
                        }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                root.enableAppDock = !root.enableAppDock
                                root.saveIslandSettings()
                            }
                        }
                    }
                }

                // App dock autohide
                RowLayout {
                    Layout.fillWidth: true
                    enabled: root.enableAppDock
                    opacity: root.enableAppDock ? 1 : 0.4
                    Text {
                        text: "Dock autohide"
                        color: root.theme.onSurface
                        font.pixelSize: 13
                        Layout.fillWidth: true
                    }
                    Rectangle {
                        width: 48; height: 28; radius: 14
                        color: root.appDockAutoHide ? root.theme.primary : "#2a2a2e"
                        Behavior on color { ColorAnimation { duration: 120 } }
                        Rectangle {
                            width: 22; height: 22; radius: 11
                            color: "#ffffff"
                            anchors.verticalCenter: parent.verticalCenter
                            x: root.appDockAutoHide ? parent.width - width - 3 : 3
                            Behavior on x {
                                NumberAnimation { duration: 140; easing.type: Easing.OutCubic }
                            }
                        }
                        MouseArea {
                            anchors.fill: parent
                            enabled: root.enableAppDock
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                root.appDockAutoHide = !root.appDockAutoHide
                                root.saveIslandSettings()
                            }
                        }
                    }
                }

                Item { Layout.fillHeight: true }

                Text {
                    Layout.alignment: Qt.AlignHCenter
                    text: "Saved automatically · does not resize the pill"
                    color: "#52525b"
                    font.pixelSize: 10
                }
            }
        }
    }

    IslandWidgets.AppDock {
        visible: root.enableAppDock
        edge: root.appDockEdge
        autoHide: root.appDockAutoHide
        apps: root.appShortcuts
        showPower: true
        surface: "#8c0c0c10"
        borderColor: "#40ffffff"
        hoverFill: root.topHoverFill
        accent: root.theme.primary
        iconSize: 28
        edgeMargin: 16
        onPowerClicked: {
            island.expanded = true
            root.powerOpen = true
            root.pendingPowerAction = ""
            root.calendarOpen = false
            root.notifHistoryOpen = false
            root.wallpaperPickerOpen = false
            root.settingsOpen = false
        }
    }

    IpcHandler {
        target: "island"
        function toggle(): void { island.expanded = !island.expanded }
        function openLauncher(): void { rofiLauncherProc.run() }
        function lock(): void { powerActionProc.run("lock") }
        function togglePlay(): void {
            if (root.activePlayer && root.activePlayer.canTogglePlaying)
                root.activePlayer.togglePlaying()
        }
        function nextTrack(): void {
            if (root.activePlayer && root.activePlayer.canGoNext)
                root.activePlayer.next()
        }
        function prevTrack(): void {
            if (root.activePlayer && root.activePlayer.canGoPrevious)
                root.activePlayer.previous()
        }
    }

    Component.onCompleted: {
        pgrepVariety.running = true
        ipLookup.running = true
        updateCalendarDays()
        volumeGetProc.running = true
        muteGetProc.running = true
        brightnessGetProc.running = true
        defaultSinkProc.running = true
        updateBatteryFromUPower()
        rofiThemeGenProc.run()
        kdeColorSchemeGenProc.run()
        // gtk theme gen disabled — leave Thunar as-is
        wifiStatusProc.running = true
        wifiSSIDProc.running = true
        btStatusProc.running = true
        varietyWallpaperGetProc.run()
        kwinCurrentDesktopProc.running = true
        kwinDesktopCountProc.running = true
        activeWindowProc.running = true
        if (typeof appsReadProc !== "undefined")
            appsReadProc.running = true
        root.loadIslandSettings()
        console.log("🔄 Dynamic Island loaded — wallpaper + apps restore on boot")
    }
}
