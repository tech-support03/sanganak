// ~/.config/quickshell/overlays/ThemePicker.qml — theme switcher "menu".
//
// Triggered by `qs ipc call theme toggle` (wired to Mod+T in niri). Same
// overlay idiom as PowerFlyout/Launcher: full-screen Overlay layer, dim
// backdrop, click-outside / Escape closes, exclusive keyboard focus.
//
// Lists every saved theme (~/.config/rice/themes/*.theme) with its four-colour
// swatch, led by "wallpaper" — the pywal theme that follows the wallpaper (its
// swatch is the last wallpaper palette, ~/.config/rice/wal.palette); clicking
// one runs `rice-theme set <name>`. The shell re-themes live
// off Theme.qml's FileView, and the active marker tracks ~/.config/rice/theme.
// The cycle bind (Mod+Shift+T) calls `rice-theme next` directly — no overlay.
// Motion matches the power flyout: rows cascade in, one pill slides between
// them, the active marker grows into place. The switch itself crossfades the
// whole shell (Theme.qml).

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
    property var  themes: []          // [{ name, colors: [c1,c2,c3,c4] }]
    property string activeName: ""
    property int  selected: 0

    function open()   { panel.visible = true; lister.running = true; active = true;
                        Qt.callLater(() => content.forceActiveFocus()) }
    function close()  { active = false; hideTimer.restart() }
    function toggle() { active ? close() : open() }

    function apply(name) {
        if (!name) return
        Quickshell.execDetached(["sh", "-c", "rice-theme set " + name +
                                 " 2>>\"$HOME/.cache/qs-theme.log\""])
        close()
    }

    Timer { id: hideTimer; interval: Theme.animExit + 60; onTriggered: if (!scope.active) panel.visible = false }

    // Active theme name — tracked live so the ● marker is always right.
    FileView {
        path: Quickshell.env("HOME") + "/.config/rice/theme"
        watchChanges: true
        onFileChanged: reload()
        onLoaded: scope.activeName = text().trim()
    }

    // Theme list: one line per theme "name #c1 #c2 #c3 #c4", "wal" first when
    // pywal is installed.
    Process {
        id: lister
        command: ["sh", "-c",
            "if command -v wal >/dev/null 2>&1; then " +
            "echo \"wal $(grep -oE '#[0-9a-fA-F]{6}' \"$HOME/.config/rice/wal.palette\" 2>/dev/null | head -4 | tr '\\n' ' ')\"; fi; " +
            "for f in \"$HOME\"/.config/rice/themes/*.theme; do [ -e \"$f\" ] || continue; " +
            "n=$(basename \"$f\" .theme); " +
            "cs=$(grep -oE '#[0-9a-fA-F]{6}' \"$f\" | head -4 | tr '\\n' ' '); " +
            "echo \"$n $cs\"; done"]
        stdout: StdioCollector {
            onStreamFinished: {
                const out = []
                for (const line of this.text.trim().split("\n")) {
                    if (!line.trim()) continue
                    const t = line.trim().split(/\s+/)
                    out.push({ name: t[0], colors: t.slice(1, 5) })
                }
                scope.themes = out
            }
        }
    }

    IpcHandler {
        target: "theme"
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
        WlrLayershell.namespace: "quickshell-theme"
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

        Rectangle {
            anchors.fill: parent
            color: Theme.tint(Theme.baseDeep, 0.55)
            opacity: scope.active ? 1 : 0
            EnterExit on opacity { }
            MouseArea { anchors.fill: parent; onClicked: scope.close() }
        }

        Item {
            id: content
            anchors.fill: parent
            focus: true
            property real p: scope.active ? 1 : 0
            EnterExit on p { }
            opacity: p

            Keys.onEscapePressed: scope.close()
            Keys.onUpPressed:   scope.selected = (scope.selected - 1 + scope.themes.length) % Math.max(1, scope.themes.length)
            Keys.onDownPressed: scope.selected = (scope.selected + 1) % Math.max(1, scope.themes.length)
            Keys.onReturnPressed: if (scope.themes[scope.selected]) scope.apply(scope.themes[scope.selected].name)
            Keys.onEnterPressed:  if (scope.themes[scope.selected]) scope.apply(scope.themes[scope.selected].name)

            Rectangle {
                id: card
                anchors.centerIn: parent
                width: 320
                implicitHeight: col.implicitHeight + 28
                radius: 18
                color: Theme.tint(Theme.baseRaised, 0.50)
                border.color: Qt.rgba(1, 1, 1, 0.09)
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
                Behavior on implicitHeight { Anim { } }

                SelectionPill { options: col; color: Theme.tint(Theme.accent, 0.18) }

                Column {
                    id: col
                    anchors.fill: parent
                    anchors.margins: 14
                    spacing: 4

                    Text {
                        text: "Themes"
                        color: Theme.fg2
                        font.family: Theme.fontSans
                        font.pixelSize: 12
                        font.weight: Font.DemiBold
                        bottomPadding: 6
                    }

                    Repeater {
                        model: scope.themes

                        delegate: Rectangle {
                            id: row
                            required property var modelData
                            required property int index
                            width: parent.width
                            height: 44
                            radius: 12

                            readonly property bool isActive: modelData.name === scope.activeName
                            readonly property bool sel: scope.selected === row.index
                            readonly property bool active: sel

                            // The fill is the sliding pill's; rows only show hover.
                            color: !row.sel && hh.hovered ? Qt.rgba(1, 1, 1, 0.06) : "transparent"
                            Behavior on color { ColorAnim { } }
                            scale: ma.pressed ? 0.95 : 1.0
                            Behavior on scale { Anim { duration: Theme.animMed; easing.bezierCurve: Theme.easePop } }
                            property real e: scope.active ? 1 : 0
                            Cascade on e { step: row.index; lead: 90; curve: Theme.easePop }
                            opacity: e
                            transform: Translate { y: (1 - row.e) * Theme.travel }

                            // The active theme: a ring whose centre grows in.
                            Item {
                                id: dot
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.left: parent.left
                                anchors.leftMargin: 14
                                width: 12; height: 12
                                Rectangle {
                                    anchors.fill: parent
                                    radius: width / 2
                                    color: "transparent"
                                    border.width: 1.5
                                    border.color: row.isActive ? Theme.accent : Theme.fg3
                                    Behavior on border.color { ColorAnim { } }
                                }
                                Rectangle {
                                    anchors.centerIn: parent
                                    width: 6; height: 6
                                    radius: 3
                                    color: Theme.accent
                                    scale: row.isActive ? 1 : 0
                                    Behavior on scale { Anim { easing.bezierCurve: Theme.easeBounce } }
                                }
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.left: dot.right
                                anchors.leftMargin: 12
                                text: row.modelData.name === "wal" ? "wallpaper (pywal)" : row.modelData.name
                                color: row.isActive ? Theme.fg0 : Theme.fg1
                                font.family: Theme.fontSans
                                font.pixelSize: 14
                            }

                            // four-colour swatch
                            Row {
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.right: parent.right
                                anchors.rightMargin: 14
                                spacing: 4
                                Repeater {
                                    model: row.modelData.colors
                                    delegate: Rectangle {
                                        required property var modelData
                                        required property int index
                                        width: 16; height: 16; radius: 4
                                        color: modelData
                                        // The swatches lift one after another under the pointer.
                                        transform: Translate {
                                            y: hh.hovered || row.sel ? -2 : 0
                                            Behavior on y { SequentialAnimation { PauseAnimation { duration: index * 25 } Anim { duration: Theme.animFast; easing.bezierCurve: Theme.easeBounce } } }
                                        }
                                        border.color: Qt.rgba(1, 1, 1, 0.12)
                                        border.width: 1
                                    }
                                }
                            }

                            HoverHandler { id: hh; onHoveredChanged: if (hovered) scope.selected = row.index }
                            MouseArea {
                                id: ma
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: scope.apply(row.modelData.name)
                            }
                        }
                    }
                }
            }
        }
    }
}
