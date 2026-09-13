import QtQuick
import QtQuick.Layouts
import QtQuick.Effects
import Quickshell
import Quickshell.Io
import Quickshell.Wayland

PanelWindow {
    id: dock

    property string edge: "left"
    property var apps: []
    property color surface: "#c0101016"
    property color borderColor: "#55ffffff"
    property color hoverFill: "#33ffffff"
    property color accent: "#3b82f6"
    property real iconSize: 30
    property real pad: 8
    property real edgeMargin: 6
    property bool showPower: true
    property bool autoHide: true
    property real peekPx: 6
    property int hideDelayMs: 550

    signal powerClicked()

    readonly property bool vertical: edge === "left" || edge === "right"
    property bool hovering: false
    readonly property bool revealed: !autoHide || hovering

    // Mid-height window on the edge — NOT full screen (full-height stole mouse)
    anchors {
        left: edge === "left" || edge === "bottom"
        right: edge === "right" || edge === "bottom"
        top: vertical
        bottom: vertical || edge === "bottom"
    }
    margins {
        left: edge === "left" ? edgeMargin : 0
        right: edge === "right" ? edgeMargin : 0
        top: vertical ? 140 : 0
        bottom: vertical ? 140 : (edge === "bottom" ? edgeMargin : 0)
    }

    exclusiveZone: 0
    color: "transparent"
    implicitWidth: vertical ? (iconSize + pad * 2 + peekPx + 14) : 420
    implicitHeight: {
        const n = (apps ? apps.length : 0) + (showPower ? 1 : 0)
        const body = n * (iconSize + 6) + Math.max(0, n - 1) * 8 + pad * 2
        return Math.max(body + 20, 100)
    }

    WlrLayershell.layer: WlrLayer.Top
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    // Input only on the visible dock body (critical for mouse on desktop)
    mask: Region { item: dockBody }

    function iconFor(entry) {
        if (!entry) return Quickshell.iconPath("application-x-executable")
        const icons = entry.icons || []
        for (let i = 0; i < icons.length; i++) {
            const p = Quickshell.iconPath(icons[i], true)
            if (p && p.length) return p
        }
        return Quickshell.iconPath("application-x-executable")
    }

    // Accept { cmd, desktop } entry or raw cmd array
    function launch(entry) {
        let cmd = entry
        let desktop = 0
        if (entry && typeof entry === "object" && entry.cmd) {
            cmd = entry.cmd
            desktop = Number(entry.desktop) || 0
        }
        if (!cmd || !cmd.length) {
            console.log("AppDock.launch: empty cmd", JSON.stringify(entry))
            return
        }
        let parts = []
        for (let i = 0; i < cmd.length; i++) {
            const s = String(cmd[i]).replace(/'/g, "'\\''")
            parts.push("'" + s + "'")
        }
        const app = parts.join(" ")
        let script
        if (desktop > 0) {
            // Auto: Hyprland / niri / Plasma
            script =
                "if [ -n \"$HYPRLAND_INSTANCE_SIGNATURE\" ] || hyprctl monitors -j >/dev/null 2>&1; then "
                + "hyprctl dispatch workspace " + desktop + "; sleep 0.12; "
                + "elif [ -n \"$NIRI_SOCKET\" ]; then "
                + "niri msg action focus-workspace " + desktop + " 2>/dev/null; sleep 0.12; "
                + "else "
                + "qdbus6 org.kde.KWin /KWin org.kde.KWin.setCurrentDesktop " + desktop + " 2>/dev/null || "
                + "qdbus org.kde.KWin /KWin org.kde.KWin.setCurrentDesktop " + desktop + " 2>/dev/null; sleep 0.15; "
                + "fi; "
                + "exec " + app + " >/dev/null 2>&1 &"
        } else {
            script = "exec " + app + " >/dev/null 2>&1 &"
        }
        console.log("AppDock.launch desk=", desktop, app)
        launchProc.command = ["bash", "-c", script]
        launchProc.running = false
        launchProc.running = true
    }

    Process { id: launchProc }

    Timer {
        id: hideTimer
        interval: dock.hideDelayMs
        onTriggered: dock.hovering = false
    }

    Rectangle {
        id: dockBody
        anchors.verticalCenter: parent.verticalCenter
        anchors.left: dock.edge === "left" ? parent.left : undefined
        anchors.right: dock.edge === "right" ? parent.right : undefined
        anchors.bottom: dock.edge === "bottom" ? parent.bottom : undefined
        anchors.horizontalCenter: !dock.vertical ? parent.horizontalCenter : undefined

        width: dock.vertical ? (dock.iconSize + dock.pad * 2) : (flow.implicitWidth + dock.pad * 2)
        height: dock.vertical ? (flow.implicitHeight + dock.pad * 2) : (dock.iconSize + dock.pad * 2)
        radius: dock.vertical ? width / 2 : height / 2
        color: dock.surface
        border.color: dock.borderColor
        border.width: 1

        opacity: dock.revealed ? 1 : 0.45
        transform: Translate {
            x: {
                if (!dock.autoHide || dock.revealed) return 0
                if (dock.edge === "left") return -(dockBody.width - dock.peekPx)
                if (dock.edge === "right") return (dockBody.width - dock.peekPx)
                return 0
            }
            y: (!dock.autoHide || dock.revealed || dock.edge !== "bottom")
                 ? 0 : (dockBody.height - dock.peekPx)
            Behavior on x { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
            Behavior on y { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
        }
        Behavior on opacity { NumberAnimation { duration: 140 } }

        MouseArea {
            anchors.fill: parent
            z: 0
            hoverEnabled: true
            acceptedButtons: Qt.NoButton
            onContainsMouseChanged: {
                if (containsMouse) {
                    hideTimer.stop()
                    dock.hovering = true
                } else {
                    hideTimer.restart()
                }
            }
        }

        layer.enabled: true
        layer.effect: MultiEffect {
            shadowEnabled: true
            shadowColor: "#000000"
            shadowOpacity: 0.3
            shadowBlur: 0.4
            shadowHorizontalOffset: dock.edge === "left" ? 3 : (dock.edge === "right" ? -3 : 0)
            shadowVerticalOffset: dock.edge === "bottom" ? 3 : 0
        }

        Flow {
            id: flow
            anchors.centerIn: parent
            z: 1
            width: dock.vertical ? dock.iconSize + 6 : undefined
            height: dock.vertical ? undefined : dock.iconSize + 6
            flow: dock.vertical ? Flow.TopToBottom : Flow.LeftToRight
            spacing: 8

            Repeater {
                model: dock.apps
                delegate: Item {
                    required property var modelData
                    width: dock.iconSize + 6
                    height: dock.iconSize + 6
                    scale: m.containsMouse ? 1.12 : 1.0
                    Behavior on scale { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }

                    Rectangle {
                        anchors.fill: parent
                        radius: 10
                        color: m.containsMouse ? dock.hoverFill : "transparent"
                    }
                    Image {
                        anchors.centerIn: parent
                        width: dock.iconSize
                        height: dock.iconSize
                        source: dock.iconFor(modelData)
                        sourceSize.width: dock.iconSize
                        sourceSize.height: dock.iconSize
                        smooth: true
                        mipmap: true
                        asynchronous: true
                    }
                    MouseArea {
                        id: m
                        anchors.fill: parent
                        z: 2
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            hideTimer.stop()
                            dock.hovering = true
                            dock.launch(modelData)
                        }
                    }
                }
            }

            Item {
                visible: dock.showPower
                width: dock.iconSize + 6
                height: dock.iconSize + 6
                scale: pm.containsMouse ? 1.12 : 1.0
                Behavior on scale { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
                Rectangle {
                    anchors.fill: parent
                    radius: 10
                    color: pm.containsMouse ? "#33ef4444" : "transparent"
                }
                Text {
                    anchors.centerIn: parent
                    text: "⏻"
                    font.pixelSize: Math.round(dock.iconSize * 0.75)
                    color: pm.containsMouse ? "#fca5a5" : "#e4e4e7"
                }
                MouseArea {
                    id: pm
                    anchors.fill: parent
                    z: 2
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: dock.powerClicked()
                }
            }
        }
    }
}
