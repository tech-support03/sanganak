// ui/SelectionPill.qml — one selection marker that slides between options.
//
// Put it just before a Column or Row (`options`) inside a plain Item; it
// springs to the first visible child whose `active` is true and fades out
// when none is. A ListRow inside a positioner with `pillManaged: true` leaves
// its own active fill to the pill.
//   Item {
//       width: parent.width; height: opts.height
//       SelectionPill { options: opts }
//       Column { id: opts; property bool pillManaged: true; Repeater { … } }
//   }
import QtQuick
import "../theme"

Rectangle {
    id: pill
    property Item options: null
    readonly property Item target: {
        if (!options) return null
        var k = options.children
        for (var i = 0; i < k.length; i++)
            if (k[i].active === true && k[i].visible) return k[i]
        return null
    }
    color: Theme.selectFill
    radius: Theme.radiusSmall

    // First placement jumps; after that it travels. Moving the selection to a
    // later row passes through "nothing active" for an instant (the old row
    // lets go before the new one takes it, in child order), so losing the
    // target only counts once the turn is over; otherwise every move down
    // would count as a first placement and jump.
    property bool _had: false
    onTargetChanged: {
        if (!target) { Qt.callLater(_lost); return }
        if (!_had) { sx.animated = sy.animated = sw.animated = sh.animated = false; Qt.callLater(_arm) }
        _had = true
    }
    function _arm() { sx.animated = sy.animated = sw.animated = sh.animated = true }
    function _lost() { if (!target) _had = false }

    // It springs over with some give; the trailing size lags a beat, so a
    // long jump stretches the pill and it gathers itself as it lands.
    Spring { id: sx; to: pill.target && pill.options ? pill.options.x + pill.target.x : sx.value; response: 0.36; damping: Theme.springLively }
    Spring { id: sy; to: pill.target && pill.options ? pill.options.y + pill.target.y : sy.value; response: 0.36; damping: Theme.springLively }
    Spring { id: sw; to: pill.target ? pill.target.width : sw.value; response: 0.44; damping: Theme.springBouncy }
    Spring { id: sh; to: pill.target ? pill.target.height : sh.value; response: 0.44; damping: Theme.springBouncy }
    // Squash and stretch: the faster it moves, the longer it gets along the
    // move and the thinner across it.
    readonly property real _sv: Math.min(0.22, Math.abs(sy.velocity) / 3200)
    readonly property real _sh: Math.min(0.22, Math.abs(sx.velocity) / 3200)
    x: sx.value - sw.value * (_sh - _sv / 2) / 2
    y: sy.value - sh.value * (_sv - _sh / 2) / 2
    width: sw.value * (1 + _sh - _sv / 2)
    height: sh.value * (1 + _sv - _sh / 2)
    opacity: target || _had ? 1 : 0
    visible: opacity > 0.01
    Behavior on opacity { Anim { duration: Theme.animFast } }
}
