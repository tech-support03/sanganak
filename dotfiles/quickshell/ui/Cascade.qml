// ui/Cascade.qml — Behavior for a 0..1 reveal that is one step of a cascade:
// arriving waits `lead + step × Theme.stagger` ms, then eases in (on
// `curve`: Theme.easePop overshoots and settles); leaving goes at once,
// quicker. Bind the reveal to opacity / an offset of Theme.travel. The light
// profile doesn't wait: everything arrives together.
//   property real r: open ? 1 : 0
//   Cascade on r { step: index }
import QtQuick
import "../theme"

Behavior {
    id: c
    property int step: 0
    property int lead: 0
    property int enter: Theme.animEnter
    property var curve: Theme.easeEnter
    SequentialAnimation {
        PauseAnimation { duration: c.targetValue > 0.5 && Theme.expressive ? c.lead + c.step * Theme.stagger : 0 }
        NumberAnimation {
            duration: c.targetValue > 0.5 ? c.enter : Theme.animExit
            easing.type: Easing.BezierSpline
            easing.bezierCurve: c.targetValue > 0.5 ? c.curve : Theme.easeIn
        }
    }
}
