// ui/Meter.qml — a level bar (0..1) that fills itself in.
//
// As its panel opens the fill shoots out from empty a beat after its row lands,
// runs a little past its level and settles back (Entrance.fill); after that a
// new level springs there. Give it a width; the thickness is its height.
//   Meter { width: parent.width; value: cpu / 100; color: Theme.accent }
import QtQuick
import "../theme"

Item {
    id: m
    property real value: 0
    property color color: Theme.accent
    property color trackColor: Qt.rgba(1, 1, 1, 0.08)
    // Smallest fill drawn, in px (a battery bar keeps a round nub at 0%).
    property real minFill: 0
    implicitHeight: 6

    Entrance { id: ent; item: m; fills: true }
    Spring {
        id: lvl
        to: Math.max(0, Math.min(1, m.value))
        response: 0.5
        damping: Theme.springLively
        epsilon: 0.001
    }

    Rectangle {
        anchors.fill: parent
        radius: height / 2
        color: m.trackColor
    }
    Rectangle {
        height: parent.height
        radius: height / 2
        width: Math.max(m.minFill, Math.min(parent.width, parent.width * lvl.value * ent.fill))
        color: m.color
        Behavior on color { ColorAnim { } }
    }
}
