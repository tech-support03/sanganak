// ui/ColorAnim.qml — the house ColorAnimation (Theme.animFast, house curve).
//   Behavior on color { ColorAnim { } }
import QtQuick
import "../theme"

ColorAnimation {
    duration: Theme.animFast
    easing.type: Easing.BezierSpline
    easing.bezierCurve: Theme.easeOut
}
