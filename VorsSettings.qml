import QtQuick
import Quickshell
import qs.Common
import qs.Services
import qs.DCommon.Widgets
import qs.Modules.Plugins
import "Features.js" as Features

PluginSettings {
    id: root
    pluginId: "vorsShell"

    readonly property string home: Quickshell.env("HOME")
    readonly property string exportPath: home + "/vorsshell-settings.json"
    readonly property string genScript: Qt.resolvedUrl("scripts/gen-niri-binds").toString().replace("file://", "")
    readonly property var bins: PluginService.globalVars["vorsShell"]?.bins ?? null
    property bool confirmInstall: false
    property string status: ""

    // Nested setting widgets are only reloaded by PluginSettings for direct children; this walker covers the rest.
    function reloadTree(item) {
        for (const c of item.children) {
            if (c.loadValue && c.settingKey !== undefined)
                c.loadValue();
            reloadTree(c);
        }
    }

    function runBinds(thenInclude) {
        Proc.runCommand("vors.genbinds", ["python3", "-I", root.genScript], (out, code) => {
            if (code !== 0) {
                root.status = "gen-niri-binds failed: " + out;
                return;
            }
            if (!thenInclude) {
                root.status = "Wrote ~/.config/niri/vorsshell.kdl";
                return;
            }
            const line = 'include "vorsshell.kdl"';
            Proc.runCommand("vors.include", ["sh", "-c", 'f="$1/.config/niri/config.kdl"; grep -qxF "$2" "$f" && echo present || { printf "\\n%s\\n" "$2" >> "$f" && echo added; }', "sh", root.home, line], (o, c) => {
                root.status = c === 0 ? "niri include: " + o.trim() : "failed to edit config.kdl";
            });
        });
    }

    function exportSettings() {
        const json = JSON.stringify(SettingsData.getPluginSettingsForPlugin("vorsShell"), null, 2);
        Proc.runCommand("vors.export", ["sh", "-c", 'printf "%s\\n" "$1" > "$2"', "sh", json, root.exportPath], (o, c) => {
            root.status = c === 0 ? "Exported to " + root.exportPath : "Export failed";
        });
    }

    function importSettings() {
        Proc.runCommand("vors.import", ["cat", root.exportPath], (out, code) => {
            try {
                if (code !== 0)
                    throw new Error("cannot read file");
                const obj = JSON.parse(out);
                for (const k in obj)
                    root.saveValue(k, obj[k]);
                root.status = "Imported " + Object.keys(obj).length + " keys";
            } catch (e) {
                root.status = "Import failed: " + e;
            }
        });
    }

    // Walked by PluginSettings.reloadChildValues (it calls loadValue() on direct children).
    Column {
        id: hub
        width: parent.width
        spacing: Theme.spacingL
        function loadValue() {
            root.reloadTree(hub);
        }

        StyledText {
            text: "Features"
            font.pixelSize: Theme.fontSizeLarge
            font.weight: Theme.fontWeightMedium
            color: Theme.surfaceText
        }

        Repeater {
            model: Features.allGroups
            delegate: Column {
                id: grp
                required property var modelData
                width: hub.width
                spacing: Theme.spacingS

                StyledText {
                    text: grp.modelData.name
                    font.pixelSize: Theme.fontSizeMedium
                    font.weight: Font.Bold
                    color: Theme.primary
                }

                Repeater {
                    model: Features.byGroup(grp.modelData.id)
                    delegate: Column {
                        id: row
                        required property var modelData
                        readonly property var miss: Features.missing(modelData, root.bins)
                        width: grp.width
                        spacing: 2

                        ToggleSetting {
                            settingKey: "feature." + row.modelData.id
                            label: row.modelData.name + "  [" + row.modelData.status + "]"
                            description: row.modelData.description
                            defaultValue: row.miss.length === 0 && row.modelData.status !== "na"
                            enabled: row.modelData.status !== "na"
                        }
                        StyledText {
                            visible: text !== ""
                            width: parent.width
                            wrapMode: Text.WordWrap
                            font.pixelSize: Theme.fontSizeSmall
                            color: row.miss.length ? Theme.error : Theme.surfaceVariantText
                            text: (row.miss.length ? "needs " + row.miss.join(", ") + (row.modelData.note ? " - " : "") : "") + row.modelData.note
                        }
                    }
                }
            }
        }
    }

    Column {
        width: parent.width
        spacing: Theme.spacingS

        StyledText {
            text: "niri integration"
            font.pixelSize: Theme.fontSizeLarge
            font.weight: Theme.fontWeightMedium
            color: Theme.surfaceText
        }
        StyledText {
            width: parent.width
            wrapMode: Text.WordWrap
            font.pixelSize: Theme.fontSizeSmall
            color: Theme.surfaceVariantText
            text: "Generates ~/.config/niri/vorsshell.kdl from these settings. Installing appends include \"vorsshell.kdl\" to ~/.config/niri/config.kdl (once)."
        }
        Row {
            spacing: Theme.spacingS
            DButton {
                text: "Regenerate binds"
                variant: "tonal"
                onClicked: root.runBinds(false)
            }
            DButton {
                visible: !root.confirmInstall
                text: "Install niri include"
                onClicked: root.confirmInstall = true
            }
            DButton {
                visible: root.confirmInstall
                text: "Confirm: edit config.kdl"
                danger: true
                onClicked: {
                    root.confirmInstall = false;
                    root.runBinds(true);
                }
            }
            DButton {
                visible: root.confirmInstall
                text: "Cancel"
                variant: "text"
                onClicked: root.confirmInstall = false
            }
        }
        Row {
            spacing: Theme.spacingS
            DButton {
                text: "Export settings"
                variant: "tonal"
                onClicked: root.exportSettings()
            }
            DButton {
                text: "Import settings"
                variant: "tonal"
                onClicked: root.importSettings()
            }
        }
        StyledText {
            visible: root.status !== ""
            text: root.status
            width: parent.width
            wrapMode: Text.WordWrap
            font.pixelSize: Theme.fontSizeSmall
            color: Theme.surfaceVariantText
        }
    }

    Column {
        id: pages
        width: parent.width
        spacing: Theme.spacingL
        function loadValue() {
            root.reloadTree(pages);
        }

        Repeater {
            model: Features.allGroups
            delegate: Column {
                id: page
                required property var modelData
                width: pages.width
                spacing: Theme.spacingS
                visible: ld.item && ld.item.implicitHeight > 0
                function loadValue() {
                    root.reloadTree(page);
                }

                StyledText {
                    text: page.modelData.name + " settings"
                    font.pixelSize: Theme.fontSizeLarge
                    font.weight: Theme.fontWeightMedium
                    color: Theme.surfaceText
                }
                Loader {
                    id: ld
                    width: parent.width
                    source: Qt.resolvedUrl(page.modelData.settings || "settings/" + Features.cap(page.modelData.id) + "Settings.qml") + "?r=" + (PluginService._componentRevisions["vorsShell"] || 0)
                    onLoaded: Qt.callLater(page.loadValue)
                }
            }
        }
    }
}
