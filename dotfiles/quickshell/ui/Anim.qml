// ui/Anim.qml — the house NumberAnimation: a Theme duration on the house
// curve (Theme.easeOut). Override duration / curve per use:
//   Behavior on x { Anim { } }
//   Behavior on scale { Anim { duration: Theme.animFast; easing.bezierCurve: Theme.easeBounce } }
import QtQuick
import "../theme"

NumberAnimation {
    duration: Theme.animMed
    easing.type: Easing.BezierSpline
    easing.bezierCurve: Theme.easeOut
}
