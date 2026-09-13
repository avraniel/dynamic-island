import QtQuick
import QtQuick.Layouts
import QtQuick.Effects
import Quickshell
import Quickshell.Wayland

// Transient volume OSD — shown via LazyLoader when volume changes
PanelWindow {
    id: osd
    property int volumePercent: 0
    property bool volumeMuted: false
    property color accent: "#3b82f6"
    property color surface: "#0d0d0f"
    // NOTE: do not name properties onXxx — QML treats those as signal handlers
    property color textColor: "#f4f4f5"

    // PanelWindow only supports edge anchors (not horizontalCenter)
    anchors {
        bottom: true
    }
    margins.bottom: 130
    exclusiveZone: 0
    implicitWidth: 280
    implicitHeight: 52
    color: "transparent"
    mask: Region { item: osdBody }

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    Rectangle {
        id: osdBody
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        width: 280
        height: 52
        radius: height / 2
        color: osd.surface
        border.color: Qt.rgba(1, 1, 1, 0.08)
        border.width: 1
        opacity: 0
        scale: 0.92

        Component.onCompleted: {
            opacity = 1
            scale = 1
        }
        Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
        Behavior on scale { NumberAnimation { duration: 220; easing.type: Easing.OutBack } }

        layer.enabled: true
        layer.effect: MultiEffect {
            shadowEnabled: true
            shadowColor: "#000000"
            shadowOpacity: 0.25
            shadowBlur: 0.32
            shadowVerticalOffset: 6
        }

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 16
            anchors.rightMargin: 18
            spacing: 12

            Text {
                text: {
                    if (osd.volumeMuted || osd.volumePercent <= 0) return "🔇"
                    if (osd.volumePercent < 35) return "🔈"
                    if (osd.volumePercent < 70) return "🔉"
                    return "🔊"
                }
                font.pixelSize: 18
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 8
                radius: 4
                color: "#232327"
                Rectangle {
                    width: parent.width * Math.max(0, Math.min(1, osd.volumePercent / 100))
                    height: parent.height
                    radius: 4
                    color: osd.volumeMuted ? "#71717a" : osd.accent
                    Behavior on width { NumberAnimation { duration: 120 } }
                }
            }

            Text {
                text: (osd.volumeMuted ? "Mute" : (osd.volumePercent + "%"))
                color: osd.textColor
                font.pixelSize: 12
                font.family: "monospace"
                font.weight: Font.DemiBold
                Layout.preferredWidth: 44
                horizontalAlignment: Text.AlignRight
            }
        }
    }
}
