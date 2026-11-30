// ui/TextBox.qml — single-line input on the black panels. Enter emits
// accepted(text); Escape bubbles up so the panel closes. Focus grows a soft
// accent ring and fades the placeholder; `shake()` says "no"; `shown` folds
// the box in and out.
import QtQuick
import "../theme"

Rectangle {
    id: box
    property alias text: input.text
    property alias input: input
    property string placeholder: ""
    property bool password: false
    property bool shown: true
    signal accepted(string text)

    function shake() { shakeAnim.restart() }

    property real presence: shown ? 1 : 0
    EnterExit on presence { }
    visible: presence > 0.001
    width: parent ? parent.width : 0
    implicitHeight: 32 * presence
    opacity: ent.t * presence
    transform: Translate { id: shift; y: ent.offset }
    Entrance { id: ent; item: box }
    radius: Theme.radiusSmall
    color: Qt.rgba(1, 1, 1, input.activeFocus ? 0.08 : 0.06)
    border.width: 1
    border.color: input.activeFocus ? Theme.accent : Qt.rgba(1, 1, 1, 0.10)
    Behavior on border.color { ColorAnim { } }
    Behavior on color { ColorAnim { } }

    // Focus ring: grows out from the border.
    Rectangle {
        anchors.centerIn: parent
        width: parent.width + 6
        height: parent.height + 6
        radius: box.radius + 3
        color: "transparent"
        border.width: 2
        border.color: Theme.tint(Theme.accent, 0.30)
        opacity: input.activeFocus ? 1 : 0
        scale: input.activeFocus ? 1 : 0.96
        Behavior on opacity { Anim { duration: Theme.animFast } }
        Behavior on scale { Anim { } }
    }

    SequentialAnimation {
        id: shakeAnim
        NumberAnimation { target: shift; property: "x"; to: -8; duration: 50; easing.type: Easing.OutQuad }
        NumberAnimation { target: shift; property: "x"; to: 7; duration: 70; easing.type: Easing.InOutQuad }
        NumberAnimation { target: shift; property: "x"; to: -5; duration: 65; easing.type: Easing.InOutQuad }
        NumberAnimation { target: shift; property: "x"; to: 3; duration: 60; easing.type: Easing.InOutQuad }
        NumberAnimation { target: shift; property: "x"; to: 0; duration: 60; easing.type: Easing.OutQuad }
    }

    TextInput {
        id: input
        anchors.fill: parent
        anchors.leftMargin: 10
        anchors.rightMargin: 10
        verticalAlignment: TextInput.AlignVCenter
        color: Theme.fg0
        selectionColor: Theme.accent
        font.family: Theme.fontSans
        font.pixelSize: 12
        echoMode: box.password ? TextInput.Password : TextInput.Normal
        clip: true
        onAccepted: box.accepted(text)
        Text {
            anchors.verticalCenter: parent.verticalCenter
            x: input.activeFocus ? 4 : 0
            opacity: input.text ? 0 : (input.activeFocus ? 0.6 : 1)
            text: box.placeholder
            color: Theme.fg3
            font: input.font
            Behavior on opacity { Anim { duration: Theme.animFast } }
            Behavior on x { Anim { } }
        }
    }
}
