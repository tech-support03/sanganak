// ui/BarButton.qml — one icon slot in the edge bar. Left/middle/right clicks
// and the wheel are forwarded; `panelId` makes a left click toggle that panel
// next to this icon on this screen. A changed glyph morphs and a changed
// label rolls; `present: false` folds the slot out of the bar (neighbours
// glide), so status icons that come and go never snap. Hover lifts the icon
// on a spring and grows its fill out from the centre; a press squashes it and
// the release bounces it back; opening its panel gives it a little hop.
import QtQuick
import Quickshell
import "../theme"
import "../services" as Services

Item {
    id: b
    property string glyph: ""
    property string label: ""          // small text under the glyph (vertical bar)
    property color tint: Theme.fg0
    property real glyphSize: Theme.barIcon
    property real glyphOpacity: 1
    property string panelId: ""
    property bool present: true
    property bool highlighted: panelId !== "" && Services.Panels.openId === panelId
                               && Services.Panels.openScreen === screenName
    readonly property string screenName: QsWindow.window && QsWindow.window.screen ? QsWindow.window.screen.name : ""
    signal clicked(int button)
    signal wheel(int delta)

    property real presence: present ? 1 : 0
    EnterExit on presence { }
    visible: presence > 0.001
    implicitWidth: Theme.barSize
    implicitHeight: (label !== "" ? Theme.barSlot + 12 : Theme.barSlot) * presence

    function togglePanel() {
        var p = b.mapToItem(null, 0, b.height / 2)
        Services.Panels.toggle(b.panelId, b.screenName, p.y)
    }

    // The icon's size: lifted under the pointer, squashed under a press.
    Spring {
        id: lift
        // The light profile only presses (CLAUDE.md §12).
        to: tap.pressed ? (Theme.expressive ? 0.8 : 0.88) : (hov.hovered && Theme.expressive ? 1.16 : 1)
        response: tap.pressed ? 0.16 : 0.36
        damping: tap.pressed ? 0.75 : 0.5
        epsilon: 0.002
    }
    // A click already bounces it; a panel opened from a key hops it instead.
    onHighlightedChanged: if (highlighted && !hov.hovered) lift.kick(3)

    Rectangle {
        anchors.centerIn: parent
        width: Theme.barSize - 16
        height: parent.height - 4
        radius: Theme.radiusSmall
        readonly property bool on: b.highlighted || hov.hovered
        opacity: b.presence * (on ? 1 : 0)
        scale: on || !Theme.expressive ? 1 : 0.5
        color: b.highlighted ? Theme.selectFill : Qt.rgba(1, 1, 1, 0.09)
        Behavior on color { ColorAnim { } }
        Behavior on opacity { Anim { duration: Theme.animFast } }
        Behavior on scale { Anim { duration: Theme.animMed; easing.bezierCurve: Theme.easePop } }
    }
    Item {
        anchors.fill: parent
        opacity: b.presence
        scale: 0.3 + 0.7 * b.presence
        Column {
            anchors.centerIn: parent
            scale: lift.value
            MorphGlyph {
                anchors.horizontalCenter: parent.horizontalCenter
                text: b.glyph
                color: b.tint
                pixelSize: b.glyphSize
                opacity: b.glyphOpacity
            }
            RollingText {
                anchors.horizontalCenter: parent.horizontalCenter
                visible: b.label !== ""
                text: b.label
                color: Theme.fg1
                pixelSize: 9
            }
        }
    }
    HoverHandler { id: hov; cursorShape: Qt.PointingHandCursor }
    TapHandler {
        id: tap
        acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
        onTapped: function (ev, button) {
            if (button === Qt.LeftButton && b.panelId !== "") b.togglePanel()
            b.clicked(button)
        }
    }
    WheelHandler {
        acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
        onWheel: function (ev) { b.wheel(ev.angleDelta.y) }
    }
}
