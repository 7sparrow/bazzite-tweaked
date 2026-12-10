import QtQuick
import QtQuick.Layouts
import "."

// Cycle settings: back to the first key if the next press comes later than this (0 = never).
TimingSlider {
    id: cy
    property var editor
    readonly property var b: editor ? editor.b : null
    label: "Back to the first key after"
    from: 0; to: 3000; stepSize: 100
    zeroText: "never"
    saveUnchanged: true   // 0 is kept as "never" for this binding, not "use global"
    value: b ? b.reset : 0
    isDefault: !b || b.resetDefault
    onPicked: ms => cy.editor.apply({reset_ms: ms})
    onUseGlobal: cy.editor.apply({reset_ms: null})
}
