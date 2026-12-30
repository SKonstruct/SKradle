import QtQuick
import com.skradle.app

// Updates of the mods SKradle installed. A check (at the start, or by the Mods page) says what is due; it is fetched
// here, once per check, when nothing else works on the folder and no launch is reading it. New code mods are never
// added, and what the player removed or replaced stays as it is.
Item {
    id: root
    // The Mods page exists: it says itself what was done.
    property bool pageOpen: false
    readonly property bool real: !AppEnv.selftest && !AppEnv.sample && AppEnv.shotDir === ""
    readonly property bool free: real && !ModsModel.busy && ModsModel.packState !== "syncing" && ModsModel.codeState !== "syncing" && LaunchModel.state !== "updating" && LaunchModel.state !== "launching"
    property bool started: false
    property bool packDone: false
    property bool codeDone: false
    readonly property int codeUpdates: {
        try {
            return JSON.parse(ModsModel.codeOffer).updates;
        } catch (e) {
            return 0;
        }
    }

    Timer {
        interval: 2500
        running: root.free && !AppEnv.control && Settings.autoUpdate && ModsModel.loaded && !root.started
        onTriggered: {
            root.started = true;
            ModsModel.checkInstalled();
        }
    }
    // The page has no button for updates of code mods, so there they come with the setting off, too.
    Timer {
        interval: 50
        running: root.free && (Settings.autoUpdate || root.pageOpen) && ModsModel.codeState === "ready" && root.codeUpdates > 0 && !root.codeDone
        onTriggered: {
            root.codeDone = true;
            ModsModel.syncCodeMods("[]");
        }
    }
    Timer {
        interval: 50
        running: root.free && Settings.autoUpdate && ModsModel.packState === "update" && ModsModel.packDue && !root.packDone
        onTriggered: {
            root.packDone = true;
            ModsModel.updatePack();
        }
    }
    function say(changed, waiting) {
        if (waiting)
            Data.toast(qsTr("A mod was updated and waits for your OK on the Mods page"));
        else if (changed !== "")
            Data.toast(changed);
    }
    Connections {
        target: ModsModel
        function onPackStateChanged() {
            if (ModsModel.packState === "checking")
                root.packDone = false;
        }
        function onCodeStateChanged() {
            if (ModsModel.codeState === "checking")
                root.codeDone = false;
        }
        function onResultChanged() {
            if (root.pageOpen || !root.real)
                return;
            const r = JSON.parse(ModsModel.result);
            if (r.kind === "code-mods")
                root.say(r.updated > 0 ? qsTr("%n code mod(s) updated", "", r.updated) : "", r.ask_again.length > 0);
        }
        function onPackReportChanged() {
            if (root.pageOpen || !root.real || ModsModel.packReport === "")
                return;
            const r = JSON.parse(ModsModel.packReport);
            const changed = r.downloaded.length + r.deleted.length;
            root.say(changed > 0 ? qsTr("SirDank\u2019s Modpack was updated (%n file(s))", "", changed) : "", JSON.parse(ModsModel.items).some(m => m.needs_ok && r.downloaded.indexOf(m.file) >= 0));
        }
    }
}
