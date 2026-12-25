import QtQuick
import com.skradle.app
import QtQuick.Controls
import QtQuick.Layouts

// The events under the launch card's stage, one button each, equally wide: a small picture, the title and the time left.
// The 2 px accent bar on the top edge glides to the chosen one and fills while its time runs, when the events take turns.
// More events than fit scroll sideways.
Item {
    id: root
    property var events: []
    property int currentIndex: 0
    property bool compact: false
    property bool loading: false
    property var timeText: ev => ""
    property int radius: Theme.rLg
    property real elapsed: 1        // how much of the chosen event's time is over
    readonly property bool held: over.hovered || keyboard
    property bool keyboard: false   // keyboard focus is on one of the events
    signal picked(int index)
    implicitHeight: Theme.s16
    Accessible.role: Accessible.Grouping
    Accessible.name: qsTr("Live events")

    readonly property int count: events.length
    readonly property real itemWidth: Math.max(compact ? 144 : 196, width / Math.max(1, count))
    readonly property bool rtl: LayoutMirroring.enabled
    function show(i) {
        const x = rtl ? flick.contentWidth - (i + 1) * itemWidth : i * itemWidth;
        glide.to = Math.max(0, Math.min(Math.max(x + itemWidth - flick.width, flick.contentX), x));
        glide.restart();
    }
    onCurrentIndexChanged: show(currentIndex)
    HoverHandler {
        id: over
    }
    NumberAnimation {
        id: glide
        target: flick
        property: "contentX"
        duration: Motion.slow
        easing.type: Easing.BezierSpline
        easing.bezierCurve: Motion.standard
    }

    Row {
        anchors.verticalCenter: parent.verticalCenter
        anchors.left: parent.left
        anchors.leftMargin: Theme.s4
        visible: root.loading
        spacing: Theme.s10
        Accessible.ignored: true
        Repeater {
            model: 3
            Skeleton {
                width: 160
                height: Theme.s8
            }
        }
    }

    Flickable {
        id: flick
        anchors.fill: parent
        visible: !root.loading
        contentWidth: root.itemWidth * root.count
        contentHeight: height
        clip: contentWidth > width + 1
        interactive: clip
        flickableDirection: Flickable.HorizontalFlick
        boundsBehavior: Flickable.StopAtBounds
        ScrollBar.horizontal: SScrollBar {}
        Row {
            Repeater {
                model: root.events
                AbstractButton {
                    id: item
                    required property int index
                    required property var modelData
                    readonly property string when: root.timeText(modelData)
                    readonly property int edge: root.radius - 1
                    width: root.itemWidth
                    height: root.height
                    hoverEnabled: true
                    focusPolicy: Qt.StrongFocus
                    checkable: true
                    autoExclusive: true
                    checked: root.currentIndex === index
                    Accessible.role: Accessible.RadioButton
                    Accessible.name: when !== "" ? modelData.title + ", " + when : modelData.title
                    Accessible.description: modelData.description
                    onClicked: root.picked(index)
                    onActiveFocusChanged: if (activeFocus)
                        root.show(index)
                    onVisualFocusChanged: root.keyboard = visualFocus
                    Component.onDestruction: if (visualFocus)
                        root.keyboard = false
                    readonly property int lead: root.compact ? Theme.s3 : Theme.s4
                    leftPadding: root.rtl ? Theme.s2 : lead
                    rightPadding: root.rtl ? lead : Theme.s2
                    background: Rectangle {
                        color: item.down ? Theme.statePress : item.hovered ? Theme.stateHover : "transparent"
                        bottomLeftRadius: (root.rtl ? item.index === root.count - 1 : item.index === 0) ? item.edge : 0
                        bottomRightRadius: (root.rtl ? item.index === 0 : item.index === root.count - 1) ? item.edge : 0
                        Behavior on color {
                            ColorAnimation {
                                duration: Motion.fast
                            }
                        }
                    }
                    contentItem: RowLayout {
                        spacing: Theme.s3
                        ModImage {
                            visible: !root.compact
                            Layout.preferredWidth: 58
                            Layout.preferredHeight: Theme.s10
                            radius: Theme.rXs
                            source: item.modelData.image
                            name: item.modelData.title
                            Accessible.ignored: true
                        }
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 0
                            Txt {
                                Layout.fillWidth: true
                                text: item.modelData.title
                                horizontalAlignment: Text.AlignLeft
                                font.weight: Font.DemiBold
                                wrapMode: Text.NoWrap
                                elide: Text.ElideRight
                            }
                            Txt {
                                Layout.fillWidth: true
                                text: item.when !== "" ? item.when : qsTr("No end date")
                                kind: "caption"
                                numeric: true
                                wrapMode: Text.NoWrap
                                elide: Text.ElideRight
                            }
                        }
                    }
                    FocusRing {
                        grow: -Theme.s1
                        radius: Theme.rSm
                    }
                    Tip {
                        text: item.modelData.description
                        wanted: item.hovered
                    }
                }
            }
        }
        Rectangle {
            visible: root.count > 1
            x: (root.rtl ? root.count - 1 - root.currentIndex : root.currentIndex) * root.itemWidth
            y: 0
            width: root.itemWidth
            height: 2
            color: "transparent"
            // Always there, so the chosen event shows even when its time has only begun.
            Rectangle {
                anchors.fill: parent
                color: Theme.accent
                opacity: 0.4
            }
            Rectangle {
                anchors.left: parent.left
                width: parent.width * root.elapsed
                height: parent.height
                color: Theme.accent
            }
            Behavior on x {
                NumberAnimation {
                    duration: Motion.slow
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: Motion.standard
                }
            }
        }
    }
}
