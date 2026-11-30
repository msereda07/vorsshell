pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// The slice of DMS NiriService VorsShell reads, kept from `niri msg --json event-stream`.
Singleton {
    id: root
    property var windows: []
    property var allWorkspaces: []
    property var outputs: ({})
    property string currentOutput: ""
    property var lastFocusedWindowId: null

    function focusWindow(id) { Quickshell.execDetached(["niri", "msg", "action", "focus-window", "--id", String(id)]) }

    function setFocus(id) {
        windows = windows.map(w => Object.assign({}, w, { is_focused: w.id === id }));
        if (id !== null && id !== undefined) lastFocusedWindowId = id;
    }
    function syncOutput() {
        const ws = allWorkspaces.find(w => w.is_focused);
        if (ws && ws.output) currentOutput = ws.output;
    }
    function handle(ev) {
        if (ev.WindowsChanged) {
            windows = ev.WindowsChanged.windows;
            const f = windows.find(w => w.is_focused);
            if (f) lastFocusedWindowId = f.id;
        } else if (ev.WindowOpenedOrChanged) {
            const n = ev.WindowOpenedOrChanged.window;
            const rest = windows.filter(w => w.id !== n.id).map(w => n.is_focused ? Object.assign({}, w, { is_focused: false }) : w);
            windows = rest.concat([n]);
            if (n.is_focused) lastFocusedWindowId = n.id;
        } else if (ev.WindowClosed) {
            windows = windows.filter(w => w.id !== ev.WindowClosed.id);
        } else if (ev.WindowFocusChanged) {
            setFocus(ev.WindowFocusChanged.id);
        } else if (ev.WorkspacesChanged) {
            allWorkspaces = ev.WorkspacesChanged.workspaces;
            syncOutput();
            outs.running = true;
        } else if (ev.WorkspaceActivated) {
            const a = allWorkspaces.find(w => w.id === ev.WorkspaceActivated.id);
            allWorkspaces = allWorkspaces.map(w => Object.assign({}, w, {
                is_focused: ev.WorkspaceActivated.focused ? w.id === a?.id : w.is_focused,
                is_active: a && w.output === a.output ? w.id === a.id : w.is_active
            }));
            syncOutput();
        }
    }

    Process {
        id: stream
        running: true
        command: ["niri", "msg", "--json", "event-stream"]
        stdout: SplitParser { onRead: line => { try { root.handle(JSON.parse(line)) } catch (e) {} } }
        onExited: retry.start()
    }
    Timer { id: retry; interval: 2000; onTriggered: stream.running = true }
    Process {
        id: outs
        command: ["niri", "msg", "--json", "outputs"]
        stdout: StdioCollector { onStreamFinished: { try { root.outputs = JSON.parse(text) } catch (e) {} } }
    }
}
