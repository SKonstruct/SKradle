import QtQuick
import com.skradle.app

// Fades `target` in once, `order` steps after the first block, when `when` turns true. Does nothing under reduced motion.
QtObject {
    id: root
    required property Item target
    property int order: 0
    property bool when: false
    property bool played: false

    readonly property Animation fade: SequentialAnimation {
        PauseAnimation {
            duration: root.order * Motion.stagger
        }
        NumberAnimation {
            target: root.target
            property: "opacity"
            from: 0
            to: 1
            duration: Motion.slow
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Motion.decel
        }
    }

    Component.onCompleted: if (!Motion.reduce && !when)
        target.opacity = 0
    onWhenChanged: {
        if (!when || played)
            return;
        played = true;
        if (!Motion.reduce)
            fade.start();
        else
            target.opacity = 1;
    }
}
