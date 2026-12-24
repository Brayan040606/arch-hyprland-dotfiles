// -----------------------------------------------------------------------------
// dotfiles/.config/quickshell/ControlCenter.qml
// Centro de Control desplazable estilo macshell (Super + X).
// - PanelWindow transparente con mask: Region { item: panelCard } (click-through fuera).
// - Arrastrable a 60 fps desde la barra superior o cualquier área vacía; recuerda (x, y).
// - Sliders tipo píldora gruesa (height: 28, radius: 14) con ícono integrado.
// - Sin halo exterior gris; borde especular nítido de 1px rgba(255,255,255,0.14).
// -----------------------------------------------------------------------------
import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Io
import Quickshell.Wayland

PanelWindow {
    id: cc
    required property Theme theme
    property bool open: false

    readonly property string configDir: {
        const xdg = Quickshell.env("XDG_CONFIG_HOME")
        const base = (xdg && xdg.length > 0) ? xdg : (Quickshell.env("HOME") + "/.config")
        return base + "/quickshell"
    }

    // Posición persistente mientras qs siga activo
    readonly property int edgeMargin: 10
    property bool hasCustomPos: false
    property real posX: 0
    property real posY: 52

    // Estado en vivo
    property bool wifiOn: true
    property bool btOn: false
    property bool dndOn: false
    signal toggleDnd()
    property bool recording: false
    property bool hasRecorder: false
    property int volPct: 50
    property bool muted: false
    property int brightPct: 50
    property bool hasBright: true
    property bool draggingVol: false
    property bool draggingBright: false

    property string mediaStatus: "Stopped"
    property string mediaTitle: "Sin reproducción"
    property string mediaArtist: ""
    property string mediaArt: ""

    visible: cc.open || closeAnim.running || panelCard.opacity > 0.005
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }

    WlrLayershell.namespace: "qs-control"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: cc.open ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None

    // Solo la tarjeta recibe eventos; el resto de la pantalla es 100% click-through
    mask: Region {
        item: panelCard
    }

    function clampX(val) {
        const maxX = Math.max(cc.edgeMargin, cc.width - panelCard.width - cc.edgeMargin)
        return Math.max(cc.edgeMargin, Math.min(maxX, val))
    }

    function clampY(val) {
        const maxY = Math.max(cc.edgeMargin, cc.height - panelCard.height - cc.edgeMargin)
        return Math.max(cc.edgeMargin, Math.min(maxY, val))
    }

    function ensureInitialPos() {
        if (!cc.hasCustomPos) {
            cc.posX = cc.clampX(cc.width - panelCard.width - 14)
            cc.posY = cc.clampY(52)
        } else {
            cc.posX = cc.clampX(cc.posX)
            cc.posY = cc.clampY(cc.posY)
        }
    }

    function runCmd(cmd) {
        actionProc.command = cmd
        actionProc.running = true
    }

    function refresh() {
        if (!statusProc.running) statusProc.running = true
    }

    onOpenChanged: {
        if (cc.open) {
            closeAnim.stop()
            cc.ensureInitialPos()
            panelCard.forceActiveFocus()
            openAnim.restart()
            openRefreshTimer.restart()
        } else {
            openRefreshTimer.stop()
            openAnim.stop()
            closeAnim.restart()
        }
    }

    Timer {
        id: openRefreshTimer
        interval: 16
        repeat: false
        onTriggered: {
            if (cc.open) cc.refresh()
        }
    }

    onWidthChanged: if (cc.open) cc.ensureInitialPos()
    onHeightChanged: if (cc.open) cc.ensureInitialPos()

    // --- Animaciones suaves entrada / salida (135ms/120ms OutCubic) ----------
    ParallelAnimation {
        id: openAnim
        NumberAnimation { target: panelCard; property: "opacity"; to: 1.0; duration: 135; easing.type: Easing.OutCubic }
        NumberAnimation { target: panelCard; property: "scale"; to: 1.0; duration: 135; easing.type: Easing.OutCubic }
    }

    ParallelAnimation {
        id: closeAnim
        NumberAnimation { target: panelCard; property: "opacity"; to: 0.0; duration: 120; easing.type: Easing.OutCubic }
        NumberAnimation { target: panelCard; property: "scale"; to: 0.975; duration: 120; easing.type: Easing.OutCubic }
    }

    // --- Procesos ------------------------------------------------------------
    Process { id: actionProc }

    Process {
        id: volProc
        property int pendingPct: -1
        onExited: {
            if (pendingPct >= 0) {
                const next = pendingPct
                pendingPct = -1
                command = ["wpctl", "set-volume", "-l", "1", "@DEFAULT_AUDIO_SINK@", next + "%"]
                running = true
            }
        }
    }

    function setVolume(pct) {
        const v = Math.max(0, Math.min(100, Math.round(pct)))
        cc.volPct = v
        if (volProc.running) {
            volProc.pendingPct = v
        } else {
            volProc.command = ["wpctl", "set-volume", "-l", "1", "@DEFAULT_AUDIO_SINK@", v + "%"]
            volProc.running = true
        }
    }

    Process {
        id: brightProc
        property int pendingPct: -1
        onExited: {
            if (pendingPct >= 0) {
                const next = pendingPct
                pendingPct = -1
                command = ["brightnessctl", "set", next + "%"]
                running = true
            }
        }
    }

    function setBrightness(pct) {
        const v = Math.max(1, Math.min(100, Math.round(pct)))
        cc.brightPct = v
        if (brightProc.running) {
            brightProc.pendingPct = v
        } else {
            brightProc.command = ["brightnessctl", "set", v + "%"]
            brightProc.running = true
        }
    }

    Process {
        id: statusProc
        command: [cc.configDir + "/scripts/control-status.sh"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const s = JSON.parse(this.text.trim())
                    cc.wifiOn = !!s.wifi
                    cc.btOn = !!s.bt
                    cc.recording = !!s.recording
                    cc.hasRecorder = !!s.hasRecorder
                    if (!cc.draggingVol) {
                        cc.volPct = s.vol ?? 0
                        cc.muted = !!s.muted
                    }
                    if (!cc.draggingBright) {
                        cc.brightPct = s.bright ?? 0
                        cc.hasBright = s.hasBright !== false
                    }
                    cc.mediaStatus = s.mediaStatus || "Stopped"
                    cc.mediaTitle = s.mediaTitle || "Sin reproducción"
                    cc.mediaArtist = s.mediaArtist || ""
                    cc.mediaArt = s.mediaArt || ""
                } catch (e) {}
            }
        }
    }

    Timer {
        interval: 1500
        running: cc.open
        repeat: true
        onTriggered: cc.refresh()
    }

    Timer {
        id: quickRefresh
        interval: 350
        repeat: false
        onTriggered: cc.refresh()
    }

    // --- Componente: Toggle rápido estilo macshell ---------------------------
    component QuickTile: Rectangle {
        id: qt
        required property string icon
        required property string title
        required property string subtitle
        required property bool active
        required property color accentColor
        signal clicked()

        height: 60
        radius: cc.theme.radiusCard
        color: qt.active
            ? Qt.rgba(qt.accentColor.r, qt.accentColor.g, qt.accentColor.b, qtArea.containsMouse ? 0.22 : 0.15)
            : (qtArea.containsMouse ? cc.theme.cardHover : cc.theme.cardBg)
        border.width: 1
        border.color: qt.active
            ? Qt.rgba(qt.accentColor.r, qt.accentColor.g, qt.accentColor.b, 0.36)
            : (qtArea.containsMouse ? cc.theme.borderHover : cc.theme.borderSubtle)

        Behavior on color { ColorAnimation { duration: 150 } }
        Behavior on border.color { ColorAnimation { duration: 150 } }

        Row {
            anchors.fill: parent
            anchors.leftMargin: 12
            anchors.rightMargin: 12
            spacing: 10

            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: 34
                height: 34
                radius: 17
                color: qt.active
                    ? qt.accentColor
                    : Qt.rgba(215 / 255, 225 / 255, 240 / 255, 0.08)

                Behavior on color { ColorAnimation { duration: 150 } }

                Text {
                    anchors.centerIn: parent
                    text: qt.icon
                    color: qt.active ? cc.theme.accentText : cc.theme.text
                    font.family: cc.theme.iconFont
                    font.pixelSize: 16
                }
            }

            Column {
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width - 44
                spacing: 1

                Text {
                    width: parent.width
                    text: qt.title
                    color: cc.theme.text
                    font.family: cc.theme.uiFont
                    font.pixelSize: 13
                    font.weight: Font.DemiBold
                    font.letterSpacing: 0.1
                    elide: Text.ElideRight
                }

                Text {
                    width: parent.width
                    text: qt.subtitle
                    color: qt.active ? qt.accentColor : cc.theme.muted
                    font.family: cc.theme.uiFont
                    font.pixelSize: 11
                    font.weight: Font.Normal
                    elide: Text.ElideRight
                }
            }
        }

        MouseArea {
            id: qtArea
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: qt.clicked()
        }
    }

    // --- Componente: Slider grueso tipo píldora macOS (28px, r=14) -----------
    component PillSlider: Column {
        id: ps
        required property string icon
        required property string label
        required property int value
        required property color accentColor
        property bool iconAlert: false
        signal valueEdited(int val)
        signal iconClicked()
        signal dragStateChanged(bool dragging)

        readonly property color fillCol: ps.iconAlert ? cc.theme.red : ps.accentColor
        readonly property real frac: Math.max(0.0, Math.min(1.0, ps.value / 100.0))

        width: parent.width
        spacing: 5

        Text {
            text: ps.label
            color: cc.theme.muted
            font.family: cc.theme.uiFont
            font.pixelSize: 11
            font.weight: Font.Medium
            font.letterSpacing: 0.2
            leftPadding: 4
        }

        Item {
            id: pillWrap
            width: parent.width
            height: 28

            // Pista base redondeada
            Rectangle {
                anchors.fill: parent
                radius: 14
                color: cc.theme.trackBg
                border.width: 1
                border.color: Qt.rgba(255 / 255, 255 / 255, 255 / 255, 0.06)
            }

            // Relleno recortado con MultiEffect a radius: 14
            Item {
                id: pillSrc
                anchors.fill: parent
                visible: false
                layer.enabled: true

                Rectangle {
                    anchors.left: parent.left
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    width: ps.value <= 0 ? 0 : Math.max(28, parent.width * ps.frac)
                    radius: 14
                    color: ps.fillCol

                    Behavior on width {
                        enabled: !pSliderArea.pressed
                        NumberAnimation { duration: 120; easing.type: Easing.OutCubic }
                    }
                }
            }

            Rectangle {
                id: pillMask
                anchors.fill: parent
                radius: 14
                color: "#ffffff"
                visible: false
                layer.enabled: true
            }

            MultiEffect {
                anchors.fill: parent
                source: pillSrc
                maskEnabled: true
                maskSource: pillMask
                maskThresholdMin: 0.5
                maskSpreadAtMin: 1.0
            }

            // Arrastre y clic en toda la píldora
            MouseArea {
                id: pSliderArea
                anchors.fill: parent
                anchors.leftMargin: 32
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onPressed: mouse => {
                    ps.dragStateChanged(true)
                    ps.valueEdited(Math.round(((mouse.x + 32) / pillWrap.width) * 100))
                }
                onPositionChanged: mouse => {
                    if (pressed) {
                        ps.valueEdited(Math.round(((mouse.x + 32) / pillWrap.width) * 100))
                    }
                }
                onReleased: ps.dragStateChanged(false)
                onCanceled: ps.dragStateChanged(false)
            }

            // Ícono integrado dentro del extremo izquierdo (clic para mute)
            Item {
                anchors.left: parent.left
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                width: 34

                Text {
                    anchors.centerIn: parent
                    text: ps.icon
                    color: ps.value >= 10 ? "#000000" : cc.theme.text
                    font.family: cc.theme.iconFont
                    font.pixelSize: 15
                }

                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: ps.iconClicked()
                }
            }

            // Valor numérico fijo integrado a la derecha
            Text {
                anchors.right: parent.right
                anchors.rightMargin: 12
                anchors.verticalCenter: parent.verticalCenter
                text: ps.value + "%"
                color: ps.value >= 86 ? "#000000" : cc.theme.text
                font.family: cc.theme.iconFont
                font.pixelSize: 11
                font.weight: Font.DemiBold
            }
        }
    }

    // --- Tarjeta flotante desplazable (sin halo exterior gris) ---------------
    Rectangle {
        id: panelCard
        x: cc.posX
        y: cc.posY
        width: 348
        height: contentCol.implicitHeight + 34
        radius: cc.theme.radiusOuter
        color: cc.theme.panelBg
        border.width: 1
        border.color: cc.theme.borderHover
        opacity: 0.0
        scale: 0.975
        transformOrigin: Item.Center
        focus: true

        Keys.onEscapePressed: cc.open = false

        // Reflejo especular sutil en el borde superior
        Rectangle {
            anchors.fill: parent
            radius: cc.theme.radiusOuter
            color: "transparent"
            gradient: Gradient {
                GradientStop { position: 0.0; color: cc.theme.sheenTop }
                GradientStop { position: 0.22; color: cc.theme.sheenZero }
            }
        }

        // Arrastre fluido 60 fps desde cualquier zona vacía o la barra superior
        MouseArea {
            id: dragArea
            anchors.fill: parent
            acceptedButtons: Qt.LeftButton
            cursorShape: pressed ? Qt.ClosedHandCursor : Qt.ArrowCursor

            property real pressGlobalX: 0
            property real pressGlobalY: 0
            property real startCardX: 0
            property real startCardY: 0

            onPressed: mouse => {
                panelCard.forceActiveFocus()
                const pt = mapToItem(null, mouse.x, mouse.y)
                pressGlobalX = pt.x
                pressGlobalY = pt.y
                startCardX = panelCard.x
                startCardY = panelCard.y
            }

            onPositionChanged: mouse => {
                if (!pressed) return
                const pt = mapToItem(null, mouse.x, mouse.y)
                const nx = cc.clampX(startCardX + (pt.x - pressGlobalX))
                const ny = cc.clampY(startCardY + (pt.y - pressGlobalY))
                cc.posX = nx
                cc.posY = ny
                cc.hasCustomPos = true
            }
        }

        Column {
            id: contentCol
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.topMargin: 12
            anchors.leftMargin: 18
            anchors.rightMargin: 18
            spacing: 14

            // --- Barra superior arrastrable + asa minimalista + cerrar ---
            Item {
                width: parent.width
                height: 26

                // Asa sutil estilo macOS/iOS
                Rectangle {
                    anchors.top: parent.top
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: 34
                    height: 3
                    radius: 2
                    color: Qt.rgba(255 / 255, 255 / 255, 255 / 255, 0.20)
                }

                Text {
                    anchors.left: parent.left
                    anchors.bottom: parent.bottom
                    text: "Centro de control"
                    color: cc.theme.text
                    font.family: cc.theme.uiFont
                    font.pixelSize: 13
                    font.weight: Font.DemiBold
                    font.letterSpacing: 0.2
                }

                // Botón discreto para cerrar (útil con click-through fuera)
                Rectangle {
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: -2
                    width: 22
                    height: 22
                    radius: 11
                    color: closeArea.containsMouse ? cc.theme.cardHover : "transparent"

                    Text {
                        anchors.centerIn: parent
                        text: "󰅖"
                        color: closeArea.containsMouse ? cc.theme.text : cc.theme.muted
                        font.family: cc.theme.iconFont
                        font.pixelSize: 11
                    }

                    MouseArea {
                        id: closeArea
                        anchors.fill: parent
                        anchors.margins: -4
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: cc.open = false
                    }
                }
            }

            // --- Toggles rápidos 2x2 ---
            Grid {
                width: parent.width
                columns: 2
                spacing: 10
                readonly property real tileW: (width - 10) / 2

                QuickTile {
                    width: parent.tileW
                    icon: cc.wifiOn ? "󰤨" : "󰤭"
                    title: "Wi-Fi"
                    subtitle: cc.wifiOn ? "Activo" : "Apagado"
                    active: cc.wifiOn
                    accentColor: cc.theme.accent
                    onClicked: {
                        cc.wifiOn = !cc.wifiOn
                        cc.runCmd(["nmcli", "radio", "wifi", cc.wifiOn ? "on" : "off"])
                        quickRefresh.restart()
                    }
                }

                QuickTile {
                    width: parent.tileW
                    icon: cc.btOn ? "󰂯" : "󰂲"
                    title: "Bluetooth"
                    subtitle: cc.btOn ? "Activo" : "Apagado"
                    active: cc.btOn
                    accentColor: cc.theme.accent
                    onClicked: {
                        cc.btOn = !cc.btOn
                        cc.runCmd(["bluetoothctl", "power", cc.btOn ? "on" : "off"])
                        quickRefresh.restart()
                    }
                }

                QuickTile {
                    width: parent.tileW
                    icon: cc.dndOn ? "󰂛" : "󰂚"
                    title: "No Molestar"
                    subtitle: cc.dndOn ? "Silenciado" : "Normal"
                    active: cc.dndOn
                    accentColor: cc.theme.red
                    onClicked: cc.toggleDnd()
                }

                QuickTile {
                    width: parent.tileW
                    icon: cc.hasRecorder ? (cc.recording ? "󰻃" : "󰑋") : "󰄀"
                    title: cc.hasRecorder ? (cc.recording ? "Detener" : "Grabar") : "Captura"
                    subtitle: cc.hasRecorder ? (cc.recording ? "Grabando…" : "Pantalla") : "Región"
                    active: cc.recording
                    accentColor: cc.theme.red
                    onClicked: {
                        cc.open = false
                        if (cc.hasRecorder) {
                            if (cc.recording) {
                                cc.runCmd(["pkill", "-INT", "-x", "wf-recorder"])
                            } else {
                                cc.runCmd([
                                    "bash", "-c",
                                    "sleep 0.22; mkdir -p \"$HOME/Videos/Recordings\"; wf-recorder -f \"$HOME/Videos/Recordings/rec-$(date +%Y%m%d-%H%M%S).mp4\" >/dev/null 2>&1 &"
                                ])
                            }
                        } else {
                            cc.runCmd([
                                "bash", "-c",
                                "sleep 0.22; grim -g \"$(slurp)\" - | wl-copy"
                            ])
                        }
                    }
                }
            }

            // --- Sliders tipo píldora gruesa (Volumen y Brillo) ---
            Rectangle {
                width: parent.width
                height: sliderCol.implicitHeight + 26
                radius: cc.theme.radiusCard
                color: cc.theme.cardBg
                border.width: 1
                border.color: cc.theme.borderSubtle

                Column {
                    id: sliderCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 13
                    spacing: 12

                    PillSlider {
                        icon: cc.muted ? "󰝟" : (cc.volPct < 35 ? "󰕿" : (cc.volPct < 70 ? "󰖀" : "󰕾"))
                        label: "Volumen"
                        value: cc.volPct
                        accentColor: cc.theme.accent
                        iconAlert: cc.muted
                        onDragStateChanged: dragging => cc.draggingVol = dragging
                        onValueEdited: val => cc.setVolume(val)
                        onIconClicked: {
                            cc.muted = !cc.muted
                            cc.runCmd(["wpctl", "set-mute", "@DEFAULT_AUDIO_SINK@", "toggle"])
                            quickRefresh.restart()
                        }
                    }

                    PillSlider {
                        visible: cc.hasBright
                        icon: cc.brightPct < 35 ? "󰃞" : (cc.brightPct < 70 ? "󰃟" : "󰃠")
                        label: "Brillo"
                        value: cc.brightPct
                        accentColor: "#c4cede"
                        onDragStateChanged: dragging => cc.draggingBright = dragging
                        onValueEdited: val => cc.setBrightness(val)
                        onIconClicked: {}
                    }
                }
            }

            // --- Mini reproductor compacto ---
            Rectangle {
                width: parent.width
                height: 74
                radius: cc.theme.radiusCard
                color: cc.theme.cardBg
                border.width: 1
                border.color: cc.theme.borderSubtle

                Row {
                    anchors.fill: parent
                    anchors.margins: 12
                    spacing: 12

                    Item {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 50
                        height: 50

                        Rectangle {
                            anchors.fill: parent
                            radius: 10
                            color: Qt.rgba(215 / 255, 225 / 255, 240 / 255, 0.07)
                            border.width: 1
                            border.color: cc.theme.borderSubtle
                            visible: miniArt.status !== Image.Ready

                            Text {
                                anchors.centerIn: parent
                                text: "󰎆"
                                color: cc.theme.muted
                                font.family: cc.theme.iconFont
                                font.pixelSize: 20
                            }
                        }

                        Item {
                            id: miniArtSrc
                            anchors.fill: parent
                            visible: false
                            layer.enabled: cc.visible && cc.mediaArt.length > 0

                            Image {
                                id: miniArt
                                anchors.fill: parent
                                source: cc.mediaArt
                                fillMode: Image.PreserveAspectCrop
                                asynchronous: true
                                cache: true
                                visible: cc.mediaArt.length > 0
                                opacity: status === Image.Ready ? 1.0 : 0.0
                            }
                        }

                        Rectangle {
                            id: miniArtMask
                            anchors.fill: parent
                            radius: 12
                            color: "#ffffff"
                            visible: false
                            layer.enabled: cc.visible && cc.mediaArt.length > 0
                        }

                        MultiEffect {
                            anchors.fill: parent
                            source: miniArtSrc
                            maskEnabled: true
                            maskSource: miniArtMask
                            maskThresholdMin: 0.5
                            maskSpreadAtMin: 1.0
                            visible: cc.mediaArt.length > 0 && miniArt.status === Image.Ready
                        }
                    }

                    Column {
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width - 162
                        spacing: 2

                        Text {
                            width: parent.width
                            text: cc.mediaTitle
                            color: cc.theme.text
                            font.family: cc.theme.uiFont
                            font.pixelSize: 13
                            font.weight: Font.DemiBold
                            elide: Text.ElideRight
                        }

                        Text {
                            width: parent.width
                            text: cc.mediaArtist.length > 0 ? cc.mediaArtist : (cc.mediaStatus === "Playing" ? "Reproduciendo" : "En espera")
                            color: cc.theme.muted
                            font.family: cc.theme.uiFont
                            font.pixelSize: 11
                            font.weight: Font.Normal
                            elide: Text.ElideRight
                        }
                    }

                    Row {
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 6

                        Repeater {
                            model: [
                                { icon: "󰒮", primary: false, cmd: ["playerctl", "previous"] },
                                { icon: cc.mediaStatus === "Playing" ? "󰏤" : "󰐊", primary: true, cmd: ["playerctl", "play-pause"] },
                                { icon: "󰒭", primary: false, cmd: ["playerctl", "next"] }
                            ]

                            delegate: Rectangle {
                                id: cmBtn
                                required property var modelData
                                width: cmBtn.modelData.primary ? 34 : 26
                                height: cmBtn.modelData.primary ? 34 : 26
                                anchors.verticalCenter: parent.verticalCenter
                                radius: width / 2
                                color: cmBtn.modelData.primary
                                    ? (cmArea.containsMouse ? cc.theme.lavender : cc.theme.blue)
                                    : (cmArea.containsMouse ? cc.theme.cardHover : "transparent")

                                Text {
                                    anchors.centerIn: parent
                                    text: cmBtn.modelData.icon
                                    color: cmBtn.modelData.primary ? "#000000" : cc.theme.text
                                    font.family: cc.theme.iconFont
                                    font.pixelSize: cmBtn.modelData.primary ? 15 : 13
                                }

                                MouseArea {
                                    id: cmArea
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        cc.runCmd(cmBtn.modelData.cmd)
                                        quickRefresh.restart()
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
