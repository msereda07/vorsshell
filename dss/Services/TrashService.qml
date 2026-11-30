pragma Singleton
import Quickshell

Singleton {
    function requestEmptyTrash() {
        Quickshell.execDetached(["sh", "-c", 'zenity --question --title "Empty trash" --text "Delete everything in the trash for good?" && gio trash --empty'])
    }
}
