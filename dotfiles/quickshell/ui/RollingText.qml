// ui/RollingText.qml — text whose changed characters roll like an odometer:
// the old character slides out as the new one rises in (iOS / Android clock).
// Only the characters that changed move. A change that lands mid-roll just
// updates the incoming character, so fast repeats never stutter. The light
// profile changes the text in place, as a plain Text does.
import QtQuick
import "../theme"

Row {
    id: r
    property string text: ""
    property color color: Theme.fg0
    property string family: Theme.fontMono
    property real pixelSize: 14
    property int weight: Font.Normal
    property real letterSpacing: 0
    // 1: new characters rise from below (counting up); -1: drop from above.
    property int direction: 1

    Repeater {
        model: r.text.length
        Item {
            id: slot
            required property int index
            readonly property string ch: r.text.charAt(index)
            property bool flip: false
            property bool ready: false
            readonly property Text cur: flip ? b : a
            readonly property Text old: flip ? a : b
            width: cur.implicitWidth
            height: cur.implicitHeight
            clip: roll.running

            Component.onCompleted: { a.text = ch; ready = true }
            onChChanged: {
                if (!ready) return
                if (roll.running || !Theme.expressive) { cur.text = ch; return }
                old.text = ch
                flip = !flip
                roll.restart()
            }

            component Face: Text {
                color: r.color
                font.family: r.family
                font.pixelSize: r.pixelSize
                font.weight: r.weight
                font.letterSpacing: r.letterSpacing
            }
            Face { id: a }
            Face { id: b; opacity: 0 }

            ParallelAnimation {
                id: roll
                NumberAnimation { target: slot.cur; property: "y"; from: slot.height * 0.8 * r.direction; to: 0
                                  duration: Theme.animMed; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOut }
                NumberAnimation { target: slot.cur; property: "opacity"; from: 0; to: 1; duration: Theme.animFast }
                NumberAnimation { target: slot.old; property: "y"; from: 0; to: -slot.height * 0.8 * r.direction
                                  duration: Theme.animMed; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOut }
                NumberAnimation { target: slot.old; property: "opacity"; to: 0; duration: Theme.animFast }
            }
        }
    }
}
