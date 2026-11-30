import QtQuick
import Quickshell
import Quickshell.Io

// DMS file browser stand-in: a zenity file/folder chooser. accepted(paths) gets plain absolute paths.
Scope {
    id: root
    property string startPath: Quickshell.env("HOME")
    property bool folderMode: false
    property bool multiple: false
    property var filters: []            // ["*.png", ...]
    property string browserTitle: folderMode ? "Choose a folder" : "Choose a file"
    readonly property bool visible: proc.running
    signal accepted(var paths)
    signal rejected

    function open() { if (!proc.running) proc.running = true }
    function close() { proc.running = false }

    Process {
        id: proc
        command: ["zenity", "--file-selection", "--title", root.browserTitle, "--filename", root.startPath.replace(/\/?$/, "/"),
            "--separator", "\n"]
            .concat(root.folderMode ? ["--directory"] : [])
            .concat(root.multiple ? ["--multiple"] : [])
            .concat(root.filters.length ? ["--file-filter", root.filters.join(" ")] : [])
        stdout: StdioCollector {
            onStreamFinished: {
                const paths = text.split("\n").filter(p => p);
                paths.length ? root.accepted(paths) : root.rejected();
            }
        }
    }
}
