// ui/Hint.qml — a line of small panel text (a hint, status or error) that
// folds open and closed with `shown` instead of snapping in and out, and
// takes its turn in the panel's entrance cascade.
import QtQuick
import "../theme"

Text {
    id: h
    property bool shown: true
    property real presence: shown ? 1 : 0
    EnterExit on presence { }
    width: parent ? parent.width : implicitWidth
    height: implicitHeight * presence
    visible: presence > 0.001
    opacity: presence * ent.t
    transform: Translate { y: ent.offset }
    Entrance { id: ent; item: h }
    clip: presence < 1
    color: Theme.fg3
    font.family: Theme.fontSans
    font.pixelSize: 9
    wrapMode: Text.Wrap
}
