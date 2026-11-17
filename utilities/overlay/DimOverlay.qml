import QtQuick
import Quickshell
import Quickshell.Wayland

// Software extra-dimming: one click-through black layer per output, opacity = d.dim[output] percent.
Scope {
    id: s
    property var d: null
    Variants {
        model: Quickshell.screens
        PanelWindow {
            required property var modelData
            readonly property real pct: s.d?.dim[modelData.name] || 0
            screen: modelData
            visible: pct > 0
            color: Qt.rgba(0, 0, 0, pct / 100)
            anchors {
                top: true
                bottom: true
                left: true
                right: true
            }
            exclusionMode: ExclusionMode.Ignore
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.namespace: "vorsshell:dim"
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
            mask: Region {}
        }
    }
}
