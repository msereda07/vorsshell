pragma Singleton
import Quickshell

Singleton {
    function showInfo(msg, detail) { Quickshell.execDetached(["notify-send", "-a", "VorsShell", "--", String(msg), String(detail || "")]) }
    function showError(msg, detail) { Quickshell.execDetached(["notify-send", "-a", "VorsShell", "-u", "critical", "--", String(msg), String(detail || "")]) }
}
