pragma Singleton
import Quickshell

// NixOS: updates come from the flake, not a package manager helper.
Singleton {
    readonly property int updateCount: 0
    readonly property bool isChecking: false
    readonly property bool helperAvailable: false
    function checkForUpdates() {}
    function addRef(who) {}
    function removeRef(who) {}
}
