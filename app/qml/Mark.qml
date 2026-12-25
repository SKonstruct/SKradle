import QtQuick
import com.skradle.app
import QtQuick.VectorImage

// The logo in its four pieces, drawn at `glyphHeight` (scale the item for another size). `gaps` moves them apart, top to
// bottom, in logo units (the logo is 1105 high). `winding` turns them one after another about the upright axis, like a
// key being wound; when it stops, a turning piece finishes its turn.
Item {
    id: root
    property real glyphHeight: 190
    property var gaps: [0, 0, 0, 0]
    property bool winding: false
    height: glyphHeight
    width: glyphHeight * 798 / 1105

    Repeater {
        model: ["cap", "bar", "thread", "tip"]
        Item {
            id: piece
            required property int index
            required property string modelData
            property real angle: 0
            width: root.width
            height: root.height
            y: root.gaps[index] * root.glyphHeight / 1105
            Behavior on y {
                SequentialAnimation {
                    PauseAnimation {
                        duration: piece.index * Motion.stagger
                    }
                    NumberAnimation {
                        duration: Motion.morph
                        easing.type: Easing.BezierSpline
                        easing.bezierCurve: Motion.decel
                    }
                }
            }
            transform: Scale {
                origin.x: piece.width / 2
                xScale: Math.cos(piece.angle * Math.PI / 180)
            }
            SequentialAnimation {
                running: root.winding && root.visible && !Motion.reduce
                loops: Animation.Infinite
                alwaysRunToEnd: true
                PauseAnimation {
                    duration: piece.index * Motion.windStagger
                }
                NumberAnimation {
                    target: piece
                    property: "angle"
                    from: 0
                    to: 360
                    duration: Motion.windTurn
                }
                PauseAnimation {
                    duration: Motion.wind - Motion.windTurn - piece.index * Motion.windStagger
                }
            }
            VectorImage {
                anchors.fill: parent
                source: "qrc:/qt/qml/com/skradle/app/brand/logo-" + piece.modelData + ".svg"
                fillMode: VectorImage.PreserveAspectFit
                preferredRendererType: VectorImage.CurveRenderer
                Accessible.ignored: true
            }
        }
    }
}
