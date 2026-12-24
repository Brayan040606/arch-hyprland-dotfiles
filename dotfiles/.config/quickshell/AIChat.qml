// -----------------------------------------------------------------------------
// dotfiles/.config/quickshell/AIChat.qml
// Widget flotante multimodelo de AI Chat estilo macshell (Super + I).
// - PanelWindow transparente con mask: Region { item: panelCard } (click-through fuera).
// - Arrastrable a 60 fps desde el encabezado o áreas vacías; recuerda (x, y).
// - Historial persistente en ~/.local/share/quickshell/ai_history.json.
// - Claves API en ~/.local/share/quickshell/ai_config.json (permisos 0600, fuera de git).
// - Cambio de proveedor/modelo en caliente manteniendo todo el contexto previo.
// - Sección de modelos locales Ollama con semáforo según RAM/VRAM real (ollama-hw.py).
// -----------------------------------------------------------------------------
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland

PanelWindow {
    id: ai
    required property Theme theme
    property bool open: false

    readonly property string configDir: {
        const xdg = Quickshell.env("XDG_CONFIG_HOME")
        const base = (xdg && xdg.length > 0) ? xdg : (Quickshell.env("HOME") + "/.config")
        return base + "/quickshell"
    }
    readonly property string dataDir: {
        const xdg = Quickshell.env("XDG_DATA_HOME")
        const base = (xdg && xdg.length > 0) ? xdg : (Quickshell.env("HOME") + "/.local/share")
        return base + "/quickshell"
    }
    readonly property string runtimeDir: {
        const xdg = Quickshell.env("XDG_RUNTIME_DIR")
        const base = (xdg && xdg.length > 0) ? xdg : "/tmp"
        return base + "/qs-aichat"
    }
    readonly property string backendBin: Quickshell.env("HOME") + "/.local/bin/qs-backend"
    readonly property string historyPath: dataDir + "/ai_history.json"
    readonly property string reqTempPath: runtimeDir + "/req.json"
    readonly property string cfgTempPath: runtimeDir + "/cfg.json"
    readonly property int maxHistorySent: 16
    readonly property int maxStoredMessages: 60
    readonly property int maxDisplayChars: 8000

    // Posición persistente mientras qs siga activo
    readonly property int edgeMargin: 10
    property bool hasCustomPos: false
    property real posX: 0
    property real posY: 64

    // Estado de UI
    property bool settingsView: false
    property bool dropdownOpen: false
    property bool loading: false
    property string errorText: ""
    property int copiedIndex: -1
    property bool saveFlash: false
    property bool showGeminiKey: false
    property bool showOpenRouterKey: false
    property bool historyReady: false
    property bool runtimeReady: false
    property bool configLoaded: false
    property string pendingReqPayload: ""
    property string pendingCfgPayload: ""
    property int requestSeq: 0
    property int activeReqId: 0

    // Claves locales (en memoria únicamente desde ai_config.json, 0600)
    property string geminiKey: ""
    property string openrouterKey: ""

    // Modelo seleccionado
    property string selectedProvider: "gemini"
    property string selectedModel: "gemini-4-hydrogen"

    // Historial compartido entre todos los proveedores: [{role, content, model}]
    property var messages: []

    // Hardware y estado local de Ollama (ollama-hw.py)
    property bool ollamaInstalled: false
    property bool ollamaRunning: false
    property int ramTotalMb: 0
    property int ramAvailMb: 0
    property bool hasGpu: false
    property string gpuName: ""
    property int vramTotalMb: 0
    property int vramFreeMb: 0
    property var ollamaInstalledModels: []
    property var ollamaRecommended: []
    property string pullingModel: ""
    property string pullStatus: ""

    // Catálogo curado + modelos locales instalados en Ollama
    readonly property var baseModels: [
        { provider: "gemini", providerLabel: "Google", id: "gemini-4-hydrogen", label: "Gemini 4 Hydrogen" },
        { provider: "gemini", providerLabel: "Google", id: "gemini-3.8-flash", label: "Gemini 3.8 Flash" },
        { provider: "gemini", providerLabel: "Google", id: "gemini-3.5-flash-lite", label: "Gemini 3.5 Flash-Lite" },
        { provider: "openrouter", providerLabel: "OpenRouter", id: "openrouter/free", label: "Auto Free Router" },
        { provider: "openrouter", providerLabel: "OpenRouter", id: "nvidia/nemotron-3-ultra-550b-a55b:free", label: "Nemotron 3 Ultra :free" },
        { provider: "openrouter", providerLabel: "OpenRouter", id: "google/gemma-4-31b-it:free", label: "Gemma 4 31B :free" },
        { provider: "openrouter", providerLabel: "OpenRouter", id: "nvidia/nemotron-3-nano-omni-30b-a3b-reasoning:free", label: "Nemotron Nano Reasoning :free" }
    ]

    readonly property var allModels: {
        const list = ai.baseModels.slice()
        for (let i = 0; i < ai.ollamaInstalledModels.length; i++) {
            const name = ai.ollamaInstalledModels[i]
            list.push({ provider: "ollama", providerLabel: "Ollama", id: name, label: name })
        }
        return list
    }

    readonly property var activeModelObj: {
        for (let i = 0; i < ai.allModels.length; i++) {
            const m = ai.allModels[i]
            if (m.provider === ai.selectedProvider && m.id === ai.selectedModel) {
                return m
            }
        }
        return {
            provider: ai.selectedProvider,
            providerLabel: ai.selectedProvider === "ollama" ? "Ollama" : (ai.selectedProvider === "openrouter" ? "OpenRouter" : "Google"),
            id: ai.selectedModel,
            label: ai.selectedModel
        }
    }

    readonly property bool activeProviderReady: {
        if (ai.selectedProvider === "gemini") return ai.geminiKey.length > 0
        if (ai.selectedProvider === "openrouter") return ai.openrouterKey.length > 0
        if (ai.selectedProvider === "ollama") return ai.ollamaRunning
        return false
    }

    readonly property bool typingInInput: msgInput.activeFocus || geminiKeyInput.activeFocus || openrouterKeyInput.activeFocus

    visible: ai.open || closeAnim.running || panelCard.opacity > 0.005
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }

    WlrLayershell.namespace: "qs-aichat"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: ai.open ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None

    // Solo la tarjeta recibe eventos; el resto de la pantalla es 100% click-through
    mask: Region {
        item: panelCard
    }

    function clampX(val) {
        const maxX = Math.max(ai.edgeMargin, ai.width - panelCard.width - ai.edgeMargin)
        return Math.max(ai.edgeMargin, Math.min(maxX, val))
    }

    function clampY(val) {
        const maxY = Math.max(ai.edgeMargin, ai.height - panelCard.height - ai.edgeMargin)
        return Math.max(ai.edgeMargin, Math.min(maxY, val))
    }

    function ensureInitialPos() {
        if (!ai.hasCustomPos) {
            ai.posX = ai.clampX(ai.width - panelCard.width - 20)
            ai.posY = ai.clampY((ai.height - panelCard.height) / 2)
        } else {
            ai.posX = ai.clampX(ai.posX)
            ai.posY = ai.clampY(ai.posY)
        }
    }

    function formatGb(mb) {
        return (mb / 1024.0).toFixed(1) + "G"
    }

    function clearInputFocus(): void {
        msgInput.focus = false
        geminiKeyInput.focus = false
        openrouterKeyInput.focus = false
    }

    function clampContent(txt): string {
        const s = String(txt || "")
        if (s.length > ai.maxDisplayChars) {
            return s.slice(0, ai.maxDisplayChars) + "\n… [texto truncado para proteger memoria]"
        }
        return s
    }

    function saveHistory(): void {
        if (!ai.historyReady) return
        // Solo persiste turnos reales user/assistant (sin errores) y acotado a maxStoredMessages
        const clean = ai.messages
            .filter(m => m && (m.role === "user" || m.role === "assistant"))
            .slice(-ai.maxStoredMessages)
        historyFile.setText(JSON.stringify(clean, null, 2))
    }

    function pushErrorBubble(message): void {
        const txt = ai.clampContent(message || "No se pudo obtener respuesta.").trim()
        const next = ai.messages.slice(-ai.maxStoredMessages + 1)
        next.push({
            role: "error",
            content: txt,
            model: ai.selectedModel
        })
        ai.messages = next
        ai.errorText = txt
        scrollBottomTimer.restart()
    }

    function cleanupTemp(path): void {
        cleanupProc.command = ["rm", "-f", path]
        cleanupProc.running = true
    }

    function cancelRequest(errorMsg): void {
        loadingWatchdog.stop()
        fallbackErrTimer.stop()
        chatProc.cancelled = true
        chatProc.gotResult = true
        ai.loading = false
        if (chatProc.running) {
            chatProc.running = false
        }
        ai.cleanupTemp(ai.reqTempPath)
        if (errorMsg && errorMsg.length > 0) {
            ai.pushErrorBubble(errorMsg)
        }
    }

    function writeConfigPayload(payloadObj): void {
        const payload = JSON.stringify(payloadObj) + "\n"
        if (!ai.runtimeReady) {
            ai.pendingCfgPayload = payload
            return
        }
        cfgTempFile.path = ai.cfgTempPath
        cfgTempFile.setText(payload)
    }

    function saveConfig(): void {
        ai.geminiKey = geminiKeyInput.text.trim()
        ai.openrouterKey = openrouterKeyInput.text.trim()
        ai.writeConfigPayload({
            geminiKey: ai.geminiKey,
            openrouterKey: ai.openrouterKey,
            selectedProvider: ai.selectedProvider,
            selectedModel: ai.selectedModel
        })
    }

    function selectModel(provider, modelId): void {
        ai.selectedProvider = provider
        ai.selectedModel = modelId
        ai.dropdownOpen = false
        ai.errorText = ""
        if (ai.configLoaded) {
            ai.writeConfigPayload({
                geminiKey: ai.geminiKey,
                openrouterKey: ai.openrouterKey,
                selectedProvider: ai.selectedProvider,
                selectedModel: ai.selectedModel
            })
        }
        panelCard.forceActiveFocus()
    }

    function newChat(): void {
        ai.messages = []
        ai.errorText = ""
        ai.saveHistory()
        if (!ai.settingsView) {
            msgInput.forceActiveFocus()
        }
    }

    function refreshHardware(): void {
        if (!hwProc.running) hwProc.running = true
    }

    function copyText(text, idx): void {
        ai.copiedIndex = idx
        copyProc.command = ["bash", "-c", "printf '%s' \"$1\" | wl-copy", "_", text]
        copyProc.running = true
        copiedTimer.restart()
    }

    function sendMessage(): void {
        if (ai.loading) return
        const text = ai.clampContent(msgInput.text.trim())
        if (text.length === 0) return

        ai.errorText = ""
        const next = ai.messages.slice(-ai.maxStoredMessages + 1)
        next.push({ role: "user", content: text, model: "" })
        ai.messages = next
        msgInput.text = ""
        ai.saveHistory()
        scrollBottomTimer.restart()

        // Limita el historial enviado a los últimos 16 mensajes válidos
        const trimmedHistory = ai.messages
            .filter(m => m && (m.role === "user" || m.role === "assistant"))
            .slice(-ai.maxHistorySent)
            .map(m => ({ role: m.role, content: String(m.content || "") }))

        const reqPayload = JSON.stringify({
            provider: ai.selectedProvider,
            model: ai.selectedModel,
            history: trimmedHistory
        }) + "\n"

        ai.requestSeq += 1
        ai.activeReqId = ai.requestSeq
        fallbackErrTimer.stop()
        chatProc.cancelled = false
        chatProc.gotResult = false
        chatProc.lastExitCode = 0
        chatProc.reqId = ai.activeReqId
        ai.loading = true
        loadingWatchdog.restart()
        if (!ai.runtimeReady) {
            ai.pendingReqPayload = reqPayload
            return
        }
        reqTempFile.path = ai.reqTempPath
        reqTempFile.setText(reqPayload)
    }

    function startOllamaPull(modelName): void {
        if (!ai.ollamaRunning || ai.pullingModel.length > 0) return
        ai.pullingModel = modelName
        ai.pullStatus = "Iniciando descarga…"
        pullProc.command = ["ollama", "pull", modelName]
        pullProc.running = true
    }

    function semaphoreColor(status) {
        if (status === "green") return ai.theme.teal
        if (status === "orange") return ai.theme.amber
        return ai.theme.red
    }

    onOpenChanged: {
        if (ai.open) {
            closeAnim.stop()
            ai.dropdownOpen = false
            // Si ai.loading quedó colgado sin proceso activo, limpia estado al abrir
            if (ai.loading && !chatProc.running && !loadingWatchdog.running) {
                ai.loading = false
            }
            ai.ensureInitialPos()
            if (ai.settingsView) {
                panelCard.forceActiveFocus()
            } else {
                msgInput.forceActiveFocus()
                scrollBottomTimer.restart()
            }
            openAnim.restart()
            // Difiere el sondeo de hardware/Ollama hasta después de la animación de entrada
            openHwTimer.interval = ai.settingsView ? 16 : 160
            openHwTimer.restart()
        } else {
            openHwTimer.stop()
            ai.dropdownOpen = false
            ai.clearInputFocus()
            openAnim.stop()
            closeAnim.restart()
        }
    }

    Timer {
        id: openHwTimer
        interval: 160
        repeat: false
        onTriggered: {
            if (ai.open) ai.refreshHardware()
        }
    }

    onWidthChanged: if (ai.open) ai.ensureInitialPos()
    onHeightChanged: if (ai.open) ai.ensureInitialPos()

    // --- Animaciones suaves (135ms/120ms OutCubic) ----------------------------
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

    // --- Inicialización de historial y directorio runtime 0700 ---------------
    Process {
        id: mkdirProc
        running: true
        command: [
            "bash", "-c",
            "mkdir -p \"$1\" && { [ -f \"$2\" ] || printf '[]\\n' > \"$2\"; } && mkdir -m 700 -p \"$3\" && chmod 700 \"$3\" && rm -f \"$4\" \"$5\"",
            "_", ai.dataDir, ai.historyPath, ai.runtimeDir, ai.reqTempPath, ai.cfgTempPath
        ]
        onExited: {
            ai.historyReady = true
            ai.runtimeReady = true
            historyFile.reload()
            if (ai.pendingCfgPayload.length > 0) {
                const p = ai.pendingCfgPayload
                ai.pendingCfgPayload = ""
                cfgTempFile.path = ai.cfgTempPath
                cfgTempFile.setText(p)
            }
            if (ai.pendingReqPayload.length > 0 && ai.loading && !chatProc.cancelled) {
                const r = ai.pendingReqPayload
                ai.pendingReqPayload = ""
                reqTempFile.path = ai.reqTempPath
                reqTempFile.setText(r)
            }
        }
    }

    Process { id: cleanupProc }

    FileView {
        id: historyFile
        path: ai.historyReady ? ai.historyPath : ""
        atomicWrites: true
        blockLoading: false

        onLoaded: {
            const raw = historyFile.text().trim()
            if (raw.length > 0) {
                try {
                    const parsed = JSON.parse(raw)
                    if (Array.isArray(parsed)) {
                        const safe = parsed
                            .filter(m => m && (m.role === "user" || m.role === "assistant"))
                            .slice(-ai.maxStoredMessages)
                            .map(m => ({
                                role: String(m.role),
                                content: ai.clampContent(m.content),
                                model: String(m.model || "")
                            }))
                        ai.messages = safe
                        if (ai.open) scrollBottomTimer.restart()
                    }
                } catch (e) {
                    ai.messages = []
                }
            }
        }
    }

    // Archivos temporales 0600 en XDG_RUNTIME_DIR/qs-aichat (sin pipe por stdin)
    FileView {
        id: reqTempFile
        path: ""
        watchChanges: false
        atomicWrites: true
        blockLoading: false
        onSaved: {
            if (!ai.loading || chatProc.cancelled) {
                ai.cleanupTemp(ai.reqTempPath)
                return
            }
            chatProc.command = [ai.backendBin, "ai-chat", ai.reqTempPath]
            chatProc.running = true
        }
    }

    FileView {
        id: cfgTempFile
        path: ""
        watchChanges: false
        atomicWrites: true
        blockLoading: false
        onSaved: {
            saveCfgProc.command = [ai.backendBin, "ai-chat", "--save-config", ai.cfgTempPath]
            saveCfgProc.running = true
        }
    }

    // --- Carga / guardado seguro (0600) de ai_config.json --------------------
    Process {
        id: loadCfgProc
        running: true
        command: [ai.backendBin, "ai-chat", "--load-config"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const c = JSON.parse(this.text.trim())
                    ai.geminiKey = c.geminiKey || ""
                    ai.openrouterKey = c.openrouterKey || ""
                    geminiKeyInput.text = ai.geminiKey
                    openrouterKeyInput.text = ai.openrouterKey
                    if (c.selectedProvider) ai.selectedProvider = c.selectedProvider
                    if (c.selectedModel) ai.selectedModel = c.selectedModel
                } catch (e) {}
                ai.configLoaded = true
            }
        }
    }

    Process {
        id: saveCfgProc
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const r = JSON.parse(this.text.trim())
                    if (r.ok && ai.settingsView) {
                        ai.saveFlash = true
                        saveFlashTimer.restart()
                    }
                } catch (e) {}
            }
        }
        onExited: ai.cleanupTemp(ai.cfgTempPath)
    }

    // --- Watchdog 35 s + Backend AI Chat vía archivo temporal 0600 -----------
    Timer {
        id: loadingWatchdog
        interval: 35000
        repeat: false
        running: ai.loading
        onTriggered: {
            if (ai.loading) {
                ai.cancelRequest("Tiempo de espera agotado (35 s)")
            }
        }
    }

    Timer {
        id: fallbackErrTimer
        interval: 150
        repeat: false
        onTriggered: {
            if (!chatProc.cancelled && !chatProc.gotResult && chatProc.reqId === ai.activeReqId) {
                chatProc.gotResult = true
                const errOut = chatStderr.text.trim()
                ai.pushErrorBubble(errOut.length > 0
                    ? errOut
                    : "El backend ai-chat.py terminó sin respuesta (código " + chatProc.lastExitCode + ").")
            }
        }
    }

    Process {
        id: chatProc
        property bool cancelled: false
        property bool gotResult: false
        property int lastExitCode: 0
        property int reqId: 0
        stdout: StdioCollector {
            id: chatStdout
            onStreamFinished: {
                if (chatProc.cancelled || chatProc.reqId !== ai.activeReqId) return
                const raw = this.text.trim()
                loadingWatchdog.stop()
                ai.loading = false
                if (raw.length === 0) {
                    return
                }
                chatProc.gotResult = true
                fallbackErrTimer.stop()
                try {
                    const res = JSON.parse(raw)
                    if (res.ok && res.reply) {
                        const next = ai.messages.slice(-ai.maxStoredMessages + 1)
                        next.push({
                            role: "assistant",
                            content: ai.clampContent(res.reply),
                            model: ai.selectedModel
                        })
                        ai.messages = next
                        ai.saveHistory()
                        scrollBottomTimer.restart()
                    } else {
                        ai.pushErrorBubble(res.error || "No se pudo obtener respuesta.")
                    }
                } catch (e) {
                    ai.pushErrorBubble("Respuesta inválida del backend de IA.")
                }
            }
        }
        stderr: StdioCollector {
            id: chatStderr
        }
        onExited: exitCode => {
            // Siempre apaga la carga y limpia el archivo temporal
            loadingWatchdog.stop()
            chatProc.lastExitCode = exitCode
            ai.loading = false
            ai.cleanupTemp(ai.reqTempPath)
            if (!chatProc.cancelled && !chatProc.gotResult && chatProc.reqId === ai.activeReqId) {
                fallbackErrTimer.restart()
            }
        }
    }

    // --- Hardware & estado de Ollama -----------------------------------------
    Process {
        id: hwProc
        command: [ai.backendBin, "ollama-hw"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const d = JSON.parse(this.text.trim())
                    ai.ollamaInstalled = !!d.ollamaInstalled
                    ai.ollamaRunning = !!d.ollamaRunning
                    ai.ramTotalMb = d.ramTotalMb ?? 0
                    ai.ramAvailMb = d.ramAvailMb ?? 0
                    ai.hasGpu = !!d.hasGpu
                    ai.gpuName = d.gpuName || ""
                    ai.vramTotalMb = d.vramTotalMb ?? 0
                    ai.vramFreeMb = d.vramFreeMb ?? 0
                    ai.ollamaInstalledModels = d.installed || []
                    ai.ollamaRecommended = d.recommended || []
                } catch (e) {}
            }
        }
    }

    // --- Descarga de modelos Ollama (ollama pull) ----------------------------
    Process {
        id: pullProc
        stdout: SplitParser {
            onRead: line => {
                const t = line.trim()
                if (t.length > 0) ai.pullStatus = t.slice(-46)
            }
        }
        stderr: SplitParser {
            onRead: line => {
                const t = line.trim()
                if (t.length > 0) ai.pullStatus = t.slice(-46)
            }
        }
        onExited: exitCode => {
            if (exitCode === 0) {
                ai.pullStatus = "Descarga completada"
            } else {
                ai.pullStatus = "Error al descargar (código " + exitCode + ")"
            }
            ai.pullingModel = ""
            ai.refreshHardware()
        }
    }

    Process { id: copyProc }

    Timer {
        id: copiedTimer
        interval: 1400
        repeat: false
        onTriggered: ai.copiedIndex = -1
    }

    Timer {
        id: saveFlashTimer
        interval: 1800
        repeat: false
        onTriggered: ai.saveFlash = false
    }

    Timer {
        id: scrollBottomTimer
        interval: 40
        repeat: false
        onTriggered: {
            if (msgList.count > 0) {
                msgList.positionViewAtEnd()
            }
        }
    }

    Timer {
        id: dotAnimTimer
        interval: 420
        running: ai.open && ai.loading && !ai.settingsView
        repeat: true
        property int phase: 0
        onTriggered: phase = (phase + 1) % 3
    }

    // --- Tarjeta flotante arrastrable (440x540, sin halo gris) ---------------
    Rectangle {
        id: panelCard
        x: ai.posX
        y: ai.posY
        width: 440
        height: 540
        radius: ai.theme.radiusOuter
        color: ai.theme.panelBg
        border.width: 1
        border.color: ai.theme.borderHover
        opacity: 0.0
        scale: 0.975
        transformOrigin: Item.Center
        focus: true

        Keys.onEscapePressed: {
            if (ai.dropdownOpen) {
                ai.dropdownOpen = false
            } else if (ai.typingInInput) {
                ai.clearInputFocus()
                panelCard.forceActiveFocus()
            } else {
                ai.open = false
            }
        }

        // Reflejo especular sutil superior
        Rectangle {
            anchors.fill: parent
            radius: ai.theme.radiusOuter
            color: "transparent"
            gradient: Gradient {
                GradientStop { position: 0.0; color: ai.theme.sheenTop }
                GradientStop { position: 0.20; color: ai.theme.sheenZero }
            }
        }

        // Arrastre fluido 60 fps desde el encabezado o áreas vacías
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
                if (ai.typingInInput) ai.clearInputFocus()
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
                ai.posX = ai.clampX(startCardX + (pt.x - pressGlobalX))
                ai.posY = ai.clampY(startCardY + (pt.y - pressGlobalY))
                ai.hasCustomPos = true
            }
        }

        // Asa minimalista estilo macOS
        Rectangle {
            anchors.top: parent.top
            anchors.topMargin: 8
            anchors.horizontalCenter: parent.horizontalCenter
            width: 36
            height: 3
            radius: 2
            color: Qt.rgba(255 / 255, 255 / 255, 255 / 255, 0.20)
        }

        // =====================================================================
        // ENCABEZADO: Selector de modelo + New chat + Ajustes + Cerrar
        // =====================================================================
        Item {
            id: headerBar
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.topMargin: 18
            anchors.leftMargin: 16
            anchors.rightMargin: 16
            height: 36
            z: 60

            // Píldora selectora de modelo desplegable
            Rectangle {
                id: modelPill
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                width: Math.min(266, modelPillRow.implicitWidth + 22)
                height: 34
                radius: 17
                color: ai.dropdownOpen
                    ? Qt.rgba(220 / 255, 228 / 255, 240 / 255, 0.14)
                    : (mpArea.containsMouse ? ai.theme.cardHover : ai.theme.cardBg)
                border.width: 1
                border.color: ai.dropdownOpen
                    ? ai.theme.borderActive
                    : (mpArea.containsMouse ? ai.theme.borderHover : ai.theme.borderSubtle)

                Behavior on color { ColorAnimation { duration: 150 } }
                Behavior on border.color { ColorAnimation { duration: 150 } }

                Row {
                    id: modelPillRow
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.left: parent.left
                    anchors.leftMargin: 11
                    spacing: 7

                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 7
                        height: 7
                        radius: 4
                        color: ai.activeProviderReady ? ai.theme.teal : ai.theme.amber
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        width: Math.min(148, implicitWidth)
                        text: ai.activeModelObj.label
                        color: ai.theme.text
                        font.family: ai.theme.uiFont
                        font.pixelSize: 12
                        font.weight: Font.DemiBold
                        elide: Text.ElideRight
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: ai.activeModelObj.providerLabel
                        color: ai.theme.muted
                        font.family: ai.theme.uiFont
                        font.pixelSize: 10
                        font.weight: Font.Medium
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: ai.dropdownOpen ? "󰅃" : "󰅀"
                        color: ai.theme.muted
                        font.family: ai.theme.iconFont
                        font.pixelSize: 12
                    }
                }

                MouseArea {
                    id: mpArea
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: ai.dropdownOpen = !ai.dropdownOpen
                }
            }

            // Botones derechos: New chat, Ajustes, Cerrar
            Row {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: 6

                // New chat
                Rectangle {
                    width: 30
                    height: 30
                    radius: 15
                    color: ncArea.containsMouse ? ai.theme.cardHover : ai.theme.cardBg

                    Text {
                        anchors.centerIn: parent
                        text: "󰐕"
                        color: ncArea.containsMouse ? ai.theme.teal : ai.theme.text
                        font.family: ai.theme.iconFont
                        font.pixelSize: 15
                    }

                    MouseArea {
                        id: ncArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            ai.dropdownOpen = false
                            ai.settingsView = false
                            ai.newChat()
                        }
                    }
                }

                // Ajustes
                Rectangle {
                    width: 30
                    height: 30
                    radius: 15
                    color: ai.settingsView
                        ? ai.theme.blue
                        : (stArea.containsMouse ? ai.theme.cardHover : ai.theme.cardBg)

                    Text {
                        anchors.centerIn: parent
                        text: "󰒓"
                        color: ai.settingsView ? "#000000" : (stArea.containsMouse ? ai.theme.lavender : ai.theme.text)
                        font.family: ai.theme.iconFont
                        font.pixelSize: 15
                    }

                    MouseArea {
                        id: stArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            ai.dropdownOpen = false
                            ai.settingsView = !ai.settingsView
                            if (ai.settingsView) {
                                ai.refreshHardware()
                                panelCard.forceActiveFocus()
                            } else {
                                msgInput.forceActiveFocus()
                            }
                        }
                    }
                }

                // Cerrar
                Rectangle {
                    width: 26
                    height: 30
                    radius: 13
                    color: clArea.containsMouse ? ai.theme.cardHover : "transparent"

                    Text {
                        anchors.centerIn: parent
                        text: "󰅖"
                        color: clArea.containsMouse ? ai.theme.text : ai.theme.muted
                        font.family: ai.theme.iconFont
                        font.pixelSize: 12
                    }

                    MouseArea {
                        id: clArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: ai.open = false
                    }
                }
            }
        }

        // =====================================================================
        // VISTA DE CHAT
        // =====================================================================
        Item {
            id: chatContainer
            anchors.top: headerBar.bottom
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.topMargin: 12
            anchors.leftMargin: 14
            anchors.rightMargin: 14
            anchors.bottomMargin: 14
            visible: !ai.settingsView

            // Estado vacío
            Column {
                anchors.centerIn: parent
                anchors.verticalCenterOffset: -36
                width: parent.width - 40
                spacing: 8
                visible: ai.messages.length === 0 && !ai.loading

                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: "󰚩"
                    color: Qt.rgba(215 / 255, 225 / 255, 240 / 255, 0.42)
                    font.family: ai.theme.iconFont
                    font.pixelSize: 38
                }

                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: "Conversa con cualquier modelo"
                    color: ai.theme.text
                    font.family: ai.theme.uiFont
                    font.pixelSize: 14
                    font.weight: Font.DemiBold
                }

                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.WordWrap
                    text: "Cambia de proveedor en el selector superior sin perder el contexto. Configura claves o Ollama en Ajustes."
                    color: ai.theme.muted
                    font.family: ai.theme.uiFont
                    font.pixelSize: 11
                }
            }

            // Lista de mensajes
            ListView {
                id: msgList
                anchors.top: parent.top
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: bottomArea.top
                anchors.bottomMargin: 10
                clip: true
                spacing: 10
                cacheBuffer: 640
                model: ai.messages
                boundsBehavior: Flickable.StopAtBounds

                delegate: Item {
                    id: msgItem
                    required property var modelData
                    required property int index
                    readonly property bool isUser: msgItem.modelData.role === "user"
                    readonly property bool isError: msgItem.modelData.role === "error"
                    width: msgList.width
                    height: bubbleRect.height

                    // Medidor acotado sin wrap para evitar binding loop con TextEdit.contentWidth
                    Text {
                        id: measureTxt
                        visible: false
                        text: ai.clampContent(msgItem.modelData.content)
                        font.family: ai.theme.uiFont
                        font.pixelSize: 13
                    }

                    Rectangle {
                        id: bubbleRect
                        width: msgItem.isUser
                            ? Math.min(msgList.width * 0.80, Math.max(54, measureTxt.implicitWidth + 24))
                            : Math.min(msgList.width * 0.86, Math.max(150, Math.max(aiHeaderRow.implicitWidth, measureTxt.implicitWidth) + 24))
                        height: bubbleCol.implicitHeight + 18
                        radius: ai.theme.radiusCard
                        anchors.right: msgItem.isUser ? parent.right : undefined
                        anchors.left: msgItem.isUser ? undefined : parent.left
                        color: msgItem.isUser
                            ? ai.theme.accent
                            : (msgItem.isError
                                ? Qt.rgba(224 / 255, 108 / 255, 117 / 255, 0.14)
                                : ai.theme.cardBg)
                        border.width: msgItem.isUser ? 0 : 1
                        border.color: msgItem.isError
                            ? Qt.rgba(224 / 255, 108 / 255, 117 / 255, 0.42)
                            : ai.theme.borderSubtle

                        Column {
                            id: bubbleCol
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.leftMargin: 12
                            anchors.rightMargin: 12
                            anchors.topMargin: 9
                            spacing: 5

                            // Etiqueta de modelo / error + botón copiar (respuestas IA y errores)
                            Item {
                                id: aiHeaderRow
                                width: parent.width
                                height: 16
                                visible: !msgItem.isUser
                                readonly property real implicitWidth: modelTag.implicitWidth + (msgItem.isError ? 46 : 30)

                                Row {
                                    id: modelTagRow
                                    anchors.left: parent.left
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: parent.width - 28
                                    spacing: 5

                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: "󰀦"
                                        color: ai.theme.red
                                        font.family: ai.theme.iconFont
                                        font.pixelSize: 11
                                        visible: msgItem.isError
                                    }

                                    Text {
                                        id: modelTag
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: msgItem.isError ? Math.max(20, parent.width - 16) : parent.width
                                        text: msgItem.isError
                                            ? ("Error · " + (msgItem.modelData.model || "IA"))
                                            : (msgItem.modelData.model || "IA")
                                        color: msgItem.isError ? ai.theme.red : ai.theme.muted
                                        font.family: ai.theme.uiFont
                                        font.pixelSize: 10
                                        font.weight: Font.Medium
                                        elide: Text.ElideRight
                                    }
                                }

                                Rectangle {
                                    anchors.right: parent.right
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 22
                                    height: 18
                                    radius: 9
                                    color: cpArea.containsMouse ? ai.theme.cardHover : "transparent"

                                    Text {
                                        anchors.centerIn: parent
                                        text: ai.copiedIndex === msgItem.index ? "󰄬" : "󰆏"
                                        color: ai.copiedIndex === msgItem.index
                                            ? ai.theme.teal
                                            : (cpArea.containsMouse ? ai.theme.text : ai.theme.muted)
                                        font.family: ai.theme.iconFont
                                        font.pixelSize: 11
                                    }

                                    MouseArea {
                                        id: cpArea
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: ai.copyText(msgItem.modelData.content || "", msgItem.index)
                                    }
                                }
                            }

                            TextEdit {
                                id: bubbleText
                                width: parent.width
                                readOnly: true
                                selectByMouse: true
                                wrapMode: TextEdit.Wrap
                                text: ai.clampContent(msgItem.modelData.content)
                                color: msgItem.isUser
                                    ? ai.theme.accentText
                                    : (msgItem.isError ? ai.theme.red : ai.theme.text)
                                selectionColor: msgItem.isUser
                                    ? Qt.rgba(0, 0, 0, 0.22)
                                    : Qt.rgba(220 / 255, 228 / 255, 240 / 255, 0.28)
                                selectedTextColor: msgItem.isUser ? ai.theme.accentText : ai.theme.text
                                font.family: ai.theme.uiFont
                                font.pixelSize: 13
                            }
                        }
                    }
                }
            }

            // Bloque inferior: indicador de carga + caja de texto + botón enviar
            Column {
                id: bottomArea
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                spacing: 8

                // Indicador de carga ("Pensando…")
                Rectangle {
                    visible: ai.loading
                    width: thinkRow.implicitWidth + 20
                    height: 28
                    radius: 14
                    color: ai.theme.cardBg
                    border.width: 1
                    border.color: ai.theme.borderSubtle

                    Row {
                        id: thinkRow
                        anchors.centerIn: parent
                        spacing: 5

                        Repeater {
                            model: 3
                            delegate: Rectangle {
                                required property int index
                                anchors.verticalCenter: parent.verticalCenter
                                width: 5
                                height: 5
                                radius: 3
                                color: ai.theme.blue
                                opacity: dotAnimTimer.phase === index ? 1.0 : 0.28
                            }
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: ai.activeModelObj.label
                            color: ai.theme.muted
                            font.family: ai.theme.uiFont
                            font.pixelSize: 11
                        }
                    }
                }

                // Caja multilínea (Enter envía, Shift+Enter salto de línea) + botón Enviar
                Row {
                    width: parent.width
                    spacing: 8

                    Rectangle {
                        id: composerBox
                        width: parent.width - 46
                        height: composerFlick.height + 20
                        radius: ai.theme.radiusCard
                        color: Qt.rgba(6 / 255, 8 / 255, 12 / 255, 0.54)
                        border.width: 1
                        border.color: msgInput.activeFocus
                            ? ai.theme.borderActive
                            : ai.theme.borderSubtle

                        Behavior on border.color { ColorAnimation { duration: 150 } }

                        Flickable {
                            id: composerFlick
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.leftMargin: 14
                            anchors.rightMargin: 14
                            anchors.topMargin: 10
                            height: Math.max(22, Math.min(92, msgInput.contentHeight))
                            clip: true
                            contentWidth: width
                            contentHeight: Math.max(22, msgInput.contentHeight)
                            flickableDirection: Flickable.VerticalFlick

                            TextEdit {
                                id: msgInput
                                width: composerFlick.width
                                height: Math.max(22, contentHeight)
                                color: ai.theme.text
                                selectionColor: Qt.rgba(220 / 255, 228 / 255, 240 / 255, 0.28)
                                selectedTextColor: ai.theme.text
                                font.family: ai.theme.uiFont
                                font.pixelSize: 13
                                wrapMode: TextEdit.Wrap
                                selectByMouse: true

                                Keys.onPressed: event => {
                                    if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                                        if (!(event.modifiers & Qt.ShiftModifier)) {
                                            event.accepted = true
                                            ai.sendMessage()
                                        }
                                    }
                                }
                                Keys.onEscapePressed: event => {
                                    if (ai.dropdownOpen) {
                                        ai.dropdownOpen = false
                                    } else {
                                        msgInput.focus = false
                                        panelCard.forceActiveFocus()
                                    }
                                    event.accepted = true
                                }

                                Text {
                                    anchors.top: parent.top
                                    anchors.left: parent.left
                                    text: "Escribe un mensaje… (Enter envía)"
                                    color: Qt.rgba(ai.theme.muted.r, ai.theme.muted.g, ai.theme.muted.b, 0.56)
                                    font.family: ai.theme.uiFont
                                    font.pixelSize: 12
                                    visible: msgInput.text.length === 0
                                }
                            }
                        }
                    }

                    // Botón enviar / cancelar petición (sin RotationAnimation infinita)
                    Rectangle {
                        anchors.bottom: parent.bottom
                        anchors.bottomMargin: 2
                        width: 38
                        height: 38
                        radius: 19
                        readonly property bool canSend: !ai.loading && msgInput.text.trim().length > 0
                        color: ai.loading
                            ? Qt.rgba(243 / 255, 139 / 255, 168 / 255, sndArea.containsMouse ? 0.36 : 0.24)
                            : (canSend ? (sndArea.containsMouse ? ai.theme.lavender : ai.theme.blue) : ai.theme.cardBg)
                        border.width: ai.loading ? 1 : 0
                        border.color: ai.theme.red

                        Behavior on color { ColorAnimation { duration: 140 } }

                        Text {
                            anchors.centerIn: parent
                            text: ai.loading ? "󰓛" : "󰒊"
                            color: ai.loading
                                ? ai.theme.red
                                : (parent.canSend ? "#000000" : ai.theme.muted)
                            font.family: ai.theme.iconFont
                            font.pixelSize: 15
                        }

                        MouseArea {
                            id: sndArea
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: (ai.loading || parent.canSend) ? Qt.PointingHandCursor : Qt.ArrowCursor
                            onClicked: {
                                if (ai.loading) {
                                    ai.cancelRequest("Petición cancelada.")
                                } else {
                                    ai.sendMessage()
                                }
                            }
                        }
                    }
                }
            }
        }

        // =====================================================================
        // VISTA DE AJUSTES (Claves API 0600 + Modelos locales Ollama)
        // =====================================================================
        Flickable {
            id: settingsFlick
            anchors.top: headerBar.bottom
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.topMargin: 12
            anchors.leftMargin: 14
            anchors.rightMargin: 14
            anchors.bottomMargin: 14
            clip: true
            contentWidth: width
            contentHeight: settingsCol.implicitHeight + 6
            boundsBehavior: Flickable.StopAtBounds
            visible: ai.settingsView

            Column {
                id: settingsCol
                width: settingsFlick.width
                spacing: 12

                // --- Tarjeta 1: Claves API ---
                Rectangle {
                    width: parent.width
                    height: keysCol.implicitHeight + 28
                    radius: ai.theme.radiusCard
                    color: ai.theme.cardBg
                    border.width: 1
                    border.color: ai.theme.borderSubtle

                    Column {
                        id: keysCol
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.margins: 14
                        spacing: 10

                        Row {
                            spacing: 7
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "󰌋"
                                color: ai.theme.blue
                                font.family: ai.theme.iconFont
                                font.pixelSize: 15
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "Claves API (locales · 0600)"
                                color: ai.theme.text
                                font.family: ai.theme.uiFont
                                font.pixelSize: 13
                                font.weight: Font.DemiBold
                            }
                        }

                        // Google AI Studio
                        Column {
                            width: parent.width
                            spacing: 4

                            Text {
                                text: "Google AI Studio (aistudio.google.com)"
                                color: ai.theme.muted
                                font.family: ai.theme.uiFont
                                font.pixelSize: 11
                            }

                            Rectangle {
                                width: parent.width
                                height: 34
                                radius: 11
                                color: Qt.rgba(0, 0, 0, 0.36)
                                border.width: 1
                                border.color: geminiKeyInput.activeFocus
                                    ? ai.theme.borderActive
                                    : ai.theme.borderSubtle

                                TextInput {
                                    id: geminiKeyInput
                                    anchors.fill: parent
                                    anchors.leftMargin: 10
                                    anchors.rightMargin: 32
                                    verticalAlignment: Text.AlignVCenter
                                    echoMode: ai.showGeminiKey ? TextInput.Normal : TextInput.Password
                                    passwordCharacter: "•"
                                    color: ai.theme.text
                                    selectionColor: Qt.rgba(220 / 255, 228 / 255, 240 / 255, 0.28)
                                    selectedTextColor: ai.theme.text
                                    font.family: ai.theme.iconFont
                                    font.pixelSize: 11
                                    clip: true

                                    Keys.onEscapePressed: event => {
                                        geminiKeyInput.focus = false
                                        panelCard.forceActiveFocus()
                                        event.accepted = true
                                    }

                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: "AIza…"
                                        color: Qt.rgba(ai.theme.muted.r, ai.theme.muted.g, ai.theme.muted.b, 0.45)
                                        font.family: ai.theme.iconFont
                                        font.pixelSize: 11
                                        visible: geminiKeyInput.text.length === 0
                                    }
                                }

                                Text {
                                    anchors.right: parent.right
                                    anchors.rightMargin: 10
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: ai.showGeminiKey ? "󰈉" : "󰈈"
                                    color: ai.theme.muted
                                    font.family: ai.theme.iconFont
                                    font.pixelSize: 14

                                    MouseArea {
                                        anchors.fill: parent
                                        anchors.margins: -5
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: ai.showGeminiKey = !ai.showGeminiKey
                                    }
                                }
                            }
                        }

                        // OpenRouter
                        Column {
                            width: parent.width
                            spacing: 4

                            Text {
                                text: "OpenRouter (openrouter.ai)"
                                color: ai.theme.muted
                                font.family: ai.theme.uiFont
                                font.pixelSize: 11
                            }

                            Rectangle {
                                width: parent.width
                                height: 34
                                radius: 11
                                color: Qt.rgba(0, 0, 0, 0.36)
                                border.width: 1
                                border.color: openrouterKeyInput.activeFocus
                                    ? ai.theme.borderActive
                                    : ai.theme.borderSubtle

                                TextInput {
                                    id: openrouterKeyInput
                                    anchors.fill: parent
                                    anchors.leftMargin: 10
                                    anchors.rightMargin: 32
                                    verticalAlignment: Text.AlignVCenter
                                    echoMode: ai.showOpenRouterKey ? TextInput.Normal : TextInput.Password
                                    passwordCharacter: "•"
                                    color: ai.theme.text
                                    selectionColor: Qt.rgba(220 / 255, 228 / 255, 240 / 255, 0.28)
                                    selectedTextColor: ai.theme.text
                                    font.family: ai.theme.iconFont
                                    font.pixelSize: 11
                                    clip: true

                                    Keys.onEscapePressed: event => {
                                        openrouterKeyInput.focus = false
                                        panelCard.forceActiveFocus()
                                        event.accepted = true
                                    }

                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: "sk-or-…"
                                        color: Qt.rgba(ai.theme.muted.r, ai.theme.muted.g, ai.theme.muted.b, 0.45)
                                        font.family: ai.theme.iconFont
                                        font.pixelSize: 11
                                        visible: openrouterKeyInput.text.length === 0
                                    }
                                }

                                Text {
                                    anchors.right: parent.right
                                    anchors.rightMargin: 10
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: ai.showOpenRouterKey ? "󰈉" : "󰈈"
                                    color: ai.theme.muted
                                    font.family: ai.theme.iconFont
                                    font.pixelSize: 14

                                    MouseArea {
                                        anchors.fill: parent
                                        anchors.margins: -5
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: ai.showOpenRouterKey = !ai.showOpenRouterKey
                                    }
                                }
                            }
                        }

                        // Guardar
                        Item {
                            width: parent.width
                            height: 30

                            Text {
                                anchors.left: parent.left
                                anchors.verticalCenter: parent.verticalCenter
                                width: parent.width - 122
                                text: ai.saveFlash ? "Guardado con permisos 600" : "~/.local/share/quickshell/ai_config.json"
                                color: ai.saveFlash ? ai.theme.teal : Qt.rgba(ai.theme.muted.r, ai.theme.muted.g, ai.theme.muted.b, 0.7)
                                font.family: ai.theme.uiFont
                                font.pixelSize: 10
                                elide: Text.ElideRight
                            }

                            Rectangle {
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                width: 110
                                height: 28
                                radius: 14
                                color: ai.saveFlash
                                    ? ai.theme.teal
                                    : (svArea.containsMouse ? ai.theme.lavender : ai.theme.blue)

                                Text {
                                    anchors.centerIn: parent
                                    text: ai.saveFlash ? "Guardado" : "Guardar claves"
                                    color: "#000000"
                                    font.family: ai.theme.uiFont
                                    font.pixelSize: 11
                                    font.weight: Font.DemiBold
                                }

                                MouseArea {
                                    id: svArea
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: ai.saveConfig()
                                }
                            }
                        }
                    }
                }

                // --- Tarjeta 2: Modelos en esta PC (Ollama) ---
                Rectangle {
                    width: parent.width
                    height: ollamaCol.implicitHeight + 28
                    radius: ai.theme.radiusCard
                    color: ai.theme.cardBg
                    border.width: 1
                    border.color: ai.theme.borderSubtle

                    Column {
                        id: ollamaCol
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.margins: 14
                        spacing: 10

                        Item {
                            width: parent.width
                            height: 22

                            Row {
                                anchors.left: parent.left
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: 7

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: "󰍛"
                                    color: ai.theme.teal
                                    font.family: ai.theme.iconFont
                                    font.pixelSize: 15
                                }
                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: "Modelos en esta PC (Ollama)"
                                    color: ai.theme.text
                                    font.family: ai.theme.uiFont
                                    font.pixelSize: 13
                                    font.weight: Font.DemiBold
                                }
                            }

                            Row {
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: 6

                                Rectangle {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: olStatTxt.implicitWidth + 12
                                    height: 20
                                    radius: 10
                                    color: ai.ollamaRunning
                                        ? Qt.rgba(148 / 255, 226 / 255, 213 / 255, 0.16)
                                        : Qt.rgba(249 / 255, 226 / 255, 175 / 255, 0.14)

                                    Text {
                                        id: olStatTxt
                                        anchors.centerIn: parent
                                        text: ai.ollamaRunning
                                            ? "Activo"
                                            : (ai.ollamaInstalled ? "Sin iniciar" : "No instalado")
                                        color: ai.ollamaRunning ? ai.theme.teal : ai.theme.amber
                                        font.family: ai.theme.uiFont
                                        font.pixelSize: 10
                                        font.weight: Font.DemiBold
                                    }
                                }

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: "󰑐"
                                    color: hwrArea.containsMouse ? ai.theme.text : ai.theme.muted
                                    font.family: ai.theme.iconFont
                                    font.pixelSize: 13

                                    MouseArea {
                                        id: hwrArea
                                        anchors.fill: parent
                                        anchors.margins: -5
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: ai.refreshHardware()
                                    }
                                }
                            }
                        }

                        // Resumen real RAM / VRAM
                        Text {
                            width: parent.width
                            text: "RAM: " + ai.formatGb(ai.ramAvailMb) + " / " + ai.formatGb(ai.ramTotalMb) + " libre"
                                + (ai.hasGpu
                                    ? ("  ·  VRAM: " + ai.formatGb(ai.vramFreeMb) + " / " + ai.formatGb(ai.vramTotalMb))
                                    : "  ·  Sin GPU NVIDIA")
                            color: ai.theme.muted
                            font.family: ai.theme.iconFont
                            font.pixelSize: 10
                            elide: Text.ElideRight
                        }

                        // Aviso si Ollama falta o está apagado
                        Text {
                            width: parent.width
                            visible: !ai.ollamaRunning
                            text: ai.ollamaInstalled
                                ? "Inicia el servicio con: ollama serve"
                                : "Instala con: sudo pacman -S ollama  y luego  ollama serve"
                            color: ai.theme.amber
                            font.family: ai.theme.uiFont
                            font.pixelSize: 10
                            wrapMode: Text.WordWrap
                        }

                        // Progreso de ollama pull
                        Text {
                            width: parent.width
                            visible: ai.pullStatus.length > 0
                            text: (ai.pullingModel.length > 0 ? ai.pullingModel + ": " : "") + ai.pullStatus
                            color: ai.theme.teal
                            font.family: ai.theme.iconFont
                            font.pixelSize: 10
                            elide: Text.ElideRight
                        }

                        // Lista de modelos recomendados con semáforo
                        Column {
                            width: parent.width
                            spacing: 6

                            Repeater {
                                model: ai.ollamaRecommended

                                delegate: Rectangle {
                                    id: recRow
                                    required property var modelData
                                    width: parent.width
                                    height: 40
                                    radius: 11
                                    color: Qt.rgba(255 / 255, 255 / 255, 255 / 255, 0.03)

                                    Item {
                                        anchors.fill: parent
                                        anchors.leftMargin: 10
                                        anchors.rightMargin: 10

                                        // Semáforo verde / naranja / rojo
                                        Rectangle {
                                            anchors.left: parent.left
                                            anchors.verticalCenter: parent.verticalCenter
                                            width: 8
                                            height: 8
                                            radius: 4
                                            color: ai.semaphoreColor(recRow.modelData.status)
                                        }

                                        Column {
                                            anchors.left: parent.left
                                            anchors.leftMargin: 16
                                            anchors.verticalCenter: parent.verticalCenter
                                            width: parent.width - 112
                                            spacing: 1

                                            Text {
                                                width: parent.width
                                                text: recRow.modelData.name + "  ·  " + recRow.modelData.size
                                                color: ai.theme.text
                                                font.family: ai.theme.uiFont
                                                font.pixelSize: 11
                                                font.weight: Font.DemiBold
                                                elide: Text.ElideRight
                                            }

                                            Text {
                                                width: parent.width
                                                text: recRow.modelData.note + " (req ~" + recRow.modelData.reqGb + ")"
                                                color: ai.semaphoreColor(recRow.modelData.status)
                                                font.family: ai.theme.uiFont
                                                font.pixelSize: 10
                                                opacity: 0.88
                                                elide: Text.ElideRight
                                            }
                                        }

                                        Rectangle {
                                            anchors.right: parent.right
                                            anchors.verticalCenter: parent.verticalCenter
                                            width: 82
                                            height: 24
                                            radius: 12
                                            readonly property bool isPulling: ai.pullingModel === recRow.modelData.name
                                            readonly property bool canPull: ai.ollamaRunning && ai.pullingModel.length === 0 && !recRow.modelData.installed
                                            color: recRow.modelData.installed
                                                ? Qt.rgba(148 / 255, 226 / 255, 213 / 255, 0.20)
                                                : (isPulling
                                                    ? Qt.rgba(137 / 255, 180 / 255, 250 / 255, 0.22)
                                                    : (canPull ? (dlArea.containsMouse ? ai.theme.lavender : ai.theme.blue) : ai.theme.trackBg))

                                            Text {
                                                anchors.centerIn: parent
                                                text: recRow.modelData.installed
                                                    ? "Instalado"
                                                    : (parent.isPulling ? "Bajando…" : "Descargar")
                                                color: recRow.modelData.installed
                                                    ? ai.theme.teal
                                                    : (parent.isPulling
                                                        ? ai.theme.blue
                                                        : (parent.canPull ? "#000000" : ai.theme.muted))
                                                font.family: ai.theme.uiFont
                                                font.pixelSize: 10
                                                font.weight: Font.DemiBold
                                            }

                                            MouseArea {
                                                id: dlArea
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: (parent.canPull || recRow.modelData.installed) ? Qt.PointingHandCursor : Qt.ArrowCursor
                                                onClicked: {
                                                    if (recRow.modelData.installed) {
                                                        ai.settingsView = false
                                                        ai.selectModel("ollama", recRow.modelData.name)
                                                    } else if (parent.canPull) {
                                                        ai.startOllamaPull(recRow.modelData.name)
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
        }

        // =====================================================================
        // MENÚ DESPLEGABLE DE MODELOS (flotante sobre el chat)
        // =====================================================================
        MouseArea {
            anchors.fill: parent
            z: 75
            visible: ai.dropdownOpen
            onClicked: ai.dropdownOpen = false
        }

        Rectangle {
            id: modelDropdown
            z: 80
            visible: ai.dropdownOpen
            anchors.top: headerBar.bottom
            anchors.topMargin: 6
            anchors.left: parent.left
            anchors.leftMargin: 16
            width: 312
            height: Math.min(320, dropCol.implicitHeight + 16)
            radius: ai.theme.radiusCard
            color: ai.theme.surfaceElevated
            border.width: 1
            border.color: ai.theme.borderHover

            Flickable {
                anchors.fill: parent
                anchors.margins: 8
                clip: true
                contentWidth: width
                contentHeight: dropCol.implicitHeight
                boundsBehavior: Flickable.StopAtBounds

                Column {
                    id: dropCol
                    width: parent.width
                    spacing: 4

                    Repeater {
                        model: ai.allModels

                        delegate: Rectangle {
                            id: dItem
                            required property var modelData
                            readonly property bool isActive: dItem.modelData.provider === ai.selectedProvider && dItem.modelData.id === ai.selectedModel
                            width: parent.width
                            height: 36
                            radius: 10
                            color: dItem.isActive
                                ? Qt.rgba(220 / 255, 228 / 255, 240 / 255, 0.14)
                                : (dArea.containsMouse ? ai.theme.cardHover : "transparent")

                            Item {
                                anchors.fill: parent
                                anchors.leftMargin: 10
                                anchors.rightMargin: 10

                                Column {
                                    anchors.left: parent.left
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: parent.width - 78
                                    spacing: 1

                                    Text {
                                        width: parent.width
                                        text: dItem.modelData.label
                                        color: dItem.isActive ? ai.theme.blue : ai.theme.text
                                        font.family: ai.theme.uiFont
                                        font.pixelSize: 12
                                        font.weight: dItem.isActive ? Font.DemiBold : Font.Medium
                                        elide: Text.ElideRight
                                    }

                                    Text {
                                        width: parent.width
                                        text: dItem.modelData.id
                                        color: ai.theme.muted
                                        font.family: ai.theme.iconFont
                                        font.pixelSize: 9
                                        elide: Text.ElideRight
                                    }
                                }

                                Text {
                                    anchors.right: parent.right
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: dItem.modelData.providerLabel
                                    color: dItem.isActive ? ai.theme.text : ai.theme.muted
                                    font.family: ai.theme.uiFont
                                    font.pixelSize: 10
                                    font.weight: Font.Medium
                                }
                            }

                            MouseArea {
                                id: dArea
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: ai.selectModel(dItem.modelData.provider, dItem.modelData.id)
                            }
                        }
                    }

                    Text {
                        width: parent.width
                        visible: ai.ollamaInstalledModels.length === 0
                        topPadding: 4
                        leftPadding: 8
                        text: "Sin modelos Ollama descargados aún (Ajustes)."
                        color: Qt.rgba(ai.theme.muted.r, ai.theme.muted.g, ai.theme.muted.b, 0.65)
                        font.family: ai.theme.uiFont
                        font.pixelSize: 10
                    }
                }
            }
        }
    }
}
