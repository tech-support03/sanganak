// ui/GlideColumn.qml — a Column whose rows glide to their new places when
// the list itself changes (reorder, insert, remove) — set `order` to anything
// that changes with it, e.g. the keys joined. Only then: a row growing or
// folding moves its neighbours exactly, so nothing ever overlaps. Not in the
// light profile.
import QtQuick
import "../theme"

Column {
    id: g
    property var order
    property bool _glide: false
    onOrderChanged: { _glide = true; _settle.restart() }
    property Timer _settle: Timer { interval: Theme.animMed + 120; onTriggered: g._glide = false }
    property Transition _move: Transition { Anim { properties: "y" } }
    move: _glide && Theme.expressive ? _move : null
}
