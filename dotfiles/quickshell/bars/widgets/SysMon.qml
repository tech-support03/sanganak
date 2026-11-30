// Four mini meters (CPU, memory, GPU, disk). Click opens the detail panel;
// right click opens btop. Each time the band slides out the meters shoot out
// from empty, one a beat after the other, once their section has landed; a
// new reading springs there. The light profile skips the fill-in.
import QtQuick
import Quickshell
import "../../theme"
import "../../ui"
import "../../services" as Services

BarButton {
    id: m
    panelId: "sysmon"
    glyph: ""
    implicitHeight: col.implicitHeight + 12
    readonly property var rows: [
        { g: "󰍛", v: Services.SysStats.cpuPct },
        { g: "󰘚", v: Services.SysStats.memPct },
        { g: "󰢮", v: Services.SysStats.gpuPct },
        { g: "󰋊", v: Services.SysStats.diskPct }
    ]
    onClicked: function (button) { if (button === Qt.RightButton) Services.Niri.spawn(["alacritty", "--class", "sanganak.btop", "-e", "btop"]) }

    signal refill()
    readonly property var host: QsWindow.window
    Connections {
        target: m.host
        ignoreUnknownSignals: true
        function onShownChanged() { if (m.host.shown && Theme.expressive) m.refill() }
    }
    Column {
        id: col
        anchors.centerIn: parent
        spacing: 5
        // A count, not the rows: the rows are rebuilt on every poll, and a
        // model change would rebuild the meters and lose their motion.
        Repeater {
            model: m.rows.length
            Column {
                id: meter
                required property int index
                readonly property var modelData: m.rows[index]
                spacing: 2
                property real fill: 1
                Connections {
                    target: m
                    function onRefill() { meter.fill = 0; fillAnim.restart() }
                }
                SequentialAnimation {
                    id: fillAnim
                    // After the end section has landed (EdgeBar's Section
                    // cascade), each meter a beat after the one above.
                    PauseAnimation { duration: 60 + 4 * Theme.stagger + 140 + meter.index * Theme.stagger }
                    NumberAnimation {
                        target: meter; property: "fill"; from: 0; to: 1
                        duration: Theme.animSlow + 160
                        easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easePop
                    }
                }
                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: modelData.g + " " + modelData.v
                    color: Theme.fg0
                    font.family: Theme.fontMono
                    font.pixelSize: 10
                }
                Rectangle {
                    width: 26; height: 2; radius: 1
                    color: Qt.rgba(1, 1, 1, 0.14)
                    Spring { id: lvl; to: Math.max(0, Math.min(1, meter.modelData.v / 100)); response: 0.5; damping: Theme.springLively; epsilon: 0.001 }
                    Rectangle {
                        width: Math.min(parent.width, parent.width * lvl.value * meter.fill)
                        height: 2; radius: 1
                        color: meter.modelData.v >= 90 ? Theme.danger : Theme.fg0
                        Behavior on color { ColorAnim { } }
                    }
                }
            }
        }
    }
}
