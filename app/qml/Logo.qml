import QtQuick
import com.skradle.app

// App mark: the shared pink glyph on a tile that follows the theme (the black gradient, white in light mode), proportioned like
// assets/brand/icon-1024.png (glyph = 70% of tile height, centred); `tile: false` draws the glyph alone at the full
// height. Pure vector, crisp at any scale.
Item {
    id: root
    property real size: 40
    property bool tile: true
    width: size
    height: size
    Accessible.role: Accessible.Graphic
    Accessible.name: "SKradle"

    Rectangle {
        visible: root.tile
        anchors.fill: parent
        radius: root.size * 0.225
        gradient: Gradient {
            GradientStop {
                position: 0
                color: Theme.logoGround
            }
            GradientStop {
                position: 1
                color: Theme.dark ? Theme.logoGroundBottom : Theme.logoGround
            }
        }
        border.width: Math.max(1, root.size / 40)
        border.color: Theme.dark ? Qt.rgba(1, 1, 1, 0.14) : Qt.rgba(0, 0, 0, 0.10)
    }
    Glyph {
        anchors.centerIn: parent
        glyphHeight: root.tile ? root.size * 0.70 : root.size
    }
}
