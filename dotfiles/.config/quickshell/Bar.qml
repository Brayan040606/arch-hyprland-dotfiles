// -----------------------------------------------------------------------------
// dotfiles/.config/quickshell/Bar.qml
// Barra superior flotante nativa de Quickshell — lenguaje Obsidian / Platinum.
// Cápsulas obsidiana translúcida (#090c12), borde 1px platino/acero, jerarquía
// tipográfica blanco frío (#eef3fb) + plata apagada (#8c98aa) y color reservado
// exclusivamente a estados semánticos (mute, sin red, batería baja/carga).
// -----------------------------------------------------------------------------
import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Services.Pipewire
import Quickshell.Services.SystemTray
import Quickshell.Wayland
import Quickshell.Widgets

Scope {
    id: barScope
    required property Theme theme
    property bool dashboardOpen: false
    property bool controlOpen: false
    property bool notifOpen: false
    signal toggleDashboard()
    signal toggleControl()
    signal toggleNotifications()
    signal toggleDnd()

    readonly property string backendBin: Quickshell.env("HOME") + "/.local/bin/qs-backend"

    // --- Estado del reloj (nativo, sin polling) ------------------------------
    property bool altClock: false
    readonly property var esDaysShort: ["Dom", "Lun", "Mar", "Mié", "Jue", "Vie", "Sáb"]
    readonly property var esDaysLong: ["Domingo", "Lunes", "Martes", "Miércoles", "Jueves", "Viernes", "Sábado"]
    readonly property var esMonthsShort: ["ene", "feb", "mar", "abr", "may", "jun", "jul", "ago", "sep", "oct", "nov", "dic"]
    readonly property var esMonthsLong: ["enero", "febrero", "marzo", "abril", "mayo", "junio", "julio", "agosto", "septiembre", "octubre", "noviembre", "diciembre"]

    SystemClock {
        id: sysClock
        precision: SystemClock.Minutes
    }

    readonly property string clockTimeStr: {
        const d = sysClock.date
        return String(d.getHours()).padStart(2, "0") + ":" + String(d.getMinutes()).padStart(2, "0")
    }

    readonly property string clockDateStr: {
        const d = sysClock.date
        const dayNum = String(d.getDate()).padStart(2, "0")
        if (barScope.altClock) {
            return barScope.esDaysLong[d.getDay()] + ", " + dayNum + " de "
                + barScope.esMonthsLong[d.getMonth()] + " " + d.getFullYear()
        }
        return barScope.esDaysShort[d.getDay()] + " " + dayNum + " " + barScope.esMonthsShort[d.getMonth()]
    }

    // --- Audio nativo vía PipeWire (reactivo, sin polling) -------------------
    readonly property PwNode defaultSink: Pipewire.defaultAudioSink

    PwObjectTracker {
        objects: barScope.defaultSink ? [barScope.defaultSink] : []
    }

    readonly property bool audioReady: !!(barScope.defaultSink && barScope.defaultSink.ready && barScope.defaultSink.audio)
    readonly property bool audioMuted: barScope.audioReady ? barScope.defaultSink.audio.muted : false
    readonly property int audioVol: barScope.audioReady
        ? Math.max(0, Math.min(100, Math.round(barScope.defaultSink.audio.volume * 100)))
        : 0
    readonly property string audioDesc: {
        const s = barScope.defaultSink
        if (!s) return "Sin salida de audio"
        return s.description || s.nickname || s.name || "Audio"
    }
    readonly property bool audioIsBt: barScope.defaultSink
        ? /bluez|bluetooth/i.test((barScope.defaultSink.name || "") + " " + barScope.audioDesc)
        : false
    readonly property bool audioIsHeadphone: barScope.defaultSink
        ? /headphone|headset|earphone|aud[íi]fono/i.test((barScope.defaultSink.name || "") + " " + barScope.audioDesc)
        : false

    readonly property string audioIcon: {
        if (barScope.audioMuted) return "󰝟"
        if (barScope.audioIsBt) return "󰂯"
        if (barScope.audioIsHeadphone) return "󰋋"
        if (barScope.audioVol < 34) return "󰕿"
        if (barScope.audioVol < 67) return "󰖀"
        return "󰕾"
    }

    // --- Estado ligero servido por ~/.local/bin/qs-backend bar ---------------
    property bool hasBright: false
    property int brightPct: 0
    property string netState: "off"
    property string netName: "Sin conexión"
    property int netSignal: 0
    property string netIp: ""
    property bool hasBattery: false
    property int batPct: 0
    property string batState: "discharging"
    property real batWatts: 0.0
    property string batTime: ""
    property int notifCount: 0
    property bool notifDnd: false

    readonly property string brightIcon: barScope.brightPct < 34 ? "󰃞" : (barScope.brightPct < 67 ? "󰃟" : "󰃠")
    readonly property string netIcon: {
        if (barScope.netState === "eth") return "󰈀"
        if (barScope.netState !== "wifi") return "󰤭"
        if (barScope.netSignal >= 80) return "󰤨"
        if (barScope.netSignal >= 60) return "󰤥"
        if (barScope.netSignal >= 40) return "󰤢"
        if (barScope.netSignal >= 20) return "󰤟"
        return "󰤯"
    }
    readonly property string netValueText: {
        if (barScope.netState === "wifi") return barScope.netSignal + "%"
        if (barScope.netState === "eth") return "eth"
        return "off"
    }
    readonly property string netTooltip: {
        if (barScope.netState === "wifi") {
            const ipPart = barScope.netIp.length > 0 ? (" · " + barScope.netIp) : ""
            return barScope.netName + ipPart + " (" + barScope.netSignal + "%)\nClic: Wi-Fi (nmtui) · Clic der: Control"
        }
        if (barScope.netState === "eth") {
            const ipPart = barScope.netIp.length > 0 ? (" · " + barScope.netIp) : ""
            return barScope.netName + ipPart + "\nClic: Red (nmtui) · Clic der: Control"
        }
        return "Sin conexión\nClic: Wi-Fi (nmtui) · Clic der: Control"
    }

    readonly property bool batWarning: barScope.hasBattery && barScope.batState === "discharging" && barScope.batPct <= 30 && barScope.batPct > 15
    readonly property bool batCritical: barScope.hasBattery && barScope.batState === "discharging" && barScope.batPct <= 15
    readonly property bool batCharging: barScope.hasBattery && (barScope.batState === "charging" || barScope.batState === "plugged")
    readonly property string batIcon: {
        if (barScope.batState === "charging") return "󰂄"
        if (barScope.batState === "plugged") return "󰚥"
        if (barScope.batPct >= 90) return "󰁹"
        if (barScope.batPct >= 70) return "󰂀"
        if (barScope.batPct >= 45) return "󰁾"
        if (barScope.batPct >= 20) return "󰁼"
        return "󰁺"
    }
    readonly property string batTooltip: {
        const stateLbl = barScope.batState === "charging"
            ? "Cargando"
            : (barScope.batState === "plugged" ? "Conectada" : "Descargando")
        const parts = [stateLbl + " (" + barScope.batPct + "%)"]
        if (barScope.batTime.length > 0) parts.push(barScope.batTime)
        if (barScope.batWatts > 0) parts.push(barScope.batWatts.toFixed(1) + "W")
        return parts.join(" · ")
    }

    // --- Workspaces reactivos (Quickshell.Hyprland) --------------------------
    readonly property var workspaceList: {
        const map = {}
        const ids = [1, 2, 3, 4, 5]
        const seen = { 1: true, 2: true, 3: true, 4: true, 5: true }
        const vals = Hyprland.workspaces.values
        for (let i = 0; i < vals.length; i++) {
            const ws = vals[i]
            if (!ws || ws.id <= 0) continue
            map[ws.id] = ws
            if (!seen[ws.id]) {
                seen[ws.id] = true
                ids.push(ws.id)
            }
        }
        ids.sort((a, b) => a - b)
        return ids.map(id => ({ id: id, ws: map[id] || null }))
    }

    function focusWorkspace(wsId): void {
        if (Hyprland.usingLua) {
            Hyprland.dispatch("hl.dsp.focus({ workspace = " + wsId + " })")
        } else {
            Hyprland.dispatch("workspace " + wsId)
        }
    }

    function stepWorkspace(delta): void {
        if (wsScrollCooldown.running) return
        wsScrollCooldown.restart()
        const target = delta < 0 ? "e-1" : "e+1"
        if (Hyprland.usingLua) {
            Hyprland.dispatch('hl.dsp.focus({ workspace = "' + target + '" })')
        } else {
            Hyprland.dispatch("workspace " + target)
        }
    }

    function toggleMute(): void {
        if (barScope.audioReady) {
            barScope.defaultSink.audio.muted = !barScope.defaultSink.audio.muted
        } else {
            volProc.command = ["wpctl", "set-mute", "@DEFAULT_AUDIO_SINK@", "toggle"]
            volProc.running = true
        }
    }

    function adjustVolume(delta): void {
        const step = delta > 0 ? "5%+" : "5%-"
        volProc.command = ["wpctl", "set-volume", "-l", "1", "@DEFAULT_AUDIO_SINK@", step]
        volProc.running = true
    }

    function adjustBrightness(delta): void {
        const step = delta > 0 ? "5%+" : "5%-"
        barScope.brightPct = Math.max(1, Math.min(100, barScope.brightPct + (delta > 0 ? 5 : -5)))
        brightProc.command = ["brightnessctl", "-e4", "-n2", "set", step]
        brightProc.running = true
        fastRefreshTimer.restart()
    }

    function openNetworkMenu(): void {
        nmtuiProc.running = true
    }

    function toggleNotifPanel(): void {
        barScope.toggleNotifications()
    }

    function toggleNotifDnd(): void {
        barScope.toggleDnd()
    }

    // --- Procesos directos (sin shell wrappers) ------------------------------
    Process {
        id: barProc
        property bool forceRefresh: false
        command: barProc.forceRefresh
            ? [barScope.backendBin, "bar", "--refresh"]
            : [barScope.backendBin, "bar"]
        stdout: StdioCollector {
            onStreamFinished: {
                barProc.forceRefresh = false
                try {
                    const b = JSON.parse(this.text.trim())
                    barScope.hasBright = !!b.hasBright
                    barScope.brightPct = b.brightPct ?? 0
                    barScope.netState = b.netState || "off"
                    barScope.netName = b.netName || "Sin conexión"
                    barScope.netSignal = b.netSignal ?? 0
                    barScope.netIp = b.netIp || ""
                    barScope.hasBattery = !!b.hasBattery
                    barScope.batPct = b.batPct ?? 0
                    barScope.batState = b.batState || "discharging"
                    barScope.batWatts = b.batWatts ?? 0.0
                    barScope.batTime = b.batTime || ""
                } catch (e) {}
            }
        }
        onExited: barProc.forceRefresh = false
    }

    Process { id: brightProc }
    Process { id: volProc }
    Process {
        id: nmtuiProc
        command: [
            "kitty", "--class", "qs-nmtui",
            "-o", "initial_window_width=860",
            "-o", "initial_window_height=560",
            "-o", "remember_window_size=no",
            "-e", "nmtui"
        ]
    }

    Timer {
        id: wsScrollCooldown
        interval: 120
        repeat: false
    }

    Timer {
        id: fastRefreshTimer
        interval: 140
        repeat: false
        onTriggered: {
            if (!barProc.running) {
                barProc.forceRefresh = true
                barProc.running = true
            }
        }
    }

    Timer {
        interval: 3000
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: {
            if (!barProc.running) {
                barProc.forceRefresh = false
                barProc.running = true
            }
        }
    }

    // --- Componente: Cápsula Obsidian / Platinum Metallic --------------------
    component BarPill: Rectangle {
        property bool hovered: false
        property bool activeHighlight: false
        property bool alertState: false
        property bool warnState: false

        height: 32
        radius: barScope.theme.radiusPill
        color: activeHighlight
            ? Qt.rgba(220 / 255, 228 / 255, 240 / 255, hovered ? 0.17 : 0.12)
            : Qt.rgba(9 / 255, 11 / 255, 16 / 255, hovered ? 0.89 : 0.80)
        border.width: 1
        border.color: {
            if (alertState) return Qt.rgba(224 / 255, 108 / 255, 117 / 255, hovered ? 0.56 : 0.40)
            if (warnState) return Qt.rgba(217 / 255, 169 / 255, 108 / 255, hovered ? 0.50 : 0.34)
            if (activeHighlight) return barScope.theme.borderActive
            return hovered ? barScope.theme.borderHover : barScope.theme.borderSubtle
        }

        Behavior on color { ColorAnimation { duration: 160; easing.type: Easing.OutCubic } }
        Behavior on border.color { ColorAnimation { duration: 160; easing.type: Easing.OutCubic } }
        Behavior on width { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
    }

    // --- Una barra por pantalla ----------------------------------------------
    Variants {
        model: Quickshell.screens

        delegate: PanelWindow {
            id: barWin
            required property var modelData
            screen: modelData

            anchors {
                top: true
                left: true
                right: true
            }
            margins {
                top: 8
                left: 14
                right: 14
            }
            implicitHeight: 34
            exclusionMode: ExclusionMode.Auto
            focusable: false
            color: "transparent"

            WlrLayershell.namespace: "qs-bar"
            WlrLayershell.layer: WlrLayer.Top
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

            // Estado de tooltip flotante
            property Item pendingTipItem: null
            property string pendingTipText: ""
            property Item tipTarget: null
            property string tipText: ""

            function showTip(item, text): void {
                if (!item || !text || text.length === 0) return
                barWin.pendingTipItem = item
                barWin.pendingTipText = text
                if (tipPopup.visible) {
                    barWin.tipTarget = item
                    barWin.tipText = text
                    tipPopup.anchor.updateAnchor()
                } else {
                    tipShowTimer.restart()
                }
            }

            function hideTip(item): void {
                if (item && barWin.pendingTipItem !== item && barWin.tipTarget !== item) return
                tipShowTimer.stop()
                barWin.pendingTipItem = null
                barWin.pendingTipText = ""
                barWin.tipTarget = null
                barWin.tipText = ""
            }

            Timer {
                id: tipShowTimer
                interval: 280
                repeat: false
                onTriggered: {
                    if (barWin.pendingTipItem && barWin.pendingTipText.length > 0) {
                        barWin.tipTarget = barWin.pendingTipItem
                        barWin.tipText = barWin.pendingTipText
                        tipPopup.anchor.updateAnchor()
                    }
                }
            }

            PopupWindow {
                id: tipPopup
                visible: barWin.tipTarget !== null && barWin.tipText.length > 0
                color: "transparent"
                implicitWidth: Math.min(360, tipTextItem.implicitWidth + 22)
                implicitHeight: tipTextItem.implicitHeight + 14

                anchor.window: barWin
                anchor.rect.x: {
                    if (!barWin.tipTarget) return 0
                    const pt = barWin.tipTarget.mapToItem(barWin.contentItem, 0, 0)
                    const centered = pt.x + (barWin.tipTarget.width - tipPopup.implicitWidth) / 2
                    const maxX = Math.max(4, barWin.contentItem.width - tipPopup.implicitWidth - 4)
                    return Math.round(Math.max(4, Math.min(maxX, centered)))
                }
                anchor.rect.y: barWin.contentItem.height + 6
                anchor.rect.width: 1
                anchor.rect.height: 1

                Rectangle {
                    anchors.fill: parent
                    radius: 10
                    color: barScope.theme.surfaceElevated
                    border.width: 1
                    border.color: barScope.theme.borderHover

                    Text {
                        id: tipTextItem
                        anchors.centerIn: parent
                        text: barWin.tipText
                        color: barScope.theme.text
                        font.family: barScope.theme.uiFont
                        font.pixelSize: 11
                        lineHeight: 1.25
                        horizontalAlignment: Text.AlignHCenter
                    }
                }
            }

            // Menú nativo para íconos SystemTray (DBusMenu)
            QsMenuAnchor {
                id: trayMenuAnchor
                anchor.window: barWin
                anchor.rect.x: 0
                anchor.rect.y: barWin.contentItem.height + 6
                anchor.rect.width: 1
                anchor.rect.height: 1
            }

            // --- IZQUIERDA: Launcher Dashboard + Workspaces ------------------
            Row {
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                spacing: 8

                BarPill {
                    id: dashPill
                    width: 34
                    hovered: dashArea.containsMouse
                    activeHighlight: barScope.dashboardOpen

                    Text {
                        anchors.centerIn: parent
                        text: "󰕮"
                        color: barScope.dashboardOpen
                            ? barScope.theme.accentHover
                            : (dashArea.containsMouse ? barScope.theme.text : barScope.theme.muted)
                        font.family: barScope.theme.iconFont
                        font.pixelSize: 14

                        Behavior on color { ColorAnimation { duration: 150 } }
                    }

                    MouseArea {
                        id: dashArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onEntered: barWin.showTip(dashPill, "Dashboard (Super + D)")
                        onExited: barWin.hideTip(dashPill)
                        onClicked: {
                            barWin.hideTip(dashPill)
                            barScope.toggleDashboard()
                        }
                    }
                }

                BarPill {
                    id: wsPill
                    width: wsRow.implicitWidth + 10
                    hovered: wsWheelArea.containsMouse

                    MouseArea {
                        id: wsWheelArea
                        anchors.fill: parent
                        hoverEnabled: true
                        acceptedButtons: Qt.NoButton
                        onWheel: wheel => {
                            if (wheel.angleDelta.y > 0) barScope.stepWorkspace(-1)
                            else if (wheel.angleDelta.y < 0) barScope.stepWorkspace(1)
                        }
                    }

                    Row {
                        id: wsRow
                        anchors.centerIn: parent
                        spacing: 3

                        Repeater {
                            model: barScope.workspaceList

                            delegate: Rectangle {
                                id: wsBtn
                                required property var modelData
                                readonly property int wsId: modelData.id
                                readonly property var wsObj: modelData.ws
                                readonly property bool isFocused: !!(Hyprland.focusedWorkspace && Hyprland.focusedWorkspace.id === wsId)
                                    || !!(wsObj && wsObj.focused)
                                readonly property bool isUrgent: !!(wsObj && wsObj.urgent)
                                readonly property bool isOccupied: !!(wsObj && wsObj.toplevels && wsObj.toplevels.values.length > 0)

                                width: wsBtn.isFocused
                                    ? Math.max(32, wsLabel.implicitWidth + 18)
                                    : Math.max(24, wsLabel.implicitWidth + 12)
                                height: 22
                                radius: barScope.theme.radiusPill
                                color: {
                                    if (wsBtn.isUrgent) return barScope.theme.red
                                    if (wsBtn.isFocused) return wsArea.containsMouse ? barScope.theme.accentHover : barScope.theme.accent
                                    if (wsArea.containsMouse) return Qt.rgba(220 / 255, 228 / 255, 240 / 255, 0.12)
                                    if (wsBtn.isOccupied) return Qt.rgba(215 / 255, 225 / 255, 240 / 255, 0.05)
                                    return "transparent"
                                }
                                border.width: 1
                                border.color: {
                                    if (wsBtn.isUrgent) return barScope.theme.red
                                    if (wsBtn.isFocused) return Qt.rgba(255 / 255, 255 / 255, 255 / 255, 0.65)
                                    if (wsArea.containsMouse) return barScope.theme.borderHover
                                    return "transparent"
                                }

                                Behavior on width { NumberAnimation { duration: 170; easing.type: Easing.OutCubic } }
                                Behavior on color { ColorAnimation { duration: 150; easing.type: Easing.OutCubic } }
                                Behavior on border.color { ColorAnimation { duration: 150; easing.type: Easing.OutCubic } }

                                Text {
                                    id: wsLabel
                                    anchors.centerIn: parent
                                    text: String(wsBtn.wsId)
                                    color: {
                                        if (wsBtn.isFocused || wsBtn.isUrgent) return barScope.theme.accentText
                                        if (wsArea.containsMouse) return barScope.theme.text
                                        if (wsBtn.isOccupied) return "#c7d1e0"
                                        return barScope.theme.textDim
                                    }
                                    font.family: barScope.theme.uiFont
                                    font.pixelSize: 11
                                    font.weight: (wsBtn.isFocused || wsBtn.isUrgent) ? Font.DemiBold : Font.Medium

                                    Behavior on color { ColorAnimation { duration: 150 } }
                                }

                                MouseArea {
                                    id: wsArea
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: barScope.focusWorkspace(wsBtn.wsId)
                                    onWheel: wheel => {
                                        if (wheel.angleDelta.y > 0) barScope.stepWorkspace(-1)
                                        else if (wheel.angleDelta.y < 0) barScope.stepWorkspace(1)
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // --- CENTRO: Reloj / Fecha (jerarquía platino + plata) -----------
            BarPill {
                id: clockPill
                anchors.centerIn: parent
                width: clockRow.implicitWidth + 26
                hovered: clockArea.containsMouse

                Row {
                    id: clockRow
                    anchors.centerIn: parent
                    spacing: 8

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: barScope.altClock ? "󰃭" : "󰥔"
                        color: barScope.theme.muted
                        font.family: barScope.theme.iconFont
                        font.pixelSize: 13
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: barScope.clockTimeStr
                        color: barScope.theme.text
                        font.family: barScope.theme.uiFont
                        font.pixelSize: 12
                        font.weight: Font.DemiBold
                        font.letterSpacing: 0.2
                    }

                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 1
                        height: 11
                        color: barScope.theme.borderSubtle
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: barScope.clockDateStr
                        color: barScope.theme.muted
                        font.family: barScope.theme.uiFont
                        font.pixelSize: 12
                        font.weight: Font.Medium
                    }
                }

                MouseArea {
                    id: clockArea
                    anchors.fill: parent
                    hoverEnabled: true
                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                    cursorShape: Qt.PointingHandCursor
                    onEntered: barWin.showTip(clockPill, "Clic: formato fecha · Clic der: Dashboard")
                    onExited: barWin.hideTip(clockPill)
                    onClicked: mouse => {
                        if (mouse.button === Qt.RightButton) {
                            barWin.hideTip(clockPill)
                            barScope.toggleDashboard()
                        } else {
                            barScope.altClock = !barScope.altClock
                        }
                    }
                }
            }

            // --- DERECHA: Tray · Brillo · Red · Audio · Batería · Acciones ---
            Row {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: 7

                // Bandeja del sistema nativa (solo visible si hay íconos)
                BarPill {
                    id: trayPill
                    visible: SystemTray.items.values.length > 0
                    width: trayRow.implicitWidth + 18

                    Row {
                        id: trayRow
                        anchors.centerIn: parent
                        spacing: 6

                        Repeater {
                            model: SystemTray.items.values

                            delegate: Rectangle {
                                id: trayItemWrap
                                required property var modelData
                                width: 22
                                height: 22
                                radius: 11
                                color: modelData.status === Status.NeedsAttention
                                    ? Qt.rgba(224 / 255, 108 / 255, 117 / 255, 0.22)
                                    : (trayItemArea.containsMouse ? Qt.rgba(220 / 255, 228 / 255, 240 / 255, 0.12) : "transparent")
                                opacity: modelData.status === Status.Passive ? 0.55 : 0.92

                                Behavior on color { ColorAnimation { duration: 140 } }

                                IconImage {
                                    anchors.centerIn: parent
                                    implicitSize: 15
                                    asynchronous: true
                                    mipmap: true
                                    source: trayItemWrap.modelData.icon
                                }

                                MouseArea {
                                    id: trayItemArea
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
                                    cursorShape: Qt.PointingHandCursor
                                    onEntered: {
                                        const label = trayItemWrap.modelData.tooltipTitle
                                            || trayItemWrap.modelData.title
                                            || trayItemWrap.modelData.id
                                            || ""
                                        if (label.length > 0) barWin.showTip(trayItemWrap, label)
                                    }
                                    onExited: barWin.hideTip(trayItemWrap)
                                    onClicked: mouse => {
                                        barWin.hideTip(trayItemWrap)
                                        const item = trayItemWrap.modelData
                                        if (mouse.button === Qt.MiddleButton) {
                                            item.secondaryActivate()
                                        } else if (mouse.button === Qt.RightButton || item.onlyMenu) {
                                            if (item.hasMenu && item.menu) {
                                                const pt = trayItemWrap.mapToItem(barWin.contentItem, 0, 0)
                                                trayMenuAnchor.menu = item.menu
                                                trayMenuAnchor.anchor.rect.x = Math.round(pt.x)
                                                trayMenuAnchor.anchor.rect.y = barWin.contentItem.height + 6
                                                trayMenuAnchor.anchor.updateAnchor()
                                                trayMenuAnchor.open()
                                            }
                                        } else {
                                            item.activate()
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                // Brillo
                BarPill {
                    id: brightPill
                    visible: barScope.hasBright
                    width: brightRow.implicitWidth + 22
                    hovered: brightArea.containsMouse

                    Row {
                        id: brightRow
                        anchors.centerIn: parent
                        spacing: 6

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: barScope.brightIcon
                            color: barScope.theme.muted
                            font.family: barScope.theme.iconFont
                            font.pixelSize: 13
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: barScope.brightPct + "%"
                            color: barScope.theme.text
                            font.family: barScope.theme.uiFont
                            font.pixelSize: 12
                            font.weight: Font.Medium
                        }
                    }

                    MouseArea {
                        id: brightArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onEntered: barWin.showTip(brightPill, "Brillo: " + barScope.brightPct + "%\nRueda: ±5% · Clic: Control")
                        onExited: barWin.hideTip(brightPill)
                        onWheel: wheel => {
                            if (wheel.angleDelta.y > 0) barScope.adjustBrightness(1)
                            else if (wheel.angleDelta.y < 0) barScope.adjustBrightness(-1)
                        }
                        onClicked: {
                            barWin.hideTip(brightPill)
                            barScope.toggleControl()
                        }
                    }
                }

                // Red
                BarPill {
                    id: netPill
                    width: netRow.implicitWidth + 22
                    hovered: netArea.containsMouse
                    alertState: barScope.netState === "off"

                    Row {
                        id: netRow
                        anchors.centerIn: parent
                        spacing: 6

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: barScope.netIcon
                            color: barScope.netState === "off" ? barScope.theme.red : barScope.theme.muted
                            font.family: barScope.theme.iconFont
                            font.pixelSize: 13
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: barScope.netValueText
                            color: barScope.netState === "off" ? barScope.theme.red : barScope.theme.text
                            font.family: barScope.theme.uiFont
                            font.pixelSize: 12
                            font.weight: Font.Medium
                        }
                    }

                    MouseArea {
                        id: netArea
                        anchors.fill: parent
                        hoverEnabled: true
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        cursorShape: Qt.PointingHandCursor
                        onEntered: barWin.showTip(netPill, barScope.netTooltip)
                        onExited: barWin.hideTip(netPill)
                        onClicked: mouse => {
                            barWin.hideTip(netPill)
                            if (mouse.button === Qt.RightButton) {
                                barScope.toggleControl()
                            } else {
                                barScope.openNetworkMenu()
                            }
                        }
                    }
                }

                // Audio (PipeWire reactivo)
                BarPill {
                    id: audioPill
                    width: audioRow.implicitWidth + 22
                    hovered: audioArea.containsMouse
                    alertState: barScope.audioMuted

                    Row {
                        id: audioRow
                        anchors.centerIn: parent
                        spacing: 6

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: barScope.audioIcon
                            color: barScope.audioMuted ? barScope.theme.red : barScope.theme.muted
                            font.family: barScope.theme.iconFont
                            font.pixelSize: 13
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: barScope.audioMuted ? "mute" : (barScope.audioVol + "%")
                            color: barScope.audioMuted ? barScope.theme.red : barScope.theme.text
                            font.family: barScope.theme.uiFont
                            font.pixelSize: 12
                            font.weight: Font.Medium
                        }
                    }

                    MouseArea {
                        id: audioArea
                        anchors.fill: parent
                        hoverEnabled: true
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        cursorShape: Qt.PointingHandCursor
                        onEntered: barWin.showTip(audioPill, barScope.audioDesc + " · " + barScope.audioVol + "%\nClic: silenciar · Rueda: ±5% · Der: Control")
                        onExited: barWin.hideTip(audioPill)
                        onWheel: wheel => {
                            if (wheel.angleDelta.y > 0) barScope.adjustVolume(1)
                            else if (wheel.angleDelta.y < 0) barScope.adjustVolume(-1)
                        }
                        onClicked: mouse => {
                            if (mouse.button === Qt.RightButton) {
                                barWin.hideTip(audioPill)
                                barScope.toggleControl()
                            } else {
                                barScope.toggleMute()
                            }
                        }
                    }
                }

                // Batería
                BarPill {
                    id: batPill
                    visible: barScope.hasBattery
                    width: batRow.implicitWidth + 22
                    hovered: batArea.containsMouse
                    warnState: barScope.batWarning
                    alertState: barScope.batCritical

                    Row {
                        id: batRow
                        anchors.centerIn: parent
                        spacing: 6

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: barScope.batIcon
                            color: {
                                if (barScope.batCritical) return barScope.theme.red
                                if (barScope.batWarning) return barScope.theme.amber
                                if (barScope.batCharging) return barScope.theme.teal
                                return barScope.theme.muted
                            }
                            font.family: barScope.theme.iconFont
                            font.pixelSize: 13
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: barScope.batPct + "%"
                            color: {
                                if (barScope.batCritical) return barScope.theme.red
                                if (barScope.batWarning) return barScope.theme.amber
                                return barScope.theme.text
                            }
                            font.family: barScope.theme.uiFont
                            font.pixelSize: 12
                            font.weight: barScope.batCritical ? Font.DemiBold : Font.Medium
                        }
                    }

                    MouseArea {
                        id: batArea
                        anchors.fill: parent
                        hoverEnabled: true
                        onEntered: barWin.showTip(batPill, barScope.batTooltip)
                        onExited: barWin.hideTip(batPill)
                    }
                }

                // Acciones rápidas: Centro de Control + Notificaciones
                BarPill {
                    id: actionsPill
                    width: actionsRow.implicitWidth + 10
                    activeHighlight: barScope.controlOpen || barScope.notifOpen

                    Row {
                        id: actionsRow
                        anchors.centerIn: parent
                        spacing: 4

                        Rectangle {
                            id: ccBtn
                            width: 26
                            height: 22
                            radius: 11
                            color: barScope.controlOpen
                                ? Qt.rgba(220 / 255, 228 / 255, 240 / 255, 0.20)
                                : (ccArea.containsMouse ? Qt.rgba(220 / 255, 228 / 255, 240 / 255, 0.11) : "transparent")

                            Behavior on color { ColorAnimation { duration: 150; easing.type: Easing.OutCubic } }

                            Text {
                                anchors.centerIn: parent
                                text: "󰒓"
                                color: barScope.controlOpen
                                    ? barScope.theme.accentHover
                                    : (ccArea.containsMouse ? barScope.theme.text : barScope.theme.muted)
                                font.family: barScope.theme.iconFont
                                font.pixelSize: 13

                                Behavior on color { ColorAnimation { duration: 150 } }
                            }

                            MouseArea {
                                id: ccArea
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onEntered: barWin.showTip(ccBtn, "Centro de Control (Super + X)")
                                onExited: barWin.hideTip(ccBtn)
                                onClicked: {
                                    barWin.hideTip(ccBtn)
                                    barScope.toggleControl()
                                }
                            }
                        }

                        Rectangle {
                            anchors.verticalCenter: parent.verticalCenter
                            width: 1
                            height: 12
                            color: barScope.theme.borderSubtle
                        }

                        Rectangle {
                            id: notifBtn
                            width: barScope.notifCount > 0 && !barScope.notifDnd ? 38 : 26
                            height: 22
                            radius: 11
                            color: barScope.notifOpen
                                ? Qt.rgba(220 / 255, 228 / 255, 240 / 255, 0.20)
                                : (notifArea.containsMouse
                                    ? Qt.rgba(220 / 255, 228 / 255, 240 / 255, 0.11)
                                    : "transparent")

                            Behavior on width { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
                            Behavior on color { ColorAnimation { duration: 150; easing.type: Easing.OutCubic } }

                            Row {
                                anchors.centerIn: parent
                                spacing: 4

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: barScope.notifDnd ? "󰂛" : "󰂚"
                                    color: barScope.notifOpen
                                        ? barScope.theme.accentHover
                                        : (barScope.notifDnd
                                            ? barScope.theme.textDim
                                            : (barScope.notifCount > 0 || notifArea.containsMouse
                                                ? barScope.theme.text
                                                : barScope.theme.muted))
                                    font.family: barScope.theme.iconFont
                                    font.pixelSize: 13

                                    Behavior on color { ColorAnimation { duration: 150 } }
                                }

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    visible: barScope.notifCount > 0 && !barScope.notifDnd
                                    text: String(barScope.notifCount)
                                    color: barScope.theme.text
                                    font.family: barScope.theme.uiFont
                                    font.pixelSize: 11
                                    font.weight: Font.DemiBold
                                }
                            }

                            MouseArea {
                                id: notifArea
                                anchors.fill: parent
                                hoverEnabled: true
                                acceptedButtons: Qt.LeftButton | Qt.RightButton
                                cursorShape: Qt.PointingHandCursor
                                onEntered: barWin.showTip(
                                    notifBtn,
                                    (barScope.notifDnd ? "No molestar activo" : ("Notificaciones: " + barScope.notifCount))
                                    + "\nClic: panel · Clic der: No molestar"
                                )
                                onExited: barWin.hideTip(notifBtn)
                                onClicked: mouse => {
                                    barWin.hideTip(notifBtn)
                                    if (mouse.button === Qt.RightButton) {
                                        barScope.toggleNotifDnd()
                                    } else {
                                        barScope.toggleNotifPanel()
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
