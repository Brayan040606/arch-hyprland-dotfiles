// -----------------------------------------------------------------------------
// dotfiles/.config/quickshell/Theme.qml
// Tokens glassmorphism estilo macshell + Catppuccin alineados con Waybar, Rofi,
// Kitty, hyprlock y SDDM ascii-wave.
// -----------------------------------------------------------------------------
import QtQuick

QtObject {
    // Superficies glassmorphism con borde especular nítido (sin halo exterior)
    readonly property color panelBg: Qt.rgba(8 / 255, 10 / 255, 16 / 255, 0.66)
    readonly property color cardBg: Qt.rgba(255 / 255, 255 / 255, 255 / 255, 0.045)
    readonly property color cardHover: Qt.rgba(255 / 255, 255 / 255, 255 / 255, 0.085)
    readonly property color sheenTop: Qt.rgba(255 / 255, 255 / 255, 255 / 255, 0.075)
    readonly property color sheenZero: Qt.rgba(255 / 255, 255 / 255, 255 / 255, 0.0)
    readonly property color rimLight: Qt.rgba(255 / 255, 255 / 255, 255 / 255, 0.14)
    readonly property color trackBg: Qt.rgba(255 / 255, 255 / 255, 255 / 255, 0.09)
    readonly property color backdropDim: Qt.rgba(0, 0, 0, 0.22)

    // Radios
    readonly property int radiusOuter: 28
    readonly property int radiusCard: 20
    readonly property int radiusPill: 999

    // Paleta Catppuccin + crema cálida
    readonly property color text: "#f7e3c3"
    readonly property color textSoft: Qt.rgba(247 / 255, 227 / 255, 195 / 255, 0.72)
    readonly property color muted: "#a6adc8"
    readonly property color blue: "#89b4fa"
    readonly property color lavender: "#b4befe"
    readonly property color teal: "#94e2d5"
    readonly property color amber: "#f9e2af"
    readonly property color red: "#f38ba8"

    // Tipografía estilo macOS: Inter para UI, JetBrainsMono NFM para íconos/tabular
    readonly property string uiFont: "Inter"
    readonly property string iconFont: "JetBrainsMono Nerd Font Mono"
    readonly property string fontFamily: uiFont
}
