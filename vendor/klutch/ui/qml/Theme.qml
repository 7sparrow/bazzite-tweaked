pragma Singleton
import QtQuick

// All colours in one place, so a "follow KDE colours" switch can swap them later.
QtObject {
    readonly property color bg: "#272422"      // = KDE active title bar (kdeglobals [WM] activeBackground 39,36,34); the greys below are warmed to match
    readonly property color panel: "#272422"
    readonly property color panel2: "#33302d"
    readonly property color line: "#47423e"
    readonly property color text: "#e7e7e9"
    readonly property color dim: "#9b9ca3"
    readonly property color faint: "#6c6d74"
    readonly property color accent: "#f0b23e"      // Klutch amber
    readonly property color accentSoft: "#4d3c1c"
    readonly property color outline: "#dcdcdc"     // controller line art
    readonly property color good: "#6fcf7f"
    // the pad's own mappings (set in GameSir Konnect): GameSir red, from Konnect's logo (#D6272E), a touch brighter
    readonly property color pad: "#e5484f"
    // Steam Input's layouts (what Steam does with the extra buttons in a game): Steam's blue
    readonly property color steam: "#66c0f4"
    readonly property color bad: "#e5534b"
    readonly property int radius: 6
}
