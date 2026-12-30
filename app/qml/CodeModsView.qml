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
    spacing: Theme.s4

    Txt {
        Layout.fillWidth: true
        Layout.maximumWidth: Theme.readMeasure
        paragraph: true
        color: Theme.textSecondary
        text: qsTr("Small extras that run inside the game and keep working when it updates. Each one stays off until you switch it on, and a change counts from the next time the game starts. In the game, /mods switches them at once.")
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
