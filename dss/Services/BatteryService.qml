pragma Singleton
import Quickshell
import Quickshell.Services.UPower

Singleton {
    readonly property bool batteryAvailable: UPower.displayDevice ? UPower.displayDevice.isLaptopBattery : false
    readonly property bool isPluggedIn: !UPower.onBattery
}
