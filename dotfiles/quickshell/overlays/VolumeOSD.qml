// ~/.config/quickshell/overlays/VolumeOSD.qml — volume on-screen display.
//
// A passive, bottom-center pill that pops up whenever the volume changes and
// fades out 1.5s later. It NEVER grabs pointer/keyboard focus (empty input
// mask → fully click-through), so it's a pure readout that can't get in the
// way of whatever is underneath it.
//
// It shows for two reasons:
//   • `qs ipc call audio nudge up|down` (or `show`) — fired by the niri
//     XF86Audio* binds right after they nudge wpctl, so a keyboard volume
//     change pops the OSD instantly (the niri bind keeps the wpctl call
//     itself, so volume still works even if Quickshell is down — the OSD is
//     best-effort on top);
//   • Services.Audio.bumped() — any other change (sidebar scroll, pavucontrol)
//     pops it too, for consistent feedback.
//
// Motion: it pops in on a spring and drops away as it fades; the speaker
// glyph morphs between levels and the percentage rolls. Pressing up at 100%
// (or down at 0%) stretches the pill that way and it springs back, like iOS.

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "../services" as Services
import "../theme"
import "../ui"

Scope {
    id: scope

    function showOSD() {
        // Arriving it springs up from 60%; each later step taps it, so the
        // pill answers every key press.
        if (!osd.shown) pop.startFrom(Theme.expressive ? 0.6 : 0.94)
        else pop.kick(0.9)
        osd.shown = true
        hideTimer.restart()
    }
    // A press past the end of the range: stretch towards it.
    function bump(dir) {
        stretchDir = dir
        stretch.kick(2.2)
    }
    property int stretchDir: 1

    // Keyboard path: niri runs wpctl, then pokes this so the OSD reflects the
    // already-applied value (refresh() re-probes; the bar animates to it).
    IpcHandler {
        target: "audio"
        function show(): void { Services.Audio.refresh(); scope.showOSD() }
        function nudge(dir: string): void {
            var v = Services.Audio.volume
            Services.Audio.refresh()
            scope.showOSD()
            if (dir === "up" && v >= 100) scope.bump(1)
            else if (dir === "down" && v <= 0) scope.bump(-1)
        }
    }

    // Any other volume change (scroll on the sidebar button, pavucontrol, …).
    Connections {
        target: Services.Audio
        function onBumped() { scope.showOSD() }
    }

    Timer { id: hideTimer; interval: 1500; onTriggered: osd.shown = false }

    Spring { id: pop; to: 1; response: 0.4; damping: 0.55; epsilon: 0.001 }
    Spring { id: stretch; to: 1; response: 0.32; damping: 0.4; epsilon: 0.0005 }

    PanelWindow {
        id: osd
        property bool shown: false
        // Stay mapped through the fade-out, then unmap.
        visible: shown || card.opacity > 0.01

        anchors { bottom: true }
        margins.bottom: 88
        exclusiveZone: 0
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.namespace: "quickshell-osd"
        // Empty input region — fully click-through, never steals focus.
        mask: Region {}
        color: "transparent"

        // Room around the pill for its pop and stretch.
        implicitWidth: 340
        implicitHeight: 80

        Rectangle {
            id: card
            anchors.centerIn: parent
            width: 300
            height: 64
            radius: 18
            color: Theme.tint(Theme.base, 0.96)
            border.color: Qt.rgba(1, 1, 1, 0.07)
            border.width: 1

            opacity: osd.shown ? 1 : 0
            Behavior on opacity { Anim { duration: osd.shown ? Theme.animFast : Theme.animExit; easing.bezierCurve: osd.shown ? Theme.easeOut : Theme.easeIn } }
            transform: [
                Scale { origin.x: card.width / 2; origin.y: card.height; xScale: pop.value; yScale: pop.value },
                Scale { origin.x: scope.stretchDir > 0 ? 0 : card.width; origin.y: card.height / 2; xScale: stretch.value; yScale: 2 - stretch.value },
                Translate {
                    y: osd.shown ? 0 : 10
                    Behavior on y { id: dropB; Anim { duration: dropB.targetValue > 0 ? Theme.animExit : 0; easing.bezierCurve: Theme.easeIn } }
                }
            ]

            readonly property color accent: Services.Audio.muted ? Theme.fg3 : Theme.blue

            Row {
                anchors.fill: parent
                anchors.leftMargin: 18
                anchors.rightMargin: 18
                spacing: 14

                // Speaker glyph (tier / muted), morphing between them.
                MorphGlyph {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 24
                    text: Services.Audio.glyph
                    color: card.accent
                    family: "JetBrainsMono Nerd Font"
                    pixelSize: 22
                }

                // Progress track + fill.
                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - 24 - 44 - 28   // glyph + percent + spacing
                    height: 6
                    radius: 3
                    color: Qt.rgba(1, 1, 1, 0.10)

                    Rectangle {
                        anchors.left: parent.left
                        anchors.top: parent.top
                        anchors.bottom: parent.bottom
                        width: parent.width * Math.max(0, Math.min(100, Services.Audio.volume)) / 100
                        radius: parent.radius
                        color: card.accent
                        Behavior on width { Anim { duration: Theme.animFast } }
                        Behavior on color { ColorAnim { } }
                    }
                }

                // Percent readout; the digits roll.
                Item {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 44
                    height: pct.implicitHeight
                    RollingText {
                        id: pct
                        anchors.right: parent.right
                        text: Services.Audio.muted ? "Muted" : (Services.Audio.volume + "%")
                        color: Services.Audio.muted ? Theme.fg3 : Theme.fg0
                        family: "JetBrainsMono Nerd Font"
                        pixelSize: 13
                        weight: Font.DemiBold
                    }
                }
            }
        }
    }
}
