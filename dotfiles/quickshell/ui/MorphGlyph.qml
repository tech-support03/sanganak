// ui/MorphGlyph.qml — a glyph that morphs when it changes: the old one
// shrinks away while the new one pops in from a quarter size, overshoots and
// settles, like SF Symbols' "replace" with its bounce. The light profile just
// crossfades them.
// Drop-in for a Text that shows one icon glyph.
import QtQuick
import "../theme"

Item {
    id: m
    property string text: ""
    property color color: Theme.fg0
    property string family: Theme.fontMono
    property real pixelSize: Theme.barIcon
    implicitWidth: Math.max(a.implicitWidth, b.implicitWidth)
    implicitHeight: Math.max(a.implicitHeight, b.implicitHeight)

    property bool _flip: false      // false: `a` holds the current glyph
    property bool _ready: false
    Component.onCompleted: { a.text = text; _ready = true }
    onTextChanged: {
        if (!_ready) return
        var incoming = _flip ? a : b
        incoming.text = text
        _flip = !_flip
    }

    component Face: Text {
        property bool current: false
        anchors.centerIn: parent
        color: m.color
        font.family: m.family
        font.pixelSize: m.pixelSize
        opacity: current ? 1 : 0
        scale: current || !Theme.expressive ? 1 : 0.25
        rotation: current || !Theme.expressive ? 0 : -24
        Behavior on opacity { Anim { duration: Theme.animFast } }
        Behavior on scale { Anim { duration: Theme.animEnter; easing.bezierCurve: Theme.easePop } }
        Behavior on rotation { Anim { duration: Theme.animEnter; easing.bezierCurve: Theme.easeBounce } }
        Behavior on color { ColorAnim { } }
    }
    Face { id: a; current: !m._flip }
    Face { id: b; current: m._flip }
}
