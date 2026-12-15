import QtQuick
import com.skradle.app
import QtQuick.Controls

// A jump tab of the Settings page: the current section has bold text; the underline is one item the Settings page slides between the tabs.
AbstractButton {
    id: root
    property bool current: false
    property int radius: Theme.rSm
    hoverEnabled: true
    activeFocusOnTab: true
    focusPolicy: Qt.StrongFocus
    implicitHeight: Theme.hSm
    implicitWidth: label.implicitWidth + 2 * Theme.s3
    Accessible.name: text
    Accessible.role: Accessible.PageTab
    Accessible.selected: current
    scale: down ? 0.96 : 1
    Behavior on scale {
        NumberAnimation {
            duration: Motion.instant
        }
    }

    background: Rectangle {
        radius: root.radius
        color: root.hovered ? Theme.stateHover : "transparent"
        Behavior on color {
            ColorAnimation {
                duration: Motion.fast
            }
        }
    }
    contentItem: Item {
        Txt {
            id: label
            anchors.fill: parent
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            text: root.text
            kind: "caption"
            wrapMode: Text.NoWrap
            font.weight: root.current ? Font.DemiBold : Font.Medium
            color: root.current ? Theme.text : Theme.textSecondary
        }
    }
    FocusRing {}
}
