import QtQuick
import qs.Common
import qs.Services
import qs.DCommon.Widgets
import qs.Modules.Plugins
import "Features.js" as Features

PluginComponent {
    id: root
    layerNamespacePlugin: "vorsshell"

    readonly property string rev: "?r=" + (PluginService._componentRevisions["vorsShell"] || 0)
    popoutWidth: 520
    popoutHeight: 640

    readonly property var bins: PluginService.globalVars["vorsShell"]?.bins ?? null
    readonly property var readouts: PluginService.globalVars["vorsShell"]?.readouts ?? []
    readonly property string readoutText: readouts.join("  ")
    readonly property var openRequest: PluginService.globalVars["vorsShell"]?.openTab ?? null

    // Visible tabs in user order; `pluginData` is referenced so feature toggles re-evaluate this.
    readonly property var tabs: {
        pluginData;
        return Features.orderedGroups(pluginData["ui.tabOrder"]).filter(g => Features.groupActive(pluginService, g.id, bins));
    }
    property string currentTab: pluginData["ui.lastTab"] || "sound"
    readonly property int currentIndex: Math.max(0, tabs.findIndex(t => t.id === currentTab))

    function setTab(id) {
        currentTab = id;
        pluginService?.savePluginData("vorsShell", "ui.lastTab", id);
    }

    // ponytail: every bar instance (one per screen) reacts; DMS' PopoutManager shows only one per screen.
    property bool ready: false
    Component.onCompleted: ready = true
    onOpenRequestChanged: {
        if (!ready || !openRequest)
            return;
        setTab(openRequest.name);
        triggerPopout();
    }

    pillRightClickAction: () => {
        setTab("utilities");
        triggerPopout();
    }

    horizontalBarPill: Component {
        Row {
            spacing: Theme.spacingXS
            DIcon {
                name: "dashboard_customize"
                size: root.iconSize
                color: Theme.widgetIconColor
                anchors.verticalCenter: parent.verticalCenter
            }
            StyledText {
                visible: root.readoutText !== ""
                text: root.readoutText
                font.pixelSize: root.textSize
                color: Theme.widgetTextColor
                anchors.verticalCenter: parent.verticalCenter
            }
        }
    }

    verticalBarPill: Component {
        Column {
            spacing: Theme.spacingXS
            DIcon {
                name: "dashboard_customize"
                size: root.iconSize
                color: Theme.widgetIconColor
                anchors.horizontalCenter: parent.horizontalCenter
            }
            Repeater {
                model: root.readouts
                StyledText {
                    required property string modelData
                    text: modelData
                    font.pixelSize: root.textSize
                    color: Theme.widgetTextColor
                    anchors.horizontalCenter: parent.horizontalCenter
                }
            }
        }
    }

    popoutContent: Component {
        Item {
            id: pop
            // PluginPopout sizes itself from implicitHeight.
            implicitHeight: root.popoutHeight
            property var closePopout: null

            DTabBar {
                id: tabBar
                anchors.top: parent.top
                anchors.left: parent.left
                anchors.right: parent.right
                model: root.tabs.map(t => ({
                            text: t.name,
                            icon: t.icon
                        }))
                currentIndex: root.currentIndex
                onTabClicked: index => root.setTab(root.tabs[index].id)
            }

            DFlickable {
                id: flick
                anchors.top: tabBar.bottom
                anchors.topMargin: Theme.spacingS
                anchors.bottom: parent.bottom
                anchors.left: parent.left
                anchors.right: parent.right
                clip: true
                contentWidth: width
                contentHeight: body.item ? body.item.implicitHeight : 0

                Loader {
                    id: body
                    width: flick.width
                    source: root.tabs.length ? Qt.resolvedUrl("tabs/" + Features.cap(root.tabs[root.currentIndex].id) + "Tab.qml") + root.rev : ""
                    onLoaded: {
                        item.pluginService = root.pluginService;
                        item.pluginId = root.pluginId;
                        item.closePopout = () => pop.closePopout?.();
                        item.width = Qt.binding(() => flick.width);
                    }
                }
            }
        }
    }
}
