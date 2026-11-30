import QtQuick
import QtQuick.Controls

Flickable {
    boundsBehavior: Flickable.StopAtBounds
    ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }
}
