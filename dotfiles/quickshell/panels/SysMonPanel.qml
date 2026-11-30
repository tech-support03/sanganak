// System monitor detail: CPU, memory, GPU, disk with the facts SysStats has.
import QtQuick
import Quickshell
import "../theme"
import "../ui"
import "../services" as Services

Panel {
    id: p
    panelId: "sysmon"
    title: "System"
    glyph: "󰍛"
    readonly property var s: Services.SysStats
    readonly property var rows: [
        { t: "CPU", sub: s.cpuModel, v: s.cpuPct, c: Theme.accent, f: [s.cpuFreq, s.cpuTemp, s.cpuThreads] },
        { t: "Memory", sub: s.memTotal, v: s.memPct, c: Theme.blue, f: [s.memUsed, s.memRate] },
        { t: "GPU", sub: s.gpuModel, v: s.gpuPct, c: Theme.cyan, f: [s.gpuFreq, s.gpuTemp, s.gpuVram] },
        { t: "Disk", sub: s.diskMount, v: s.diskPct, c: Theme.teal, f: [s.diskUsed, s.diskFs, s.diskKind] }
    ]
    // A count, not the rows themselves: the rows are rebuilt on every poll,
    // and a model change would rebuild the meters and lose their motion.
    Repeater {
        model: p.rows.length
        Column {
            id: meter
            required property int index
            readonly property var modelData: p.rows[index]
            width: parent.width
            spacing: 5
            SectionLabel { text: modelData.t + (modelData.sub ? " · " + modelData.sub : ""); value: modelData.v + "%" }
            Meter {
                width: parent.width
                value: meter.modelData.v / 100
                color: meter.modelData.v >= 90 ? Theme.danger : meter.modelData.c
            }
            Text {
                text: modelData.f.filter(function (x) { return x && String(x).length }).join("   ")
                color: Theme.fg1
                font.family: Theme.fontMono
                font.pixelSize: 10
            }
        }
    }
    ListRow {
        glyph: "󰄨"
        label: "Open btop"
        onClicked: { Services.Niri.spawn(["alacritty", "--class", "sanganak.btop", "-e", "btop"]); Services.Panels.close() }
    }
}
