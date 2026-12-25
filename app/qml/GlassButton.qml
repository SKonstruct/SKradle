import QtQuick
import com.skradle.app
import QtQuick.Controls
import QtQuick.Effects

// An icon button on a picture: a plate of frosted glass that blurs what moves behind it. `behind` is the item with the
// picture; it must not contain the button. Without shaders the plate is plain. Always set `tip`.
AbstractButton {
    id: root
    property string glyph
    property string tip
    property Item behind
    property int radius: Theme.rSm
    readonly property bool canBlur: GraphicsInfo.api !== GraphicsInfo.Software
    readonly property int reach: Theme.s8       // how far around the button the blur takes its colours from
    implicitWidth: Theme.hMd
    implicitHeight: Theme.hMd
    hoverEnabled: true
    focusPolicy: Qt.StrongFocus
    Accessible.name: tip
    Accessible.role: Accessible.Button
    scale: down ? 0.92 : 1
    Behavior on scale {
        NumberAnimation {
            duration: Motion.instant
            easing.type: Easing.OutQuad
        }
    }
    HoverHandler {
        cursorShape: Qt.PointingHandCursor
    }

    background: Item {
        ShaderEffectSource {
            id: patch
            x: -root.reach
            y: -root.reach
            width: root.width + 2 * root.reach
            height: root.height + 2 * root.reach
            visible: false
            sourceItem: root.canBlur ? root.behind : null
            // Read again whenever the button moves in the card (its size changes with the window).
            sourceRect: {
                const p = root.behind && root.width > 0 && root.x + root.y + root.behind.width > 0 ? root.mapToItem(root.behind, 0, 0) : Qt.point(0, 0);
                return Qt.rect(p.x - root.reach, p.y - root.reach, width, height);
            }
        }
        Item {
            id: shape
            anchors.fill: patch
            visible: false
            layer.enabled: root.canBlur
            Rectangle {
                x: root.reach
                y: root.reach
                width: root.width
                height: root.height
                radius: root.radius
                color: "black"
            }
        }
        MultiEffect {
            anchors.fill: patch
            visible: root.canBlur
            source: patch
            autoPaddingEnabled: false
            blurEnabled: true
            blur: 1
            blurMax: 32
            maskEnabled: true
            maskSource: shape
        }
        Rectangle {
            anchors.fill: parent
            radius: root.radius
            color: Theme.raised
            opacity: !root.canBlur ? 1 : root.hovered || root.down ? Theme.glassHover : Theme.glass
            Behavior on opacity {
                NumberAnimation {
                    duration: Motion.fast
                }
            }
        }
        Rectangle {
            anchors.fill: parent
            radius: root.radius
            color: "transparent"
            border.width: 1
            border.color: Theme.borderStrong
        }
    }
    contentItem: Item {
        Icon {
            anchors.centerIn: parent
            name: root.glyph
            size: 18
            color: Theme.text
        }
    }
    FocusRing {}
    Tip {
        text: root.tip
        wanted: root.hovered && root.tip.length > 0
    }
}
