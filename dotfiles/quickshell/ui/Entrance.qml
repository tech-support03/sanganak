// ui/Entrance.qml — puts an item in its panel's entrance cascade.
//
// When the panel it sits in starts opening (Panel.revealing), `t` drops to 0
// and springs back to 1 (a slight overshoot: the row rises a touch past its
// place and settles) after a delay that grows with the item's depth in the
// card, so rows arrive top to bottom on a clear beat. An item created while its panel is
// already open (a new Wi-Fi network, a filtered menu row) eases in at once.
// Outside a panel `t` stays 1. Bind opacity to `t` and a Translate to `offset`.
//   Entrance { id: ent; item: row }
//   opacity: ent.t;  transform: Translate { y: ent.offset }
// A level bar sets `fills: true` and scales its fill by `fill`: a beat after
// its row lands it shoots out from empty, runs a little past its level and
// settles back (ui/Meter, ui/Slider). The light profile has no cascade: the
// rows come with their card and the bars are simply full.
import QtQuick
import Quickshell
import "../theme"

QtObject {
    id: e
    required property Item item
    property real t: 1
    readonly property real offset: (1 - t) * Theme.travel
    property bool fills: false
    property real fill: 1
    readonly property bool filling: fillAnim.running
    readonly property var host: item && item.QsWindow.window ? item.QsWindow.window : null

    function play(delay) {
        if (!Theme.expressive) { anim.stop(); fillAnim.stop(); t = 1; fill = 1; return }
        t = 0
        pause.duration = Math.max(0, delay)
        anim.restart()
        if (!fills) return
        fill = 0
        fillPause.duration = Math.max(0, delay) + 120
        fillAnim.restart()
    }

    property Connections _c: Connections {
        target: e.host
        ignoreUnknownSignals: true
        function onRevealing() {
            var root = e.host.contentRoot
            var y = root ? e.item.mapToItem(root, 0, 0).y : 0
            e.play(70 + Math.min(340, Math.max(0, y) * 0.5))
        }
    }
    Component.onCompleted: if (host && host.open === true && host.visible) play(0)

    property SequentialAnimation anim: SequentialAnimation {
        PauseAnimation { id: pause }
        NumberAnimation {
            target: e
            property: "t"
            from: 0
            to: 1
            duration: Theme.animEnter
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Theme.easeBounce
        }
    }

    property SequentialAnimation fillAnim: SequentialAnimation {
        PauseAnimation { id: fillPause }
        NumberAnimation {
            target: e
            property: "fill"
            from: 0
            to: 1
            duration: Theme.animSlow + 160
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Theme.easePop
        }
    }
}
