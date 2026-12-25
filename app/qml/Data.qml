pragma Singleton
import QtQuick
import com.skradle.app

// Signals and state the pages share.
QtObject {
    // The Servers page is optional (Settings > General). `serversOverride` is for screenshots and the self-test, which must
    // not write the setting: 1 shows the page, 0 hides it, -1 follows the setting.
    property int serversOverride: -1
    readonly property bool serversShown: serversOverride < 0 ? Settings.showServers : serversOverride === 1

    // Data.toast(text) or Data.toast(text, kind): kind is "info" (default), "success" or "error".
    signal toastRequested(string text, string kind)
    function toast(text, kind) {
        toastRequested(text, kind || "info");
    }
    signal navigate(int page)
    // Go to a page and scroll its section into view (the Settings sections: 0 General, 1 Game, 2 Files, 3 Graphics ...).
    signal navigateSection(int page, int section)
    // Opens the release-notes viewer (Home and Settings ask; Main owns the dialog).
    signal releaseNotes
}
