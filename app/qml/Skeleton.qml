import QtQuick
import com.skradle.app

// A quiet placeholder block for content that is on its way; the opacity breathes, and stands still under reduced motion.
Rectangle {
    id: root
    implicitHeight: Theme.s4
    radius: Theme.rXs
    color: Theme.raised
    opacity: 0.7

    SequentialAnimation on opacity {
        running: !Motion.reduce && root.visible
        loops: Animation.Infinite
        NumberAnimation {
            to: 1
            duration: Motion.pulse / 2
            easing.type: Easing.InOutSine
        }
        NumberAnimation {
            to: 0.5
            duration: Motion.pulse / 2
            easing.type: Easing.InOutSine
        }
    }
}
