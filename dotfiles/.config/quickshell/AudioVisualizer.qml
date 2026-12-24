// -----------------------------------------------------------------------------
// dotfiles/.config/quickshell/AudioVisualizer.qml
// Visualizador de espectro minimalista con cava en el borde inferior
// (#89b4fa -> #b4befe sobre fondo transparente, click-through).
// Se activa/desactiva vía IPC: qs ipc call cava toggle (Super + A).
// -----------------------------------------------------------------------------
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland

PanelWindow {
    id: vis
    required property Theme theme
    property bool active: false
    readonly property int barCount: 56
    property var bars: {
        const arr = []
        for (let i = 0; i < barCount; i++) arr.push(0)
        return arr
    }

    readonly property string cavaConfig: {
        const xdg = Quickshell.env("XDG_CONFIG_HOME")
        const base = (xdg && xdg.length > 0) ? xdg : (Quickshell.env("HOME") + "/.config")
        return base + "/quickshell/cava-raw.conf"
    }

    visible: vis.active
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    implicitHeight: 96

    anchors {
        bottom: true
        left: true
        right: true
    }

    WlrLayershell.namespace: "qs-cava"
    WlrLayershell.layer: WlrLayer.Top
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    // Completamente transparente a clics del ratón
    mask: Region {}

    onActiveChanged: {
        if (!vis.active) {
            cavaProc.lastRaw = ""
            const zero = []
            for (let i = 0; i < vis.barCount; i++) zero.push(0)
            vis.bars = zero
        }
    }

    Process {
        id: cavaProc
        property string lastRaw: ""
        running: vis.active
        command: ["cava", "-p", vis.cavaConfig]

        stdout: SplitParser {
            onRead: data => {
                const raw = data.trim()
                if (raw.length === 0 || raw === cavaProc.lastRaw) return
                cavaProc.lastRaw = raw
                const parts = raw.split(";")
                const out = []
                for (let i = 0; i < vis.barCount; i++) {
                    const v = i < parts.length ? parseInt(parts[i], 10) : 0
                    out.push(isNaN(v) ? 0 : Math.max(0, Math.min(100, v)))
                }
                vis.bars = out
            }
        }
    }

    Item {
        anchors.fill: parent
        anchors.leftMargin: 36
        anchors.rightMargin: 36
        anchors.bottomMargin: 6

        Row {
            id: barRow
            anchors.fill: parent
            spacing: 4

            Repeater {
                model: vis.barCount

                delegate: Item {
                    id: slot
                    required property int index
                    width: Math.max(3, (barRow.width - (vis.barCount - 1) * barRow.spacing) / vis.barCount)
                    height: barRow.height

                    readonly property real level: (slot.index < vis.bars.length) ? vis.bars[slot.index] / 100.0 : 0.0
                    readonly property real targetH: Math.max(2, level * (slot.height - 6))

                    Rectangle {
                        anchors.bottom: parent.bottom
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: parent.width
                        height: slot.targetH
                        radius: Math.min(width / 2, 4)
                        opacity: 0.25 + 0.72 * slot.level

                        gradient: Gradient {
                            GradientStop { position: 0.0; color: vis.theme.accentHover }
                            GradientStop { position: 0.45; color: vis.theme.accent }
                            GradientStop { position: 1.0; color: vis.theme.muted }
                        }

                        Behavior on height {
                            enabled: vis.active && vis.visible
                            NumberAnimation { duration: 45; easing.type: Easing.OutQuad }
                        }

                        Behavior on opacity {
                            enabled: vis.active && vis.visible
                            NumberAnimation { duration: 60 }
                        }
                    }
                }
            }
        }
    }
}
