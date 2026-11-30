// ui/SectionLabel.qml — small caps heading with an optional right-hand value.
// `busy` shows a spinner in place of the value; `shown` folds it in and out.
import QtQuick
import "../theme"

Item {
    id: sl
    property string text: ""
    property string value: ""
    property bool busy: false
    property bool shown: true
    property real presence: shown ? 1 : 0
    EnterExit on presence { }
    visible: presence > 0.001
    width: parent ? parent.width : 0
    implicitHeight: 14 * presence
    opacity: ent.t * presence
    transform: Translate { y: ent.offset }
    Entrance { id: ent; item: sl }
    Text {
        text: sl.text.toUpperCase()
        color: Theme.fg2
        font.family: Theme.fontSans
        font.pixelSize: 9
        font.weight: Font.Medium
        font.letterSpacing: 1.4
    }
    Text {
        anchors.right: parent.right
        text: sl.value
        color: Theme.fg2
        font.family: Theme.fontMono
        font.pixelSize: 10
        opacity: sl.busy ? 0 : 1
        Behavior on opacity { Anim { duration: Theme.animFast } }
    }
    Spinner {
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        size: 10
        running: sl.busy
    }
}
