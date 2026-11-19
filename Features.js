.pragma library
// Single feature catalog. status: "port" = implemented by us, "dms" = provided by DMS,
// "niri" = provided by niri config / niri actions, "na" = not applicable on Linux.
// requires: binaries; "a|b" means any of.

var PLUGIN_ID = "vorsShell"

var groups = [
    { id: "sound",     name: "Sound",     icon: "volume_up" },
    { id: "system",    name: "System",    icon: "monitor_heart" },
    { id: "windows",   name: "Windows",   icon: "select_window" },
    { id: "input",     name: "Input",     icon: "mouse" },
    { id: "utilities", name: "Utilities", icon: "construction" },
    { id: "tools",     name: "Tools",     icon: "handyman" },
    { id: "agents",    name: "Agents",    icon: "smart_toy" }
]

// Hub also lists the launcher and island groups (no popout tab / features daemon). `settings` overrides
// the default settings/<Group>Settings.qml page path.
var allGroups = groups.concat([
    { id: "launcher", name: "Launcher", icon: "search" },
    { id: "island", name: "Island", icon: "widgets", settings: "island/IslandSettings.qml" },
    { id: "shelf", name: "Shelf", icon: "inventory_2", settings: "shelf/ShelfSettings.qml" }
])

function f(id, group, name, description, icon, requires, status, note) {
    return { id: id, group: group, name: name, description: description, icon: icon,
             requires: requires || [], status: status || "port", note: note || "" }
}

var features = [
    // sound
    f("mixer", "sound", "Volume mixer", "Per-app volume 0-150%, mute, pinned favourites", "tune"),
    f("appOutput", "sound", "Per-app output", "Choose output device per stream, remembered per app", "speaker_group", ["pw-metadata"]),
    f("outputSwitcher", "sound", "Output switcher", "Switch default output, lower volume when headphones disconnect", "headphones", ["wpctl"]),
    f("micTools", "sound", "Microphone tools", "Preferred input, input level, mute toggle, muted indicator", "mic", ["wpctl"]),
    f("musicBlocker", "sound", "Music app blocker", "macOS Music.app auto-launch blocker", "music_off", [], "na", "macOS only"),
    // system
    f("monitor", "system", "System monitor", "CPU, GPU, memory, temps, battery, history graphs, top processes", "monitor_heart"),
    f("fanControl", "system", "Fan control (beta)", "Per-fan profiles, curves, calibration, failsafe (it87 + fanctl group; pkexec fallback)", "mode_fan", ["python3"]),
    f("barReadouts", "system", "Bar readouts", "Selected readings shown in the bar pill", "speed"),
    f("network", "system", "Network", "Live up/down, totals, IPs, speed test", "network_check"),
    f("alerts", "system", "Alerts", "Notify on sustained CPU, temp, memory pressure, low disk/battery", "notifications_active"),
    // windows
    f("appSwitcher", "windows", "App switcher", "Searchable window list with focus", "alt_route", ["niri"], "niri", "No live previews on niri"),
    f("windowLayout", "windows", "Window layout", "Width/maximize/center/floating snap actions via niri", "grid_view", ["niri"], "niri"),
    f("dockPreview", "windows", "Dock preview / clicks", "Covered by the DMS dock", "dock_to_bottom", [], "dms"),
    f("maximize", "windows", "Maximize", "maximize-column on niri", "fullscreen", ["niri"], "niri", "niri has no Spaces"),
    f("spaceOrder", "windows", "Fixed workspace order", "niri workspaces never reorder", "reorder", [], "na", "Native on niri"),
    f("quitOnClose", "windows", "Quit on close", "Quit app when its last window closes", "power_settings_new", ["niri"]),
    f("closeProtection", "windows", "Close protection", "Double-press or confirm before closing selected apps", "shield", ["niri"]),
    f("focusFollowsMouse", "windows", "Focus follows mouse", "Written to vorsshell.kdl", "ads_click", [], "niri"),
    // input (all via generated vorsshell.kdl)
    f("pointerAccel", "input", "Pointer acceleration", "Flat profile and speed", "mouse", [], "niri"),
    f("scrolling", "input", "Scrolling", "Scroll factor and method", "swap_vert", [], "niri"),
    f("scrollDirection", "input", "Scroll direction", "Natural scroll per mouse/touchpad", "swap_vertical_circle", [], "niri"),
    f("scrollSideways", "input", "Scroll sideways", "Scroll button held for horizontal scroll", "swap_horiz", [], "niri"),
    f("middleClick", "input", "Three-finger middle click", "clickfinger click method", "touch_app", [], "niri"),
    f("mouseButtons", "input", "Mouse button shortcuts", "MouseBack/Forward/Middle and wheel binds", "mouse", [], "niri"),
    f("keyboardShortcuts", "input", "Keyboard shortcuts", "Table of VorsShell IPC actions to niri binds", "keyboard", ["niri"]),
    f("snippets", "input", "Text snippets", "Trigger/text snippets with {clipboard} {date} {time} vars; insert via launcher or IPC", "text_snippet", [], "port", "No auto-expansion while typing on Wayland"),
    f("appsLeaveAlone", "input", "Apps to leave alone / click filter / debounce", "libinput handles these", "block", [], "na", "Not applicable"),
    f("superKey", "input", "Super key (Caps as hyper)", "xkb caps:hyper option toggle", "keyboard_command_key", [], "niri", "Tap action not available"),
    // utilities
    f("clipboard", "utilities", "Clipboard history", "DMS clipboard plus pinned favourites", "content_paste", [], "dms"),
    f("autoClear", "utilities", "Auto-clear clipboard", "Clear after N seconds and on lock/sleep", "content_paste_off", ["dms"]),
    f("pastePlain", "utilities", "Paste as plain text", "Re-copy clipboard as text/plain and paste", "text_fields", ["dms"]),
    f("cleanUrl", "utilities", "Clean URL", "Strip tracking params, manual or automatic", "link"),
    f("quickToggles", "utilities", "Quick toggles", "Dark mode, DND, lock, eject, empty trash, keep awake", "toggle_on", ["dms"]),
    f("quitApps", "utilities", "Quit apps", "Quit one / all / all but focused", "close", ["niri"]),
    f("radialMenu", "utilities", "Radial menu", "Overlay ring of configurable items at cursor", "radio_button_checked"),
    f("scratchpad", "utilities", "Scratchpad", "DMS Notepad", "sticky_note_2", [], "dms"),
    f("cleaningMode", "utilities", "Cleaning mode", "Black overlay with input lock", "cleaning_services"),
    f("keepAwake", "utilities", "Keep awake", "systemd-inhibit with timer and conditions", "coffee", ["systemd-inhibit"]),
    f("displays", "utilities", "Displays", "Brightness, software dimming, monitor volume", "brightness_6", [], "port", "DDC parts need ddcutil"),
    f("btOnSleep", "utilities", "Bluetooth off on sleep", "Power off Bluetooth on suspend, restore on wake", "bluetooth_disabled", ["bluetoothctl"]),
    // tools
    f("screenshot", "tools", "Screenshot", "Region/window/full/scroll via DMS; annotate with satty/swappy if present", "screenshot_region", ["dms"], "dms"),
    f("recording", "tools", "Screen recording", "wf-recorder or gpu-screen-recorder with audio toggles", "videocam", ["wf-recorder|gpu-screen-recorder"]),
    f("ocr", "tools", "OCR", "Select region and extract text", "document_scanner", ["tesseract"]),
    f("qr", "tools", "QR scanner", "Select region and decode QR", "qr_code_scanner", ["zbarimg"]),
    f("colorPicker", "tools", "Color picker", "dms color pick, HEX/RGB/HSL/QML formats", "colorize", ["dms"], "dms"),
    f("camera", "tools", "Camera preview", "Floating camera mirror", "photo_camera"),
    f("compressVideo", "tools", "Compress video", "ffmpeg CRF presets", "movie", ["ffmpeg"]),
    f("imageConvert", "tools", "Image convert/resize", "Batch convert and resize with magick", "image", ["magick"]),
    f("watermark", "tools", "Watermark", "Overlay watermark on images", "branding_watermark", ["magick"]),
    f("makeGif", "tools", "Make GIF", "ffmpeg palettegen GIF", "gif_box", ["ffmpeg"]),
    f("extractText", "tools", "Extract text", "OCR from image files", "text_snippet", ["tesseract"]),
    f("updates", "tools", "Updates", "DMS SystemUpdateService", "system_update", [], "dms"),
    f("cleaner", "tools", "Cleaner", "Cache sizes, journal vacuum, nix-collect-garbage, trash", "cleaning_bucket", ["nix"]),
    f("messagingDownloads", "tools", "Messaging downloads", "Trash old Telegram/Discord/WhatsApp downloads", "download_done", ["dms"]),
    f("uninstaller", "tools", "Uninstaller", "nix profile/flatpak removal plus leftovers review", "delete_sweep", ["nix"]),
    f("packageManager", "tools", "Package manager", "nix search/install/remove, flatpak when present", "package_2", ["nix"]),
    f("portManager", "tools", "Port manager", "List listening ports, kill process", "lan", ["ss"]),
    f("discInstaller", "tools", "Disk image installer", "macOS .dmg", "album", [], "na", "macOS only"),
    // agents
    f("usage", "agents", "Agent usage", "Tokens/cost for Claude Code, Codex, OpenCode, Copilot CLI", "query_stats", ["python3"]),
    f("limits", "agents", "Plan limits", "Plan-limit windows and reset times from logs", "hourglass_top", ["python3"]),
    f("liveSessions", "agents", "Live sessions", "Recently active agent sessions", "sensors", ["python3"]),
    f("longTaskNotify", "agents", "Long task finished", "Notify when a long session goes idle", "notifications", ["python3"]),
    // island (island/IslandBridge.qml, created by VorsDaemon)
    f("island", "island", "Dynamic Island", "VorsShell section, live agent status and task-finished announcements in the DMS island", "widgets"),
    // shelf (shelf/ShelfService.qml, created by VorsDaemon)
    f("shelf", "shelf", "Shelf", "Stash files, images, links and text; drop strip, island tab, piles, pins, drag out, share, ZIP", "inventory_2", ["python3"], "port",
      "Shake-to-open and Finder selection have no Wayland equivalent; the drop strip and IPC toggle replace them"),
    // launcher
    f("l.apps", "launcher", "Apps", "DMS app search", "apps", [], "dms"),
    f("l.windows", "launcher", "Windows", "niri windows", "select_window", ["niri"]),
    f("l.files", "launcher", "Files", "fd/find in $HOME", "folder_open", []),
    f("l.clipboard", "launcher", "Clipboard history", "Search clipboard entries", "content_paste", ["dms"]),
    f("l.snippets", "launcher", "Snippets", "Insert text snippets", "text_snippet"),
    f("l.math", "launcher", "Math", "Safe expression evaluator", "calculate"),
    f("l.units", "launcher", "Unit conversion", "Length, mass, temp, data, time, speed", "straighten"),
    f("l.emoji", "launcher", "Emoji", "Bundled emoji list", "mood"),
    f("l.dates", "launcher", "Dates", "Time zones, +3d offsets", "event"),
    f("l.scripts", "launcher", "Saved scripts", "User scripts", "terminal"),
    f("l.actions", "launcher", "Actions", "Quick toggles and all IPC actions", "bolt"),
    f("l.ports", "launcher", "Ports", "Listening ports", "lan", ["ss"]),
    f("l.quitApps", "launcher", "Quit apps", "Quit running apps", "close", ["niri"]),
    f("l.cleanUrl", "launcher", "Clean URL", "Clean URL in clipboard", "link"),
    f("l.appMenu", "launcher", "App menu commands", "macOS menu bar search", "menu", [], "na", "No Wayland equivalent")
]

function byGroup(group) {
    return features.filter(x => x.group === group)
}

function get(id) {
    return features.find(x => x.id === id) || null
}

// Names of missing binaries for feature f; bins is the {name: bool} map from global var "bins".
function missing(feat, bins) {
    if (!bins) return []
    return feat.requires.filter(r => !r.split("|").some(b => bins[b] === true))
}

// Explicit user flag wins; otherwise enabled when binaries are available (or still unknown).
function isEnabled(pluginService, id, bins) {
    const feat = get(id)
    if (!feat || feat.status === "na") return false
    const v = pluginService ? pluginService.loadPluginData(PLUGIN_ID, "feature." + id, undefined) : undefined
    if (v !== undefined && v !== null) return v === true
    return missing(feat, bins).length === 0
}

// Tabs/daemons are shown when at least one non-"na" feature of the group is enabled.
function groupActive(pluginService, group, bins) {
    // The shelf has its own settings group but lives in the Utilities tab.
    return byGroup(group).some(x => isEnabled(pluginService, x.id, bins)) || (group === "utilities" && isEnabled(pluginService, "shelf", bins))
}

// All binary names referenced anywhere (for the startup `which` check).
function allBinaries() {
    const s = {}
    features.forEach(x => x.requires.forEach(r => r.split("|").forEach(b => { s[b] = true })))
    return Object.keys(s)
}

// Group ids in user order (setting ui.tabOrder, array of ids); unknown/missing ids are appended.
function orderedGroups(order) {
    const ids = groups.map(g => g.id)
    const out = (Array.isArray(order) ? order : []).filter(i => ids.indexOf(i) >= 0)
    ids.forEach(i => { if (out.indexOf(i) < 0) out.push(i) })
    return out.map(i => groups.find(g => g.id === i))
}

function cap(s) { return s.charAt(0).toUpperCase() + s.slice(1) }
