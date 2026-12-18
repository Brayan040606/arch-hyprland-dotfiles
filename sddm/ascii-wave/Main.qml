// -----------------------------------------------------------------------------
// sddm/ascii-wave/Main.qml
// Tema minimalista Qt 6 para SDDM 0.21+ con fondo animado en bucle infinito
// (ascii-wave.mp4) y respaldo estático (ascii-wave.png).
// Estética alineada con dotfiles/.config/hypr/hyprlock.conf.
// -----------------------------------------------------------------------------

import QtQuick
import QtMultimedia

Item {
    id: root
    width: 1920
    height: 1080

    readonly property string fontName: (config && config.fontFamily) ? config.fontFamily : "JetBrainsMono Nerd Font Mono"
    readonly property color bgColor: (config && config.backgroundColor) ? config.backgroundColor : "#000000"
    readonly property color clockColor: (config && config.clockColor) ? config.clockColor : "#f7e3c3"
    readonly property color dateColor: (config && config.dateColor) ? config.dateColor : "#9bdce8"
    readonly property color borderColor: (config && config.borderColor) ? config.borderColor : "#89b4fa"
    readonly property color checkColor: (config && config.checkColor) ? config.checkColor : "#94e2d5"
    readonly property color failColor: (config && config.failColor) ? config.failColor : "#f38ba8"
    readonly property color mutedColor: (config && config.mutedColor) ? config.mutedColor : "#a6adc8"
    readonly property color warningColor: (config && config.warningColor) ? config.warningColor : "#f9e2af"

    property bool loggingIn: false
    property bool loginFailed: false
    property bool videoFailed: false
    property string statusText: ""
    property date currentTime: new Date()
    property int sessionIndex: (typeof sessionModel !== "undefined" && sessionModel.lastIndex >= 0) ? sessionModel.lastIndex : 0
    property int userIndex: (typeof userModel !== "undefined" && userModel.lastIndex >= 0) ? userModel.lastIndex : 0

    // Escala proporcional suave para distintas resoluciones sin hardcodear monitores
    readonly property real uiScale: Math.min(Math.max(root.height / 1080.0, 0.72), 1.45)

    // --- Fondo negro puro + respaldo estático + video animado ----------------
    Rectangle {
        anchors.fill: parent
        color: root.bgColor
    }

    Image {
        id: fallbackBg
        anchors.fill: parent
        source: Qt.resolvedUrl((config && config.fallbackImage) ? config.fallbackImage : "ascii-wave.png")
        fillMode: Image.PreserveAspectCrop
        asynchronous: false
        smooth: true
    }

    VideoOutput {
        id: bgVideo
        anchors.fill: parent
        fillMode: VideoOutput.PreserveAspectCrop
        visible: !root.videoFailed && videoPlayer.playbackState !== MediaPlayer.StoppedState
    }

    MediaPlayer {
        id: videoPlayer
        source: Qt.resolvedUrl((config && config.videoBackground) ? config.videoBackground : "ascii-wave.mp4")
        loops: MediaPlayer.Infinite
        autoPlay: true
        videoOutput: bgVideo
        audioOutput: AudioOutput {
            muted: true
            volume: 0.0
        }
        onErrorOccurred: function(error, errorString) {
            root.videoFailed = true
            console.warn("ascii-wave SDDM video fallback:", error, errorString)
        }
    }

    // Velo sutil únicamente en la esquina superior izquierda para legibilidad perfecta
    Rectangle {
        x: 0
        y: 0
        width: Math.min(parent.width * 0.42, 620 * root.uiScale)
        height: parent.height
        gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop { position: 0.0; color: Qt.rgba(0, 0, 0, 0.72) }
            GradientStop { position: 0.65; color: Qt.rgba(0, 0, 0, 0.25) }
            GradientStop { position: 1.0; color: Qt.rgba(0, 0, 0, 0.0) }
        }
    }

    // --- Actualización del reloj ---------------------------------------------
    Timer {
        interval: 1000
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: root.currentTime = new Date()
    }

    // --- Señales de autenticación SDDM --------------------------------------
    Connections {
        target: sddm

        function onLoginSucceeded() {
            root.loggingIn = false
            root.loginFailed = false
            root.statusText = ""
        }

        function onLoginFailed() {
            root.loggingIn = false
            root.loginFailed = true
            root.statusText = "contraseña incorrecta"
            passwordField.text = ""
            passwordField.forceActiveFocus()
            shakeAnim.restart()
        }

        function onInformationMessage(message) {
            if (message && message.length > 0) {
                root.statusText = message
            }
        }
    }

    function submitLogin() {
        var user = userField.text.trim()
        if (user.length === 0 || root.loggingIn) {
            return
        }
        root.loggingIn = true
        root.loginFailed = false
        root.statusText = "verificando..."
        sddm.login(user, passwordField.text, root.sessionIndex)
    }

    function cycleSession(delta) {
        if (typeof sessionModel === "undefined") {
            return
        }
        var count = sessionModel.rowCount()
        if (count <= 0) {
            return
        }
        root.sessionIndex = (root.sessionIndex + delta + count) % count
    }

    function currentSessionName() {
        if (typeof sessionModel === "undefined" || sessionModel.rowCount() <= 0) {
            return "Hyprland"
        }
        var name = sessionModel.data(sessionModel.index(root.sessionIndex, 0), Qt.UserRole + 4)
        if (!name || String(name).length === 0) {
            name = sessionModel.data(sessionModel.index(root.sessionIndex, 0), Qt.DisplayRole)
        }
        return name ? String(name) : "sesión"
    }

    function pickInitialUser() {
        if (typeof userModel === "undefined") {
            return ""
        }
        if (userModel.lastUser && String(userModel.lastUser).length > 0) {
            return String(userModel.lastUser)
        }
        if (userModel.rowCount() > 0) {
            const u = userModel.data(userModel.index(0, 0), Qt.UserRole + 1)
            if (u) {
                return String(u)
            }
        }
        return ""
    }

    function cycleUser() {
        if (typeof userModel === "undefined") {
            return
        }
        var count = userModel.rowCount()
        if (count <= 1) {
            return
        }
        root.userIndex = (root.userIndex + 1) % count
        var nextUser = userModel.data(userModel.index(root.userIndex, 0), Qt.UserRole + 1)
        if (nextUser) {
            userField.text = String(nextUser)
        }
    }

    // --- Bloque minimalista superior izquierdo (a juego con hyprlock.conf) ---
    Column {
        id: loginPanel
        x: 92 * root.uiScale
        y: 108 * root.uiScale
        spacing: 12 * root.uiScale

        // Reloj 24h
        Text {
            text: Qt.formatTime(root.currentTime, "HH:mm")
            color: Qt.rgba(root.clockColor.r, root.clockColor.g, root.clockColor.b, 0.96)
            font.family: root.fontName
            font.pixelSize: Math.round(76 * root.uiScale)
            font.weight: Font.Normal
        }

        // Fecha
        Text {
            leftPadding: 4 * root.uiScale
            text: Qt.formatDate(root.currentTime, "dddd, d 'de' MMMM").toLowerCase()
            color: Qt.rgba(root.dateColor.r, root.dateColor.g, root.dateColor.b, 0.74)
            font.family: root.fontName
            font.pixelSize: Math.round(15 * root.uiScale)
        }

        Item {
            width: 1
            height: 22 * root.uiScale
        }

        // Usuario (editable y con selector rápido si hay varios usuarios)
        Row {
            spacing: 8 * root.uiScale

            Rectangle {
                width: 276 * root.uiScale
                height: 36 * root.uiScale
                radius: 8 * root.uiScale
                color: Qt.rgba(0, 0, 0, 0.62)
                border.width: 1
                border.color: userField.activeFocus
                    ? Qt.rgba(root.borderColor.r, root.borderColor.g, root.borderColor.b, 0.55)
                    : Qt.rgba(root.mutedColor.r, root.mutedColor.g, root.mutedColor.b, 0.22)

                TextInput {
                    id: userField
                    anchors.fill: parent
                    anchors.leftMargin: 14 * root.uiScale
                    anchors.rightMargin: 14 * root.uiScale
                    verticalAlignment: Text.AlignVCenter
                    color: root.clockColor
                    selectionColor: Qt.rgba(root.borderColor.r, root.borderColor.g, root.borderColor.b, 0.35)
                    selectedTextColor: root.clockColor
                    font.family: root.fontName
                    font.pixelSize: Math.round(14 * root.uiScale)
                    clip: true
                    text: root.pickInitialUser()
                    KeyNavigation.tab: passwordField
                    Keys.onReturnPressed: passwordField.forceActiveFocus()
                    Keys.onEnterPressed: passwordField.forceActiveFocus()

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "usuario"
                        color: Qt.rgba(root.mutedColor.r, root.mutedColor.g, root.mutedColor.b, 0.55)
                        font.family: root.fontName
                        font.pixelSize: Math.round(14 * root.uiScale)
                        visible: userField.text.length === 0
                    }
                }
            }

            Rectangle {
                width: 36 * root.uiScale
                height: 36 * root.uiScale
                radius: 8 * root.uiScale
                visible: typeof userModel !== "undefined" && userModel.rowCount() > 1
                color: userCycleArea.containsMouse ? Qt.rgba(root.borderColor.r, root.borderColor.g, root.borderColor.b, 0.16) : Qt.rgba(0, 0, 0, 0.55)
                border.width: 1
                border.color: Qt.rgba(root.mutedColor.r, root.mutedColor.g, root.mutedColor.b, 0.25)

                Text {
                    anchors.centerIn: parent
                    text: "↻"
                    color: root.mutedColor
                    font.family: root.fontName
                    font.pixelSize: Math.round(14 * root.uiScale)
                }

                MouseArea {
                    id: userCycleArea
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.cycleUser()
                }
            }
        }

        // Campo de contraseña minimalista
        Rectangle {
            id: passwordBox
            width: 276 * root.uiScale
            height: 44 * root.uiScale
            radius: 8 * root.uiScale
            color: Qt.rgba(0, 0, 0, 0.78)
            border.width: 1
            border.color: root.loginFailed
                ? Qt.rgba(root.failColor.r, root.failColor.g, root.failColor.b, 0.90)
                : (root.loggingIn
                    ? Qt.rgba(root.checkColor.r, root.checkColor.g, root.checkColor.b, 0.85)
                    : (passwordField.activeFocus
                        ? Qt.rgba(root.borderColor.r, root.borderColor.g, root.borderColor.b, 0.65)
                        : Qt.rgba(root.borderColor.r, root.borderColor.g, root.borderColor.b, 0.35)))

            transform: Translate { id: shakeOffset; x: 0 }

            SequentialAnimation {
                id: shakeAnim
                NumberAnimation { target: shakeOffset; property: "x"; to: -8; duration: 45 }
                NumberAnimation { target: shakeOffset; property: "x"; to: 8; duration: 55 }
                NumberAnimation { target: shakeOffset; property: "x"; to: -5; duration: 45 }
                NumberAnimation { target: shakeOffset; property: "x"; to: 5; duration: 45 }
                NumberAnimation { target: shakeOffset; property: "x"; to: 0; duration: 40 }
            }

            TextInput {
                id: passwordField
                anchors.fill: parent
                anchors.leftMargin: 14 * root.uiScale
                anchors.rightMargin: 14 * root.uiScale
                verticalAlignment: Text.AlignVCenter
                echoMode: TextInput.Password
                passwordCharacter: "•"
                color: root.clockColor
                selectionColor: Qt.rgba(root.borderColor.r, root.borderColor.g, root.borderColor.b, 0.35)
                selectedTextColor: root.clockColor
                font.family: root.fontName
                font.pixelSize: Math.round(15 * root.uiScale)
                clip: true
                enabled: !root.loggingIn
                focus: true
                KeyNavigation.backtab: userField
                onTextEdited: {
                    if (root.loginFailed) {
                        root.loginFailed = false
                        root.statusText = ""
                    }
                }
                Keys.onReturnPressed: root.submitLogin()
                Keys.onEnterPressed: root.submitLogin()

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "contraseña..."
                    color: Qt.rgba(root.mutedColor.r, root.mutedColor.g, root.mutedColor.b, 0.60)
                    font.family: root.fontName
                    font.pixelSize: Math.round(14 * root.uiScale)
                    visible: passwordField.text.length === 0
                }
            }
        }

        // Selector discreto de sesión + estado
        Row {
            leftPadding: 2 * root.uiScale
            spacing: 14 * root.uiScale

            Item {
                width: sessionLabel.implicitWidth + 4 * root.uiScale
                height: 22 * root.uiScale

                Text {
                    id: sessionLabel
                    anchors.verticalCenter: parent.verticalCenter
                    text: "▸ " + root.currentSessionName()
                    color: sessionArea.containsMouse
                        ? root.dateColor
                        : Qt.rgba(root.mutedColor.r, root.mutedColor.g, root.mutedColor.b, 0.72)
                    font.family: root.fontName
                    font.pixelSize: Math.round(12 * root.uiScale)
                }

                MouseArea {
                    id: sessionArea
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.cycleSession(1)
                }
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: root.statusText
                visible: root.statusText.length > 0
                color: root.loginFailed ? root.failColor : root.checkColor
                font.family: root.fontName
                font.pixelSize: Math.round(12 * root.uiScale)
            }
        }
    }

    // --- Botones discretos de energía (abajo izquierda) ----------------------
    Row {
        x: 92 * root.uiScale
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 46 * root.uiScale
        spacing: 20 * root.uiScale

        Repeater {
            model: [
                { label: "suspender", action: "suspend", enabled: (typeof sddm !== "undefined") ? sddm.canSuspend : false },
                { label: "reiniciar", action: "reboot", enabled: (typeof sddm !== "undefined") ? sddm.canReboot : false },
                { label: "apagar", action: "poweroff", enabled: (typeof sddm !== "undefined") ? sddm.canPowerOff : false }
            ]

            delegate: Text {
                required property var modelData
                visible: modelData.enabled
                text: modelData.label
                color: actionArea.containsMouse
                    ? (modelData.action === "poweroff" ? root.failColor : root.dateColor)
                    : Qt.rgba(root.mutedColor.r, root.mutedColor.g, root.mutedColor.b, 0.58)
                font.family: root.fontName
                font.pixelSize: Math.round(12 * root.uiScale)

                MouseArea {
                    id: actionArea
                    anchors.fill: parent
                    anchors.margins: -6
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        if (modelData.action === "suspend") sddm.suspend()
                        else if (modelData.action === "reboot") sddm.reboot()
                        else if (modelData.action === "poweroff") sddm.powerOff()
                    }
                }
            }
        }
    }

    Component.onCompleted: {
        if (videoPlayer.playbackState !== MediaPlayer.PlayingState && !root.videoFailed) {
            videoPlayer.play()
        }
        if (userField.text.length === 0) {
            userField.forceActiveFocus()
        } else {
            passwordField.forceActiveFocus()
        }
    }
}
