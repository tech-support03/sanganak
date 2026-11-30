// ~/.config/quickshell/Theme.qml — single source of truth for color.
//
// The palette is FOUR base colors read LIVE from ~/.config/rice/colors (written
// by the `rice-theme` CLI). Every shade the UI needs is DERIVED here, so a
// theme switch re-flows the whole shell with no restart — exactly like the
// Profile singleton watches ~/.config/rice/profile. Consumers must bind to the
// semantic tokens below (Theme.accent, Theme.blue, …) and NEVER hardcode a hex,
// or they won't follow a theme change.
//
// File format of ~/.config/rice/colors: four or five lines, one #rrggbb each:
//   c1 = accent / hero
//   c2 = blue
//   c3 = cyan
//   c4 = teal
//   base (optional) = the near-black every bar / panel / flyout is built on
// Missing/invalid file ⇒ the built-in "deccan" defaults below. A 4-line file
// (themes without base=) gets the legacy neutral base.
pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import "../services" as Services

QtObject {
    id: theme

    // --- base palette (defaults = the built-in "deccan" theme) -------------
    property color c1: "#f0522d"   // accent / hero   (Golden Gate orange)
    property color c2: "#dfe5eb"   // blue slot       (Bay fog)
    property color c3: "#39d98a"   // cyan slot       (terminal green)
    property color c4: "#9fb4c7"   // teal slot       (fog shadow)
    property color base: "#111215" // surface base    (Deccan black)
    readonly property color legacyBase: "#0f1016"   // for 4-colour themes

    // A theme switch crossfades the whole shell to the new palette, Material
    // You style. Off for the first read, so the shell never starts by fading
    // in from the defaults.
    property bool _crossfade: false
    readonly property bool _fade: _crossfade && expressive
    Behavior on c1   { enabled: theme._fade; ColorAnimation { duration: theme.animTheme; easing.type: Easing.InOutQuad } }
    Behavior on c2   { enabled: theme._fade; ColorAnimation { duration: theme.animTheme; easing.type: Easing.InOutQuad } }
    Behavior on c3   { enabled: theme._fade; ColorAnimation { duration: theme.animTheme; easing.type: Easing.InOutQuad } }
    Behavior on c4   { enabled: theme._fade; ColorAnimation { duration: theme.animTheme; easing.type: Easing.InOutQuad } }
    Behavior on base { enabled: theme._fade; ColorAnimation { duration: theme.animTheme; easing.type: Easing.InOutQuad } }

    // --- surface shades, all derived from base (bind to THESE) -------------
    readonly property color baseRaised: Qt.lighter(base, 1.35)  // cards inside panels
    readonly property color baseDeep:   Qt.darker(base, 1.40)   // scrims, launcher veil

    // c with alpha a — keeps translucent fills on-theme (Theme.tint(Theme.base, 0.94)).
    function tint(c, a) { return Qt.rgba(c.r, c.g, c.b, a) }

    // --- semantic accents (bind to THESE, not c1..c4) ----------------------
    readonly property color accent:       c1
    readonly property color accentBright: Qt.lighter(c1, 1.30)   // big text, gradient peaks
    readonly property color accentDim:    Qt.darker(c1, 1.45)    // borders, gradient starts
    readonly property color accentMuted:  Qt.darker(c1, 1.95)    // placeholders
    readonly property color blue:         c2
    readonly property color blueBright:   Qt.lighter(c2, 1.30)
    readonly property color cyan:         c3
    readonly property color teal:         c4
    // Very dark, accent-tinted fill (album-art placeholder, etc.).
    readonly property color surfaceTint:  Qt.darker(c1, 4.20)
    // Back-compat aliases for older refs.
    readonly property color accent2:      c2
    readonly property color accent3:      c3

    // --- neutrals / danger (not themed) ------------------------------------
    readonly property color danger:   "#e87575"
    readonly property color fg0:      "#f4f4f6"
    readonly property color fg1:      "#c9c9d0"
    readonly property color fg2:      "#8e8e96"
    readonly property color fg3:      "#5e5e66"
    readonly property color line:     Qt.rgba(1,1,1,0.09)
    // Weather art (ui/WeatherArt): the weather's own colours, like Apple's
    // dark-mode symbols — not themed, the clouds and snow use the greys above.
    readonly property color wxSun:     "#ffd60a"
    readonly property color wxSunDeep: "#ff9f0a"
    readonly property color wxMoon:    "#ece6d2"
    readonly property color wxRain:    "#64d2ff"
    readonly property color wxBolt:    "#ffd60a"

    // --- translucency ------------------------------------------------------
    readonly property real  alpha:    0.32
    readonly property color surface:  tint(base, alpha)
    readonly property color surface2: tint(baseRaised, alpha + 0.18)
    readonly property color surface3: Qt.rgba(1,1,1,0.05)
    readonly property int   blur:     32

    // --- shape -------------------------------------------------------------
    // One radius system-wide: windows (niri geometry-corner-radius), panels,
    // cards and the screen corners the edge bar draws all round at 24.
    readonly property int radius:      24
    readonly property int radiusSmall: 12
    readonly property int screenRadius: 24
    readonly property int gap:         12
    readonly property int sidebarW:    72

    // --- edge bar + panels (the bezel look) --------------------------------
    // The edge bar is a solid black band that reads as part of the monitor
    // bezel; panels it opens share the same black with a 1px accent edge.
    readonly property color bezel:      "#000000"
    readonly property int   barSize:    56      // band depth (vertical bar width)
    readonly property int   barIcon:    15      // glyph size in the band
    readonly property int   barSlot:    34      // along-bar size of one icon slot
    readonly property color panelBg:    bezel
    readonly property color panelEdge:  tint(accent, 0.55)
    readonly property int   panelWidth: 340
    // Hover / selected fills on the black panels.
    readonly property color hoverFill:  Qt.rgba(1, 1, 1, 0.06)
    readonly property color selectFill: tint(accent, 0.22)

    // --- motion ------------------------------------------------------------
    // One motion language for the whole shell (CLAUDE.md §0, §5.5), on the
    // expressive side (user's call, 2026-11-28): things that arrive shoot in
    // on Material 3's emphasized curve and land with a visible bounce, travel
    // far enough to read, and cascade on a clear beat; things that leave
    // accelerate away and take less time; anything that chases a moving target
    // (selection pills, the workspace marker, the notch) is a spring
    // (ui/Spring.qml) with some give, which keeps its speed when the target
    // moves mid-flight. Use these through ui/Anim, ui/ColorAnim, ui/EnterExit
    // and ui/Cascade. QS_ANIM_SLOWDOWN=<factor> stretches every duration (a
    // debugging aid, like niri's `slowdown`).
    //
    // That is the `full` profile only (user's call, 2026-11-29). In `light`
    // (CLAUDE.md §12) the same tokens give the plain motion the shell had
    // before: short fades and slides on the house curve, no overshoot, no
    // cascades, no blur-in, no palette crossfade, and Spring eases on a fixed
    // curve instead of running a simulation every frame. Anything else that
    // only the expressive side has checks `expressive`.
    readonly property bool expressive: !Services.Profile.light
    readonly property real slowdown: {
        var s = parseFloat(Quickshell.env("QS_ANIM_SLOWDOWN") || "")
        return s > 0 ? s : 1
    }
    readonly property int animFast:  Math.round((expressive ? 200 : 180) * slowdown)   // hover, press, colour
    readonly property int animMed:   Math.round((expressive ? 300 : 240) * slowdown)   // small moves, toggles
    readonly property int animEnter: Math.round((expressive ? 440 : 240) * slowdown)   // a surface arriving
    readonly property int animExit:  Math.round((expressive ? 200 : 180) * slowdown)   // a surface leaving
    readonly property int animSlow:  Math.round((expressive ? 560 : 380) * slowdown)   // hero moments
    readonly property int animTheme: Math.round(600 * slowdown)                        // palette crossfade
    readonly property int stagger:   expressive ? Math.round(38 * slowdown) : 0        // one step of a cascade
    // Cubic béziers in QML's form: two control points, then the end point.
    readonly property var easeOut:    [0.2, 0.85, 0.25, 1.0, 1, 1]                            // house curve: small changes
    readonly property var easeEnter:  expressive ? [0.05, 0.7, 0.1, 1.0, 1, 1] : easeOut      // M3 emphasized: a surface arriving
    readonly property var easeIn:     expressive ? [0.4, 0.0, 0.9, 0.35, 1, 1] : easeOut      // leave
    readonly property var easeInOut:  expressive ? [0.45, 0.0, 0.2, 1.0, 1, 1] : easeOut      // travel on screen
    readonly property var easeBounce: expressive ? [0.3, 1.45, 0.45, 1.0, 1, 1] : easeOut     // press, toggle: ~7% overshoot
    readonly property var easePop:    expressive ? [0.34, 1.56, 0.64, 1.0, 1, 1] : easeOut    // a card / tile landing: ~10%
    // How far things travel and grow, and how much the springs give.
    readonly property int  travel:  expressive ? 24 : 0       // px a row or section moves in by
    readonly property real popFrom: expressive ? 0.84 : 1     // scale a card grows from
    readonly property real springBouncy: expressive ? 0.62 : 1   // damping: ~8% overshoot (cards, the notch)
    readonly property real springLively: expressive ? 0.7 : 1    // damping: ~4% (pills, highlights, markers)

    // --- fonts -------------------------------------------------------------
    readonly property string fontSans: "SF Pro Text"   // apple-fonts (AUR); fontconfig falls back to Noto Sans
    readonly property string fontMono: "JetBrainsMono Nerd Font"

    // --- live palette file (mirrors services/Profile.qml) ------------------
    // Parse out up to four #rrggbb tokens, in order → c1..c4. A bad line just
    // leaves that slot at its previous (default) value, so a malformed file can
    // never strand the shell with no colors.
    function _apply(txt) {
        var hexes = (txt || "").match(/#[0-9a-fA-F]{6}/g) || [];
        if (hexes.length > 0) theme.c1 = hexes[0];
        if (hexes.length > 1) theme.c2 = hexes[1];
        if (hexes.length > 2) theme.c3 = hexes[2];
        if (hexes.length > 3) theme.c4 = hexes[3];
        theme.base = hexes.length > 4 ? hexes[4] : theme.legacyBase;
        theme._crossfade = true;
    }

    property FileView _file: FileView {
        path: Quickshell.env("HOME") + "/.config/rice/colors"
        watchChanges: true
        onFileChanged: reload()
        onLoaded:     theme._apply(text())
        // onLoadFailed intentionally omitted ⇒ keep the deccan defaults.
    }
}
