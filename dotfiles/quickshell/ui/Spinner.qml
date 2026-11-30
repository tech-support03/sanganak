// ui/Spinner.qml — Material 3 indeterminate spinner: an arc that grows and
// shrinks while it turns. It only runs while `running` and on screen.
import QtQuick
import QtQuick.Shapes
import "../theme"

Item {
    id: sp
    property bool running: true
    property color color: Theme.accent
    property real size: 12
    property real thickness: 1.8
    implicitWidth: size
    implicitHeight: size
    opacity: running ? 1 : 0
    visible: opacity > 0.01
    Behavior on opacity { Anim { duration: Theme.animFast } }

    // Seconds since start; head and tail are derived from it.
    property real t: 0
    readonly property real cycle: 1.33
    function ease(u) { return u < 0.5 ? 4 * u * u * u : 1 - Math.pow(-2 * u + 2, 3) / 2 }
    readonly property int turn: Math.floor(t / cycle)
    readonly property real u: (t % cycle) / cycle
    readonly property real sweep: u < 0.5 ? 20 + 250 * ease(u * 2) : 270 - 250 * ease((u - 0.5) * 2)
    readonly property real start: t * 160 + turn * 250 + (u < 0.5 ? 0 : 250 * ease((u - 0.5) * 2))

    FrameAnimation {
        running: sp.visible && sp.Window.window !== null && sp.Window.window.visible
        onTriggered: sp.t += frameTime
    }
    Shape {
        anchors.fill: parent
        preferredRendererType: Shape.CurveRenderer
        ShapePath {
            strokeColor: sp.color
            strokeWidth: sp.thickness
            fillColor: "transparent"
            capStyle: ShapePath.RoundCap
            PathAngleArc {
                centerX: sp.size / 2
                centerY: sp.size / 2
                radiusX: (sp.size - sp.thickness) / 2
                radiusY: radiusX
                startAngle: sp.start % 360
                sweepAngle: sp.sweep
            }
        }
    }
}
