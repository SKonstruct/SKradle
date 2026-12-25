import QtQuick
import com.skradle.app
import QtQuick.Controls
import QtQuick.Layouts

// Players online on Home: the count, one chart with a choice of range, and one sentence that says what it shows. Where the
// numbers come from, the peaks and the estimate's parts are behind the info button. `overTime` drops the count and the
// 24 hours, when the launch card shows them (no events). The numbers come from PlayerStats.
Card {
    id: panel
    property bool overTime: false
    property string range: "day"
    readonly property string shownRange: overTime && range === "day" ? "month" : range
    readonly property var snap: PlayerStats.snap
    implicitHeight: col.implicitHeight + 2 * Theme.padCompact

    function hourText(h) {
        return (h < 10 ? "0" : "") + h + ":00";
    }
    function weekText(w) {
        return Qt.locale().dayName(w.weekday % 7, Locale.LongFormat) + " " + hourText(w.hour);
    }
    function dateText(sec) {
        return Qt.formatDate(new Date(sec * 1000), "d MMM");
    }
    readonly property bool hasDaily: snap.usual_day_peak_hour !== undefined && snap.usual_day_peak_hour !== null
    readonly property var record: snap.all_time_peak && snap.all_time_peak.t > 0 ? snap.all_time_peak : null
    readonly property string sentence: {
        const peak = chart.peak;
        if (!chart.enough || !peak)
            return "";
        const n = PlayerStats.number(peak[1]);
        if (shownRange === "day")
            return qsTr("Busiest %1 at %2.").arg(n).arg(Qt.formatTime(new Date(peak[0] * 1000), "HH:mm")) + (hasDaily ? " " + qsTr("Most days it peaks around %1.").arg(hourText(snap.usual_day_peak_hour)) : "");
        if (shownRange === "week")
            return qsTr("Busiest %1 on %2.").arg(n).arg(Qt.locale().dayName(new Date(peak[0] * 1000).getDay(), Locale.LongFormat)) + (snap.usual_week_peak ? " " + qsTr("The usual weekly peak is %1.").arg(weekText(snap.usual_week_peak)) : "");
        return qsTr("Busiest %1 on %2.").arg(n).arg(dateText(peak[0])) + (record ? " " + qsTr("The highest recorded is %1.").arg(PlayerStats.number(record.n)) : "");
    }

    // Screenshots only: shows the hover marker on the chart, as if the pointer were over it.
    function hoverDemo() {
        chart.hoverIndex = Math.floor(chart.points.length * 0.62);
    }
    function closeAbout() {
        about.close();
    }

    onVisibleChanged: if (visible)
        PlayerStats.refresh()
    Component.onCompleted: if (visible)
        PlayerStats.refresh()
    Timer {
        interval: 60000
        repeat: true
        running: panel.visible
        onTriggered: PlayerStats.refresh()
    }

    ColumnLayout {
        id: col
        anchors.fill: parent
        anchors.margins: Theme.padCompact
        spacing: Theme.s2
        RowLayout {
            Layout.fillWidth: true
            Layout.preferredHeight: Theme.hMd
            spacing: Theme.s2
            Txt {
                Layout.fillWidth: true
                visible: panel.overTime
                text: qsTr("Players over time")
                kind: "heading"
                maximumLineCount: 1
                elide: Text.ElideRight
                Accessible.role: Accessible.Heading
                Accessible.name: text
            }
            StatusDot {
                visible: !panel.overTime
                color: PlayerStats.known ? Theme.ok : Theme.textTertiary
                pulse: PlayerStats.known
                Layout.leftMargin: -Theme.s1   // the dot is 9 px in a 16 px box: its edge sits on the card's text line
            }
            Txt {
                visible: !panel.overTime && (PlayerStats.known || PlayerStats.waiting)
                text: PlayerStats.count
                kind: "title"
                numeric: true
                wrapMode: Text.NoWrap
            }
            Txt {
                Layout.fillWidth: true
                visible: !panel.overTime
                kind: PlayerStats.fromService ? "body" : "caption"   // "About 338" and the missing count need the room
                color: Theme.textSecondary
                maximumLineCount: 2
                elide: Text.ElideRight
                text: PlayerStats.known ? qsTr("players online now") : PlayerStats.waiting ? "" : qsTr("The player count is not available right now.")
            }
            Segmented {
                label: qsTr("Chart range")
                model: {
                    const all = [
                        {
                            id: "day",
                            label: qsTr("24 hours")
                        },
                        {
                            id: "week",
                            label: qsTr("7 days")
                        },
                        {
                            id: "month",
                            label: qsTr("30 days")
                        }
                    ];
                    return panel.overTime ? all.slice(1) : all;
                }
                currentId: panel.shownRange
                onPicked: id => panel.range = id
            }
        }
        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true
            implicitHeight: chart.implicitHeight
            TimeChart {
                id: chart
                anchors.fill: parent
                visible: !PlayerStats.waiting
                title: panel.shownRange === "day" ? qsTr("Last 24 hours") : panel.shownRange === "week" ? qsTr("Last 7 days") : qsTr("Last 30 days")
                points: (panel.shownRange === "day" ? panel.snap.day : panel.shownRange === "week" ? panel.snap.week : panel.snap.month) || []
                labels: panel.shownRange === "day" ? "hour" : panel.shownRange === "week" ? "weekday" : "date"
                span: (panel.shownRange === "day" ? 1 : panel.shownRange === "week" ? 7 : 30) * 86400
                now: PlayerStats.now
            }
            Skeleton {
                anchors.fill: parent
                visible: PlayerStats.waiting
                radius: Theme.rSm
                Accessible.ignored: true
            }
        }
        RowLayout {
            Layout.fillWidth: true
            spacing: Theme.s2
            Txt {
                Layout.fillWidth: true
                color: Theme.textSecondary
                text: panel.sentence
                maximumLineCount: 2
                elide: Text.ElideRight
                Accessible.role: Accessible.StaticText
                Accessible.name: text
                Accessible.ignored: text === ""
            }
            IconButton {
                id: aboutBtn
                visible: !PlayerStats.waiting
                size: "sm"
                glyph: "info"
                iconSize: 16
                toggledOn: about.opened
                tip: qsTr("About these numbers")
                onClicked: about.opened ? about.close() : about.open()
            }
        }
    }

    Popup {
        id: about
        parent: aboutBtn
        x: aboutBtn.width - width
        y: -height - Theme.s1
        width: 340
        margins: Theme.s2
        padding: Theme.s4
        closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutsideParent
        background: Card {
            fill: Theme.overlay
            elevation: 2
        }
        contentItem: ColumnLayout {
            spacing: Theme.s2
            Repeater {
                model: {
                    const out = [];
                    if (!PlayerStats.fromService && PlayerStats.known)
                        out.push([qsTr("Live"), qsTr("About %1").arg(PlayerStats.number(PlayerStats.estimate.liveTotal || 0)) + " (" + qsTr("%1 on Steam").arg(PlayerStats.number(PlayerStats.estimate.liveSteam || 0)) + ")"], [qsTr("Preview"), qsTr("About %1").arg(PlayerStats.number(PlayerStats.estimate.previewTotal || 0)) + " (" + qsTr("%1 on Steam").arg(PlayerStats.number(PlayerStats.estimate.previewSteam || 0)) + ")"]);
                    if (panel.record)
                        out.push([qsTr("Highest recorded"), PlayerStats.number(panel.record.n) + " (" + Qt.formatDateTime(new Date(panel.record.t * 1000), "d MMM HH:mm") + ")"]);
                    out.push([qsTr("Usual daily peak"), panel.hasDaily ? panel.hourText(panel.snap.usual_day_peak_hour) : qsTr("Needs two days of data.")]);
                    out.push([qsTr("Usual weekly peak"), panel.snap.usual_week_peak ? panel.weekText(panel.snap.usual_week_peak) : qsTr("Needs a week of data.")]);
                    return out;
                }
                RowLayout {
                    required property var modelData
                    Layout.fillWidth: true
                    spacing: Theme.s3
                    Txt {
                        Layout.fillWidth: true
                        text: parent.modelData[0]
                        color: Theme.textSecondary
                    }
                    Txt {
                        text: parent.modelData[1]
                        numeric: true
                        font.weight: Font.Medium
                        wrapMode: Text.NoWrap
                    }
                }
            }
            Txt {
                Layout.fillWidth: true
                visible: text !== ""
                text: panel.snap.trend > 0 ? qsTr("Trending up over the last hour.") : panel.snap.trend < 0 ? qsTr("Trending down over the last hour.") : ""
            }
            Txt {
                Layout.fillWidth: true
                kind: "caption"
                paragraph: true
                text: PlayerStats.fromService ? qsTr("The Knight Launcher service records the player count of the official server around the clock, so these charts are full from the start. Times are in your time zone.") : qsTr("Each Steam count is multiplied by %1 to include players of the standalone client, so the figures are close to, not exactly, the real numbers. SKradle records a point every few minutes while it is open, so the charts fill in over time. Times are in your time zone.").arg(Number(PlayerStats.estimate.factor || 1.4).toLocaleString(Qt.locale(), "f", 1))
            }
        }
    }
}
