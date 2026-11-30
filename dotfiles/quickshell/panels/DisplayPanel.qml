// Display: the screen this panel opened on — brightness (with its "mood"),
// the UI text size, and scale — then every display with its mode, where a
// click switches it on or off. Data and writes live in services/Display.qml.
import QtQuick
import Quickshell
import "../theme"
import "../ui"
import "../services" as Services

Panel {
    id: p
    panelId: "display"
    readonly property var disp: Services.Display
    readonly property string here: targetScreen ? targetScreen.name : ""
    readonly property var out: disp.output(here)
    readonly property bool dimmable: disp.hasBrightness(here)
    title: "Display"
    glyph: "󰍹"
    subtitle: dimmable ? disp.mood(disp.level[here]) : "fixed brightness"
    onOpenChanged: if (open) disp.refresh()

    // ---- brightness --------------------------------------------------------
    SectionLabel {
        text: "Brightness"
        value: p.dimmable ? p.disp.level[p.here] + "%" : ""
    }
    Slider {
        width: parent.width
        shown: p.dimmable
        value: p.dimmable ? p.disp.level[p.here] / 100 : 0
        onMoved: function (v) { p.disp.setBrightness(p.here, v * 100) }
    }
    Hint {
        shown: !p.dimmable
        text: p.out && !p.out.internal ? p.here + " doesn't answer DDC/CI brightness (check the monitor's OSD for a DDC/CI switch)."
                                       : "No brightness control on this display."
        font.pixelSize: 10
    }

    // ---- text size ---------------------------------------------------------
    SectionLabel { text: "Text size"; value: p.disp.textSize + "px" }
    Slider {
        id: textSlider
        width: parent.width
        readonly property var stops: p.disp.textSizes
        step: 1 / (stops.length - 1)
        value: Math.max(0, stops.indexOf(p.disp.textSize)) / (stops.length - 1)
        onMoved: function (v) {
            var px = stops[Math.round(v * (stops.length - 1))]
            if (px !== p.disp.textSize) p.disp.setTextSize(px)
        }
    }

    // ---- scale -------------------------------------------------------------
    SectionLabel { text: "Scale"; value: p.disp.enabledCount > 1 ? p.here : "" }
    // Segmented control: one pill slides to the chosen scale.
    Item {
        id: scales
        width: scaleRow.width
        height: scaleRow.height
        opacity: scaleEnt.t
        transform: Translate { y: scaleEnt.offset }
        Entrance { id: scaleEnt; item: scales }
        SelectionPill { options: scaleRow; radius: 12 }
    Row {
        id: scaleRow
        spacing: 4
        Repeater {
            model: p.disp.validScales(p.out)
            Rectangle {
                required property var modelData
                readonly property bool active: !!p.out && Math.abs(p.out.scale - modelData) < 0.01
                width: 48; height: 24; radius: 12
                color: active ? "transparent" : (h.hovered ? Theme.hoverFill : Qt.rgba(1, 1, 1, 0.04))
                Behavior on color { ColorAnim { } }
                scale: t.pressed ? 0.94 : 1
                Behavior on scale { Anim { duration: Theme.animFast; easing.bezierCurve: Theme.easeBounce } }
                Text { anchors.centerIn: parent; text: modelData + "×"; color: Theme.fg0; font.family: Theme.fontMono; font.pixelSize: 10 }
                HoverHandler { id: h; cursorShape: Qt.PointingHandCursor }
                TapHandler { id: t; onTapped: p.disp.setScale(p.here, modelData) }
            }
        }
    }
    }

    // ---- every display -------------------------------------------------------
    SectionLabel { text: "Displays"; value: p.disp.enabledCount + " of " + p.disp.outputs.length + " on" }
    // This screen is marked by the sliding pill; rows stay put across refreshes.
    Item {
        width: parent.width
        height: outList.height
        SelectionPill { options: outList }
        Column {
            id: outList
            property bool pillManaged: true
            width: parent.width
            spacing: 10
    Repeater {
        model: ScriptModel { values: p.disp.outputs; objectProp: "name" }
        ListRow {
            required property var modelData
            // Live entry: the model keeps rows across refreshes, not their fields.
            readonly property var o: p.disp.output(modelData.name) || modelData
            glyph: "󰍹"
            label: o.name + "   " + o.model      // highlighted = this screen
            detail: o.enabled
                    ? o.width + "×" + o.height + " · " + o.refresh + " Hz"
                      + (o.scale !== 1 ? " · " + o.scale + "×" : "") + (o.vrr ? " · VRR" : "")
                    : "off"
            active: o.name === p.here
            dim: !o.enabled || !p.disp.canToggle(o)
            onClicked: p.disp.setEnabled(o.name, !o.enabled)
        }
    }
        }
    }
    Hint {
        shown: p.disp.outputs.length > 1
        text: "Click a display to switch it on or off."
    }
    ListRow {
        glyph: "󰍺"
        label: "Arrange displays (nwg-displays)"
        onClicked: { Services.Niri.spawn(["nwg-displays"]); Services.Panels.close() }
    }
}
