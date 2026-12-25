import QtQuick
import com.skradle.app
import QtQuick.Effects
import QtQuick.Layouts

// The headline of Home. At rest the chosen event's picture stands at the right over slow waves of its own colours, with the
// state, the facts of the next launch and the Launch button at the left and the events below, which take turns. During a
// launch the picture leaves, the waves come forward and the logo moves to the middle of them, winding: it is the only
// progress indicator, because the steps report no percentage. Finished steps are ticked off at the top left. With no
// events the last 24 hours of players take the picture's place.
Card {
    id: root
    property var events: []
    property string eventsState: "unknown"      // unknown | ok | offline | none
    property string savedNote                   // shown when the events are saved ones
    property var timeText: ev => ""
    property bool compact: false
    property bool shown: true
    signal openLink(string url)

    radius: Theme.rLg
    implicitHeight: Theme.hStage + (strip.visible ? strip.implicitHeight : 0)

    readonly property bool rtl: LayoutMirroring.enabled
    readonly property bool canMask: GraphicsInfo.api !== GraphicsInfo.Software
    readonly property bool noEvents: eventsState === "none"

    // --- the launch
    readonly property string st: LaunchModel.state
    readonly property bool busy: st === "updating" || st === "launching"
    readonly property bool atRest: st === "ready" || st === "running"
    // The steps this launch has been through. "preparing" also follows "starting" (waiting for the game's window): the
    // card stays on the later one.
    property var seen: []
    // With no mod on, the mods step has nothing to say.
    readonly property string step: {
        const now = LaunchModel.step;
        if (now === "preparing" && seen.indexOf("starting") >= 0)
            return "starting";
        return now === "mods" && modsOn === 0 ? "preparing" : now;
    }
    function note() {
        if (busy && seen.indexOf(LaunchModel.step) < 0)
            seen = seen.concat(LaunchModel.step);
    }
    onBusyChanged: seen = busy ? [LaunchModel.step] : []
    Connections {
        target: LaunchModel
        function onStepChanged() {
            root.note();
        }
    }
    function done(name) {
        return busy && seen.indexOf(name) >= 0 && step !== name && (name !== "mods" || modsOn > 0);
    }

    readonly property int modsOn: {
        try {
            return JSON.parse(ModsModel.items).filter(m => m.enabled).length;
        } catch (e) {
            return 0;
        }
    }
    readonly property string serverName: Data.serversShown && ServerBook.selectedName !== "" ? ServerBook.selectedName : qsTr("Official server")
    // The launch failed because of Java: offer the fix (the Game section of Settings).
    readonly property bool javaIssue: st === "error" && GameTools.javaProblem !== ""

    // The state in one line; screen readers hear it when it changes.
    readonly property string headline: {
        if (st === "ready")
            return qsTr("Ready to play");
        if (st === "error")
            return qsTr("Could not start the game");
        if (st === "running")
            return qsTr("Game is running");
        switch (step) {
        case "downloading":
            return qsTr("Updating game files");
        case "steam":
            return qsTr("Starting Steam");
        case "mods":
            return qsTr("Applying your mods");
        case "server":
            return qsTr("Choosing the server");
        case "starting":
            return qsTr("Starting the game");
        }
        return qsTr("Getting ready");
    }
    readonly property string detail: {
        if (st === "error")
            return LaunchModel.message;
        if (st === "running")
            return qsTr("The launcher stays open in the background.");
        switch (step) {
        case "downloading":
            // The game's updater usually reports no numbers outside its own window.
            return qsTr("Downloading and verifying game files\u2026") + (LaunchModel.determinate ? " " + Math.round(LaunchModel.progress * 100) + "%" : "");
        case "steam":
            return qsTr("Waiting for it to sign in\u2026");
        case "mods":
            return qsTr("Putting %n mod(s) into the game\u2026", "", modsOn);
        case "server":
            return qsTr("Pointing the game at %1\u2026").arg(serverName);
        case "starting":
            return qsTr("The window opens in a moment\u2026");
        }
        return qsTr("Checking Java and the game's files\u2026");
    }
    onHeadlineChanged: if (shown)
        AppEnv.announce(st === "error" && LaunchModel.message !== "" ? headline + ". " + LaunchModel.message : headline)

    // --- the event on stage, remembered by what it is: a refresh of the feed may move it
    property string picked
    function keyOf(ev) {
        return ev.title + "\n" + ev.link + "\n" + ev.startsAt;
    }
    readonly property int current: {
        const at = events.findIndex(e => keyOf(e) === picked);
        return at >= 0 ? at : Math.max(0, events.findIndex(e => e.image !== ""));
    }
    readonly property var event: events.length > 0 ? events[current] : null

    // Screenshots: the event at `i` (-1: the usual one), its picture having arrived this far.
    function shotEvent(i, progress) {
        picked = i < 0 || i >= events.length ? "" : keyOf(events[i]);
        art.stillAt = progress;
    }

    // --- the events take turns: the next one after `Motion.dwell`, the first one again after the last. Pointing at the
    // picture or the events, or reaching them with the keyboard, holds the one shown; choosing one starts its time anew.
    property bool forward: true
    readonly property bool takesTurns: events.length > 1 && atRest && shown && Window.active && !Motion.reduce && AppEnv.shotDir === ""
    readonly property bool held: overSide.hovered || postBtn.visualFocus || strip.held
    property real elapsed: 1
    function choose(i, onwards) {
        forward = onwards || i > current;
        picked = keyOf(events[i]);
        startTurn();
    }
    function startTurn() {
        turn.stop();
        elapsed = takesTurns ? 0 : 1;
        if (!takesTurns)
            return;
        turn.start();
        if (held)
            turn.pause();
    }
    onTakesTurnsChanged: startTurn()
    onHeldChanged: if (turn.running)
        held ? turn.pause() : turn.resume()
    // As in SKapsule the first one shown is any of them, so that short visits do not always show the same.
    onEventsChanged: if (picked === "" && events.length > 1 && !Motion.reduce && !AppEnv.sample && !AppEnv.selftest && AppEnv.shotDir === "")
        picked = keyOf(events[Math.floor(Math.random() * events.length)])
    NumberAnimation {
        id: turn
        target: root
        property: "elapsed"
        from: 0
        to: 1
        duration: Motion.dwell
        onFinished: root.choose((root.current + 1) % root.events.length, true)
    }

    Item {
        id: stage
        width: parent.width
        height: Theme.hStage
        clip: true
        readonly property int artWidth: Math.min(Math.round(height * 800 / 550), Math.round(width * 0.5))

        EventWave {
            anchors.fill: parent
            colors: root.event ? root.event.colors : []
            running: root.shown && Window.active
            bottomRadius: strip.visible ? 0 : root.radius
        }
        // Two layers of card colour: one always, one that lifts during a launch.
        Rectangle {
            anchors.fill: parent
            topLeftRadius: root.radius
            topRightRadius: root.radius
            bottomLeftRadius: strip.visible ? 0 : root.radius
            bottomRightRadius: bottomLeftRadius
            color: root.fill
            opacity: Theme.veilBase
        }
        Rectangle {
            anchors.fill: parent
            topLeftRadius: root.radius
            topRightRadius: root.radius
            bottomLeftRadius: strip.visible ? 0 : root.radius
            bottomRightRadius: bottomLeftRadius
            color: root.fill
            opacity: root.busy ? 0 : root.st === "error" ? Theme.veil * 0.6 : Theme.veil
            Behavior on opacity {
                NumberAnimation {
                    duration: Motion.morph
                }
            }
        }

        EventArt {
            id: art
            anchors.right: parent.right
            width: stage.artWidth
            height: parent.height
            source: root.event ? root.event.image : ""
            forward: root.forward
            rtl: root.rtl
            topRadius: root.radius
            bottomRadius: strip.visible ? 0 : root.radius
            ground: root.fill
            visible: opacity > 0.01
            opacity: root.atRest ? 1 : 0
            scale: root.busy ? 1.05 : 1
            transformOrigin: root.rtl ? Item.TopLeft : Item.TopRight
            Behavior on opacity {
                NumberAnimation {
                    duration: Motion.morph
                }
            }
            Behavior on scale {
                NumberAnimation {
                    duration: Motion.morph
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: Motion.decel
                }
            }
        }

        // What else the right side shows at rest: an event without a picture in words, or the day's players.
        Item {
            id: side
            anchors.right: parent.right
            width: stage.artWidth
            height: parent.height
            visible: opacity > 0.01
            enabled: root.atRest
            opacity: root.atRest ? 1 : 0
            Behavior on opacity {
                NumberAnimation {
                    duration: Motion.morph
                }
            }
            HoverHandler {
                id: overSide
            }
            ColumnLayout {
                id: words
                // The last event told in words stays while it fades out.
                readonly property bool on: root.event !== null && root.event.image === ""
                property var told: null
                function tell() {
                    if (on)
                        told = root.event;
                }
                Component.onCompleted: tell()
                Connections {
                    target: root
                    function onEventChanged() {
                        words.tell();
                    }
                }
                visible: opacity > 0.01
                opacity: on ? 1 : 0
                Behavior on opacity {
                    NumberAnimation {
                        duration: words.on ? Motion.wave : Motion.slow
                        easing.type: Easing.InOutSine
                    }
                }
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.leftMargin: Theme.s16
                anchors.rightMargin: Theme.s6
                anchors.verticalCenter: parent.verticalCenter
                spacing: Theme.s2
                Txt {
                    Layout.fillWidth: true
                    text: words.told ? words.told.title : ""
                    kind: "heading"
                    maximumLineCount: 2
                    elide: Text.ElideRight
                }
                Txt {
                    Layout.fillWidth: true
                    text: words.told ? words.told.description : ""
                    color: Theme.textOnArt
                    paragraph: true
                    maximumLineCount: 5
                    elide: Text.ElideRight
                }
            }
            Loader {
                anchors.fill: parent
                active: root.noEvents && !PlayerStats.waiting && dayPoints.length >= 3
                readonly property var dayPoints: PlayerStats.snap.day || []
                sourceComponent: Item {
                    TimeChart {
                        id: day
                        anchors.fill: parent
                        stage: true
                        title: qsTr("Last 24 hours")
                        points: PlayerStats.snap.day || []
                        now: PlayerStats.now
                    }
                    Column {
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.margins: Theme.s6
                        visible: PlayerStats.known
                        Txt {
                            anchors.right: parent.right
                            text: PlayerStats.count
                            kind: "display"
                            numeric: true
                            wrapMode: Text.NoWrap
                        }
                        Txt {
                            anchors.right: parent.right
                            text: qsTr("players online now")
                            color: Theme.textSecondary
                            wrapMode: Text.NoWrap
                        }
                    }
                    Txt {
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        anchors.rightMargin: Theme.s10
                        anchors.bottomMargin: Theme.s4
                        kind: "caption"
                        color: Theme.text
                        wrapMode: Text.NoWrap
                        text: day.peak ? qsTr("Last 24 hours, busiest %1 at %2").arg(PlayerStats.number(day.peak[1])).arg(Qt.formatTime(new Date(day.peak[0] * 1000), "HH:mm")) : ""
                    }
                }
            }
            GlassButton {
                id: postBtn
                visible: root.event !== null && root.event.link !== ""
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                anchors.margins: Theme.s4
                behind: art
                glyph: "external"
                tip: qsTr("Read the event post")
                Accessible.name: root.event ? qsTr("%1, opens the article").arg(root.event.title) : tip
                onClicked: root.openLink(root.event.link)
            }
            Rectangle {
                visible: root.eventsState === "offline"
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: Theme.s4
                width: savedText.implicitWidth + 2 * Theme.s3
                height: Theme.hSm
                radius: Theme.rSm
                color: Theme.raised
                Txt {
                    id: savedText
                    anchors.centerIn: parent
                    height: parent.height
                    text: root.savedNote
                    kind: "caption"
                    color: Theme.amberText
                    wrapMode: Text.NoWrap
                    Accessible.role: Accessible.StaticText
                    Accessible.name: text
                }
            }
        }

        // The logo: small in the corner at rest, large on stage while the launcher works or could not.
        Mark {
            id: mark
            property real forward: root.atRest ? 0 : 1
            Behavior on forward {
                NumberAnimation {
                    duration: Motion.morph
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: Motion.standard
                }
            }
            readonly property real from: Theme.s6
            readonly property real to: stage.width * (root.compact ? 0.72 : 0.74) - width / 2
            readonly property real at: from + (to - from) * forward
            transformOrigin: Item.TopLeft
            scale: 0.295 + 0.705 * forward   // 56 px at rest
            x: root.rtl ? stage.width - at - width * scale : at
            y: Theme.s6 + ((stage.height - height) / 2 - Theme.s6) * forward
            gaps: root.busy ? [-120, -40, 40, 120] : root.st === "error" ? [-70, 0, 90, 190] : [0, 0, 0, 0]
            // Still in screenshots, which could catch a piece edge-on.
            winding: root.busy && root.shown && AppEnv.shotDir === ""
            Accessible.role: root.busy ? Accessible.ProgressBar : Accessible.Graphic
            Accessible.name: root.busy ? qsTr("Working") : "SKradle"
        }

        Column {
            anchors.left: parent.left
            anchors.top: parent.top
            anchors.margins: Theme.s6
            spacing: Theme.s1
            Repeater {
                model: [
                    {
                        id: "steam",
                        text: qsTr("Steam is ready")
                    },
                    {
                        id: "mods",
                        text: qsTr("%n mod(s) in place", "", root.modsOn)
                    },
                    {
                        id: "server",
                        text: qsTr("%1 chosen").arg(root.serverName)
                    }
                ]
                Row {
                    id: tick
                    required property var modelData
                    readonly property bool on: root.done(modelData.id)
                    visible: opacity > 0.01
                    opacity: on ? 1 : 0
                    spacing: Theme.s2
                    Behavior on opacity {
                        NumberAnimation {
                            duration: Motion.base
                        }
                    }
                    Icon {
                        anchors.verticalCenter: parent.verticalCenter
                        name: "check"
                        size: 16
                        stroke: 2.2
                        color: Theme.ok
                    }
                    Txt {
                        width: Math.min(implicitWidth, stage.width / 2)
                        text: tick.modelData.text
                        color: Theme.textOnArt
                        wrapMode: Text.NoWrap
                        elide: Text.ElideRight
                        Accessible.role: Accessible.StaticText
                        Accessible.name: text
                    }
                }
            }
        }

        ColumnLayout {
            anchors.left: parent.left
            anchors.bottom: parent.bottom
            anchors.margins: Theme.s6
            width: root.compact ? 340 : 440
            spacing: Theme.s1
            FadeText {
                Layout.fillWidth: true
                kind: root.compact ? "title" : "display"
                maximumLineCount: 2
                text: root.headline
            }
            Flow {
                Layout.fillWidth: true
                visible: root.st === "ready"
                spacing: root.compact ? Theme.s3 : Theme.s4
                FactLink {
                    visible: Data.serversShown
                    glyph: "servers"
                    text: root.serverName
                    Accessible.description: qsTr("Servers")
                    onClicked: Data.navigate(1)
                }
                FactLink {
                    visible: ModsModel.loaded
                    glyph: "mods"
                    text: qsTr("%n mod(s) on", "", root.modsOn)
                    Accessible.description: qsTr("Mods")
                    onClicked: Data.navigate(2)
                }
                FactLink {
                    visible: GameTools.javaVersion !== ""
                    glyph: "coffee"
                    text: qsTr("Java %1").arg(GameTools.javaVersion.split(".")[0])
                    Accessible.description: qsTr("Open Java settings")
                    onClicked: Data.navigateSection(4, 1)
                }
            }
            Txt {
                Layout.fillWidth: true
                Layout.maximumWidth: 360
                visible: root.st !== "ready"
                maximumLineCount: 3
                elide: Text.ElideRight
                text: root.detail
                color: Theme.textOnArt
                Accessible.role: root.st === "error" ? Accessible.AlertMessage : Accessible.StaticText
                Accessible.name: text
            }
            RowLayout {
                Layout.fillWidth: true
                Layout.topMargin: Theme.s4
                spacing: Theme.s2
                LaunchButton {
                    Layout.preferredWidth: root.compact ? 196 : 236
                    Layout.preferredHeight: Theme.hLaunch
                }
                // Alt mode: another client next to the first, with little memory, for a second account.
                SButton {
                    id: altButton
                    visible: root.atRest
                    variant: "ghost"
                    glyph: "plus"
                    text: qsTr("Alt client")
                    Accessible.name: qsTr("Start another client (alt mode)")
                    onClicked: LaunchModel.startAlt(GameModel.selectedPath)
                    Tip {
                        text: qsTr("Start another client (alt mode). It uses little memory, so your main game keeps its speed. Holding Alt or Shift while pressing Launch does the same.")
                        wanted: altButton.hovered
                    }
                }
                SButton {
                    visible: root.javaIssue
                    variant: "ghost"
                    text: qsTr("Open Java settings")
                    onClicked: Data.navigateSection(4, 1)
                }
                Item {
                    Layout.fillWidth: true
                }
            }
        }
    }

    Divider {
        visible: strip.visible
        anchors.top: stage.bottom
        width: parent.width
    }
    EventStrip {
        id: strip
        anchors.top: stage.bottom
        width: parent.width
        visible: !root.noEvents
        loading: root.eventsState === "unknown"
        events: root.events
        currentIndex: root.current
        compact: root.compact
        timeText: root.timeText
        radius: root.radius
        elapsed: root.elapsed
        onPicked: i => root.choose(i)
    }
    // The card's hairline again, over the pictures.
    Rectangle {
        anchors.fill: parent
        radius: root.radius
        color: "transparent"
        border.width: 1
        border.color: Theme.border
    }
}
