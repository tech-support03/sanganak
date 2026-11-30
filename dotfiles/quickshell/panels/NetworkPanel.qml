// Network: status of the active uplink, the Wi-Fi radio (header switch),
// wired override, a built-in speed test (services/SpeedTest.qml), the DNS
// provider (services/Dns.qml), and the scan list with inline passwords. iwd +
// networkd through services/Network.qml — no NetworkManager.
import QtQuick
import Quickshell
import "../theme"
import "../ui"
import "../services" as Services

Panel {
    id: p
    panelId: "network"
    readonly property var net: Services.Network
    readonly property var speed: Services.SpeedTest
    readonly property var dns: Services.Dns
    title: net.primaryType === "ethernet" ? "Ethernet" : net.primaryType === "wifi" ? net.primaryName : "Offline"
    subtitle: net.connected ? (net.localIp || "connected") : (net.wifiEnabled ? "not connected" : "wi-fi off")
    glyph: net.glyph
    // The Wi-Fi radio switch and list only exist with a Wi-Fi adapter.
    showSwitch: net.wifiPresent
    switchOn: net.wifiEnabled
    onSwitchToggled: net.toggleWifi()

    property string expanded: ""
    property string status: ""
    // The network being joined, until iwctl answers: its row spins, and a
    // refused join shakes it.
    property string connecting: ""
    signal refused(string ssid)
    onOpenChanged: if (open) { net.rescan(); dns.refresh() }
    Connections {
        target: p.net
        function onActionFinished(ok, msg) {
            p.status = ok ? "" : msg
            if (!ok && p.connecting !== "") p.refused(p.connecting)
            p.connecting = ""
        }
    }
    readonly property var wifiList: net.wifiPresent && net.wifiEnabled ? net.networks : []
    // Live entry by SSID: the list model keeps rows across scans, not their fields.
    readonly property var netBySsid: {
        var m = {}
        for (var i = 0; i < wifiList.length; i++) m[wifiList[i].ssid] = wifiList[i]
        return m
    }

    function activate(n) {
        if (n.active) { net.disconnectWifi(); return }
        if (n.enterprise && !n.saved) {
            // 802.1X: iwctl prompts for identity + EAP secrets a PSK box can't.
            Services.Niri.spawn(["alacritty", "--class", "sanganak.float", "-e", "iwctl", "station", net._wifiDev, "connect", n.ssid])
            Services.Panels.close()
            return
        }
        if (!n.secured || n.saved) { connecting = n.ssid; net.connectWifi(n.ssid, n.secured, ""); status = "Connecting to " + n.ssid + "…" }
        else expanded = expanded === n.ssid ? "" : n.ssid
    }

    ListRow {
        shown: p.net.ethernetPresent
        glyph: "󰈀"
        label: "Wired"
        detail: !p.net.ethernetPlugged ? "unplugged" : p.net.ethernetEnabled ? "on" : "off"
        active: p.net.ethernetUp
        onClicked: p.net.toggleEthernet()
    }

    // ---- speed test ------------------------------------------------------------
    Item {
        id: speedHead
        width: parent.width
        property real presence: p.net.connected || p.speed.phase !== "idle" ? 1 : 0
        EnterExit on presence { }
        height: 20 * presence
        visible: presence > 0.001
        opacity: presence * speedEnt.t
        Entrance { id: speedEnt; item: speedHead }
        SectionLabel {
            anchors.verticalCenter: parent.verticalCenter
            text: "Speed test"
            value: ""
        }
        Rectangle {
            id: runPill
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            width: runText.implicitWidth + 20; height: 20; radius: 10
            color: runTap.pressed ? Theme.tint(Theme.accent, 0.32) : (runHov.hovered ? Theme.tint(Theme.accent, 0.24) : Theme.tint(Theme.accent, 0.14))
            Behavior on color { ColorAnim { } }
            scale: runTap.pressed ? 0.94 : 1
            Behavior on scale { Anim { duration: Theme.animFast; easing.bezierCurve: Theme.easeBounce } }
            Text {
                id: runText
                anchors.centerIn: parent
                text: p.speed.running ? "Stop" : p.speed.phase === "idle" ? "Run" : "Run again"
                color: Theme.accentBright
                font.family: Theme.fontSans
                font.pixelSize: 10
                font.weight: Font.DemiBold
            }
            HoverHandler { id: runHov; cursorShape: Qt.PointingHandCursor }
            TapHandler { id: runTap; onTapped: p.speed.running ? p.speed.stop() : p.speed.run() }
        }
    }
    Row {
        id: tiles
        width: parent.width
        spacing: 8
        property real presence: p.speed.phase !== "idle" ? 1 : 0
        EnterExit on presence { }
        height: 64 * presence
        visible: presence > 0.001
        opacity: presence
        clip: presence < 1
        Repeater {
            model: [
                { key: "down", label: "Download", glyph: "\u2193" },
                { key: "up",   label: "Upload",   glyph: "\u2191" }
            ]
            Rectangle {
                id: tile
                required property var modelData
                readonly property real mbps: p.speed[modelData.key]
                readonly property bool live: p.speed.phase === modelData.key
                // Both bars share one scale: the faster result, at least 100 Mbps.
                readonly property real scaleTop: Math.max(100, p.speed.down, p.speed.up)
                width: (parent.width - 8) / 2
                height: 64
                radius: Theme.radiusSmall
                color: live ? Theme.tint(Theme.accent, 0.10) : Qt.rgba(1, 1, 1, 0.04)
                Behavior on color { ColorAnim { duration: Theme.animMed } }
                Column {
                    anchors.fill: parent
                    anchors.margins: 10
                    spacing: 4
                    Text {
                        text: tile.modelData.glyph + "  " + tile.modelData.label.toUpperCase()
                        color: tile.live ? Theme.accentBright : Theme.fg2
                        font.family: Theme.fontSans
                        font.pixelSize: 9
                        font.letterSpacing: 1.2
                        Behavior on color { ColorAnim { } }
                    }
                    Row {
                        spacing: 4
                        Text {
                            id: num
                            property real shown: tile.mbps
                            Behavior on shown { Anim { duration: Theme.animSlow } }
                            text: tile.mbps > 0 || tile.live ? Math.round(shown) : "--"
                            color: Theme.fg0
                            font.family: Theme.fontMono
                            font.pixelSize: 18
                            font.weight: Font.DemiBold
                            opacity: tile.live ? 0.75 + 0.25 * pulse.v : 1
                        }
                        Text {
                            anchors.baseline: num.baseline
                            text: "Mbps"
                            color: Theme.fg2
                            font.family: Theme.fontSans
                            font.pixelSize: 10
                        }
                    }
                    Meter {
                        width: parent.width; height: 3
                        value: tile.mbps / tile.scaleTop
                    }
                }
            }
        }
    }
    // Breathing value while a phase measures.
    QtObject {
        id: pulse
        property real v: 0
        property SequentialAnimation anim: SequentialAnimation {
            running: p.speed.running && p.open
            loops: Animation.Infinite
            NumberAnimation { target: pulse; property: "v"; from: 0; to: 1; duration: 700; easing.type: Easing.InOutSine }
            NumberAnimation { target: pulse; property: "v"; from: 1; to: 0; duration: 700; easing.type: Easing.InOutSine }
        }
    }
    Hint {
        shown: p.speed.downFrom !== "" && p.speed.phase !== "error"
        text: "Download via " + p.speed.downFrom + (p.speed.upFrom !== "" ? " · upload via " + p.speed.upFrom : "")
    }
    Hint {
        shown: p.speed.phase === "error"
        text: "Speed test: " + p.speed.error
        color: Theme.danger
        font.pixelSize: 10
    }

    // ---- DNS provider ---------------------------------------------------------
    SectionLabel { text: "DNS"; value: p.dns.provider; busy: p.dns.busy !== "" }
    // Segmented control: one pill slides to the chosen provider.
    Item {
        id: dnsSeg
        width: parent.width
        height: dnsRow.height
        opacity: dnsEnt.t
        transform: Translate { y: dnsEnt.offset }
        Entrance { id: dnsEnt; item: dnsSeg }
        SelectionPill { options: dnsRow; radius: 13; border.width: 1; border.color: Theme.panelEdge }
    Row {
        id: dnsRow
        width: parent.width
        spacing: 4
        Repeater {
            model: p.dns.providers
            Rectangle {
                required property var modelData
                readonly property bool active: p.dns.provider === modelData
                width: (parent.width - 12) / 4; height: 26; radius: 13
                color: active ? "transparent" : (dh.hovered ? Theme.hoverFill : Qt.rgba(1, 1, 1, 0.04))
                Behavior on color { ColorAnim { } }
                scale: dt.pressed ? 0.94 : 1
                Behavior on scale { Anim { duration: Theme.animFast; easing.bezierCurve: Theme.easeBounce } }
                Text {
                    anchors.centerIn: parent
                    text: modelData
                    color: parent.active ? Theme.fg0 : Theme.fg1
                    Behavior on color { ColorAnim { } }
                    font.family: Theme.fontSans
                    font.pixelSize: 10
                }
                HoverHandler { id: dh; cursorShape: Qt.PointingHandCursor }
                TapHandler { id: dt; onTapped: p.dns.choose(modelData) }
            }
        }
    }
    }
    Hint {
        text: p.dns.provider === "DHCP" && p.net.primaryType === "wifi"
              ? "On Wi-Fi iwd keeps the network's DNS to itself, so DHCP uses the router (" + p.net.gateway + ")."
              : "Custom asks for the servers and your password in a terminal."
    }

    SectionLabel { text: "Wi-Fi networks"; busy: p.net.scanning; shown: p.net.wifiPresent && p.net.wifiEnabled }
    // Rows stay put across scans and glide when the order changes.
    GlideColumn {
        width: parent.width
        spacing: 10
        order: p.wifiList.map(function (n) { return n.ssid }).join("|")
        Repeater {
            model: ScriptModel { values: p.wifiList; objectProp: "ssid" }
            Column {
                id: netItem
                required property var modelData
                readonly property var n: p.netBySsid[modelData.ssid] || modelData
                width: parent.width
                spacing: pass.visible ? 4 * pass.presence : 0
                Connections {
                    target: p
                    function onRefused(ssid) { if (ssid === netItem.n.ssid) netRow.shake() }
                }
                ListRow {
                    id: netRow
                    glyph: p.net.signalGlyph(netItem.n.signal)
                    label: netItem.n.ssid
                    detail: netItem.n.active ? "connected" : (netItem.n.enterprise ? "802.1X" : (netItem.n.secured ? "" : "open"))
                    active: netItem.n.active
                    busy: p.connecting === netItem.n.ssid
                    onClicked: p.activate(netItem.n)
                    onRightClicked: if (netItem.n.saved) p.net.forget(netItem.n.ssid)
                }
                TextBox {
                    id: pass
                    shown: p.expanded === netItem.n.ssid
                    password: true
                    placeholder: "Password for " + netItem.n.ssid
                    onShownChanged: if (shown) input.forceActiveFocus()
                    onAccepted: function (t) {
                        if (!t.length) return
                        p.connecting = netItem.n.ssid
                        p.net.connectWifi(netItem.n.ssid, true, t)
                        p.status = "Connecting to " + netItem.n.ssid + "…"
                        p.expanded = ""
                        text = ""
                    }
                }
            }
        }
    }
    Hint {
        shown: p.status !== "" || p.net.lastError !== ""
        text: p.status || p.net.lastError
        color: Theme.fg2
        font.pixelSize: 10
    }
    Hint {
        shown: p.net.wifiPresent
        text: "Right-click a saved network to forget it."
        wrapMode: Text.NoWrap
    }
}
