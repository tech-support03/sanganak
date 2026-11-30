// ~/.config/quickshell/overlays/PowerFlyout.qml — power menu flyout.
//
// Triggered by `qs ipc call power toggle` (wired to Mod+Escape in niri).
// Same overlay idiom as Launcher.qml: full-screen Overlay layer with a
// dim backdrop, click-outside / Escape closes, focus is exclusive while
// open. Arrow keys move the selection, Enter fires it.
//
// Power verbs go through `systemctl` (poweroff/reboot/suspend) — these
// route through logind + polkit, so the active-session user can run them
// without a password. NB: `loginctl` does NOT have these verbs (only
// session/seat management), so the earlier loginctl-based wiring silently
// failed. Lock matches the niri Mod+L invocation (sanganak-lock → hyprlock,
// the only lock surface; widgets on the main monitor, the rest blurred).
//
// Motion: the card settles in and its rows cascade after it; the selection
// is one pill that slides between rows (red on the destructive ones). The
// chosen row pulses; Sign out, Reboot and Power off first fade the screen to
// black (~320 ms) and then run, so the session ends on black rather than
// mid-frame. Should the command not end the session, the black lifts again.

import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "../theme"
import "../ui"

Scope {
    id: scope

    property bool active: false
    property int  selected: 0
    // These end the session: fade to black before running them.
    readonly property var fadesOut: ["Sign out", "Reboot", "Power off"]
    property int firedIdx: -1

    // Every action runs through `sh -c` so the shell handles PATH resolution
    // and the wrapper's stderr can be redirected to a log file (`~/.cache/qs-
    // power.log`). Without the sh layer, calling `loginctl poweroff` directly
    // through execDetached was a no-op on this setup — wrapping it the same
    // way the Lock action is wrapped makes everything fire reliably.
    readonly property var actions: [
        { label: "Lock",      glyph: "",  shell: "sanganak-lock",                                                            danger: false },
        { label: "Sign out",  glyph: "󰍃",  shell: "niri msg action quit --skip-confirmation",                                 danger: false },
        { label: "Suspend",   glyph: "󰒲",  shell: "systemctl suspend",                                                        danger: false },
        { label: "Reboot",    glyph: "󰜉",  shell: "systemctl reboot",                                                         danger: true  },
        { label: "Power off", glyph: "",  shell: "systemctl poweroff",                                                       danger: true  },
    ]

    function open() {
        panel.visible = true
        selected = 0
        firedIdx = -1
        blackout.opacity = 0
        active = true
        Qt.callLater(() => content.forceActiveFocus())
    }
    function close() {
        active = false
        hideTimer.restart()
    }
    function toggle() { active ? close() : open() }

    function fire(i) {
        const a = actions[i]
        if (!a || firedIdx >= 0) return
        firedIdx = i
        if (fadesOut.indexOf(a.label) !== -1) { fadeToBlack.restart(); return }
        run(a)
        close()
    }
    function run(a) {
        // execDetached forks+execs the child as an independent process so it
        // survives Quickshell — critical for `loginctl poweroff`/`reboot`,
        // which kill the parent before they finish. Wrap in sh -c so stderr
        // is captured for postmortem debugging if a future verb ever stops
        // firing again.
        Quickshell.execDetached(["sh", "-c",
            "{ " + a.shell + "; } 2>>\"$HOME/.cache/qs-power.log\""])
    }
    SequentialAnimation {
        id: fadeToBlack
        NumberAnimation { target: blackout; property: "opacity"; to: 1; duration: Math.round(320 * Theme.slowdown); easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeIn }
        ScriptAction { script: { scope.run(scope.actions[scope.firedIdx]); stillHere.restart() } }
    }
    // The command didn't end the session (an inhibitor, an error): lift the black.
    Timer { id: stillHere; interval: 6000; onTriggered: { blackout.opacity = 0; scope.close() } }

    Timer {
        id: hideTimer
        interval: Theme.animExit + 60
        onTriggered: if (!scope.active) panel.visible = false
    }

    IpcHandler {
        target: "power"
        function toggle(): void { scope.toggle() }
        function show(): void   { scope.open() }
        function hide(): void   { scope.close() }
    }

    PanelWindow {
        id: panel
        visible: false
        color: "transparent"

        anchors { top: true; bottom: true; left: true; right: true }
        exclusiveZone: -1
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.namespace: "quickshell-power"
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

        // Dim backdrop. Lighter than the launcher's 0.84 so the desktop
        // stays partly visible behind the flyout.
        Rectangle {
            id: dim
            anchors.fill: parent
            color: Theme.tint(Theme.baseDeep, 0.55)
            opacity: scope.active ? 1 : 0
            EnterExit on opacity { }

            MouseArea {
                anchors.fill: parent
                onClicked: scope.close()
            }
        }

        Item {
            id: content
            anchors.fill: parent
            focus: true
            property real p: scope.active ? 1 : 0
            EnterExit on p { }
            opacity: p

            Keys.onEscapePressed: scope.close()
            Keys.onUpPressed:   scope.selected = (scope.selected - 1 + scope.actions.length) % scope.actions.length
            Keys.onDownPressed: scope.selected = (scope.selected + 1) % scope.actions.length
            Keys.onReturnPressed: scope.fire(scope.selected)
            Keys.onEnterPressed:  scope.fire(scope.selected)

            // The card: theme base with the accent edge the bar panels use, so
            // it re-themes live with everything else (pywal included).
            Rectangle {
                id: card
                anchors.centerIn: parent
                width: 320
                implicitHeight: list.implicitHeight + 28
                radius: Theme.radius
                color: Theme.tint(Theme.base, 0.90)
                border.color: Theme.panelEdge
                border.width: 1
                // Springs open from Theme.popFrom with a bounce, sharpening
                // out of a blur; the layer exists only while it moves.
                property real g: scope.active ? 1 : 0
                EnterExit on g { enterCurve: Theme.easePop }
                scale: Theme.popFrom + (1 - Theme.popFrom) * g
                layer.enabled: Theme.expressive && content.p < 0.995
                layer.effect: MultiEffect {
                    blurEnabled: true
                    blurMax: 32
                    blur: Math.min(1, (1 - content.p) * 1.6)
                }
                Behavior on color { ColorAnim { duration: Theme.animMed } }
                Behavior on border.color { ColorAnim { duration: Theme.animMed } }

                // The selection: one pill that slides between rows, with the
                // accent bar on its left edge; red on reboot / power off.
                readonly property color hue: scope.actions[scope.selected] && scope.actions[scope.selected].danger ? Theme.danger : Theme.accent
                SelectionPill {
                    id: pill
                    options: list
                    color: Theme.tint(card.hue, 0.16)
                    Behavior on color { ColorAnim { } }
                    Rectangle {
                        anchors.left: parent.left
                        anchors.verticalCenter: parent.verticalCenter
                        width: 3
                        height: 22
                        radius: 1.5
                        color: card.hue
                        Behavior on color { ColorAnim { } }
                    }
                }

                Column {
                    id: list
                    anchors.fill: parent
                    anchors.margins: 14
                    spacing: 4

                    Text {
                        text: "Power"
                        color: Theme.fg2
                        font.family: Theme.fontSans
                        font.pixelSize: 12
                        font.weight: Font.DemiBold
                        leftPadding: 4
                        bottomPadding: 6
                    }

                    Repeater {
                        model: scope.actions

                        delegate: Rectangle {
                            id: row
                            required property var modelData
                            required property int index
                            width: parent.width
                            height: 48
                            radius: Theme.radiusSmall

                            readonly property bool sel: scope.selected === row.index
                            readonly property bool active: sel
                            readonly property bool dangerous: !!modelData.danger
                            // Reboot / power off show the danger red only once
                            // they're selected; at rest every row is on-theme.
                            readonly property color hue: row.dangerous && row.sel ? Theme.danger : Theme.accent

                            // The fill is the sliding pill's; rows only show hover.
                            color: !row.sel && hh.hovered ? Theme.hoverFill : "transparent"
                            Behavior on color { ColorAnim { } }

                            // Cascade in after the card.
                            property real e: scope.active ? 1 : 0
                            Cascade on e { step: row.index; lead: 90; curve: Theme.easePop }
                            opacity: e
                            transform: Translate { y: (1 - row.e) * Theme.travel }

                            // Press, and a pulse when it fires.
                            property real pulse: 1
                            scale: (ma.pressed ? 0.94 : 1.0) * pulse
                            Behavior on scale { enabled: !pulseAnim.running; Anim { duration: Theme.animMed; easing.bezierCurve: Theme.easePop } }
                            SequentialAnimation {
                                id: pulseAnim
                                running: scope.firedIdx === row.index
                                NumberAnimation { target: row; property: "pulse"; to: 1.08; duration: 120; easing.type: Easing.OutQuad }
                                NumberAnimation { target: row; property: "pulse"; to: 1.0; duration: Theme.animMed + 60; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeBounce }
                            }

                            // Glyph tile.
                            Rectangle {
                                id: tile
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.left: parent.left
                                anchors.leftMargin: 12
                                width: 32; height: 32
                                radius: 10
                                color: Theme.tint(row.hue, row.sel ? 0.26 : 0.14)
                                Behavior on color { ColorAnim { } }
                                Text {
                                    anchors.centerIn: parent
                                    text: row.modelData.glyph
                                    color: row.hue
                                    font.family: Theme.fontMono
                                    font.pixelSize: 15
                                    Behavior on color { ColorAnim { } }
                                }
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.left: tile.right
                                anchors.leftMargin: 12
                                text: row.modelData.label
                                color: row.sel ? Theme.fg0 : Theme.fg1
                                font.family: Theme.fontSans
                                font.pixelSize: 14
                                Behavior on color { ColorAnim { } }
                            }

                            HoverHandler {
                                id: hh
                                onHoveredChanged: if (hovered) scope.selected = row.index
                            }
                            MouseArea {
                                id: ma
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: scope.fire(row.index)
                            }
                        }
                    }
                }
            }
        }
    
        // Fade to black before a session-ending action (above everything).
        Rectangle {
            id: blackout
            anchors.fill: parent
            color: "#000000"
            opacity: 0
            visible: opacity > 0
        }
    }
}
