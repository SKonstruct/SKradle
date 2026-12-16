import QtQuick
import com.skradle.app
import QtQuick.Layouts

// Players online, always open on Home. When the Knight Launcher service answers (asked when this shows) its live
// count and recorded history are shown as they are: the headline with its trend, the 24-hour and all-time peaks, the
// usual busiest hours and three charts (24 hours, 7 days, 30 days). Only when the service cannot be reached is there
// an estimate instead: Steam's counts for Live and Preview times the standalone factor, with a history SKradle records
// on this computer while it is open (see core::player_history).
Card {
    id: panel
    property var players: ({})
    property bool wide: true
    implicitHeight: col.implicitHeight + 2 * Theme.padCompact

    function number(n) {
        return Number(n).toLocaleString(Qt.locale(), "f", 0);
    }
    property var snap: ({})
    readonly property bool fromService: HomeFeed.remoteHistory !== ""
    property real now: Date.now() / 1000
    function load() {
        now = Date.now() / 1000;
        try {
            snap = JSON.parse(fromService ? HomeFeed.remoteHistory : HomeFeed.historyJson(new Date().getTimezoneOffset()));
        } catch (e) {
            snap = ({});
        }
    }
    Connections {
        target: HomeFeed
        function onRemoteHistoryChanged() {
            panel.load();
        }
    }
    function num(n) {
        return n === undefined || n === null ? "–" : Number(n).toLocaleString(Qt.locale(), "f", 0);
    }
    function hourText(h) {
        return h === undefined || h === null ? "–" : (h < 10 ? "0" : "") + h + ":00";
    }
    function weekText(w) {
        return w ? Qt.locale().dayName(w.weekday % 7, Locale.LongFormat) + " " + hourText(w.hour) : "–";
    }
    readonly property string trendText: snap.trend > 0 ? qsTr("Trending up over the last hour.") : snap.trend < 0 ? qsTr("Trending down over the last hour.") : ""

    // Screenshots only: shows the hover marker on the 24-hour chart, as if the pointer were over it.
    function hoverDemo() {
        c24.hoverIndex = Math.floor(c24.points.length * 0.62);
    }

    function refresh() {
        load();
        HomeFeed.refreshHistory(new Date().getTimezoneOffset());
    }
    onVisibleChanged: if (visible)
        refresh()
    Component.onCompleted: if (visible)
        refresh()
    Timer {
        interval: 60000
        repeat: true
        running: panel.visible
        onTriggered: panel.load()
    }

    ColumnLayout {
        id: col
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: Theme.padCompact
        spacing: Theme.s3
        // The Knight Launcher service counts the players itself, so its number is shown as it is. The Steam estimate
        // is only the fallback while the service cannot be reached.
        readonly property bool waiting: HomeFeed.historyState === "unknown"
        GridLayout {
            id: playersGrid
            Layout.fillWidth: true
            columns: panel.wide ? 2 : 1
            columnSpacing: Theme.s5
            rowSpacing: Theme.s1
            RowLayout {
                Layout.fillWidth: true
                spacing: Theme.s2
                readonly property bool known: panel.fromService ? panel.snap.current !== undefined && panel.snap.current !== null : HomeFeed.playersState === "ok" && !col.waiting
                StatusDot {
                    color: parent.known ? Theme.ok : Theme.textTertiary
                    pulse: parent.known
                    Layout.alignment: Qt.AlignVCenter
                }
                Txt {
                    text: !parent.known ? "\u2013" : panel.fromService ? panel.number(panel.snap.current) : qsTr("About %1").arg(panel.number(HomeFeed.players))
                    kind: "heading"
                    numeric: true
                    wrapMode: Text.NoWrap
                }
                Txt {
                    Layout.fillWidth: !parent.known
                    kind: "caption"
                    elide: Text.ElideRight
                    maximumLineCount: 1
                    text: parent.known ? qsTr("players online now") : col.waiting || HomeFeed.playersState === "unknown" ? "" : qsTr("The player count is not available right now.")
                }
                Txt {
                    visible: panel.trendText !== ""
                    kind: "caption"
                    color: Theme.textSecondary
                    elide: Text.ElideRight
                    maximumLineCount: 1
                    text: "\u00b7  " + panel.trendText
                }
                IconButton {
                    visible: !panel.fromService && HomeFeed.playersState === "ok" && !col.waiting
                    size: "sm"
                    glyph: "info"
                    iconSize: 16
                    Layout.rightMargin: Theme.s0
                    tip: qsTr("Steam counts only some of the players, so each Steam count is multiplied by %1 to include players of the standalone client.").arg(Number(panel.players.factor || 1.4).toLocaleString(Qt.locale(), "f", 1))
                }
                Item {
                    Layout.fillWidth: parent.known
                }
            }
            // The numbers on their way: quiet blocks in the places they will take.
            RowLayout {
                Layout.fillWidth: true
                visible: col.waiting || (!panel.fromService && HomeFeed.playersState === "unknown")
                spacing: Theme.s6
                Accessible.ignored: true
                Repeater {
                    model: 2
                    ColumnLayout {
                        spacing: Theme.s1
                        Skeleton {
                            implicitWidth: 96
                            implicitHeight: Theme.s4
                        }
                        Skeleton {
                            implicitWidth: 128
                            implicitHeight: Theme.s3
                        }
                    }
                }
                Item {
                    Layout.fillWidth: true
                }
            }
            // The estimate's two servers, only while it stands in for the service.
            RowLayout {
                Layout.fillWidth: true
                visible: !panel.fromService && !col.waiting && HomeFeed.playersState === "ok"
                spacing: Theme.s6
                Repeater {
                    model: [
                        {
                            label: qsTr("Live"),
                            total: panel.players.liveTotal || 0,
                            steam: panel.players.liveSteam || 0
                        },
                        {
                            label: qsTr("Preview"),
                            total: panel.players.previewTotal || 0,
                            steam: panel.players.previewSteam || 0
                        }
                    ]
                    ColumnLayout {
                        required property var modelData
                        spacing: 0
                        Txt {
                            text: qsTr("About %1").arg(panel.number(modelData.total))
                            kind: "heading"
                            numeric: true
                            wrapMode: Text.NoWrap
                        }
                        Txt {
                            kind: "caption"
                            color: Theme.textSecondary
                            wrapMode: Text.NoWrap
                            text: modelData.label + "  \u00b7  " + qsTr("%1 on Steam").arg(panel.number(modelData.steam))
                        }
                    }
                }
                Item {
                    Layout.fillWidth: true
                }
            }
        }

        Txt {
            Layout.fillWidth: true
            visible: !col.waiting
            kind: "caption"
            paragraph: true
            text: panel.fromService ? qsTr("The Knight Launcher service records the player count of the official server around the clock, so these charts are full from the start. Times are in your time zone.") : qsTr("Each Steam count is multiplied by %1 to include players of the standalone client, so the figures are close to, not exactly, the real numbers. SKradle records a point every few minutes while it is open, so the charts fill in over time. Times are in your time zone.").arg(Number(1.4).toLocaleString(Qt.locale(), "f", 1))
        }

        GridLayout {
            Layout.fillWidth: true
            columns: panel.width > 620 ? 4 : 2
            columnSpacing: Theme.s2
            rowSpacing: Theme.s2
            Repeater {
                model: ([
                        {
                            caption: qsTr("24-hour peak"),
                            value: panel.num(panel.snap.day_peak),
                            hint: ""
                        },
                        {
                            caption: qsTr("Highest recorded"),
                            value: panel.num(panel.snap.all_time_peak ? panel.snap.all_time_peak.n : null),
                            hint: panel.snap.all_time_peak && panel.snap.all_time_peak.t > 0 ? Qt.formatDateTime(new Date(panel.snap.all_time_peak.t * 1000), "d MMM HH:mm") : ""
                        },
                        {
                            caption: qsTr("Usual daily peak"),
                            value: panel.hourText(panel.snap.usual_day_peak_hour),
                            hint: panel.snap.usual_day_peak_hour === undefined || panel.snap.usual_day_peak_hour === null ? qsTr("Needs two days of data.") : ""
                        },
                        {
                            caption: qsTr("Usual weekly peak"),
                            value: panel.weekText(panel.snap.usual_week_peak),
                            hint: panel.snap.usual_week_peak ? "" : qsTr("Needs a week of data.")
                        }
                    ])
                Card {
                    id: stat
                    required property var modelData
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.preferredWidth: 1
                    elevation: 0
                    implicitHeight: statCol.implicitHeight + 2 * Theme.s3
                    Accessible.role: Accessible.StaticText
                    Accessible.name: stat.modelData.caption + ": " + stat.modelData.value
                    ColumnLayout {
                        id: statCol
                        anchors {
                            left: parent.left
                            right: parent.right
                            top: parent.top
                            margins: Theme.s3
                        }
                        spacing: Theme.s0
                        Txt {
                            Layout.fillWidth: true
                            text: stat.modelData.caption
                            kind: "caption"
                            wrapMode: Text.NoWrap
                            elide: Text.ElideRight
                        }
                        Txt {
                            Layout.fillWidth: true
                            text: stat.modelData.value
                            kind: "heading"
                            numeric: true
                            wrapMode: Text.NoWrap
                            elide: Text.ElideRight
                        }
                        Txt {
                            Layout.fillWidth: true
                            visible: text !== ""
                            text: stat.modelData.hint
                            kind: "micro"
                            color: Theme.textSecondary
                            paragraph: true
                        }
                    }
                }
            }
        }
        GridLayout {
            Layout.fillWidth: true
            columns: panel.width > 700 ? 3 : 1
            columnSpacing: Theme.s3
            rowSpacing: Theme.s3
            TimeChart {
                id: c24
                Layout.fillWidth: true
                Layout.preferredWidth: 1
                title: qsTr("Last 24 hours")
                points: panel.snap.day || []
                labels: "hour"
                span: 86400
                now: panel.now
            }
            TimeChart {
                Layout.fillWidth: true
                Layout.preferredWidth: 1
                title: qsTr("Last 7 days")
                points: panel.snap.week || []
                labels: "weekday"
                span: 7 * 86400
                now: panel.now
            }
            TimeChart {
                Layout.fillWidth: true
                Layout.preferredWidth: 1
                title: qsTr("Last 30 days")
                points: panel.snap.month || []
                labels: "date"
                span: 30 * 86400
                now: panel.now
            }
        }
    }
}
