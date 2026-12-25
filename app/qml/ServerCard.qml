import QtQuick
import com.skradle.app
import QtQuick.Controls
import QtQuick.Layouts

// One row of the server list card, 68 px. The whole row chooses the server (one action); the page draws the choice, because
// it slides between rows. Status is shown once, in one right-aligned column: the ping as a distance on a scale all rows
// share, a word only when the server does not answer.
AbstractButton {
    id: root
    required property string sid
    required property string name
    required property string address
    required property string kind        // official | saved | local
    required property bool selected
    // "" (not probed yet), "checking", "up" or "down"
    property string probeState: ""
    property int ping: 0
    property string players          // "166 players", for the official server
    // The card's corners the row touches.
    property bool first: false
    property bool last: false
    signal select
    signal edit
    signal remove
    signal info
    signal copyAddress

    hoverEnabled: true
    focusPolicy: Qt.StrongFocus
    padding: Theme.s2
    leftPadding: mirrored ? Theme.s3 : Theme.s5
    rightPadding: mirrored ? Theme.s5 : Theme.s3
    implicitHeight: Math.max(68, implicitContentHeight + topPadding + bottomPadding)
    readonly property bool editable: kind === "saved"
    // The hosted server that is not running cannot answer: say that instead of "unreachable".
    readonly property string live: kind === "local" && ServerHost.state !== "running" ? "stopped" : probeState
    // The ping when it answers; a word only for the states that need one.
    readonly property string statusText: live === "up" ? qsTr("%1 ms").arg(ping) : live === "down" ? qsTr("Unreachable") : live === "stopped" ? qsTr("Not running") : live === "checking" ? qsTr("Checking\u2026") : "\u2014"

    Accessible.role: Accessible.RadioButton
    Accessible.name: name + ", " + address + ", " + (players !== "" ? players + ", " : "") + (live === "up" ? qsTr("reachable, %1 milliseconds").arg(ping) : statusText)
    // Not `Accessible.checked`: the button resets that to its own `checked`.
    checkable: true
    autoExclusive: true
    checked: selected
    Accessible.onPressAction: root.select()
    Keys.onReturnPressed: root.select()
    // A button, not a MouseArea in the background: a control with click focus takes the press before it gets there.
    onClicked: {
        root.forceActiveFocus();
        root.select();
    }
    HoverHandler {
        cursorShape: Qt.PointingHandCursor
    }

    background: Rectangle {
        readonly property int corner: Theme.rMd - 1
        color: root.hovered && !root.selected ? Theme.stateHover : "transparent"
        topLeftRadius: root.first ? corner : 0
        topRightRadius: topLeftRadius
        bottomLeftRadius: root.last ? corner : 0
        bottomRightRadius: bottomLeftRadius
        Behavior on color {
            ColorAnimation {
                duration: Motion.fast
            }
        }
        Rectangle {
            visible: !root.first
            width: parent.width
            height: 1
            color: Theme.border
        }
        FocusRing {
            active: root.visualFocus
            grow: -2
            radius: Theme.rSm
        }
    }

    contentItem: RowLayout {
        spacing: Theme.s4

        // The empty choice circle; the page's ticked one slides over it.
        Rectangle {
            Layout.preferredWidth: 22
            Layout.preferredHeight: 22
            Layout.alignment: Qt.AlignVCenter
            radius: width / 2
            color: "transparent"
            border.width: 2
            border.color: Theme.fieldBorder
        }

        ColumnLayout {
            Layout.fillWidth: true
            Layout.preferredWidth: 0
            Layout.minimumWidth: 120
            spacing: Theme.s0
            RowLayout {
                spacing: Theme.gapInline
                Txt {
                    id: nameTxt
                    font.pixelSize: Theme.fsBody + 2
                    Layout.fillWidth: true
                    Layout.maximumWidth: nameMetrics.advanceWidth + 2
                    text: root.name
                    kind: "heading"
                    maximumLineCount: 1
                    wrapMode: Text.NoWrap
                    elide: Text.ElideRight
                    TextMetrics {
                        id: nameMetrics
                        font: nameTxt.font
                        text: root.name
                    }
                }
                Tag {
                    visible: root.kind === "local"
                    text: qsTr("This computer")
                }
            }
            Txt {
                id: addrTxt
                Layout.fillWidth: true
                text: root.address
                horizontalAlignment: Text.AlignLeft
                kind: "caption"
                mono: true
                numeric: true
                wrapMode: Text.NoWrap
                elide: Text.ElideMiddle
                HoverHandler {
                    id: addrHover
                }
                Tip {
                    text: root.address
                    wanted: addrHover.hovered && addrTxt.truncated
                }
            }
            Txt {
                Layout.fillWidth: true
                visible: root.kind === "local" && root.selected && root.live === "stopped"
                text: qsTr("Start your server before you launch.")
                kind: "caption"
                color: Theme.amber
                wrapMode: Text.NoWrap
                elide: Text.ElideRight
            }
        }

        Txt {
            visible: text !== ""
            text: root.players
            color: Theme.textSecondary
            numeric: true
            wrapMode: Text.NoWrap
            Accessible.ignored: true
        }
        Item {
            Layout.preferredWidth: root.width < 720 ? 168 : 232
            Layout.fillHeight: true
            Accessible.ignored: true
            PingLine {
                visible: root.live === "up"
                anchors.left: parent.left
                anchors.right: statusTxt.left
                anchors.rightMargin: Theme.s3
                anchors.verticalCenter: parent.verticalCenter
                ping: root.ping
            }
            Icon {
                visible: root.live === "down"
                anchors.right: statusTxt.left
                anchors.rightMargin: Theme.s2
                anchors.verticalCenter: parent.verticalCenter
                name: "warning"
                size: 16
                color: Theme.danger
            }
            Txt {
                id: statusTxt
                anchors.right: parent.right
                height: parent.height
                width: root.live === "up" ? Math.max(implicitWidth, 56) : implicitWidth
                text: root.statusText
                numeric: true
                color: root.live === "up" ? Theme.text : root.live === "down" ? Theme.danger : Theme.textSecondary
                wrapMode: Text.NoWrap
                horizontalAlignment: Text.AlignRight
            }
        }

        IconButton {
            id: moreBtn
            Layout.alignment: Qt.AlignVCenter
            glyph: "more"
            tip: qsTr("More actions for %1").arg(root.name)
            onClicked: root.openMenu()
        }
    }

    function closeMenu() {
        menu.close();
    }
    function openMenu() {
        menu.popup(moreBtn, moreBtn.width - menu.width, moreBtn.height + Theme.s1);
    }
    function focusAction() {
        moreBtn.forceActiveFocus();
    }
    readonly property Item moreButton: moreBtn

    SMenu {
        id: menu
        SMenuItem {
            text: qsTr("Server info")
            onTriggered: root.info()
        }
        SMenuItem {
            text: qsTr("Copy address")
            onTriggered: root.copyAddress()
        }
        SMenuItem {
            text: qsTr("Edit\u2026")
            visible: root.editable
            height: visible ? implicitHeight : 0
            onTriggered: root.edit()
        }
        SMenuSeparator {
            visible: root.editable
        }
        SMenuItem {
            danger: true
            text: qsTr("Delete\u2026")
            visible: root.editable
            height: visible ? implicitHeight : 0
            onTriggered: root.remove()
        }
    }
    TapHandler {
        acceptedButtons: Qt.RightButton
        onTapped: menu.popup()
    }
    Keys.onMenuPressed: root.openMenu()
}
