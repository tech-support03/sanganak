import QtQuick
import QtQuick.Shapes
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Services.Mpris
import "../theme"
import "../ui"
import "../services" as Services

// bars/TopBar.qml — the media notch.
//
// Caelestia-style top bar: invisible at rest, a wide top-center hover target
// expands into a black media notch (art, source, controls, progress). While media plays it shows a waveform that
// floats with no background, and expands the card on hover. With nothing to
// control, its play button opens the YouTube Music player (sanganak-music).
//
// Motion: the notch grows down out of the top edge (or out of the waveform)
// on a spring with a little give, like the Dynamic Island, and its contents
// follow in a short cascade (art, words, controls, progress). Leaving, the
// contents go first and the notch pulls back up. A new track crossfades the
// art and slides the words in from the side you skipped to; play / pause
// morph; the waveform rises from its centre outward.
Item {
    id: root

    // ---- active MPRIS player ------------------------------------------------
    // Pick the player that's actually relevant: Playing > Paused > Stopped.
    // Within a tier, prefer one with track metadata, and de-rank Chromium
    // because its MPRIS lingers in "Stopped" state long after any audio is
    // gone and steals priority from Spotify / other real players.
    readonly property var players: Mpris.players ? Mpris.players.values : []
    readonly property var player: {
        const ps = players
        if (!ps || ps.length === 0) return null
        let best = null
        let bestScore = -1
        for (let i = 0; i < ps.length; i++) {
            const p = ps[i]
            if (!p) continue
            let score = 0
            if (p.isPlaying) score += 1000
            else if (p.playbackState === MprisPlaybackState.Paused) score += 500
            if (p.trackTitle && p.trackTitle.length > 0) score += 50
            // Penalise chromium-based MPRIS entries — they're noisy
            const id = (p.identity || "") + " " + (p.dbusName || "")
            if (/chrom(e|ium)/i.test(id)) score -= 200
            if (score > bestScore) { best = p; bestScore = score }
        }
        return best
    }

    // Fallback: detect audio playing via PipeWire even when MPRIS isn't exposed
    // (e.g. Chrome casting to Google Home, which skips MPRIS entirely)
    property bool pipeWireAudioActive: false
    Process {
        id: audioCheckProc
        command: ["sh", "-c", "pactl list sink-inputs short 2>/dev/null | grep -q 'RUNNING' && echo 1 || echo 0"]
        stdout: StdioCollector {
            onStreamFinished: root.pipeWireAudioActive = (this.text.trim() === "1")
        }
    }
    Timer {
        interval: 2000
        repeat: true
        running: true
        triggeredOnStart: true
        onTriggered: audioCheckProc.running = true
    }

    readonly property bool mediaActive: (player !== null && player.isPlaying) || root.pipeWireAudioActive

    // Bring the playing app forward: MPRIS raise() first (browsers use it to
    // switch to the playing tab), then focus its window in case the app
    // ignores raise (Spotify on Linux often does).
    // The way the last skip went (1 next, -1 previous): the words slide that way.
    property int skipDir: 1

    function raisePlayer() {
        const p = root.player
        if (!p) return
        if (p.canRaise) p.raise()
        const names = [p.desktopEntry || "", p.identity || ""].filter(n => n.length > 0)
        if (names.length > 0) { raiseTimer.names = names; raiseTimer.restart() }
    }

    Timer { id: raiseTimer; interval: 150; property var names: []; onTriggered: Services.Niri.focusApp(names) }

    // Track position for the progress line; MPRIS only pushes it on seeks.
    Timer {
        interval: 1000
        repeat: true
        running: root.player !== null && root.player.isPlaying
        onTriggered: if (root.player) root.player.positionChanged()
    }

    // ---- cava waveform (only runs while media is playing) -------------------
    // Skipped entirely in the light profile: spawning cava + driving a 30fps
    // animated bar set is the single most expensive idle cost on Intel HD 5000,
    // and it's pure eye-candy. The rest of the top-bar dashboard is unaffected.
    property var bars: []
    Process {
        id: cavaProc
        running: root.mediaActive && !Services.Profile.light
        command: ["sh", "-c", "command -v cava >/dev/null && exec cava -p " + Qt.resolvedUrl("../cava.conf").toString().replace("file://", "")]
        stdout: SplitParser {
            onRead: line => {
                const parts = line.split(";").filter(s => s.length > 0).map(s => parseInt(s, 10))
                if (parts.length > 0)
                    root.bars = parts
            }
        }
    }

    // When Spotify Connect streams to Chromecast/Google Home, audio never
    // passes through PipeWire so cava gets silence. Fall back to a simulated
    // waveform driven by layered sine waves so the bar animation still plays.
    readonly property bool cavaHasSignal: {
        const b = root.bars
        if (!b || b.length === 0) return false
        let sum = 0
        for (let i = 0; i < b.length; i++) sum += b[i]
        return sum > 20
    }
    property var simBars: []
    property real simT: 0
    Timer {
        interval: 33  // ~30 fps
        repeat: true
        running: root.mediaActive && !root.cavaHasSignal && !Services.Profile.light
        onTriggered: {
            root.simT += 0.033
            const t = root.simT
            const count = 44
            const out = []
            for (let i = 0; i < count; i++) {
                const x = i / (count - 1)
                // Bell-curve envelope so edges are quieter like real music
                const env = Math.exp(-Math.pow((x - 0.5) * 3.2, 2))
                // Three sine layers at coprime frequencies for organic motion
                const v = 0.45 * Math.sin(t * 2.3 + x * 9.1)
                          + 0.35 * Math.sin(t * 3.9 + x * 4.7)
                          + 0.20 * Math.sin(t * 6.1 + x * 14.3)
                const norm = (v + 1) / 2   // [0,1]
                out.push(Math.round(norm * env * 1000))
            }
            root.simBars = out
        }
    }
    readonly property var displayBars: root.cavaHasSignal ? root.bars : root.simBars

    // ---- one panel per monitor ---------------------------------------------
    Variants {
        model: Quickshell.screens

        PanelWindow {
            id: win
            required property var modelData
            screen: modelData

            anchors { top: true; left: true; right: true }
            exclusiveZone: 0
            exclusionMode: ExclusionMode.Ignore
            color: "transparent"
            implicitHeight: 380
            WlrLayershell.namespace: "sanganak-topbar"
            WlrLayershell.layer: WlrLayer.Top

            // 0 = hidden, 1 = floating waveform, 2 = expanded dashboard
            // Light profile has no floating-waveform state (mode 1) — the bar is
            // simply hidden at rest and still expands to the full dashboard (mode
            // 2) on hover, so nothing is lost but the animated waveform strip.
            readonly property int mode: (hover.hovered || cardHover.hovered)
                                        ? 2 : ((root.mediaActive && !Services.Profile.light) ? 1 : 0)

            readonly property real cardW: mode === 2 ? 460
                                        : mode === 1 ? wave.implicitWidth + 48
                                        : 220
            readonly property real cardH: mode === 2 ? 132
                                        : mode === 1 ? 44
                                        : 0
            // Expanding is elastic, like the Dynamic Island: it swells past
            // its size and settles; collapsing pulls back up with less give.
            Spring { id: cw; to: win.cardW; response: win.mode === 2 ? 0.5 : 0.32; damping: win.mode === 2 ? Theme.springBouncy : 0.9; epsilon: 0.1 }
            Spring { id: ch; to: win.cardH; response: win.mode === 2 ? 0.5 : 0.32; damping: win.mode === 2 ? Theme.springBouncy : 0.9; epsilon: 0.1 }
            // The black notch shows while expanded and while pulling back up from
            // that; the floating waveform never has it.
            property bool notchOn: false
            onModeChanged: {
                if (mode === 2) notchOn = true
                else if (mode === 1) notchOn = false
            }

            mask: Region { item: hitbox }

            Item {
                id: hitbox
                anchors.horizontalCenter: parent.horizontalCenter
                y: 0
                // Kept deliberately tight: this region is the window's input
                // mask, so every pixel of it eats clicks meant for the app
                // underneath. At rest it is a thin strip at the very top edge,
                // which the pointer still reaches by slamming into the edge.
                width: win.mode === 2 ? win.cardW + 80
                     : win.mode === 1 ? win.cardW + 40
                     : 320
                height: win.mode === 2 ? win.cardH + 40
                      : win.mode === 1 ? win.cardH + 16
                      : 6
                HoverHandler { id: hover }
            }

            // ---- the notch ---------------------------------------------------
            // Opened, the dashboard is a solid black notch hanging from the top
            // edge, like a MacBook notch / Dynamic Island: the top corners flare
            // OUT into the screen edge with concave curves, the bottom corners
            // round in. Drawn as one vector path behind the card so it tracks
            // the card's open/close animation exactly.
            Shape {
                id: notch
                // Corner radii shrink with the notch so its outline stays whole
                // while it grows out of (and back into) the edge.
                readonly property real flare: Math.min(Theme.screenRadius, card.height / 2)   // concave top corners
                readonly property real round: Math.min(26, card.height - flare, card.width / 2) // convex bottom corners
                x: card.x - flare
                y: 0
                width: card.width + flare * 2
                height: card.height
                opacity: win.notchOn ? 1 : 0
                visible: opacity > 0 && card.height > 0.5
                preferredRendererType: Shape.CurveRenderer
                Behavior on opacity { Anim { duration: Theme.animFast } }

                ShapePath {
                    fillColor: Theme.bezel
                    strokeWidth: -1
                    startX: 0; startY: 0
                    // top-left flare: concave, curving from the screen edge into the side
                    PathArc { x: notch.flare; y: notch.flare; radiusX: notch.flare; radiusY: notch.flare; direction: PathArc.Clockwise }
                    PathLine { x: notch.flare; y: notch.height - notch.round }
                    // bottom-left: convex round
                    PathArc { x: notch.flare + notch.round; y: notch.height; radiusX: notch.round; radiusY: notch.round; direction: PathArc.Counterclockwise }
                    PathLine { x: notch.width - notch.flare - notch.round; y: notch.height }
                    // bottom-right: convex round
                    PathArc { x: notch.width - notch.flare; y: notch.height - notch.round; radiusX: notch.round; radiusY: notch.round; direction: PathArc.Counterclockwise }
                    PathLine { x: notch.width - notch.flare; y: notch.flare }
                    // top-right flare: concave, back out to the screen edge
                    PathArc { x: notch.width; y: 0; radiusX: notch.flare; radiusY: notch.flare; direction: PathArc.Clockwise }
                    PathLine { x: 0; y: 0 }
                }
            }

            // ---- the visible card (content holder; the notch paints it) ------
            Rectangle {
                id: card
                anchors.horizontalCenter: parent.horizontalCenter
                y: 0

                width: cw.value
                height: Math.max(0, ch.value)
                clip: true

                // The notch shape behind supplies the black; waveform mode floats.
                color: "transparent"

                // Keeps bar expanded while cursor is anywhere on the card
                HoverHandler { id: cardHover }

                // ---- waveform (mode 1 — floating, no background) ------------
                Waveform {
                    id: wave
                    anchors.centerIn: parent
                    bars: root.displayBars
                    // Rises from its centre outward; settles back from the edges.
                    level: win.mode === 1 ? 1 : 0
                    EnterExit on level { enter: 520 }
                    opacity: win.mode === 1 ? 1 : 0
                    visible: opacity > 0
                    Behavior on opacity { Anim { duration: Theme.animFast } }
                }

                // ---- media (mode 2) -------------------------------------------
                Item {
                    id: media
                    anchors.fill: parent
                    anchors.leftMargin: 26
                    anchors.rightMargin: 26
                    anchors.topMargin: 16
                    anchors.bottomMargin: 18
                    // Leaving, the contents go before the notch does.
                    opacity: win.mode === 2 ? 1 : 0
                    visible: opacity > 0
                    Behavior on opacity { enabled: win.mode !== 2; Anim { duration: Theme.animExit; easing.bezierCurve: Theme.easeIn } }

                    // The cascade: one reveal per part, each a beat after the last
                    // (art, words, controls, progress).
                    property real artR: win.mode === 2 ? 1 : 0
                    Cascade on artR { lead: 90; curve: Theme.easePop }
                    property real textR: win.mode === 2 ? 1 : 0
                    Cascade on textR { lead: 150 }
                    property real ctlR: win.mode === 2 ? 1 : 0
                    Cascade on ctlR { lead: 210; curve: Theme.easePop }
                    property real barR: win.mode === 2 ? 1 : 0
                    Cascade on barR { lead: 270 }

                    readonly property var p: root.player
                    readonly property real progress: p && p.length > 0 ? Math.min(1, p.position / p.length) : 0
                    // Nothing to control: no player, or only an empty one (a
                    // browser's leftover "Stopped" entry). Play then opens the
                    // YouTube Music player (sanganak-music), which resumes its
                    // last queue; once it runs it is the player here.
                    readonly property bool idle: !p || (!p.isPlaying
                        && p.playbackState !== MprisPlaybackState.Paused
                        && !(p.trackTitle && p.trackTitle.length > 0))

                    // Source: art + text. Clicking it brings the playing app/tab forward.
                    Item {
                        id: source
                        anchors.left: parent.left
                        anchors.right: controls.left
                        anchors.rightMargin: 18
                        anchors.top: parent.top
                        height: 72

                        HoverHandler { id: sourceHover; cursorShape: media.p ? Qt.PointingHandCursor : Qt.ArrowCursor }
                        TapHandler { onTapped: root.raisePlayer() }

                        Rectangle {
                            id: artBox
                            width: 72; height: 72
                            radius: 12
                            clip: true
                            color: Theme.surfaceTint
                            scale: (sourceHover.hovered && media.p ? 1.06 : 1.0) * (0.55 + 0.45 * media.artR)
                            opacity: media.artR
                            // Only the hover once it has landed (not its own pop).
                            Behavior on scale { enabled: Math.abs(media.artR - 1) < 0.0001; Anim { duration: Theme.animMed; easing.bezierCurve: Theme.easePop } }

                            // A new track's art fades in over the last one.
                            readonly property string url: media.p ? (media.p.trackArtUrl || "") : ""
                            onUrlChanged: {
                                if (artImg.status === Image.Ready && String(artImg.source) !== "") {
                                    artOld.source = artImg.source
                                    artOld.opacity = 1
                                }
                                artImg.scale = Theme.expressive ? 1.25 : 1
                                artImg.source = url
                                if (url === "") artOld.opacity = 0
                            }
                            Component.onCompleted: artImg.source = url
                            Image {
                                id: artOld
                                anchors.fill: parent
                                fillMode: Image.PreserveAspectCrop
                                opacity: 0
                                Behavior on opacity { Anim { duration: Theme.animFast } }
                            }
                            Image {
                                id: artImg
                                anchors.fill: parent
                                fillMode: Image.PreserveAspectCrop
                                opacity: status === Image.Ready ? 1 : 0
                                Behavior on opacity { Anim { duration: Theme.animMed } }
                                Behavior on scale { Anim { duration: Theme.animSlow; easing.bezierCurve: Theme.easeEnter } }
                                onStatusChanged: if (status === Image.Ready) { scale = 1; artOldOut.restart() }
                            }
                            Timer { id: artOldOut; interval: Theme.animMed; onTriggered: artOld.opacity = 0 }
                            Text {
                                anchors.centerIn: parent
                                text: "♪"
                                color: Theme.accentDim
                                font.pixelSize: 28
                                opacity: artImg.status !== Image.Ready ? 1 : 0
                                Behavior on opacity { Anim { duration: Theme.animFast } }
                            }
                        }

                        Column {
                            id: words
                            opacity: media.textR * wordsFade
                            transform: Translate { x: (1 - media.textR) * -(Theme.travel + 8) + words.shift }
                            // A new track's words slide in from the side it was skipped to.
                            property real shift: 0
                            property real wordsFade: 1
                            readonly property string key: media.idle ? "idle" : (media.p ? (media.p.trackTitle || "") + "|" + (media.p.trackArtist || "") : "")
                            onKeyChanged: {
                                if (media.textR < 1 || !Theme.expressive) return
                                shift = 40 * root.skipDir
                                wordsFade = 0
                                wordsIn.restart()
                                root.skipDir = 1
                            }
                            ParallelAnimation {
                                id: wordsIn
                                NumberAnimation { target: words; property: "shift"; to: 0; duration: Theme.animEnter; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeBounce }
                                NumberAnimation { target: words; property: "wordsFade"; to: 1; duration: Theme.animMed; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOut }
                            }
                            anchors.left: artBox.right
                            anchors.leftMargin: 14
                            anchors.right: parent.right
                            anchors.verticalCenter: artBox.verticalCenter
                            spacing: 3

                            Text {
                                width: parent.width
                                visible: !!media.p && !media.idle
                                text: media.p ? (media.p.identity || "").toUpperCase() + (sourceHover.hovered ? "  ↗" : "") : ""
                                color: sourceHover.hovered ? Theme.accentBright : Theme.fg3
                                font.family: Theme.fontSans
                                font.pixelSize: 9
                                font.weight: Font.Medium
                                font.letterSpacing: 1.6
                                elide: Text.ElideRight
                                Behavior on color { ColorAnim { } }
                            }
                            Text {
                                width: parent.width
                                text: media.idle ? "Nothing playing" : (media.p.trackTitle || "Unknown track")
                                color: Theme.blueBright
                                font.family: Theme.fontSans
                                font.pixelSize: 14
                                font.weight: Font.DemiBold
                                elide: Text.ElideRight
                            }
                            Text {
                                width: parent.width
                                visible: !!(media.p && media.p.trackArtist) && !media.idle
                                text: media.p ? (media.p.trackArtist || "") : ""
                                color: Theme.fg2
                                font.family: Theme.fontSans
                                font.pixelSize: 11
                                elide: Text.ElideRight
                            }
                            Text {
                                width: parent.width
                                visible: media.idle
                                text: "Play for YouTube Music"
                                color: Theme.fg3
                                font.family: Theme.fontSans
                                font.pixelSize: 11
                                elide: Text.ElideRight
                            }
                        }
                    }

                    // Transport controls. Idle, only play shows: it opens the
                    // YouTube Music player.
                    Row {
                        id: controls
                        anchors.right: parent.right
                        anchors.verticalCenter: source.verticalCenter
                        spacing: 6
                        opacity: media.ctlR
                        transform: Translate { y: (1 - media.ctlR) * -18 }

                        component Ctl: Rectangle {
                            id: ctl
                            property string glyph: ""
                            property bool big: false
                            signal activated()
                            width: big ? 44 : 34
                            height: width
                            radius: width / 2
                            color: big ? Qt.rgba(1, 1, 1, ctlHover.hovered ? 0.16 : 0.10)
                                       : Qt.rgba(1, 1, 1, ctlHover.hovered ? 0.08 : 0)
                            scale: ctlTap.pressed ? 0.86 : 1.0
                            anchors.verticalCenter: parent.verticalCenter
                            Behavior on color { ColorAnim { } }
                            Behavior on scale { Anim { duration: Theme.animFast; easing.bezierCurve: Theme.easeBounce } }
                            // Play ⇄ pause morph rather than swap.
                            MorphGlyph {
                                anchors.centerIn: parent
                                text: ctl.glyph
                                color: ctlHover.hovered ? Theme.fg0 : Theme.fg1
                                pixelSize: ctl.big ? 18 : 15
                            }
                            HoverHandler { id: ctlHover; cursorShape: Qt.PointingHandCursor }
                            TapHandler { id: ctlTap; onTapped: ctl.activated() }
                        }

                        Ctl { glyph: "\uF048"; visible: !media.idle; onActivated: if (media.p) { root.skipDir = -1; media.p.previous() } }
                        Ctl {
                            big: true
                            glyph: media.p && media.p.isPlaying ? "\uF04C" : "\uF04B"
                            onActivated: {
                                if (media.idle) Services.Niri.spawn(["sanganak-music", "--play"])
                                else media.p.togglePlaying()
                            }
                        }
                        Ctl { glyph: "\uF051"; visible: !media.idle; onActivated: if (media.p) { root.skipDir = 1; media.p.next() } }
                    }

                    // Track progress.
                    Rectangle {
                        id: track
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        height: 4
                        radius: 2
                        color: Qt.rgba(1, 1, 1, 0.10)
                        visible: !!(media.p && media.p.length > 0)
                        opacity: media.barR
                        // Draws itself in from the left.
                        transform: Scale { xScale: Math.max(0, media.barR) }
                        Rectangle {
                            id: fill
                            width: parent.width * media.progress
                            height: parent.height
                            radius: 2
                            color: Theme.accent
                            // Playing, it glides second to second (the position
                            // is re-read every second); a seek or a new track
                            // eases to its new place instead of sweeping slowly.
                            Behavior on width {
                                id: progB
                                NumberAnimation {
                                    readonly property bool jump: Math.abs(progB.targetValue - fill.width) > track.width * 0.03
                                    duration: jump ? Theme.animEnter : 1000
                                    easing.type: jump ? Easing.BezierSpline : Easing.Linear
                                    easing.bezierCurve: Theme.easeOut
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
