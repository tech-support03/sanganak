// Battery (laptops): charge, time left, and the power profile when
// power-profiles-daemon is running.
import QtQuick
import Quickshell
import Quickshell.Io
import "../theme"
import "../ui"
import "../services" as Services

Panel {
    id: p
    panelId: "battery"
    readonly property var b: Services.Battery
    title: b.percent + "%"
    subtitle: b.status + (b.timeRemaining ? " · " + b.timeRemaining : "")
    glyph: b.glyph

    property string profile: ""
    property var profiles: []
    onOpenChanged: if (open) probe.running = true
    Process {
        id: probe
        command: ["sh", "-c", "command -v powerprofilesctl >/dev/null && powerprofilesctl get && powerprofilesctl list | sed -n 's/^[ *]*\\([a-z-]*\\):$/\\1/p'"]
        stdout: StdioCollector {
            onStreamFinished: {
                var l = text.trim().split("\n").filter(function (s) { return s.length > 0 })
                p.profile = l.length ? l[0] : ""
                p.profiles = l.slice(1)
            }
        }
    }

    // The charge fills in from empty as the panel opens.
    Meter {
        id: charge
        width: parent.width; height: 10
        minFill: 10
        opacity: chargeEnt.t
        Entrance { id: chargeEnt; item: charge }
        value: p.b.percent / 100
        color: p.b.low ? Theme.danger : p.b.charging ? Theme.cyan : Theme.accent
    }
    SectionLabel { text: "Power profile"; shown: p.profiles.length > 0 }
    Item {
        width: parent.width
        height: profileList.height
        SelectionPill { options: profileList }
        Column {
            id: profileList
            property bool pillManaged: true
            width: parent.width
            spacing: 10
    Repeater {
        model: ScriptModel { values: p.profiles }
        ListRow {
            required property var modelData
            glyph: modelData === "performance" ? "󰓅" : modelData === "power-saver" ? "󰌪" : "󰾅"
            label: modelData.charAt(0).toUpperCase() + modelData.slice(1).replace("-", " ")
            active: modelData === p.profile
            onClicked: { Quickshell.execDetached(["powerprofilesctl", "set", modelData]); p.profile = modelData }
        }
    }
        }
    }
}
