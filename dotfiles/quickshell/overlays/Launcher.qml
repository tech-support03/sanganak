// ~/.config/quickshell/overlays/Launcher.qml — Launchpad-style app grid.
//
// Triggered by `qs ipc call launcher toggle` (wired to Mod+Space in niri).
// Full-screen Overlay layer with dim backdrop, centered search pill, and a
// paginated icon grid. Click outside / Escape / Enter (launches first match)
// all close the launcher.
//
// Icons are resolved through Quickshell.iconPath() using the system icon
// theme (Papirus-Dark). Apps come from DesktopEntries.
//
// Motion: opening, the desktop recedes behind the veil, the search pill drops
// in and the tiles cascade outward from the centre; closing is one quicker
// fade with a slight zoom. Typing keeps the tiles that still match and glides
// them to their new places (new ones pop in, dropped ones shrink away). The
// selection is one highlight that glides between tiles on a spring, and the
// grid scrolls smoothly to keep it in view. A launched app's tile zooms
// towards you as the launcher fades.

import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Widgets
import "../theme"
import "../ui"
import "../services" as Services

Scope {
    id: scope

    // ---- state -------------------------------------------------------------
    property string query: ""
    property var allApps: []
    property var results: []
    property bool active: false        // drives open/close animation
    property int  selectedIndex: 0     // keyboard-highlighted tile
    property int  launchIdx: -1        // the tile that zooms out on launch

    function launchSelected() {
        const i = scope.selectedIndex
        if (i >= 0 && i < scope.results.length) {
            scope.launchIdx = i
            Services.Niri.launch(scope.results[i])
            scope.close()
        }
    }

    // Move the keyboard selection by (dx, dy) cells, clamped to the result set.
    function moveSelection(dx, dy) {
        const n = scope.results.length
        if (n === 0) return
        const cols = grid.cols
        let i = scope.selectedIndex
        if (dx !== 0) {
            i = Math.max(0, Math.min(n - 1, i + dx))
        }
        if (dy !== 0) {
            const target = i + dy * cols
            // Don't wrap off the ends — clamp, but only jump rows if a row exists.
            if (target >= 0 && target < n) i = target
        }
        scope.selectedIndex = i
    }

    function buildAllApps() {
        const src = DesktopEntries.applications.values
        const out = []
        for (let i = 0; i < src.length; i++) {
            const e = src[i]
            if (!e || e.noDisplay || !e.name) continue
            out.push(e)
        }
        out.sort((a, b) => a.name.localeCompare(b.name))
        allApps = out
    }

    function recompute() {
        const q = query.trim().toLowerCase()
        if (q.length === 0) { results = allApps; return }
        const out = []
        for (let i = 0; i < allApps.length; i++) {
            const e = allApps[i]
            const name = (e.name || "").toLowerCase()
            const generic = (e.genericName || "").toLowerCase()
            const comment = (e.comment || "").toLowerCase()
            if (name.indexOf(q) !== -1 || generic.indexOf(q) !== -1 || comment.indexOf(q) !== -1)
                out.push(e)
        }
        // Prefer matches where the query is a prefix of the name.
        out.sort((a, b) => {
            const an = a.name.toLowerCase(), bn = b.name.toLowerCase()
            const ap = an.startsWith(q), bp = bn.startsWith(q)
            if (ap !== bp) return ap ? -1 : 1
            return an.localeCompare(bn)
        })
        results = out
    }

    onResultsChanged: {
        selectedIndex = 0
        scrollAnim.stop()
        grid.positionViewAtBeginning()
    }

    onQueryChanged: recompute()
    Component.onCompleted: { buildAllApps(); recompute() }

    Connections {
        target: DesktopEntries
        function onApplicationsChanged() { scope.buildAllApps(); scope.recompute() }
    }

    // ---- lifecycle ---------------------------------------------------------
    function open() {
        panel.visible = true
        scope.query = ""
        scope.selectedIndex = 0
        scope.launchIdx = -1
        if (grid.highlightItem) grid.highlightItem.snapNow()
        active = true
        // Forcing focus immediately races with the layer-shell handshake;
        // a single frame delay is enough for the surface to be ready.
        Qt.callLater(() => searchField.forceActiveFocus())
    }
    function close() {
        active = false
        // Let the fade-out finish before unmapping the surface.
        hideTimer.restart()
    }
    function toggle() { active ? close() : open() }

    Timer {
        id: hideTimer
        interval: Theme.animExit + 60
        onTriggered: if (!scope.active) panel.visible = false
    }

    IpcHandler {
        target: "launcher"
        function toggle(): void  { scope.toggle() }
        function show(): void    { scope.open() }
        function hide(): void    { scope.close() }
    }

    // ---- the overlay window ------------------------------------------------
    PanelWindow {
        id: panel
        visible: false
        color: "transparent"

        anchors { top: true; bottom: true; left: true; right: true }
        exclusiveZone: -1
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.namespace: "quickshell-launcher"
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

        // ---- dim backdrop --------------------------------------------------
        Rectangle {
            id: dim
            anchors.fill: parent
            color: Theme.tint(Theme.baseDeep, 0.84)
            opacity: scope.active ? 1 : 0
            EnterExit on opacity { }

            MouseArea {
                anchors.fill: parent
                onClicked: scope.close()
            }
        }

        // ---- content -------------------------------------------------------
        Item {
            id: content
            anchors.fill: parent
            focus: true
            // Arriving, it settles from larger, as if you had flown into it
            // (Launchpad); leaving, it flies past you again as it fades. The
            // light profile only fades.
            property real p: scope.active ? 1 : 0
            EnterExit on p { }
            opacity: p
            scale: Theme.expressive ? 1.12 - 0.12 * p : 1
            transformOrigin: Item.Center

            Keys.onEscapePressed: scope.close()

            // Search pill ----------------------------------------------------
            Rectangle {
                id: searchPill
                anchors.horizontalCenter: parent.horizontalCenter
                y: Math.max(80, (parent.height - innerColumnHeight) / 2 - 90)
                readonly property int innerColumnHeight: 60 + 24 + (4 * 168)
                width: 460
                height: 48
                radius: 24
                color: Qt.rgba(1, 1, 1, searchField.activeFocus ? 0.12 : 0.10)
                border.color: searchField.activeFocus ? Theme.tint(Theme.accent, 0.55) : Qt.rgba(1, 1, 1, 0.14)
                border.width: 1
                Behavior on color { ColorAnim { } }
                Behavior on border.color { ColorAnim { } }
                // Drops in as the launcher opens.
                property real r: scope.active ? 1 : 0
                Cascade on r { lead: 30; curve: Theme.easePop }
                opacity: r
                transform: Translate { y: (1 - searchPill.r) * -44 }

                Text {
                    id: searchIcon
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.left: parent.left
                    anchors.leftMargin: 20
                    text: ""   // nerd-font search glyph
                    color: Theme.fg2
                    font.family: "JetBrainsMono Nerd Font"
                    font.pixelSize: 15
                }

                TextField {
                    id: searchField
                    anchors.left: searchIcon.right
                    anchors.leftMargin: 12
                    anchors.right: parent.right
                    anchors.rightMargin: 18
                    anchors.verticalCenter: parent.verticalCenter
                    background: Item {}
                    color: Theme.fg0
                    placeholderText: "Search"
                    placeholderTextColor: Theme.fg2
                    font.family: Theme.fontSans
                    font.pixelSize: 16
                    verticalAlignment: TextInput.AlignVCenter
                    selectByMouse: true
                    onTextChanged: scope.query = text
                    onAccepted: scope.launchSelected()
                    Keys.onEscapePressed: scope.close()

                    // Arrow keys drive the grid selection instead of the text
                    // cursor — this is a launcher, the query is short and the
                    // grid is what you actually want to move through.
                    Keys.onPressed: (event) => {
                        switch (event.key) {
                        case Qt.Key_Right: scope.moveSelection(1, 0);  event.accepted = true; break
                        case Qt.Key_Left:  scope.moveSelection(-1, 0); event.accepted = true; break
                        case Qt.Key_Down:  scope.moveSelection(0, 1);  event.accepted = true; break
                        case Qt.Key_Up:    scope.moveSelection(0, -1); event.accepted = true; break
                        case Qt.Key_Tab:   scope.moveSelection(1, 0);  event.accepted = true; break
                        case Qt.Key_Backtab: scope.moveSelection(-1, 0); event.accepted = true; break
                        }
                    }
                }
            }

            // Icon grid ------------------------------------------------------
            GridView {
                id: grid
                anchors.top: searchPill.bottom
                anchors.topMargin: 36
                anchors.horizontalCenter: parent.horizontalCenter
                readonly property int cols: 7
                readonly property int rows: 4
                cellWidth: 168
                cellHeight: 168
                width: cols * cellWidth
                height: rows * cellHeight
                model: ScriptModel { values: scope.results }
                currentIndex: scope.selectedIndex
                onCurrentIndexChanged: ensureVisible(currentIndex)
                clip: true

                // Scroll just enough to show the selected tile, smoothly.
                function ensureVisible(i) {
                    if (i < 0) return
                    var top = Math.floor(i / cols) * cellHeight + originY
                    var want = contentY
                    if (top < contentY) want = top
                    else if (top + cellHeight > contentY + height) want = top + cellHeight - height
                    if (want === contentY) return
                    scrollAnim.to = want
                    scrollAnim.restart()
                }
                NumberAnimation {
                    id: scrollAnim
                    target: grid
                    property: "contentY"
                    duration: Theme.animMed
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: Theme.easeOut
                }

                // One highlight that glides between tiles.
                highlightFollowsCurrentItem: false
                highlight: Rectangle {
                    id: hl
                    readonly property Item cur: grid.currentItem
                    function snapNow() { hx.snap(); hy.snap() }
                    width: 108; height: 108
                    radius: 26
                    color: Qt.rgba(1, 1, 1, 0.10)
                    border.width: 2
                    border.color: Theme.accent
                    Spring { id: hx; to: hl.cur ? hl.cur.x + (grid.cellWidth - 108) / 2 : hx.value; response: 0.32; damping: Theme.springLively }
                    Spring { id: hy; to: hl.cur ? hl.cur.y + 8 : hy.value; response: 0.32; damping: Theme.springLively }
                    x: hx.value
                    y: hy.value
                    opacity: hl.cur && scope.results.length > 0 ? 1 : 0
                    Behavior on opacity { Anim { duration: Theme.animFast } }
                    scale: hl.cur && hl.cur.pressed ? 0.9 : (hl.cur && hl.cur.hot ? 1.1 : 1)
                    Behavior on scale { Anim { duration: Theme.animMed; easing.bezierCurve: Theme.easePop } }
                }

                // Filtering: kept tiles glide, new ones pop in, dropped ones shrink away.
                add: Transition {
                    NumberAnimation { property: "opacity"; from: 0; to: 1; duration: Theme.animMed }
                    NumberAnimation { property: "scale"; from: 0.5; to: 1; duration: Theme.animEnter; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easePop }
                }
                remove: Transition {
                    NumberAnimation { property: "opacity"; to: 0; duration: Theme.animExit }
                    NumberAnimation { property: "scale"; to: 0.5; duration: Theme.animExit; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeIn }
                }
                displaced: Transition {
                    NumberAnimation { properties: "x,y"; duration: Theme.animMed; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOut }
                    // An interrupted add / remove must still land whole.
                    NumberAnimation { properties: "opacity,scale"; to: 1; duration: Theme.animFast }
                }
                move: Transition {
                    NumberAnimation { properties: "x,y"; duration: Theme.animMed; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOut }
                    NumberAnimation { properties: "opacity,scale"; to: 1; duration: Theme.animFast }
                }
                interactive: true
                cacheBuffer: cellHeight * 4
                boundsBehavior: Flickable.StopAtBounds
                ScrollBar.vertical: ScrollBar {
                    policy: ScrollBar.AsNeeded
                    width: 4
                    contentItem: Rectangle {
                        radius: 2
                        color: Qt.rgba(1, 1, 1, 0.18)
                    }
                }

                delegate: Item {
                    id: tile
                    width: grid.cellWidth
                    height: grid.cellHeight
                    required property var modelData
                    required property int index

                    readonly property bool selected: tile.index === grid.currentIndex
                    readonly property bool pressed: ma.pressed
                    // Opening cascade: rings outward from the top-centre tile.
                    readonly property int ring: Math.floor(tile.index / grid.cols) + Math.abs(tile.index % grid.cols - Math.floor(grid.cols / 2))
                    property real e: scope.active ? 1 : 0
                    Cascade on e { step: Math.min(tile.ring, 8); lead: 80; curve: Theme.easePop }
                    // Under the pointer or the keys: the highlight swells with it.
                    readonly property bool hot: tile.selected || hh.hovered

                    // Resolve the icon up front; iconPath(name, true) returns ""
                    // when the theme has no match, which lets us fall back to a
                    // nicer lettered tile instead of the generic puzzle glyph.
                    readonly property string iconName:
                        (modelData && modelData.icon) ? modelData.icon : ""
                    readonly property string resolved:
                        iconName ? Quickshell.iconPath(iconName, true) : ""
                    readonly property bool hasIcon: resolved.length > 0

                    Rectangle {
                        id: iconBg
                        anchors.horizontalCenter: parent.horizontalCenter
                        y: 8
                        width: 108; height: 108
                        radius: 26
                        // The selection fill and ring are the grid's gliding highlight.
                        color: "transparent"
                        opacity: tile.e
                        scale: (tile.index === scope.launchIdx && Theme.expressive ? 1.6
                                : ma.pressed ? 0.88 : (tile.hot ? 1.1 : 1.0)) * (Theme.expressive ? 0.35 + 0.65 * tile.e : 1)
                        // Only hover / press once it has landed (not its own pop).
                        Behavior on scale { enabled: Math.abs(tile.e - 1) < 0.0001; Anim { duration: Theme.animMed; easing.bezierCurve: Theme.easePop } }

                        IconImage {
                            anchors.centerIn: parent
                            implicitSize: 78
                            visible: tile.hasIcon
                            source: tile.resolved
                            asynchronous: true
                        }

                        // Fallback: a tinted rounded square with the app's
                        // initial, used when no themed icon is found.
                        Rectangle {
                            anchors.centerIn: parent
                            width: 78; height: 78
                            radius: 20
                            visible: !tile.hasIcon
                            gradient: Gradient {
                                GradientStop { position: 0.0; color: Theme.tint(Theme.accent, 0.22) }
                                GradientStop { position: 1.0; color: Theme.tint(Theme.accent, 0.10) }
                            }
                            border.width: 1
                            border.color: Qt.rgba(1, 1, 1, 0.10)

                            Text {
                                anchors.centerIn: parent
                                text: (tile.modelData && tile.modelData.name)
                                    ? tile.modelData.name.charAt(0).toUpperCase()
                                    : "?"
                                color: Theme.accentBright
                                font.family: Theme.fontSans
                                font.pixelSize: 36
                                font.weight: Font.DemiBold
                            }
                        }

                        HoverHandler { id: hh }
                        MouseArea {
                            id: ma
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            hoverEnabled: true
                            onEntered: scope.selectedIndex = tile.index
                            onClicked: {
                                scope.launchIdx = tile.index
                                Services.Niri.launch(tile.modelData)
                                scope.close()
                            }
                        }
                    }

                    Text {
                        anchors.top: iconBg.bottom
                        anchors.topMargin: 6
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: 150
                        horizontalAlignment: Text.AlignHCenter
                        text: tile.modelData ? tile.modelData.name : ""
                        color: Theme.fg0
                        font.family: Theme.fontSans
                        font.pixelSize: 12
                        elide: Text.ElideRight
                        maximumLineCount: 2
                        wrapMode: Text.Wrap
                        opacity: tile.e * (scope.launchIdx >= 0 && tile.index !== scope.launchIdx ? 0.4 : 1)
                        transform: Translate { y: (1 - tile.e) * Theme.travel }
                    }
                }
            }

            // Empty state ----------------------------------------------------
            Text {
                anchors.top: searchPill.bottom
                anchors.topMargin: 80
                anchors.horizontalCenter: parent.horizontalCenter
                opacity: scope.results.length === 0 ? 1 : 0
                visible: opacity > 0.01
                Behavior on opacity { Anim { duration: Theme.animFast } }
                text: scope.query.length > 0 ? "No results" : "No apps found"
                color: Theme.fg2
                font.family: Theme.fontSans
                font.pixelSize: 14
            }
        }
    }
}
