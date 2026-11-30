import QtQuick
import "../theme"

// Animated cava-driven waveform. `bars` is an array of ints in [0, maxValue].
// `level` (0..1) reveals it from the centre outward: at 0 every bar is flat,
// as it rises the middle bars come up first and the edges follow.
Item {
    id: root

    property var bars: []
    property int barCount: 44
    property real maxValue: 1000
    property color barColor: Theme.accent
    property real level: 1

    // bar=3, gap=2 → 44*5-2=218px wide, 28px tall (was 305×42)
    implicitWidth: barCount * 5 - 2
    implicitHeight: 28

    Row {
        anchors.centerIn: parent
        spacing: 2

        Repeater {
            model: root.barCount

            Rectangle {
                id: bar
                width: 3
                radius: 2
                color: root.barColor
                anchors.verticalCenter: parent.verticalCenter

                readonly property real value:
                    (root.bars && index < root.bars.length) ? root.bars[index] : 0
                // 0 at the centre, 1 at the edges.
                readonly property real dist: Math.abs(index - (root.barCount - 1) / 2) / ((root.barCount - 1) / 2)
                readonly property real reveal: Math.max(0, Math.min(1, root.level * 1.8 - dist * 0.8))
                height: Math.max(2, (value / root.maxValue) * root.implicitHeight * reveal)
                opacity: 0.35 + 0.65 * reveal

                // Smooths cava's ~30 fps steps.
                Behavior on height {
                    NumberAnimation { duration: 90; easing.type: Easing.OutQuad }
                }
            }
        }
    }
}
