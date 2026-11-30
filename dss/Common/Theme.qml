pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// DMS Theme stand-in: DarkShadow's colors (~/.config/rice/palette.json, live) and fonts (fonts.json).
Singleton {
    id: root
    readonly property string rice: Quickshell.env("HOME") + "/.config/rice/"
    property var pal: ({})
    property var fonts: ({})
    function c(key, fallback) { return pal[key] || fallback }

    readonly property color surface: c("surface", "#121318")
    readonly property color surfaceContainer: c("surface_container", "#1e1f25")
    readonly property color surfaceContainerHigh: c("surface_high", "#292a2f")
    readonly property color surfaceContainerHighest: c("surface_highest", "#33343a")
    readonly property color surfaceVariant: c("surface_high", "#292a2f")
    readonly property color surfaceText: c("on_surface", "#e3e2e9")
    readonly property color surfaceVariantText: c("on_surface_variant", "#c5c6d0")
    readonly property color outline: c("outline", "#8f909a")
    readonly property color outlineVariant: c("outline_variant", "#45464f")
    readonly property color primary: c("primary", "#b2c5ff")
    readonly property color onPrimary: c("on_primary", "#182e60")
    readonly property color primaryText: onPrimary
    readonly property color primaryContainer: c("primary_container", "#314578")
    readonly property color onPrimaryContainer: c("on_primary_container", "#dae2ff")
    readonly property color secondaryContainer: c("secondary_container", "#404659")
    readonly property color tertiary: c("tertiary", "#e1bbdc")
    readonly property color error: c("error", "#ffb4ab")
    readonly property color warning: "#ffb870"
    readonly property color ccTileActiveBg: primary
    readonly property color ccTileActiveText: onPrimary
    readonly property color widgetTextColor: surfaceText
    readonly property color widgetIconColor: surfaceText
    readonly property bool isLight: surface.hslLightness > 0.5

    readonly property string fontFamily: fonts.main || "sans-serif"
    readonly property int fontSizeXSmall: 10
    readonly property int fontSizeSmall: 12
    readonly property int fontSizeMedium: 14
    readonly property int fontSizeLarge: 16
    readonly property int fontWeightMedium: Font.Medium
    readonly property int spacingXS: 4
    readonly property int spacingS: 8
    readonly property int spacingM: 12
    readonly property int spacingL: 16
    readonly property int cornerRadiusS: 8
    readonly property int cornerRadius: 12
    readonly property int cornerRadiusL: 16
    readonly property int iconSizeSmall: 16
    readonly property int iconSize: 24
    readonly property int buttonHeightXS: 32
    readonly property int buttonHeightS: 36

    function withAlpha(col, a) { return Qt.rgba(col.r, col.g, col.b, a) }

    FileView {
        path: root.rice + "palette.json"
        watchChanges: true
        onFileChanged: reload()
        onLoaded: { try { root.pal = JSON.parse(text()) } catch (e) {} }
    }
    FileView {
        path: root.rice + "fonts.json"
        watchChanges: true
        onFileChanged: reload()
        onLoaded: { try { root.fonts = JSON.parse(text()) } catch (e) {} }
    }
}
