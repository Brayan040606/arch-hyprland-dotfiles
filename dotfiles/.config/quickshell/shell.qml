// -----------------------------------------------------------------------------
// dotfiles/.config/quickshell/shell.qml
// Punto de entrada único de Quickshell (dashboard + visualizador cava).
// No reemplaza Waybar, Rofi, Kitty, hyprlock ni mpvpaper.
// -----------------------------------------------------------------------------
import QtQuick
import Quickshell
import Quickshell.Io

ShellRoot {
    id: shellRoot

    Theme {
        id: sharedTheme
    }

    Wallpaper {
        id: wallpaper
        overlayOpen: dashboard.open
            || controlCenter.open
            || notifications.panelOpen
            || shellRoot.aiWantOpen
            || (aiChatLoader.item !== null && aiChatLoader.item.open)
    }

    Notifications {
        id: notifications
        theme: sharedTheme
    }

    PolkitAgent {
        id: polkitAgent
        theme: sharedTheme
    }

    Bar {
        id: topBar
        theme: sharedTheme
        dashboardOpen: dashboard.open
        controlOpen: controlCenter.open
        notifOpen: notifications.panelOpen
        notifCount: notifications.count
        notifDnd: notifications.dnd
        onToggleDashboard: {
            if (!dashboard.open) {
                controlCenter.open = false
                notifications.closePanel()
                shellRoot.aiWantOpen = false
                if (aiChatLoader.item) aiChatLoader.item.open = false
            }
            dashboard.open = !dashboard.open
        }
        onToggleControl: {
            if (!controlCenter.open) {
                dashboard.open = false
                notifications.closePanel()
            }
            controlCenter.open = !controlCenter.open
        }
        onToggleNotifications: {
            if (!notifications.panelOpen) {
                dashboard.open = false
                controlCenter.open = false
            }
            notifications.togglePanel()
        }
        onToggleDnd: notifications.toggleDnd()
    }

    Dashboard {
        id: dashboard
        theme: sharedTheme
        notifCount: notifications.count
        notifDnd: notifications.dnd
        onToggleNotifications: {
            controlCenter.open = false
            notifications.openPanel()
        }
        onToggleDnd: notifications.toggleDnd()
        onClearNotifications: notifications.clearAll()
    }

    ControlCenter {
        id: controlCenter
        theme: sharedTheme
        dndOn: notifications.dnd
        onToggleDnd: notifications.toggleDnd()
    }

    property bool aiLoadedOnce: false
    property bool aiWantOpen: false

    Timer {
        id: aiUnloadTimer
        interval: 60000
        repeat: false
        onTriggered: {
            if (aiChatLoader.item && !aiChatLoader.item.open && !aiChatLoader.item.loading && !shellRoot.aiWantOpen) {
                shellRoot.aiLoadedOnce = false
                aiGcTimer.restart()
            }
        }
    }

    Timer {
        id: aiGcTimer
        interval: 250
        repeat: false
        onTriggered: gc()
    }

    Loader {
        id: aiChatLoader
        active: shellRoot.aiLoadedOnce
        asynchronous: true
        sourceComponent: AIChat {
            theme: sharedTheme
        }
        onLoaded: {
            if (item && shellRoot.aiWantOpen) {
                item.open = true
            }
        }
    }

    Connections {
        target: aiChatLoader.item
        function onOpenChanged() {
            const item = aiChatLoader.item
            if (!item) return
            shellRoot.aiWantOpen = item.open
            if (item.open) {
                aiUnloadTimer.stop()
            } else if (!item.loading) {
                aiUnloadTimer.restart()
            }
        }
        function onLoadingChanged() {
            const item = aiChatLoader.item
            if (!item) return
            if (item.loading) {
                aiUnloadTimer.stop()
            } else if (!item.open) {
                aiUnloadTimer.restart()
            }
        }
    }

    AudioVisualizer {
        id: audioVis
        theme: sharedTheme
    }

    IpcHandler {
        target: "dashboard"

        function toggle(): void {
            if (!dashboard.open) {
                controlCenter.open = false
                notifications.closePanel()
                shellRoot.aiWantOpen = false
                if (aiChatLoader.item) aiChatLoader.item.open = false
            }
            dashboard.open = !dashboard.open
        }

        function open(): void {
            controlCenter.open = false
            notifications.closePanel()
            shellRoot.aiWantOpen = false
            if (aiChatLoader.item) aiChatLoader.item.open = false
            dashboard.open = true
        }

        function close(): void {
            dashboard.open = false
        }

        function page(idx: int): void {
            controlCenter.open = false
            notifications.closePanel()
            shellRoot.aiWantOpen = false
            if (aiChatLoader.item) aiChatLoader.item.open = false
            dashboard.setPage(idx)
            dashboard.open = true
        }
    }

    IpcHandler {
        target: "control"

        function toggle(): void {
            if (!controlCenter.open) {
                dashboard.open = false
                notifications.closePanel()
            }
            controlCenter.open = !controlCenter.open
        }

        function open(): void {
            dashboard.open = false
            notifications.closePanel()
            controlCenter.open = true
        }

        function close(): void {
            controlCenter.open = false
        }
    }

    IpcHandler {
        target: "notifications"

        function toggle(): void {
            if (!notifications.panelOpen) {
                dashboard.open = false
                controlCenter.open = false
            }
            notifications.togglePanel()
        }

        function open(): void {
            dashboard.open = false
            controlCenter.open = false
            notifications.openPanel()
        }

        function close(): void {
            notifications.closePanel()
        }

        function dnd(): void {
            notifications.toggleDnd()
        }

        function clear(): void {
            notifications.clearAll()
        }
    }

    IpcHandler {
        target: "aichat"

        function toggle(): void {
            if (!shellRoot.aiLoadedOnce) {
                aiUnloadTimer.stop()
                dashboard.open = false
                shellRoot.aiWantOpen = true
                shellRoot.aiLoadedOnce = true
                if (aiChatLoader.item) aiChatLoader.item.open = true
                return
            }
            if (!aiChatLoader.item) {
                shellRoot.aiWantOpen = !shellRoot.aiWantOpen
                if (shellRoot.aiWantOpen) {
                    aiUnloadTimer.stop()
                    dashboard.open = false
                }
                return
            }
            if (!aiChatLoader.item.open) {
                aiUnloadTimer.stop()
                dashboard.open = false
            }
            shellRoot.aiWantOpen = !aiChatLoader.item.open
            aiChatLoader.item.open = shellRoot.aiWantOpen
        }

        function open(): void {
            aiUnloadTimer.stop()
            dashboard.open = false
            shellRoot.aiWantOpen = true
            if (!shellRoot.aiLoadedOnce) shellRoot.aiLoadedOnce = true
            if (aiChatLoader.item) aiChatLoader.item.open = true
        }

        function close(): void {
            shellRoot.aiWantOpen = false
            if (aiChatLoader.item) aiChatLoader.item.open = false
        }
    }

    IpcHandler {
        target: "cava"

        function toggle(): void {
            audioVis.active = !audioVis.active
        }

        function open(): void {
            audioVis.active = true
        }

        function close(): void {
            audioVis.active = false
        }
    }
}
