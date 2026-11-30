// ui/EnterExit.qml — Behavior for a 0..1 open / presence value. Arriving
// (towards 1) takes Theme.animEnter on the emphasized curve (or `enterCurve`:
// Theme.easePop lands it with a bounce); leaving takes the shorter
// Theme.animExit and accelerates away, as Material and Apple both do.
//   property real p: open ? 1 : 0
//   EnterExit on p { }
import QtQuick
import "../theme"

Behavior {
    id: b
    property int enter: Theme.animEnter
    property int exit: Theme.animExit
    property var enterCurve: Theme.easeEnter
    NumberAnimation {
        duration: b.targetValue > 0.5 ? b.enter : b.exit
        easing.type: Easing.BezierSpline
        easing.bezierCurve: b.targetValue > 0.5 ? b.enterCurve : Theme.easeIn
    }
}
