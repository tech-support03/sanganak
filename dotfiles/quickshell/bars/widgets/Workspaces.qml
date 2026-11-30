// niri workspaces on this output, top to bottom in niri's order. Occupied
// ones are full-strength dots, empty ones dim. The focused one is marked by a
// single accent pill that travels between dots like Android's page indicator:
// its leading end springs ahead and the trailing end catches up, so a long
// jump stretches it. niri keeps one empty workspace below the last occupied
// one — it is shown too, so there is always somewhere new to go. Workspaces
// niri adds grow in; the rest glide to their new places.
import QtQuick
import Quickshell
import "../../theme"
import "../../ui"
import "../../services" as Services

Item {
    id: ws
    required property string screenName
    readonly property var list: Services.Niri.workspacesOn(screenName)
    // Live data by id: the model below keeps delegates across updates but not
    // their fields.
    readonly property var byId: {
        var m = {}
        for (var i = 0; i < list.length; i++) m[list[i].id] = list[i]
        return m
    }
    readonly property int slotH: 26
    readonly property int gap: 2
    readonly property int focusIdx: {
        for (var i = 0; i < list.length; i++) if (list[i].is_active) return i
        return -1
    }
    width: Theme.barSize
    implicitHeight: col.implicitHeight

    Column {
        id: col
        width: parent.width
        spacing: ws.gap
        move: Transition { Anim { properties: "y" } }

        Repeater {
            model: ScriptModel { values: ws.list; objectProp: "id" }
            delegate: Item {
                id: slot
                required property var modelData
                readonly property var w: ws.byId[modelData.id] || modelData
                readonly property bool occupied: w.active_window_id !== null && w.active_window_id !== undefined
                width: Theme.barSize
                height: ws.slotH * grow
                // Grows in when niri adds a workspace (not at start-up).
                property real grow: ws.settled ? 0 : 1
                Component.onCompleted: grow = 1
                Behavior on grow { Anim { duration: Theme.animEnter; easing.bezierCurve: Theme.easePop } }

                Rectangle {
                    anchors.centerIn: parent
                    width: hov.hovered && !slot.w.is_active ? 10 : 6
                    height: width
                    radius: width / 2
                    color: Theme.fg0
                    opacity: (slot.occupied ? 0.85 : 0.3) * slot.grow
                    scale: slot.grow
                    Behavior on width { Anim { duration: Theme.animFast; easing.bezierCurve: Theme.easeBounce } }
                    Behavior on opacity { Anim { duration: Theme.animFast } }
                }
                HoverHandler { id: hov; cursorShape: Qt.PointingHandCursor }
                TapHandler { onTapped: Services.Niri.focusWorkspaceOn(ws.screenName, slot.w.idx) }
            }
        }
    }

    // ---- the travelling focus pill -------------------------------------------
    readonly property real focusCentre: focusIdx < 0 ? 0 : focusIdx * (slotH + gap) + slotH / 2
    property real _lastCentre: focusCentre
    onFocusCentreChanged: {
        // The end facing the move leads; the other trails, so it stretches.
        var down = focusCentre > _lastCentre
        head.response = down ? 0.48 : 0.2
        tail.response = down ? 0.2 : 0.48
        _lastCentre = focusCentre
    }
    // Some give, so the pill wobbles as it gathers itself on the new dot.
    Spring { id: head; to: ws.focusCentre - 10; damping: Theme.springLively; animated: ws.settled }
    Spring { id: tail; to: ws.focusCentre + 10; damping: Theme.springLively; animated: ws.settled }
    Rectangle {
        x: (ws.width - width) / 2
        y: head.value
        width: 6
        height: Math.max(6, tail.value - head.value)
        radius: 3
        color: Theme.accent
        opacity: ws.focusIdx < 0 ? 0 : 1
        Behavior on opacity { Anim { duration: Theme.animFast } }
    }

    // First layout lands without motion.
    property bool settled: false
    Timer { interval: 600; running: true; onTriggered: ws.settled = true }

    WheelHandler {
        onWheel: function (ev) { Services.Niri.act([ev.angleDelta.y > 0 ? "focus-workspace-up" : "focus-workspace-down"]) }
    }
}
