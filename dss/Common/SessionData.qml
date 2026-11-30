pragma Singleton
import Quickshell
import Quickshell.Io

// Light mode follows DSS's palette; DND is DSS's (~/.config/rice/cc.json, written by rice-cc).
Singleton {
    id: root
    readonly property bool isLightMode: Theme.isLight
    property bool doNotDisturb: false
    FileView {
        path: Quickshell.env("HOME") + "/.config/rice/cc.json"
        watchChanges: true
        onFileChanged: reload()
        onLoaded: { try { root.doNotDisturb = JSON.parse(text()).dnd === true } catch (e) {} }
    }
}
