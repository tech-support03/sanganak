// ui/Spring.qml — a number that follows `to` like a physical spring.
//
// Unlike a Behavior, a spring keeps its velocity when the target moves
// mid-flight, so a highlight chased by key repeats glides instead of
// restarting. Parameters are SwiftUI's: `response` is the period of the
// undamped spring in seconds, `damping` the fraction of critical damping
// (1 = no overshoot, 0.7 ≈ a 5% bounce). It is stepped every frame, at the
// screen's refresh rate (Qt's SpringAnimation caps itself at 62 fps).
// In the light profile (!Theme.expressive) nothing is simulated: the value
// eases to its target on the house curve, kick() does nothing, and the
// velocity stays 0 (so a squash-and-stretch driven by it stays still).
//   Spring { id: sy; to: target.y }   …   y: sy.value
import QtQuick
import "../theme"

QtObject {
    id: s
    property real to: 0
    property real value: 0
    property real velocity: 0
    property real response: 0.34
    property real damping: 0.86
    property real epsilon: 0.05      // settle threshold, in the value's units
    // false = follow `to` instantly (first placement, hidden surfaces).
    property bool animated: true
    readonly property bool moving: _frame.running || _ease.running

    // Jump to the target (or to `v`) and stop.
    function snap(v) {
        _frame.running = false
        _ease.stop()
        velocity = 0
        value = v === undefined ? to : v
    }

    // Start from `v` and spring to the target (a morph from another shape).
    function startFrom(v) {
        velocity = 0
        value = v
        if (animated && _ready && value !== to) _go()
        else snap()
    }

    // Push it: add velocity (units / s) and let it ring out around the target.
    function kick(v) {
        if (!Theme.expressive) return
        velocity += v
        if (animated && _ready) _frame.running = true
    }

    property bool _ready: false
    Component.onCompleted: { value = to; _ready = true }
    onToChanged: {
        if (!_ready || !animated) snap()
        else _go()
    }
    onAnimatedChanged: if (!animated) snap()

    function _go() {
        if (Theme.expressive) {
            if (!_frame.running) _frame.running = true
            return
        }
        _frame.running = false
        velocity = 0
        _ease.stop()
        _ease.from = value
        _ease.to = to
        _ease.start()
    }
    // The light profile's stand-in: a quicker spring is a shorter ease.
    property NumberAnimation _ease: NumberAnimation {
        target: s
        property: "value"
        duration: Math.min(Theme.animMed, Math.round(s.response * 600 * Theme.slowdown))
        easing.type: Easing.BezierSpline
        easing.bezierCurve: Theme.easeOut
    }

    property FrameAnimation _frame: FrameAnimation {
        // The first step after a start carries however long the window took to
        // draw again, so it is one ordinary frame; after that a long gap means
        // the window stopped drawing (off screen) and the spring just lands.
        property bool fresh: true
        onRunningChanged: if (running) fresh = true
        onTriggered: {
            var dt = Math.max(frameTime, 0)
            if (fresh) { fresh = false; dt = Math.min(dt, 1 / 60) }
            else if (dt > 0.5) { s.snap(); return }
            var w = 2 * Math.PI / Math.max(0.01, s.response * Theme.slowdown)
            var k = w * w, c = 2 * s.damping * w
            var n = Math.max(1, Math.ceil(dt / 0.002)), h = dt / n
            var x = s.value, v = s.velocity, t = s.to
            for (var i = 0; i < n; i++) { v += (-k * (x - t) - c * v) * h; x += v * h }
            if (Math.abs(x - t) < s.epsilon && Math.abs(v) < s.epsilon * 20) {
                s.velocity = 0
                s.value = t
                running = false
            } else {
                s.velocity = v
                s.value = x
            }
        }
    }
}
