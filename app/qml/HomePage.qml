import QtQuick
import com.skradle.app
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Effects

PageScaffold {
    id: page
    // No page title: the hero below is the headline of Home.
    title: ""
    readonly property int tight: Theme.s4   // gap between the blocks of Home (the page default is looser)

    readonly property string st: LaunchModel.state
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
        return new Date(secs * 1000).toLocaleDateString(Qt.locale(), Locale.ShortFormat);
    }
    function openArticle(url) {
        if (url.indexOf("https://") === 0)
            Qt.openUrlExternally(url);
    }
    readonly property var players: {
        try {
            return JSON.parse(HomeFeed.playersJson);
        } catch (e) {
            return ({});
        }
    }
    readonly property var events: {
        try {
            return JSON.parse(HomeFeed.eventsJson);
        } catch (e) {
            return [];
        }
    }
    // Every event picture in the cache: the launch card's drifting backdrop.
    readonly property var heroImages: {
        const out = [];
        for (const e of events)
            if (e.image)
                out.push(e.image);
        return out;
    }
    readonly property bool showEvents: HomeFeed.eventsState === "ok" || HomeFeed.eventsState === "offline"
    function refresh() {
        HomeFeed.refreshNews();
        HomeFeed.refreshPlayers();
        HomeFeed.refreshEvents();
    }
    function number(n) {
        return Number(n).toLocaleString(Qt.locale(), "f", 0);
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
    }
    Connections {
        target: Settings
        function onJavaPathChanged() {
            page.facts();
        }
    }
    readonly property int modsOn: {
        try {
            return JSON.parse(ModsModel.items).filter(m => m.enabled).length;
        } catch (e) {
            return 0;
        }
    }
    readonly property string serverName: ServerBook.selectedName !== "" ? ServerBook.selectedName : qsTr("Official server")
    readonly property string readyLine: {
        const parts = [page.serverName];
        if (ModsModel.loaded)
            parts.push(qsTr("%n mod(s) on", "", page.modsOn));
        if (GameTools.javaVersion !== "")
            parts.push(qsTr("Java %1").arg(GameTools.javaVersion.split(".")[0]));
        return parts.join("  \u00b7  ");
    }
    // The launch failed because of Java: offer the fix (the Game section of Settings).
    readonly property bool javaIssue: st === "error" && GameTools.javaProblem !== ""
    // Steam is asked for the player count at most once a minute, and only while this page is on screen.
    Timer {
        interval: 60000
        repeat: true
        running: page.shown
        onTriggered: {
            HomeFeed.refreshPlayers();
            page.tick++;
        }
    }

    // The event countdowns are recomputed every minute (and when the page comes back); `tick` is what they watch.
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

    // The state in one line (the hero's headline); screen readers hear it when it changes.
    readonly property string headline: page.st === "ready" ? qsTr("Ready to play") : page.st === "error" ? qsTr("Could not start the game") : page.st === "updating" && LaunchModel.step === "downloading" ? qsTr("Updating game files") : (page.st === "updating" || page.st === "launching") && LaunchModel.step === "steam" ? qsTr("Starting Steam") : (page.st === "updating" || page.st === "launching") && LaunchModel.step === "mods" ? qsTr("Applying your mods") : (page.st === "updating" || page.st === "launching") && LaunchModel.step === "server" ? qsTr("Choosing the server") : (page.st === "updating" || page.st === "launching") && LaunchModel.step === "starting" ? qsTr("Starting the game") : page.st === "updating" || page.st === "launching" ? qsTr("Getting ready") : qsTr("Game is running")
    onHeadlineChanged: if (shown)
        AppEnv.announce(st === "error" && LaunchModel.message !== "" ? headline + ". " + LaunchModel.message : headline)

    readonly property bool busyRing: st === "launching" || (st === "updating" && !LaunchModel.determinate)

    // The blocks fade in one after another the first time Home is shown.
    Arrive {
        target: heroBlock
        order: 0
        when: page.shown
    }
    Arrive {
        target: playersCard
        order: 1
        when: page.shown
    }
    Arrive {
        target: columns
        order: 2
        when: page.shown
    }
    Arrive {
        target: footer
        order: 3
        when: page.shown
    }
    // The ring settles in when the game starts.
    onStChanged: if (st === "running")
        settle.restart()
    NumberAnimation {
        id: settle
        target: ring
        property: "scale"
        from: 1.06
        to: 1
        duration: Motion.slow
        easing.type: Easing.BezierSpline
        easing.bezierCurve: Motion.decel
    }

    Item {
        id: heroBlock
        Layout.fillWidth: true
        implicitHeight: page.found ? hero.implicitHeight : nf.implicitHeight

        Card {
            id: hero
            width: parent.width
            implicitHeight: heroRow.implicitHeight + 2 * Theme.padCard
            radius: Theme.rLg
            fill: Theme.card
            opacity: page.found ? 1 : 0
            visible: opacity > 0.01
            Behavior on opacity {
                NumberAnimation {
                    duration: Motion.base
                }
            }

            // All event pictures, blurred, drifting right to left in a seamless loop, their edges feathered into each other
            // and into the card, dimmed to the card colour: depth without a wash of pink. Needs shaders. Drifts only while
            // the window is active; static under reduced motion.
            Item {
                id: backdrop
                anchors.fill: parent
                visible: opacity > 0.01
                opacity: GraphicsInfo.api !== GraphicsInfo.Software && page.heroImages.length > 0 ? 1 : 0
                Accessible.ignored: true
                Behavior on opacity {
                    NumberAnimation {
                        duration: Motion.slow
                    }
                }
                Item {
                    id: backdropMask
                    anchors.fill: parent
                    visible: false
                    layer.enabled: true
                    Rectangle {
                        anchors.fill: parent
                        radius: hero.radius
                        color: "black"
                    }
                }
                Item {
                    id: drift
                    anchors.fill: parent
                    visible: false
                    layer.enabled: backdrop.visible
                    readonly property int n: Math.max(1, page.heroImages.length)
                    readonly property real tileW: Math.max(260, hero.width / 3)
                    readonly property real step: tileW * 0.7
                    readonly property real period: n * step
                    readonly property int copies: Math.ceil(hero.width / period) + 2
                    Item {
                        id: strip
                        // Taller than the card by the blur radius, so the blur has picture to sample at the top and
                        // bottom edges (it darkened them, worst in the corners).
                        y: -64
                        height: parent.height + 128
                        NumberAnimation {
                            id: driftAnim
                            target: strip
                            property: "x"
                            from: 0
                            to: -drift.period
                            duration: Math.max(1, drift.period / 22 * 1000)
                            loops: Animation.Infinite
                            running: backdrop.visible && !Motion.reduce
                        }
                        // Paused (keeping its place) whenever the page is hidden or the window is not the active one.
                        Binding {
                            target: driftAnim
                            property: "paused"
                            value: !page.shown || !page.Window.active
                            when: driftAnim.running
                        }
                        Repeater {
                            model: drift.n * drift.copies
                            Item {
                                id: tile
                                required property int index
                                x: index * drift.step
                                width: drift.tileW
                                height: strip.height
                                Image {
                                    id: art
                                    anchors.fill: parent
                                    source: page.heroImages[tile.index % drift.n] || ""
                                    visible: false
                                    asynchronous: true
                                    cache: true
                                    fillMode: Image.PreserveAspectCrop
                                    sourceSize.width: 480
                                }
                                MultiEffect {
                                    anchors.fill: parent
                                    source: art
                                    opacity: art.status === Image.Ready ? 1 : 0
                                    blurEnabled: true
                                    blur: 1.0
                                    blurMax: 64
                                    Behavior on opacity {
                                        NumberAnimation {
                                            duration: Motion.slow
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                MultiEffect {
                    anchors.fill: parent
                    source: drift
                    autoPaddingEnabled: false
                    maskEnabled: true
                    maskSource: backdropMask
                }
                Rectangle {
                    anchors.fill: parent
                    radius: hero.radius
                    color: hero.fill
                    opacity: 0.7
                }
                // The sides melt into the card.
                Rectangle {
                    anchors {
                        left: parent.left
                        top: parent.top
                        bottom: parent.bottom
                    }
                    width: parent.width * 0.14
                    radius: hero.radius
                    gradient: Gradient {
                        orientation: Gradient.Horizontal
                        GradientStop {
                            position: 0
                            color: hero.fill
                        }
                        GradientStop {
                            position: 1
                            color: Qt.rgba(hero.fill.r, hero.fill.g, hero.fill.b, 0)
                        }
                    }
                }
                Rectangle {
                    anchors {
                        right: parent.right
                        top: parent.top
                        bottom: parent.bottom
                    }
                    width: parent.width * 0.14
                    radius: hero.radius
                    gradient: Gradient {
                        orientation: Gradient.Horizontal
                        GradientStop {
                            position: 0
                            color: Qt.rgba(hero.fill.r, hero.fill.g, hero.fill.b, 0)
                        }
                        GradientStop {
                            position: 1
                            color: hero.fill
                        }
                    }
                }
            }

            RowLayout {
                id: heroRow
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.margins: Theme.padCard
                anchors.verticalCenter: parent.verticalCenter
                spacing: Theme.s5

                ProgressRing {
                    id: ring
                    Layout.alignment: Qt.AlignVCenter
                    implicitWidth: 72
                    implicitHeight: 72
                    // At rest and on error the ring is closed, so it never reads as "0 %".
                    value: page.st === "ready" || page.st === "error" ? 1 : LaunchModel.progress
                    indeterminate: page.busyRing
                    color: page.st === "running" ? Theme.ok : page.st === "error" ? Theme.danger : Theme.accent
                    trackColor: page.st === "running" ? Theme.ok : Theme.track
                    active: page.visible
                    thickness: 6

                    // centre content, cross-faded per state
                    Logo {
                        anchors.centerIn: parent
                        tile: false
                        size: 44
                        opacity: page.st === "ready" || page.busyRing ? 1 : 0
                        Behavior on opacity {
                            NumberAnimation {
                                duration: Motion.base
                            }
                        }
                    }
                    Txt {
                        anchors.fill: parent
                        horizontalAlignment: Text.AlignHCenter
                        text: Math.round(LaunchModel.progress * 100) + "%"
                        kind: "body"
                        font.weight: Font.DemiBold
                        numeric: true
                        wrapMode: Text.NoWrap
                        opacity: page.st === "updating" && LaunchModel.determinate ? 1 : 0
                        Behavior on opacity {
                            NumberAnimation {
                                duration: Motion.base
                            }
                        }
                    }
                    Icon {
                        anchors.centerIn: parent
                        size: 28
                        stroke: 2.2
                        name: "check"
                        color: Theme.ok
                        opacity: page.st === "running" ? 1 : 0
                        scale: page.st === "running" ? 1 : 0.7
                        Behavior on opacity {
                            NumberAnimation {
                                duration: Motion.base
                            }
                        }
                        Behavior on scale {
                            NumberAnimation {
                                duration: Motion.slow
                                easing.type: Easing.BezierSpline
                                easing.bezierCurve: Motion.decel
                            }
                        }
                    }
                    Icon {
                        anchors.centerIn: parent
                        size: 28
                        stroke: 2.2
                        name: "error"
                        color: Theme.danger
                        opacity: page.st === "error" ? 1 : 0
                        Behavior on opacity {
                            NumberAnimation {
                                duration: Motion.base
                            }
                        }
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 140
                    Layout.alignment: Qt.AlignVCenter
                    spacing: Theme.s1
                    // The state is the headline; what it means is one quiet line below it.
                    FadeText {
                        Layout.fillWidth: true
                        kind: "title"
                        maximumLineCount: 2
                        text: page.headline
                    }
                    Txt {
                        Layout.fillWidth: true
                        maximumLineCount: 3
                        elide: Text.ElideRight
                        // The game's updater reports no byte counts outside its own window, so there is no
                        // "x of y MB" line: the ring spins and this says what is going on.
                        text: page.st === "ready" ? page.readyLine : page.st === "error" ? LaunchModel.message : page.st === "updating" && LaunchModel.step === "downloading" ? qsTr("Downloading and verifying game files\u2026") : (page.st === "updating" || page.st === "launching") && LaunchModel.step === "steam" ? qsTr("Starting Steam and waiting for it to sign in\u2026") : (page.st === "updating" || page.st === "launching") && LaunchModel.step === "mods" ? qsTr("Putting your %n enabled mod(s) into the game. This is skipped when nothing changed.", "", page.modsOn) : (page.st === "updating" || page.st === "launching") && LaunchModel.step === "server" ? qsTr("Pointing the game at %1\u2026").arg(page.serverName) : (page.st === "updating" || page.st === "launching") && LaunchModel.step === "starting" ? qsTr("Starting Spiral Knights on %1 with Java %2. The window opens in a moment.").arg(page.serverName).arg(GameTools.javaVersion !== "" ? GameTools.javaVersion.split(".")[0] : "") : page.st === "updating" || page.st === "launching" ? qsTr("Checking Java and the game's files\u2026") : qsTr("The launcher stays open in the background.")
                        color: Theme.textSecondary
                        Accessible.role: page.st === "error" ? Accessible.AlertMessage : Accessible.StaticText
                        Accessible.name: text
                    }
                    SButton {
                        Layout.topMargin: Theme.s1
                        visible: page.javaIssue
                        size: "sm"
                        glyph: "graphics"
                        text: qsTr("Open Java settings")
                        onClicked: Data.navigateSection(4, 1)
                    }
                }

                LaunchButton {
                    Layout.alignment: Qt.AlignVCenter
                    Layout.preferredWidth: 236
                    Layout.preferredHeight: Theme.hLaunch
                }
                // Alt mode: another client next to the first, with little memory, for a second account.
                SButton {
                    id: altButton
                    Layout.alignment: Qt.AlignVCenter
                    visible: page.found && (page.st === "ready" || page.st === "running")
                    variant: "ghost"
                    size: "sm"
                    glyph: "plus"
                    text: qsTr("Alt client")
                    Accessible.name: qsTr("Start another client (alt mode)")
                    onClicked: LaunchModel.startAlt(GameModel.selectedPath)
                    Tip {
                        text: qsTr("Start another client (alt mode). It uses little memory, so your main game keeps its speed. Holding Alt or Shift while pressing Launch does the same.")
                        wanted: altButton.hovered
                    }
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
        Layout.topMargin: page.tight - Theme.gapSection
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

    PlayersPanel {
        id: playersCard
        Layout.fillWidth: true
        Layout.topMargin: page.tight - Theme.gapSection
        players: page.players
        wide: page.wide
    }

    GridLayout {
        id: columns
        Layout.fillWidth: true
        Layout.topMargin: page.tight - Theme.gapSection
        columns: page.wide && page.showEvents ? 2 : 1
        columnSpacing: Theme.s4
        rowSpacing: Theme.s4

        Card {
            id: eventsCard
            Layout.fillWidth: true
            Layout.preferredWidth: 1
            Layout.alignment: Qt.AlignTop
            visible: page.showEvents
            implicitHeight: eventsCol.implicitHeight + 2 * Theme.padCompact
            ColumnLayout {
                id: eventsCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: Theme.padCompact
                spacing: Theme.s2
                Txt {
                    Layout.fillWidth: true
                    text: qsTr("Live events")
                    kind: "heading"
                    Accessible.role: Accessible.Heading
                    Accessible.name: text
                }
                Txt {
                    Layout.fillWidth: true
                    visible: HomeFeed.eventsState === "offline"
                    kind: "caption"
                    color: Theme.amberText
                    text: HomeFeed.eventsFetchedAt > 0 ? qsTr("Offline. Showing the events saved on %1.").arg(page.formatDate(HomeFeed.eventsFetchedAt)) : qsTr("Offline. Showing saved events.")
                }
                Repeater {
                    model: page.events
                    ColumnLayout {
                        id: ev
                        required property int index
                        required property var modelData
                        Layout.fillWidth: true
                        spacing: Theme.s2
                        readonly property string when: page.countdownText(modelData)
                        readonly property bool linked: modelData.link !== ""
                        readonly property bool upcoming: {
                            page.tick;
                            return modelData.startsAt * 1000 > Date.now();
                        }
                        Accessible.role: Accessible.Grouping
                        Accessible.name: when !== "" ? modelData.title + ", " + when : modelData.title
                        Divider {
                            visible: ev.index > 0
                            Layout.bottomMargin: Theme.s1
                        }
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: Theme.s3
                            // The banner keeps its own proportions (800 x 550 in the feed): a thumbnail at the left,
                            // nothing cropped. No picture, no space.
                            // Up to 240 px, and never more than half the card.
                            EventBanner {
                                Layout.preferredWidth: shown ? Math.min(240, Math.round(ev.width * 0.46)) : 0
                                Layout.alignment: Qt.AlignTop
                                source: ev.modelData.image
                                Accessible.ignored: true
                                MouseArea {
                                    anchors.fill: parent
                                    enabled: ev.linked
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: page.openArticle(ev.modelData.link)
                                }
                            }
                            ColumnLayout {
                                Layout.fillWidth: true
                                Layout.alignment: Qt.AlignTop
                                spacing: Theme.s1
                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: Theme.s2
                                    // The title opens the article: it looks like a link (brand colour, underline on hover) and is one for the keyboard and screen readers.
                                    Item {
                                        id: titleLink
                                        Layout.fillWidth: true
                                        implicitHeight: titleRow.implicitHeight
                                        activeFocusOnTab: ev.linked
                                        Accessible.role: ev.linked ? Accessible.Link : Accessible.StaticText
                                        Accessible.name: ev.linked ? qsTr("%1, opens the article").arg(ev.modelData.title) : ev.modelData.title
                                        Accessible.onPressAction: if (ev.linked)
                                            page.openArticle(ev.modelData.link)
                                        Keys.onReturnPressed: if (ev.linked)
                                            page.openArticle(ev.modelData.link)
                                        Keys.onSpacePressed: if (ev.linked)
                                            page.openArticle(ev.modelData.link)
                                        RowLayout {
                                            id: titleRow
                                            anchors.left: parent.left
                                            anchors.right: parent.right
                                            spacing: Theme.s1
                                            Txt {
                                                Layout.fillWidth: true
                                                text: ev.modelData.title
                                                font.weight: Font.DemiBold
                                                font.underline: ev.linked && (titleArea.containsMouse || titleLink.activeFocus)
                                                color: ev.linked ? Theme.accentFg : Theme.text
                                                maximumLineCount: 2
                                                elide: Text.ElideRight
                                            }
                                        }
                                        MouseArea {
                                            id: titleArea
                                            anchors.fill: parent
                                            enabled: ev.linked
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: page.openArticle(ev.modelData.link)
                                        }
                                        FocusRing {
                                            visible: titleLink.activeFocus
                                        }
                                    }
                                    Tag {
                                        visible: ev.when !== ""
                                        Layout.alignment: Qt.AlignTop
                                        text: ev.when
                                        kind: ev.upcoming ? "neutral" : "accent"
                                    }
                                }
                                Txt {
                                    Layout.fillWidth: true
                                    visible: text !== ""
                                    text: ev.modelData.description
                                    kind: "caption"
                                    paragraph: true
                                    maximumLineCount: 3
                                    elide: Text.ElideRight
                                }
                            }
                        }
                    }
                }
            }
        }

        Card {
            id: newsCard
            Layout.fillWidth: true
            Layout.preferredWidth: 1
            Layout.alignment: Qt.AlignTop
            implicitHeight: newsCol.implicitHeight + 2 * Theme.padCompact
            ColumnLayout {
                id: newsCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: Theme.padCompact
                spacing: Theme.s1
                RowLayout {
                    Layout.fillWidth: true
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
                    visible: HomeFeed.newsState === "offline"
                    kind: "caption"
                    color: Theme.amberText
                    text: HomeFeed.newsFetchedAt > 0 ? qsTr("Offline. Showing the news saved on %1.").arg(page.formatDate(HomeFeed.newsFetchedAt)) : qsTr("Offline. Showing saved news.")
                    Accessible.role: Accessible.StaticText
                    Accessible.name: text
                }
                Txt {
                    Layout.fillWidth: true
                    visible: HomeFeed.newsState === "unavailable"
                    text: qsTr("The news needs an internet connection, and none is saved yet.")
                    color: Theme.textSecondary
                }
                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.topMargin: Theme.s2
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
                    ColumnLayout {
                        id: row
                        required property int index
                        required property var modelData
                        Layout.fillWidth: true
                        spacing: 0
                        Divider {
                            visible: row.index > 0
                        }
                        AbstractButton {
                            id: item
                            Layout.fillWidth: true
                            implicitHeight: itemCol.implicitHeight + 2 * Theme.s2
                            hoverEnabled: true
                            focusPolicy: Qt.StrongFocus
                            property int radius: Theme.rSm
                            Accessible.role: Accessible.Link
                            Accessible.name: row.modelData.title + ", " + page.formatDate(row.modelData.date)
                            onClicked: page.openArticle(row.modelData.url)
                            background: Rectangle {
                                radius: Theme.rSm
                                color: item.down ? Theme.pressTint : item.hovered ? Theme.hoverTint : "transparent"
                                Behavior on color {
                                    ColorAnimation {
                                        duration: Motion.fast
                                    }
                                }
                            }
                            contentItem: ColumnLayout {
                                id: itemCol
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
                                        maximumLineCount: 2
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
                            FocusRing {}
                        }
                    }
                }
            }
        }
    }

    RowLayout {
        id: footer
        Layout.fillWidth: true
        Layout.topMargin: page.tight - Theme.gapSection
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
