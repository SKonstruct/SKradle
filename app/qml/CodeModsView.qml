import QtQuick
import com.skradle.app
import QtQuick.Layouts

// The code mods on the Mods page: those that are here with their switches, then those that can be downloaded. The page
// owns the questions; this only shows and asks.
ColumnLayout {
    id: root
    property var mods: []               // items of ModsModel with `runs_code`
    property var offered: []            // entries of the index that are not here
    property bool usable: true
    signal toggled(string file, bool on)
    signal downloadRequested(var ids)
    signal settingsRequested(var item)
    signal removeRequested(string file)
    signal retry

    readonly property string state_: ModsModel.codeState
    readonly property bool working: state_ === "syncing"
    readonly property bool looking: state_ === "checking"
    readonly property var running: mods.filter(m => m.enabled)
    readonly property var commands: running.length === 0 ? [] : [
        {
            command: "/mods",
            does: qsTr("The switches and settings of your mods, and the graphics settings"),
            mod: ""
        }
    ].concat(...running.map(m => m.commands.map(c => ({
                        command: c.command,
                        does: c.does,
                        mod: m.name
                    }))))
    spacing: Theme.s4

    Txt {
        Layout.fillWidth: true
        Layout.maximumWidth: Theme.readMeasure
        paragraph: true
        color: Theme.textSecondary
        text: qsTr("Small extras that run inside the game and keep working when it updates. Each one stays off until you switch it on, and a change counts from the next time the game starts. In the game, /mods switches them at once.").replace("/mods", "/\u2060mods")
    }
    Banner {
        visible: root.state_ === "error"
        kind: "warn"
        text: ModsModel.codeMessage
        actionText: qsTr("Try again")
        onAction: root.retry()
    }

    Item {
        Layout.fillWidth: true
        visible: root.mods.length > 0
        implicitHeight: here.implicitHeight
        Accessible.role: Accessible.List
        Accessible.name: qsTr("Your code mods")
        Card {
            anchors.fill: parent
        }
        Column {
            id: here
            width: parent.width
            Repeater {
                model: root.mods
                delegate: CodeModRow {
                    required property var modelData
                    required property int index
                    width: here.width
                    item: modelData
                    first: index === 0
                    usable: root.usable && !root.working
                    onToggled: on => root.toggled(modelData.file, on)
                    onSettingsRequested: root.settingsRequested(modelData)
                    onRemoveRequested: root.removeRequested(modelData.file)
                }
            }
        }
    }

    ColumnLayout {
        Layout.fillWidth: true
        Layout.topMargin: Theme.s2
        visible: root.commands.length > 0
        spacing: 2
        Txt {
            text: qsTr("Commands")
            kind: "heading"
            Accessible.role: Accessible.Heading
            Accessible.name: text
        }
        Txt {
            Layout.fillWidth: true
            text: qsTr("Type them in the game\u2019s chat. The list follows the mods that are on.")
            kind: "caption"
            color: Theme.textSecondary
        }
    }
    Item {
        Layout.fillWidth: true
        visible: root.commands.length > 0
        implicitHeight: list.implicitHeight + 2 * Theme.s3
        Accessible.role: Accessible.List
        Accessible.name: qsTr("Commands")
        Card {
            anchors.fill: parent
        }
        GridLayout {
            id: list
            x: Theme.s5
            y: Theme.s3
            width: parent.width - 2 * Theme.s5
            columns: 3
            columnSpacing: Theme.s5
            rowSpacing: Theme.s2
            Repeater {
                model: root.commands
                delegate: Txt {
                    required property var modelData
                    required property int index
                    Layout.row: index
                    Layout.column: 0
                    Layout.alignment: Qt.AlignTop
                    text: modelData.command
                    textFormat: Text.PlainText
                    mono: true
                    wrapMode: Text.NoWrap
                    Accessible.role: Accessible.ListItem
                    Accessible.name: [text, modelData.does, modelData.mod].filter(t => t.length > 0).join(", ")
                }
            }
            Repeater {
                model: root.commands
                delegate: Txt {
                    required property var modelData
                    required property int index
                    Layout.row: index
                    Layout.column: 1
                    Layout.fillWidth: true
                    Layout.preferredWidth: 0
                    text: modelData.does
                    textFormat: Text.PlainText
                    color: Theme.textSecondary
                    Accessible.name: text
                }
            }
            Repeater {
                model: root.commands
                delegate: Txt {
                    required property var modelData
                    required property int index
                    Layout.row: index
                    Layout.column: 2
                    Layout.alignment: Qt.AlignTop | Qt.AlignRight
                    text: modelData.mod
                    visible: text.length > 0
                    textFormat: Text.PlainText
                    kind: "caption"
                    color: Theme.textSecondary
                    wrapMode: Text.NoWrap
                    Accessible.name: text
                }
            }
        }
    }

    RowLayout {
        Layout.fillWidth: true
        Layout.topMargin: root.mods.length > 0 ? Theme.s2 : 0
        visible: root.offered.length > 0 && root.state_ !== "error"
        spacing: Theme.s3
        Txt {
            Layout.fillWidth: true
            text: qsTr("Available")
            kind: "heading"
            Accessible.role: Accessible.Heading
            Accessible.name: text
        }
        SButton {
            variant: "primary"
            glyph: "download"
            text: root.working ? qsTr("Downloading\u2026") : qsTr("Download all")
            busy: root.working
            enabled: root.usable && !root.working
            onClicked: root.downloadRequested(root.offered.map(m => m.id))
        }
    }
    Item {
        Layout.fillWidth: true
        visible: root.offered.length > 0 && root.state_ !== "error"
        implicitHeight: more.implicitHeight
        Accessible.role: Accessible.List
        Accessible.name: qsTr("Code mods to download")
        Card {
            anchors.fill: parent
        }
        Column {
            id: more
            width: parent.width
            Repeater {
                model: root.offered
                delegate: CodeModRow {
                    required property var modelData
                    required property int index
                    width: more.width
                    item: modelData
                    offered: true
                    first: index === 0
                    usable: root.usable && !root.working
                    onDownloadRequested: root.downloadRequested([modelData.id])
                }
            }
        }
    }

    EmptyState {
        visible: root.mods.length === 0 && root.offered.length === 0 && root.state_ !== "error"
        glyph: "mods"
        title: root.looking || root.working ? qsTr("Looking for code mods\u2026") : qsTr("No code mods")
        text: root.looking || root.working ? "" : qsTr("There are none to download right now.")
        actionText: root.looking || root.working || !root.usable ? "" : qsTr("Look again")
        onAction: root.retry()
    }
}
