// Weather: now, the next hours, three days, and the location (blank = auto
// by IP). Typing a city and pressing Enter saves it for the whole shell.
import QtQuick
import "../theme"
import "../ui"
import "../services" as Services

Panel {
    id: p
    panelId: "weather"
    readonly property var w: Services.Weather
    title: w.city
    subtitle: w.condition
    glyph: w.glyph
    onOpenChanged: if (open) w.refresh()

    // Now: the temperature and the details, with the weather drawn large
    // beside them. The art lands bigger than the rest of the row: it grows
    // from a third of its size with a twist. Not in the light profile.
    Item {
        id: now
        width: parent.width
        height: Theme.expressive ? 106 : nowRow.height
        opacity: nowEnt.t
        transform: Translate { y: nowEnt.offset }
        Entrance { id: nowEnt; item: now }
        Row {
            id: nowRow
            anchors.verticalCenter: parent.verticalCenter
            spacing: 14
            Text {
                text: p.w.tempF + "°"
                color: Theme.fg0
                font.family: Theme.fontMono
                font.pixelSize: 40
                font.weight: Font.Light
            }
            Column {
                anchors.verticalCenter: parent.verticalCenter
                spacing: 3
                Repeater {
                    model: ["Feels " + p.w.feelsF + "°", "Humidity " + p.w.humidity + "%", "Wind " + p.w.windMph + " mph",
                            p.w.sunrise ? "☀ " + p.w.sunrise + " · " + p.w.sunset : ""]
                    Text { required property var modelData; visible: modelData !== ""; text: modelData; color: Theme.fg1; font.family: Theme.fontSans; font.pixelSize: 11 }
                }
            }
        }
        WeatherArt {
            visible: Theme.expressive
            anchors.right: parent.right
            anchors.rightMargin: -12
            anchors.verticalCenter: parent.verticalCenter
            width: 120
            height: 120
            kind: p.w.kind
            night: p.w.night
            intensity: p.w.intensity
            running: p.visible
            scale: 0.3 + 0.7 * nowEnt.t
            rotation: (1 - nowEnt.t) * -30
        }
    }

    SectionLabel { text: "Next hours"; shown: p.w.hours.length > 0 }
    Row {
        width: parent.width
        Repeater {
            model: p.w.hours.slice(0, 6)
            Column {
                required property var modelData
                required property int index
                // The hours arrive left to right as the panel opens.
                readonly property real arrive: Math.max(0, Math.min(1, p.enterT * 1.7 - index * 0.12))
                width: parent.width / 6
                spacing: 3
                opacity: arrive
                transform: Translate { y: (1 - arrive) * 8 }
                Text { anchors.horizontalCenter: parent.horizontalCenter; text: modelData.time; color: Theme.fg2; font.family: Theme.fontSans; font.pixelSize: 9 }
                Text { anchors.horizontalCenter: parent.horizontalCenter; text: modelData.glyph; color: Theme.fg0; font.family: Theme.fontMono; font.pixelSize: 16 }
                Text { anchors.horizontalCenter: parent.horizontalCenter; text: modelData.tempF + "°"; color: Theme.fg0; font.family: Theme.fontMono; font.pixelSize: 11 }
                Text { anchors.horizontalCenter: parent.horizontalCenter; text: modelData.rainPct + "%"; color: modelData.rainPct >= 40 ? Theme.cyan : Theme.fg3; font.family: Theme.fontMono; font.pixelSize: 9 }
            }
        }
    }

    SectionLabel { text: "Forecast"; shown: p.w.days.length > 0 }
    Repeater {
        model: p.w.days
        Item {
            id: fday
            required property var modelData
            width: parent.width; height: 26
            opacity: fdayEnt.t
            transform: Translate { y: fdayEnt.offset }
            Entrance { id: fdayEnt; item: fday }
            Text { width: 60; anchors.verticalCenter: parent.verticalCenter; text: modelData.label; color: Theme.fg0; font.family: Theme.fontSans; font.pixelSize: 12 }
            Text { x: 66; anchors.verticalCenter: parent.verticalCenter; text: modelData.glyph; color: Theme.fg0; font.family: Theme.fontMono; font.pixelSize: 15 }
            Text { x: 100; anchors.verticalCenter: parent.verticalCenter; text: modelData.rainPct + "%"; color: modelData.rainPct >= 40 ? Theme.cyan : Theme.fg3; font.family: Theme.fontMono; font.pixelSize: 10 }
            Text { anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
                   text: modelData.loF + "° / " + modelData.hiF + "°"; color: Theme.fg1; font.family: Theme.fontMono; font.pixelSize: 11 }
        }
    }

    SectionLabel { text: "Location" }
    TextBox {
        placeholder: p.w.location === "" ? "Automatic (by IP) — type a city" : p.w.location
        onAccepted: function (t) { p.w.setLocation(t); text = "" }
    }
    Hint {
        shown: p.w.failed
        text: "Couldn't reach wttr.in."
        color: Theme.danger
        font.pixelSize: 10
    }
}
