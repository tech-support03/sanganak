// ui/Panel.qml — a card that opens out of the edge bar.
//
// One instance per screen per panel (create it inside the bar's Variants).
// The card is the bezel black with a 1px accent edge. It springs out of the
// icon that summoned it (scale from that point with a bounce, a slide out of
// the bar, a blur that sharpens, a glint along its edge) and its rows cascade
// in top to bottom (ui/Entrance.qml); closing is one quicker motion back into
// its own icon. Switching panels does exactly that, the old card sinking into
// its icon as the new one springs out of its own: nothing travels across the
// screen (user's call, 2026-11-28). The card closes on Escape or a click
// anywhere outside it. The bar itself stays
// clickable while a panel is open: the click-catcher's input region has the
// bar's strip cut out of it. In the light profile the card just slides out
// of the bar and fades, contents and all (CLAUDE.md §12).
//
//   Panel { panelId: "audio"; screen: modelData; title: "Audio"; ... content ... }
import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Wayland
import "../theme"
import "../services" as Services

PanelWindow {
    id: win

    required property string panelId
    // The screen this copy lives on (set by the bar). Read from here, not
    // from `screen`, which the window re-evaluates while mapping.
    required property var targetScreen
    screen: targetScreen
    property string title: ""
    property string subtitle: ""
    property string glyph: ""
    property int cardWidth: Theme.panelWidth
    // Header switch (e.g. Wi-Fi radio, Bluetooth power). Hidden unless set.
    property bool showSwitch: false
    property bool switchOn: false
    // A spinner in the header while the panel's service works (checking, …).
    property bool busy: false
    signal switchToggled()
    // Content goes in the card body, below the header.
    default property alias content: body.data
    readonly property alias body: body
    // The content column, for ui/Entrance.qml to measure rows against.
    readonly property alias contentRoot: column
    // Emitted as the card starts opening; rows start their cascade off it.
    signal revealing()
    // 0 while closed; eases to 1 as the card lands. Panel content binds to it
    // for entrance motion of its own (meters and charts growing from zero).
    property real enterT: 0

    readonly property string screenName: targetScreen ? targetScreen.name : ""
    readonly property bool open: Services.Panels.openId === panelId
                                 && Services.Panels.openScreen === screenName
    property bool shown: false
    // Where along the bar this panel's icon sits (screen-local y), taken when
    // it opens: the card stays beside its own icon until it has closed, even
    // when another icon has summoned the next panel meanwhile.
    property real anchor: -1
    // 0 = closed, 1 = open.
    property real p: 0
    EnterExit on p { }
    // The card's size as it opens: from Theme.popFrom, past 1 and back.
    Spring { id: pop; to: 1; response: 0.44; damping: Theme.springBouncy; epsilon: 0.001 }

    onOpenChanged: {
        if (open) {
            closeTimer.stop()
            anchor = Services.Panels.anchorY
            shown = true
            // Shown for the first time, the window has a placeholder size
            // until the compositor's first configure: the card waits for the
            // real one, hidden, and only then makes its entrance.
            _unsized = !_everSized
            if (_unsized) {
                unsizedFallback.restart()
            } else {
                _snapAll()
                _reveal()
            }
            Qt.callLater(function () { keys.forceActiveFocus() })
        } else {
            p = 0
            closeTimer.restart()
        }
    }
    Timer { id: closeTimer; interval: Theme.animExit + 60; onTriggered: if (!win.open) win.shown = false }
    SequentialAnimation {
        id: enterAnim
        PauseAnimation { duration: 90 }
        NumberAnimation {
            target: win; property: "enterT"; from: 0; to: 1
            duration: Theme.animSlow
            easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOut
        }
    }

    visible: shown
    color: "transparent"
    anchors { top: true; bottom: true; left: true; right: true }
    exclusionMode: ExclusionMode.Ignore
    exclusiveZone: 0
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "sanganak-panel"
    // Exclusive while open: a panel summoned by a keybind has to take typing
    // and Escape at once (OnDemand only focuses after a click on it). A click
    // outside closes the panel, which hands the keyboard straight back.
    WlrLayershell.keyboardFocus: open ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    // Everything but the bar strip takes input: outside the card it closes.
    mask: Region {
        item: catcher
        Region { item: barHole; intersection: Intersection.Subtract }
    }
    Item { id: catcher; anchors.fill: parent }
    Item { id: barHole; anchors { top: parent.top; bottom: parent.bottom; right: parent.right } width: Theme.barSize }

    MouseArea {
        anchors.fill: parent
        onPressed: Services.Panels.close()
    }

    // ---- geometry: where the card wants to be, and springs that take it there.
    readonly property real naturalW: cardWidth
    readonly property real naturalH: Math.min(height - 2 * Theme.gap, column.implicitHeight + 28)
    // Vertically centred on the summoning icon, clamped on screen.
    readonly property real naturalY: {
        var want = win.anchor >= 0 ? win.anchor - naturalH / 2 : (height - naturalH) / 2
        return Math.max(Theme.gap, Math.min(height - naturalH - Theme.gap, want))
    }
    readonly property real naturalX: width - Theme.barSize - Theme.gap - naturalW
    // These move only for the card's own reasons (its content growing or
    // shrinking); a window without a size yet gives them nothing to chase.
    readonly property bool _hasSize: width > 0 && height > 0
    Spring { id: gx; to: win._hasSize ? win.naturalX : gx.value; response: 0.36; damping: 0.86 }
    Spring { id: gy; to: win._hasSize ? win.naturalY : gy.value; response: 0.36; damping: 0.86 }
    Spring { id: gw; to: win.naturalW; response: 0.36; damping: 0.9 }
    Spring { id: gh; to: win._hasSize ? win.naturalH : gh.value; response: 0.36; damping: 0.9 }
    function _snapAll() { gx.snap(); gy.snap(); gw.snap(); gh.snap() }
    // The entrance: the card springs out of its icon, sharpens, glints, and
    // its rows cascade in.
    function _reveal() {
        pop.startFrom(Theme.popFrom)
        p = 1
        if (Theme.expressive) {
            enterT = 0
            enterAnim.restart()
        } else {
            enterAnim.stop()
            enterT = 1
        }
        revealing()
    }
    // A window size change is never motion: before its first show the window
    // reports a placeholder size (Qt's 100 px, then 0) and only then the
    // screen's, and a card that sprang between those flew in from the far
    // edge. Whatever the size does, the card lands at its new place at once.
    property bool _everSized: false
    // True from a first show until the window has its real size; the card
    // stays hidden meanwhile.
    property bool _unsized: false
    function _resized() {
        if (width <= 0 || height <= 0) return
        Qt.callLater(function () {
            if (win.width <= 0 || win.height <= 0) return
            win._snapAll()
            if (win.visible) win._everSized = true
            if (win._unsized) win._sized()
        })
    }
    function _sized() {
        unsizedFallback.stop()
        _unsized = false
        _snapAll()
        if (open) _reveal()
    }
    // Should the size never change after a show, don't keep the card hidden.
    Timer { id: unsizedFallback; interval: 200; onTriggered: if (win._unsized) win._sized() }
    onWidthChanged: _resized()
    onHeightChanged: _resized()

    Rectangle {
        id: card
        // Open: the spring. Closing: it shrinks back into the icon as it goes.
        readonly property real grow: win.open || !Theme.expressive ? pop.value : Math.min(1, pop.value) * (0.86 + 0.14 * win.p)
        x: gx.value + (1 - win.p) * (Theme.expressive ? 36 : 24)
        y: gy.value
        width: gw.value
        height: gh.value
        radius: Theme.radius
        color: Theme.panelBg
        border.width: 1
        // A glint runs along the accent edge as the card lands.
        border.color: Qt.tint(Theme.panelEdge, Theme.tint(Theme.accentBright, 0.9 * (1 - win.enterT)))
        opacity: win._unsized ? 0 : win.p
        clip: true
        // Grows out of the icon: the scale's origin is the summoning point.
        transform: Scale {
            origin.x: card.width
            origin.y: win.anchor >= 0 ? Math.max(0, Math.min(card.height, win.anchor - card.y)) : card.height / 2
            xScale: card.grow
            yScale: card.grow
        }
        // Comes into focus as it arrives, goes out of focus as it leaves. The
        // layer only exists while moving, so text at rest stays crisp.
        layer.enabled: Theme.expressive && win.p < 0.995 && !win._unsized
        layer.effect: MultiEffect {
            blurEnabled: true
            blurMax: 32
            blur: Math.min(1, (1 - win.p) * 1.6)
        }

        // Swallow clicks so they don't reach the close catcher behind.
        MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons; onPressed: function (m) { m.accepted = true } }

        Flickable {
            anchors.fill: parent
            anchors.margins: 14
            contentHeight: column.implicitHeight
            boundsBehavior: Flickable.StopAtBounds
            clip: true

            Column {
                id: column
                // Laid out at the card's final width, so a reshape never reflows it.
                width: win.cardWidth - 28
                spacing: 12

                // ---- header: glyph, title / subtitle, optional switch -----
                Item {
                    id: header
                    width: parent.width
                    height: win.title !== "" ? 40 : 0
                    visible: win.title !== ""
                    Entrance { id: hEnt; item: header }
                    opacity: hEnt.t
                    transform: Translate { y: hEnt.offset }

                    MorphGlyph {
                        id: hGlyph
                        anchors.verticalCenter: parent.verticalCenter
                        text: win.glyph
                        color: Theme.fg0
                        pixelSize: 18
                        width: win.glyph !== "" ? 26 : 0
                    }
                    Column {
                        anchors.left: hGlyph.right
                        anchors.leftMargin: win.glyph !== "" ? 8 : 0
                        anchors.right: hSpin.left
                        anchors.rightMargin: 6
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 2
                        Text {
                            width: parent.width
                            text: win.title
                            color: Theme.fg0
                            font.family: Theme.fontSans
                            font.pixelSize: 14
                            font.weight: Font.DemiBold
                            elide: Text.ElideRight
                        }
                        Text {
                            width: parent.width
                            visible: win.subtitle !== ""
                            text: win.subtitle.toUpperCase()
                            color: Theme.fg2
                            font.family: Theme.fontSans
                            font.pixelSize: 9
                            font.letterSpacing: 1.4
                            elide: Text.ElideRight
                        }
                    }
                    Spinner {
                        id: hSpin
                        anchors.right: hSwitch.left
                        anchors.rightMargin: win.showSwitch ? 10 : 0
                        anchors.verticalCenter: parent.verticalCenter
                        running: win.busy
                        width: win.busy ? size : 0
                        Behavior on width { Anim { duration: Theme.animFast } }
                    }
                    Toggle {
                        id: hSwitch
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        visible: win.showSwitch
                        width: win.showSwitch ? implicitWidth : 0
                        checked: win.switchOn
                        onToggled: win.switchToggled()
                    }
                }

                Rectangle {
                    width: parent.width; height: 1; color: Theme.line; visible: win.title !== ""
                    opacity: hEnt.t
                }

                Column {
                    id: body
                    width: parent.width
                    spacing: 10
                }
            }
        }
    }

    Item {
        id: keys
        focus: true
        Keys.onEscapePressed: Services.Panels.close()
    }
}
