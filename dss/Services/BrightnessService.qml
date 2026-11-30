pragma Singleton
import Quickshell

// ponytail: no backlight control under DSS here (desktop monitor); wire brightnessctl in if a laptop needs it.
Singleton {
    readonly property bool brightnessAvailable: false
    readonly property string currentDevice: ""
    function getDefaultDevice() { return "" }
    function getDeviceBrightness(dev) { return 0 }
    function setBrightness(v, dev) {}
}
