import QtQuick
import QtQuick.Effects
import com.skradle.app

// A small rounded picture (a mod's, an event's), or a quiet neutral tile with the name's first letter when there is none
// or the file cannot be shown. `source` is a file URL from the core's checked cache, or "". The owner sizes it. `dimmed`
// takes the colour out: something that is switched off.
Item {
    id: root
    property url source
    property bool dimmed: false
    // With no picture, its first letter or digit marks the tile instead of one shared glyph.
    property string name: ""
    readonly property string initial: {
        const c = name.trim().charAt(0);
        // A letter has two cases; digits are allowed too. Anything else (a symbol, an emoji) keeps the glyph.
        return c !== "" && (c.toUpperCase() !== c.toLowerCase() || (c >= "0" && c <= "9")) ? c.toUpperCase() : "";
    }
    property int radius: Theme.rSm
    implicitWidth: Theme.hLg
    implicitHeight: Theme.hLg
    opacity: dimmed ? 0.55 : 1
    Behavior on opacity {
        NumberAnimation {
            duration: Motion.base
        }
    }

    readonly property bool shown: pic.status === Image.Ready
    // Rounded corners and grey need a shader; the software renderer has none, so the picture is drawn square there.
    readonly property bool canMask: GraphicsInfo.api !== GraphicsInfo.Software

    // The placeholder, and the backdrop of a picture.
    Rectangle {
        anchors.fill: parent
        radius: root.radius
        color: Theme.raised
    }
    Txt {
        visible: !root.shown && root.initial !== ""
        anchors.fill: parent
        horizontalAlignment: Text.AlignHCenter
        text: root.initial
        kind: "heading"
        font.family: Theme.titleFamily
        font.weight: Font.Medium
        wrapMode: Text.NoWrap
        color: Theme.textSecondary
    }
    Icon {
        visible: !root.shown && root.initial === ""
        anchors.centerIn: parent
        name: "mods"
        size: 24
        color: Theme.textTertiary
    }
    Image {
        id: pic
        anchors.fill: parent
        source: root.source
        visible: root.shown
        opacity: root.canMask || !root.shown ? 0 : 1   // masked: the effect below draws it
        Behavior on opacity {
            NumberAnimation {
                duration: Motion.base
            }
        }
        asynchronous: true
        cache: true
        smooth: true
        mipmap: true
        fillMode: Image.PreserveAspectCrop
        // A 0 size decodes at full resolution before the first layout.
        sourceSize: Qt.size(Math.max(64, root.width * 2), Math.max(64, root.height * 2))
    }
    Item {
        id: mask
        anchors.fill: parent
        visible: false
        layer.enabled: root.canMask
        Rectangle {
            anchors.fill: parent
            radius: root.radius
            color: "black"
        }
    }
    // The shader is only created where the renderer has shaders.
    Loader {
        anchors.fill: parent
        active: root.canMask && root.shown
        opacity: active ? 1 : 0
        Behavior on opacity {
            NumberAnimation {
                duration: Motion.base
            }
        }
        sourceComponent: MultiEffect {
            source: pic
            maskEnabled: true
            maskSource: mask
            saturation: root.dimmed ? -1 : 0
            Behavior on saturation {
                NumberAnimation {
                    duration: Motion.base
                }
            }
        }
    }
}
