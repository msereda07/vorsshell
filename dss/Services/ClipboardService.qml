pragma Singleton
import Quickshell
import Quickshell.Io

// Pinned clipboard entries = DSS's pins (rice-clip, ~/.config/rice/clipboard.json). Entries are {id, preview}.
Singleton {
    id: root
    readonly property string riceClip: Quickshell.env("HOME") + "/.local/bin/rice-clip"
    property int refCount: 0
    property var pinnedEntries: []

    function refresh() { pins.reload() }
    function getEntryPreview(e) { return e ? String(e.preview || "") : "" }
    function copyEntry(e) { Quickshell.execDetached(["wl-copy", "--", getEntryPreview(e)]) }
    function pinEntry(e) { if (e && e.id !== undefined) Quickshell.execDetached([riceClip, "pin", String(e.id)]) }
    function unpinEntry(e) { Quickshell.execDetached([riceClip, "unpin", getEntryPreview(e)]) }
    function sendPasteKeystroke() { Quickshell.execDetached(["dms", "cl", "send-paste"]) }

    FileView {
        id: pins
        path: Quickshell.env("HOME") + "/.config/rice/clipboard.json"
        printErrors: false   // absent until something is pinned
        watchChanges: true
        onFileChanged: reload()
        onLoaded: {
            try { root.pinnedEntries = (JSON.parse(text()).pins || []).map(t => ({ id: t, preview: t })) } catch (e) {}
        }
    }
}
