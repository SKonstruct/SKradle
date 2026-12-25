pragma Singleton
import QtQuick
import com.skradle.app

// The one player count of the app and its history. The Knight Launcher service counts the players itself, so its number is
// shown as it is; only while it cannot be reached is there an estimate instead (Steam's counts for Live and Preview times
// the standalone factor, with a history SKradle records on this computer; see core::player_history).
QtObject {
    id: root
    readonly property bool fromService: HomeFeed.remoteHistory !== ""
    // Nothing has answered yet: placeholders, never the estimate.
    readonly property bool waiting: HomeFeed.historyState === "unknown" || (!fromService && HomeFeed.playersState === "unknown")
    readonly property bool known: fromService ? snap.current !== undefined && snap.current !== null : HomeFeed.playersState === "ok" && !waiting
    readonly property string count: !known ? "\u2013" : fromService ? number(snap.current) : qsTr("About %1").arg(number(HomeFeed.players))

    property int tick: 0
    readonly property real now: {
        root.tick;
        HomeFeed.remoteHistory;
        return Date.now() / 1000;
    }
    readonly property var snap: {
        root.tick;
        try {
            return JSON.parse(fromService ? HomeFeed.remoteHistory : HomeFeed.historyJson(new Date().getTimezoneOffset()));
        } catch (e) {
            return ({});
        }
    }
    readonly property var estimate: {
        try {
            return JSON.parse(HomeFeed.playersJson);
        } catch (e) {
            return ({});
        }
    }

    function refresh() {
        tick++;
        HomeFeed.refreshPlayers();
        HomeFeed.refreshHistory(new Date().getTimezoneOffset());
    }
    function number(n) {
        // Qt.locale() does not signal a change of language; Qt.uiLanguage does.
        return Qt.uiLanguage.length >= 0 ? Number(n).toLocaleString(Qt.locale(), "f", 0) : "";
    }
    // The busiest point of a series, null when it has none.
    function peakOf(points) {
        let best = null;
        for (const p of points)
            if (best === null || p[1] > best[1])
                best = p;
        return best;
    }
}
