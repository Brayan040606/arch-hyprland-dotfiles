// -----------------------------------------------------------------------------
// dotfiles/.config/quickshell/Theme.qml
// Sistema de diseño unificado Obsidian / Platinum Metallic para Quickshell.
// Superficies negro grafito/obsidiana translúcida, bordes ultrafinos 1px en
// platino/acero, tipografía blanco frío + plata apagada y colores semánticos
// reservados estrictamente para estados (alerta, mute, advertencia, carga).
// -----------------------------------------------------------------------------
import QtQuick

QtObject {
    // Superficies Obsidian / Graphite translúcidas
    readonly property color panelBg: Qt.rgba(9 / 255, 11 / 255, 16 / 255, 0.80)
    readonly property color surfaceElevated: Qt.rgba(15 / 255, 19 / 255, 27 / 255, 0.94)
    readonly property color cardBg: Qt.rgba(218 / 255, 228 / 255, 242 / 255, 0.042)
    readonly property color cardHover: Qt.rgba(224 / 255, 233 / 255, 246 / 255, 0.086)
    readonly property color sheenTop: Qt.rgba(235 / 255, 242 / 255, 252 / 255, 0.068)
    readonly property color sheenZero: Qt.rgba(235 / 255, 242 / 255, 252 / 255, 0.0)
    readonly property color trackBg: Qt.rgba(215 / 255, 225 / 255, 240 / 255, 0.088)
    readonly property color backdropDim: Qt.rgba(4 / 255, 6 / 255, 10 / 255, 0.28)

    // Bordes ultrafinos 1px en platino/acero
    readonly property color borderSubtle: Qt.rgba(215 / 255, 225 / 255, 240 / 255, 0.15)
    readonly property color borderHover: Qt.rgba(225 / 255, 234 / 255, 248 / 255, 0.25)
    readonly property color borderActive: Qt.rgba(238 / 255, 243 / 255, 251 / 255, 0.40)
    readonly property color rimLight: borderSubtle

    // Radios unificados
    readonly property int radiusOuter: 22
    readonly property int radiusCard: 14
    readonly property int radiusPill: 999

    // Jerarquía tipográfica y acentos metálicos
    readonly property color text: "#eef3fb"
    readonly property color textSoft: Qt.rgba(238 / 255, 243 / 255, 251 / 255, 0.76)
    readonly property color muted: "#8c98aa"
    readonly property color textDim: "#596475"

    readonly property color accent: "#dce4f0"
    readonly property color accentHover: "#eef3fb"
    readonly property color accentText: "#080a0f"

    // Alias de compatibilidad mapeados al sistema metálico + estados semánticos
    readonly property color blue: accent
    readonly property color lavender: accentHover
    readonly property color teal: "#7ec4b6"
    readonly property color amber: "#d9a96c"
    readonly property color red: "#e06c75"

    // Tipografía: Inter para UI, JetBrainsMono NFM para glifos/tabular
    readonly property string uiFont: "Inter"
    readonly property string iconFont: "JetBrainsMono Nerd Font Mono"
    readonly property string fontFamily: uiFont
}
