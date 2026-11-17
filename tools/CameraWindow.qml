import QtQuick
import Quickshell
import QtMultimedia

// Mirror-style camera preview. Loaded only if QtMultimedia is importable (daemon checks component status).
FloatingWindow {
    id: win
    title: "VorsShell Camera"
    color: "black"
    visible: true
    implicitWidth: 480
    implicitHeight: 360
    onVisibleChanged: if (!visible) destroy()

    MediaDevices { id: devs }
    CaptureSession {
        camera: Camera { id: cam; active: win.visible; cameraDevice: devs.defaultVideoInput }
        videoOutput: out
    }
    VideoOutput {
        id: out
        anchors.fill: parent
        fillMode: VideoOutput.PreserveAspectFit
        transform: Scale { origin.x: out.width / 2; xScale: -1 }   // mirror
    }
    Text {
        anchors.centerIn: parent
        visible: devs.videoInputs.length === 0
        color: "white"
        text: "No camera found"
    }
}
