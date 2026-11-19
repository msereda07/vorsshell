import QtQuick
import qs.Common
import qs.DCommon.Widgets
import qs.Modules.Plugins

// Input settings (keys "input."): written to ~/.config/niri/vorsshell.kdl by scripts/gen-niri-binds (auto-regenerated
// by the input daemon). Needs `include "vorsshell.kdl"` in the niri config (Features page button).
Column {
    id: root
    width: parent ? parent.width : 400
    spacing: Theme.spacingM

    readonly property string genScript: Qt.resolvedUrl("../scripts/gen-niri-binds").toString().replace("file://", "")
    readonly property var naturalOpts: [{ label: "Leave as configured", value: "" }, { label: "On (natural)", value: "on" }, { label: "Off (traditional)", value: "off" }]
    property var actions: []
    property var binds: []

    // The PluginSettings ancestor owns loadValue/saveValue.
    function ps() {
        let p = parent;
        while (p && !p.saveValue)
            p = p.parent;
        return p;
    }
    function loadBinds() {
        const v = ps()?.loadValue("input.keybinds", []);
        binds = Array.isArray(v) ? v : [];
    }
    function setBind(ipc, key) {
        const list = binds.filter(b => b.ipc !== ipc);
        if (key.trim())
            list.push({ key: key.trim(), ipc: ipc });
        binds = list;
        ps()?.saveValue("input.keybinds", list);
    }
    Component.onCompleted: Proc.runCommand("vors.actions", ["python3", "-I", genScript, "--list-actions"], (out, code) => {
        try {
            actions = JSON.parse(out).filter(a => a.args === "");
        } catch (e) {
            actions = [];
        }
        Qt.callLater(loadBinds);
    }, 0, 30000, root)   // owner: skip the callback when the page is gone (plugin reload)

    component Heading: StyledText {
        font.pixelSize: Theme.fontSizeMedium
        font.weight: Font.Bold
        color: Theme.primary
    }

    Heading { text: "Mouse" }
    ToggleSetting { settingKey: "input.accelFlat"; label: "Disable pointer acceleration"; description: "accel-profile flat (mouse)"; defaultValue: false }
    StringSetting { settingKey: "input.mouseAccelSpeed"; label: "Mouse speed"; description: "-1.0 to 1.0, empty = default"; placeholder: "0.0" }
    StringSetting { settingKey: "input.mouseScrollFactor"; label: "Mouse scroll factor"; description: "Scales wheel scrolling, empty = 1.0"; placeholder: "1.0" }
    SelectionSetting { settingKey: "input.mouseNatural"; label: "Mouse scroll direction"; options: root.naturalOpts; defaultValue: "" }
    ToggleSetting { settingKey: "input.scrollSideways"; label: "Scroll by dragging while holding a button"; description: "scroll-method on-button-down (drag with the button down to scroll, both axes)"; defaultValue: false }
    SelectionSetting {
        settingKey: "input.scrollButton"
        label: "Scroll button"
        options: [{ label: "Side button (back)", value: "275" }, { label: "Side button (forward)", value: "276" }, { label: "Middle", value: "274" }]
        defaultValue: "275"
    }

    Heading { text: "Touchpad" }
    ToggleSetting { settingKey: "input.clickfinger"; label: "Three-finger middle click"; description: "click-method clickfinger (1/2/3 finger click = left/right/middle)"; defaultValue: false }
    StringSetting { settingKey: "input.touchpadScrollFactor"; label: "Touchpad scroll factor"; placeholder: "1.0" }
    SelectionSetting { settingKey: "input.touchpadNatural"; label: "Touchpad scroll direction"; options: root.naturalOpts; defaultValue: "" }
    StyledText {
        width: parent.width
        wrapMode: Text.WordWrap
        font.pixelSize: Theme.fontSizeSmall
        color: Theme.surfaceVariantText
        text: "niri does not merge touchpad/mouse sections between files, so your existing lines for the device are copied into vorsshell.kdl."
    }

    Heading { text: "Keyboard" }
    ToggleSetting { settingKey: "input.capsHyper"; label: "Caps Lock as Hyper"; description: "Appends xkb option caps:hyper to your layout options (needs an explicit xkb layout in your niri config). No tap action on Wayland."; defaultValue: false }

    Heading { text: "Mouse button / wheel binds" }
    StyledText {
        width: parent.width
        wrapMode: Text.WordWrap
        font.pixelSize: Theme.fontSizeSmall
        color: Theme.surfaceVariantText
        text: "A niri action (focus-workspace-down, toggle-overview, focus-workspace 2) or a VorsShell IPC call (vors-windows snapLeft). Empty = no bind."
    }
    Repeater {
        model: ["MouseBack", "MouseForward", "Mod+MouseMiddle", "Mod+WheelScrollUp", "Mod+WheelScrollDown", "Mod+Shift+WheelScrollUp", "Mod+Shift+WheelScrollDown"]
        StringSetting {
            required property string modelData
            settingKey: "input.mouse." + modelData
            label: modelData
            placeholder: "niri action or vors-<group> <fn>"
        }
    }

    Heading { text: "Keyboard shortcuts" }
    StyledText {
        width: parent.width
        wrapMode: Text.WordWrap
        font.pixelSize: Theme.fontSizeSmall
        color: Theme.surfaceVariantText
        text: "niri key strings (Mod+Shift+S, XF86AudioMute). Every argument-less VorsShell IPC action is listed. Snippet keys are set in the Input tab."
    }
    Repeater {
        model: root.actions
        Row {
            id: row
            required property var modelData
            readonly property string ipc: modelData.target + " " + modelData.fn
            width: root.width
            spacing: Theme.spacingS
            StyledText {
                width: parent.width * 0.5
                anchors.verticalCenter: parent.verticalCenter
                elide: Text.ElideRight
                text: row.ipc
                color: Theme.surfaceText
                font.pixelSize: Theme.fontSizeSmall
            }
            DTextField {
                width: parent.width * 0.5 - Theme.spacingS
                placeholderText: "Mod+Shift+S"
                text: (root.binds.find(b => b.ipc === row.ipc) || {}).key || ""
                onEditingFinished: root.setBind(row.ipc, text)
            }
        }
    }
}
