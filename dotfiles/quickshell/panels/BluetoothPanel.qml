// Bluetooth: radio switch, device list (connect / disconnect; right-click to
// forget), scan. Pairing that needs a PIN goes to blueman.
import QtQuick
import Quickshell
import "../theme"
import "../ui"
import "../services" as Services

Panel {
    id: p
    panelId: "bluetooth"
    readonly property var bt: Services.Bluetooth
    title: "Bluetooth"
    subtitle: !bt.powered ? "off" : bt.connectedCount > 0 ? bt.connectedName : "no devices connected"
    glyph: bt.glyph
    showSwitch: true
    switchOn: bt.powered
    onSwitchToggled: bt.togglePower()
    onOpenChanged: if (open && bt.powered) bt.rescan()

    // The device being (dis)connected, until bluetoothctl answers: its row spins.
    property string pending: ""
    Connections { target: p.bt; function onActionFinished(ok, message) { p.pending = "" } }
    readonly property var devList: bt.powered ? bt.devices : []
    // Live entry by address: the list model keeps rows across polls, not their fields.
    readonly property var devByMac: {
        var m = {}
        for (var i = 0; i < devList.length; i++) m[devList[i].mac] = devList[i]
        return m
    }

    SectionLabel { text: "Devices"; busy: p.bt.scanning; shown: p.bt.powered }
    GlideColumn {
        width: parent.width
        spacing: 10
        order: p.devList.map(function (d) { return d.mac }).join("|")
        Repeater {
            model: ScriptModel { values: p.devList; objectProp: "mac" }
            ListRow {
                required property var modelData
                readonly property var d: p.devByMac[modelData.mac] || modelData
                glyph: d.glyph
                label: d.name
                detail: d.connected ? "connected" : d.paired ? "paired" : ""
                active: d.connected
                dim: !d.paired && !d.connected
                busy: p.pending === d.mac
                onClicked: {
                    p.pending = d.mac
                    d.connected ? p.bt.disconnect(d.mac) : p.bt.connect(d.mac, d.paired)
                }
                onRightClicked: if (d.paired) p.bt.forget(d.mac)
            }
        }
    }
    ListRow {
        shown: p.bt.powered
        glyph: "󰑐"
        label: "Scan again"
        onClicked: p.bt.rescan()
    }
    ListRow {
        glyph: "󰒓"
        label: "Pair with PIN (Blueman)"
        onClicked: { Services.Niri.spawn(["blueman-manager"]); Services.Panels.close() }
    }
    Hint {
        shown: p.bt.lastError !== ""
        text: p.bt.lastError
        color: Theme.fg2
        font.pixelSize: 10
    }
}
