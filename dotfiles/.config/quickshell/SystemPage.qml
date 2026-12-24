// -----------------------------------------------------------------------------
// dotfiles/.config/quickshell/SystemPage.qml
// Página 3 (Sistema): Uso de discos + resumen de sesión + Top 5 procesos
// (CPU/RAM, actualizados solo cuando esta página está visible) + Notas rápidas
// (Scratchpad) con autoguardado en ~/.local/share/quickshell/notes.txt.
// -----------------------------------------------------------------------------
import QtQuick
import Quickshell
import Quickshell.Io

Row {
    id: sp
    required property Theme theme
    required property string configDir
    required property bool pageActive

    // Estado expuesto a Dashboard.qml
    signal escapeFromInput()
    readonly property bool inputFocused: notesEdit.activeFocus

    function clearInputFocus(): void {
        notesEdit.focus = false
    }

    function flushNotes(): void {
        if (sp.notesDirty) {
            saveNotesTimer.stop()
            notesFile.setText(notesEdit.text)
        }
    }

    spacing: 18

    // --- Directorio persistente (~/.local/share/quickshell) ------------------
    readonly property string dataDir: {
        const xdg = Quickshell.env("XDG_DATA_HOME")
        const base = (xdg && xdg.length > 0) ? xdg : (Quickshell.env("HOME") + "/.local/share")
        return base + "/quickshell"
    }
    readonly property string backendBin: Quickshell.env("HOME") + "/.local/bin/qs-backend"
    readonly property string notesPath: dataDir + "/notes.txt"
    property bool dataReady: false

    property var disks: []
    property string uptimeText: "--"
    property string kernelText: "--"
    property string pkgCount: "--"
    property var topCpu: []
    property var topMem: []
    property string procSort: "cpu" // "cpu" | "ram"

    property bool notesLoaded: false
    property bool notesDirty: false
    property string notesStatus: "guardado"
    property bool ignoreNextTextChange: false

    Process {
        id: mkdirProc
        running: true
        command: ["bash", "-c", "mkdir -p \"$1\" && { [ -f \"$2\" ] || : > \"$2\"; }", "_", sp.dataDir, sp.notesPath]
        onExited: {
            sp.dataReady = true
            notesFile.reload()
        }
    }

    Process {
        id: sysProc
        command: [sp.backendBin, "sysinfo"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const d = JSON.parse(this.text.trim())
                    sp.disks = d.disks || []
                    sp.uptimeText = d.uptime || "--"
                    sp.kernelText = d.kernel || "--"
                    sp.pkgCount = d.packages || "--"
                    sp.topCpu = d.topCpu || []
                    sp.topMem = d.topMem || []
                } catch (e) {}
            }
        }
    }

    onPageActiveChanged: {
        if (sp.pageActive && !sysProc.running) {
            sysProc.running = true
        }
    }

    Timer {
        interval: 2000
        running: sp.pageActive
        repeat: true
        onTriggered: {
            if (!sysProc.running) sysProc.running = true
        }
    }

    // --- Notas persistentes (~/.local/share/quickshell/notes.txt) ------------
    FileView {
        id: notesFile
        path: sp.dataReady ? sp.notesPath : ""
        atomicWrites: true
        blockLoading: false

        onLoaded: {
            sp.ignoreNextTextChange = true
            notesEdit.text = notesFile.text()
            sp.ignoreNextTextChange = false
            sp.notesLoaded = true
            sp.notesDirty = false
            sp.notesStatus = "guardado"
        }

        onLoadFailed: {
            sp.notesLoaded = true
            sp.notesStatus = "listo"
        }

        onSaved: {
            sp.notesDirty = false
            sp.notesStatus = "guardado"
        }
    }

    Timer {
        id: saveNotesTimer
        interval: 600
        repeat: false
        onTriggered: {
            if (sp.notesDirty) {
                notesFile.setText(notesEdit.text)
            }
        }
    }

    // =========================================================================
    // COLUMNA IZQUIERDA: Discos + Resumen de sesión
    // =========================================================================
    Column {
        width: (parent.width - 36) * 0.34
        height: parent.height
        spacing: 14

        // Tarjeta de discos
        Rectangle {
            width: parent.width
            height: 210
            radius: sp.theme.radiusCard
            color: sp.theme.cardBg
            border.width: 1
            border.color: sp.theme.borderSubtle

            Column {
                anchors.fill: parent
                anchors.margins: 18
                spacing: 12

                Row {
                    spacing: 8
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "󰋊"
                        color: sp.theme.blue
                        font.family: sp.theme.iconFont
                        font.pixelSize: 16
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "Almacenamiento"
                        color: sp.theme.text
                        font.family: sp.theme.uiFont
                        font.pixelSize: 14
                        font.weight: Font.DemiBold
                    }
                }

                Text {
                    text: "Leyendo discos…"
                    color: sp.theme.muted
                    font.family: sp.theme.uiFont
                    font.pixelSize: 12
                    visible: sp.disks.length === 0
                }

                Column {
                    width: parent.width
                    spacing: 12

                    Repeater {
                        model: sp.disks

                        delegate: Column {
                            id: dItem
                            required property var modelData
                            width: parent.width
                            spacing: 6

                            readonly property color barCol: dItem.modelData.pct >= 90
                                ? sp.theme.red
                                : (dItem.modelData.pct >= 75 ? sp.theme.amber : sp.theme.blue)

                            Item {
                                width: parent.width
                                height: 18

                                Text {
                                    anchors.left: parent.left
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: dItem.modelData.mount
                                    color: sp.theme.text
                                    font.family: sp.theme.uiFont
                                    font.pixelSize: 12
                                    font.weight: Font.Medium
                                }

                                Text {
                                    anchors.right: parent.right
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: dItem.modelData.used + " / " + dItem.modelData.total + "  ·  " + dItem.modelData.pct + "%"
                                    color: sp.theme.muted
                                    font.family: sp.theme.iconFont
                                    font.pixelSize: 10
                                }
                            }

                            Rectangle {
                                width: parent.width
                                height: 7
                                radius: 4
                                color: sp.theme.trackBg

                                Rectangle {
                                    width: Math.max(6, parent.width * Math.max(0.0, Math.min(1.0, dItem.modelData.pct / 100.0)))
                                    height: parent.height
                                    radius: 4
                                    color: dItem.barCol
                                    Behavior on width { NumberAnimation { duration: 300; easing.type: Easing.OutCubic } }
                                }
                            }
                        }
                    }
                }
            }
        }

        // Tarjeta de resumen de sesión
        Rectangle {
            width: parent.width
            height: parent.height - 210 - 14
            radius: sp.theme.radiusCard
            color: sp.theme.cardBg
            border.width: 1
            border.color: sp.theme.borderSubtle

            Column {
                anchors.fill: parent
                anchors.margins: 18
                spacing: 10

                Repeater {
                    model: [
                        { icon: "󰥔", label: "Uptime", val: sp.uptimeText, col: sp.theme.muted },
                        { icon: "󰌽", label: "Kernel", val: sp.kernelText, col: sp.theme.muted },
                        { icon: "󰏖", label: "Paquetes", val: sp.pkgCount, col: sp.theme.muted }
                    ]

                    delegate: Item {
                        id: sRow
                        required property var modelData
                        width: parent.width
                        height: 30

                        Row {
                            anchors.left: parent.left
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 8

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: sRow.modelData.icon
                                color: sRow.modelData.col
                                font.family: sp.theme.iconFont
                                font.pixelSize: 14
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: sRow.modelData.label
                                color: sp.theme.muted
                                font.family: sp.theme.uiFont
                                font.pixelSize: 12
                                font.weight: Font.Medium
                            }
                        }

                        Text {
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            width: parent.width - 96
                            horizontalAlignment: Text.AlignRight
                            text: sRow.modelData.val
                            color: sp.theme.text
                            font.family: sp.theme.iconFont
                            font.pixelSize: 11
                            elide: Text.ElideRight
                        }
                    }
                }
            }
        }
    }

    // =========================================================================
    // COLUMNA CENTRO: Top 5 procesos (CPU / RAM)
    // =========================================================================
    Rectangle {
        id: procCard
        width: (parent.width - 36) * 0.32
        height: parent.height
        radius: sp.theme.radiusCard
        color: sp.theme.cardBg
        border.width: 1
        border.color: sp.theme.borderSubtle

        readonly property var activeList: sp.procSort === "cpu" ? sp.topCpu : sp.topMem

        Column {
            anchors.fill: parent
            anchors.margins: 18
            spacing: 14

            Item {
                width: parent.width
                height: 28

                Row {
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 8

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "󰓅"
                        color: sp.theme.lavender
                        font.family: sp.theme.iconFont
                        font.pixelSize: 16
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "Procesos"
                        color: sp.theme.text
                        font.family: sp.theme.uiFont
                        font.pixelSize: 14
                        font.weight: Font.DemiBold
                    }
                }

                // Selector CPU / RAM
                Rectangle {
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    width: 92
                    height: 26
                    radius: 13
                    color: Qt.rgba(0, 0, 0, 0.35)

                    Row {
                        anchors.fill: parent
                        anchors.margins: 2

                        Repeater {
                            model: ["cpu", "ram"]
                            delegate: Rectangle {
                                id: sortPill
                                required property string modelData
                                readonly property bool sel: sp.procSort === sortPill.modelData
                                width: 44
                                height: 22
                                radius: 11
                                color: sortPill.sel ? sp.theme.blue : "transparent"

                                Text {
                                    anchors.centerIn: parent
                                    text: sortPill.modelData.toUpperCase()
                                    color: sortPill.sel ? "#000000" : sp.theme.muted
                                    font.family: sp.theme.uiFont
                                    font.pixelSize: 10
                                    font.weight: Font.DemiBold
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: sp.procSort = sortPill.modelData
                                }
                            }
                        }
                    }
                }
            }

            Column {
                width: parent.width
                spacing: 9

                Repeater {
                    model: procCard.activeList

                    delegate: Rectangle {
                        id: pRow
                        required property var modelData
                        width: parent.width
                        height: 46
                        radius: 13
                        color: Qt.rgba(255 / 255, 255 / 255, 255 / 255, 0.035)

                        readonly property real metricVal: sp.procSort === "cpu"
                            ? Math.max(0, Math.min(100, Number(pRow.modelData.cpu) || 0))
                            : Math.max(0, Math.min(100, Number(pRow.modelData.mem) || 0))
                        readonly property color barCol: sp.procSort === "cpu" ? sp.theme.accent : "#b4c0d0"

                        Item {
                            anchors.fill: parent
                            anchors.leftMargin: 12
                            anchors.rightMargin: 12

                            Text {
                                anchors.left: parent.left
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.verticalCenterOffset: -4
                                width: parent.width - 70
                                text: pRow.modelData.name
                                color: sp.theme.text
                                font.family: sp.theme.uiFont
                                font.pixelSize: 12
                                font.weight: Font.Medium
                                elide: Text.ElideRight
                            }

                            Text {
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.verticalCenterOffset: -4
                                text: (sp.procSort === "cpu" ? pRow.modelData.cpu : pRow.modelData.mem).toFixed(1) + "%"
                                color: pRow.barCol
                                font.family: sp.theme.iconFont
                                font.pixelSize: 11
                                font.weight: Font.DemiBold
                            }

                            // Pista y barra proporcional fina en la base (limpia incluso en %)
                            Rectangle {
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.bottom: parent.bottom
                                anchors.bottomMargin: 8
                                height: 3
                                radius: 2
                                color: sp.theme.trackBg

                                Rectangle {
                                    width: Math.max(4, parent.width * (pRow.metricVal / 100.0))
                                    height: parent.height
                                    radius: 2
                                    color: pRow.barCol
                                    Behavior on width { NumberAnimation { duration: 280; easing.type: Easing.OutCubic } }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // =========================================================================
    // COLUMNA DERECHA: Notas rápidas (Scratchpad) con autoguardado
    // =========================================================================
    Rectangle {
        width: (parent.width - 36) * 0.34
        height: parent.height
        radius: sp.theme.radiusCard
        color: sp.theme.cardBg
        border.width: 1
        border.color: sp.theme.borderSubtle

        Column {
            anchors.fill: parent
            anchors.margins: 18
            spacing: 12

            Item {
                width: parent.width
                height: 24

                Row {
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 8

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "󰎞"
                        color: sp.theme.accent
                        font.family: sp.theme.iconFont
                        font.pixelSize: 16
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "Notas"
                        color: sp.theme.text
                        font.family: sp.theme.uiFont
                        font.pixelSize: 14
                        font.weight: Font.DemiBold
                    }
                }

                Rectangle {
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    width: nsLbl.implicitWidth + 14
                    height: 20
                    radius: 10
                    color: sp.notesDirty
                        ? Qt.rgba(217 / 255, 169 / 255, 108 / 255, 0.14)
                        : Qt.rgba(215 / 255, 225 / 255, 240 / 255, 0.08)

                    Text {
                        id: nsLbl
                        anchors.centerIn: parent
                        text: sp.notesStatus
                        color: sp.notesDirty ? sp.theme.amber : sp.theme.muted
                        font.family: sp.theme.uiFont
                        font.pixelSize: 10
                        font.weight: Font.Medium
                    }
                }
            }

            Rectangle {
                width: parent.width
                height: parent.height - 36
                radius: 11
                color: Qt.rgba(6 / 255, 8 / 255, 12 / 255, 0.48)
                border.width: 1
                border.color: notesEdit.activeFocus ? sp.theme.borderActive : sp.theme.borderSubtle

                Flickable {
                    id: notesFlick
                    anchors.fill: parent
                    anchors.margins: 12
                    clip: true
                    contentWidth: width
                    contentHeight: Math.max(height, notesEdit.contentHeight)
                    flickableDirection: Flickable.VerticalFlick

                    TextEdit {
                        id: notesEdit
                        width: notesFlick.width
                        height: Math.max(notesFlick.height, contentHeight)
                        color: sp.theme.text
                        selectionColor: Qt.rgba(sp.theme.blue.r, sp.theme.blue.g, sp.theme.blue.b, 0.35)
                        selectedTextColor: sp.theme.text
                        font.family: sp.theme.uiFont
                        font.pixelSize: 12
                        wrapMode: TextEdit.Wrap
                        selectByMouse: true

                        onTextChanged: {
                            if (sp.ignoreNextTextChange || !sp.notesLoaded) return
                            sp.notesDirty = true
                            sp.notesStatus = "guardando…"
                            saveNotesTimer.restart()
                        }

                        Keys.onEscapePressed: event => {
                            notesEdit.focus = false
                            sp.escapeFromInput()
                            event.accepted = true
                        }

                        Text {
                            anchors.top: parent.top
                            anchors.left: parent.left
                            text: "Escribe notas rápidas…\n(guardado automático)"
                            color: Qt.rgba(sp.theme.muted.r, sp.theme.muted.g, sp.theme.muted.b, 0.48)
                            font.family: sp.theme.uiFont
                            font.pixelSize: 12
                            visible: notesEdit.text.length === 0
                        }
                    }
                }
            }
        }
    }
}
