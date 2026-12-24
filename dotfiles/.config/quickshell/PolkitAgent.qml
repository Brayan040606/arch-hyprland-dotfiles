// -----------------------------------------------------------------------------
// dotfiles/.config/quickshell/PolkitAgent.qml
// Agente de autenticación Polkit nativo basado en Quickshell.Services.Polkit
// (reemplaza hyprpolkitagent).
// - Ventana modal cargada con Loader bajo demanda: 0 MiB de UI en reposo.
// - WlrKeyboardFocus.Exclusive con foco inmediato en TextInput.Password.
// - Enter envía, Escape cancela, muestra acción/usuario/errores de PAM.
// - Seguridad: jamás registra ni imprime contraseñas.
// -----------------------------------------------------------------------------
import QtQuick
import Quickshell
import Quickshell.Services.Polkit
import Quickshell.Wayland

Scope {
    id: polkitScope
    required property Theme theme

    readonly property bool isRegistered: agent.isRegistered
    readonly property bool isActive: agent.isActive

    function identityLabel(ident): string {
        if (!ident) return Quickshell.env("USER") || "usuario"
        const disp = String(ident.displayName || "").trim()
        if (disp.length > 0) return disp
        const raw = String(ident.string || "").trim()
        if (raw.length > 0) return raw.replace(/^unix-user:/, "").replace(/^unix-group:/, "@")
        return Quickshell.env("USER") || "usuario"
    }

    PolkitAgent {
        id: agent
    }

    Loader {
        id: modalLoader
        active: agent.isActive && agent.flow !== null

        sourceComponent: PanelWindow {
            id: polkitWin
            color: polkitScope.theme.backdropDim
            exclusionMode: ExclusionMode.Ignore

            readonly property var flow: agent.flow
            property bool submitting: false
            property bool attemptFailed: false

            anchors {
                top: true
                bottom: true
                left: true
                right: true
            }

            WlrLayershell.namespace: "qs-polkit"
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

            function submitPassword(): void {
                if (!polkitWin.flow || polkitWin.submitting) return
                if (!polkitWin.flow.isResponseRequired) return
                polkitWin.submitting = true
                polkitWin.attemptFailed = false
                const secret = pwdInput.text
                pwdInput.text = ""
                polkitWin.flow.submit(secret)
            }

            function cancelAuth(): void {
                pwdInput.text = ""
                polkitWin.submitting = false
                if (polkitWin.flow) {
                    polkitWin.flow.cancelAuthenticationRequest()
                }
            }

            Connections {
                target: polkitWin.flow
                ignoreUnknownSignals: true

                function onAuthenticationFailed() {
                    polkitWin.submitting = false
                    polkitWin.attemptFailed = true
                    pwdInput.text = ""
                    pwdInput.forceActiveFocus()
                }

                function onIsResponseRequiredChanged() {
                    if (polkitWin.flow && polkitWin.flow.isResponseRequired) {
                        polkitWin.submitting = false
                        pwdInput.forceActiveFocus()
                    }
                }
            }

            Rectangle {
                id: modalCard
                anchors.centerIn: parent
                width: 428
                height: cardCol.implicitHeight + 44
                radius: polkitScope.theme.radiusOuter
                color: polkitScope.theme.panelBg
                border.width: 1
                border.color: (polkitWin.attemptFailed || (polkitWin.flow && (polkitWin.flow.failed || polkitWin.flow.supplementaryIsError)))
                    ? Qt.rgba(224 / 255, 108 / 255, 117 / 255, 0.58)
                    : polkitScope.theme.borderHover

                opacity: 0.0
                scale: 0.96

                Component.onCompleted: {
                    modalInAnim.start()
                    Qt.callLater(function() {
                        pwdInput.forceActiveFocus()
                    })
                }

                ParallelAnimation {
                    id: modalInAnim
                    NumberAnimation { target: modalCard; property: "opacity"; to: 1.0; duration: 170; easing.type: Easing.OutCubic }
                    NumberAnimation { target: modalCard; property: "scale"; to: 1.0; duration: 170; easing.type: Easing.OutCubic }
                }

                // Brillo especular superior
                Rectangle {
                    anchors.top: parent.top
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.margins: 1
                    height: 38
                    radius: modalCard.radius - 1
                    gradient: Gradient {
                        GradientStop { position: 0.0; color: polkitScope.theme.sheenTop }
                        GradientStop { position: 1.0; color: polkitScope.theme.sheenZero }
                    }
                }

                Column {
                    id: cardCol
                    anchors.top: parent.top
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.margins: 22
                    spacing: 14

                    // Cabecera: escudo + título + mensaje de Polkit
                    Row {
                        width: parent.width
                        spacing: 14

                        Rectangle {
                            width: 46
                            height: 46
                            radius: 13
                            color: Qt.rgba(215 / 255, 225 / 255, 240 / 255, 0.08)
                            border.width: 1
                            border.color: polkitScope.theme.borderHover

                            Text {
                                anchors.centerIn: parent
                                text: "󰒃"
                                color: polkitScope.theme.accent
                                font.family: polkitScope.theme.iconFont
                                font.pixelSize: 22
                            }
                        }

                        Column {
                            width: parent.width - 60
                            spacing: 4

                            Text {
                                width: parent.width
                                text: "Autenticación requerida"
                                color: polkitScope.theme.text
                                font.family: polkitScope.theme.uiFont
                                font.pixelSize: 16
                                font.weight: Font.DemiBold
                            }

                            Text {
                                width: parent.width
                                text: (polkitWin.flow && polkitWin.flow.message && polkitWin.flow.message.length > 0)
                                    ? polkitWin.flow.message
                                    : "Una aplicación solicita privilegios de administrador."
                                color: polkitScope.theme.textSoft
                                font.family: polkitScope.theme.uiFont
                                font.pixelSize: 12
                                wrapMode: Text.Wrap
                            }
                        }
                    }

                    // Detalles de acción e identidad seleccionada
                    Rectangle {
                        width: parent.width
                        height: metaCol.implicitHeight + 18
                        radius: polkitScope.theme.radiusCard
                        color: polkitScope.theme.cardBg
                        border.width: 1
                        border.color: polkitScope.theme.borderSubtle

                        Column {
                            id: metaCol
                            anchors.top: parent.top
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.margins: 9
                            spacing: 6

                            Row {
                                width: parent.width
                                spacing: 8

                                Text {
                                    text: "󰀄"
                                    color: polkitScope.theme.lavender
                                    font.family: polkitScope.theme.iconFont
                                    font.pixelSize: 13
                                }

                                Text {
                                    width: parent.width - 24
                                    text: "Usuario: " + polkitScope.identityLabel(polkitWin.flow ? polkitWin.flow.selectedIdentity : null)
                                    color: polkitScope.theme.text
                                    font.family: polkitScope.theme.uiFont
                                    font.pixelSize: 12
                                    font.weight: Font.Medium
                                    elide: Text.ElideRight
                                }
                            }

                            // Selector si existen múltiples identidades administradoras
                            Flow {
                                visible: !!(polkitWin.flow && polkitWin.flow.identities && polkitWin.flow.identities.length > 1)
                                width: parent.width
                                spacing: 6

                                Repeater {
                                    model: (polkitWin.flow && polkitWin.flow.identities) ? polkitWin.flow.identities : []

                                    delegate: Rectangle {
                                        required property var modelData
                                        readonly property bool isSel: !!(polkitWin.flow && polkitWin.flow.selectedIdentity === modelData)
                                        width: idLbl.implicitWidth + 18
                                        height: 24
                                        radius: 12
                                        color: isSel ? polkitScope.theme.blue : polkitScope.theme.trackBg

                                        Text {
                                            id: idLbl
                                            anchors.centerIn: parent
                                            text: polkitScope.identityLabel(modelData)
                                            color: isSel ? "#000000" : polkitScope.theme.text
                                            font.family: polkitScope.theme.uiFont
                                            font.pixelSize: 11
                                            font.weight: isSel ? Font.DemiBold : Font.Normal
                                        }

                                        MouseArea {
                                            anchors.fill: parent
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                if (polkitWin.flow && !isSel) {
                                                    pwdInput.text = ""
                                                    polkitWin.attemptFailed = false
                                                    polkitWin.flow.selectedIdentity = modelData
                                                    pwdInput.forceActiveFocus()
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            Text {
                                visible: !!(polkitWin.flow && polkitWin.flow.actionId && polkitWin.flow.actionId.length > 0)
                                width: parent.width
                                text: polkitWin.flow ? polkitWin.flow.actionId : ""
                                color: polkitScope.theme.muted
                                font.family: polkitScope.theme.iconFont
                                font.pixelSize: 10
                                elide: Text.ElideMiddle
                            }
                        }
                    }

                    // Campo de contraseña
                    Rectangle {
                        width: parent.width
                        height: 42
                        radius: 12
                        color: Qt.rgba(6 / 255, 8 / 255, 12 / 255, 0.58)
                        border.width: 1
                        border.color: pwdInput.activeFocus
                            ? polkitScope.theme.borderActive
                            : polkitScope.theme.borderSubtle

                        Behavior on border.color { ColorAnimation { duration: 150 } }

                        Row {
                            anchors.fill: parent
                            anchors.leftMargin: 13
                            anchors.rightMargin: 13
                            spacing: 10

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "󰌆"
                                color: pwdInput.activeFocus ? polkitScope.theme.blue : polkitScope.theme.muted
                                font.family: polkitScope.theme.iconFont
                                font.pixelSize: 15
                            }

                            Item {
                                width: parent.width - 28
                                height: parent.height

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    visible: pwdInput.text.length === 0
                                    text: {
                                        if (polkitWin.submitting) return "Verificando credenciales…"
                                        const prompt = (polkitWin.flow && polkitWin.flow.inputPrompt) ? polkitWin.flow.inputPrompt.trim() : ""
                                        if (prompt.length > 0 && !/^password:?$/i.test(prompt)) return prompt
                                        return "Contraseña"
                                    }
                                    color: polkitScope.theme.muted
                                    font.family: polkitScope.theme.uiFont
                                    font.pixelSize: 13
                                }

                                TextInput {
                                    id: pwdInput
                                    anchors.fill: parent
                                    verticalAlignment: TextInput.AlignVCenter
                                    clip: true
                                    focus: true
                                    enabled: !!(polkitWin.flow && polkitWin.flow.isResponseRequired && !polkitWin.submitting)
                                    echoMode: (polkitWin.flow && polkitWin.flow.responseVisible)
                                        ? TextInput.Normal
                                        : TextInput.Password
                                    passwordCharacter: "•"
                                    color: polkitScope.theme.text
                                    selectionColor: polkitScope.theme.blue
                                    selectedTextColor: "#000000"
                                    font.family: polkitScope.theme.uiFont
                                    font.pixelSize: 13

                                    Keys.onReturnPressed: polkitWin.submitPassword()
                                    Keys.onEnterPressed: polkitWin.submitPassword()
                                    Keys.onEscapePressed: polkitWin.cancelAuth()
                                }
                            }
                        }
                    }

                    // Mensaje suplementario o de error de autenticación
                    Text {
                        readonly property string supp: (polkitWin.flow && polkitWin.flow.supplementaryMessage)
                            ? polkitWin.flow.supplementaryMessage.trim()
                            : ""
                        readonly property bool isErr: polkitWin.attemptFailed
                            || !!(polkitWin.flow && (polkitWin.flow.failed || polkitWin.flow.supplementaryIsError))
                        visible: supp.length > 0 || polkitWin.attemptFailed || !!(polkitWin.flow && polkitWin.flow.failed)
                        width: parent.width
                        text: supp.length > 0
                            ? supp
                            : "Contraseña incorrecta. Inténtalo de nuevo."
                        color: isErr ? polkitScope.theme.red : polkitScope.theme.amber
                        font.family: polkitScope.theme.uiFont
                        font.pixelSize: 12
                        wrapMode: Text.Wrap
                    }

                    // Botones Cancelar / Autenticar
                    Row {
                        width: parent.width
                        spacing: 10
                        readonly property real btnW: (width - 10) / 2

                        Rectangle {
                            width: parent.btnW
                            height: 38
                            radius: 19
                            color: cancelArea.containsMouse ? polkitScope.theme.cardHover : polkitScope.theme.cardBg
                            border.width: 1
                            border.color: cancelArea.containsMouse ? polkitScope.theme.borderHover : polkitScope.theme.borderSubtle

                            Behavior on color { ColorAnimation { duration: 140 } }

                            Text {
                                anchors.centerIn: parent
                                text: "Cancelar"
                                color: polkitScope.theme.text
                                font.family: polkitScope.theme.uiFont
                                font.pixelSize: 13
                                font.weight: Font.Medium
                            }

                            MouseArea {
                                id: cancelArea
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: polkitWin.cancelAuth()
                            }
                        }

                        Rectangle {
                            readonly property bool canSubmit: !!(polkitWin.flow && polkitWin.flow.isResponseRequired && !polkitWin.submitting)
                            width: parent.btnW
                            height: 38
                            radius: 19
                            opacity: canSubmit ? 1.0 : 0.55
                            color: authArea.containsMouse && canSubmit
                                ? polkitScope.theme.accentHover
                                : polkitScope.theme.accent

                            Behavior on color { ColorAnimation { duration: 140 } }

                            Text {
                                anchors.centerIn: parent
                                text: polkitWin.submitting ? "Autenticando…" : "Autenticar"
                                color: polkitScope.theme.accentText
                                font.family: polkitScope.theme.uiFont
                                font.pixelSize: 13
                                font.weight: Font.DemiBold
                            }

                            MouseArea {
                                id: authArea
                                anchors.fill: parent
                                hoverEnabled: true
                                enabled: parent.canSubmit
                                cursorShape: Qt.PointingHandCursor
                                onClicked: polkitWin.submitPassword()
                            }
                        }
                    }
                }
            }
        }
    }
}
