// -----------------------------------------------------------------------------
// dotfiles/.config/quickshell/Wallpaper.qml
// Fondo animado nativo GLSL en 2 pasadas en Quickshell (monocromático continuo):
//   - Pasada 1 (shaders/blackhole_sim.frag.qsb): filamentos sedosos fBm/domain-warped
//     en textura fuera de pantalla a media resolución (960×540 -> 4× menos carga GPU).
//   - Pasada 2 (shaders/blackhole_glyphs.frag.qsb): composición continua 1920×1080
//     con anillo de fotones irregular + bloom suave, partículas ecuatoriales y dithering IGN.
// - Auto-pausa real vía Quickshell.Hyprland cuando hay al menos una ventana
//   visible en el workspace activo (o fullscreen/DPMS off), congelando el
//   último frame sin interferir con el frame pacing de 144 Hz (~0% CPU/GPU).
// -----------------------------------------------------------------------------
import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland

Scope {
    id: wallpaperScope

    // Escala de simulación continua (2.0 -> 960×540 en 1920×1080; suave y liviano en iGPU)
    property real cellW: 2.0
    property real cellH: 2.0
    // Intervalo de animación (33 ms ≈ 30 FPS; suave y muy eficiente en iGPU)
    property int frameIntervalMs: 33
    // Pausa inmediata durante apertura/uso de overlays para no competir con blur/animaciones
    property bool overlayOpen: false

    Variants {
        model: Quickshell.screens

        delegate: PanelWindow {
            id: wallWin
            required property var modelData
            screen: modelData

            readonly property var hyprMon: Hyprland.monitorFor(wallWin.screen)
            readonly property var activeWs: wallWin.hyprMon ? wallWin.hyprMon.activeWorkspace : null
            readonly property real dpr: wallWin.screen ? Math.max(1.0, wallWin.screen.devicePixelRatio) : 1.0

            // Resolución física exacta del monitor (evita desalineación con scale 1.5)
            readonly property int physW: (wallWin.hyprMon && wallWin.hyprMon.width > 0)
                ? wallWin.hyprMon.width
                : Math.max(1, Math.round(wallWin.width * wallWin.dpr))
            readonly property int physH: (wallWin.hyprMon && wallWin.hyprMon.height > 0)
                ? wallWin.hyprMon.height
                : Math.max(1, Math.round(wallWin.height * wallWin.dpr))

            // Resolución de la pasada de simulación continua (960×540 en 1920×1080)
            readonly property int gridW: Math.max(1, Math.round(wallWin.physW / wallpaperScope.cellW))
            readonly property int gridH: Math.max(1, Math.round(wallWin.physH / wallpaperScope.cellH))

            // Estado de pausa reactivo actualizado ante eventos Hyprland
            property bool wsCovered: false
            property bool openingWindowHold: false
            property bool hasRenderedInitialFrame: false
            property double animTime: 0.0
            property double lastTickMs: 0.0

            readonly property bool dpmsOff: !!(wallWin.hyprMon
                && wallWin.hyprMon.lastIpcObject
                && wallWin.hyprMon.lastIpcObject.dpmsStatus === false)
            readonly property bool isPaused: wallWin.wsCovered
                || wallWin.dpmsOff
                || wallpaperScope.overlayOpen
                || wallWin.openingWindowHold

            // Dependencias reactivas directas sobre workspace, monitor y toplevels
            readonly property int wsToplevelCount: (wallWin.activeWs && wallWin.activeWs.toplevels)
                ? wallWin.activeWs.toplevels.values.length
                : 0
            readonly property int globalToplevelCount: Hyprland.toplevels
                ? Hyprland.toplevels.values.length
                : 0
            readonly property int wsIpcWindows: (wallWin.activeWs && wallWin.activeWs.lastIpcObject && wallWin.activeWs.lastIpcObject.windows !== undefined)
                ? Number(wallWin.activeWs.lastIpcObject.windows)
                : 0
            readonly property var activeTop: Hyprland.activeToplevel

            function isTopVisible(top): bool {
                if (!top) return false
                const ipc = top.lastIpcObject
                if (!ipc) return true
                return ipc.mapped !== false && ipc.hidden !== true
            }

            function updateCoverage(): void {
                const ws = wallWin.activeWs
                if (!ws) {
                    // Respaldo si activeWs aún no hidrató en arranque en frío
                    const at = Hyprland.activeToplevel
                    if (at && wallWin.isTopVisible(at) && (!wallWin.hyprMon || !at.monitor || at.monitor.id === wallWin.hyprMon.id)) {
                        wallWin.wsCovered = true
                        return
                    }
                    wallWin.wsCovered = false
                    return
                }
                if (ws.hasFullscreen) {
                    wallWin.wsCovered = true
                    return
                }
                // Conteo reportado directamente por Hyprland IPC (inmune a demoras de lista toplevels)
                if (wallWin.wsIpcWindows > 0) {
                    wallWin.wsCovered = true
                    return
                }
                // Respaldo directo con activeToplevel si pertenece a este workspace
                const activeTop = Hyprland.activeToplevel
                if (activeTop && wallWin.isTopVisible(activeTop)
                    && activeTop.workspace && activeTop.workspace.id === ws.id) {
                    wallWin.wsCovered = true
                    return
                }
                // Revisar la lista reactiva de toplevels del workspace activo
                if (ws.toplevels && ws.toplevels.values.length > 0) {
                    const wsTops = ws.toplevels.values
                    for (let i = 0; i < wsTops.length; i++) {
                        if (wallWin.isTopVisible(wsTops[i])) {
                            wallWin.wsCovered = true
                            return
                        }
                    }
                }
                // Respaldo: recorrer toplevels globales filtrando por id de workspace
                const tops = Hyprland.toplevels.values
                for (let i = 0; i < tops.length; i++) {
                    const top = tops[i]
                    if (!top || !top.workspace || top.workspace.id !== ws.id) continue
                    if (wallWin.isTopVisible(top)) {
                        wallWin.wsCovered = true
                        return
                    }
                }
                wallWin.wsCovered = false
            }

            function requestCoverageRefresh(includeMonitors): void {
                if (includeMonitors) {
                    Hyprland.refreshMonitors()
                }
                Hyprland.refreshWorkspaces()
                Hyprland.refreshToplevels()
                wallWin.updateCoverage()
            }

            anchors {
                top: true
                bottom: true
                left: true
                right: true
            }

            color: "#000000"
            exclusionMode: ExclusionMode.Ignore
            aboveWindows: false

            WlrLayershell.namespace: "qs-wallpaper"
            WlrLayershell.aboveWindows: false
            WlrLayershell.layer: WlrLayer.Background
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

            // Superficie click-through
            mask: Region {}

            Component.onCompleted: {
                wallWin.lastTickMs = Date.now()
                // Asegurar capa Background (nivel 0) tras aplicar aboveWindows: false
                wallWin.WlrLayershell.layer = WlrLayer.Background
                wallWin.requestCoverageRefresh(true)
            }

            onActiveWsChanged: wallWin.updateCoverage()
            onWsToplevelCountChanged: wallWin.updateCoverage()
            onGlobalToplevelCountChanged: wallWin.updateCoverage()
            onWsIpcWindowsChanged: wallWin.updateCoverage()
            onActiveTopChanged: wallWin.updateCoverage()

            onIsPausedChanged: {
                if (!wallWin.isPaused) {
                    wallWin.lastTickMs = Date.now()
                }
            }

            // Garantiza renderizar al menos 1 frame al iniciar (incluso en workspace con ventanas)
            // y re-evalúa cobertura al terminar para evitar arrancar desincronizado.
            Timer {
                id: initialFrameLatch
                interval: 220
                running: !wallWin.hasRenderedInitialFrame
                repeat: false
                onTriggered: {
                    wallWin.hasRenderedInitialFrame = true
                    wallWin.requestCoverageRefresh(true)
                    postRefreshEvalTimer.restart()
                }
            }

            Timer {
                id: openingHoldTimer
                interval: 240
                repeat: false
                onTriggered: {
                    wallWin.openingWindowHold = false
                    wallWin.updateCoverage()
                }
            }

            Timer {
                id: refreshCoverageTimer
                interval: 70
                repeat: false
                property bool needMonitors: false
                onTriggered: {
                    const incMon = refreshCoverageTimer.needMonitors
                    refreshCoverageTimer.needMonitors = false
                    wallWin.requestCoverageRefresh(incMon)
                    postRefreshEvalTimer.restart()
                }
            }

            // Re-evalúa cobertura tras llegar la respuesta asíncrona de refreshWorkspaces/Toplevels
            Timer {
                id: postRefreshEvalTimer
                interval: 120
                repeat: false
                onTriggered: wallWin.updateCoverage()
            }

            // Seguro de respaldo ligero: SOLO corre mientras !isPaused (0.00% CPU al pausar).
            // Evita que el shader quede animándose detrás de una ventana si se perdió un evento IPC.
            Timer {
                id: coverageWatchdogTimer
                interval: 1500
                running: !wallWin.isPaused
                repeat: true
                triggeredOnStart: false
                onTriggered: {
                    wallWin.requestCoverageRefresh(true)
                    postRefreshEvalTimer.restart()
                }
            }

            Connections {
                target: Hyprland
                function onRawEvent(event) {
                    const n = event ? event.name : ""
                    if (n === "openwindow") {
                        // Pausa en el milisegundo 0 para ceder toda la iGPU a windowsIn + blur
                        wallWin.openingWindowHold = true
                        openingHoldTimer.restart()
                        wallWin.updateCoverage()
                        refreshCoverageTimer.restart()
                        return
                    }
                    if (n === "focusedmon") {
                        refreshCoverageTimer.needMonitors = true
                        wallWin.updateCoverage()
                        refreshCoverageTimer.restart()
                        return
                    }
                    if (n === "fullscreen"
                        || n === "workspace"
                        || n === "workspacev2"
                        || n === "activespecial"
                        || n === "activespecialv2"
                        || n === "activewindow"
                        || n === "activewindowv2"
                        || n === "movewindow"
                        || n === "movewindowv2"
                        || n === "closewindow"
                        || n === "changefloatingmode") {
                        wallWin.updateCoverage()
                        refreshCoverageTimer.restart()
                    }
                }
                function onFocusedWorkspaceChanged() {
                    wallWin.updateCoverage()
                    refreshCoverageTimer.restart()
                }
                function onActiveToplevelChanged() {
                    wallWin.updateCoverage()
                }
            }

            Connections {
                target: wallWin.activeWs
                ignoreUnknownSignals: true
                function onHasFullscreenChanged() {
                    wallWin.updateCoverage()
                }
            }

            Timer {
                id: animTimer
                interval: wallpaperScope.frameIntervalMs
                running: !wallWin.isPaused
                repeat: true
                triggeredOnStart: false
                onTriggered: {
                    const now = Date.now()
                    const dt = (wallWin.lastTickMs > 0)
                        ? Math.min(0.10, Math.max(0.0, (now - wallWin.lastTickMs) / 1000.0))
                        : (wallpaperScope.frameIntervalMs / 1000.0)
                    wallWin.lastTickMs = now
                    wallWin.animTime += dt
                }
            }

            // Pasada 1 (offscreen): 320×135 texels (1 texel por celda 6×8 -> 48× menos carga GPU)
            ShaderEffect {
                id: simPass
                width: wallWin.gridW
                height: wallWin.gridH
                blending: false

                property real uTime: wallWin.animTime
                property vector2d uResolution: Qt.vector2d(wallWin.physW, wallWin.physH)
                property vector2d uCellSize: Qt.vector2d(wallpaperScope.cellW, wallpaperScope.cellH)
                property vector2d uGridSize: Qt.vector2d(wallWin.gridW, wallWin.gridH)

                vertexShader: Qt.resolvedUrl("shaders/blackhole_sim.vert.qsb")
                fragmentShader: Qt.resolvedUrl("shaders/blackhole_sim.frag.qsb")
            }

            // FBO único 320×135 (oculta simPass de la pantalla y congela el último frame al pausar)
            ShaderEffectSource {
                id: simTexSource
                sourceItem: simPass
                hideSource: true
                smooth: true
                mipmap: false
                format: ShaderEffectSource.RGBA8
                wrapMode: ShaderEffectSource.ClampToEdge
                textureSize: Qt.size(wallWin.gridW, wallWin.gridH)
                live: !wallWin.isPaused || !wallWin.hasRenderedInitialFrame
            }

            // Pasada 2 (pantalla completa 1920×1080): glifos 5×7 + bloom bilineal ultra liviano
            ShaderEffect {
                id: glyphPass
                anchors.fill: parent
                blending: false

                property var uSimTex: simTexSource
                property real uTime: wallWin.animTime
                property vector2d uResolution: Qt.vector2d(wallWin.physW, wallWin.physH)
                property vector2d uCellSize: Qt.vector2d(wallpaperScope.cellW, wallpaperScope.cellH)
                property vector2d uGridSize: Qt.vector2d(wallWin.gridW, wallWin.gridH)

                vertexShader: Qt.resolvedUrl("shaders/blackhole_glyphs.vert.qsb")
                fragmentShader: Qt.resolvedUrl("shaders/blackhole_glyphs.frag.qsb")
            }
        }
    }
}
