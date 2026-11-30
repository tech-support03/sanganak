// ui/ListRow.qml — one selectable row in a panel list: glyph, label, an
// optional detail on the right. `active` paints it as the current choice
// (unless its list has a sliding SelectionPill: `pillManaged` on the parent).
// `busy` swaps the detail for a spinner; `shake()` says "no" (a wrong Wi-Fi
// password); `shown` folds the row in and out.
import QtQuick
import "../theme"

Rectangle {
    id: row
    property string glyph: ""
    property string label: ""
    property string detail: ""
    property bool active: false
    property bool dim: false
    property bool busy: false
    property bool shown: true
    property color glyphColor: active ? Theme.accentBright : Theme.fg1
    readonly property bool pillManaged: parent ? parent.pillManaged === true : false
    signal clicked()
    signal rightClicked()

    function shake() { shakeAnim.restart() }

    property real presence: shown ? 1 : 0
    EnterExit on presence { }
    visible: presence > 0.001
    width: parent ? parent.width : 0
    implicitHeight: 34 * presence
    radius: Theme.radiusSmall
    color: active && !pillManaged ? Theme.selectFill : (hov.hovered ? Theme.hoverFill : "transparent")
    property real dimLevel: dim ? 0.55 : 1
    Behavior on dimLevel { Anim { duration: Theme.animFast } }
    opacity: dimLevel * ent.t * presence
    Behavior on color { ColorAnim { } }
    scale: tap.pressed ? 0.95 : 1
    Behavior on scale { Anim { duration: Theme.animMed; easing.bezierCurve: Theme.easePop } }
    transform: Translate { id: shift; y: ent.offset }

    Entrance { id: ent; item: row }
    SequentialAnimation {
        id: shakeAnim
        NumberAnimation { target: shift; property: "x"; to: -8; duration: 50; easing.type: Easing.OutQuad }
        NumberAnimation { target: shift; property: "x"; to: 7; duration: 70; easing.type: Easing.InOutQuad }
        NumberAnimation { target: shift; property: "x"; to: -5; duration: 65; easing.type: Easing.InOutQuad }
        NumberAnimation { target: shift; property: "x"; to: 3; duration: 60; easing.type: Easing.InOutQuad }
        NumberAnimation { target: shift; property: "x"; to: 0; duration: 60; easing.type: Easing.OutQuad }
    }

    MorphGlyph {
        id: g
        anchors.left: parent.left
        anchors.leftMargin: 10
        anchors.verticalCenter: parent.verticalCenter
        width: row.glyph !== "" ? 20 : 0
        text: row.glyph
        color: row.glyphColor
        pixelSize: 13
    }
    Text {
        anchors.left: g.right
        anchors.leftMargin: row.glyph !== "" ? 8 : 0
        anchors.right: d.left
        anchors.rightMargin: 8
        anchors.verticalCenter: parent.verticalCenter
        text: row.label
        color: Theme.fg0
        font.family: Theme.fontSans
        font.pixelSize: 12
        elide: Text.ElideRight
    }
    Item {
        id: d
        anchors.right: parent.right
        anchors.rightMargin: 10
        anchors.verticalCenter: parent.verticalCenter
        width: Math.max(dText.implicitWidth, row.busy ? spin.width : 0)
        height: Math.max(dText.implicitHeight, spin.height)
        Text {
            id: dText
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            text: row.detail
            color: Theme.fg2
            font.family: Theme.fontMono
            font.pixelSize: 10
            opacity: row.busy ? 0 : 1
            Behavior on opacity { Anim { duration: Theme.animFast } }
        }
        Spinner {
            id: spin
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            running: row.busy
        }
    }
    HoverHandler { id: hov; cursorShape: Qt.PointingHandCursor }
    TapHandler { id: tap; onTapped: row.clicked() }
    TapHandler { acceptedButtons: Qt.RightButton; onTapped: row.rightClicked() }
}
