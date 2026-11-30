// Vertical 12-hour clock: h / — / mm / AM. Changed digits roll like an
// odometer. Click opens the calendar.
import QtQuick
import Quickshell
import "../../theme"
import "../../ui"

BarButton {
    id: c
    panelId: "calendar"
    glyph: ""
    implicitHeight: col.implicitHeight + 12
    SystemClock { id: clock; precision: SystemClock.Minutes }
    // "h" is only 12-hour when AP is in the same format string.
    readonly property var parts: Qt.formatDateTime(clock.date, "h|mm|AP").split("|")
    Column {
        id: col
        anchors.centerIn: parent
        spacing: 0
        RollingText {
            anchors.horizontalCenter: parent.horizontalCenter
            text: c.parts[0]
            pixelSize: 14
            weight: Font.DemiBold
        }
        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            text: "—"
            color: Theme.fg3
            font.family: Theme.fontMono
            font.pixelSize: 9
        }
        RollingText {
            anchors.horizontalCenter: parent.horizontalCenter
            text: c.parts[1]
            pixelSize: 14
            weight: Font.DemiBold
        }
        RollingText {
            anchors.horizontalCenter: parent.horizontalCenter
            text: c.parts[2]
            color: Theme.fg1
            pixelSize: 10
        }
    }
}
