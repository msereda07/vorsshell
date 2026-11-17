import QtQuick
import Quickshell
import qs.Common
import qs.Services
import qs.DCommon.Widgets

// Input tab: snippet picker + manager. Variables: {clipboard} {date} {time} {datetime}.
Column {
    id: root
    property var pluginService: null
    property string pluginId: "vorsShell"
    property var closePopout: null

    spacing: Theme.spacingM
    padding: Theme.spacingM
    readonly property real inner: width - 2 * padding

    property var snippets: []
    property string query: ""
    property string pending: ""
    property bool adding: false

    function reload() {
        const v = pluginService?.loadPluginData("vorsShell", "input.snippets", []);
        snippets = Array.isArray(v) ? v : [];
    }
    function save(list) {
        snippets = list;
        pluginService?.savePluginData("vorsShell", "input.snippets", list);
    }
    // Inserts after the popout closes so the previously focused window gets the paste.
    function insert(name) {
        pending = name;
        closePopout?.();
        delay.restart();
    }
    Timer {
        id: delay
        interval: 250
        onTriggered: Quickshell.execDetached(["dms", "ipc", "call", "vors-input", "snippet", root.pending])
    }
    onPluginServiceChanged: reload()
    Component.onCompleted: {
        reload();
        search.forceActiveFocus();
    }

    readonly property var shown: snippets.filter(s => !query || (s.name + " " + s.text).toLowerCase().includes(query.toLowerCase()))

    DSearchField {
        id: search
        width: root.inner
        placeholderText: "Search snippets"
        onTextChanged: root.query = text
        onAccepted: if (root.shown.length) root.insert(root.shown[0].name)
    }

    Repeater {
        model: root.shown
        Rectangle {
            id: row
            required property var modelData
            width: root.inner
            height: 52
            radius: Theme.cornerRadius
            color: ma.containsMouse ? Theme.surfaceContainerHigh : Theme.surfaceContainer
            Column {
                anchors.left: parent.left
                anchors.right: del.left
                anchors.verticalCenter: parent.verticalCenter
                anchors.margins: Theme.spacingS
                StyledText {
                    width: parent.width
                    elide: Text.ElideRight
                    text: row.modelData.name + (row.modelData.key ? "   [" + row.modelData.key + "]" : "")
                    color: Theme.surfaceText
                    font.pixelSize: Theme.fontSizeMedium
                }
                StyledText {
                    width: parent.width
                    elide: Text.ElideRight
                    text: String(row.modelData.text).replace(/\n/g, " ")
                    color: Theme.surfaceVariantText
                    font.pixelSize: Theme.fontSizeSmall
                }
            }
            MouseArea {
                id: ma
                anchors.fill: parent
                hoverEnabled: true
                onClicked: root.insert(row.modelData.name)
            }
            DButton {
                id: del
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.margins: Theme.spacingS
                text: "Delete"
                variant: "text"
                onClicked: root.save(root.snippets.filter(s => s.name !== row.modelData.name))
            }
        }
    }

    StyledText {
        visible: root.shown.length === 0
        text: root.snippets.length ? "No match" : "No snippets yet"
        color: Theme.surfaceVariantText
        font.pixelSize: Theme.fontSizeMedium
    }

    DButton {
        text: root.adding ? "Cancel" : "New snippet"
        variant: "tonal"
        onClicked: root.adding = !root.adding
    }

    Column {
        visible: root.adding
        width: root.inner
        spacing: Theme.spacingS
        DTextField {
            id: nameF
            width: parent.width
            placeholderText: "Name / trigger"
        }
        DTextField {
            id: textF
            width: parent.width
            placeholderText: "Text ({clipboard} {date} {time} {datetime})"
        }
        DTextField {
            id: keyF
            width: parent.width
            placeholderText: "Optional niri key, e.g. Mod+Alt+1"
        }
        DButton {
            text: "Add"
            onClicked: {
                const n = nameF.text.trim();
                if (!n || !textF.text)
                    return;
                root.save(root.snippets.filter(s => s.name !== n).concat([{ name: n, text: textF.text, key: keyF.text.trim() }]));
                nameF.text = textF.text = keyF.text = "";
                root.adding = false;
            }
        }
    }
}
