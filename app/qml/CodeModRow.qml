import QtQuick
import com.skradle.app
import QtQuick.Controls
import QtQuick.Layouts

// One code mod, a row of the Code mods view: what it does and one control at the right. A mod that is here has its switch
// (and its settings, and a way to remove it); one that is only offered has a download button.
Control {
    id: root
    required property var item
    property bool first: false
    property bool offered: false
    property bool usable: true
    signal toggled(bool on)
    signal downloadRequested
    signal settingsRequested
    signal removeRequested

    readonly property string problem: !offered && item.last_problem.length > 0 ? qsTr("Did not run last time") : ""
    readonly property string rights: ModsText.rightsLine(item.uses)
    readonly property bool lit: offered || item.enabled
    implicitHeight: Math.max(60, contentItem.implicitHeight + topPadding + bottomPadding)
    leftPadding: Theme.s5
    rightPadding: Theme.s4
    topPadding: Theme.s3
    bottomPadding: Theme.s3
    hoverEnabled: true
    Accessible.role: Accessible.ListItem
    Accessible.name: item.name + (offered ? "" : ", " + (item.enabled ? qsTr("enabled") : qsTr("disabled"))) + (problem.length > 0 ? ", " + problem : "")
    Accessible.description: [item.description, rights].filter(t => t.length > 0).join(" ")

    background: Item {
        Rectangle {
            visible: !root.first
            width: parent.width
            height: 1
            color: Theme.border
        }
    }

    contentItem: RowLayout {
        spacing: Theme.s4
        ModImage {
            Layout.alignment: Qt.AlignVCenter
            source: root.offered ? "" : root.item.image
            name: root.item.name
            dimmed: !root.lit
            Accessible.ignored: true
        }
        ColumnLayout {
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignVCenter
            spacing: 2
            opacity: root.lit ? 1 : 0.72
            Behavior on opacity {
                NumberAnimation {
                    duration: Motion.base
                }
            }
            RowLayout {
                Layout.fillWidth: true
                spacing: Theme.s2
                Txt {
                    text: root.item.name
                    font.weight: Font.DemiBold
                    wrapMode: Text.NoWrap
                }
                Txt {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 0
                    text: "v" + root.item.version + (root.item.author.length > 0 ? " " + qsTr("by %1").arg(root.item.author) : "")
                    horizontalAlignment: Text.AlignLeft
                    kind: "caption"
                    wrapMode: Text.NoWrap
                    elide: Text.ElideRight
                }
            }
            Txt {
                Layout.fillWidth: true
                visible: text.length > 0
                text: root.item.description
                kind: "caption"
                color: Theme.textSecondary
                maximumLineCount: 2
                elide: Text.ElideRight
            }
            RowLayout {
                Layout.fillWidth: true
                visible: root.problem.length > 0
                spacing: Theme.s1
                Icon {
                    name: "warning"
                    size: 14
                    color: Theme.amberText
                }
                Txt {
                    Layout.fillWidth: true
                    text: root.problem
                    kind: "caption"
                    color: Theme.amberText
                    HoverHandler {
                        id: whyHover
                    }
                    Tip {
                        text: root.offered ? "" : root.item.last_problem
                        wanted: whyHover.hovered
                    }
                }
            }
        }
        IconButton {
            Layout.alignment: Qt.AlignVCenter
            visible: !root.offered && root.item.settings.length > 0
            enabled: root.usable
            glyph: "gear"
            tip: qsTr("Settings of %1").arg(root.item.name)
            onClicked: root.settingsRequested()
        }
        IconButton {
            Layout.alignment: Qt.AlignVCenter
            visible: !root.offered
            enabled: root.usable
            glyph: "trash"
            tip: qsTr("Remove %1").arg(root.item.name)
            onClicked: root.removeRequested()
        }
        SSwitch {
            Layout.alignment: Qt.AlignVCenter
            visible: !root.offered
            enabled: root.usable
            checked: !root.offered && root.item.enabled
            onToggled: {
                root.toggled(checked);
                // The page may ask first: show what is true until the player has answered.
                checked = Qt.binding(() => !root.offered && root.item.enabled);
            }
            Accessible.name: qsTr("Enable %1").arg(root.item.name)
        }
        SButton {
            Layout.alignment: Qt.AlignVCenter
            visible: root.offered
            enabled: root.usable
            glyph: "download"
            text: qsTr("Download")
            Accessible.name: qsTr("Download %1").arg(root.item.name)
            onClicked: root.downloadRequested()
        }
    }
}
