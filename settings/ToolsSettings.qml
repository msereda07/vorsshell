import QtQuick
import qs.Common
import qs.DCommon.Widgets
import qs.Modules.Plugins

// Tools settings (keys "tools.*"). Read by features/ToolsDaemon.qml.
Column {
    width: parent ? parent.width : 400
    spacing: Theme.spacingM

    StyledText { text: "Recording"; font.weight: Font.Medium; color: Theme.surfaceText }
    SelectionSetting { settingKey: "tools.recBackend"; label: "Recorder"; description: "auto = wf-recorder, else gpu-screen-recorder"; options: ["auto", "wf-recorder", "gpu-screen-recorder"]; defaultValue: "auto" }
    SelectionSetting { settingKey: "tools.recMode"; label: "Default area (IPC recordToggle)"; options: ["full", "region"]; defaultValue: "full" }
    ToggleSetting { settingKey: "tools.recMic"; label: "Record microphone"; defaultValue: false }
    ToggleSetting { settingKey: "tools.recSys"; label: "Record system audio"; description: "wf-recorder records one source only; system audio wins over mic"; defaultValue: false }
    StringSetting { settingKey: "tools.recDir"; label: "Recordings folder"; placeholder: "~/Videos/Recordings (absolute path)" }

    StyledText { text: "Capture"; font.weight: Font.Medium; color: Theme.surfaceText }
    SelectionSetting { settingKey: "tools.colorFormat"; label: "Color picker format"; options: ["hex", "rgb", "hsl", "qml"]; defaultValue: "hex" }
    SelectionSetting { settingKey: "tools.annotator"; label: "Annotation tool"; description: "Empty = first of satty, swappy found"; options: ["", "satty", "swappy"]; defaultValue: "" }

    StyledText { text: "Media"; font.weight: Font.Medium; color: Theme.surfaceText }
    SelectionSetting { settingKey: "tools.videoPreset"; label: "Video compression preset"; description: "high = CRF 23, balanced = CRF 28, small = CRF 32 and max 720p"; options: ["high", "balanced", "small"]; defaultValue: "balanced" }
    SelectionSetting { settingKey: "tools.imgFormat"; label: "Image convert format"; options: ["png", "jpg", "webp"]; defaultValue: "png" }
    SliderSetting { settingKey: "tools.imgMaxWidth"; label: "Image max width (0 = keep)"; defaultValue: 0; minimum: 0; maximum: 4000; unit: "px" }
    StringSetting { settingKey: "tools.watermark"; label: "Watermark"; description: "Text, or an absolute path to an image to overlay"; placeholder: "(c) me" }
    SliderSetting { settingKey: "tools.gifFps"; label: "GIF frame rate"; defaultValue: 12; minimum: 1; maximum: 30 }
    SliderSetting { settingKey: "tools.gifWidth"; label: "GIF width"; defaultValue: 480; minimum: 64; maximum: 1920; unit: "px" }

    StyledText { text: "Cleaner (scheduled, unattended - only moves to trash)"; font.weight: Font.Medium; color: Theme.surfaceText }
    SelectionSetting { settingKey: "tools.cleanSchedule"; label: "Run"; options: ["off", "daily", "weekly"]; defaultValue: "off" }
    StringSetting { settingKey: "tools.cleanApps"; label: "Cache folders to trash"; description: "Comma-separated names under ~/.cache, e.g. pip, pnpm"; placeholder: "pip, pnpm" }
    ToggleSetting { settingKey: "tools.dlAuto"; label: "Also trash old messaging downloads"; defaultValue: false }
    SliderSetting { settingKey: "tools.dlDays"; label: "Messaging downloads older than"; defaultValue: 30; minimum: 1; maximum: 365; unit: " days" }
    StringSetting { settingKey: "tools.dlDir"; label: "Downloads folder"; placeholder: "~/Downloads (absolute path)" }
}
