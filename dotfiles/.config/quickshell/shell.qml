// -----------------------------------------------------------------------------
// dotfiles/.config/quickshell/shell.qml
// Punto de entrada único de Quickshell (dashboard + visualizador cava).
// No reemplaza Waybar, Rofi, Kitty, hyprlock ni mpvpaper.
// -----------------------------------------------------------------------------
import Quickshell
import Quickshell.Io

ShellRoot {
    id: shellRoot

    Theme {
        id: sharedTheme
    }

    Dashboard {
        id: dashboard
        theme: sharedTheme
    }

    ControlCenter {
        id: controlCenter
        theme: sharedTheme
    }

    AIChat {
        id: aiChat
        theme: sharedTheme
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
                aiChat.open = false
            }
            dashboard.open = !dashboard.open
        }

        function open(): void {
            controlCenter.open = false
            aiChat.open = false
            dashboard.open = true
        }

        function close(): void {
            dashboard.open = false
        }

        function page(idx: int): void {
            controlCenter.open = false
            dashboard.setPage(idx)
            dashboard.open = true
        }
    }

    IpcHandler {
        target: "control"

        function toggle(): void {
            if (!controlCenter.open) dashboard.open = false
            controlCenter.open = !controlCenter.open
        }

        function open(): void {
            dashboard.open = false
            controlCenter.open = true
        }

        function close(): void {
            controlCenter.open = false
        }
    }

    IpcHandler {
        target: "aichat"

        function toggle(): void {
            if (!aiChat.open) dashboard.open = false
            aiChat.open = !aiChat.open
        }

        function open(): void {
            dashboard.open = false
            aiChat.open = true
        }

        function close(): void {
            aiChat.open = false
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
