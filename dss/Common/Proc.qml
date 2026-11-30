pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// DMS Proc stand-in: runCommand(id, argv, cb(stdout, exitCode), debounceMs, timeoutMs). A newer call with the
// same id replaces a pending (debounced) one; timeoutMs = noTimeout waits forever, default 10 s (exit code 124).
Singleton {
    id: root
    readonly property int noTimeout: -1
    readonly property string dmsBin: Quickshell.env("DMS_EXECUTABLE") || "dms"
    property var pending: ({})

    function runCommand(id, command, callback, debounceMs, timeoutMs) {
        const key = id || String(Math.random());
        let e = pending[key];
        if (!e) {
            e = pending[key] = { timer: timerComp.createObject(root) };
            e.timer.triggered.connect(() => launch(key));
        }
        e.command = command;
        e.callback = callback;
        e.timeout = typeof timeoutMs === "number" ? timeoutMs : 10000;
        e.timer.interval = typeof debounceMs === "number" && debounceMs >= 0 ? debounceMs : 50;
        e.timer.restart();
    }

    function release(id) {
        const e = pending[id];
        if (e) { e.timer.destroy(); delete pending[id]; }
    }

    function launch(key) {
        const e = pending[key];
        if (!e) return;
        const cb = e.callback;
        const proc = procComp.createObject(root, { command: e.command });
        const killer = timerComp.createObject(root, { interval: Math.max(1, e.timeout) });
        let code = -1, exited = false, outDone = false;
        function finish() {
            if (!exited || !outDone) return;
            killer.destroy();
            try { if (typeof cb === "function") cb(proc.stdout.text || "", code); }
            catch (err) { console.warn("Proc callback failed:", e.command, err); }
            proc.destroy();
        }
        proc.stdout.streamFinished.connect(() => { outDone = true; finish(); });
        proc.exited.connect(c => { if (!exited) { exited = true; code = c; finish(); } });
        killer.triggered.connect(() => { if (!exited) { exited = true; code = 124; outDone = true; proc.running = false; finish(); } });
        proc.running = true;
        if (e.timeout !== noTimeout) killer.start();
    }

    Component { id: timerComp; Timer { repeat: false } }
    Component { id: procComp; Process { stdout: StdioCollector {} } }
}
