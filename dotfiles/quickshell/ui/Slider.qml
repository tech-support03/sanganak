// ui/Slider.qml — horizontal level slider (0..1). Drag or click to set;
// wheel nudges by `step`. Emits moved(value) for the owner to apply. The
// track thickens under the pointer and the knob springs in, like iOS. As its
// panel opens the fill shoots out from empty and settles on the level
// (Entrance.fill); a new level from outside (a key, the wheel) springs there,
// while a drag follows the pointer exactly.
import QtQuick
import "../theme"

Item {
    id: s
    property real value: 0          // 0..1, bound by the owner
    property real step: 0.05
    property color fill: Theme.accent
    property bool shown: true
    signal moved(real value)

    property real presence: shown ? 1 : 0
    EnterExit on presence { }
    visible: presence > 0.001
    implicitHeight: 18 * presence
    opacity: ent.t * presence
    transform: Translate { y: ent.offset }
    Entrance { id: ent; item: s; fills: true }
    readonly property bool engaged: drag.pressed || hov.hovered
    readonly property real shown01: drag.pressed ? drag.live : Math.max(0, Math.min(1, value))
    Spring { id: lvl; to: s.shown01; animated: !drag.pressed; response: 0.32; damping: Theme.springLively; epsilon: 0.001 }
    readonly property real level: Math.min(1, lvl.value * (drag.pressed ? 1 : ent.fill))

    Rectangle {
        id: track
        anchors.verticalCenter: parent.verticalCenter
        width: parent.width
        height: s.engaged ? 8 : 6
        radius: height / 2
        color: Qt.rgba(1, 1, 1, 0.10)
        Behavior on height { Anim { duration: Theme.animFast } }
        Rectangle {
            width: Math.max(height, parent.width * s.level)
            height: parent.height
            radius: height / 2
            color: s.fill
            Behavior on color { ColorAnim { } }
        }
    }
    Rectangle {
        width: 14; height: 14; radius: 7
        anchors.verticalCenter: parent.verticalCenter
        x: (parent.width - width) * s.level
        color: Theme.fg0
        scale: drag.pressed ? 1.35 : (hov.hovered ? 1 : 0)
        Behavior on scale { Anim { duration: Theme.animMed; easing.bezierCurve: Theme.easePop } }
    }
    HoverHandler { id: hov; cursorShape: Qt.PointingHandCursor }
    MouseArea {
        id: drag
        property real live: 0
        anchors.fill: parent
        function at(x) { return Math.max(0, Math.min(1, x / width)) }
        onPressed: function (m) { live = at(m.x); s.moved(live) }
        onPositionChanged: function (m) { if (pressed) { live = at(m.x); s.moved(live) } }
        onWheel: function (w) { s.moved(Math.max(0, Math.min(1, s.value + (w.angleDelta.y > 0 ? s.step : -s.step)))) }
    }
}
