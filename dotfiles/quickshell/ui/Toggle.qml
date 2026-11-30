// ui/Toggle.qml — pill switch. Click flips it and emits toggled(); the owner
// decides the real state (bind `checked` to the service, not to this item).
// The knob stretches while pressed and lands with a small bounce, like iOS.
import QtQuick
import "../theme"

Rectangle {
    id: sw
    property bool checked: false
    signal toggled()

    implicitWidth: 40
    implicitHeight: 22
    radius: height / 2
    color: checked ? Theme.accent : Qt.rgba(1, 1, 1, hover.hovered ? 0.18 : 0.12)
    Behavior on color { ColorAnim { duration: Theme.animMed } }

    Rectangle {
        readonly property real d: sw.height - 6
        width: tap.pressed ? d + 10 : d
        height: d
        radius: d / 2
        y: 3
        x: sw.checked ? sw.width - width - 3 : 3
        color: Theme.fg0
        Behavior on x { Anim { duration: Theme.animMed + 60; easing.bezierCurve: Theme.easePop } }
        Behavior on width { Anim { duration: Theme.animFast } }
    }
    HoverHandler { id: hover; cursorShape: Qt.PointingHandCursor }
    TapHandler { id: tap; onTapped: sw.toggled() }
}
