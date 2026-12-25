import QtQuick
import com.skradle.app
import QtQuick.Controls

// A quiet fact that is also the way to change it: an icon and a few words, 28 high, brighter under the pointer.
AbstractButton {
    id: root
    property string glyph
    implicitHeight: Theme.hSm
    implicitWidth: row.implicitWidth
    hoverEnabled: true
    focusPolicy: Qt.StrongFocus
    property int radius: Theme.rXs
    Accessible.name: text
    readonly property color ink: hovered || down || visualFocus ? Theme.text : Theme.textOnArt
    contentItem: Item {
        Row {
            id: row
            height: parent.height
            spacing: Theme.s1
            Icon {
                anchors.verticalCenter: parent.verticalCenter
                name: root.glyph
                size: 16
                color: root.ink
            }
            Txt {
                height: parent.height
                width: Math.min(implicitWidth, 220)
                text: root.text
                color: root.ink
                wrapMode: Text.NoWrap
                elide: Text.ElideRight
            }
        }
    }
    HoverHandler {
        cursorShape: Qt.PointingHandCursor
    }
    FocusRing {}
}
