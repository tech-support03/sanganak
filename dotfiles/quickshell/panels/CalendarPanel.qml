// Calendar: big 12-hour time, the date, and a month grid with ISO week
// numbers. Arrows / wheel step months, and the new month slides in from the
// side you stepped towards; clicking the title returns to today. The time's
// digits roll as they change.
import QtQuick
import Quickshell
import "../theme"
import "../ui"

Panel {
    id: p
    panelId: "calendar"
    cardWidth: 300

    SystemClock { id: clock; precision: SystemClock.Seconds }
    property int viewYear: clock.date.getFullYear()
    property int viewMonth: clock.date.getMonth()
    onOpenChanged: if (open) { viewYear = clock.date.getFullYear(); viewMonth = clock.date.getMonth() }

    function step(d) {
        var m = viewMonth + d
        goTo(viewYear + Math.floor(m / 12), ((m % 12) + 12) % 12)
    }
    function goTo(y, m) {
        var d = (y * 12 + m) - (viewYear * 12 + viewMonth)
        if (d === 0) return
        viewYear = y
        viewMonth = m
        monthShift = d > 0 ? 28 : -28
        monthFade = 0
        monthAnim.restart()
    }
    // The month in view slides in from the side it came from.
    property real monthShift: 0
    property real monthFade: 1
    ParallelAnimation {
        id: monthAnim
        NumberAnimation { target: p; property: "monthShift"; to: 0; duration: Theme.animEnter; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOut }
        NumberAnimation { target: p; property: "monthFade"; to: 1; duration: Theme.animMed; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOut }
    }
    function isoWeek(y, m, d) {
        var t = new Date(Date.UTC(y, m, d))
        var day = t.getUTCDay() || 7
        t.setUTCDate(t.getUTCDate() + 4 - day)
        var y0 = new Date(Date.UTC(t.getUTCFullYear(), 0, 1))
        return Math.ceil(((t - y0) / 86400000 + 1) / 7)
    }
    // Monday-first grid: 6 rows × 7, each { d, inMonth, today }.
    readonly property var cells: {
        var first = new Date(viewYear, viewMonth, 1)
        var lead = (first.getDay() + 6) % 7
        var out = []
        for (var i = 0; i < 42; i++) {
            var dt = new Date(viewYear, viewMonth, 1 - lead + i)
            out.push({ d: dt.getDate(), m: dt.getMonth(), y: dt.getFullYear(),
                       inMonth: dt.getMonth() === viewMonth,
                       today: dt.toDateString() === clock.date.toDateString() })
        }
        return out
    }

    Column {
        id: now
        width: parent.width
        spacing: 2
        opacity: nowEnt.t
        transform: Translate { y: nowEnt.offset }
        Entrance { id: nowEnt; item: now }
        FontMetrics { id: bigFm; font.family: Theme.fontMono; font.pixelSize: 34; font.weight: Font.Light }
        FontMetrics { id: smallFm; font.family: Theme.fontMono; font.pixelSize: 13 }
        Row {
            spacing: 6
            RollingText {
                id: bigTime
                text: Qt.formatDateTime(clock.date, "h:mm AP").split(" ")[0]
                pixelSize: 34
                weight: Font.Light
            }
            RollingText {
                anchors.bottom: bigTime.bottom
                anchors.bottomMargin: bigFm.descent - smallFm.descent
                text: Qt.formatDateTime(clock.date, "AP")
                color: Theme.fg2
                pixelSize: 13
            }
        }
        Text {
            text: Qt.formatDateTime(clock.date, "dddd, d MMMM yyyy")
            color: Theme.accentBright
            font.family: Theme.fontSans
            font.pixelSize: 12
        }
    }

    Item {
        id: monthHead
        width: parent.width; height: 26
        opacity: headEnt.t
        transform: Translate { y: headEnt.offset }
        Entrance { id: headEnt; item: monthHead }
        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: Qt.formatDate(new Date(p.viewYear, p.viewMonth, 1), "MMMM yyyy")
            color: Theme.fg0
            font.family: Theme.fontSans
            font.pixelSize: 13
            font.weight: Font.DemiBold
            opacity: p.monthFade
            transform: Translate { x: p.monthShift * 0.5 }
            TapHandler { onTapped: p.goTo(clock.date.getFullYear(), clock.date.getMonth()) }
        }
        Row {
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: 4
            Repeater {
                model: [{ g: "", d: -1 }, { g: "", d: 1 }]
                Rectangle {
                    required property var modelData
                    width: 24; height: 24; radius: 12
                    color: h.hovered ? Theme.hoverFill : "transparent"
                    Behavior on color { ColorAnim { } }
                    scale: arrowTap.pressed ? 0.85 : 1
                    Behavior on scale { Anim { duration: Theme.animFast; easing.bezierCurve: Theme.easeBounce } }
                    Text { anchors.centerIn: parent; text: modelData.g; color: Theme.fg1; font.family: Theme.fontMono; font.pixelSize: 10 }
                    HoverHandler { id: h; cursorShape: Qt.PointingHandCursor }
                    TapHandler { id: arrowTap; onTapped: p.step(modelData.d) }
                }
            }
        }
    }

    Grid {
        id: grid
        columns: 8
        spacing: 2
        opacity: gridEnt.t * p.monthFade
        transform: Translate { x: p.monthShift; y: gridEnt.offset }
        Entrance { id: gridEnt; item: grid }
        readonly property real cell: (parent.width - 7 * spacing) / 8
        Repeater {
            model: ["W", "M", "T", "W", "T", "F", "S", "S"]
            Text {
                required property var modelData
                required property int index
                width: grid.cell; height: 18
                horizontalAlignment: Text.AlignHCenter
                text: modelData
                color: index === 0 ? Theme.fg3 : Theme.fg2
                font.family: Theme.fontSans
                font.pixelSize: 9
            }
        }
        Repeater {
            model: 48
            Item {
                required property int index
                readonly property int row: Math.floor(index / 8)
                readonly property int col: index % 8
                readonly property var c: col === 0 ? p.cells[row * 7] : p.cells[row * 7 + col - 1]
                width: grid.cell; height: 26
                Rectangle {
                    anchors.centerIn: parent
                    width: 26; height: 26; radius: 6
                    visible: col !== 0
                    color: c.today ? Theme.accent : (h2.hovered ? Theme.hoverFill : "transparent")
                    Behavior on color { ColorAnim { } }
                    // Today's marker pops in as the panel opens.
                    scale: c.today ? 0.4 + 0.6 * p.enterT : 1
                    HoverHandler { id: h2 }
                }
                Text {
                    anchors.centerIn: parent
                    text: col === 0 ? p.isoWeek(c.y, c.m, c.d) : c.d
                    color: col === 0 ? Theme.fg3 : (c.today ? Theme.base : (c.inMonth ? Theme.fg0 : Theme.fg3))
                    font.family: Theme.fontMono
                    font.pixelSize: col === 0 ? 9 : 11
                    font.weight: c.today ? Font.Bold : Font.Normal
                }
            }
        }
        WheelHandler { onWheel: function (ev) { p.step(ev.angleDelta.y > 0 ? -1 : 1) } }
    }
}
