import QtQuick
import com.skradle.app
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Dialogs

// Every setting of the launcher on one scrolling page. Each control writes to the persisted settings and is applied
// the next time the game starts (Graphics, Game and Files) or at once (General, Integrations).
Item {
    id: page

    property alias scroller: sv
    property int currentSection: 0
    readonly property var sections: [secGeneral, secGame, secFiles, secGraphics, secIntegrations, secAbout]
    readonly property var sectionNames: [qsTr("General"), qsTr("Game"), qsTr("Files"), qsTr("Graphics"), qsTr("Integrations"), qsTr("About")]
    // A game that is launching or running locks the options that only apply at start-up and the file operations.
    readonly property bool gameBusy: LaunchModel.state !== "ready" && LaunchModel.state !== "error"
    readonly property bool hasGame: GameModel.selectedPath !== ""
    readonly property int memShown: Settings.memoryMb > 0 ? Settings.memoryMb : (GameModel.detectedMemoryMb > 0 ? GameModel.detectedMemoryMb : 2048)
    readonly property int gutter: width < 1000 - 224 ? Theme.s6 : Theme.s8
    readonly property int memMax: Math.max(GameTools.memoryMaxMb, memShown)

    // The tab the player clicked stays current while the page rests where the jump put it, even when the page is too
    // short to scroll that far (then the bottom would count as the last section).
    property int jumpTarget: -1
    function scrollTo(i) {
        const it = sections[i];
        if (!it)
            return;
        jumpTarget = i;
        const y = it.mapToItem(sv.contentItem, 0, 0).y;
        scrollAnim.stop();
        scrollAnim.to = Math.max(0, Math.min(y - Theme.s4, sv.contentHeight - sv.height));
        scrollAnim.restart();
    }
    function openReset() {
        resetDialog.open();
    }
    function closeReset() {
        resetDialog.close();
    }
    function openCombo() {
        gcCombo.popup.open();
    }
    function closeCombo() {
        gcCombo.popup.close();
    }
    function focusSlider() {
        memSlider.forceActiveFocus(Qt.TabFocusReason);
    }
    function refreshTools() {
        GameTools.refresh(GameModel.selectedPath);
    }

    function updateCurrent() {
        if (jumpTarget >= 0) {
            if (scrollAnim.running || Math.abs(sv.contentY - scrollAnim.to) <= 2) {
                currentSection = jumpTarget;
                return;
            }
            jumpTarget = -1;
        }
        let cur = 0;
        for (let i = 0; i < sections.length; i++) {
            if (sections[i].mapToItem(sv.contentItem, 0, 0).y - 96 <= sv.contentY)
                cur = i;
        }
        if (sv.contentY >= sv.contentHeight - sv.height - 2 && sv.contentHeight > sv.height)
            cur = sections.length - 1;
        currentSection = cur;
    }

    Component.onCompleted: {
        refreshTools();
        GraphicsAgent.check(Settings.graphicsEnabled);
    }
    onVisibleChanged: if (visible) {
        refreshTools();
        GraphicsAgent.check(Settings.graphicsEnabled);
    }
    Connections {
        target: GameModel
        function onSelectedPathChanged() {
            page.refreshTools();
        }
    }
    Connections {
        target: Settings
        function onJavaPathChanged() {
            page.refreshTools();
        }
        function onGraphicsEnabledChanged() {
            GraphicsAgent.check(Settings.graphicsEnabled);
        }
    }
    Connections {
        target: GraphicsAgent
        function onStateChanged() {
            page.refreshTools();
        }
        // A downloaded Java changes whether the agent can run.
        function onJavaStateChanged() {
            if (GraphicsAgent.javaState === "ready")
                page.refreshTools();
        }
    }
    Connections {
        target: GameTools
        function onNoticeSerialChanged() {
            // Errors say what failed and what to do; the engine's own text goes to the log, not the screen.
            const d = GameTools.noticeDetail;
            switch (GameTools.notice) {
            case "reset-done":
                Data.toast(qsTr("The game files are back to the original (%1 changed).").arg(d), "success");
                break;
            case "reset-error":
                console.warn("reset game files:", d);
                Data.toast(qsTr("Could not reset the game files. Close the game and anything using its folder, then try again."), "error");
                break;
            case "folder-error":
                console.warn("open folder:", d);
                Data.toast(qsTr("Could not open the folder. Check that it still exists."), "error");
                break;
            }
        }
    }

    // ---- small building blocks ---------------------------------------------------------------------------------
    component Sep: Divider {
        Layout.leftMargin: Theme.padCard
        Layout.rightMargin: Theme.padCard
    }

    // A combo box whose rows map to setting values. A retranslation hands the box a new model and resets its index,
    // so the index is set again from the setting at start, on a new model and on a change.
    component ValueCombo: SComboBox {
        property var values: []
        property string current
        signal chosen(string value)
        Layout.fillWidth: true
        function sync() {
            currentIndex = Math.max(0, values.indexOf(current));
        }
        onCurrentChanged: sync()
        onValuesChanged: sync()
        onModelChanged: sync()
        Component.onCompleted: sync()
        onActivated: i => chosen(values[i])
    }

    // A Banner inside a section card: indented like the rows. `warn` is the old spelling of kind "warn".
    component Notice: Banner {
        property bool warn: false
        property string icon: "info"
        kind: warn ? "warn" : "info"
        Layout.leftMargin: Theme.padCard
        Layout.rightMargin: Theme.padCard
        Layout.topMargin: Theme.s2
        Layout.bottomMargin: Theme.s2
    }

    function kindLabel(kind) {
        return kind === "steam" ? qsTr("Steam") : kind === "standalone" ? qsTr("Standalone") : qsTr("Custom folder");
    }
    function lastPart(path) {
        const p = path.replace(/[\\/]+$/, "").split(/[\\/]/);
        return p[p.length - 1];
    }
    readonly property var installLabels: {
        const out = [];
        const paths = GameModel.installPaths;
        const kinds = GameModel.installKinds;
        for (let i = 0; i < paths.length; i++)
            out.push(kinds[i] === "custom" ? kindLabel(kinds[i]) + ": " + lastPart(paths[i]) : kindLabel(kinds[i]));
        return out;
    }
    readonly property bool hasCustom: GameModel.installKinds.indexOf("custom") >= 0

    readonly property string javaLine: {
        const p = GameTools.javaProblem;
        if (!hasGame)
            return qsTr("Choose a game install first.");
        if (p === "invalid")
            return qsTr("That path is not a Java runtime.");
        if (p === "tooold")
            return qsTr("That Java is version %1; the game needs %2 or newer.").arg(GameTools.javaFound).arg(GameTools.javaNeeded);
        if (p !== "")
            return GameTools.javaNeeded > 0 ? qsTr("No Java %1 or newer was found.").arg(GameTools.javaNeeded) : qsTr("No Java was found.");
        if (GameTools.javaVersion === "")
            return qsTr("Looking for Java\u2026");
        const where = ({
                game: qsTr("the game's own runtime"),
                managed: qsTr("downloaded by SKradle"),
                env: qsTr("from JAVA_HOME"),
                path: qsTr("found on this computer"),
                custom: qsTr("your choice")
            })[GameTools.javaSource] || "";
        return qsTr("Java %1 (%2)").arg(GameTools.javaVersion).arg(where);
    }
    // One sentence per update state; errors say what to do. Rate limit: GitHub's anonymous limit lifts within the hour.
    readonly property string updateLine: {
        const s = UpdateModel.state;
        if (s === "uptodate")
            return qsTr("You are up to date.");
        if (s === "none")
            return qsTr("No releases yet. You are on the newest build.");
        if (s === "noinstaller")
            return qsTr("Version %1 is out, but not yet for this computer. Try again later.").arg(UpdateModel.version);
        if (s === "available")
            return qsTr("Version %1 is available.").arg(UpdateModel.version);
        if (s === "ready")
            return qsTr("Version %1 is downloaded and ready to install.").arg(UpdateModel.version);
        if (s === "installing")
            return qsTr("The installer is starting. SKradle closes now.");
        if (s !== "error")
            return "";
        const r = UpdateModel.reason;
        if (UpdateModel.failedDuring === "install")
            return qsTr("Could not start the installer. Open the downloaded file from the updates folder yourself.");
        if (r === "ratelimit")
            return qsTr("GitHub is limiting requests from this connection. Try again in about an hour.");
        if (r === "offline")
            return qsTr("Could not reach GitHub. Check your internet connection and try again.");
        if (r === "server")
            return qsTr("GitHub is having trouble right now. Try again in a few minutes.");
        if (r === "malformed")
            return qsTr("GitHub's answer was not understood. Try again later.");
        if (r === "checksum")
            return qsTr("The download did not match its checksum and was discarded. Try again.");
        return UpdateModel.failedDuring === "download" ? qsTr("Could not download the update. Try again.") : qsTr("Could not check for updates. Try again.");
    }
    // The refresh rate of the screen SKradle is on, which is what the frame cap follows by default.
    readonly property int screenHz: Screen.refreshRate > 0 ? Math.round(Screen.refreshRate) : 60
    readonly property bool javaBusy: GraphicsAgent.javaState === "downloading" || GraphicsAgent.javaState === "installing"
    readonly property string javaDownloadLine: GraphicsAgent.javaState === "downloading" ? qsTr("Downloading Java… %1%").arg(Math.round(GraphicsAgent.javaProgress * 100)) : GraphicsAgent.javaState === "installing" ? qsTr("Installing Java…") : GraphicsAgent.javaState === "error" ? (GraphicsAgent.javaReason === "ratelimit" ? qsTr("The download server is limiting requests from this connection. Try again later.") : GraphicsAgent.javaReason === "offline" ? qsTr("Could not reach the download server. Check your internet connection and try again.") : GraphicsAgent.javaReason === "checksum" ? qsTr("The download did not match its checksum and was discarded. Try again.") : qsTr("Could not download Java. Try again.")) : ""
    // The player's Java always wins: downloading another cannot give the agent a runtime.
    readonly property bool customBlocksAgent: GameTools.javaSource === "custom" && !GameTools.agentJavaOk
    readonly property string agentLine: !Settings.graphicsEnabled ? qsTr("Off: the game starts as it ships. Turn it on to see the options; they need Java 24 or newer.") : page.javaDownloadLine !== "" ? page.javaDownloadLine : page.customBlocksAgent ? qsTr("The Java you chose in Settings > Game cannot load the graphics agent (it needs Java 24 or newer with the java.instrument module), so the game starts without it. Choose another Java there, or clear the choice to let SKradle use its own.") : !GameTools.agentJavaOk ? qsTr("Graphics enhancements need Java 24 or newer with the java.instrument module. None was found, so the game starts without them. The game's own runtime cannot load them. SKradle can download one for you.") : GraphicsAgent.state === "checking" || GraphicsAgent.state === "downloading" ? qsTr("Downloading the graphics agent\u2026") : !GameTools.agentInstalled && GraphicsAgent.state === "error" ? (GraphicsAgent.reason === "unpublished" ? qsTr("No graphics agent has been published yet, so these options are saved and take effect once it is.") : GraphicsAgent.reason === "ratelimit" ? qsTr("GitHub is limiting requests from this connection. Try again in about an hour.") : GraphicsAgent.reason === "offline" ? qsTr("Could not reach GitHub. Check your internet connection and try again.") : qsTr("Could not download the graphics agent. It is tried again the next time this page opens.")) : !GameTools.agentInstalled ? qsTr("A suitable Java was found, but the graphics agent is not installed yet, so these options are saved and take effect once it is.") : qsTr("A suitable Java and the graphics agent were found. These options apply the next time the game starts.")

    // ---- header and jump links (fixed) -------------------------------------------------------------------------
    Item {
        id: top
        z: 2
        width: parent.width
        height: topCol.implicitHeight + Theme.s8 + Theme.s4
        Rectangle {
            anchors.fill: parent
            color: Theme.bg
        }
        ColumnLayout {
            id: topCol
            y: Theme.s8
            width: Math.min(Theme.pageMax, top.width - 2 * page.gutter)
            x: (top.width - width) / 2
            spacing: Theme.s4
            PageHeader {
                Layout.fillWidth: true
                title: qsTr("Settings")
                subtitle: qsTr("Every option is saved and used the next time the game starts, unless it says otherwise.")
            }
            Item {
                Layout.fillWidth: true
                implicitHeight: tabsFlow.implicitHeight
                Flow {
                    id: tabsFlow
                    width: parent.width
                    spacing: Theme.s2
                    // The underline slides only from a place the tabs have really been laid out in.
                    onPositioningComplete: if (width > 0 && !underline.ready)
                        Qt.callLater(() => underline.ready = true)
                    Repeater {
                        id: tabsRep
                        model: page.sectionNames
                        SectionTab {
                            required property int index
                            required property string modelData
                            text: modelData
                            current: page.currentSection === index
                            onClicked: page.scrollTo(index)
                        }
                    }
                }
                // One underline that slides to the current tab (and down a row when the tabs wrap).
                Rectangle {
                    id: underline
                    readonly property Item tab: tabsRep.count > 0 ? tabsRep.itemAt(page.currentSection) : null
                    property bool ready: false
                    visible: tab !== null
                    x: tab ? tab.x + Theme.s3 : 0
                    y: tab ? tab.y + tab.height - 2 : 0
                    width: tab ? tab.width - 2 * Theme.s3 : 0
                    height: 2
                    radius: 1
                    color: Theme.accentFg
                    Behavior on x {
                        enabled: underline.ready
                        NumberAnimation {
                            duration: Motion.base
                            easing.type: Easing.BezierSpline
                            easing.bezierCurve: Motion.standard
                        }
                    }
                    Behavior on y {
                        enabled: underline.ready
                        NumberAnimation {
                            duration: Motion.base
                            easing.type: Easing.BezierSpline
                            easing.bezierCurve: Motion.standard
                        }
                    }
                    Behavior on width {
                        enabled: underline.ready
                        NumberAnimation {
                            duration: Motion.base
                            easing.type: Easing.BezierSpline
                            easing.bezierCurve: Motion.standard
                        }
                    }
                }
            }
        }
        Rectangle {
            anchors.bottom: parent.bottom
            width: parent.width
            height: 1
            color: Theme.border
            opacity: sv.contentY > 4 ? 1 : 0
            Behavior on opacity {
                NumberAnimation {
                    duration: Motion.fast
                }
            }
        }
    }

    Flickable {
        id: sv
        anchors.top: top.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        contentWidth: width
        contentHeight: holder.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        ScrollBar.vertical: SScrollBar {}
        onContentYChanged: page.updateCurrent()
        onContentHeightChanged: page.updateCurrent()
        NumberAnimation {
            id: scrollAnim
            target: sv
            property: "contentY"
            duration: Motion.slow
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Motion.standard
        }

        Item {
            id: holder
            width: sv.width
            implicitHeight: col.implicitHeight + Theme.s4 + Theme.s10
            ColumnLayout {
                id: col
                y: Theme.s4
                width: Math.min(Theme.pageMax, holder.width - 2 * page.gutter)
                x: (holder.width - width) / 2
                spacing: Theme.gapSection

                // ---- General ----------------------------------------------------------------------------------
                SettingsSection {
                    id: secGeneral
                    title: qsTr("General")
                    SettingRow {
                        label: qsTr("Appearance")
                        ValueCombo {
                            values: ["system", "light", "dark"]
                            model: [qsTr("Follow the system"), qsTr("Light"), qsTr("Dark")]
                            current: Settings.theme
                            onChosen: v => Settings.theme = v
                            Accessible.name: qsTr("Appearance")
                        }
                    }
                    Sep {}
                    SettingRow {
                        label: qsTr("Language")
                        ValueCombo {
                            // Each language is named in itself. Add a catalogue in i18n/ (i18n/update.sh) and a row here.
                            // A language whose catalogue is not finished shows English for what is missing.
                            values: ["system", "en", "ar", "de", "es", "et", "fr", "it", "ja", "pl", "pt_BR", "ru", "zh_CN", "zh_TW"]
                            model: [qsTr("Follow the system"), "English", "\u0627\u0644\u0639\u0631\u0628\u064A\u0629", "Deutsch", "Espa\u00F1ol", "Eesti", "Fran\u00E7ais", "Italiano", "\u65E5\u672C\u8A9E", "Polski", "Portugu\u00EAs (Brasil)", "\u0420\u0443\u0441\u0441\u043A\u0438\u0439", "\u7B80\u4F53\u4E2D\u6587", "\u7E41\u9AD4\u4E2D\u6587"]
                            current: Settings.language
                            onChosen: v => Settings.language = v
                            Accessible.name: qsTr("Language")
                        }
                    }
                    Sep {}
                    SettingRow {
                        label: qsTr("Reduce motion")
                        hint: qsTr("Turns off sliding and fading animations.")
                        Item {
                            Layout.fillWidth: true
                        }
                        SSwitch {
                            checked: Settings.reduceMotion
                            onToggled: Settings.reduceMotion = checked
                            Accessible.name: qsTr("Reduce motion")
                        }
                    }
                    Sep {}
                    SettingRow {
                        id: serversRow
                        // The hosted server's controls are on that page. The host is only looked at (and made) while it shows.
                        readonly property bool hosting: Data.serversShown && ["starting", "running", "stopping", "busy"].includes(ServerHost.state)
                        label: qsTr("Show the Servers page")
                        hint: hosting ? qsTr("Can't be hidden while your server is running or busy. Stop it on the Servers page first.") : qsTr("Play on private servers or run your own. While this is off, the game uses the official server.")
                        Item {
                            Layout.fillWidth: true
                        }
                        SSwitch {
                            enabled: !serversRow.hosting
                            checked: Data.serversShown
                            onToggled: Settings.showServers = checked
                            Accessible.name: qsTr("Show the Servers page")
                        }
                    }
                    Sep {}
                    SettingRow {
                        label: qsTr("Hide the launcher while the game runs")
                        hint: qsTr("It comes back when the game exits.")
                        Item {
                            Layout.fillWidth: true
                        }
                        SSwitch {
                            checked: Settings.minimizeWhilePlaying
                            onToggled: Settings.minimizeWhilePlaying = checked
                            Accessible.name: qsTr("Hide the launcher while the game runs")
                        }
                    }
                    Sep {}
                    SettingRow {
                        label: qsTr("Show a tray icon")
                        hint: qsTr("Open or quit SKradle from the system tray (the menu bar on macOS). With it, the launcher disappears completely while the game runs.")
                        Item {
                            Layout.fillWidth: true
                        }
                        SSwitch {
                            checked: Settings.trayIcon
                            onToggled: Settings.trayIcon = checked
                            Accessible.name: qsTr("Show a tray icon")
                        }
                    }
                    Sep {}
                    SettingRow {
                        label: qsTr("Update automatically")
                        hint: qsTr("A moment after it starts, SKradle updates the mods it installed (SirDank\u2019s Modpack and code mods) and downloads a newer SKradle in the background. You choose when to install that. \"Check for updates\" in About works either way.")
                        Item {
                            Layout.fillWidth: true
                        }
                        SSwitch {
                            checked: Settings.autoUpdate
                            onToggled: Settings.autoUpdate = checked
                            Accessible.name: qsTr("Update automatically")
                        }
                    }
                    Sep {}
                    SettingRow {
                        label: qsTr("Send crash reports")
                        hint: qsTr("Error reports contain no names, folders or addresses.")
                        Item {
                            Layout.fillWidth: true
                        }
                        SSwitch {
                            checked: Settings.crashReports
                            onToggled: Settings.crashReports = checked
                            Accessible.name: qsTr("Send crash reports")
                        }
                    }
                }

                // ---- Game -------------------------------------------------------------------------------------
                SettingsSection {
                    id: secGame
                    title: qsTr("Game")
                    SettingRow {
                        label: qsTr("Game install")
                        hint: page.hasGame ? qsTr("Which copy of Spiral Knights SKradle starts.") : qsTr("No Spiral Knights install was found.")
                        SComboBox {
                            id: installBox
                            Layout.fillWidth: true
                            enabled: GameModel.installPaths.length > 0
                            model: page.installLabels
                            function sync() {
                                currentIndex = Math.max(0, GameModel.installPaths.indexOf(GameModel.selectedPath));
                            }
                            Component.onCompleted: sync()
                            onModelChanged: sync()
                            Connections {
                                target: GameModel
                                function onSelectedPathChanged() {
                                    installBox.sync();
                                }
                            }
                            onActivated: i => GameModel.select(GameModel.installPaths[i])
                            Accessible.name: qsTr("Game install")
                        }
                    }
                    RowLayout {
                        Layout.fillWidth: true
                        Layout.leftMargin: Theme.padCard
                        Layout.rightMargin: Theme.padCard
                        Layout.bottomMargin: Theme.s3
                        spacing: Theme.s4
                        visible: page.hasGame
                        ColumnLayout {
                            Layout.fillWidth: true
                            Layout.preferredWidth: 0
                            spacing: Theme.s1
                            Txt {
                                Layout.fillWidth: true
                                text: qsTr("Folder: %1").arg(GameModel.selectedPath)
                                kind: "caption"
                                mono: true
                                elide: Text.ElideMiddle
                                wrapMode: Text.NoWrap
                            }
                            Txt {
                                Layout.fillWidth: true
                                text: GameModel.gameVersion !== "" ? qsTr("Game version: %1").arg(GameModel.gameVersion) : qsTr("Game version: unknown")
                                kind: "caption"
                            }
                        }
                    }
                    RowLayout {
                        Layout.fillWidth: true
                        Layout.leftMargin: Theme.padCard
                        Layout.rightMargin: Theme.padCard
                        Layout.bottomMargin: Theme.s3
                        spacing: Theme.s2
                        SButton {
                            text: qsTr("Add a folder\u2026")
                            glyph: "plus"
                            onClicked: folderDialog.open()
                        }
                        SButton {
                            text: qsTr("Forget the custom folder")
                            visible: page.hasCustom
                            onClicked: GameModel.forgetCustom()
                        }
                        SButton {
                            text: qsTr("Open game folder")
                            glyph: "folder"
                            enabled: page.hasGame
                            onClicked: GameTools.openFolder(GameModel.selectedPath)
                        }
                        Item {
                            Layout.fillWidth: true
                        }
                    }
                    Sep {}
                    SettingRow {
                        label: qsTr("Java")
                        hint: qsTr("Leave empty to let SKradle choose. A path to a Java folder or its java program overrides that.")
                        STextField {
                            id: javaField
                            Layout.fillWidth: true
                            placeholderText: qsTr("Automatic")
                            onEditingFinished: Settings.javaPath = text.trim()
                            // Typing and "Browse…" both change the text; the setting is the source of truth.
                            Component.onCompleted: text = Settings.javaPath
                            Connections {
                                target: Settings
                                function onJavaPathChanged() {
                                    if (javaField.text.trim() !== Settings.javaPath)
                                        javaField.text = Settings.javaPath;
                                }
                            }
                            Accessible.name: qsTr("Java path")
                        }
                        SButton {
                            text: qsTr("Browse\u2026")
                            onClicked: javaDialog.open()
                        }
                    }
                    Notice {   // one banner for Java: what is in use, and whether it can run the graphics agent
                        text: GameTools.javaProblem !== "" || !page.hasGame || GameTools.javaVersion === "" || !Settings.graphicsEnabled ? page.javaLine : GameTools.agentJavaOk ? qsTr("%1. Supports the graphics agent.").arg(page.javaLine) : qsTr("%1. Too old for the graphics agent, which needs Java 24 or newer.").arg(page.javaLine)
                        kind: page.hasGame && GameTools.javaProblem !== "" ? "warn" : page.hasGame && GameTools.javaVersion !== "" && Settings.graphicsEnabled && GameTools.agentJavaOk ? "success" : "info"
                    }
                    Sep {}
                    SettingRow {
                        label: qsTr("Memory")
                        hint: qsTr("Megabytes the game may use (its heap limit).")
                        Layout.bottomMargin: Theme.s0
                        Item {
                            Layout.fillWidth: true
                        }
                        SSpinBox {
                            from: GameTools.memoryMinMb
                            to: page.memMax
                            stepSize: 256
                            editable: true
                            onValueModified: Settings.memoryMb = value
                            Binding on value {
                                value: page.memShown
                            }
                            Accessible.name: qsTr("Memory in megabytes, exact value")
                        }
                    }
                    SSlider {
                        id: memSlider
                        Layout.fillWidth: true
                        Layout.leftMargin: Theme.padCard
                        Layout.rightMargin: Theme.padCard
                        from: GameTools.memoryMinMb
                        to: page.memMax
                        stepSize: 256
                        snapMode: SSlider.SnapAlways
                        onMoved: Settings.memoryMb = Math.round(value)
                        Binding on value {
                            value: page.memShown
                        }
                        Accessible.name: qsTr("Memory in megabytes")
                    }
                    RowLayout {
                        Layout.fillWidth: true
                        Layout.leftMargin: Theme.padCard
                        Layout.rightMargin: Theme.padCard
                        Layout.bottomMargin: Theme.s3
                        spacing: Theme.s3
                        Txt {
                            Layout.fillWidth: true
                            Layout.preferredWidth: 0
                            kind: "caption"
                            text: {
                                const parts = [];
                                if (GameModel.detectedMemoryMb > 0)
                                    parts.push(qsTr("The game's own setting: %1 MB").arg(GameModel.detectedMemoryMb));
                                if (GameTools.totalMemoryMb > 0)
                                    parts.push(qsTr("This computer has %1 MB").arg(GameTools.totalMemoryMb));
                                parts.push(Settings.memoryMb > 0 ? qsTr("Your choice: %1 MB").arg(Settings.memoryMb) : qsTr("You have not changed it, so the game keeps its own setting."));
                                return parts.join("  \u00B7  ");
                            }
                        }
                        SButton {
                            variant: "ghost"
                            text: qsTr("Use the game's setting")
                            visible: Settings.memoryMb > 0
                            onClicked: Settings.memoryMb = 0
                        }
                    }
                    Sep {}
                    SettingRow {
                        label: qsTr("Garbage collector")
                        hint: qsTr("How the Java runtime frees memory. Default leaves the game's own choice.")
                        ValueCombo {
                            id: gcCombo
                            values: ["default", "g1", "zgc", "parallel", "serial"]
                            model: [qsTr("Default"), qsTr("G1"), qsTr("ZGC"), qsTr("Parallel"), qsTr("Serial")]
                            current: Settings.collector
                            onChosen: v => Settings.collector = v
                            Accessible.name: qsTr("Garbage collector")
                        }
                    }
                    Sep {}
                    SettingRow {
                        label: qsTr("Extra Java arguments")
                        hint: qsTr("Added last, so they win over the options above. Separate with spaces; quote values that contain spaces.")
                        STextField {
                            id: argsField
                            Layout.fillWidth: true
                            placeholderText: qsTr("None")
                            onEditingFinished: Settings.extraJvmArgs = text.trim()
                            Component.onCompleted: text = Settings.extraJvmArgs
                            Connections {
                                target: Settings
                                function onExtraJvmArgsChanged() {
                                    if (argsField.text.trim() !== Settings.extraJvmArgs)
                                        argsField.text = Settings.extraJvmArgs;
                                }
                            }
                            Accessible.name: qsTr("Extra Java arguments")
                        }
                    }
                    Notice {
                        text: qsTr("Memory, collector and arguments are used when SKradle starts the game itself. A launch that first updates the game runs the game's own updater, which uses the game's own settings (only the memory limit is passed on).")
                    }
                }

                // ---- Files ------------------------------------------------------------------------------------
                SettingsSection {
                    id: secFiles
                    title: qsTr("Files")
                    SettingRow {
                        label: qsTr("Sort mods automatically")
                        hint: qsTr("Puts the mods in the best order by itself: the ones that change the most files go first, so a small, targeted mod wins over a broad one when both change the same file. Turn it off to order the mods yourself on the Mods page; your order then stays as it is.")
                        Item {
                            Layout.fillWidth: true
                        }
                        SSwitch {
                            checked: ModsModel.autoSort
                            onToggled: ModsModel.useAutoSort(checked)
                            Accessible.name: qsTr("Sort mods automatically")
                        }
                    }
                    Sep {}
                    SettingRow {
                        label: qsTr("File cleaning")
                        hint: qsTr("Cleans the game files whenever a mod is added, changed, removed or switched on or off: the files mods changed are put back to the game's originals first, so nothing of a removed mod is left. Turn it off only to keep changes made by other tools.")
                        Item {
                            Layout.fillWidth: true
                        }
                        SSwitch {
                            checked: Settings.fileCleaning
                            onToggled: Settings.fileCleaning = checked
                            Accessible.name: qsTr("File cleaning")
                        }
                    }
                    Sep {}
                    SettingRow {
                        label: qsTr("File purging")
                        hint: qsTr("Also removes the extra files that earlier mods added to the game folder (files the game itself does not have), before the mods are applied again. Only files SKradle recorded itself are removed, never anything else.")
                        Item {
                            Layout.fillWidth: true
                        }
                        SSwitch {
                            checked: Settings.filePurging
                            onToggled: Settings.filePurging = checked
                            Accessible.name: qsTr("File purging")
                        }
                    }
                    Sep {}
                    SettingRow {
                        label: qsTr("Reset game files")
                        hint: qsTr("Puts the game back to its original, unmodified state: every mod's changes and the files mods added are removed, and the game's loose files are rebuilt from its own data. Works offline and downloads nothing. Your mods folder and settings stay, and your mods are applied again the next time you launch.")
                        Item {
                            Layout.fillWidth: true
                        }
                        SButton {
                            variant: "danger"
                            glyph: "refresh"
                            text: GameTools.busy ? qsTr("Working\u2026") : qsTr("Reset game files\u2026")
                            enabled: page.hasGame && !page.gameBusy && !GameTools.busy
                            onClicked: resetDialog.open()
                        }
                    }
                    Notice {
                        visible: page.gameBusy
                        warn: true
                        text: qsTr("The game is starting or running. Close it to change game files.")
                    }
                }

                // ---- Graphics ---------------------------------------------------------------------------------
                SettingsSection {
                    id: secGraphics
                    title: qsTr("Graphics")
                    SettingRow {
                        label: qsTr("Enable graphics enhancements")
                        hint: qsTr("Adds SKradle's graphics agent to the game. Off by default.")
                        Item {
                            Layout.fillWidth: true
                        }
                        SSwitch {
                            checked: Settings.graphicsEnabled
                            onToggled: {
                                Settings.graphicsEnabled = checked;
                                if (checked && !GameTools.agentJavaOk && !page.customBlocksAgent && !page.javaBusy)
                                    javaDownloadDialog.open();
                            }
                            Accessible.name: qsTr("Enable graphics enhancements")
                        }
                    }
                    Notice {
                        text: page.agentLine
                        warn: Settings.graphicsEnabled && !GameTools.agentJavaOk
                    }
                    RowLayout {
                        visible: Settings.graphicsEnabled && !GameTools.agentJavaOk && !page.customBlocksAgent && !page.javaBusy
                        Layout.fillWidth: true
                        Layout.leftMargin: Theme.padCard
                        Layout.rightMargin: Theme.padCard
                        Layout.bottomMargin: Theme.s2
                        Item {
                            Layout.fillWidth: true
                        }
                        SButton {
                            text: GraphicsAgent.javaState === "error" ? qsTr("Try again") : qsTr("Download Java")
                            glyph: "download"
                            Accessible.name: qsTr("Download Java for the graphics enhancements")
                            onClicked: javaDownloadDialog.open()
                        }
                    }
                    Notice {
                        visible: LaunchModel.state === "running"
                        warn: true
                        text: qsTr("The game is running. Close it to change rendering options.")
                    }
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 0
                        enabled: LaunchModel.state !== "running" && Settings.graphicsEnabled
                        // Hidden while the master switch is off (a fade, then the layout closes: no height animation).
                        visible: opacity > 0.01
                        opacity: !Settings.graphicsEnabled ? 0 : LaunchModel.state === "running" ? 0.5 : 1
                        Behavior on opacity {
                            NumberAnimation {
                                duration: Motion.base
                            }
                        }
                        SettingRow {
                            label: qsTr("Render scale")
                            hint: qsTr("Lower values trade sharpness for speed.")
                            SSlider {
                                id: scale
                                Layout.fillWidth: true
                                from: 50
                                to: 200
                                onMoved: Settings.renderScale = Math.round(value)
                                // A Binding element keeps following the setting (a clamp, a reload) after the player has moved the handle.
                                Binding on value {
                                    value: Settings.renderScale
                                }
                                Accessible.name: qsTr("Render scale")
                            }
                            Txt {
                                Layout.preferredWidth: Theme.s12
                                horizontalAlignment: Text.AlignRight
                                text: Math.round(scale.value) + "%"
                                numeric: true
                                wrapMode: Text.NoWrap
                            }
                            IconButton {
                                glyph: "undo"
                                size: "sm"
                                tip: qsTr("Reset to default")
                                enabled: Settings.renderScale !== 100
                                onClicked: Settings.renderScale = 100
                            }
                        }
                        Sep {}
                        SettingRow {
                            label: qsTr("Sharpening")
                            hint: qsTr("Crisper edges after scaling.")
                            SSlider {
                                id: sharp
                                Layout.fillWidth: true
                                from: 0
                                to: 100
                                onMoved: Settings.sharpening = Math.round(value)
                                Binding on value {
                                    value: Settings.sharpening
                                }
                                Accessible.name: qsTr("Sharpening")
                            }
                            Txt {
                                Layout.preferredWidth: Theme.s12
                                horizontalAlignment: Text.AlignRight
                                text: Math.round(sharp.value)
                                numeric: true
                                wrapMode: Text.NoWrap
                            }
                            IconButton {
                                glyph: "undo"
                                size: "sm"
                                tip: qsTr("Reset to default")
                                enabled: Settings.sharpening !== 0
                                onClicked: Settings.sharpening = 0
                            }
                        }
                        Sep {}
                        SettingRow {
                            label: qsTr("Sharp HUD")
                            hint: qsTr("Draw the interface at full resolution.")
                            Item {
                                Layout.fillWidth: true
                            }
                            SSwitch {
                                checked: Settings.sharpHud
                                onToggled: Settings.sharpHud = checked
                                Accessible.name: qsTr("Sharp HUD")
                            }
                        }
                        Sep {}
                        SettingRow {
                            label: qsTr("Shader effects")
                            hint: qsTr("Experimental. Ambient occlusion, bloom and colour grading on the 3D scene.")
                            Item {
                                Layout.fillWidth: true
                            }
                            SSwitch {
                                checked: Settings.shaderEffects
                                onToggled: Settings.shaderEffects = checked
                                Accessible.name: qsTr("Shader effects")
                            }
                        }
                        Sep {}
                        SettingRow {
                            label: qsTr("Shader quality")
                            hint: qsTr("Higher levels look better and need a faster graphics card.")
                            ValueCombo {
                                enabled: Settings.shaderEffects
                                values: ["0", "1", "2", "3"]
                                model: [qsTr("Low"), qsTr("Medium"), qsTr("High"), qsTr("Ultra")]
                                current: String(Settings.shaderQuality)
                                onChosen: v => Settings.shaderQuality = Number(v)
                                Accessible.name: qsTr("Shader quality")
                            }
                        }
                        Sep {}
                        SettingRow {
                            label: qsTr("FPS counter")
                            Item {
                                Layout.fillWidth: true
                            }
                            SSwitch {
                                checked: Settings.showFps
                                onToggled: Settings.showFps = checked
                                Accessible.name: qsTr("FPS counter")
                            }
                        }
                        Sep {}
                        SettingRow {
                            label: qsTr("Frame generation")
                            hint: qsTr("Experimental. Draws extra frames to reach the frame cap, by default the screen's own refresh rate.")
                            Item {
                                Layout.fillWidth: true
                            }
                            SSpinBox {
                                from: 30
                                to: 360
                                editable: true
                                enabled: Settings.frameGenMode === 1
                                // The setting 0 follows the screen: the box shows that screen's own rate (120 on a 120 Hz screen),
                                // and choosing exactly that rate puts the setting back to "follow the screen".
                                onValueModified: Settings.targetFps = value === page.screenHz ? 0 : value
                                Binding on value {
                                    value: Settings.targetFps === 0 ? page.screenHz : Settings.targetFps
                                }
                                Accessible.name: qsTr("Frame cap")
                            }
                            IconButton {
                                glyph: "undo"
                                size: "sm"
                                tip: qsTr("Reset the frame cap to the screen's refresh rate")
                                enabled: Settings.frameGenMode === 1 && Settings.targetFps !== 0
                                onClicked: Settings.targetFps = 0
                            }
                            SSwitch {
                                checked: Settings.frameGenMode === 1
                                onToggled: Settings.frameGenMode = checked ? 1 : 0
                                Accessible.name: qsTr("Frame generation")
                            }
                        }
                    }
                }

                // ---- Integrations -----------------------------------------------------------------------------
                SettingsSection {
                    id: secIntegrations
                    title: qsTr("Integrations")
                    SettingRow {
                        label: qsTr("Discord Rich Presence")
                        hint: AppEnv.discordConfigured ? qsTr("Shows in Discord that you are playing Spiral Knights, and for how long. Off by default; Discord must be running.") : qsTr("Not available in this build.")
                        Item {
                            Layout.fillWidth: true
                        }
                        SSwitch {
                            checked: Settings.discordPresence
                            enabled: AppEnv.discordConfigured
                            onToggled: Settings.discordPresence = checked
                            Accessible.name: qsTr("Discord Rich Presence")
                        }
                    }
                }

                // ---- About ------------------------------------------------------------------------------------
                SettingsSection {
                    id: secAbout
                    title: qsTr("About")
                    RowLayout {
                        Layout.fillWidth: true
                        Layout.leftMargin: Theme.padCard
                        Layout.rightMargin: Theme.padCard
                        Layout.topMargin: Theme.s3
                        Layout.bottomMargin: Theme.s3
                        spacing: Theme.s5
                        Logo {
                            tile: false
                            size: 64
                            Layout.alignment: Qt.AlignVCenter
                        }
                        ColumnLayout {
                            Layout.fillWidth: true
                            Layout.preferredWidth: 0
                            spacing: Theme.s1
                            Txt {
                                Layout.fillWidth: true
                                text: "SKradle"
                                kind: "heading"
                                font.family: Theme.titleFamily
                                font.weight: Font.Medium
                            }
                            Txt {
                                Layout.fillWidth: true
                                text: qsTr("Version %1  \u00B7  Qt %2").arg(AppEnv.version).arg(AppEnv.qtVersion)
                                kind: "caption"
                            }
                            Txt {
                                Layout.fillWidth: true
                                kind: "caption"
                                visible: text !== ""
                                color: UpdateModel.state === "error" ? Theme.danger : Theme.textSecondary
                                text: page.updateLine
                            }
                        }
                        SButton {
                            Layout.alignment: Qt.AlignVCenter
                            highlighted: UpdateModel.state === "available" || UpdateModel.state === "ready"
                            enabled: UpdateModel.state !== "checking" && UpdateModel.state !== "downloading"
                            glyph: UpdateModel.state === "available" || UpdateModel.state === "downloading" ? "download" : "refresh"
                            text: UpdateModel.state === "checking" ? qsTr("Checking\u2026") : UpdateModel.state === "available" ? qsTr("Download %1").arg(UpdateModel.version) : UpdateModel.state === "downloading" ? qsTr("Downloading\u2026 %1%").arg(Math.round(UpdateModel.progress * 100)) : UpdateModel.state === "ready" ? qsTr("Install and restart") : qsTr("Check for updates")
                            onClicked: {
                                const s = UpdateModel.state;
                                if (s === "available")
                                    UpdateModel.download();
                                else if (s === "ready")
                                    UpdateModel.install();
                                else
                                    UpdateModel.check();
                            }
                        }
                    }
                    Notice {
                        text: qsTr("Unofficial fan project. Not affiliated with Grey Havens. Spiral Knights \u00A9 Grey Havens, LLC.")
                    }
                    Flow {
                        Layout.fillWidth: true
                        Layout.leftMargin: Theme.padCard
                        Layout.rightMargin: Theme.padCard
                        Layout.bottomMargin: Theme.s3
                        spacing: Theme.s2
                        SButton {
                            text: qsTr("Release notes")
                            glyph: "info"
                            onClicked: Data.releaseNotes()
                        }
                        SButton {
                            text: qsTr("SKradle on GitHub")
                            glyph: "github"
                            onClicked: Qt.openUrlExternally("https://github.com/SKonstruct/SKradle")
                        }
                        SButton {
                            text: qsTr("Buy me a coffee")
                            glyph: "coffee"
                            onClicked: Qt.openUrlExternally("https://buymeacoffee.com/sirdankk")
                        }
                        SButton {
                            text: qsTr("Open app folder")
                            glyph: "folder"
                            onClicked: Logs.openAppFolder()
                        }
                        SButton {
                            text: qsTr("Copy log path")
                            glyph: "copy"
                            onClicked: {
                                Logs.copyPath();
                                Data.toast(qsTr("Log path copied"), "info");
                            }
                        }
                    }
                }
            }
        }
    }

    FileDialog {
        id: javaDialog
        title: qsTr("Choose a Java runtime")
        onAccepted: Settings.javaPath = AppEnv.localPath(selectedFile)
    }
    FolderDialog {
        id: folderDialog
        title: qsTr("Choose the Spiral Knights folder")
        onAccepted: GameModel.addCustomFolder(selectedFolder)
    }
    ConfirmDialog {
        id: javaDownloadDialog
        title: qsTr("Download Java?")
        message: qsTr("The graphics enhancements need Java 25, and none was found on this computer. SKradle can download it now: about 50 MB from Eclipse Adoptium (Temurin), kept in SKradle's own folder and used only for the game. Nothing else on this computer is changed.")
        confirmText: qsTr("Download Java")
        onConfirmed: GraphicsAgent.installJava()
    }
    ConfirmDialog {
        id: resetDialog
        title: qsTr("Reset game files?")
        message: qsTr("This puts the game in %1 back to its original state: the changes of every mod are removed and the game's loose files are rebuilt from its own data. Nothing is downloaded. Your mods folder and your settings are not touched, and your mods are applied again the next time you launch.").arg(GameModel.selectedPath)
        confirmText: qsTr("Reset game files")
        danger: true
        onConfirmed: GameTools.resetGameFiles(GameModel.selectedPath)
    }
}
