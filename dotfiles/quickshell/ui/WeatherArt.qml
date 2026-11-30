// ui/WeatherArt.qml — the current weather, drawn large and alive.
//
// Sun, moon, clouds, rain, snow, a storm or fog, built from plain shapes on a
// 100-unit grid and moved by one clock: the sun's rays turn and breathe, the
// moon rocks under twinkling stars, clouds bob and drift, rain falls on a
// slant, flakes tumble and sway, lightning strikes twice and lights the cloud,
// fog rolls. A change of weather crossfades while the sun and clouds glide to
// their new places. The clock runs only while `running` (its panel is open),
// so at rest it costs nothing. Colours: Theme.wx* and the greys.
//   WeatherArt { width: 104; height: 104; kind: "rain"; night: true; running: panel.visible }
import QtQuick
import QtQuick.Shapes
import "../theme"

Item {
    id: art
    property string kind: "cloudy"     // sun · partly · cloudy · fog · rain · thunder · snow
    property bool night: false
    property int intensity: 2          // 1 light · 2 moderate · 3 heavy
    property bool running: true
    implicitWidth: 100
    implicitHeight: 100

    // One clock, in seconds, drives every motion below.
    property real time: 0
    FrameAnimation {
        running: art.running && art.visible
        // A long gap (the window stopped drawing) counts as one ordinary frame.
        onTriggered: art.time += Math.min(frameTime, 1 / 30) / Theme.slowdown
    }

    readonly property bool clear: kind === "sun" || kind === "partly"
    readonly property bool wet: kind === "rain" || kind === "thunder"
    readonly property bool precip: wet || kind === "snow"
    readonly property bool overcast: kind === "cloudy" || precip

    // Where the pieces sit for this weather; they glide there when it changes.
    readonly property real sunX: kind === "partly" ? -13 : 0
    readonly property real sunY: kind === "partly" ? -13 : 0
    readonly property real sunS: kind === "partly" ? 0.72 : 1
    readonly property real cloudX: kind === "partly" ? 9 : 0
    readonly property real cloudY: kind === "partly" ? 10 : precip ? -12 : kind === "fog" ? -14 : 6
    readonly property real cloudS: kind === "partly" ? 0.8 : kind === "fog" ? 0.82 : precip ? 0.9 : 1
    readonly property real backY: precip ? -24 : -10
    readonly property real backS: precip ? 0.62 : 0.7

    // Lightning, every few seconds: a strike, a flicker, a second strike, a fade.
    readonly property real flash: kind === "thunder" ? _flash(time % 3.6) : 0
    function _flash(c) {
        if (c < 0.07) return 1
        if (c < 0.15) return 0.2
        if (c < 0.26) return 1
        if (c < 0.7) return 1 - (c - 0.26) / 0.44
        return 0
    }
    // Fade a falling thing in at the top of its fall and out at the bottom.
    function _fade(f) { return f < 0.2 ? f / 0.2 : f > 0.75 ? (1 - f) / 0.25 : 1 }
    function _fract(x) { return x - Math.floor(x) }

    component Glide: Anim { duration: Theme.animSlow; easing.bezierCurve: Theme.easeInOut }

    // A soft round glow, brightest in the middle, gone at the edge.
    component Glow: Shape {
        id: gl
        property color tone: Theme.wxSun
        property real strength: 0.3
        width: 100
        height: 100
        preferredRendererType: Shape.CurveRenderer
        ShapePath {
            strokeColor: "transparent"
            strokeWidth: 0
            fillGradient: RadialGradient {
                centerX: 50; centerY: 50; centerRadius: 50
                focalX: 50; focalY: 50
                GradientStop { position: 0; color: Theme.tint(gl.tone, gl.strength) }
                GradientStop { position: 0.55; color: Theme.tint(gl.tone, gl.strength * 0.4) }
                GradientStop { position: 1; color: Theme.tint(gl.tone, 0) }
            }
            PathAngleArc { centerX: 50; centerY: 50; radiusX: 50; radiusY: 50; startAngle: 0; sweepAngle: 360 }
        }
    }

    // A cloud: three puffs on a rounded base, one colour, on the 100 grid.
    component Cloud: Item {
        id: cl
        property color tone: Theme.fg0
        property real glow: 0
        // A lightning strike lights it up, almost white with a warm cast.
        readonly property color paint: glow > 0 ? Qt.tint(Qt.tint(tone, Theme.tint(Theme.fg0, 0.7 * glow)), Theme.tint(Theme.wxBolt, 0.12 * glow)) : tone
        Behavior on tone { ColorAnim { duration: Theme.animSlow } }
        width: 100
        height: 100
        Rectangle { x: 18; y: 52; width: 64; height: 22; radius: 11; color: cl.paint }
        Rectangle { x: 22; y: 38; width: 28; height: 28; radius: 14; color: cl.paint }
        Rectangle { x: 35; y: 25; width: 38; height: 38; radius: 19; color: cl.paint }
        Rectangle { x: 58; y: 42; width: 24; height: 24; radius: 12; color: cl.paint }
    }

    Item {
        id: box
        width: 100
        height: 100
        scale: Math.min(art.width, art.height) / 100
        transformOrigin: Item.TopLeft
        x: (art.width - 100 * scale) / 2
        y: (art.height - 100 * scale) / 2

        // ---- stars (a clear night) ------------------------------------------
        Item {
            id: stars
            anchors.fill: parent
            opacity: art.night && art.kind === "sun" ? 1 : 0
            visible: opacity > 0.001
            Behavior on opacity { Glide { } }
            readonly property real t: visible ? art.time : 0
            Repeater {
                model: [{ x: 16, y: 26, s: 1 }, { x: 84, y: 18, s: 0.8 }, { x: 86, y: 64, s: 0.9 }, { x: 22, y: 78, s: 0.7 }]
                Item {
                    required property var modelData
                    required property int index
                    readonly property real tw: Math.max(0, Math.sin(stars.t * 1.9 + index * 1.7))
                    x: modelData.x - 6
                    y: modelData.y - 6
                    width: 12
                    height: 12
                    scale: modelData.s * (0.4 + 0.6 * tw)
                    opacity: 0.3 + 0.7 * tw
                    Rectangle { anchors.centerIn: parent; width: 2; height: 12; radius: 1; color: Theme.wxMoon }
                    Rectangle { anchors.centerIn: parent; width: 12; height: 2; radius: 1; color: Theme.wxMoon }
                }
            }
        }

        // ---- sun -------------------------------------------------------------
        Item {
            id: sun
            width: 100
            height: 100
            x: art.sunX
            y: art.sunY
            scale: art.sunS
            Behavior on x { Glide { } }
            Behavior on y { Glide { } }
            Behavior on scale { Glide { } }
            opacity: art.clear && !art.night ? 1 : 0
            visible: opacity > 0.001
            Behavior on opacity { Glide { } }
            readonly property real t: visible ? art.time : 0

            // A warm glow that breathes.
            Glow {
                tone: Theme.wxSunDeep
                strength: 0.42
                scale: 0.98 + 0.08 * Math.sin(sun.t * 1.7)
            }
            // Eight rays turning slowly, each stretching on its own beat.
            Item {
                anchors.fill: parent
                rotation: sun.t * 14
                Repeater {
                    model: 8
                    Item {
                        required property int index
                        anchors.fill: parent
                        rotation: index * 45
                        Rectangle {
                            readonly property real pulse: 0.5 + 0.5 * Math.sin(sun.t * 3 + index * 0.9)
                            x: 50 - width / 2
                            y: 11 - 2 * pulse
                            width: 5
                            height: 10 + 3 * pulse
                            radius: 2.5
                            color: Theme.wxSun
                        }
                    }
                }
            }
            Rectangle {
                anchors.centerIn: parent
                width: 40; height: 40; radius: 20
                scale: 1 + 0.03 * Math.sin(sun.t * 1.7)
                gradient: Gradient {
                    GradientStop { position: 0; color: Theme.wxSun }
                    GradientStop { position: 1; color: Theme.wxSunDeep }
                }
            }
        }

        // ---- moon ------------------------------------------------------------
        Item {
            id: moon
            width: 100
            height: 100
            x: art.sunX
            y: art.sunY
            scale: art.sunS
            Behavior on x { Glide { } }
            Behavior on y { Glide { } }
            Behavior on scale { Glide { } }
            opacity: art.clear && art.night ? 1 : 0
            visible: opacity > 0.001
            Behavior on opacity { Glide { } }
            readonly property real t: visible ? art.time : 0

            Glow {
                tone: Theme.wxMoon
                strength: 0.2
                scale: 0.86 + 0.06 * Math.sin(moon.t * 1.2)
            }
            // A crescent: the outer circle's left side, less a second circle
            // of the same size shifted right. It rocks gently.
            Shape {
                x: 6
                width: 100
                height: 100
                rotation: -28 + 6 * Math.sin(moon.t * 0.9)
                preferredRendererType: Shape.CurveRenderer
                ShapePath {
                    fillColor: Theme.wxMoon
                    strokeColor: "transparent"
                    strokeWidth: 0
                    startX: 58; startY: 29.51
                    PathArc { x: 58; y: 70.49; radiusX: 22; radiusY: 22; useLargeArc: true; direction: PathArc.Counterclockwise }
                    PathArc { x: 58; y: 29.51; radiusX: 22; radiusY: 22; direction: PathArc.Clockwise }
                }
            }
        }

        // ---- the cloud behind (overcast, rain, snow) -------------------------
        Item {
            id: backCloud
            width: 100
            height: 100
            x: 14
            y: art.backY
            scale: art.backS
            Behavior on y { Glide { } }
            Behavior on scale { Glide { } }
            opacity: art.overcast ? 1 : 0
            visible: opacity > 0.001
            Behavior on opacity { Glide { } }
            readonly property real t: visible ? art.time : 0
            Cloud {
                x: 3 * Math.sin(backCloud.t * 0.6 + 1)
                y: 1.2 * Math.sin(backCloud.t * 1.1 + 2)
                tone: art.wet ? Theme.fg3 : Theme.fg2
                glow: art.flash * 0.6
            }
        }

        // ---- lightning -------------------------------------------------------
        Item {
            id: storm
            anchors.fill: parent
            opacity: art.kind === "thunder" ? 1 : 0
            visible: opacity > 0.001
            Behavior on opacity { Glide { } }
            Shape {
                anchors.fill: parent
                opacity: 0.6 + 0.4 * art.flash
                scale: 0.96 + 0.04 * art.flash
                preferredRendererType: Shape.CurveRenderer
                ShapePath {
                    fillColor: Theme.wxBolt
                    strokeColor: "transparent"
                    strokeWidth: 0
                    startX: 56; startY: 54
                    PathLine { x: 42; y: 78 }
                    PathLine { x: 51; y: 78 }
                    PathLine { x: 45; y: 97 }
                    PathLine { x: 65; y: 70 }
                    PathLine { x: 55; y: 70 }
                    PathLine { x: 62; y: 54 }
                    PathLine { x: 56; y: 54 }
                }
            }
        }

        // ---- rain: drops fall on a slant out of the cloud ---------------------
        Item {
            id: rain
            anchors.fill: parent
            opacity: art.wet ? 1 : 0
            visible: opacity > 0.001
            Behavior on opacity { Glide { } }
            readonly property real t: visible ? art.time : 0
            readonly property int count: art.intensity === 1 ? 4 : art.intensity === 3 ? 9 : 6
            readonly property real period: art.intensity === 3 ? 0.62 : 0.85
            Repeater {
                model: 9
                Rectangle {
                    required property int index
                    // Golden-ratio phases keep the drops out of step.
                    readonly property real f: art._fract(rain.t / rain.period + index * 0.618)
                    visible: index < rain.count
                    x: 26 + (index + 0.5) * 46 / rain.count + 6 - f * 10
                    y: 52 + f * 40
                    width: 3
                    height: 11
                    radius: 1.5
                    rotation: 14
                    color: Theme.wxRain
                    opacity: art._fade(f)
                }
            }
        }

        // ---- snow: flakes tumble and sway ------------------------------------
        Item {
            id: snow
            anchors.fill: parent
            opacity: art.kind === "snow" ? 1 : 0
            visible: opacity > 0.001
            Behavior on opacity { Glide { } }
            readonly property real t: visible ? art.time : 0
            readonly property int count: art.intensity === 1 ? 4 : art.intensity === 3 ? 8 : 6
            Repeater {
                model: 8
                Item {
                    id: flake
                    required property int index
                    readonly property real f: art._fract(snow.t / 2.6 + index * 0.618)
                    visible: index < snow.count
                    x: 26 + (index + 0.5) * 48 / snow.count - 5 + 4 * Math.sin(snow.t * 1.7 + index * 2.1)
                    y: 50 + f * 42
                    width: 10
                    height: 10
                    rotation: snow.t * (index % 2 ? 50 : -50)
                    scale: 0.7 + 0.3 * art._fract(index * 0.37)
                    opacity: art._fade(f)
                    Repeater {
                        model: 3
                        Rectangle {
                            required property int index
                            anchors.centerIn: parent
                            width: 1.8
                            height: 10
                            radius: 0.9
                            rotation: index * 60
                            color: Theme.fg0
                        }
                    }
                }
            }
        }

        // ---- the cloud in front ----------------------------------------------
        Item {
            id: frontCloud
            width: 100
            height: 100
            x: art.cloudX
            y: art.cloudY
            scale: art.cloudS
            Behavior on x { Glide { } }
            Behavior on y { Glide { } }
            Behavior on scale { Glide { } }
            opacity: art.kind !== "sun" ? 1 : 0
            visible: opacity > 0.001
            Behavior on opacity { Glide { } }
            readonly property real t: visible ? art.time : 0
            Cloud {
                x: 1.5 * Math.sin(frontCloud.t * 0.5)
                y: 1.8 * Math.sin(frontCloud.t * 1.3)
                tone: art.kind === "thunder" ? Theme.fg2 : art.wet ? Theme.fg1 : Theme.fg0
                glow: art.flash
            }
        }

        // ---- fog: bands roll back and forth under the cloud ------------------
        Item {
            id: fog
            anchors.fill: parent
            opacity: art.kind === "fog" ? 1 : 0
            visible: opacity > 0.001
            Behavior on opacity { Glide { } }
            readonly property real t: visible ? art.time : 0
            Repeater {
                model: [{ y: 64, w: 62 }, { y: 76, w: 48 }, { y: 88, w: 56 }]
                Rectangle {
                    required property var modelData
                    required property int index
                    width: modelData.w
                    height: 5
                    radius: 2.5
                    y: modelData.y
                    x: 50 - width / 2 + 7 * Math.sin(fog.t * 0.8 + index * 2.2)
                    color: Theme.fg2
                    opacity: 0.9 - index * 0.2
                }
            }
        }
    }
}
