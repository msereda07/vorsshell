import QtQuick
import qs.Common
import qs.DCommon.Widgets
import qs.Modules.Plugins

// System settings page (keys prefixed "system.").
Column {
    width: parent ? parent.width : 400
    spacing: Theme.spacingM

    ToggleSetting { settingKey: "system.readoutBars"; label: "Usage bars in bar readouts"; description: "Append a small block bar to CPU/MEM/GPU readouts. Pick readouts in the System tab or via `dms ipc call vors-system toggleReadout cpu`." }

    ToggleSetting { settingKey: "system.alert.cpu"; label: "Alert: sustained CPU"; description: "Notify when CPU stays above the threshold for 12 s" }
    SliderSetting { settingKey: "system.alert.cpuPct"; label: "CPU threshold"; defaultValue: 90; minimum: 50; maximum: 100; unit: "%" }
    ToggleSetting { settingKey: "system.alert.temp"; label: "Alert: CPU temperature"; description: "Sustained for 12 s" }
    SliderSetting { settingKey: "system.alert.tempC"; label: "Temperature threshold"; defaultValue: 90; minimum: 70; maximum: 105; unit: " °C" }
    ToggleSetting { settingKey: "system.alert.mem"; label: "Alert: memory pressure"; description: "Kernel PSI 'some' avg10 >= 30% for 12 s" }
    ToggleSetting { settingKey: "system.alert.disk"; label: "Alert: low disk space"; description: "Volumes of 10 GB or more" }
    SliderSetting { settingKey: "system.alert.diskPct"; label: "Free space threshold"; defaultValue: 10; minimum: 5; maximum: 30; unit: "%" }
    ToggleSetting { settingKey: "system.alert.battery"; label: "Alert: low battery"; description: "While discharging" }
    SliderSetting { settingKey: "system.alert.batteryPct"; label: "Battery threshold"; defaultValue: 15; minimum: 5; maximum: 50; unit: "%" }
    SliderSetting { settingKey: "system.alert.cooldown"; label: "Alert cooldown"; description: "Minimum time between repeats of the same alert"; defaultValue: 15; minimum: 1; maximum: 120; unit: " min" }

    StyledText {
        width: parent.width
        wrapMode: Text.WordWrap
        font.pixelSize: Theme.fontSizeSmall
        color: Theme.surfaceVariantText
        text: "Fan control: profiles, per-fan modes, curves and calibration live in the System tab. The helper writes PWM as you when the pwm files are writable (group fanctl + udev rule, see README); otherwise it can run through pkexec."
    }
    SliderSetting { settingKey: "system.fan.critCpu"; label: "Fan failsafe: CPU / board limit"; description: "Above this (CPU Tctl or any curve source) every controlled fan goes to 100%"; defaultValue: 85; minimum: 70; maximum: 100; unit: " °C" }
    SliderSetting { settingKey: "system.fan.critGpu"; label: "Fan failsafe: GPU limit"; description: "GPU temperature from nvidia-smi"; defaultValue: 90; minimum: 70; maximum: 100; unit: " °C" }
    ToggleSetting { settingKey: "system.fan.allowPkexec"; label: "Fan control: pkexec fallback"; description: "When the pwm files are not writable for your user, run the helper as root through pkexec (asks for your password)"; defaultValue: true }
}
