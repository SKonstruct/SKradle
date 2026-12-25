import QtQuick
import com.skradle.app

// The launch card's backdrop: waves of the six colours of the event's picture (core::palette), each over the same area,
// travelling right to left. Another event's colours flow in one by one. Needs shaders (the software renderer shows
// nothing). Moves only while `running`; still under reduced motion. The owner lays the card colour over it.
Item {
    id: root
    property var colors: []
    property bool running: true
    property int topRadius: Theme.rLg
    property int bottomRadius: Theme.rLg
    readonly property bool wanted: GraphicsInfo.api !== GraphicsInfo.Software && colors.length === 6
    visible: opacity > 0.01
    opacity: wanted ? 1 : 0
    Accessible.ignored: true
    Behavior on opacity {
        NumberAnimation {
            duration: Motion.wave
        }
    }
    // An event without a picture has no colours: the last ones stay while the backdrop fades out.
    onColorsChanged: take()
    Component.onCompleted: take()
    function take() {
        if (colors.length !== 6)
            return;
        // Coming back from nothing: no flow from colours nobody sees.
        flow.enabled = visible;
        for (let i = 0; i < 6; i++)
            waves["c" + i] = colors[i];
    }
    QtObject {
        id: flow
        property bool enabled: false
    }
    ShaderEffect {
        id: waves
        anchors.fill: parent
        visible: GraphicsInfo.api !== GraphicsInfo.Software
        fragmentShader: "qrc:/qt/qml/com/skradle/app/shaders/eventwave.frag.qsb"
        property real phase: 0
        property real brightest: Theme.waveBrightest
        property real topRadius: root.topRadius
        property real bottomRadius: root.bottomRadius
        property size size: Qt.size(width, height)
        property color c0
        property color c1
        property color c2
        property color c3
        property color c4
        property color c5
        Behavior on c0 {
            enabled: flow.enabled
            Flow {}
        }
        Behavior on c1 {
            enabled: flow.enabled
            Flow {}
        }
        Behavior on c2 {
            enabled: flow.enabled
            Flow {}
        }
        Behavior on c3 {
            enabled: flow.enabled
            Flow {}
        }
        Behavior on c4 {
            enabled: flow.enabled
            Flow {}
        }
        Behavior on c5 {
            enabled: flow.enabled
            Flow {}
        }
        NumberAnimation on phase {
            id: travel
            from: 0
            to: 1
            duration: Motion.waveRound
            loops: Animation.Infinite
            running: root.visible && !Motion.reduce
        }
        // Paused (keeping its place) whenever the page is hidden or the window is not the active one.
        Binding {
            target: travel
            property: "paused"
            value: !root.running
            when: travel.running
        }
    }
    component Flow: ColorAnimation {
        duration: Motion.wave
        easing.type: Easing.InOutSine
    }
}
