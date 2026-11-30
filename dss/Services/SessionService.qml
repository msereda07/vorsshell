pragma Singleton
import Quickshell

// ponytail: sessionLocked / preparingForSleep never fire here (clipboard auto-clear on lock); hook logind if needed.
Singleton {
    readonly property bool preparingForSleep: false
    signal sessionLocked
    function launchDesktopEntry(entry) { if (entry) entry.execute() }
}
