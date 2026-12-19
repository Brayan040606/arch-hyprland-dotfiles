// -----------------------------------------------------------------------------
// dotfiles/.config/quickshell/Dashboard.qml
// Dashboard flotante glassmorphism multipágina (Inicio · Enfoque · Sistema).
// Navegación con ← / →, deslizamiento horizontal (touchpad/rueda) o píldoras.
// Se alterna vía IPC: qs ipc call dashboard toggle (Super + D).
// -----------------------------------------------------------------------------
import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Io
import Quickshell.Wayland

PanelWindow {
    id: dash
    required property Theme theme
    property bool open: false
    property int currentPage: 0 // 0: Inicio, 1: Enfoque, 2: Sistema
    readonly property var pageNames: ["Inicio", "Enfoque", "Sistema"]
    readonly property bool typingInInput: focusPage.inputFocused || systemPage.inputFocused
    property bool swipeLocked: false
    property real swipePixelAccum: 0
    property real swipeAngleAccum: 0

    function resetSwipeAccum(): void {
        dash.swipePixelAccum = 0
        dash.swipeAngleAccum = 0
    }

    readonly property string configDir: {
        const xdg = Quickshell.env("XDG_CONFIG_HOME")
        const base = (xdg && xdg.length > 0) ? xdg : (Quickshell.env("HOME") + "/.config")
        return base + "/quickshell"
    }
    readonly property string currentUser: Quickshell.env("USER") || "usuario"
    readonly property string userInitial: currentUser.length > 0 ? currentUser.charAt(0).toUpperCase() : "U"

    // Fecha real en español (independiente del locale del sistema)
    readonly property var esDays: ["Domingo", "Lunes", "Martes", "Miércoles", "Jueves", "Viernes", "Sábado"]
    readonly property var esMonths: ["Ene", "Feb", "Mar", "Abr", "May", "Jun", "Jul", "Ago", "Sep", "Oct", "Nov", "Dic"]
    readonly property string dateEs: esDays[dash.now.getDay()] + " · " + dash.now.getDate() + " " + esMonths[dash.now.getMonth()]
    readonly property string hourStr: String(dash.now.getHours()).padStart(2, "0")
    readonly property string minStr: String(dash.now.getMinutes()).padStart(2, "0")

    // --- Estado en vivo ------------------------------------------------------
    property date now: new Date()
    property string avatarUrl: ""
    property string hoveredPowerLabel: ""

    property int cpuPct: 0
    property int ramPct: 0
    property string ramUsed: "--"
    property string ramTotal: "--"
    property int cpuTemp: -1
    property string netState: "off"
    property string netName: "Sin red"
    property int rxKbps: 0
    property int txKbps: 0

    property string wIcon: "󰖐"
    property string wTemp: "--"
    property string wCity: "Cargando…"
    property string wDesc: ""
    property string wFeels: "--"
    property string wHumidity: "--"

    property string mediaStatus: "Stopped"
    property string mediaTitle: "Sin reproducción"
    property string mediaArtist: ""
    property string mediaArt: ""

    property bool lyricsMode: false
    property bool lyricsLoading: false
    property bool lyricsSynced: false
    property string lyricsError: ""
    property var lyricsLines: []
    property int lyricsIndex: 0
    property string lastLyricsTrack: ""
    property real mediaPos: 0.0

    property int notifCount: 0
    property bool notifDnd: false

    // Visible durante la animación de entrada/salida para fade suave
    visible: dash.open || closeAnim.running || panelWrap.opacity > 0.005
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }

    WlrLayershell.namespace: "qs-dashboard"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: dash.open ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    function runDetached(cmd) {
        actionProc.command = cmd
        actionProc.running = true
    }

    function clearAllInputFocus(): void {
        focusPage.clearInputFocus()
        systemPage.clearInputFocus()
    }

    function setPage(idx: int): void {
        const clamped = Math.max(0, Math.min(2, idx))
        if (clamped === dash.currentPage) return
        if (dash.typingInInput) {
            dash.clearAllInputFocus()
            panelItem.forceActiveFocus()
        }
        dash.currentPage = clamped
    }

    function refreshAll() {
        if (!metricsProc.running) metricsProc.running = true
        if (!mediaProc.running) mediaProc.running = true
        if (!notifCountProc.running) notifCountProc.running = true
        if (!notifDndProc.running) notifDndProc.running = true
    }

    function formatSpeed(kbps) {
        if (kbps >= 1024) return (kbps / 1024.0).toFixed(1) + "M"
        return kbps + "k"
    }

    function fetchLyrics(force) {
        const key = dash.mediaArtist + "|" + dash.mediaTitle
        if (!force && key === dash.lastLyricsTrack && dash.lyricsLines.length > 0) {
            return
        }
        dash.lastLyricsTrack = key
        dash.lyricsLoading = true
        dash.lyricsError = ""
        dash.lyricsLines = []
        dash.lyricsIndex = 0
        if (lyricsProc.running) {
            lyricsProc.running = false
        }
        lyricsProc.command = [dash.configDir + "/scripts/lyrics.sh"]
        lyricsProc.running = true
    }

    function updateLyricIndex(posSec) {
        const lines = dash.lyricsLines
        if (!lines || lines.length === 0) {
            dash.lyricsIndex = 0
            return
        }
        if (!dash.lyricsSynced) {
            dash.lyricsIndex = Math.max(0, Math.min(dash.lyricsIndex, lines.length - 1))
            return
        }
        let idx = 0
        for (let i = 0; i < lines.length; i++) {
            if (lines[i].t <= posSec + 0.18) {
                idx = i
            } else {
                break
            }
        }
        dash.lyricsIndex = idx
    }

    onOpenChanged: {
        if (dash.open) {
            closeAnim.stop()
            dash.resetSwipeAccum()
            dash.now = new Date()
            dash.hoveredPowerLabel = ""
            dash.refreshAll()
            panelItem.forceActiveFocus()
            openAnim.restart()
        } else {
            dash.resetSwipeAccum()
            swipeResetTimer.stop()
            systemPage.flushNotes()
            dash.clearAllInputFocus()
            openAnim.stop()
            closeAnim.restart()
        }
    }

    Component.onCompleted: {
        dash.refreshAll()
    }

    // --- Animaciones entrada / salida (180ms, Easing.OutCubic) ---------------
    ParallelAnimation {
        id: openAnim
        NumberAnimation {
            target: panelWrap
            property: "opacity"
            to: 1.0
            duration: 180
            easing.type: Easing.OutCubic
        }
        NumberAnimation {
            target: panelWrap
            property: "scale"
            to: 1.0
            duration: 180
            easing.type: Easing.OutCubic
        }
        NumberAnimation {
            target: dimBackdrop
            property: "opacity"
            to: 1.0
            duration: 180
            easing.type: Easing.OutCubic
        }
    }

    ParallelAnimation {
        id: closeAnim
        NumberAnimation {
            target: panelWrap
            property: "opacity"
            to: 0.0
            duration: 180
            easing.type: Easing.OutCubic
        }
        NumberAnimation {
            target: panelWrap
            property: "scale"
            to: 0.96
            duration: 180
            easing.type: Easing.OutCubic
        }
        NumberAnimation {
            target: dimBackdrop
            property: "opacity"
            to: 0.0
            duration: 180
            easing.type: Easing.OutCubic
        }
    }

    // --- Procesos y temporizadores ------------------------------------------
    Process {
        id: actionProc
    }

    // Busca avatar local sin generar warnings si no existe ninguno
    Process {
        id: avatarProc
        running: true
        command: [
            "bash", "-c",
            "for p in \"${XDG_CONFIG_HOME:-$HOME/.config}/quickshell/avatar.png\" \"$HOME/.face\"; do [ -f \"$p\" ] && printf 'file://%s' \"$p\" && exit 0; done"
        ]
        stdout: StdioCollector {
            onStreamFinished: {
                dash.avatarUrl = this.text.trim()
            }
        }
    }

    Process {
        id: metricsProc
        command: [dash.configDir + "/scripts/metrics.sh"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const m = JSON.parse(this.text.trim())
                    dash.cpuPct = m.cpu ?? 0
                    dash.ramPct = m.ramPct ?? 0
                    dash.ramUsed = m.ramUsed ?? "--"
                    dash.ramTotal = m.ramTotal ?? "--"
                    dash.cpuTemp = m.temp ?? -1
                    dash.netState = m.netState ?? "off"
                    dash.netName = m.netName ?? "Sin red"
                    dash.rxKbps = m.rxKbps ?? 0
                    dash.txKbps = m.txKbps ?? 0
                } catch (e) {}
            }
        }
    }

    Process {
        id: weatherProc
        command: [dash.configDir + "/scripts/weather.sh"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const w = JSON.parse(this.text.trim())
                    dash.wIcon = w.icon ?? "󰖐"
                    dash.wTemp = w.temp ?? "--"
                    dash.wCity = w.city ?? "Clima"
                    dash.wDesc = w.desc ?? ""
                    dash.wFeels = w.feels ?? "--"
                    dash.wHumidity = w.humidity ?? "--"
                } catch (e) {}
            }
        }
    }

    Process {
        id: mediaProc
        command: ["playerctl", "metadata", "--format", "{{status}}|||{{title}}|||{{artist}}|||{{mpris:artUrl}}"]
        stdout: StdioCollector {
            onStreamFinished: {
                const raw = this.text.trim()
                if (raw.length === 0) {
                    dash.mediaStatus = "Stopped"
                    dash.mediaTitle = "Sin reproducción"
                    dash.mediaArtist = ""
                    dash.mediaArt = ""
                    return
                }
                const parts = raw.split("|||")
                const prevKey = dash.mediaArtist + "|" + dash.mediaTitle
                dash.mediaStatus = parts[0] || "Stopped"
                dash.mediaTitle = parts[1] || "Sin título"
                dash.mediaArtist = parts[2] || ""
                dash.mediaArt = parts[3] || ""
                const newKey = dash.mediaArtist + "|" + dash.mediaTitle
                if (dash.lyricsMode && dash.open && newKey !== prevKey) {
                    dash.fetchLyrics(true)
                }
            }
        }
        onExited: exitCode => {
            if (exitCode !== 0) {
                dash.mediaStatus = "Stopped"
                dash.mediaTitle = "Sin reproducción"
                dash.mediaArtist = ""
                dash.mediaArt = ""
            }
        }
    }

    Process {
        id: lyricsProc
        command: [dash.configDir + "/scripts/lyrics.sh"]
        stdout: StdioCollector {
            onStreamFinished: {
                dash.lyricsLoading = false
                try {
                    const data = JSON.parse(this.text.trim())
                    if (data.ok && data.lines && data.lines.length > 0) {
                        dash.lyricsSynced = !!data.synced
                        dash.lyricsLines = data.lines
                        dash.lyricsError = ""
                        dash.updateLyricIndex(dash.mediaPos)
                    } else {
                        dash.lyricsSynced = false
                        dash.lyricsLines = []
                        dash.lyricsError = data.error || "Sin letras disponibles"
                    }
                } catch (e) {
                    dash.lyricsSynced = false
                    dash.lyricsLines = []
                    dash.lyricsError = "Error al leer letras"
                }
            }
        }
    }

    Process {
        id: positionProc
        command: ["playerctl", "position"]
        stdout: StdioCollector {
            onStreamFinished: {
                const p = parseFloat(this.text.trim())
                if (!isNaN(p)) {
                    dash.mediaPos = p
                    dash.updateLyricIndex(p)
                }
            }
        }
    }

    Timer {
        interval: 400
        running: dash.open && dash.lyricsMode
        repeat: true
        triggeredOnStart: true
        onTriggered: {
            if (!positionProc.running) positionProc.running = true
        }
    }

    Process {
        id: notifCountProc
        command: ["swaync-client", "-c"]
        stdout: StdioCollector {
            onStreamFinished: {
                const n = parseInt(this.text.trim(), 10)
                dash.notifCount = isNaN(n) ? 0 : n
            }
        }
    }

    Process {
        id: notifDndProc
        command: ["swaync-client", "-D"]
        stdout: StdioCollector {
            onStreamFinished: {
                dash.notifDnd = this.text.trim() === "true"
            }
        }
    }

    Timer {
        id: swipeCooldown
        interval: 350
        repeat: false
        onTriggered: dash.swipeLocked = false
    }

    Timer {
        id: swipeResetTimer
        interval: 180
        repeat: false
        onTriggered: dash.resetSwipeAccum()
    }

    Timer {
        interval: 1000
        running: dash.open
        repeat: true
        onTriggered: {
            dash.now = new Date()
            if (!mediaProc.running) mediaProc.running = true
        }
    }

    Timer {
        interval: 2000
        running: dash.open
        repeat: true
        onTriggered: {
            if (!metricsProc.running) metricsProc.running = true
            if (!notifCountProc.running) notifCountProc.running = true
            if (!notifDndProc.running) notifDndProc.running = true
        }
    }

    Timer {
        interval: 1800000
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: {
            if (!weatherProc.running) weatherProc.running = true
        }
    }

    // --- Componente reutilizable: tarjeta líquida vertical -------------------
    component LiquidMetricCard: Item {
        id: lcard
        required property string label
        required property string icon
        required property string valueText
        required property string subText
        required property real ratio
        required property color accentColor

        readonly property real clampedRatio: Math.max(0.0, Math.min(1.0, lcard.ratio))

        // Fondo glass translúcido sin borde duro
        Rectangle {
            anchors.fill: parent
            radius: dash.theme.radiusCard
            color: dash.theme.cardBg
        }

        // Máscara redondeada para el relleno líquido
        Item {
            id: liquidSrc
            anchors.fill: parent
            visible: false
            layer.enabled: true

            Rectangle {
                id: liquidFill
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                height: Math.max(6, parent.height * lcard.clampedRatio)

                gradient: Gradient {
                    GradientStop {
                        position: 0.0
                        color: Qt.rgba(lcard.accentColor.r, lcard.accentColor.g, lcard.accentColor.b, 0.42)
                    }
                    GradientStop {
                        position: 1.0
                        color: Qt.rgba(lcard.accentColor.r, lcard.accentColor.g, lcard.accentColor.b, 0.16)
                    }
                }

                // Menisco luminoso sutil en el borde superior del líquido
                Rectangle {
                    anchors.top: parent.top
                    anchors.left: parent.left
                    anchors.right: parent.right
                    height: 2
                    color: Qt.rgba(lcard.accentColor.r, lcard.accentColor.g, lcard.accentColor.b, 0.72)
                }

                Behavior on height {
                    NumberAnimation { duration: 420; easing.type: Easing.OutCubic }
                }
            }
        }

        Rectangle {
            id: liquidMask
            anchors.fill: parent
            radius: dash.theme.radiusCard
            color: "#ffffff"
            visible: false
            layer.enabled: true
        }

        MultiEffect {
            anchors.fill: parent
            source: liquidSrc
            maskEnabled: true
            maskSource: liquidMask
            maskThresholdMin: 0.5
            maskSpreadAtMin: 1.0
        }

        // Brillo superior glass sutil
        Rectangle {
            anchors.fill: parent
            radius: dash.theme.radiusCard
            color: "transparent"
            gradient: Gradient {
                GradientStop { position: 0.0; color: Qt.rgba(255 / 255, 255 / 255, 255 / 255, 0.055) }
                GradientStop { position: 0.35; color: Qt.rgba(255 / 255, 255 / 255, 255 / 255, 0.0) }
            }
        }

        // Contenido: ícono arriba, valor grande centrado, etiqueta abajo
        Item {
            anchors.fill: parent
            anchors.topMargin: 16
            anchors.bottomMargin: 14
            anchors.leftMargin: 8
            anchors.rightMargin: 8

            Text {
                anchors.top: parent.top
                anchors.horizontalCenter: parent.horizontalCenter
                text: lcard.icon
                color: lcard.accentColor
                font.family: dash.theme.iconFont
                font.pixelSize: 16
            }

            Column {
                anchors.centerIn: parent
                anchors.verticalCenterOffset: 2
                spacing: 2

                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: lcard.valueText
                    color: dash.theme.text
                    font.family: dash.theme.iconFont
                    font.pixelSize: 22
                    font.weight: Font.DemiBold
                }

                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: lcard.subText
                    color: Qt.rgba(dash.theme.muted.r, dash.theme.muted.g, dash.theme.muted.b, 0.85)
                    font.family: dash.theme.uiFont
                    font.pixelSize: 11
                    font.weight: Font.Normal
                    visible: lcard.subText.length > 0
                }
            }

            Text {
                anchors.bottom: parent.bottom
                anchors.horizontalCenter: parent.horizontalCenter
                text: lcard.label
                color: dash.theme.muted
                font.family: dash.theme.uiFont
                font.pixelSize: 10
                font.letterSpacing: 1.5
                font.weight: Font.Medium
            }
        }
    }

    // --- Velo oscuro suave y cierre al hacer clic fuera ----------------------
    Rectangle {
        id: dimBackdrop
        anchors.fill: parent
        color: dash.theme.backdropDim
        opacity: 0.0

        MouseArea {
            anchors.fill: parent
            enabled: dash.open
            onClicked: dash.open = false
        }
    }

    // --- Contenedor flotante animado ----------------------------------------
    Item {
        id: panelWrap
        anchors.centerIn: parent
        width: Math.min(parent.width - 64, 1080)
        height: 458
        opacity: 0.0
        scale: 0.96

        // Panel principal glassmorphism (sin halo gris exterior, borde especular 1px)
        Rectangle {
            id: panelItem
            anchors.fill: parent
            radius: dash.theme.radiusOuter
            color: dash.theme.panelBg
            border.width: 1
            border.color: dash.theme.rimLight
            focus: true

            Keys.onEscapePressed: {
                if (dash.typingInInput) {
                    dash.clearAllInputFocus()
                    panelItem.forceActiveFocus()
                } else {
                    dash.open = false
                }
            }
            Keys.onLeftPressed: event => {
                if (!dash.typingInInput) {
                    dash.setPage(dash.currentPage - 1)
                    event.accepted = true
                }
            }
            Keys.onRightPressed: event => {
                if (!dash.typingInInput) {
                    dash.setPage(dash.currentPage + 1)
                    event.accepted = true
                }
            }

            // Evita cerrar al hacer clic dentro del panel y quita foco de inputs
            MouseArea {
                anchors.fill: parent
                onClicked: {
                    if (dash.typingInInput) {
                        dash.clearAllInputFocus()
                        panelItem.forceActiveFocus()
                    }
                }
            }

            // Capa superior invisible solo para gestos horizontales (touchpad/rueda)
            // sobre Qt 6 + Wayland. Mantiene intactos los clics y el scroll vertical
            // en tareas, notas y letras.
            Item {
                id: swipeOverlay
                anchors.fill: parent
                z: 50

                WheelHandler {
                    orientation: Qt.Horizontal
                    acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                    target: null
                    blocking: true
                    onWheel: event => {
                        if (event.phase === Qt.ScrollBegin || event.phase === Qt.ScrollEnd) {
                            dash.resetSwipeAccum()
                        }

                        const px = event.pixelDelta.x
                        const py = event.pixelDelta.y
                        const ax = event.angleDelta.x
                        const ay = event.angleDelta.y
                        const usePixel = (px !== 0 || py !== 0)
                        const dx = usePixel ? px : ax
                        const dy = usePixel ? py : ay

                        if (dx === 0 || Math.abs(dx) <= Math.abs(dy)) {
                            event.accepted = false
                            return
                        }

                        event.accepted = true
                        if (dash.swipeLocked) {
                            return
                        }

                        if (usePixel) {
                            if (dash.swipePixelAccum !== 0 && (dx > 0) !== (dash.swipePixelAccum > 0)) {
                                dash.swipePixelAccum = 0
                            }
                            dash.swipePixelAccum += dx
                            swipeResetTimer.restart()
                            if (Math.abs(dash.swipePixelAccum) >= 45) {
                                const dir = dash.swipePixelAccum < 0 ? 1 : -1
                                dash.resetSwipeAccum()
                                swipeResetTimer.stop()
                                dash.swipeLocked = true
                                swipeCooldown.restart()
                                dash.setPage(dash.currentPage + dir)
                            }
                        } else {
                            if (dash.swipeAngleAccum !== 0 && (dx > 0) !== (dash.swipeAngleAccum > 0)) {
                                dash.swipeAngleAccum = 0
                            }
                            dash.swipeAngleAccum += dx
                            swipeResetTimer.restart()
                            if (Math.abs(dash.swipeAngleAccum) >= 40) {
                                const dir = dash.swipeAngleAccum < 0 ? 1 : -1
                                dash.resetSwipeAccum()
                                swipeResetTimer.stop()
                                dash.swipeLocked = true
                                swipeCooldown.restart()
                                dash.setPage(dash.currentPage + dir)
                            }
                        }
                    }
                }
            }

            // Reflejo de luz superior sutil (acabado cristal)
            Rectangle {
                anchors.fill: parent
                radius: dash.theme.radiusOuter
                color: "transparent"
                gradient: Gradient {
                    GradientStop { position: 0.0; color: dash.theme.sheenTop }
                    GradientStop { position: 0.22; color: dash.theme.sheenZero }
                }
            }

            // Viewport con recorte para el carrusel horizontal de 3 páginas
            Item {
                id: carouselViewport
                anchors.top: parent.top
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                anchors.topMargin: 22
                anchors.leftMargin: 22
                anchors.rightMargin: 22
                anchors.bottomMargin: 52
                clip: true

                Row {
                    id: pagesRow
                    x: -dash.currentPage * carouselViewport.width
                    height: carouselViewport.height
                    spacing: 0

                    Behavior on x {
                        NumberAnimation {
                            duration: 220
                            easing.type: Easing.OutCubic
                        }
                    }

                    // --- Página 1: Inicio (diseño original intacto) ---
                    Row {
                        width: carouselViewport.width
                        height: carouselViewport.height
                        spacing: 18

                // ============================================================
                // COLUMNA IZQUIERDA: Clima compacto + 3 bloques líquidos + Red
                // ============================================================
                Column {
                    id: leftCol
                    width: (parent.width - 36) * 0.34
                    height: parent.height
                    spacing: 14

                    // --- Clima compacto (sin desbordamiento) ---
                    Rectangle {
                        width: parent.width
                        height: 112
                        radius: dash.theme.radiusCard
                        color: dash.theme.cardBg

                        // Sheen sutil superior
                        Rectangle {
                            anchors.fill: parent
                            radius: parent.radius
                            color: "transparent"
                            gradient: Gradient {
                                GradientStop { position: 0.0; color: Qt.rgba(137 / 255, 180 / 255, 250 / 255, 0.06) }
                                GradientStop { position: 0.65; color: "transparent" }
                            }
                        }

                        Row {
                            anchors.fill: parent
                            anchors.leftMargin: 18
                            anchors.rightMargin: 34
                            anchors.topMargin: 14
                            anchors.bottomMargin: 14
                            spacing: 14

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: dash.wIcon
                                color: dash.theme.blue
                                font.family: dash.theme.iconFont
                                font.pixelSize: 40
                            }

                            Column {
                                anchors.verticalCenter: parent.verticalCenter
                                width: Math.max(40, parent.width - 54)
                                spacing: 2

                                Text {
                                    width: parent.width
                                    text: dash.wTemp + "°"
                                    color: dash.theme.text
                                    font.family: dash.theme.uiFont
                                    font.pixelSize: 32
                                    font.weight: Font.DemiBold
                                    font.letterSpacing: -0.6
                                }

                                Text {
                                    width: parent.width
                                    text: dash.wCity
                                    color: dash.theme.lavender
                                    font.family: dash.theme.uiFont
                                    font.pixelSize: 13
                                    font.weight: Font.Medium
                                    font.letterSpacing: 0.1
                                    elide: Text.ElideRight
                                    maximumLineCount: 1
                                }

                                Text {
                                    width: parent.width
                                    text: (dash.wDesc.length > 0 ? dash.wDesc : "Por IP")
                                        + " · " + dash.wHumidity + "%"
                                    color: dash.theme.muted
                                    font.family: dash.theme.uiFont
                                    font.pixelSize: 11
                                    font.weight: Font.Normal
                                    elide: Text.ElideRight
                                    maximumLineCount: 1
                                }
                            }
                        }

                        Text {
                            anchors.top: parent.top
                            anchors.right: parent.right
                            anchors.margins: 12
                            text: "󰑐"
                            color: wRefresh.containsMouse ? dash.theme.text : dash.theme.muted
                            font.family: dash.theme.iconFont
                            font.pixelSize: 13
                            opacity: wRefresh.containsMouse ? 1.0 : 0.65

                            MouseArea {
                                id: wRefresh
                                anchors.fill: parent
                                anchors.margins: -6
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    if (!weatherProc.running) weatherProc.running = true
                                }
                            }
                        }
                    }

                    // --- 3 tarjetas verticales líquidas (CPU / RAM / TEMP) ---
                    Row {
                        width: parent.width
                        height: parent.height - 112 - 58 - 28
                        spacing: 12

                        readonly property real cardW: (width - 24) / 3
                        readonly property color tempCol: dash.cpuTemp >= 85
                            ? dash.theme.red
                            : (dash.cpuTemp >= 70 ? dash.theme.amber : dash.theme.teal)

                        LiquidMetricCard {
                            width: parent.cardW
                            height: parent.height
                            label: "CPU"
                            icon: "󰻠"
                            valueText: dash.cpuPct + "%"
                            subText: "carga"
                            ratio: dash.cpuPct / 100.0
                            accentColor: dash.cpuPct >= 88 ? dash.theme.red : dash.theme.blue
                        }

                        LiquidMetricCard {
                            width: parent.cardW
                            height: parent.height
                            label: "RAM"
                            icon: "󰍛"
                            valueText: dash.ramPct + "%"
                            subText: dash.ramUsed + "G"
                            ratio: dash.ramPct / 100.0
                            accentColor: dash.ramPct >= 90 ? dash.theme.red : dash.theme.lavender
                        }

                        LiquidMetricCard {
                            width: parent.cardW
                            height: parent.height
                            label: "TEMP"
                            icon: "󰔏"
                            valueText: dash.cpuTemp >= 0 ? (dash.cpuTemp + "°") : "--"
                            subText: "cpu"
                            ratio: dash.cpuTemp >= 0 ? (dash.cpuTemp / 100.0) : 0.0
                            accentColor: parent.tempCol
                        }
                    }

                    // --- Tarjeta compacta de red ---
                    Rectangle {
                        width: parent.width
                        height: 58
                        radius: dash.theme.radiusCard
                        color: dash.theme.cardBg

                        Row {
                            anchors.fill: parent
                            anchors.leftMargin: 16
                            anchors.rightMargin: 16
                            spacing: 10

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: dash.netState === "wifi" ? "󰤨" : (dash.netState === "eth" ? "󰈀" : "󰤭")
                                color: dash.netState === "off" ? dash.theme.red : dash.theme.teal
                                font.family: dash.theme.iconFont
                                font.pixelSize: 18
                            }

                            Column {
                                anchors.verticalCenter: parent.verticalCenter
                                width: Math.max(40, parent.width - 128)
                                spacing: 1

                                Text {
                                    width: parent.width
                                    text: dash.netName
                                    color: dash.netState === "off" ? dash.theme.red : dash.theme.text
                                    font.family: dash.theme.uiFont
                                    font.pixelSize: 13
                                    font.weight: Font.DemiBold
                                    elide: Text.ElideRight
                                }

                                Text {
                                    text: dash.netState === "wifi" ? "Wi-Fi activo" : (dash.netState === "eth" ? "Ethernet" : "Desconectado")
                                    color: dash.theme.muted
                                    font.family: dash.theme.uiFont
                                    font.pixelSize: 11
                                    font.weight: Font.Normal
                                }
                            }

                            Column {
                                anchors.verticalCenter: parent.verticalCenter
                                width: 80
                                spacing: 2

                                Text {
                                    anchors.right: parent.right
                                    text: "↓ " + dash.formatSpeed(dash.rxKbps)
                                    color: dash.theme.teal
                                    font.family: dash.theme.iconFont
                                    font.pixelSize: 10
                                    font.weight: Font.DemiBold
                                }

                                Text {
                                    anchors.right: parent.right
                                    text: "↑ " + dash.formatSpeed(dash.txKbps)
                                    color: dash.theme.lavender
                                    font.family: dash.theme.iconFont
                                    font.pixelSize: 10
                                }
                            }
                        }
                    }
                }

                // ============================================================
                // COLUMNA CENTRAL (HERO): Reloj + Fecha ES + Avatar + Energía
                // ============================================================
                Rectangle {
                    id: centerCol
                    width: (parent.width - 36) * 0.30
                    height: parent.height
                    radius: dash.theme.radiusCard
                    color: dash.theme.cardBg

                    Column {
                        anchors.centerIn: parent
                        width: parent.width - 28
                        spacing: 0

                        // Reloj estilo macOS (Inter DemiBold / Light con tracking cerrado)
                        Row {
                            anchors.horizontalCenter: parent.horizontalCenter
                            spacing: 4

                            Text {
                                text: dash.hourStr
                                color: dash.theme.text
                                font.family: dash.theme.uiFont
                                font.pixelSize: 56
                                font.weight: Font.DemiBold
                                font.letterSpacing: -1.4
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.verticalCenterOffset: -3
                                text: ":"
                                color: Qt.rgba(dash.theme.blue.r, dash.theme.blue.g, dash.theme.blue.b, 0.85)
                                font.family: dash.theme.uiFont
                                font.pixelSize: 42
                                font.weight: Font.Light
                            }

                            Text {
                                text: dash.minStr
                                color: dash.theme.textSoft
                                font.family: dash.theme.uiFont
                                font.pixelSize: 56
                                font.weight: Font.Light
                                font.letterSpacing: -1.4
                            }
                        }

                        Item { width: 1; height: 4 }

                        // Fecha explícita en español
                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: dash.dateEs
                            color: dash.theme.teal
                            font.family: dash.theme.uiFont
                            font.pixelSize: 14
                            font.weight: Font.Medium
                            font.letterSpacing: 0.3
                        }

                        Item { width: 1; height: 22 }

                        // Avatar circular 96x96 con anillo #89b4fa y glow sutil
                        Item {
                            anchors.horizontalCenter: parent.horizontalCenter
                            width: 112
                            height: 112

                            // Halo / glow exterior suave y ceñido al anillo
                            Rectangle {
                                anchors.centerIn: parent
                                width: 118
                                height: 118
                                radius: 59
                                color: Qt.rgba(137 / 255, 180 / 255, 250 / 255, 0.06)
                            }
                            Rectangle {
                                anchors.centerIn: parent
                                width: 108
                                height: 108
                                radius: 54
                                color: Qt.rgba(180 / 255, 190 / 255, 254 / 255, 0.08)
                            }
                            Rectangle {
                                anchors.centerIn: parent
                                width: 102
                                height: 102
                                radius: 51
                                color: "transparent"
                                border.width: 2
                                border.color: Qt.rgba(137 / 255, 180 / 255, 250 / 255, 0.65)
                            }

                            // Monograma elegante (fallback cuando no hay ~/.face)
                            Rectangle {
                                anchors.centerIn: parent
                                width: 96
                                height: 96
                                radius: 48
                                visible: avatarImg.status !== Image.Ready

                                gradient: Gradient {
                                    GradientStop { position: 0.0; color: Qt.rgba(137 / 255, 180 / 255, 250 / 255, 0.30) }
                                    GradientStop { position: 1.0; color: Qt.rgba(180 / 255, 190 / 255, 254 / 255, 0.12) }
                                }

                                Text {
                                    anchors.centerIn: parent
                                    text: dash.userInitial
                                    color: dash.theme.text
                                    font.family: dash.theme.uiFont
                                    font.pixelSize: 40
                                    font.weight: Font.DemiBold
                                }
                            }

                            // Imagen real recortada en círculo con MultiEffect
                            Item {
                                id: avatarSrc
                                anchors.centerIn: parent
                                width: 96
                                height: 96
                                visible: false
                                layer.enabled: true

                                Image {
                                    id: avatarImg
                                    anchors.fill: parent
                                    source: dash.avatarUrl
                                    fillMode: Image.PreserveAspectCrop
                                    asynchronous: false
                                    cache: false
                                    smooth: true
                                    visible: dash.avatarUrl.length > 0
                                    opacity: status === Image.Ready ? 1.0 : 0.0
                                }
                            }

                            Rectangle {
                                id: avatarMask
                                anchors.centerIn: parent
                                width: 96
                                height: 96
                                radius: 48
                                color: "#ffffff"
                                visible: false
                                layer.enabled: true
                            }

                            MultiEffect {
                                anchors.centerIn: parent
                                width: 96
                                height: 96
                                source: avatarSrc
                                maskEnabled: true
                                maskSource: avatarMask
                                maskThresholdMin: 0.5
                                maskSpreadAtMin: 1.0
                                visible: dash.avatarUrl.length > 0 && avatarImg.status === Image.Ready
                            }
                        }

                        Item { width: 1; height: 12 }

                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: dash.currentUser
                            color: dash.theme.lavender
                            font.family: dash.theme.uiFont
                            font.pixelSize: 16
                            font.weight: Font.DemiBold
                            font.letterSpacing: 0.3
                        }

                        Item { width: 1; height: 22 }

                        // Fila de 4 botones circulares de energía con hover luminoso
                        Row {
                            anchors.horizontalCenter: parent.horizontalCenter
                            spacing: 12

                            Repeater {
                                model: [
                                    { icon: "󰌾", label: "bloquear", danger: false, cmd: ["hyprlock"] },
                                    { icon: "󰤄", label: "suspender", danger: false, cmd: ["systemctl", "suspend"] },
                                    { icon: "󰜉", label: "reiniciar", danger: false, cmd: ["systemctl", "reboot"] },
                                    { icon: "󰐥", label: "apagar", danger: true, cmd: ["systemctl", "poweroff"] }
                                ]

                                delegate: Item {
                                    id: pBtn
                                    required property var modelData
                                    width: 48
                                    height: 48

                                    readonly property color glowColor: pBtn.modelData.danger ? dash.theme.red : dash.theme.blue

                                    // Halo luminoso en hover
                                    Rectangle {
                                        anchors.centerIn: parent
                                        width: pArea.containsMouse ? 52 : 44
                                        height: pArea.containsMouse ? 52 : 44
                                        radius: 26
                                        color: Qt.rgba(pBtn.glowColor.r, pBtn.glowColor.g, pBtn.glowColor.b, pArea.containsMouse ? 0.24 : 0.0)
                                        Behavior on width { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
                                        Behavior on height { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
                                    }

                                    Rectangle {
                                        anchors.centerIn: parent
                                        width: 44
                                        height: 44
                                        radius: 22
                                        color: pArea.containsMouse
                                            ? Qt.rgba(pBtn.glowColor.r, pBtn.glowColor.g, pBtn.glowColor.b, 0.22)
                                            : Qt.rgba(255 / 255, 255 / 255, 255 / 255, 0.055)
                                        border.width: pArea.containsMouse ? 1 : 0
                                        border.color: Qt.rgba(pBtn.glowColor.r, pBtn.glowColor.g, pBtn.glowColor.b, 0.55)

                                        Behavior on color { ColorAnimation { duration: 150 } }

                                        Text {
                                            anchors.centerIn: parent
                                            text: pBtn.modelData.icon
                                            color: pBtn.modelData.danger
                                                ? dash.theme.red
                                                : (pArea.containsMouse ? dash.theme.blue : dash.theme.text)
                                            font.family: dash.theme.iconFont
                                            font.pixelSize: 18
                                        }
                                    }

                                    MouseArea {
                                        id: pArea
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onContainsMouseChanged: {
                                            if (containsMouse) dash.hoveredPowerLabel = pBtn.modelData.label
                                            else if (dash.hoveredPowerLabel === pBtn.modelData.label) dash.hoveredPowerLabel = ""
                                        }
                                        onClicked: {
                                            dash.open = false
                                            dash.runDetached(pBtn.modelData.cmd)
                                        }
                                    }
                                }
                            }
                        }

                        Item { width: 1; height: 10 }

                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: dash.hoveredPowerLabel.length > 0 ? dash.hoveredPowerLabel : "esc para cerrar"
                            color: dash.hoveredPowerLabel === "apagar"
                                ? dash.theme.red
                                : Qt.rgba(dash.theme.muted.r, dash.theme.muted.g, dash.theme.muted.b, dash.hoveredPowerLabel.length > 0 ? 0.92 : 0.50)
                            font.family: dash.theme.uiFont
                            font.pixelSize: 11
                            font.weight: Font.Medium
                            font.letterSpacing: 0.3
                        }
                    }
                }

                // ============================================================
                // COLUMNA DERECHA: Media full-bleed inmersivo + Notificaciones
                // ============================================================
                Column {
                    id: rightCol
                    width: (parent.width - 36) * 0.36
                    height: parent.height
                    spacing: 14

                    // --- Tarjeta multimedia full-bleed con carátula ---
                    Item {
                        id: mediaCard
                        width: parent.width
                        height: 242

                        Item {
                            id: mediaSrc
                            anchors.fill: parent
                            visible: false
                            layer.enabled: true

                            // Fondo cósmico elegante cuando no hay carátula
                            Rectangle {
                                anchors.fill: parent
                                gradient: Gradient {
                                    orientation: Gradient.Horizontal
                                    GradientStop { position: 0.0; color: "#111626" }
                                    GradientStop { position: 0.55; color: "#1a1f36" }
                                    GradientStop { position: 1.0; color: "#0b0e18" }
                                }
                            }

                            // Carátula decorativa sutil (solo cuando no hay imagen)
                            Text {
                                anchors.right: parent.right
                                anchors.top: parent.top
                                anchors.rightMargin: 22
                                anchors.topMargin: 18
                                text: "󰎆"
                                color: Qt.rgba(180 / 255, 190 / 255, 254 / 255, 0.16)
                                font.family: dash.theme.iconFont
                                font.pixelSize: 88
                                visible: artImg.status !== Image.Ready
                            }

                            // Carátula real full-bleed (sin deadlock de visible dentro de layer)
                            Image {
                                id: artImg
                                anchors.fill: parent
                                source: dash.mediaArt
                                fillMode: Image.PreserveAspectCrop
                                asynchronous: false
                                cache: false
                                smooth: true
                                visible: dash.mediaArt.length > 0
                                opacity: status === Image.Ready ? 1.0 : 0.0
                                Behavior on opacity { NumberAnimation { duration: 220 } }
                            }

                            // Degradado oscuro cinematográfico (0.44 -> 0.92) para lectura limpia
                            Rectangle {
                                anchors.fill: parent
                                gradient: Gradient {
                                    GradientStop { position: 0.0; color: Qt.rgba(0, 0, 0, 0.44) }
                                    GradientStop { position: 0.46; color: Qt.rgba(0, 0, 0, 0.68) }
                                    GradientStop { position: 1.0; color: Qt.rgba(0, 0, 0, 0.92) }
                                }
                            }
                        }

                        Rectangle {
                            id: mediaMask
                            anchors.fill: parent
                            radius: dash.theme.radiusCard
                            color: "#ffffff"
                            visible: false
                            layer.enabled: true
                        }

                        MultiEffect {
                            anchors.fill: parent
                            source: mediaSrc
                            maskEnabled: true
                            maskSource: mediaMask
                            maskThresholdMin: 0.5
                            maskSpreadAtMin: 1.0
                        }

                        // Velo oscuro adicional cuando el modo letras está activo
                        Rectangle {
                            anchors.fill: parent
                            radius: dash.theme.radiusCard
                            color: Qt.rgba(0, 0, 0, 0.58)
                            opacity: dash.lyricsMode ? 1.0 : 0.0
                            visible: opacity > 0.01
                            Behavior on opacity { NumberAnimation { duration: 180 } }
                        }

                        // Chip de estado flotante arriba a la izquierda
                        Rectangle {
                            anchors.top: parent.top
                            anchors.left: parent.left
                            anchors.margins: 16
                            width: statusLbl.implicitWidth + 18
                            height: 24
                            radius: 12
                            color: Qt.rgba(0, 0, 0, 0.68)

                            Text {
                                id: statusLbl
                                anchors.centerIn: parent
                                text: dash.lyricsMode
                                    ? (dash.lyricsSynced ? "●  letras sync" : "○  letras")
                                    : (dash.mediaStatus === "Playing"
                                        ? "●  reproduciendo"
                                        : (dash.mediaStatus === "Paused" ? "◐  pausado" : "○  en espera"))
                                color: dash.lyricsMode
                                    ? dash.theme.blue
                                    : (dash.mediaStatus === "Playing" ? dash.theme.teal : dash.theme.muted)
                                font.family: dash.theme.uiFont
                                font.pixelSize: 11
                                font.weight: Font.DemiBold
                                font.letterSpacing: 0.2
                            }
                        }

                        // Botón discreto de letras en esquina superior derecha
                        Rectangle {
                            anchors.top: parent.top
                            anchors.right: parent.right
                            anchors.margins: 14
                            width: 30
                            height: 30
                            radius: 15
                            color: dash.lyricsMode
                                ? dash.theme.blue
                                : (lyrBtnArea.containsMouse ? Qt.rgba(255 / 255, 255 / 255, 255 / 255, 0.22) : Qt.rgba(0, 0, 0, 0.62))

                            Behavior on color { ColorAnimation { duration: 140 } }

                            Text {
                                anchors.centerIn: parent
                                text: "󰲸"
                                color: dash.lyricsMode ? "#000000" : dash.theme.text
                                font.family: dash.theme.iconFont
                                font.pixelSize: 14
                            }

                            MouseArea {
                                id: lyrBtnArea
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    dash.lyricsMode = !dash.lyricsMode
                                    if (dash.lyricsMode) {
                                        dash.fetchLyrics(false)
                                        if (!positionProc.running) positionProc.running = true
                                    }
                                }
                            }
                        }

                        // Vista de letras sincronizadas (3 líneas con foco en la actual)
                        Item {
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.bottom: parent.bottom
                            anchors.topMargin: 50
                            anchors.bottomMargin: 64
                            anchors.leftMargin: 18
                            anchors.rightMargin: 18
                            opacity: dash.lyricsMode ? 1.0 : 0.0
                            visible: opacity > 0.01
                            Behavior on opacity { NumberAnimation { duration: 180 } }

                            MouseArea {
                                anchors.fill: parent
                                acceptedButtons: Qt.NoButton
                                onWheel: wheel => {
                                    const dy = wheel.pixelDelta.y !== 0 ? wheel.pixelDelta.y : wheel.angleDelta.y
                                    const dx = wheel.pixelDelta.x !== 0 ? wheel.pixelDelta.x : wheel.angleDelta.x
                                    if (!dash.lyricsSynced && dash.lyricsLines.length > 0 && dy !== 0 && Math.abs(dy) >= Math.abs(dx)) {
                                        const step = dy > 0 ? -1 : 1
                                        dash.lyricsIndex = Math.max(0, Math.min(dash.lyricsLines.length - 1, dash.lyricsIndex + step))
                                        wheel.accepted = true
                                    } else {
                                        wheel.accepted = false
                                    }
                                }
                            }

                            Text {
                                anchors.centerIn: parent
                                width: parent.width
                                horizontalAlignment: Text.AlignHCenter
                                text: dash.lyricsLoading
                                    ? "Buscando letras…"
                                    : (dash.lyricsError.length > 0 ? dash.lyricsError : "")
                                color: dash.theme.muted
                                font.family: dash.theme.uiFont
                                font.pixelSize: 13
                                font.weight: Font.Normal
                                visible: dash.lyricsLoading || dash.lyricsLines.length === 0
                                wrapMode: Text.WordWrap
                            }

                            Column {
                                anchors.centerIn: parent
                                width: parent.width
                                spacing: 10
                                visible: !dash.lyricsLoading && dash.lyricsLines.length > 0

                                // Línea anterior (atenuada)
                                Text {
                                    width: parent.width
                                    horizontalAlignment: Text.AlignHCenter
                                    text: (dash.lyricsIndex > 0 && dash.lyricsIndex - 1 < dash.lyricsLines.length)
                                        ? dash.lyricsLines[dash.lyricsIndex - 1].text
                                        : ""
                                    color: Qt.rgba(dash.theme.muted.r, dash.theme.muted.g, dash.theme.muted.b, 0.50)
                                    font.family: dash.theme.uiFont
                                    font.pixelSize: 12
                                    font.weight: Font.Normal
                                    elide: Text.ElideRight
                                    maximumLineCount: 1
                                }

                                // Línea actual (destacada en #f7e3c3)
                                Text {
                                    width: parent.width
                                    horizontalAlignment: Text.AlignHCenter
                                    text: (dash.lyricsIndex >= 0 && dash.lyricsIndex < dash.lyricsLines.length)
                                        ? dash.lyricsLines[dash.lyricsIndex].text
                                        : ""
                                    color: dash.theme.text
                                    font.family: dash.theme.uiFont
                                    font.pixelSize: 15
                                    font.weight: Font.DemiBold
                                    font.letterSpacing: 0.1
                                    wrapMode: Text.WordWrap
                                    maximumLineCount: 2
                                    elide: Text.ElideRight
                                }

                                // Línea siguiente (atenuada)
                                Text {
                                    width: parent.width
                                    horizontalAlignment: Text.AlignHCenter
                                    text: (dash.lyricsIndex + 1 < dash.lyricsLines.length)
                                        ? dash.lyricsLines[dash.lyricsIndex + 1].text
                                        : ""
                                    color: Qt.rgba(dash.theme.muted.r, dash.theme.muted.g, dash.theme.muted.b, 0.52)
                                    font.family: dash.theme.uiFont
                                    font.pixelSize: 12
                                    font.weight: Font.Normal
                                    elide: Text.ElideRight
                                    maximumLineCount: 1
                                }
                            }
                        }

                        // Título, artista y controles flotantes sobre el degradado
                        Column {
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.bottom: parent.bottom
                            anchors.margins: 18
                            spacing: 12

                            Column {
                                width: parent.width
                                spacing: 3
                                opacity: dash.lyricsMode ? 0.0 : 1.0
                                visible: opacity > 0.01
                                Behavior on opacity { NumberAnimation { duration: 160 } }

                                Text {
                                    width: parent.width
                                    text: dash.mediaTitle
                                    color: dash.theme.text
                                    font.family: dash.theme.uiFont
                                    font.pixelSize: 17
                                    font.weight: Font.DemiBold
                                    font.letterSpacing: -0.2
                                    wrapMode: Text.WordWrap
                                    maximumLineCount: 2
                                    elide: Text.ElideRight
                                }

                                Text {
                                    width: parent.width
                                    text: dash.mediaArtist.length > 0 ? dash.mediaArtist : "Inicia música o video para controlar"
                                    color: dash.mediaArtist.length > 0 ? dash.theme.lavender : dash.theme.muted
                                    font.family: dash.theme.uiFont
                                    font.pixelSize: 12
                                    font.weight: Font.Normal
                                    elide: Text.ElideRight
                                    maximumLineCount: 1
                                }
                            }

                            Row {
                                spacing: 10

                                Repeater {
                                    model: [
                                        { icon: "󰒮", primary: false, cmd: ["playerctl", "previous"] },
                                        { icon: dash.mediaStatus === "Playing" ? "󰏤" : "󰐊", primary: true, cmd: ["playerctl", "play-pause"] },
                                        { icon: "󰒭", primary: false, cmd: ["playerctl", "next"] }
                                    ]

                                    delegate: Rectangle {
                                        id: mBtn
                                        required property var modelData
                                        width: mBtn.modelData.primary ? 56 : 38
                                        height: 38
                                        radius: 19
                                        color: mBtn.modelData.primary
                                            ? (mArea.containsMouse ? dash.theme.lavender : dash.theme.blue)
                                            : (mArea.containsMouse ? Qt.rgba(255 / 255, 255 / 255, 255 / 255, 0.18) : Qt.rgba(255 / 255, 255 / 255, 255 / 255, 0.10))

                                        Behavior on color { ColorAnimation { duration: 140 } }

                                        Text {
                                            anchors.centerIn: parent
                                            text: mBtn.modelData.icon
                                            color: mBtn.modelData.primary ? "#000000" : dash.theme.text
                                            font.family: dash.theme.iconFont
                                            font.pixelSize: mBtn.modelData.primary ? 18 : 15
                                        }

                                        MouseArea {
                                            id: mArea
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                dash.runDetached(mBtn.modelData.cmd)
                                                mediaRefreshTimer.restart()
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    Timer {
                        id: mediaRefreshTimer
                        interval: 250
                        repeat: false
                        onTriggered: {
                            if (!mediaProc.running) mediaProc.running = true
                        }
                    }

                    // --- Tarjeta minimalista de notificaciones (swaync) ---
                    Rectangle {
                        width: parent.width
                        height: parent.height - 242 - 14
                        radius: dash.theme.radiusCard
                        color: dash.theme.cardBg

                        Column {
                            anchors.fill: parent
                            anchors.margins: 16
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
                                        text: dash.notifDnd ? "󰂛" : "󰂚"
                                        color: dash.notifDnd ? dash.theme.red : (dash.notifCount > 0 ? dash.theme.teal : dash.theme.blue)
                                        font.family: dash.theme.iconFont
                                        font.pixelSize: 16
                                    }

                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: "Notificaciones"
                                        color: dash.theme.text
                                        font.family: dash.theme.uiFont
                                        font.pixelSize: 14
                                        font.weight: Font.DemiBold
                                        font.letterSpacing: 0.1
                                    }
                                }

                                Rectangle {
                                    anchors.right: parent.right
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: Math.max(26, cntTxt.implicitWidth + 12)
                                    height: 22
                                    radius: 11
                                    color: dash.notifCount > 0 ? dash.theme.blue : dash.theme.trackBg

                                    Text {
                                        id: cntTxt
                                        anchors.centerIn: parent
                                        text: String(dash.notifCount)
                                        color: dash.notifCount > 0 ? "#000000" : dash.theme.muted
                                        font.family: dash.theme.iconFont
                                        font.pixelSize: 11
                                        font.weight: Font.DemiBold
                                    }
                                }
                            }

                            Text {
                                width: parent.width
                                text: dash.notifDnd
                                    ? "Modo No Molestar activo"
                                    : (dash.notifCount > 0
                                        ? dash.notifCount + " pendiente(s) en SwayNC"
                                        : "Todo al día")
                                color: dash.notifDnd ? dash.theme.red : dash.theme.muted
                                font.family: dash.theme.uiFont
                                font.pixelSize: 12
                                font.weight: Font.Normal
                                elide: Text.ElideRight
                            }

                            Row {
                                width: parent.width
                                spacing: 8
                                readonly property real pillW: (width - 16) / 3

                                // DND toggle
                                Rectangle {
                                    width: parent.pillW
                                    height: 32
                                    radius: 16
                                    color: dash.notifDnd
                                        ? Qt.rgba(243 / 255, 139 / 255, 168 / 255, dndArea.containsMouse ? 0.34 : 0.24)
                                        : (dndArea.containsMouse ? dash.theme.cardHover : Qt.rgba(255 / 255, 255 / 255, 255 / 255, 0.05))
                                    border.width: dash.notifDnd ? 1 : 0
                                    border.color: dash.theme.red

                                    Text {
                                        anchors.centerIn: parent
                                        text: dash.notifDnd ? "DND ON" : "DND"
                                        color: dash.notifDnd ? dash.theme.red : dash.theme.text
                                        font.family: dash.theme.uiFont
                                        font.pixelSize: 12
                                        font.weight: dash.notifDnd ? Font.DemiBold : Font.Medium
                                    }

                                    MouseArea {
                                        id: dndArea
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            dash.runDetached(["swaync-client", "-d"])
                                            notifRefreshTimer.restart()
                                        }
                                    }
                                }

                                // Abrir panel SwayNC
                                Rectangle {
                                    width: parent.pillW
                                    height: 32
                                    radius: 16
                                    color: openArea.containsMouse
                                        ? dash.theme.blue
                                        : Qt.rgba(255 / 255, 255 / 255, 255 / 255, 0.05)

                                    Behavior on color { ColorAnimation { duration: 140 } }

                                    Text {
                                        anchors.centerIn: parent
                                        text: "Panel"
                                        color: openArea.containsMouse ? "#000000" : dash.theme.text
                                        font.family: dash.theme.uiFont
                                        font.pixelSize: 12
                                        font.weight: Font.Medium
                                    }

                                    MouseArea {
                                        id: openArea
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            dash.open = false
                                            dash.runDetached(["swaync-client", "-t", "-sw"])
                                        }
                                    }
                                }

                                // Limpiar notificaciones
                                Rectangle {
                                    width: parent.pillW
                                    height: 32
                                    radius: 16
                                    color: clrArea.containsMouse
                                        ? Qt.rgba(243 / 255, 139 / 255, 168 / 255, 0.24)
                                        : Qt.rgba(255 / 255, 255 / 255, 255 / 255, 0.05)

                                    Behavior on color { ColorAnimation { duration: 140 } }

                                    Text {
                                        anchors.centerIn: parent
                                        text: "Limpiar"
                                        color: clrArea.containsMouse ? dash.theme.red : dash.theme.muted
                                        font.family: dash.theme.uiFont
                                        font.pixelSize: 12
                                        font.weight: Font.Medium
                                    }

                                    MouseArea {
                                        id: clrArea
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            dash.runDetached(["swaync-client", "-C"])
                                            notifRefreshTimer.restart()
                                        }
                                    }
                                }
                            }
                        }
                    }

                    Timer {
                        id: notifRefreshTimer
                        interval: 250
                        repeat: false
                        onTriggered: {
                            if (!notifCountProc.running) notifCountProc.running = true
                            if (!notifDndProc.running) notifDndProc.running = true
                        }
                    }
                }
                    }

                    // --- Página 2: Enfoque ---
                    FocusPage {
                        id: focusPage
                        width: carouselViewport.width
                        height: carouselViewport.height
                        theme: dash.theme
                        configDir: dash.configDir
                        onEscapeFromInput: panelItem.forceActiveFocus()
                    }

                    // --- Página 3: Sistema ---
                    SystemPage {
                        id: systemPage
                        width: carouselViewport.width
                        height: carouselViewport.height
                        theme: dash.theme
                        configDir: dash.configDir
                        pageActive: dash.open && dash.currentPage === 2
                        onEscapeFromInput: panelItem.forceActiveFocus()
                    }
                }
            }

            // Indicador inferior minimalista de 3 píldoras clickeables
            Rectangle {
                id: pageIndicator
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.bottom: parent.bottom
                anchors.bottomMargin: 13
                width: indRow.implicitWidth + 10
                height: 28
                radius: 14
                color: Qt.rgba(255 / 255, 255 / 255, 255 / 255, 0.05)
                border.width: 1
                border.color: Qt.rgba(255 / 255, 255 / 255, 255 / 255, 0.09)

                Row {
                    id: indRow
                    anchors.centerIn: parent
                    spacing: 4

                    Repeater {
                        model: dash.pageNames

                        delegate: Rectangle {
                            id: pPill
                            required property string modelData
                            required property int index
                            readonly property bool active: dash.currentPage === pPill.index
                            readonly property bool showPomoDot: pPill.index === 1 && focusPage.pomoRunning && !pPill.active

                            width: pPillContent.implicitWidth + 20
                            height: 20
                            radius: 10
                            color: pPill.active
                                ? dash.theme.blue
                                : (pPillArea.containsMouse ? Qt.rgba(255 / 255, 255 / 255, 255 / 255, 0.09) : "transparent")

                            Behavior on color { ColorAnimation { duration: 180; easing.type: Easing.OutCubic } }

                            Row {
                                id: pPillContent
                                anchors.centerIn: parent
                                spacing: 5

                                Rectangle {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 5
                                    height: 5
                                    radius: 3
                                    color: focusPage.pomoAccent
                                    visible: pPill.showPomoDot
                                }

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: pPill.modelData
                                    color: pPill.active
                                        ? "#000000"
                                        : (pPillArea.containsMouse ? dash.theme.text : dash.theme.muted)
                                    font.family: dash.theme.uiFont
                                    font.pixelSize: 11
                                    font.weight: pPill.active ? Font.DemiBold : Font.Medium
                                    font.letterSpacing: 0.2
                                }
                            }

                            MouseArea {
                                id: pPillArea
                                anchors.fill: parent
                                anchors.topMargin: -4
                                anchors.bottomMargin: -4
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: dash.setPage(pPill.index)
                            }
                        }
                    }
                }
            }
        }
    }
}
