import QtQuick
import com.skradle.app

// A ping as a distance: a line with a dot, on one fixed scale (0 to `full` ms) so rows can be compared.
Item {
    id: root
    property int ping: 0
    property int full: 200
    implicitHeight: 10
    readonly property bool rtl: LayoutMirroring.enabled
    property real part: Math.max(0, Math.min(1, ping / full))
    Behavior on part {
        NumberAnimation {
            duration: Motion.slow
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Motion.standard
        }
    }
    Rectangle {
        anchors.verticalCenter: parent.verticalCenter
        width: parent.width
        height: 2
        radius: 1
        color: Theme.rail
    }
    Rectangle {
        anchors.verticalCenter: parent.verticalCenter
        anchors.left: parent.left
        width: dot.travel + dot.width / 2
        height: 2
        radius: 1
        color: Theme.ok
    }
    Rectangle {
        id: dot
        readonly property real travel: (root.width - width) * root.part
        x: root.rtl ? root.width - width - travel : travel
        width: 10
        height: 10
        radius: 5
        color: Theme.ok
    }
}
