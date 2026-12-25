import QtQuick
import com.skradle.app

// The picture of the event on stage, melting away towards the text. A new `source` arrives with a wave once it is loaded:
// from the right for the next event (`forward`), from the left for an earlier one, the other way round in right-to-left
// layouts. No picture ("") arrives the same way and leaves the backdrop. A change during a change lets the running one
// finish quickly first. Without shaders the pictures cross-fade; reduced motion changes them at once.
Item {
    id: root
    property string source
    property bool forward: true
    property bool rtl: false
    property int topRadius: Theme.rLg
    property int bottomRadius: 0
    property color ground: Theme.card
    readonly property bool canShade: GraphicsInfo.api !== GraphicsInfo.Software
    readonly property bool still: Motion.reduce || AppEnv.shotDir !== ""
    property real stillAt: 1        // screenshots: how far a change has come
    onStillAtChanged: if (still)
        progress = stillAt
    Accessible.ignored: true

    property Picture front: one       // shown, or arriving
    property Picture back: two        // leaving, or loading the next one
    property bool loading: false
    property real progress: 1
    property real way: 1

    onSourceChanged: change()
    Component.onCompleted: change()
    function change() {
        if (source === front.wanted) {
            loading = false;
        } else if (wave.running) {
            run(Motion.base);
        } else {
            back.wanted = source;
            loading = true;
            arrive();
        }
    }
    function arrive() {
        if (!loading || back.status === Image.Loading)
            return;
        loading = false;
        const next = back;
        back = front;
        front = next;
        way = forward !== rtl ? 1 : -1;
        progress = 0;
        if (still)
            progress = stillAt;
        else
            run(Motion.wave);
    }
    function run(ms) {
        wave.stop();
        wave.from = progress;
        wave.duration = ms;
        wave.start();
    }
    NumberAnimation {
        id: wave
        target: root
        property: "progress"
        to: 1
        easing.type: from > 0 ? Easing.OutQuad : Easing.InOutSine
        onFinished: root.change()
    }
    component Picture: Image {
        // The address as given: reading it back from `source` can spell it differently (a space in the path).
        property string wanted
        source: wanted
        width: root.width
        height: root.height
        visible: !root.canShade
        asynchronous: true
        smooth: true
        mipmap: true
        fillMode: Image.PreserveAspectCrop
        sourceSize.height: Theme.hStage * 2
        opacity: status !== Image.Ready ? 0 : this === root.front ? root.progress : 1 - root.progress
        onStatusChanged: root.arrive()
    }
    Picture {
        id: one
    }
    Picture {
        id: two
    }
    ShaderEffect {
        anchors.fill: parent
        visible: root.canShade
        fragmentShader: "qrc:/qt/qml/com/skradle/app/shaders/eventart.frag.qsb"
        property var oldPicture: root.back
        property var newPicture: root.front
        property real progress: root.progress
        property real way: root.way
        property real hasOld: root.back.status === Image.Ready ? 1 : 0
        property real hasNew: root.front.status === Image.Ready ? 1 : 0
        property real oldRatio: root.back.implicitWidth / Math.max(1, root.back.implicitHeight)
        property real newRatio: root.front.implicitWidth / Math.max(1, root.front.implicitHeight)
        property real textSide: root.rtl ? 1 : 0
        property real topRadius: root.topRadius
        property real bottomRadius: root.bottomRadius
        property size size: Qt.size(width, height)
    }
    // No shaders: the card colour fades over the picture instead.
    Rectangle {
        visible: !root.canShade
        anchors.left: parent.left
        width: parent.width * 0.38
        height: parent.height
        gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop {
                position: root.rtl ? 1 : 0
                color: root.ground
            }
            GradientStop {
                position: root.rtl ? 0 : 1
                color: Qt.rgba(root.ground.r, root.ground.g, root.ground.b, 0)
            }
        }
    }
}
