import QtQuick
import com.skradle.app
import QtQuick.Layouts

Item {
    id: page
    property bool showHost: false
    // For the self-test: what the web interface panel ended up showing.
    readonly property string hostMode: panel.mode
    readonly property string hostTitle: panel.pageTitle
    readonly property int pageProgress: panel.pageProgress
    function openAdd() {
        dlg.openAdd(scaffold);
    }
    function closeAll() {
        page.showHost = false;
        dlg.close();
        infoDlg.close();
        deleteDlg.close();
        strip.closeDialogs();
        for (let i = 0; i < cards.count; ++i)
            cards.itemAt(i).closeMenu();
    }
    // Screenshots only: a named state of the page.
    function shot(name) {
        closeAll();
        strip.manage = false;
        scaffold.scroller.contentY = 0;
        switch (name) {
        case "add":
            dlg.openAdd(scaffold);
            break;
        case "add-errors":
            dlg.openDemo(scaffold);
            break;
        case "edit":
            dlg.openEdit("a", scaffold);
            break;
        case "info":
            infoDlg.show(rows.get(1), scaffold);
            break;
        case "delete":
            deleteDlg.sid = "c";
            deleteDlg.name = rows.get(3).name;
            deleteDlg.openFrom(scaffold);
            break;
        case "install":
            ServerHost.force("notinstalled");
            toEnd();
            strip.demo("install");
            break;
        case "backup":
            ServerHost.force("stopped");
            toEnd();
            strip.demo("backup");
            break;
        case "console":
            ServerHost.force("running");
            toEnd();
            strip.demo("console");
            break;
        case "selected-menu":
            {
                const it = cards.itemAt(1);
                if (it)
                    it.openMenu();
                break;
            }
        case "manage":
            ServerHost.force("running");
            toEnd();
            strip.manage = true;
            break;
        default:
            ServerHost.force(name);
            toEnd();
            strip.manage = false;
        }
    }
    function openMenu() {
        const it = cards.itemAt(0);
        if (it)
            it.openMenu();
    }
    function toEnd() {
        const f = scaffold.scroller;
        Qt.callLater(() => f.contentY = Math.max(0, f.contentHeight - f.height));
    }
    readonly property bool active: visible && !!Window.window && Window.window.visible && !showHost

    // The probe results, by server id: {state: "checking" | "up" | "down", ms}.
    readonly property var probes: {
        try {
            return JSON.parse(ServerBook.probes);
        } catch (e) {
            return ({});
        }
    }
    readonly property bool officialDown: probes["official"] !== undefined && probes["official"].state === "down"

    ClipboardHelper {
        id: clip
    }

    // The rows, kept in step with the stored list by id: a changed probe never touches this model, and a changed
    // list only changes the rows that differ, so an open menu or a focused button stays where it is.
    ListModel {
        id: rows
    }
    function syncRows() {
        let list = [];
        try {
            list = JSON.parse(ServerBook.entries);
        } catch (e) {
            list = [];
        }
        for (let i = rows.count - 1; i >= 0; --i)
            if (!list.some(e => e.id === rows.get(i).sid))
                rows.remove(i);
        for (let i = 0; i < list.length; ++i) {
            const e = list[i];
            const item = {
                sid: e.id,
                name: e.name,
                host: e.host,
                port: e.port,
                address: e.address,
                kind: e.kind,
                selected: e.selected,
                publicKey: e.publicKey,
                getdownUrl: e.getdownUrl,
                contentUrl: e.contentUrl
            };
            let at = -1;
            for (let j = i; j < rows.count; ++j)
                if (rows.get(j).sid === e.id) {
                    at = j;
                    break;
                }
            if (at < 0) {
                rows.insert(i, item);
                continue;
            }
            if (at !== i)
                rows.move(at, i, 1);
            for (const k in item)
                if (rows.get(i)[k] !== item[k])
                    rows.setProperty(i, k, item[k]);
        }
        chosen = cards.itemAt(list.findIndex(e => e.selected));
    }
    // The chosen row, which the highlight and the tick follow. They slide from row to row, but not to the first one.
    property Item chosen: null
    property bool settled: false
    Component.onCompleted: syncRows()
    Connections {
        target: ServerBook
        function onEntriesChanged() {
            page.syncRows();
        }
    }
    // The hosted server registers itself in the list when it has a key: read the list again then.
    property int seenRevision: 0
    Connections {
        target: ServerHost
        function onStatusChanged() {
            let r = 0;
            try {
                r = JSON.parse(ServerHost.status).revision;
            } catch (e) {
                r = 0;
            }
            if (r !== page.seenRevision) {
                page.seenRevision = r;
                ServerBook.reload();
                ServerBook.probeAll();
            }
        }
    }

    // Probe while the page is showing, and again when the player asks; never in the background.
    Timer {
        interval: 15000
        repeat: true
        running: page.active
        triggeredOnStart: true
        onTriggered: ServerBook.probeAll()
    }
    onActiveChanged: if (active) {
        ServerBook.reload();
        PlayerStats.refresh();
    }

    function toastError() {
        if (ServerBook.error !== "")
            Data.toast(qsTr("The list could not be saved. Check that the settings folder is writable."), "error");
    }
    Connections {
        target: ServerBook
        function onErrorChanged() {
            page.toastError();
        }
    }

    PageScaffold {
        id: scaffold
        anchors.fill: parent
        visible: !page.showHost
        title: qsTr("Servers")
        subtitle: qsTr("Choose the server the game connects to when you launch it.")
        gap: Theme.s4
        actions: [
            SButton {
                text: qsTr("Check again")
                glyph: "refresh"
                variant: "ghost"
                onClicked: ServerBook.probeAll()
                Accessible.name: qsTr("Check which servers can be reached again")
            },
            SButton {
                id: addBtn
                text: qsTr("Add server")
                glyph: "plus"
                onClicked: dlg.openAdd(addBtn)
            }
        ]

        Banner {
            visible: page.officialDown
            kind: "warn"
            text: qsTr("The official server can't be reached. Check your internet connection. Servers on your own network may still work.")
            actionText: qsTr("Check again")
            onAction: ServerBook.probeAll()
        }

        Card {
            id: listCard
            Layout.fillWidth: true
            implicitHeight: cardCol.implicitHeight
            Accessible.role: Accessible.List
            Accessible.name: qsTr("Play on")

            // The highlight's corners follow the card's while it is at the first or the last row.
            Rectangle {
                id: highlight
                readonly property int corner: Theme.rMd - 1
                visible: page.chosen !== null
                x: 1
                y: page.chosen ? page.chosen.y : 0
                width: parent.width - 2
                height: page.chosen ? page.chosen.height : 0
                color: Theme.raised
                topLeftRadius: Math.max(0, corner - y)
                topRightRadius: topLeftRadius
                bottomLeftRadius: Math.max(0, corner - (listCard.height - y - height))
                bottomRightRadius: bottomLeftRadius
                Behavior on y {
                    enabled: page.settled
                    NumberAnimation {
                        duration: Motion.slow
                        easing.type: Easing.BezierSpline
                        easing.bezierCurve: Motion.standard
                    }
                }
                Rectangle {
                    anchors.left: parent.left
                    y: Theme.s3
                    width: 3
                    height: parent.height - 2 * Theme.s3
                    radius: Theme.rXs / 2
                    color: Theme.accent
                }
            }

            Column {
                id: cardCol
                width: parent.width
                onPositioningComplete: if (width > 0 && !page.settled)
                    Qt.callLater(() => page.settled = true)
                add: Transition {
                    NumberAnimation {
                        property: "opacity"
                        from: 0
                        to: 1
                        duration: Motion.slow
                    }
                }
                move: Transition {
                    NumberAnimation {
                        property: "y"
                        duration: Motion.slow
                        easing.type: Easing.BezierSpline
                        easing.bezierCurve: Motion.standard
                    }
                }
                Repeater {
                    id: cards
                    model: rows
                    ServerCard {
                        id: card
                        required property int index
                        width: cardCol.width
                        first: index === 0
                        last: index === rows.count - 1
                        players: kind === "official" && PlayerStats.known ? qsTr("%1 players").arg(PlayerStats.count) : ""
                        probeState: page.probes[sid] ? page.probes[sid].state : ""
                        ping: page.probes[sid] ? page.probes[sid].ms : 0
                        onSelect: {
                            ServerBook.select(sid);
                            Data.toast(qsTr("%1 will be used when you launch").arg(name));
                        }
                        onEdit: dlg.openEdit(sid, card.moreButton)
                        onRemove: {
                            deleteDlg.sid = sid;
                            deleteDlg.name = name;
                            deleteDlg.openFrom(card.moreButton);
                        }
                        onInfo: infoDlg.show(rows.get(index), card.moreButton)
                        onCopyAddress: {
                            clip.copy(address);
                            Data.toast(qsTr("Address copied"));
                        }
                    }
                }
            }

            Rectangle {
                visible: page.chosen !== null
                anchors.left: parent.left
                anchors.leftMargin: Theme.s5
                y: highlight.y + (highlight.height - height) / 2
                width: 22
                height: 22
                radius: 11
                color: Theme.accent
                Icon {
                    anchors.centerIn: parent
                    name: "check"
                    size: 14
                    stroke: 2.6
                    color: Theme.accentText
                }
            }
        }
        Txt {
            Layout.fillWidth: true
            Layout.topMargin: -Theme.s1
            kind: "caption"
            text: qsTr("The line shows distance: the shorter it is, the faster the game answers. All servers share one scale, 0 to 200 ms.")
        }

        // The hosting summary comes after the list: choosing where to play is the first job.
        ServerControlStrip {
            id: strip
            Layout.fillWidth: true
            onOpenWebUi: page.showHost = true
        }
    }

    MyServerPanel {
        id: panel
        anchors.fill: parent
        visible: page.showHost
        onBack: page.showHost = false
    }

    AddServerDialog {
        id: dlg
        fallback: scaffold
        onSaved: ServerBook.probeAll()
    }
    ServerInfoDialog {
        id: infoDlg
        fallback: scaffold
    }
    ConfirmDialog {
        id: deleteDlg
        property string sid: ""
        property string name: ""
        fallback: scaffold
        title: qsTr("Delete this server?")
        message: qsTr("\u201C%1\u201D is removed from your list. If it is the selected server, the game will use Official again.").arg(name)
        confirmText: qsTr("Delete")
        danger: true
        onConfirmed: {
            ServerBook.remove(sid);
            Data.toast(qsTr("Server deleted"));
        }
    }
}
