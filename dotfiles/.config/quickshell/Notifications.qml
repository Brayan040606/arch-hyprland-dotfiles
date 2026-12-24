// -----------------------------------------------------------------------------
// dotfiles/.config/quickshell/Notifications.qml
// Servidor nativo de notificaciones D-Bus (org.freedesktop.Notifications)
// basado en Quickshell.Services.Notifications (reemplaza swaync).
// - Estado reactivo `dnd` y `count` compartido con Bar, Dashboard y ControlCenter.
// - Toasts flotantes arriba a la derecha con auto-ocultado, pausa en hover,
//   acciones clickeables y 0 superficies Wayland en reposo (Loader bajo demanda).
// - Centro de notificaciones / historial desplegable (tope de 50 entradas).
// -----------------------------------------------------------------------------
import QtQuick
import Quickshell
import Quickshell.Services.Notifications
import Quickshell.Wayland

Scope {
    id: notifScope
    required property Theme theme

    property bool dnd: false
    property bool panelOpen: false
    readonly property int maxHistory: 50
    readonly property int maxToasts: 4

    property int nextUid: 1
    property var historyItems: []
    property var toastItems: []
    readonly property int count: historyItems.length

    function formatNow(): string {
        const d = new Date()
        return String(d.getHours()).padStart(2, "0") + ":" + String(d.getMinutes()).padStart(2, "0")
    }

    function calcTimeoutMs(notif): int {
        if (!notif) return 5000
        const isCrit = notif.urgency === NotificationUrgency.Critical
        const raw = Number(notif.expireTimeout)
        if (raw === 0) {
            return isCrit ? 0 : 5000
        }
        if (isNaN(raw) || raw < 0) {
            return isCrit ? 10000 : 5000
        }
        // Quickshell reporta segundos (double) o ms si >= 250
        const ms = raw < 250 ? Math.round(raw * 1000) : Math.round(raw)
        return Math.max(1500, Math.min(30000, ms))
    }

    function resolveImage(notif): string {
        if (!notif) return ""
        const img = String(notif.image || "").trim()
        if (img.length > 0) {
            if (img.startsWith("image://") || img.startsWith("file://") || img.startsWith("http://") || img.startsWith("https://")) {
                return img
            }
            if (img.startsWith("/")) return "file://" + img
            const resolvedImg = Quickshell.iconPath(img, true)
            if (resolvedImg && resolvedImg.length > 0) return resolvedImg
        }
        const ic = String(notif.appIcon || "").trim()
        if (ic.length > 0) {
            if (ic.startsWith("image://") || ic.startsWith("file://")) return ic
            if (ic.startsWith("/")) return "file://" + ic
            const resolvedIc = Quickshell.iconPath(ic, true)
            if (resolvedIc && resolvedIc.length > 0) return resolvedIc
        }
        return ""
    }

    function cleanText(raw): string {
        if (!raw) return ""
        return String(raw).replace(/<[^>]*>/g, "").trim()
    }

    function toggleDnd(): void {
        notifScope.dnd = !notifScope.dnd
    }

    function openPanel(): void {
        notifScope.panelOpen = true
    }

    function closePanel(): void {
        notifScope.panelOpen = false
    }

    function togglePanel(): void {
        notifScope.panelOpen = !notifScope.panelOpen
    }

    onDndChanged: {
        if (notifScope.dnd) {
            notifScope.clearAllToasts()
        }
    }

    onPanelOpenChanged: {
        if (notifScope.panelOpen) {
            notifScope.clearAllToasts()
        }
    }

    function clearAllToasts(): void {
        const current = notifScope.toastItems
        if (current.length === 0) return
        notifScope.toastItems = []
        for (let i = 0; i < current.length; i++) {
            const entry = current[i]
            if (entry && entry.isTransient && entry.notif) {
                try { entry.notif.expire() } catch (e) {}
            }
        }
    }

    function hideToast(uid): void {
        let removed = null
        const next = []
        for (let i = 0; i < notifScope.toastItems.length; i++) {
            const item = notifScope.toastItems[i]
            if (item.uid === uid) {
                removed = item
            } else {
                next.push(item)
            }
        }
        notifScope.toastItems = next
        if (removed && removed.isTransient && removed.notif) {
            try { removed.notif.expire() } catch (e) {}
        }
    }

    function handleClosed(uid): void {
        const nextToasts = notifScope.toastItems.filter(item => item.uid !== uid)
        if (nextToasts.length !== notifScope.toastItems.length) {
            notifScope.toastItems = nextToasts
        }
        const nextHist = notifScope.historyItems.filter(item => item.uid !== uid)
        if (nextHist.length !== notifScope.historyItems.length) {
            notifScope.historyItems = nextHist
        }
    }

    function dismissItem(uid): void {
        let target = null
        for (let i = 0; i < notifScope.historyItems.length; i++) {
            if (notifScope.historyItems[i].uid === uid) {
                target = notifScope.historyItems[i]
                break
            }
        }
        if (!target) {
            for (let j = 0; j < notifScope.toastItems.length; j++) {
                if (notifScope.toastItems[j].uid === uid) {
                    target = notifScope.toastItems[j]
                    break
                }
            }
        }
        notifScope.handleClosed(uid)
        if (target && target.notif) {
            try { target.notif.dismiss() } catch (e) {}
        }
    }

    function clearAll(): void {
        const prevHist = notifScope.historyItems
        const prevToasts = notifScope.toastItems
        notifScope.toastItems = []
        notifScope.historyItems = []
        for (let i = 0; i < prevHist.length; i++) {
            if (prevHist[i] && prevHist[i].notif) {
                try { prevHist[i].notif.dismiss() } catch (e) {}
            }
        }
        for (let j = 0; j < prevToasts.length; j++) {
            if (prevToasts[j] && prevToasts[j].isTransient && prevToasts[j].notif) {
                try { prevToasts[j].notif.dismiss() } catch (e) {}
            }
        }
    }

    function invokeAction(uid, actionObj): void {
        if (!actionObj) return
        try { actionObj.invoke() } catch (e) {}
        notifScope.hideToast(uid)
    }

    NotificationServer {
        id: server
        keepOnReload: true
        persistenceSupported: true
        bodySupported: true
        bodyMarkupSupported: true
        actionsSupported: true
        imageSupported: true

        onNotification: notif => {
            if (!notif) return
            notif.tracked = true

            const uid = notifScope.nextUid
            notifScope.nextUid = uid + 1
            const isTransient = !!notif.transient

            const entry = {
                uid: uid,
                notifId: notif.id,
                notif: notif,
                isTransient: isTransient,
                timeStr: notifScope.formatNow(),
                timeoutMs: notifScope.calcTimeoutMs(notif)
            }

            try {
                notif.closed.connect(function() {
                    notifScope.handleClosed(uid)
                })
            } catch (e) {}

            if (!isTransient) {
                // Si reemplaza una notificación previa con el mismo ID, actualizarla en su lugar
                const filtered = notifScope.historyItems.filter(it => it.notifId !== notif.id)
                const nextHist = [entry].concat(filtered)
                while (nextHist.length > notifScope.maxHistory) {
                    const evicted = nextHist.pop()
                    if (evicted && evicted.notif && evicted.notif !== notif) {
                        try { evicted.notif.dismiss() } catch (e) {}
                    }
                }
                notifScope.historyItems = nextHist
            }

            if (!notifScope.dnd && !notifScope.panelOpen) {
                const filteredToasts = notifScope.toastItems.filter(it => it.notifId !== notif.id)
                const nextToasts = [entry].concat(filteredToasts)
                while (nextToasts.length > notifScope.maxToasts) {
                    const dropped = nextToasts.pop()
                    if (dropped && dropped.isTransient && dropped.notif && dropped.notif !== notif) {
                        try { dropped.notif.expire() } catch (e) {}
                    }
                }
                notifScope.toastItems = nextToasts
            } else if (isTransient) {
                try { notif.expire() } catch (e) {}
            }
        }
    }

    // --- Tarjeta reutilizable de notificación (Toast e Historial) ------------
    component NotifCard: Rectangle {
        id: card
        required property var entry
        property bool isToast: false

        readonly property var notif: entry ? entry.notif : null
        readonly property bool isCritical: notif ? (notif.urgency === NotificationUrgency.Critical) : false
        readonly property string appLabel: (notif && notif.appName && notif.appName.length > 0) ? notif.appName : "Sistema"
        readonly property string titleText: {
            const s = notif ? notifScope.cleanText(notif.summary) : ""
            return s.length > 0 ? s : card.appLabel
        }
        readonly property string bodyText: notif ? notifScope.cleanText(notif.body) : ""
        readonly property string imgSource: notifScope.resolveImage(notif)
        readonly property var actionList: (notif && notif.actions) ? notif.actions : []

        width: 356
        implicitHeight: innerCol.implicitHeight + 24
        height: implicitHeight
        radius: isToast ? 18 : notifScope.theme.radiusCard
        color: isToast ? notifScope.theme.panelBg : notifScope.theme.cardBg
        border.width: 1
        border.color: card.isCritical
            ? Qt.rgba(224 / 255, 108 / 255, 117 / 255, 0.58)
            : (isToast ? notifScope.theme.borderHover : notifScope.theme.borderSubtle)

        HoverHandler {
            id: cardHover
        }

        // Brillo especular superior en toasts flotantes
        Rectangle {
            visible: card.isToast
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.margins: 1
            height: 28
            radius: card.radius - 1
            gradient: Gradient {
                GradientStop { position: 0.0; color: notifScope.theme.sheenTop }
                GradientStop { position: 1.0; color: notifScope.theme.sheenZero }
            }
        }

        Timer {
            id: toastTimer
            interval: (card.entry && card.entry.timeoutMs > 0) ? card.entry.timeoutMs : 5000
            repeat: false
            running: card.isToast && card.entry && card.entry.timeoutMs > 0 && !cardHover.hovered
            onTriggered: {
                if (card.entry) notifScope.hideToast(card.entry.uid)
            }
        }

        Column {
            id: innerCol
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.margins: 12
            spacing: 8

            Row {
                width: parent.width
                spacing: 10

                // Ícono / imagen de la notificación
                Rectangle {
                    width: 36
                    height: 36
                    radius: 10
                    color: card.isCritical
                        ? Qt.rgba(224 / 255, 108 / 255, 117 / 255, 0.16)
                        : Qt.rgba(215 / 255, 225 / 255, 240 / 255, 0.08)
                    border.width: 1
                    border.color: card.isCritical
                        ? Qt.rgba(224 / 255, 108 / 255, 117 / 255, 0.36)
                        : notifScope.theme.borderSubtle

                    Image {
                        id: notifImg
                        anchors.fill: parent
                        anchors.margins: 5
                        visible: card.imgSource.length > 0 && status === Image.Ready
                        source: card.imgSource
                        fillMode: Image.PreserveAspectFit
                        asynchronous: true
                        sourceSize.width: 64
                        sourceSize.height: 64
                    }

                    Text {
                        anchors.centerIn: parent
                        visible: !notifImg.visible
                        text: card.isCritical ? "󰀦" : "󰂚"
                        color: card.isCritical ? notifScope.theme.red : notifScope.theme.blue
                        font.family: notifScope.theme.iconFont
                        font.pixelSize: 16
                    }
                }

                Column {
                    width: parent.width - 36 - 26 - 20
                    spacing: 3

                    Row {
                        width: parent.width
                        spacing: 6

                        Text {
                            text: card.appLabel
                            color: card.isCritical ? notifScope.theme.red : notifScope.theme.muted
                            font.family: notifScope.theme.uiFont
                            font.pixelSize: 11
                            font.weight: Font.DemiBold
                            elide: Text.ElideRight
                            width: Math.min(implicitWidth, parent.width - 44)
                        }

                        Text {
                            text: card.entry ? ("· " + card.entry.timeStr) : ""
                            color: notifScope.theme.muted
                            font.family: notifScope.theme.uiFont
                            font.pixelSize: 11
                        }
                    }

                    Text {
                        width: parent.width
                        text: card.titleText
                        color: notifScope.theme.text
                        font.family: notifScope.theme.uiFont
                        font.pixelSize: 13
                        font.weight: Font.DemiBold
                        wrapMode: Text.Wrap
                        maximumLineCount: 2
                        elide: Text.ElideRight
                    }

                    Text {
                        visible: card.bodyText.length > 0
                        width: parent.width
                        text: card.bodyText
                        color: notifScope.theme.textSoft
                        font.family: notifScope.theme.uiFont
                        font.pixelSize: 12
                        wrapMode: Text.Wrap
                        maximumLineCount: card.isToast ? 3 : 5
                        elide: Text.ElideRight
                    }
                }

                // Botón cerrar / descartar
                Rectangle {
                    id: closeBtn
                    width: 24
                    height: 24
                    radius: 12
                    color: closeArea.containsMouse
                        ? Qt.rgba(224 / 255, 108 / 255, 117 / 255, 0.20)
                        : Qt.rgba(215 / 255, 225 / 255, 240 / 255, 0.05)

                    Behavior on color { ColorAnimation { duration: 140 } }

                    Text {
                        anchors.centerIn: parent
                        text: "󰅖"
                        color: closeArea.containsMouse ? notifScope.theme.red : notifScope.theme.muted
                        font.family: notifScope.theme.iconFont
                        font.pixelSize: 12
                    }

                    MouseArea {
                        id: closeArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (!card.entry) return
                            if (card.isToast) {
                                notifScope.hideToast(card.entry.uid)
                            } else {
                                notifScope.dismissItem(card.entry.uid)
                            }
                        }
                    }
                }
            }

            // Botones de acción D-Bus (si la notificación los provee)
            Flow {
                visible: card.actionList && card.actionList.length > 0
                width: parent.width
                spacing: 6

                Repeater {
                    model: card.actionList

                    delegate: Rectangle {
                        id: actPill
                        required property var modelData
                        readonly property string actLabel: (modelData && modelData.text && modelData.text.length > 0)
                            ? modelData.text
                            : ((modelData && modelData.identifier) ? modelData.identifier : "Abrir")

                        width: Math.min(innerCol.width, Math.max(68, actTxt.implicitWidth + 20))
                        height: 26
                        radius: 13
                        color: actArea.containsMouse
                            ? notifScope.theme.accent
                            : Qt.rgba(215 / 255, 225 / 255, 240 / 255, 0.09)
                        border.width: 1
                        border.color: actArea.containsMouse
                            ? notifScope.theme.accentHover
                            : notifScope.theme.borderHover

                        Behavior on color { ColorAnimation { duration: 140 } }

                        Text {
                            id: actTxt
                            anchors.centerIn: parent
                            width: parent.width - 14
                            horizontalAlignment: Text.AlignHCenter
                            text: actPill.actLabel
                            color: actArea.containsMouse ? notifScope.theme.accentText : notifScope.theme.text
                            font.family: notifScope.theme.uiFont
                            font.pixelSize: 11
                            font.weight: Font.Medium
                            elide: Text.ElideRight
                        }

                        MouseArea {
                            id: actArea
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (card.entry) {
                                    notifScope.invokeAction(card.entry.uid, actPill.modelData)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // --- Ventana de Toasts flotantes (0 superficies cuando no hay toasts) ----
    Loader {
        id: toastLoader
        active: notifScope.toastItems.length > 0 && !notifScope.dnd && !notifScope.panelOpen
        asynchronous: true

        sourceComponent: PanelWindow {
            id: toastWin
            color: "transparent"
            exclusionMode: ExclusionMode.Ignore

            anchors {
                top: true
                right: true
                bottom: true
                left: true
            }

            WlrLayershell.namespace: "qs-notifications"
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

            mask: Region {
                item: toastColumn
            }

            Column {
                id: toastColumn
                anchors.top: parent.top
                anchors.right: parent.right
                anchors.topMargin: 52
                anchors.rightMargin: 14
                width: 356
                spacing: 8

                Repeater {
                    model: notifScope.toastItems

                    delegate: NotifCard {
                        required property var modelData
                        entry: modelData
                        isToast: true
                    }
                }
            }
        }
    }

    // --- Centro de Notificaciones / Historial desplegable (Loader bajo demanda)
    Loader {
        id: panelLoader
        active: notifScope.panelOpen
        asynchronous: true

        sourceComponent: PanelWindow {
            id: histWin
            color: "transparent"
            exclusionMode: ExclusionMode.Ignore

            anchors {
                top: true
                bottom: true
                left: true
                right: true
            }

            WlrLayershell.namespace: "qs-notifications"
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand

            // Clic fuera cierra el panel (transparente alpha=0 -> ignore_alpha=0.2 no desenfoca el fondo)
            MouseArea {
                anchors.fill: parent
                onClicked: notifScope.closePanel()
            }

            Rectangle {
                id: historyCard
                anchors.top: parent.top
                anchors.right: parent.right
                anchors.topMargin: 52
                anchors.rightMargin: 14
                width: 384
                height: Math.min(parent.height - 68, Math.max(240, headerItem.height + (notifScope.count > 0 ? Math.min(460, histList.contentHeight) : 148) + 36))
                radius: notifScope.theme.radiusOuter
                color: notifScope.theme.panelBg
                border.width: 1
                border.color: notifScope.theme.rimLight
                focus: true

                opacity: 0.0
                scale: 0.975
                transformOrigin: Item.TopRight

                Component.onCompleted: {
                    historyCard.forceActiveFocus()
                    panelInAnim.start()
                }

                Keys.onEscapePressed: notifScope.closePanel()

                ParallelAnimation {
                    id: panelInAnim
                    NumberAnimation { target: historyCard; property: "opacity"; to: 1.0; duration: 130; easing.type: Easing.OutCubic }
                    NumberAnimation { target: historyCard; property: "scale"; to: 1.0; duration: 130; easing.type: Easing.OutCubic }
                }

                // Absorber clics dentro de la tarjeta para que no cierren el panel
                MouseArea {
                    anchors.fill: parent
                }

                // Brillo especular superior
                Rectangle {
                    anchors.top: parent.top
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.margins: 1
                    height: 36
                    radius: historyCard.radius - 1
                    gradient: Gradient {
                        GradientStop { position: 0.0; color: notifScope.theme.sheenTop }
                        GradientStop { position: 1.0; color: notifScope.theme.sheenZero }
                    }
                }

                Column {
                    anchors.fill: parent
                    anchors.margins: 14
                    spacing: 12

                    // Encabezado: título + contador + DND + Limpiar todo
                    Item {
                        id: headerItem
                        width: parent.width
                        height: 30

                        Row {
                            anchors.left: parent.left
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 8

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: notifScope.dnd ? "󰂛" : "󰂚"
                                color: notifScope.dnd ? notifScope.theme.red : notifScope.theme.blue
                                font.family: notifScope.theme.iconFont
                                font.pixelSize: 16
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "Notificaciones"
                                color: notifScope.theme.text
                                font.family: notifScope.theme.uiFont
                                font.pixelSize: 15
                                font.weight: Font.DemiBold
                            }

                            Rectangle {
                                visible: notifScope.count > 0
                                anchors.verticalCenter: parent.verticalCenter
                                width: Math.max(22, badgeTxt.implicitWidth + 10)
                                height: 20
                                radius: 10
                                color: notifScope.theme.blue

                                Text {
                                    id: badgeTxt
                                    anchors.centerIn: parent
                                    text: String(notifScope.count)
                                    color: "#000000"
                                    font.family: notifScope.theme.iconFont
                                    font.pixelSize: 11
                                    font.weight: Font.DemiBold
                                }
                            }
                        }

                        Row {
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 6

                            // Toggle No Molestar
                            Rectangle {
                                width: dndRow.implicitWidth + 16
                                height: 26
                                radius: 13
                                color: notifScope.dnd
                                    ? Qt.rgba(224 / 255, 108 / 255, 117 / 255, dndBtnArea.containsMouse ? 0.28 : 0.18)
                                    : (dndBtnArea.containsMouse ? notifScope.theme.cardHover : notifScope.theme.cardBg)
                                border.width: 1
                                border.color: notifScope.dnd
                                    ? notifScope.theme.red
                                    : notifScope.theme.borderSubtle

                                Row {
                                    id: dndRow
                                    anchors.centerIn: parent
                                    spacing: 4

                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: notifScope.dnd ? "󰂛" : "󰂚"
                                        color: notifScope.dnd ? notifScope.theme.red : notifScope.theme.muted
                                        font.family: notifScope.theme.iconFont
                                        font.pixelSize: 12
                                    }

                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: "DND"
                                        color: notifScope.dnd ? notifScope.theme.red : notifScope.theme.text
                                        font.family: notifScope.theme.uiFont
                                        font.pixelSize: 11
                                        font.weight: notifScope.dnd ? Font.DemiBold : Font.Medium
                                    }
                                }

                                MouseArea {
                                    id: dndBtnArea
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: notifScope.toggleDnd()
                                }
                            }

                            // Botón Limpiar todo
                            Rectangle {
                                visible: notifScope.count > 0
                                width: clrTxt.implicitWidth + 18
                                height: 26
                                radius: 13
                                color: clrBtnArea.containsMouse
                                    ? Qt.rgba(224 / 255, 108 / 255, 117 / 255, 0.20)
                                    : notifScope.theme.cardBg
                                border.width: 1
                                border.color: clrBtnArea.containsMouse
                                    ? Qt.rgba(224 / 255, 108 / 255, 117 / 255, 0.45)
                                    : notifScope.theme.borderSubtle

                                Text {
                                    id: clrTxt
                                    anchors.centerIn: parent
                                    text: "Limpiar todo"
                                    color: clrBtnArea.containsMouse ? notifScope.theme.red : notifScope.theme.muted
                                    font.family: notifScope.theme.uiFont
                                    font.pixelSize: 11
                                    font.weight: Font.Medium
                                }

                                MouseArea {
                                    id: clrBtnArea
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: notifScope.clearAll()
                                }
                            }
                        }
                    }

                    // Estado vacío
                    Item {
                        visible: notifScope.count === 0
                        width: parent.width
                        height: 148

                        Column {
                            anchors.centerIn: parent
                            spacing: 8

                            Text {
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: notifScope.dnd ? "󰂛" : "󰂜"
                                color: notifScope.dnd ? notifScope.theme.red : notifScope.theme.muted
                                font.family: notifScope.theme.iconFont
                                font.pixelSize: 28
                            }

                            Text {
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: notifScope.dnd ? "Modo No Molestar activo" : "Todo al día"
                                color: notifScope.theme.text
                                font.family: notifScope.theme.uiFont
                                font.pixelSize: 13
                                font.weight: Font.Medium
                            }

                            Text {
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: notifScope.dnd
                                    ? "Las alertas emergentes están silenciadas"
                                    : "No tienes notificaciones pendientes"
                                color: notifScope.theme.muted
                                font.family: notifScope.theme.uiFont
                                font.pixelSize: 11
                            }
                        }
                    }

                    // Lista desplazable de notificaciones (máx 50 en memoria)
                    ListView {
                        id: histList
                        visible: notifScope.count > 0
                        width: parent.width
                        height: parent.height - headerItem.height - 12
                        clip: true
                        spacing: 8
                        boundsBehavior: Flickable.StopAtBounds
                        model: notifScope.historyItems

                        delegate: NotifCard {
                            required property var modelData
                            width: histList.width
                            entry: modelData
                            isToast: false
                        }
                    }
                }
            }
        }
    }
}
