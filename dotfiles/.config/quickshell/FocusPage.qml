// -----------------------------------------------------------------------------
// dotfiles/.config/quickshell/FocusPage.qml
// Página 2 (Enfoque): Calendario mensual en español + Pomodoro con anillo
// circular (corre en segundo plano + notify.sh) + To-Do persistente en
// ~/.local/share/quickshell/todos.json.
// -----------------------------------------------------------------------------
import QtQuick
import Quickshell
import Quickshell.Io

Row {
    id: fp
    required property Theme theme
    required property string configDir

    // Estado expuesto a Dashboard.qml
    signal escapeFromInput()
    readonly property bool inputFocused: todoInput.activeFocus
    property bool pomoRunning: false
    property bool pomoFinishedFlash: false

    function clearInputFocus(): void {
        todoInput.focus = false
    }

    spacing: 18

    // --- Directorio persistente (~/.local/share/quickshell) ------------------
    readonly property string dataDir: {
        const xdg = Quickshell.env("XDG_DATA_HOME")
        const base = (xdg && xdg.length > 0) ? xdg : (Quickshell.env("HOME") + "/.local/share")
        return base + "/quickshell"
    }
    readonly property string todosPath: dataDir + "/todos.json"
    property bool dataReady: false

    Process {
        id: mkdirProc
        running: true
        command: ["bash", "-c", "mkdir -p \"$1\" && { [ -f \"$2\" ] || printf '[]\\n' > \"$2\"; }", "_", fp.dataDir, fp.todosPath]
        onExited: {
            fp.dataReady = true
            todosFile.reload()
        }
    }

    Process {
        id: notifyProc
    }

    function sendNotification(title, body) {
        notifyProc.command = [fp.configDir + "/scripts/notify.sh", title, body]
        notifyProc.running = true
    }

    // --- Estado del calendario (español explícito) ---------------------------
    readonly property var esMonthsFull: [
        "Enero", "Febrero", "Marzo", "Abril", "Mayo", "Junio",
        "Julio", "Agosto", "Septiembre", "Octubre", "Noviembre", "Diciembre"
    ]
    readonly property var esWeekdays: ["L", "M", "X", "J", "V", "S", "D"]
    readonly property date todayDate: new Date()
    property int calYear: todayDate.getFullYear()
    property int calMonth: todayDate.getMonth() // 0..11

    readonly property var calendarCells: {
        const cells = []
        const first = new Date(fp.calYear, fp.calMonth, 1)
        // Lunes = 0 .. Domingo = 6
        const lead = (first.getDay() + 6) % 7
        const daysInMonth = new Date(fp.calYear, fp.calMonth + 1, 0).getDate()
        const daysInPrev = new Date(fp.calYear, fp.calMonth, 0).getDate()
        const now = new Date()
        const isCurrentMonth = (fp.calYear === now.getFullYear() && fp.calMonth === now.getMonth())

        for (let i = 0; i < 42; i++) {
            const idx = i - lead + 1
            if (idx < 1) {
                cells.push({ day: daysInPrev + idx, inMonth: false, isToday: false })
            } else if (idx > daysInMonth) {
                cells.push({ day: idx - daysInMonth, inMonth: false, isToday: false })
            } else {
                cells.push({ day: idx, inMonth: true, isToday: isCurrentMonth && idx === now.getDate() })
            }
        }
        return cells
    }

    function shiftMonth(delta) {
        let m = fp.calMonth + delta
        let y = fp.calYear
        if (m < 0) {
            m = 11
            y -= 1
        } else if (m > 11) {
            m = 0
            y += 1
        }
        fp.calYear = y
        fp.calMonth = m
    }

    function jumpToday() {
        const now = new Date()
        fp.calYear = now.getFullYear()
        fp.calMonth = now.getMonth()
    }

    // --- Estado del Pomodoro (independiente de dashboard.open) ---------------
    property int pomoModeMin: 25 // 25 | 5 | 15
    property int pomoTotalSec: 25 * 60
    property int pomoRemSec: 25 * 60

    readonly property color pomoAccent: fp.pomoModeMin === 25
        ? fp.theme.accent
        : (fp.pomoModeMin === 5 ? "#b4c0d0" : "#9aa8bc")
    readonly property string pomoModeLabel: fp.pomoModeMin === 25
        ? "Enfoque"
        : (fp.pomoModeMin === 5 ? "Descanso corto" : "Descanso largo")
    readonly property real pomoProgress: fp.pomoTotalSec > 0
        ? Math.max(0.0, Math.min(1.0, (fp.pomoTotalSec - fp.pomoRemSec) / fp.pomoTotalSec))
        : 0.0
    readonly property string pomoTimeText: {
        const m = Math.floor(fp.pomoRemSec / 60)
        const s = fp.pomoRemSec % 60
        return String(m).padStart(2, "0") + ":" + String(s).padStart(2, "0")
    }

    function setPomoMode(minutes) {
        fp.pomoRunning = false
        fp.pomoFinishedFlash = false
        fp.pomoModeMin = minutes
        fp.pomoTotalSec = minutes * 60
        fp.pomoRemSec = minutes * 60
        ringCanvas.requestPaint()
    }

    function resetPomo() {
        fp.pomoRunning = false
        fp.pomoFinishedFlash = false
        fp.pomoRemSec = fp.pomoTotalSec
        ringCanvas.requestPaint()
    }

    onPomoRemSecChanged: ringCanvas.requestPaint()
    onPomoAccentChanged: ringCanvas.requestPaint()

    Timer {
        id: pomoTimer
        interval: 1000
        running: fp.pomoRunning
        repeat: true
        onTriggered: {
            if (fp.pomoRemSec > 1) {
                fp.pomoRemSec -= 1
            } else {
                fp.pomoRemSec = 0
                fp.pomoRunning = false
                fp.pomoFinishedFlash = true
                const msg = fp.pomoModeMin === 25
                    ? "Sesión de enfoque de 25 min completada. Tómate un respiro."
                    : "Descanso de " + fp.pomoModeMin + " min terminado. Listo para volver."
                fp.sendNotification("Pomodoro · " + fp.pomoModeLabel, msg)
            }
        }
    }

    // --- Persistencia de To-Do (~/.local/share/quickshell/todos.json) --------
    property var todos: []
    property bool todosLoaded: false

    readonly property int pendingTodoCount: {
        let c = 0
        for (let i = 0; i < fp.todos.length; i++) {
            if (!fp.todos[i].done) c++
        }
        return c
    }

    FileView {
        id: todosFile
        path: fp.dataReady ? fp.todosPath : ""
        atomicWrites: true
        blockLoading: false

        onLoaded: {
            const raw = todosFile.text().trim()
            if (raw.length > 0) {
                try {
                    const parsed = JSON.parse(raw)
                    if (Array.isArray(parsed)) {
                        fp.todos = parsed
                    }
                } catch (e) {}
            }
            fp.todosLoaded = true
        }

        onLoadFailed: {
            fp.todosLoaded = true
        }
    }

    function saveTodos() {
        todosFile.setText(JSON.stringify(fp.todos, null, 2))
    }

    function addTodo(text) {
        const clean = text.trim()
        if (clean.length === 0) return
        const next = fp.todos.slice()
        next.unshift({ id: Date.now() + Math.floor(Math.random() * 1000), text: clean, done: false })
        fp.todos = next
        fp.saveTodos()
    }

    function toggleTodo(index) {
        if (index < 0 || index >= fp.todos.length) return
        const next = fp.todos.slice()
        next[index] = {
            id: next[index].id,
            text: next[index].text,
            done: !next[index].done
        }
        fp.todos = next
        fp.saveTodos()
    }

    function removeTodo(index) {
        if (index < 0 || index >= fp.todos.length) return
        const next = fp.todos.slice()
        next.splice(index, 1)
        fp.todos = next
        fp.saveTodos()
    }

    // =========================================================================
    // COLUMNA IZQUIERDA: Calendario mensual en español
    // =========================================================================
    Rectangle {
        width: (parent.width - 36) * 0.34
        height: parent.height
        radius: fp.theme.radiusCard
        color: fp.theme.cardBg
        border.width: 1
        border.color: fp.theme.borderSubtle

        Column {
            anchors.fill: parent
            anchors.margins: 18
            spacing: 12

            // Encabezado mes + navegación
            Item {
                width: parent.width
                height: 30

                Text {
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter
                    text: fp.esMonthsFull[fp.calMonth] + " " + fp.calYear
                    color: fp.theme.text
                    font.family: fp.theme.uiFont
                    font.pixelSize: 15
                    font.weight: Font.DemiBold
                    font.letterSpacing: 0.1

                    MouseArea {
                        anchors.fill: parent
                        anchors.margins: -4
                        cursorShape: Qt.PointingHandCursor
                        onClicked: fp.jumpToday()
                    }
                }

                Row {
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 6

                    Repeater {
                        model: [
                            { icon: "󰅁", delta: -1 },
                            { icon: "󰅂", delta: 1 }
                        ]
                        delegate: Rectangle {
                            id: navBtn
                            required property var modelData
                            width: 28
                            height: 28
                            radius: 14
                            color: navArea.containsMouse ? fp.theme.cardHover : Qt.rgba(255 / 255, 255 / 255, 255 / 255, 0.05)

                            Text {
                                anchors.centerIn: parent
                                text: navBtn.modelData.icon
                                color: navArea.containsMouse ? fp.theme.text : fp.theme.muted
                                font.family: fp.theme.iconFont
                                font.pixelSize: 14
                            }

                            MouseArea {
                                id: navArea
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: fp.shiftMonth(navBtn.modelData.delta)
                            }
                        }
                    }
                }
            }

            // Días de la semana (L M X J V S D)
            Grid {
                id: weekdayGrid
                width: parent.width
                columns: 7
                readonly property real cellW: width / 7

                Repeater {
                    model: fp.esWeekdays
                    delegate: Item {
                        id: wdCell
                        required property string modelData
                        required property int index
                        width: weekdayGrid.cellW
                        height: 24

                        Text {
                            anchors.centerIn: parent
                            text: wdCell.modelData
                            color: wdCell.index >= 5 ? fp.theme.textSoft : fp.theme.muted
                            font.family: fp.theme.uiFont
                            font.pixelSize: 11
                            font.weight: Font.DemiBold
                        }
                    }
                }
            }

            // Matriz 6x7 del mes
            Grid {
                id: calGrid
                width: parent.width
                columns: 7
                rowSpacing: 4
                readonly property real cellW: width / 7

                Repeater {
                    model: fp.calendarCells
                    delegate: Item {
                        id: dayCell
                        required property var modelData
                        width: calGrid.cellW
                        height: 36

                        Rectangle {
                            anchors.centerIn: parent
                            width: 30
                            height: 30
                            radius: 15
                            color: dayCell.modelData.isToday ? fp.theme.blue : "transparent"

                            Text {
                                anchors.centerIn: parent
                                text: String(dayCell.modelData.day)
                                color: dayCell.modelData.isToday
                                    ? "#000000"
                                    : (dayCell.modelData.inMonth ? fp.theme.text : Qt.rgba(fp.theme.muted.r, fp.theme.muted.g, fp.theme.muted.b, 0.28))
                                font.family: fp.theme.uiFont
                                font.pixelSize: 12
                                font.weight: dayCell.modelData.isToday ? Font.DemiBold : Font.Normal
                            }
                        }
                    }
                }
            }
        }
    }

    // =========================================================================
    // COLUMNA CENTRO: Pomodoro con anillo circular (Canvas)
    // =========================================================================
    Rectangle {
        width: (parent.width - 36) * 0.30
        height: parent.height
        radius: fp.theme.radiusCard
        color: fp.theme.cardBg
        border.width: 1
        border.color: fp.theme.borderSubtle

        Column {
            anchors.centerIn: parent
            width: parent.width - 28
            spacing: 14

            // Anillo circular de progreso
            Item {
                anchors.horizontalCenter: parent.horizontalCenter
                width: 174
                height: 174

                Canvas {
                    id: ringCanvas
                    anchors.fill: parent
                    antialiasing: true

                    onPaint: {
                        const ctx = getContext("2d")
                        ctx.reset()
                        const w = width
                        const h = height
                        const cx = w / 2
                        const cy = h / 2
                        const rad = Math.min(cx, cy) - 10
                        const start = -Math.PI / 2

                        // Pista de fondo
                        ctx.beginPath()
                        ctx.arc(cx, cy, rad, 0, Math.PI * 2)
                        ctx.strokeStyle = "rgba(255, 255, 255, 0.08)"
                        ctx.lineWidth = 9
                        ctx.lineCap = "round"
                        ctx.stroke()

                        // Progreso transcurrido
                        const frac = fp.pomoProgress
                        if (frac > 0.002) {
                            ctx.beginPath()
                            ctx.arc(cx, cy, rad, start, start + Math.PI * 2 * frac)
                            const c = fp.pomoAccent
                            ctx.strokeStyle = Qt.rgba(c.r, c.g, c.b, 0.95).toString()
                            ctx.lineWidth = 9
                            ctx.lineCap = "round"
                            ctx.stroke()
                        } else if (fp.pomoRunning) {
                            // Pequeño punto inicial al arrancar
                            ctx.beginPath()
                            ctx.arc(cx, cy, rad, start, start + 0.04)
                            const c = fp.pomoAccent
                            ctx.strokeStyle = Qt.rgba(c.r, c.g, c.b, 0.95).toString()
                            ctx.lineWidth = 9
                            ctx.lineCap = "round"
                            ctx.stroke()
                        }
                    }

                    Component.onCompleted: requestPaint()
                }

                Column {
                    anchors.centerIn: parent
                    spacing: 2

                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: fp.pomoTimeText
                        color: fp.pomoFinishedFlash ? fp.theme.teal : fp.theme.text
                        font.family: fp.theme.iconFont
                        font.pixelSize: 32
                        font.weight: Font.DemiBold
                    }

                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: fp.pomoFinishedFlash ? "Completado" : fp.pomoModeLabel
                        color: fp.pomoFinishedFlash ? fp.theme.teal : fp.pomoAccent
                        font.family: fp.theme.uiFont
                        font.pixelSize: 11
                        font.weight: Font.Medium
                        font.letterSpacing: 0.3
                    }
                }
            }

            // Modos 25m / 5m / 15m
            Row {
                anchors.horizontalCenter: parent.horizontalCenter
                spacing: 8

                Repeater {
                    model: [25, 5, 15]
                    delegate: Rectangle {
                        id: modePill
                        required property int modelData
                        readonly property bool selected: fp.pomoModeMin === modePill.modelData
                        width: 52
                        height: 28
                        radius: 14
                        color: modePill.selected
                            ? Qt.rgba(fp.pomoAccent.r, fp.pomoAccent.g, fp.pomoAccent.b, 0.22)
                            : (mArea.containsMouse ? fp.theme.cardHover : Qt.rgba(255 / 255, 255 / 255, 255 / 255, 0.05))
                        border.width: modePill.selected ? 1 : 0
                        border.color: Qt.rgba(fp.pomoAccent.r, fp.pomoAccent.g, fp.pomoAccent.b, 0.55)

                        Text {
                            anchors.centerIn: parent
                            text: modePill.modelData + "m"
                            color: modePill.selected ? fp.pomoAccent : fp.theme.muted
                            font.family: fp.theme.uiFont
                            font.pixelSize: 12
                            font.weight: modePill.selected ? Font.DemiBold : Font.Medium
                        }

                        MouseArea {
                            id: mArea
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: fp.setPomoMode(modePill.modelData)
                        }
                    }
                }
            }

            // Controles Iniciar/Pausar + Reiniciar
            Row {
                anchors.horizontalCenter: parent.horizontalCenter
                spacing: 10

                Rectangle {
                    width: 118
                    height: 38
                    radius: 19
                    color: startArea.containsMouse
                        ? fp.theme.lavender
                        : fp.pomoAccent

                    Behavior on color { ColorAnimation { duration: 140 } }

                    Row {
                        anchors.centerIn: parent
                        spacing: 7

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: fp.pomoRunning ? "󰏤" : "󰐊"
                            color: "#000000"
                            font.family: fp.theme.iconFont
                            font.pixelSize: 15
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: fp.pomoRunning ? "Pausar" : "Iniciar"
                            color: "#000000"
                            font.family: fp.theme.uiFont
                            font.pixelSize: 13
                            font.weight: Font.DemiBold
                        }
                    }

                    MouseArea {
                        id: startArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (fp.pomoRemSec <= 0) {
                                fp.pomoRemSec = fp.pomoTotalSec
                            }
                            fp.pomoFinishedFlash = false
                            fp.pomoRunning = !fp.pomoRunning
                            ringCanvas.requestPaint()
                        }
                    }
                }

                Rectangle {
                    width: 38
                    height: 38
                    radius: 19
                    color: rstArea.containsMouse
                        ? fp.theme.cardHover
                        : Qt.rgba(255 / 255, 255 / 255, 255 / 255, 0.06)

                    Text {
                        anchors.centerIn: parent
                        text: "󰜉"
                        color: rstArea.containsMouse ? fp.theme.text : fp.theme.muted
                        font.family: fp.theme.iconFont
                        font.pixelSize: 16
                    }

                    MouseArea {
                        id: rstArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: fp.resetPomo()
                    }
                }
            }
        }
    }

    // =========================================================================
    // COLUMNA DERECHA: Tareas rápidas (To-Do) persistentes
    // =========================================================================
    Rectangle {
        width: (parent.width - 36) * 0.36
        height: parent.height
        radius: fp.theme.radiusCard
        color: fp.theme.cardBg
        border.width: 1
        border.color: fp.theme.borderSubtle

        Column {
            anchors.fill: parent
            anchors.margins: 18
            spacing: 12

            // Cabecera
            Item {
                width: parent.width
                height: 24

                Row {
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 8

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "󰄲"
                        color: fp.theme.blue
                        font.family: fp.theme.iconFont
                        font.pixelSize: 16
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "Tareas"
                        color: fp.theme.text
                        font.family: fp.theme.uiFont
                        font.pixelSize: 15
                        font.weight: Font.DemiBold
                    }
                }

                Rectangle {
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.max(26, tCountTxt.implicitWidth + 12)
                    height: 22
                    radius: 11
                    color: fp.pendingTodoCount > 0 ? fp.theme.blue : fp.theme.trackBg

                    Text {
                        id: tCountTxt
                        anchors.centerIn: parent
                        text: String(fp.pendingTodoCount)
                        color: fp.pendingTodoCount > 0 ? "#000000" : fp.theme.muted
                        font.family: fp.theme.iconFont
                        font.pixelSize: 11
                        font.weight: Font.DemiBold
                    }
                }
            }

            // Campo para añadir tarea con Enter
            Rectangle {
                width: parent.width
                height: 36
                radius: 10
                color: Qt.rgba(6 / 255, 8 / 255, 12 / 255, 0.50)
                border.width: 1
                border.color: todoInput.activeFocus
                    ? fp.theme.borderActive
                    : fp.theme.borderSubtle

                TextInput {
                    id: todoInput
                    anchors.fill: parent
                    anchors.leftMargin: 12
                    anchors.rightMargin: 12
                    verticalAlignment: Text.AlignVCenter
                    color: fp.theme.text
                    selectionColor: Qt.rgba(fp.theme.blue.r, fp.theme.blue.g, fp.theme.blue.b, 0.35)
                    selectedTextColor: fp.theme.text
                    font.family: fp.theme.uiFont
                    font.pixelSize: 12
                    clip: true

                    Keys.onReturnPressed: {
                        fp.addTodo(todoInput.text)
                        todoInput.text = ""
                    }
                    Keys.onEnterPressed: {
                        fp.addTodo(todoInput.text)
                        todoInput.text = ""
                    }
                    Keys.onEscapePressed: event => {
                        todoInput.focus = false
                        fp.escapeFromInput()
                        event.accepted = true
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "Nueva tarea… (Enter)"
                        color: Qt.rgba(fp.theme.muted.r, fp.theme.muted.g, fp.theme.muted.b, 0.58)
                        font.family: fp.theme.uiFont
                        font.pixelSize: 12
                        visible: todoInput.text.length === 0
                    }
                }
            }

            // Lista scrollable de tareas
            Item {
                width: parent.width
                height: parent.height - 84

                Text {
                    anchors.centerIn: parent
                    text: "Sin tareas pendientes"
                    color: Qt.rgba(fp.theme.muted.r, fp.theme.muted.g, fp.theme.muted.b, 0.55)
                    font.family: fp.theme.uiFont
                    font.pixelSize: 12
                    visible: fp.todos.length === 0
                }

                ListView {
                    id: todoList
                    anchors.fill: parent
                    clip: true
                    spacing: 6
                    model: fp.todos

                    delegate: Rectangle {
                        id: todoRow
                        required property var modelData
                        required property int index
                        width: todoList.width
                        height: 38
                        radius: 12
                        color: rowHover.containsMouse
                            ? fp.theme.cardHover
                            : Qt.rgba(255 / 255, 255 / 255, 255 / 255, 0.03)

                        MouseArea {
                            id: rowHover
                            anchors.fill: parent
                            hoverEnabled: true
                            acceptedButtons: Qt.NoButton
                        }

                        Row {
                            anchors.fill: parent
                            anchors.leftMargin: 10
                            anchors.rightMargin: 8
                            spacing: 10

                            // Checkbox circular
                            Rectangle {
                                anchors.verticalCenter: parent.verticalCenter
                                width: 20
                                height: 20
                                radius: 10
                                color: todoRow.modelData.done ? fp.theme.teal : "transparent"
                                border.width: 1.5
                                border.color: todoRow.modelData.done
                                    ? fp.theme.teal
                                    : Qt.rgba(fp.theme.muted.r, fp.theme.muted.g, fp.theme.muted.b, 0.55)

                                Text {
                                    anchors.centerIn: parent
                                    text: "󰄬"
                                    color: "#000000"
                                    font.family: fp.theme.iconFont
                                    font.pixelSize: 12
                                    visible: !!todoRow.modelData.done
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    anchors.margins: -5
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: fp.toggleTodo(todoRow.index)
                                }
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                width: parent.width - 58
                                text: todoRow.modelData.text
                                color: todoRow.modelData.done
                                    ? Qt.rgba(fp.theme.muted.r, fp.theme.muted.g, fp.theme.muted.b, 0.55)
                                    : fp.theme.text
                                font.family: fp.theme.uiFont
                                font.pixelSize: 12
                                font.strikeout: !!todoRow.modelData.done
                                elide: Text.ElideRight

                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: fp.toggleTodo(todoRow.index)
                                }
                            }

                            // Botón borrar (visible al hacer hover o siempre sutil)
                            Rectangle {
                                anchors.verticalCenter: parent.verticalCenter
                                width: 22
                                height: 22
                                radius: 11
                                color: delArea.containsMouse ? Qt.rgba(243 / 255, 139 / 255, 168 / 255, 0.22) : "transparent"
                                opacity: rowHover.containsMouse || delArea.containsMouse ? 1.0 : 0.35

                                Text {
                                    anchors.centerIn: parent
                                    text: "󰅖"
                                    color: delArea.containsMouse ? fp.theme.red : fp.theme.muted
                                    font.family: fp.theme.iconFont
                                    font.pixelSize: 10
                                }

                                MouseArea {
                                    id: delArea
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: fp.removeTodo(todoRow.index)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
