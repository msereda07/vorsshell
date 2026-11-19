import QtQuick
import qs.Common
import qs.DCommon.Widgets
import qs.Modules.Plugins

// Shelf settings page (keys "shelf.*"; loaded by VorsSettings.qml via Features.allGroups). The feature itself is
// switched by "Shelf" in the Features list above.
Column {
    width: parent ? parent.width : 400
    spacing: Theme.spacingM

    StyledText {
        width: parent.width
        wrapMode: Text.WordWrap
        font.pixelSize: Theme.fontSizeSmall
        color: Theme.surfaceVariantText
        text: "1. Drag a file, image, link or text to the drop strip (or open the shelf with `dms ipc call vors-shelf toggle`).  2. Drop it on the shelf.  3. Drag it back out into any app when you need it. Needs no permissions."
    }

    StyledText { text: "Drop zone"; font.weight: Font.Medium; color: Theme.primary }
    SelectionSetting {
        settingKey: "shelf.dropTarget"
        label: "Open the shelf in"
        description: "Where the drop strip, the shortcut and IPC toggle open the shelf. Dynamic Island falls back to the card when no island is available."
        options: [{ label: "Dynamic Island", value: "island" }, { label: "Separate card", value: "overlay" }, { label: "Both", value: "both" }]
        defaultValue: "island"
    }
    ToggleSetting {
        settingKey: "shelf.strip"
        label: "Open while dragging"
        description: "A thin drop strip along a screen edge: rest a drag on it to open the shelf, drop on it to keep the item. Only the strip's own pixels take input (clicking it toggles the shelf)."
        defaultValue: true
    }
    SelectionSetting {
        settingKey: "shelf.stripEdge"
        label: "Strip edge"
        options: [{ label: "Top", value: "top" }, { label: "Bottom", value: "bottom" }, { label: "Left", value: "left" }, { label: "Right", value: "right" }]
        defaultValue: "top"
    }
    SliderSetting { settingKey: "shelf.stripPosition"; label: "Strip position along the edge"; defaultValue: 50; minimum: 0; maximum: 100; unit: "%" }
    SliderSetting { settingKey: "shelf.stripLength"; label: "Strip length"; defaultValue: 320; minimum: 40; maximum: 1600; unit: " px" }
    SliderSetting { settingKey: "shelf.stripThickness"; label: "Strip thickness"; description: "Pixels taken from the edge. 1-2 px is enough when you push the pointer against the edge."; defaultValue: 2; minimum: 1; maximum: 12; unit: " px" }
    SliderSetting { settingKey: "shelf.dwell"; label: "Wait before opening"; description: "A drag only passing over the strip opens nothing"; defaultValue: 150; minimum: 0; maximum: 1000; unit: " ms" }
    StringSetting {
        settingKey: "shelf.exclusions"
        label: "Automatic exceptions"
        description: "Window app ids (comma separated) whose drags never open the shelf from the strip. Wayland does not name the drag source, so the focused window counts. The shortcut and IPC still work."
        placeholder: "org.gnome.Nautilus, firefox"
        defaultValue: ""
    }

    StyledText { text: "After use"; font.weight: Font.Medium; color: Theme.primary }
    ToggleSetting { settingKey: "shelf.closeAfterDrop"; label: "Close after dropping into another app"; description: "The pin in the shelf header keeps it open."; defaultValue: false }
    ToggleSetting { settingKey: "shelf.removeAfterDrop"; label: "Remove items after dropping"; description: "Items accepted by another app leave the shelf (the destination may then move the file). Turn off to keep a copy: drags then offer copy only. Pinned items always stay."; defaultValue: true }
    ToggleSetting { settingKey: "shelf.clearOnClose"; label: "Clear when closed"; description: "The close button empties the shelf (pinned items stay). Automatic hiding keeps the items."; defaultValue: false }

    StyledText { text: "More"; font.weight: Font.Medium; color: Theme.primary }
    ToggleSetting { settingKey: "shelf.islandTab"; label: "Shelf tab in the VorsShell island section"; defaultValue: true }
    ToggleSetting { settingKey: "shelf.mediaChoice"; label: "Offer media tools for dropped images and videos"; description: "Dragging only images or one video onto the shelf lets you choose between keeping it and converting/compressing it."; defaultValue: true }
    ToggleSetting { settingKey: "shelf.addCaptures"; label: "Add screenshots to the shelf"; description: "Captures taken through VorsShell (vors-tools screenshot / pin, island and popout buttons) are added automatically."; defaultValue: false }
}
