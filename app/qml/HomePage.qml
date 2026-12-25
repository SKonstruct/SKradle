import QtQuick
import com.skradle.app
import QtQuick.Controls
import QtQuick.Layouts

PageScaffold {
    id: page
    // No page title: the hero below is the headline of Home.
    title: ""
    // Everything fits the default window: the cards share the height the launch card leaves.
    fill: true
    gap: Theme.s4
    padTop: gutter - Theme.s2
    padBottom: Theme.s4

    // The hero shows while searching too, so the "not found" screen never flashes at start-up.
    readonly property bool found: GameModel.state !== "notfound"
    // The page is on screen (the host item fades out and is hidden when another page is current).
    readonly property bool shown: visible && enabled
    readonly property var news: {
        try {
            return JSON.parse(HomeFeed.newsJson);
        } catch (e) {
            return [];
        }
    }
    // Two columns only when each is wide enough (window >= 1060 px).
    readonly property bool wide: page.width >= 1060 - 224
    function formatDate(secs) {
        // Qt.locale() does not signal a change of language; Qt.uiLanguage does.
        return Qt.uiLanguage.length >= 0 ? new Date(secs * 1000).toLocaleDateString(Qt.locale(), Locale.ShortFormat) : "";
    }
    function openArticle(url) {
        if (url.indexOf("https://") === 0)
            Qt.openUrlExternally(url);
    }
    readonly property var events: {
        try {
            return JSON.parse(HomeFeed.eventsJson);
        } catch (e) {
            return [];
        }
    }
    function refresh() {
        HomeFeed.refreshNews();
        HomeFeed.refreshPlayers();
        HomeFeed.refreshEvents();
    }
    Component.onCompleted: {
        refresh();
        facts();
    }
    onShownChanged: if (shown) {
        refresh();
        facts();
        tick++;
    }
    // What the next launch will start: server, mods, Java. Each fact is shown only once it is known.
    function facts() {
        ServerBook.reload();
        if (!ModsModel.loaded && GameModel.state === "ready")
            ModsModel.refresh(GameModel.gameVersion);
        GameTools.refresh(GameModel.selectedPath);
    }
    Connections {
        target: GameModel
        function onSelectedPathChanged() {
            page.facts();
        }
        function onStateChanged() {
            page.facts();
        }
    }
    Connections {
        target: Settings
        function onJavaPathChanged() {
            page.facts();
        }
    }
    // The countdowns move once a minute, and only while this page is on screen.
    Timer {
        interval: 60000
        repeat: true
        running: page.shown
        onTriggered: page.tick++
    }

    // `tick` is what the event countdowns watch.
    property int tick: 0
    function span(d, h, m) {
        return d > 0 ? qsTr("%1d %2h").arg(d).arg(h) : h > 0 ? qsTr("%1h %2m").arg(h).arg(m) : qsTr("%1m").arg(m);
    }
    function countdownText(ev) {
        page.tick;
        let c;
        try {
            c = JSON.parse(HomeFeed.countdown(ev.startsAt, ev.endsAt));
        } catch (e) {
            return "";
        }
        const none = c.days === 0 && c.hours === 0 && c.minutes === 0;
        switch (c.kind) {
        case "starts":
            return none ? qsTr("Starts in under a minute") : qsTr("Starts in %1").arg(span(c.days, c.hours, c.minutes));
        case "none":
            return "";
        case "ends":
            return qsTr("Ends in %1").arg(span(c.days, c.hours, c.minutes));
        case "endsToday":
            return none ? qsTr("Ends today, under a minute left") : qsTr("Ends today, %1 left").arg(span(c.days, c.hours, c.minutes));
        }
        return qsTr("Ended");
    }

    // The blocks fade in one after another the first time Home is shown.
    Arrive {
        target: heroBlock
        order: 0
        when: page.shown
    }
    Arrive {
        target: columns
        order: 1
        when: page.shown
    }
    Arrive {
        target: footer
        order: 2
        when: page.shown
    }
    Item {
        id: heroBlock
        Layout.fillWidth: true
        implicitHeight: page.found ? hero.implicitHeight : nf.implicitHeight

        LaunchCard {
            id: hero
            width: parent.width
            events: page.events
            eventsState: HomeFeed.eventsState
            savedNote: HomeFeed.eventsFetchedAt > 0 ? qsTr("Offline. Showing the events saved on %1.").arg(page.formatDate(HomeFeed.eventsFetchedAt)) : qsTr("Offline. Showing saved events.")
            timeText: page.countdownText
            compact: !page.wide
            shown: page.shown && page.found
            opacity: page.found ? 1 : 0
            visible: opacity > 0.01
            onOpenLink: url => page.openArticle(url)
            Behavior on opacity {
                NumberAnimation {
                    duration: Motion.base
                }
            }
        }

        GameNotFound {
            id: nf
            width: parent.width
            opacity: page.found ? 0 : 1
            visible: opacity > 0.01
            Behavior on opacity {
                NumberAnimation {
                    duration: Motion.base
                }
            }
            onSteam: {
                if (!Qt.openUrlExternally("steam://install/99900"))
                    Data.toast(qsTr("Steam did not open. Use the download page instead."), "error");
            }
            onDownloadPage: Qt.openUrlExternally("https://www.spiralknights.com/download.xhtml")
        }
    }

    // Server notice and maintenance window: shown only when set; can be closed.
    Banner {
        id: noticeBanner
        readonly property var n: {
            try {
                return HomeFeed.noticeJson === "" ? null : JSON.parse(HomeFeed.noticeJson);
            } catch (e) {
                return null;
            }
        }
        property bool dismissed: false
        Connections {
            target: HomeFeed
            function onNoticeJsonChanged() {
                noticeBanner.dismissed = false;
            }
        }
        function when(sec) {
            return Qt.formatDateTime(new Date(sec * 1000), "ddd d MMM HH:mm");
        }
        readonly property bool underway: n !== null && n.startsAt > 0 && n.startsAt * 1000 <= Date.now()
        Layout.fillWidth: true
        visible: n !== null && !dismissed
        kind: "warn"
        dismissible: true
        onDismissed: dismissed = true
        title: n === null ? "" : n.title !== "" ? n.title : n.startsAt > 0 ? qsTr("Scheduled maintenance") : qsTr("Notice from the server")
        text: {
            if (n === null)
                return "";
            const lines = [];
            if (n.startsAt > 0 && n.endsAt > 0) {
                lines.push(underway ? qsTr("Maintenance is under way. It should end around %1.").arg(when(n.endsAt)) : qsTr("Maintenance is planned from %1 to about %2.").arg(when(n.startsAt)).arg(when(n.endsAt)));
            } else if (n.startsAt > 0) {
                lines.push(qsTr("Maintenance is planned for %1.").arg(when(n.startsAt)));
            }
            if (n.text !== "")
                lines.push(n.text);
            return lines.join("\n");
        }
    }

    GridLayout {
        id: columns
        Layout.fillWidth: true
        Layout.fillHeight: true
        columns: page.wide ? 2 : 1
        columnSpacing: Theme.gapCard
        rowSpacing: Theme.gapCard

        PlayersPanel {
            id: playersCard
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.preferredWidth: 5
            Layout.minimumHeight: implicitHeight
            overTime: hero.noEvents && page.found
        }

        Card {
            id: newsCard
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.preferredWidth: 4
            Layout.minimumHeight: implicitHeight
            implicitHeight: newsCol.implicitHeight + Theme.padCompact + Theme.s2
            ColumnLayout {
                id: newsCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                anchors.margins: Theme.s2
                anchors.topMargin: Theme.padCompact
                spacing: Theme.s1
                RowLayout {
                    Layout.fillWidth: true
                    Layout.leftMargin: Theme.s2
                    Layout.preferredHeight: Theme.hMd
                    Txt {
                        Layout.fillWidth: true
                        text: qsTr("Spiral Knights news")
                        kind: "heading"
                        Accessible.role: Accessible.Heading
                        Accessible.name: text
                    }
                    IconButton {
                        glyph: "globe"
                        size: "sm"
                        tip: qsTr("All news on Steam")
                        onClicked: Qt.openUrlExternally("https://store.steampowered.com/news/app/99900")
                    }
                }
                Txt {
                    Layout.fillWidth: true
                    Layout.leftMargin: Theme.s2
                    Layout.rightMargin: Theme.s2
                    visible: HomeFeed.newsState === "offline"
                    kind: "caption"
                    color: Theme.amberText
                    text: HomeFeed.newsFetchedAt > 0 ? qsTr("Offline. Showing the news saved on %1.").arg(page.formatDate(HomeFeed.newsFetchedAt)) : qsTr("Offline. Showing saved news.")
                    Accessible.role: Accessible.StaticText
                    Accessible.name: text
                }
                Txt {
                    Layout.fillWidth: true
                    Layout.leftMargin: Theme.s2
                    Layout.rightMargin: Theme.s2
                    visible: HomeFeed.newsState === "unavailable"
                    text: qsTr("The news needs an internet connection, and none is saved yet.")
                    color: Theme.textSecondary
                }
                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.margins: Theme.s2
                    spacing: Theme.s3
                    visible: HomeFeed.newsState === "loading"
                    Accessible.role: Accessible.StaticText
                    Accessible.name: qsTr("Loading news\u2026")
                    Repeater {
                        model: 3
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: Theme.s1
                            Skeleton {
                                Layout.fillWidth: true
                                Layout.rightMargin: Theme.s8
                                implicitHeight: Theme.s4
                            }
                            Skeleton {
                                Layout.fillWidth: true
                                implicitHeight: Theme.s3
                            }
                        }
                    }
                }
                Repeater {
                    model: page.news
                    AbstractButton {
                        id: row
                        required property var modelData
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        implicitHeight: itemCol.implicitHeight + 2 * Theme.s2
                        hoverEnabled: true
                        focusPolicy: Qt.StrongFocus
                        property int radius: Theme.rSm
                        Accessible.role: Accessible.Link
                        Accessible.name: row.modelData.title + ", " + page.formatDate(row.modelData.date)
                        onClicked: page.openArticle(modelData.url)
                        background: Rectangle {
                            radius: Theme.rSm
                            color: row.down ? Theme.pressTint : row.hovered ? Theme.hoverTint : "transparent"
                            Behavior on color {
                                ColorAnimation {
                                    duration: Motion.fast
                                }
                            }
                        }
                        topPadding: Theme.s2
                        bottomPadding: Theme.s2
                        leftPadding: 0
                        rightPadding: 0
                        contentItem: Item {
                            ColumnLayout {
                                id: itemCol
                                width: parent.width
                                spacing: 0
                                RowLayout {
                                    Layout.fillWidth: true
                                    Layout.leftMargin: Theme.s2
                                    Layout.rightMargin: Theme.s2
                                    spacing: Theme.s3
                                    Txt {
                                        Layout.fillWidth: true
                                        Layout.alignment: Qt.AlignTop
                                        text: row.modelData.title
                                        font.weight: Font.DemiBold
                                        maximumLineCount: page.wide ? 1 : 2
                                        wrapMode: page.wide ? Text.NoWrap : Text.WordWrap
                                        elide: Text.ElideRight
                                    }
                                    Txt {
                                        Layout.alignment: Qt.AlignTop
                                        text: page.formatDate(row.modelData.date)
                                        kind: "micro"
                                        color: Theme.textTertiary
                                        wrapMode: Text.NoWrap
                                    }
                                }
                                Txt {
                                    Layout.fillWidth: true
                                    Layout.leftMargin: Theme.s2
                                    Layout.rightMargin: Theme.s2
                                    visible: text !== ""
                                    text: row.modelData.teaser
                                    kind: "caption"
                                    paragraph: true
                                    maximumLineCount: 2
                                    elide: Text.ElideRight
                                }
                            }
                        }
                        FocusRing {}
                    }
                }
                Item {
                    Layout.fillHeight: true
                    visible: page.news.length === 0
                }
            }
        }
    }

    RowLayout {
        id: footer
        Layout.fillWidth: true
        spacing: Theme.s2
        // "Built with <heart> by SirDank": quiet, but on the page everyone sees. The name opens the author's site.
        RowLayout {
            id: credit
            Layout.fillWidth: true
            spacing: Theme.s1
            Accessible.role: Accessible.Link
            Accessible.name: qsTr("Built with love by SirDank. Opens dankware.alwaysdata.net.")
            Accessible.onPressAction: Qt.openUrlExternally("https://dankware.alwaysdata.net/")
            Txt {
                text: qsTr("Built with")
                kind: "caption"
                wrapMode: Text.NoWrap
                Accessible.ignored: true
            }
            Icon {
                name: "heart"
                size: 14
                color: Theme.accentFg
                Accessible.ignored: true
            }
            Txt {
                text: qsTr("by")
                kind: "caption"
                wrapMode: Text.NoWrap
                Accessible.ignored: true
            }
            Item {
                implicitWidth: nameText.implicitWidth
                implicitHeight: nameText.implicitHeight
                activeFocusOnTab: true
                Keys.onReturnPressed: Qt.openUrlExternally("https://dankware.alwaysdata.net/")
                Keys.onSpacePressed: Qt.openUrlExternally("https://dankware.alwaysdata.net/")
                Txt {
                    id: nameText
                    text: "SirDank"
                    kind: "caption"
                    wrapMode: Text.NoWrap
                    font.weight: Font.DemiBold
                    font.underline: nameArea.containsMouse || parent.activeFocus
                    color: Theme.accentFg
                    Accessible.ignored: true
                }
                MouseArea {
                    id: nameArea
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: Qt.openUrlExternally("https://dankware.alwaysdata.net/")
                }
                FocusRing {
                    visible: parent.activeFocus
                }
            }
            Item {
                Layout.fillWidth: true
            }
        }
        // The changelog is the launcher's only release information: a plain button, with the version it covers.
        SButton {
            size: "sm"
            variant: "ghost"
            text: qsTr("Release notes (v%1)").arg(AppEnv.version)
            glyph: "info"
            Accessible.name: qsTr("Release notes, version %1").arg(AppEnv.version)
            onClicked: Data.releaseNotes()
        }
    }

    function shotEvent(i, progress) {
        hero.shotEvent(i, progress);
    }
    // Screenshots: the hover marker on the 24-hour chart.
    function hoverPlayers() {
        playersCard.hoverDemo();
    }
    Connections {
        target: LaunchModel
        function onAltSerialChanged() {
            if (!page.shown)
                return;
            if (LaunchModel.altNotice === "")
                Data.toast(qsTr("Another client is starting. It uses little memory, so it suits a second account."), "info");
            else
                Data.toast(LaunchModel.altNotice, "error");
        }
    }
}
