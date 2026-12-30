import QtQuick
import com.skradle.app
import QtQuick.Controls
import Qt.labs.platform as Labs

ApplicationWindow {
    id: win
    visible: true
    width: AppEnv.initialWidth
    height: AppEnv.initialHeight
    minimumWidth: 900
    minimumHeight: 600
    title: "SKradle"
    color: Theme.bg
    // Right-to-left languages (Arabic) mirror the layouts; the children follow.
    // (Qt.uiLanguage is part of the expression so that it is evaluated again when the language changes.)
    LayoutMirroring.enabled: Qt.uiLanguage.length >= 0 && Qt.locale().textDirection === Qt.RightToLeft
    LayoutMirroring.childrenInherit: true

    // Palette: native styles ignore these (verified); Fusion/Basic follow them. The highlight stays the system one.
    palette.window: Theme.bg
    palette.windowText: Theme.text
    palette.base: Theme.card
    palette.text: Theme.text
    palette.button: Theme.raised
    palette.buttonText: Theme.text
    palette.toolTipBase: Theme.raised
    palette.toolTipText: Theme.text
    palette.placeholderText: Theme.textTertiary

    // The settings file was unreadable and reset to the defaults: say so once, instead of silently forgetting choices.
    Component.onCompleted: {
        if (Settings.loadWarning.length > 0)
            Qt.callLater(() => Data.toast(Settings.loadWarning, "error"));
        // Control mode with sample data starts from the same state as the screenshots.
        if (AppEnv.sample)
            setupShot("home-ready");
        if (AppEnv.selftest)
            Data.serversOverride = 1;
        leaveHidden();
    }

    property int current: AppEnv.initialPage
    property int dir: 1
    property bool collapsed: AppEnv.initialCollapsed
    readonly property var navItems: [
        {
            label: qsTr("Home"),
            icon: "home"
        },
        {
            label: qsTr("Servers"),
            icon: "servers"
        },
        {
            label: qsTr("Mods"),
            icon: "mods"
        },
        {
            label: qsTr("Tools"),
            icon: "tools"
        },
        {
            label: qsTr("Settings"),
            icon: "graphics"
        }
    ]
    // The index of the Servers page, which is optional: indices stay the same while it is hidden.
    readonly property int serversPage: 1
    readonly property bool serversShown: Data.serversShown
    onServersShownChanged: leaveHidden()
    function leaveHidden() {
        if (!serversShown && current === serversPage)
            go(0);
    }
    function go(i) {
        if (i === current || i < 0 || i >= navItems.length || (i === serversPage && !serversShown))
            return;
        dir = i > current ? 1 : -1;
        current = i;
    }
    // Go to a page section (Settings): the page may still be loading, so scrolling waits until it exists.
    property int pendingSection: -1
    Timer {
        id: sectionTimer
        interval: 60
        repeat: true
        onTriggered: {
            const p = win.pageItem(win.current);
            if (p && p.scrollTo && win.pendingSection >= 0) {
                p.scrollTo(win.pendingSection);
                win.pendingSection = -1;
                stop();
            } else if (++count > 30) {
                win.pendingSection = -1;
                stop();
            }
        }
        property int count: 0
        onRunningChanged: if (running)
            count = 0
    }
    function pageItem(i) {
        return pages.itemAt(i) ? pages.itemAt(i).item : null;
    }

    Shortcut {
        sequence: "Ctrl+1"
        onActivated: win.go(0)
    }
    Shortcut {
        sequence: "Ctrl+2"
        onActivated: win.go(1)
    }
    Shortcut {
        sequence: "Ctrl+3"
        onActivated: win.go(2)
    }
    Shortcut {
        sequence: "Ctrl+4"
        onActivated: win.go(3)
    }
    Shortcut {
        sequence: "Ctrl+5"
        onActivated: win.go(4)
    }
    Shortcut {
        sequence: "Ctrl+B"
        onActivated: win.collapsed = !win.collapsed
    }

    Sidebar {
        id: side
        z: 2
        height: parent.height
        items: win.navItems
        hidden: win.serversShown ? [] : [win.serversPage]
        current: win.current
        collapsed: win.collapsed
        onActivated: i => win.go(i)
        onToggleCollapsed: win.collapsed = !win.collapsed
    }

    // Content area. Its width is the FINAL width immediately (no layout work per frame while the sidebar animates);
    // only its x follows the sidebar edge. Anything past the window edge is simply clipped by the window.
    Item {
        id: content
        x: side.width
        width: win.width - side.targetWidth
        height: parent.height

        Repeater {
            id: pages
            model: win.navItems.length
            delegate: Item {
                id: host
                required property int index
                readonly property bool active: index === win.current
                property bool visited: active
                property alias item: loader.item
                width: content.width
                height: content.height
                opacity: 0
                visible: opacity > 0.001
                enabled: active
                onActiveChanged: {
                    if (active) {
                        visited = true;
                        exitAnim.stop();
                        enterAnim.restart();
                    } else {
                        enterAnim.stop();
                        exitAnim.restart();
                    }
                }
                Component.onCompleted: opacity = active ? 1 : 0

                ParallelAnimation {
                    id: enterAnim
                    SequentialAnimation {
                        PauseAnimation {
                            duration: Motion.pageOut * 0.4
                        }
                        ParallelAnimation {
                            NumberAnimation {
                                target: host
                                property: "opacity"
                                from: 0
                                to: 1
                                duration: Motion.pageIn
                                easing.type: Easing.BezierSpline
                                easing.bezierCurve: Motion.decel
                            }
                            NumberAnimation {
                                target: host
                                property: "y"
                                from: win.dir * Motion.pageShift
                                to: 0
                                duration: Motion.pageIn
                                easing.type: Easing.BezierSpline
                                easing.bezierCurve: Motion.decel
                            }
                        }
                    }
                }
                ParallelAnimation {
                    id: exitAnim
                    NumberAnimation {
                        target: host
                        property: "opacity"
                        to: 0
                        duration: Motion.pageOut
                        easing.type: Easing.BezierSpline
                        easing.bezierCurve: Motion.accel
                    }
                    NumberAnimation {
                        target: host
                        property: "y"
                        to: -win.dir * Motion.pageShift * 0.5
                        duration: Motion.pageOut
                        easing.type: Easing.BezierSpline
                        easing.bezierCurve: Motion.accel
                    }
                }
                Loader {
                    id: loader
                    anchors.fill: parent
                    active: host.visited
                    sourceComponent: [homeC, serversC, modsC, toolsC, settingsC][host.index]
                }
            }
        }
        Component {
            id: homeC
            HomePage {}
        }
        Component {
            id: serversC
            ServersPage {
                onShowHostChanged: if (showHost)
                    win.collapsed = true
            }
        }
        Component {
            id: modsC
            ModsPage {
                Component.onCompleted: modUpdates.pageOpen = true
            }
        }
        Component {
            id: toolsC
            ToolsPage {
                onWebToolChanged: if (webTool !== "")
                    win.collapsed = true
            }
        }
        Component {
            id: settingsC
            SettingsPage {}
        }
    }

    // "Update ready": a calm banner once an update has been downloaded (automatically or by hand).
    Banner {
        id: updateReady
        z: 4
        property bool dismissed: false
        visible: UpdateModel.state === "ready" && !dismissed
        kind: "info"
        title: qsTr("Update ready")
        text: qsTr("SKradle %1 is downloaded.").arg(UpdateModel.version)
        actionText: qsTr("Install and restart")
        dismissible: true
        width: Math.min(content.width - 2 * Theme.s6, 560)
        x: content.x + (content.width - width) / 2
        y: Theme.s3
        onAction: UpdateModel.install()
        onDismissed: dismissed = true
        onVisibleChanged: if (visible)
            AppEnv.announce(title + ". " + text)
    }
    Toast {
        id: toast
        z: 5
        x: content.x + (content.width - width) / 2
        y: win.height - height - Theme.s6
    }
    Connections {
        target: Data
        function onToastRequested(text, kind) {
            toast.show(text, kind);
        }
        function onNavigate(page) {
            win.go(page);
        }
        function onNavigateSection(page, section) {
            win.go(page);
            win.pendingSection = section;
            sectionTimer.restart();
        }
        function onReleaseNotes() {
            notes.show(null);
        }
    }
    ReleaseNotesDialog {
        id: notes
    }

    function bringBack() {
        if (visibility === Window.Hidden || visibility === Window.Minimized) {
            if (visibilityBeforeMinimize === Window.Maximized)
                showMaximized();
            else
                showNormal();
        }
        raise();
        requestActivate();
    }
    Labs.SystemTrayIcon {
        id: tray
        visible: Settings.trayIcon && !AppEnv.control && !AppEnv.selftest && AppEnv.shotDir === "" && available
        icon.source: "qrc:/qt/qml/com/skradle/app/icons/skradle-32.png"
        tooltip: "SKradle"
        onActivated: reason => {
            if (reason === Labs.SystemTrayIcon.Trigger || reason === Labs.SystemTrayIcon.DoubleClick)
                win.bringBack();
        }
        menu: Labs.Menu {
            Labs.MenuItem {
                text: qsTr("Open SKradle")
                onTriggered: win.bringBack()
            }
            Labs.MenuItem {
                separator: true
            }
            Labs.MenuItem {
                text: qsTr("Quit")
                onTriggered: win.close()
            }
        }
    }

    property bool minimizedByUs: false
    // How the window was before we minimised it, so it comes back the same (`show()` keeps a minimised window minimised).
    property int visibilityBeforeMinimize: Window.Windowed
    Connections {
        target: LaunchModel
        function onStateChanged() {
            const st = LaunchModel.state;
            Settings.takeFromGame();
            if (st === "running" && Settings.minimizeWhilePlaying && !AppEnv.control && !AppEnv.selftest && AppEnv.shotDir === "") {
                win.visibilityBeforeMinimize = win.visibility === Window.Maximized ? Window.Maximized : Window.Windowed;
                win.minimizedByUs = true;
                // With a tray icon the launcher leaves the taskbar and the Dock entirely; the tray brings it back.
                if (tray.visible)
                    win.hide();
                else
                    win.showMinimized();
            } else if (win.minimizedByUs && st !== "running" && st !== "launching") {
                win.minimizedByUs = false;
                if (win.visibilityBeforeMinimize === Window.Maximized)
                    win.showMaximized();
                else
                    win.showNormal();
                win.raise();
                win.requestActivate();
            }
        }
    }
    Connections {
        target: GameModel
        function onErrorChanged() {
            if (GameModel.error !== "")
                toast.show(GameModel.error, "error");
        }
    }

    // Screenshot driver: skradle --shots <dir> [--prefix name].
    readonly property var shotNames: AppEnv.shotPrefix === "live" ? ["live-home", "live-mods"] : ["home-ready", "home-updating", "home-launching", "home-launch-steam", "home-launch-mods", "home-launch-server", "home-launch-starting", "home-running", "home-error", "home-firstrun", "home-collapsed", "home-scrolled", "home-offline", "home-nonews", "home-noevents", "home-events-offline", "home-event-change", "home-players-down", "home-notice", "home-players", "home-players-service", "home-players-hover", "home-notes", "home-notes-all", "home-notes-min", "servers", "servers-dialog", "servers-locked", "mods", "mods-search", "mods-drop", "settings-general", "settings-game", "settings-files", "settings-graphics", "settings-graphics-running", "settings-integrations", "tools", "tools-community", "tools-clips", "tools-web", "settings-about", "settings-reset", "toast-error", "toast-info", "focus", "focus-controls", "servers-menu", "settings-combo", "servers-myserver", "mods-selected", "mods-focus", "mods-tag", "mods-empty", "mods-nogame", "mods-confirm", "mods-code", "mods-java", "mods-code-list", "mods-code-ask", "mods-code-error", "mods-code-settings", "mods-issues", "mods-pack-update", "mods-pack-syncing", "mods-pack-report", "mods-pack-error", "mods-help", "mods-preset-save", "mods-preset-menu", "mods-enabled", "mods-disabled", "mods-warning", "mods-combo", "mods-long", "mods-nomatch", "mods-scroll1", "mods-scroll2", "srv-notinstalled", "srv-offline", "srv-install", "srv-busy", "srv-nojava", "srv-stopped", "srv-starting", "srv-running", "srv-running-lan", "srv-failed", "srv-manage", "srv-portbusy", "srv-backup", "srv-console", "srv-add", "srv-add-errors", "srv-edit", "srv-info", "srv-delete", "srv-selected-menu"]
    property int shotIndex: 0
    property int shotsFailed: 0
    function nextShot() {
        if (shotIndex > 0) {
            const path = AppEnv.shotDir + "/" + AppEnv.shotPrefix + "-" + shotNames[shotIndex - 1] + ".png";
            if (!AppEnv.grab(path)) {
                shotsFailed++;
                AppEnv.report("failed to save " + path);
            }
        }
        if (shotIndex >= shotNames.length) {
            AppEnv.report("shots: " + (shotNames.length - shotsFailed) + " of " + shotNames.length + " saved to " + AppEnv.shotDir);
            Qt.exit(shotsFailed > 0 ? 1 : 0);
            return;
        }
        setupShot(shotNames[shotIndex]);
        shotIndex++;
        shotTimer.restart();
    }
    Timer {
        id: shotTimer
        interval: AppEnv.shotPrefix === "live" ? 9000 : 850
        onTriggered: win.nextShot()
    }
    Timer {
        running: AppEnv.shotDir !== ""
        interval: 900
        onTriggered: win.nextShot()
    }

    // The automatic update check: once, a moment after start, never in the self-test, screenshot or control runs.
    Timer {
        id: autoUpdate
        interval: 2500
        running: Settings.autoUpdate && !AppEnv.control && !AppEnv.selftest && AppEnv.shotDir === "" && !autoUpdate.done
        property bool done: false
        onTriggered: {
            done = true;
            UpdateModel.checkAutomatically();
        }
    }

    ModUpdates {
        id: modUpdates
    }

    function setupShot(name) {
        // The Servers page shows in its own states; the other screenshots look like a fresh install.
        Data.serversOverride = name.startsWith("srv-") || name.startsWith("servers") || name === "focus" ? 1 : AppEnv.shotDir !== "" ? 0 : -1;
        // Shots never depend on this machine: pretend a game was found and nothing is running.
        GameModel.force("ready");
        win.collapsed = false;
        LaunchModel.force("ready", 0);
        const hp = pageItem(0);
        if (hp)
            hp.scroller.contentY = 0;
        const sv = pageItem(1);
        if (sv)
            sv.closeAll();
        const gp = pageItem(4);
        if (gp) {
            gp.closeCombo();
            gp.closeReset();
            gp.scroller.contentY = 0;
        }
        const tp = pageItem(3);
        if (tp)
            tp.shot("");
        // `--prefix live` (README showcase) keeps Home's feeds real (news, events, banners, player counts) and shows
        // whatever SKRADLE_MODS_DIR holds on the Mods page.
        if (name !== "live-home") {
            HomeFeed.force("ok");
            HomeFeed.forceEvents("present");
            HomeFeed.forcePlayers("ok");
            HomeFeed.forceHistory("");
        }
        notes.close();
        const md = pageItem(2);
        if (md)
            md.resetShot();
        // The Servers page shows a fixed list and a fixed server state, never this computer's.
        ServerBook.force("list");
        ServerHost.force("stopped");
        if (name.indexOf("srv-") === 0) {
            go(1);
            Qt.callLater(() => {
                const p = pageItem(1);
                if (p)
                    p.shot(name.substring(4));
            });
            return;
        }
        const home = pageItem(0);
        if (home)
            home.shotEvent(-1, 1);
        switch (name) {
        case "home-event-change":
            go(0);
            // Half-way from the second event's picture to the third's.
            Qt.callLater(() => home.shotEvent(2, 0.5));
            break;
        case "live-home":
        case "home-ready":
            go(0);
            break;
        case "home-updating":
            go(0);
            LaunchModel.force("updating", 0);
            break;
        case "home-launching":
            go(0);
            LaunchModel.force("launching", 0);
            break;
        case "home-launch-steam":
        case "home-launch-mods":
        case "home-launch-server":
        case "home-launch-starting":
            go(0);
            // Through the steps before it too, as a launch does: the finished ones are ticked off.
            LaunchModel.force("launching", 0);
            for (const step of ["steam", "mods", "server", "starting"]) {
                LaunchModel.force("launching-" + step, 0);
                if (name === "home-launch-" + step)
                    break;
            }
            break;
        case "home-running":
            go(0);
            LaunchModel.force("running", 0);
            break;
        case "home-error":
            go(0);
            LaunchModel.force("error", 0);
            break;
        case "home-firstrun":
            go(0);
            GameModel.force("notfound");
            break;
        case "home-collapsed":
            go(0);
            win.collapsed = true;
            break;
        case "home-scrolled":
            go(0);
            Qt.callLater(() => {
                const h = pageItem(0);
                if (h)
                    h.scroller.contentY = Math.max(0, h.scroller.contentHeight - h.scroller.height);
            });
            break;
        case "servers":
            go(1);
            break;
        case "servers-locked":
            // Settings while the hosted server runs: the page cannot be hidden.
            go(4);
            ServerHost.force("running");
            break;
        case "servers-dialog":
            go(1);
            Qt.callLater(() => {
                const p = pageItem(1);
                if (p)
                    p.openAdd();
            });
            break;
        case "live-mods":
        case "mods":
            go(2);
            break;
        case "mods-search":
            go(2);
            Qt.callLater(() => {
                const p = pageItem(2);
                if (p)
                    p.setSearch("hud");
            });
            break;
        case "mods-drop":
            go(2);
            Qt.callLater(() => {
                const p = pageItem(2);
                if (p)
                    p.dropForced = true;
            });
            break;
        case "home-offline":
            go(0);
            HomeFeed.force("offline");
            break;
        case "home-nonews":
            go(0);
            HomeFeed.force("empty");
            break;
        case "home-notice":
            go(0);
            HomeFeed.forceEvents("notice");
            break;
        case "home-noevents":
            go(0);
            HomeFeed.forceEvents("none");
            break;
        case "home-events-offline":
            go(0);
            HomeFeed.forceEvents("offline");
            break;
        case "home-players-down":
            go(0);
            HomeFeed.forcePlayers("unavailable");
            break;
        case "home-players":
            go(0);
            break;
        case "home-players-service":
            go(0);
            HomeFeed.forceHistory("service");
            break;
        case "home-players-hover":
            go(0);
            HomeFeed.forceHistory("service");
            Qt.callLater(() => {
                const p = pageItem(0);
                if (p)
                    p.hoverPlayers();
            });
            break;
        case "home-notes":
            go(0);
            Qt.callLater(() => notes.show(null));
            break;
        case "home-notes-all":
            go(0);
            Qt.callLater(() => {
                notes.show(null);
                notes.setAll(true, false);
            });
            break;
        case "home-notes-min":
            go(0);
            Qt.callLater(() => {
                notes.show(null);
                notes.setAll(false, false);
            });
            break;
        case "settings-general":
            go(4);
            break;
        case "settings-game":
            go(4);
            Qt.callLater(() => pageItem(4).scrollTo(1));
            break;
        case "settings-files":
            go(4);
            Qt.callLater(() => pageItem(4).scrollTo(2));
            break;
        case "settings-graphics":
            go(4);
            Qt.callLater(() => pageItem(4).scrollTo(3));
            break;
        case "settings-graphics-running":
            go(4);
            LaunchModel.force("running", 0);
            Qt.callLater(() => pageItem(4).scrollTo(3));
            break;
        case "settings-integrations":
            go(4);
            Qt.callLater(() => pageItem(4).scrollTo(4));
            break;
        case "tools":
            go(3);
            Qt.callLater(() => {
                const p = pageItem(3);
                if (p)
                    p.shot("");
            });
            break;
        case "tools-clips":
            go(3);
            Qt.callLater(() => {
                const p = pageItem(3);
                if (p)
                    p.shot("clips");
            });
            break;
        case "tools-community":
            go(3);
            Qt.callLater(() => {
                const p = pageItem(3);
                if (p)
                    p.shot("community");
            });
            break;
        case "tools-web":
            go(3);
            Qt.callLater(() => {
                const p = pageItem(3);
                if (p)
                    p.shot("web");
            });
            break;
        case "settings-about":
            go(4);
            Qt.callLater(() => pageItem(4).scrollTo(5));
            break;
        case "toast-error":
            go(4);
            Qt.callLater(() => Data.toast(qsTr("Could not open the folder. Check that it still exists."), "error"));
            break;
        case "toast-info":
            go(0);
            Qt.callLater(() => Data.toast(qsTr("Address copied")));
            break;
        case "settings-reset":
            go(4);
            Qt.callLater(() => pageItem(4).scrollTo(2));
            Qt.callLater(() => pageItem(4).openReset());
            break;
        case "servers-menu":
            go(1);
            Qt.callLater(() => {
                const p = pageItem(1);
                if (p)
                    p.openMenu();
            });
            break;
        case "settings-combo":
            go(4);
            Qt.callLater(() => pageItem(4).scrollTo(1));
            Qt.callLater(() => {
                const p = pageItem(4);
                if (p)
                    p.openCombo();
            });
            break;
        case "focus-controls":
            go(4);
            Qt.callLater(() => pageItem(4).scrollTo(1));
            Qt.callLater(() => {
                const p = pageItem(4);
                if (p)
                    p.focusSlider();
            });
            break;
        case "mods-selected":
        case "mods-focus":
        case "mods-tag":
        case "mods-empty":
        case "mods-confirm":
        case "mods-code":
        case "mods-java":
        case "mods-code-list":
        case "mods-code-ask":
        case "mods-code-error":
        case "mods-code-settings":
        case "mods-issues":
        case "mods-pack-update":
        case "mods-pack-syncing":
        case "mods-pack-report":
        case "mods-pack-error":
        case "mods-help":
        case "mods-preset-save":
        case "mods-preset-menu":
        case "mods-enabled":
        case "mods-disabled":
        case "mods-warning":
        case "mods-combo":
        case "mods-long":
        case "mods-nomatch":
        case "mods-scroll1":
        case "mods-scroll2":
            go(2);
            Qt.callLater(() => {
                const p = pageItem(2);
                if (p)
                    p.shotState(name.substring(5));
            });
            break;
        case "mods-nogame":
            go(2);
            GameModel.force("notfound");
            break;
        case "servers-myserver":
            go(1);
            ServerHost.force("running");
            Qt.callLater(() => {
                const p = pageItem(1);
                if (p)
                    p.showHost = true;
            });
            break;
        case "focus":
            go(1);
            Qt.callLater(() => side.focusItem(1, 1));
            break;
        }
    }

    // Self-test, last part: a website on the Tools page rests while another page shows, and is the same page after.
    Timer {
        id: webTest
        property int step: 0
        property int ticks: 0
        property string resting: ""
        property string kept: ""
        interval: 250
        repeat: true
        onTriggered: {
            const tools = win.pageItem(3);
            const pane = tools.webPane;
            if (++ticks > 80) {
                AppEnv.finishSelftest(false, "the Tools page's website: stuck at step " + step + ", resting '" + resting + "', kept '" + kept + "'");
            } else if (step === 0) {
                win.go(3);
                tools.webTool = tools.webTools[0].id;
                step = 1;
            } else if (step === 1 && pane && pane.pageTitle === "script ran") {
                pane.run("window.kept = 'kept'");
                win.go(0);
                step = 2;
            } else if (step === 2 && !tools.visible) {
                pane.run("String(document.hidden)", r => webTest.resting = String(r));
                if (resting.indexOf("true") >= 0) {
                    win.go(3);
                    step = 3;
                }
            } else if (step === 3 && tools.visible) {
                pane.run("String(window.kept) + document.hidden", r => webTest.kept = String(r));
                // WebKit also counts a window that others cover as hidden, so only the page's own state is checked there.
                if (kept.indexOf(Qt.platform.os === "windows" ? "keptfalse" : "kept") >= 0)
                    step = 4;
            } else if (step === 4) {
                stop();
                AppEnv.finishSelftest(true, "window and " + win.navItems.length + " pages loaded, Qt " + AppEnv.qtVersion + ", web view embedded, a website kept its state while it rested");
            }
        }
    }

    // Self-test driver: skradle --selftest visits every page, checks each loaded, reports, exits.
    property int selftestStep: 0
    property int selftestWait: 0
    property int notesStep: 0
    Timer {
        interval: 250
        repeat: true
        running: AppEnv.selftest && win.selftestStep >= 0
        onTriggered: {
            const i = win.selftestStep;
            if (i === 0 && LaunchModel.state !== "ready") {
                AppEnv.finishSelftest(false, "LaunchModel starts in state '" + LaunchModel.state + "', not 'ready'");
                return;
            }
            if (i === 0 && ["searching", "ready", "notfound"].indexOf(GameModel.state) < 0) {
                AppEnv.finishSelftest(false, "GameModel starts in state '" + GameModel.state + "'");
                return;
            }
            if (i > 0 && !win.pageItem(i - 1)) {
                AppEnv.finishSelftest(false, "page " + (i - 1) + " did not load");
                return;
            }
            if (i >= win.navItems.length) {
                // The bundled release notes open and have at least one version.
                if (win.notesStep === 0) {
                    win.notesStep = 1;
                    notes.show(null);
                    return;
                }
                if (win.notesStep === 1) {
                    win.notesStep = 2;
                    const ok = notes.versions.length > 0 && notes.visible;
                    notes.close();
                    if (!ok) {
                        AppEnv.finishSelftest(false, "the release notes did not open or are empty");
                        return;
                    }
                    return;
                }
                // Last: open "My server" and see whether it embeds a web view or falls back to the browser.
                const servers = win.pageItem(1);
                win.go(1);
                servers.showHost = true;
                win.selftestWait++;
                if ((servers.hostMode === "loading" || (servers.hostMode === "embedded" && servers.hostTitle === "")) && win.selftestWait < 80)
                    return;
                const mode = servers.hostMode;
                const title = servers.hostTitle;
                servers.showHost = false;
                // A website on the Tools page is still the same page after a look at Home, and was told to rest.
                if (mode === "embedded" && title === "script ran") {
                    webTest.start();
                    win.selftestStep = -1;
                    return;
                }
                AppEnv.finishSelftest(mode !== "loading" && (mode !== "embedded" || title === "script ran"), "window and " + win.navItems.length + " pages loaded, Qt " + AppEnv.qtVersion + ", web view backend: " + AppEnv.webViewAvailable + ", my-server view: " + mode + (mode === "embedded" ? " (page title: " + title + ")" : ""));
                return;
            }
            win.go(i);
            win.selftestStep = i + 1;
        }
    }
}
