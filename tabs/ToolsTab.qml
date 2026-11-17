import QtQuick
import QtQuick.Layouts
import Quickshell
import qs.Common
import qs.Services
import qs.DCommon.Widgets

// Tools popout tab. All logic lives in features/ToolsDaemon.qml (IPC "vors-tools"); this tab calls it
// through `dms ipc` and renders the daemon's state (global var "tools").
Column {
    id: tab
    property var pluginService: null
    property string pluginId: "vorsShell"
    property var closePopout: null

    spacing: Theme.spacingS
    padding: Theme.spacingM
    readonly property real w: width - padding * 2

    readonly property var ts: PluginService.globalVars["vorsShell"]?.tools ?? ({})
    readonly property var paths: ts.paths ?? ({})
    readonly property bool hasAnnotator: !!(paths.satty || paths.swappy)
    readonly property bool hasRecorder: !!(paths["wf-recorder"] || paths["gpu-screen-recorder"])
    property var sel: ({})          // selected cache names / leftover paths
    property string query: ""
    property string wmText: ""

    function ipc(...a) {
        Quickshell.execDetached([Proc.dmsBin, "ipc", "call", "vors-tools"].concat(a.map(String)));
    }
    function cfg(k, d) {
        const v = pluginService?.loadPluginData(pluginId, "tools." + k, d);
        return v === undefined || v === null ? d : v;
    }
    function setCfg(k, v) {
        pluginService?.savePluginData(pluginId, "tools." + k, v);
        cfgRev++;
    }
    property int cfgRev: 0
    function toggleSel(k) {
        const s = Object.assign({}, sel);
        if (s[k])
            delete s[k];
        else
            s[k] = true;
        sel = s;
    }
    function bytes(b) {
        const u = ["B", "KB", "MB", "GB", "TB"];
        let i = 0;
        while (b >= 1024 && i < 4) {
            b /= 1024;
            i++;
        }
        return b.toFixed(i ? 1 : 0) + " " + u[i];
    }
    function mmss(s) {
        return Math.floor(s / 60) + ":" + ("0" + (s % 60)).slice(-2);
    }

    Component.onCompleted: {
        SystemUpdateService.addRef(["vorsShell"]);
        wmText = cfg("watermark", "");
    }
    Component.onDestruction: SystemUpdateService.removeRef(["vorsShell"])

    component Btn: DButton {
        property string needs: ""
        variant: "tonal"
        enabled: needs === ""
        tooltipText: needs ? "needs " + needs : null
    }
    component Head: StyledText {
        font.weight: Font.Medium
        color: Theme.surfaceText
    }
    component Dim: StyledText {
        color: Theme.surfaceVariantText
        font.pixelSize: Theme.fontSizeSmall
        wrapMode: Text.Wrap
        width: parent ? parent.width : implicitWidth
    }
    // Selectable row: check box + label + right-aligned detail.
    component SelRow: Item {
        property string label
        property string detail
        property bool checked
        signal toggled
        width: parent ? parent.width : 300
        height: 28
        DIcon {
            id: ic
            name: parent.checked ? "check_box" : "check_box_outline_blank"
            size: 18
            color: Theme.primary
            anchors.verticalCenter: parent.verticalCenter
        }
        StyledText {
            text: parent.label
            elide: Text.ElideMiddle
            anchors.left: ic.right
            anchors.leftMargin: 6
            anchors.right: dt.left
            anchors.verticalCenter: parent.verticalCenter
            color: Theme.surfaceText
            font.pixelSize: Theme.fontSizeSmall
        }
        StyledText {
            id: dt
            text: parent.detail
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            color: Theme.surfaceVariantText
            font.pixelSize: Theme.fontSizeSmall
        }
        MouseArea {
            anchors.fill: parent
            onClicked: parent.toggled()
        }
    }
    // Plain row: text + optional action button.
    component ActRow: Item {
        property string label
        property string detail
        property string action
        property bool danger
        signal clicked
        width: parent ? parent.width : 300
        height: 32
        StyledText {
            text: parent.label
            elide: Text.ElideRight
            anchors.left: parent.left
            anchors.right: b.visible ? b.left : parent.right
            anchors.rightMargin: 8
            anchors.verticalCenter: parent.verticalCenter
            color: Theme.surfaceText
            font.pixelSize: Theme.fontSizeSmall
        }
        DButton {
            id: b
            visible: parent.action !== ""
            text: parent.action
            danger: parent.danger
            variant: "tonal"
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            onClicked: parent.clicked()
        }
    }

    // ---- status + pending confirmation ----
    StyledText {
        visible: text !== ""
        width: tab.w
        wrapMode: Text.Wrap
        text: (tab.ts.busy ? tab.ts.busy + "... " : "") + (tab.ts.status ?? "")
        color: Theme.primary
        font.pixelSize: Theme.fontSizeSmall
    }
    DCard {
        visible: !!tab.ts.confirm
        width: tab.w
        title: tab.ts.confirm ? tab.ts.confirm.title : ""
        tone: "error"
        height: confirmCol.implicitHeight + 2 * pad + 28   // DCard does not size itself
        Column {
            id: confirmCol
            width: parent.width
            spacing: 2
            Repeater {
                model: tab.ts.confirm ? tab.ts.confirm.lines.slice(0, 12) : []
                StyledText {
                    required property string modelData
                    text: modelData
                    width: parent.width
                    elide: Text.ElideMiddle
                    font.pixelSize: Theme.fontSizeSmall
                    color: Theme.surfaceText
                }
            }
            Row {
                spacing: Theme.spacingS
                topPadding: Theme.spacingS
                DButton {
                    text: "Confirm"
                    danger: true
                    onClicked: tab.ipc("confirm")
                }
                DButton {
                    text: "Cancel"
                    variant: "tonal"
                    onClicked: tab.ipc("cancel")
                }
            }
        }
    }

    // ---- capture ----
    DCollapsibleSection {
        title: "Capture"
        width: tab.w
        expanded: true
        Flow {
            Layout.fillWidth: true
            spacing: Theme.spacingXS
            Btn { text: "Region"; onClicked: tab.ipc("screenshot", "region") }
            Btn { text: "Window"; onClicked: tab.ipc("screenshot", "window") }
            Btn { text: "Full"; onClicked: tab.ipc("screenshot", "full") }
            Btn { text: "Scroll"; onClicked: tab.ipc("screenshot", "scroll") }
            Btn { text: "Annotate"; needs: tab.hasAnnotator ? "" : "satty/swappy"; onClicked: tab.ipc("annotate") }
            Btn { text: "Pin"; onClicked: tab.ipc("pin") }
            Btn { text: "OCR"; needs: tab.paths.tesseract ? "" : "tesseract"; onClicked: tab.ipc("ocr") }
            Btn { text: "QR"; needs: tab.paths.zbarimg ? "" : "zbarimg"; onClicked: tab.ipc("qr") }
            Btn { text: "Color"; onClicked: tab.ipc("colorPick") }
            Btn { text: "Camera"; onClicked: tab.ipc("camera") }
            Btn {
                text: tab.ts.recording ? "Stop " + tab.mmss(tab.ts.recSecs ?? 0) : "Record"
                needs: tab.hasRecorder ? "" : "wf-recorder/gpu-screen-recorder"
                danger: !!tab.ts.recording
                onClicked: tab.ipc("recordToggle")
            }
        }
        DToggle {
            Layout.fillWidth: true
            text: "Record microphone"
            checked: { tab.cfgRev; return tab.cfg("recMic", false); }
            onToggled: v => tab.setCfg("recMic", v)
        }
        DToggle {
            Layout.fillWidth: true
            text: "Record system audio"
            checked: { tab.cfgRev; return tab.cfg("recSys", false); }
            onToggled: v => tab.setCfg("recSys", v)
        }
        DDropdown {
            Layout.fillWidth: true
            text: "Recording area"
            options: ["full", "region"]
            currentValue: { tab.cfgRev; return tab.cfg("recMode", "full"); }
            onValueChanged: v => tab.setCfg("recMode", v)
        }
        DDropdown {
            Layout.fillWidth: true
            text: "Color format"
            options: ["hex", "rgb", "hsl", "qml"]
            currentValue: { tab.cfgRev; return tab.cfg("colorFormat", "hex"); }
            onValueChanged: v => tab.setCfg("colorFormat", v)
        }
        Row {
            visible: !!tab.ts.lastColor
            spacing: Theme.spacingS
            Rectangle {
                width: 20; height: 20; radius: 4
                color: tab.ts.lastColor ? tab.ts.lastColor.hex : "transparent"
                border.color: Theme.outline
            }
            StyledText {
                text: tab.ts.lastColor ? tab.ts.lastColor.hex + "  " + tab.ts.lastColor.rgb + "  " + tab.ts.lastColor.hsl : ""
                font.pixelSize: Theme.fontSizeSmall
                color: Theme.surfaceText
            }
        }
        Dim {
            visible: !!tab.ts.lastText
            text: "Last text: " + (tab.ts.lastText ?? "")
        }
    }

    // ---- media ----
    DCollapsibleSection {
        title: "Media tools"
        width: tab.w
        Flow {
            Layout.fillWidth: true
            spacing: Theme.spacingXS
            Btn { text: "Compress video"; needs: tab.paths.ffmpeg ? "" : "ffmpeg"; onClicked: tab.ipc("pick", "compress") }
            Btn { text: "Make GIF"; needs: tab.paths.ffmpeg ? "" : "ffmpeg"; onClicked: tab.ipc("pick", "gif") }
            Btn { text: "Convert images"; needs: tab.paths.magick ? "" : "magick"; onClicked: tab.ipc("pick", "convert") }
            Btn { text: "Watermark"; needs: tab.paths.magick ? "" : "magick"; onClicked: tab.ipc("pick", "watermark") }
            Btn { text: "Extract text"; needs: tab.paths.tesseract ? "" : "tesseract"; onClicked: tab.ipc("pick", "extract") }
        }
        DDropdown {
            Layout.fillWidth: true
            text: "Video preset"
            options: ["high", "balanced", "small"]
            currentValue: { tab.cfgRev; return tab.cfg("videoPreset", "balanced"); }
            onValueChanged: v => tab.setCfg("videoPreset", v)
        }
        DDropdown {
            Layout.fillWidth: true
            text: "Image format"
            options: ["png", "jpg", "webp"]
            currentValue: { tab.cfgRev; return tab.cfg("imgFormat", "png"); }
            onValueChanged: v => tab.setCfg("imgFormat", v)
        }
        DDropdown {
            Layout.fillWidth: true
            text: "Max image width"
            options: ["0", "800", "1280", "1920", "2560"]
            currentValue: { tab.cfgRev; return String(tab.cfg("imgMaxWidth", 0)); }
            onValueChanged: v => tab.setCfg("imgMaxWidth", parseInt(v))
        }
        DTextField {
            Layout.fillWidth: true
            placeholderText: "Watermark text (or pick an image)"
            text: tab.wmText
            onEditingFinished: tab.setCfg("watermark", text)
        }
        Btn { text: "Pick watermark image"; onClicked: tab.ipc("pick", "watermarkImage") }
    }

    // ---- updates ----
    DCollapsibleSection {
        title: "Updates" + (SystemUpdateService.updateCount > 0 ? " (" + SystemUpdateService.updateCount + ")" : "")
        width: tab.w
        Dim {
            text: SystemUpdateService.isChecking ? "Checking..." : SystemUpdateService.updateCount + " update(s) available" + (SystemUpdateService.helperAvailable ? "" : " (update helper unavailable)")
        }
        Row {
            spacing: Theme.spacingXS
            Btn { text: "Check"; onClicked: tab.ipc("updatesCheck") }
            Btn { text: "Open updater"; onClicked: tab.ipc("updatesOpen") }
        }
    }

    // ---- cleaner ----
    DCollapsibleSection {
        title: "Cleaner"
        width: tab.w
        Row {
            spacing: Theme.spacingXS
            Btn { text: "Scan"; onClicked: tab.ipc("cleanerScan") }
            Btn { text: "Journal 200 MB"; needs: tab.paths.pkexec ? "" : "pkexec"; onClicked: tab.ipc("journalVacuum", "200") }
            Btn { text: "nix GC"; needs: tab.paths.pkexec ? "" : "pkexec"; onClicked: tab.ipc("nixGc") }
        }
        Dim { text: tab.ts.journal ?? ""; visible: !!tab.ts.journal }
        Column {
            Layout.fillWidth: true
            Repeater {
                model: (tab.ts.cache ?? []).slice(0, 20)
                SelRow {
                    required property var modelData
                    label: modelData.name
                    detail: tab.bytes(modelData.bytes)
                    checked: !!tab.sel["c:" + modelData.name]
                    onToggled: tab.toggleSel("c:" + modelData.name)
                }
            }
        }
        Btn {
            visible: (tab.ts.cache ?? []).length > 0
            text: "Trash selected caches"
            danger: true
            onClicked: tab.ipc("cleanerTrash", Object.keys(tab.sel).filter(k => k.startsWith("c:")).map(k => k.slice(2)).join("\n"))
        }
        Head { text: "Messaging downloads" }
        Row {
            spacing: Theme.spacingXS
            Btn { text: "Scan"; onClicked: tab.ipc("downloadsScan") }
            Btn { text: "Trash old (" + tab.cfg("dlDays", 30) + "d+)"; onClicked: tab.ipc("downloadsClean") }
        }
        Dim {
            visible: !!tab.ts.downloads
            text: (tab.ts.downloads ?? []).length + " old file(s), " + tab.bytes((tab.ts.downloads ?? []).reduce((a, f) => a + f.bytes, 0))
        }
    }

    // ---- packages / uninstaller ----
    DCollapsibleSection {
        title: "Packages"
        width: tab.w
        Row {
            spacing: Theme.spacingXS
            Btn { text: "List installed"; onClicked: tab.ipc("uninstallList") }
        }
        Column {
            Layout.fillWidth: true
            Repeater {
                model: (tab.ts.installed ?? []).slice(0, 40)
                ActRow {
                    required property var modelData
                    label: modelData.kind + "  " + modelData.name
                    action: "Remove"
                    danger: true
                    onClicked: tab.ipc("uninstallScan", modelData.kind, modelData.name)
                }
            }
        }
        // leftovers review for the package being removed
        Column {
            visible: !!tab.ts.uninst
            Layout.fillWidth: true
            Head { text: tab.ts.uninst ? "Remove " + tab.ts.uninst.name + " - leftovers to trash:" : "" }
            Repeater {
                model: tab.ts.uninst ? tab.ts.uninst.leftovers : []
                SelRow {
                    required property var modelData
                    label: modelData.path
                    detail: tab.bytes(modelData.bytes)
                    checked: !!tab.sel["l:" + modelData.path]
                    onToggled: tab.toggleSel("l:" + modelData.path)
                }
            }
            Btn {
                text: "Review removal"
                danger: true
                onClicked: tab.ipc("uninstallRun", tab.ts.uninst.kind, tab.ts.uninst.name, Object.keys(tab.sel).filter(k => k.startsWith("l:")).map(k => k.slice(2)).join("\n"))
            }
        }
        Head { text: "Search / install" }
        DTextField {
            Layout.fillWidth: true
            placeholderText: "nix search nixpkgs..."
            text: tab.query
            onTextEdited: tab.query = text
            onAccepted: tab.ipc("pkgSearch", text)
        }
        Btn { text: "Search"; onClicked: tab.ipc("pkgSearch", tab.query) }
        Column {
            Layout.fillWidth: true
            Repeater {
                model: (tab.ts.results ?? []).slice(0, 20)
                ActRow {
                    required property var modelData
                    label: modelData.name + "  " + modelData.detail
                    action: "Install"
                    onClicked: tab.ipc("pkgInstall", modelData.kind, modelData.name)
                }
            }
        }
    }

    // ---- ports ----
    DCollapsibleSection {
        title: "Ports"
        width: tab.w
        Btn { text: "Refresh"; onClicked: tab.ipc("portsList") }
        Column {
            Layout.fillWidth: true
            Repeater {
                model: (tab.ts.ports ?? []).slice(0, 40)
                ActRow {
                    required property var modelData
                    label: modelData.proto + " :" + modelData.port + "  " + (modelData.proc || "-") + (modelData.pid ? " (" + modelData.pid + ")" : "")
                    action: modelData.pid ? "Kill" : ""
                    danger: true
                    onClicked: tab.ipc("portKill", modelData.pid, "false")
                }
            }
        }
    }
}
