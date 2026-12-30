import QtQuick
import com.skradle.app
import QtQuick.Controls
import QtQuick.Dialogs
import QtQuick.Layouts

// The player's mods folder: list, switches, tags found in the mods themselves, adding by drop or dialog, bulk actions
// on a selection, and SirDank's Modpack. Code mods, which run inside the game and replace none of its files, have a view of
// their own. Everything shown comes from ModsModel (the core's scan).
Item {
    id: page

    // Three filters, and a mod must pass all of them: one status ("all", "enabled", "disabled" or "warning"), one
    // type (a tag id, "" for any) and the search text.
    property string status: "all"
    property string tag: ""
    property string query: ""
    property bool dropForced: false        // screenshots
    property bool shotEmpty: false         // screenshots: show the empty state without touching the folder
    readonly property alias scroller: scaffold.scroller
    readonly property bool gameOk: GameModel.state === "ready"
    readonly property string cmd: ModsText.cmdKey
    readonly property int tagsCol: width < 760 ? 132 : 220
    readonly property bool wide: scaffold.width >= 1060 - 224

    readonly property var everything: {
        if (shotEmpty)
            return [];
        try {
            return JSON.parse(ModsModel.items);
        } catch (e) {
            return [];
        }
    }
    readonly property var all: everything.filter(m => !m.runs_code)
    readonly property var codeList: everything.filter(m => m.runs_code)
    property string view: "mods"           // or "code"
    readonly property bool codeView: view === "code" && gameOk
    readonly property var tags: {
        if (shotEmpty)
            return [];
        try {
            return JSON.parse(ModsModel.tags).filter(t => all.some(m => m.tags.indexOf(t.id) >= 0));
        } catch (e) {
            return [];
        }
    }
    // A warning filter or a type whose mods are all gone falls back to "any".
    readonly property int warnCount: all.filter(m => m.warning).length
    readonly property string activeStatus: status === "warning" && warnCount === 0 ? "all" : status
    readonly property string activeTag: tags.some(t => t.id === tag) ? tag : ""
    readonly property string needle: query.trim().toLowerCase()
    function passStatus(m, st) {
        return st === "all" || (st === "enabled" ? m.enabled : st === "disabled" ? !m.enabled : m.warning);
    }
    function passTag(m, t) {
        return t === "" || m.tags.indexOf(t) >= 0;
    }
    function passText(m) {
        return needle.length === 0 || m.search.indexOf(needle) >= 0;
    }
    readonly property var shown: all.filter(m => passStatus(m, activeStatus) && passTag(m, activeTag) && passText(m))
    // The rows are kept by file, so a changed mod updates its row in place (and its switch and picture can animate)
    // instead of the whole list being built again.
    readonly property var byFile: {
        const out = {};
        for (const m of all)
            out[m.file] = m;
        return out;
    }
    // What a row that is on its way out shows for a moment.
    readonly property var gone: ({
            file: "",
            name: "",
            version: "",
            author: "",
            description: "",
            image: "",
            container: "",
            parts: 0,
            size: 0,
            file_note: "",
            tags: [],
            warnings: [],
            conflicts: [],
            enabled: false,
            warning: false,
            incompatible: false,
            needs_ok: false,
            error: null,
            error_detail: ""
        })
    ListModel {
        id: rowModel
    }
    function syncRows() {
        const want = {};
        for (const m of shown)
            want[m.file] = true;
        for (let i = rowModel.count - 1; i >= 0; --i)
            if (!want[rowModel.get(i).file])
                rowModel.remove(i);
        for (let i = 0; i < shown.length; ++i) {
            const file = shown[i].file;
            if (i < rowModel.count && rowModel.get(i).file === file)
                continue;
            let at = -1;
            for (let j = i + 1; j < rowModel.count; ++j)
                if (rowModel.get(j).file === file) {
                    at = j;
                    break;
                }
            if (at < 0)
                rowModel.insert(i, {
                    file: file
                });
            else
                rowModel.move(at, i, 1);
        }
    }
    // Chip counts say what the chip would show given the other two filters, so a count always matches the list.
    function statusCount(st) {
        return all.filter(m => passStatus(m, st) && passTag(m, activeTag) && passText(m)).length;
    }
    function tagCount(t) {
        return all.filter(m => passStatus(m, activeStatus) && passTag(m, t) && passText(m)).length;
    }
    // The order can be changed while nothing is filtered (positions in the shown list are positions in the whole one).
    readonly property bool canReorder: !filtering && all.length > 1 && gameOk && !busy && !ModsModel.autoSort
    function moveMod(index, steps) {
        const to = Math.max(0, Math.min(all.length - 1, index + steps));
        if (to !== index && index >= 0 && index < shown.length)
            ModsModel.moveMod(shown[index].file, to);
    }
    readonly property bool filtering: activeStatus !== "all" || activeTag !== "" || needle.length > 0
    // What the two filters offer: the status segments and the types. The mods with a problem are not a segment: the
    // banner above the list shows them.
    readonly property var statusModel: {
        const m = [
            {
                id: "all",
                label: qsTr("All"),
                badge: String(statusCount("all"))
            },
            {
                id: "enabled",
                label: qsTr("On"),
                badge: String(statusCount("enabled"))
            },
            {
                id: "disabled",
                label: qsTr("Off"),
                badge: String(statusCount("disabled"))
            }
        ];
        return m;
    }
    readonly property var typeModel: {
        const m = [
            {
                id: "",
                label: qsTr("All types")
            }
        ];
        for (const t of tags)
            m.push({
                id: t.id,
                label: ModsText.tagLabel(t.id) + " (" + tagCount(t.id) + ")"
            });
        return m;
    }
    function clearFilters() {
        search.text = "";
        status = "all";
        tag = "";
    }
    readonly property int enabledCount: all.filter(m => m.enabled).length
    readonly property var presetList: {
        try {
            return JSON.parse(ModsModel.presets);
        } catch (e) {
            return [];
        }
    }
    readonly property var presetNames: presetList.map(p => p.name)
    readonly property var ownPresets: presetList.filter(p => !p.builtin).map(p => p.name)
    readonly property bool ownPresetCurrent: ownPresets.indexOf(ModsModel.preset) >= 0

    property var sel: ({})                 // file name -> true
    property int anchorIndex: -1
    property int cur: -1                   // the focused row (index into shown)
    property bool keyboardNav: false
    property var issues: []                // [{ file, text, bad }] of the last action
    readonly property var selectedFiles: shown.filter(m => sel[m.file] === true).map(m => m.file)
    readonly property bool busy: ModsModel.busy

    function setSearch(t) {
        search.text = t;
        query = t;
    }
    function resetShot() {
        nameDlg.close();
        moreMenu.close();
        dropForced = false;
        shotEmpty = false;
        setSearch("");
        status = "all";
        tag = "";
        sel = ({});
        cur = -1;
        issues = [];
        confirm.close();
        codeDlg.close();
        settingsDlg.close();
        shotJava = false;
        view = "mods";
        ModsModel.forceCode("");
        keyboardNav = false;
        ModsModel.forcePack("");
        help.close();
    }
    function shotState(name) {
        switch (name) {
        case "selected":
            sel = ({
                    [all[0].file]: true,
                    [all[1].file]: true
                });
            cur = 1;
            anchorIndex = 0;
            break;
        case "focus":
            cur = 2;
            keyboardNav = true;
            rowsScope.forceActiveFocus();
            break;
        case "tag":
            tag = "textures";
            break;
        case "enabled":
            status = "enabled";
            break;
        case "disabled":
            status = "disabled";
            break;
        case "warning":
            status = "warning";
            break;
        case "combo":
            status = "enabled";
            tag = "textures";
            setSearch("s");
            break;
        case "long":
            setSearch("texture");
            break;
        case "scroll1":
            Qt.callLater(() => scroller.contentY = 900);
            break;
        case "scroll2":
            Qt.callLater(() => scroller.contentY = scroller.contentHeight - scroller.height);
            break;
        case "nomatch":
            status = "warning";
            tag = "audio";
            break;
        case "empty":
            shotEmpty = true;
            break;
        case "confirm":
            sel = ({
                    [all[0].file]: true
                });
            askRemove(selectedFiles);
            break;
        case "code":
            page.setEnabled(all.filter(m => m.needs_ok).map(m => m.file), true);
            break;
        case "java":
            view = "code";
            shotJava = true;
            break;
        case "code-list":
            view = "code";
            ModsModel.forceCode("new");
            break;
        case "code-error":
            view = "code";
            ModsModel.forceCode("error");
            break;
        case "code-ask":
            view = "code";
            page.setEnabled(codeList.filter(m => m.needs_ok).map(m => m.file), true);
            break;
        case "code-settings":
            view = "code";
            settingsDlg.start(codeList.find(m => m.settings.length > 0));
            break;
        case "issues":
            issues = [
                {
                    file: "notes.txt",
                    text: qsTr("not a .zip, .jar or .modpack file"),
                    bad: true
                },
                {
                    file: "Sharp HUD.zip",
                    text: qsTr("added as Sharp HUD (2).zip"),
                    bad: false
                }
            ];
            break;
        case "preset-save":
            nameDlg.start("save", "", page.ownPresets);
            break;
        case "preset-menu":
            moreMenu.popup(moreBtn, moreBtn.width - moreMenu.width, moreBtn.height + Theme.s1);
            break;
        case "pack-update":
            ModsModel.forcePack("update");
            break;
        case "pack-syncing":
            ModsModel.forcePack("syncing");
            break;
        case "pack-report":
            ModsModel.forcePack("report");
            break;
        case "pack-error":
            ModsModel.forcePack("error");
            break;
        case "help":
            Qt.callLater(() => help.open());
            break;
        }
    }

    function load() {
        ModsModel.refresh(GameModel.gameVersion);
    }
    Component.onCompleted: {
        askLate = ModsModel.packReport !== "";
        load();
        if (!AppEnv.selftest && !AppEnv.sample && AppEnv.shotDir === "" && gameOk) {
            ModsModel.checkPack();
            ModsModel.checkCodeMods();
        }
        GameTools.refresh(GameModel.selectedPath);
    }
    // The files may have changed while another page was shown. Sample data and screenshots keep their forced lists.
    onVisibleChanged: if (visible && !AppEnv.sample && AppEnv.shotDir === "") {
        load();
        GameTools.refresh(GameModel.selectedPath);
    }
    Connections {
        target: GameModel
        function onGameVersionChanged() {
            page.load();
        }
    }

    // Keep the selection and the focused row valid whenever the list or the filter changes.
    onShownChanged: {
        syncRows();
        const keep = {};
        for (const m of shown)
            if (sel[m.file] === true)
                keep[m.file] = true;
        sel = keep;
        if (cur >= shown.length)
            cur = shown.length - 1;
        if (anchorIndex >= shown.length)
            anchorIndex = -1;
    }

    function selectRange(a, b, add) {
        const next = add ? Object.assign({}, sel) : {};
        for (let i = Math.min(a, b); i <= Math.max(a, b); ++i)
            next[shown[i].file] = true;
        sel = next;
    }
    function clickRow(i, mods) {
        keyboardNav = false;
        const f = shown[i].file;
        const multi = (mods & (Qt.ControlModifier | Qt.MetaModifier)) !== 0;
        if ((mods & Qt.ShiftModifier) && anchorIndex >= 0) {
            selectRange(anchorIndex, i, multi);
        } else if (multi) {
            const next = Object.assign({}, sel);
            if (next[f])
                delete next[f];
            else
                next[f] = true;
            sel = next;
            anchorIndex = i;
        } else {
            sel = ({
                    [f]: true
                });
            anchorIndex = i;
        }
        cur = i;
        rowsScope.forceActiveFocus(Qt.MouseFocusReason);
    }
    function selectAll() {
        selectRange(0, shown.length - 1, false);
        if (cur < 0)
            cur = 0;
    }
    function clearSelection() {
        sel = ({});
        anchorIndex = -1;
    }
    function moveFocus(delta, extend) {
        if (shown.length === 0)
            return;
        const next = Math.max(0, Math.min(shown.length - 1, (cur < 0 ? (delta > 0 ? -1 : shown.length) : cur) + delta));
        if (extend) {
            if (anchorIndex < 0)
                anchorIndex = cur < 0 ? next : cur;
            selectRange(anchorIndex, next, false);
        }
        cur = next;
        keyboardNav = true;
        ensureVisible(next);
    }
    function ensureVisible(i) {
        const it = rows.itemAt(i);
        if (!it)
            return;
        const y = it.mapToItem(scroller.contentItem, 0, 0).y;
        if (y < scroller.contentY + Theme.s2)
            scroller.contentY = Math.max(0, y - Theme.s2);
        else if (y + it.height > scroller.contentY + scroller.height - Theme.s2)
            scroller.contentY = y + it.height - scroller.height + Theme.s2;
    }
    // What an action applies to: the selection, else the focused row.
    function targets() {
        if (selectedFiles.length > 0)
            return selectedFiles;
        return cur >= 0 && cur < shown.length ? [shown[cur].file] : [];
    }

    function setEnabled(files, on) {
        if (files.length === 0 || busy || !gameOk)
            return;
        askCode(on ? files : [], allow => ModsModel.setEnabled(JSON.stringify(files), on, JSON.stringify(allow)));
    }
    // Runs `action` with the files whose code the player allows: at once when nothing needs asking, else after the player
    // says yes. The core keeps such a mod off either way until it is allowed. The first code mod of the gethooked project
    // asks, and later ones only when they want more than the mod API: the player's own click on the switch is the yes.
    property var codeMods: []
    property var codeAllow: []
    property var codeAction: null
    function askCode(files, action) {
        const waiting = everything.filter(m => m.needs_ok && files.indexOf(m.file) >= 0);
        const told = codeList.some(m => m.from_pack && !m.needs_ok);
        codeMods = waiting.filter(m => !(told && m.from_pack && m.uses.length === 0));
        codeAllow = waiting.map(m => m.file);
        if (codeMods.length === 0) {
            action(codeAllow);
            return;
        }
        codeAction = action;
        codeDlg.open();
    }
    // Code mods that are on need a Java the game does not bring; without one the game starts without them.
    property bool shotJava: false
    readonly property bool javaKnown: GameTools.javaSource !== "" || GameTools.javaProblem !== ""
    readonly property bool javaBusy: GraphicsAgent.javaState === "downloading" || GraphicsAgent.javaState === "installing"
    // The player's own Java always wins, so downloading another would not help.
    readonly property bool javaChosen: GameTools.javaSource === "custom" || GameTools.javaProblem === "invalid" || GameTools.javaProblem === "tooold"
    readonly property bool codeNeedsJava: shotJava || (gameOk && javaKnown && !GameTools.agentJavaOk && (javaChosen || GraphicsAgent.javaState !== "ready") && codeList.some(m => m.enabled))
    Connections {
        target: GraphicsAgent
        function onJavaStateChanged() {
            if (GraphicsAgent.javaState === "ready")
                GameTools.refresh(GameModel.selectedPath);
        }
    }
    // Switching a code mod on where no Java can run it goes straight on to the offer to download one.
    property bool javaWanted: false
    onCodeNeedsJavaChanged: if (codeNeedsJava && javaWanted) {
        javaWanted = false;
        if (!javaChosen)
            javaDlg.open();
    }
    readonly property var codeOffer: {
        try {
            return JSON.parse(ModsModel.codeOffer);
        } catch (e) {
            return {
                updates: 0,
                "new": []
            };
        }
    }
    // Mods with code that came with the modpack wait for a yes like any other.
    function askPackCode() {
        if (ModsModel.packReport === "")
            return;
        const got = JSON.parse(ModsModel.packReport).downloaded;
        setEnabled(everything.filter(m => m.needs_ok && got.indexOf(m.file) >= 0).map(m => m.file), true);
    }
    // Set when an update brought them before the page was opened; asked once the first scan is done.
    property bool askLate: false
    onBusyChanged: if (!busy && askLate) {
        askLate = false;
        Qt.callLater(askPackCode);
    }
    Connections {
        target: ModsModel
        function onPackReportChanged() {
            page.askPackCode();
        }
    }
    function switchPreset(name) {
        const p = presetList.find(x => x.name === name);
        askCode(p ? p.needs_ok : [], allow => ModsModel.applyPreset(name, JSON.stringify(allow)));
    }
    function toggleTargets() {
        const t = targets();
        if (t.length === 0)
            return;
        const anyOff = all.some(m => t.indexOf(m.file) >= 0 && !m.enabled);
        setEnabled(t, anyOff);
    }
    property var pendingRemove: []
    function askRemove(files) {
        if (files.length === 0 || busy || !gameOk)
            return;
        pendingRemove = files;
        confirm.open();
    }
    function addUrls(urls) {
        if (!gameOk || busy || urls.length === 0)
            return;
        ModsModel.add(JSON.stringify(Array.from(urls, u => u.toString())));
    }
    function openFolder() {
        const url = ModsModel.ensureFolder();
        if (url === "" || !Qt.openUrlExternally(url))
            Data.toast(qsTr("Could not open the mods folder."));
    }

    Connections {
        target: ModsModel
        function onResultChanged() {
            let r;
            try {
                r = JSON.parse(ModsModel.result);
            } catch (e) {
                return;
            }
            const out = [];
            for (const p of r.renamed)
                out.push({
                    file: p[0],
                    text: qsTr("added as %1 because that name was taken").arg(p[1]),
                    bad: false
                });
            for (const f of r.ask_again)
                out.push({
                    file: f,
                    text: qsTr("the new version wants more than before, so it is off until you switch it on again"),
                    bad: false
                });
            for (const f of r.failed)
                out.push({
                    file: f[0],
                    text: r.kind === "add" ? qsTr("not added: %1").arg(f[1]) : f[1],
                    bad: true
                });
            page.issues = out;
            let msg;
            switch (r.kind) {
            case "add":
                msg = r.ok > 0 ? qsTr("%n mod(s) added", "", r.ok) : qsTr("No mods were added");
                if (r.failed.length > 0 && r.ok > 0)
                    msg += qsTr(", %n not added", "", r.failed.length);
                else if (r.failed.length > 0)
                    msg += qsTr(" (%n file(s) refused)", "", r.failed.length);
                break;
            case "enable":
                msg = qsTr("%n mod(s) enabled", "", r.ok);
                break;
            case "disable":
                msg = qsTr("%n mod(s) disabled", "", r.ok);
                break;
            case "code-mods":
                msg = r.ok > 0 ? qsTr("%n code mod(s) downloaded. Switch on the ones you want.", "", r.ok) : r.updated > 0 ? qsTr("%n code mod(s) updated", "", r.updated) : "";
                break;
            case "code-settings":
                msg = r.ok > 0 ? qsTr("Settings saved") : qsTr("The settings could not be saved");
                break;
            case "preset":
                msg = qsTr("Preset switched");
                break;
            case "preset-save":
                msg = qsTr("Preset saved");
                break;
            case "preset-rename":
                msg = qsTr("Preset renamed");
                break;
            case "preset-delete":
                msg = qsTr("Preset deleted");
                break;
            default:
                msg = qsTr("%n mod(s) removed", "", r.ok);
            }
            if (r.kind.indexOf("preset") === 0 && r.failed.length > 0)
                msg = r.failed[0][1];
            else if (r.kind !== "add" && r.kind !== "code-settings" && r.failed.length > 0)
                msg = msg === "" ? qsTr("The code mods could not be downloaded") : msg + qsTr(", %n failed", "", r.failed.length);
            if (msg !== "")
                Data.toast(msg);
            if (r.kind === "add")
                page.setEnabled(page.everything.filter(m => m.needs_ok && r.added.indexOf(m.file) >= 0).map(m => m.file), true);
        }
    }

    PageScaffold {
        id: scaffold
        anchors.fill: parent
        title: qsTr("Mods")
        subtitle: !page.gameOk ? qsTr("Mods are applied when the game starts.") : page.codeView ? qsTr("%1 of %2 on").arg(page.codeList.filter(m => m.enabled).length).arg(page.codeList.length) : page.all.length === 0 ? qsTr("Add mods, or install SirDank\u2019s Modpack.") : page.filtering ? qsTr("%1 of %2 shown").arg(page.shown.length).arg(page.all.length) : qsTr("%1 of %2 on").arg(page.enabledCount).arg(page.all.length)
        actions: [
            SButton {
                visible: page.all.length > 0 && page.wide
                variant: "ghost"
                glyph: "folder"
                text: qsTr("Open folder")
                Accessible.name: qsTr("Open the mods folder")
                onClicked: page.openFolder()
            },
            IconButton {
                visible: page.all.length > 0 && !page.wide
                glyph: "folder"
                tip: qsTr("Open the mods folder")
                onClicked: page.openFolder()
            },
            PackButton {
                id: packBtn
                visible: !page.codeView && (page.gameOk || page.all.length > 0)
                usable: page.gameOk
                onCheckRequested: ModsModel.checkPack()
            },
            SButton {
                visible: page.all.length > 0 && !page.codeView
                variant: "primary"
                glyph: "plus"
                text: qsTr("Add mods\u2026")
                enabled: page.gameOk && !page.busy
                onClicked: fileDialog.open()
            }
        ]

        ColumnLayout {
            Layout.fillWidth: true
            spacing: Theme.s4

            Segmented {
                Layout.preferredHeight: Theme.hMd
                visible: page.gameOk
                label: qsTr("Kind of mods")
                model: [
                    {
                        id: "mods",
                        label: qsTr("Resource mods"),
                        badge: String(page.all.length)
                    },
                    {
                        id: "code",
                        label: qsTr("Code mods [WIP]"),
                        badge: page.codeList.length > 0 ? String(page.codeList.length) : ""
                    }
                ]
                currentId: page.view
                onPicked: id => page.view = id
            }

            // No game, but there are mods to look at.
            Banner {
                visible: !page.gameOk && page.all.length > 0
                kind: "warn"
                text: GameModel.state === "searching" ? qsTr("Looking for Spiral Knights\u2026") : qsTr("Spiral Knights was not found, so mods are switched off here. Set up the game on the Home page first.")
                actionText: GameModel.state === "searching" ? "" : qsTr("Open Home")
                onAction: Data.navigate(0)
            }

            // What the last modpack sync did, or why it failed: only when there is something to say.
            Banner {
                id: packNote
                readonly property var report: {
                    try {
                        return ModsModel.packReport === "" ? null : JSON.parse(ModsModel.packReport);
                    } catch (e) {
                        return null;
                    }
                }
                readonly property bool failed: ModsModel.packState === "error"
                readonly property bool bad: failed || (report !== null && report.failed.length > 0)
                visible: !page.codeView && (failed || (report !== null && ModsModel.packState !== "syncing")) && (page.gameOk || page.all.length > 0)
                kind: bad ? "warn" : "info"
                title: qsTr("SirDank\u2019s Modpack")
                text: {
                    if (failed)
                        return ModsModel.packMessage;
                    if (!report)
                        return "";
                    const parts = [qsTr("%n downloaded", "", report.downloaded.length)];
                    if (report.skipped > 0)
                        parts.push(qsTr("%n already current", "", report.skipped));
                    if (report.deleted.length > 0)
                        parts.push(qsTr("%n removed", "", report.deleted.length));
                    if (report.failed.length > 0)
                        parts.push(qsTr("%n failed", "", report.failed.length));
                    const lines = [(report.cancelled ? qsTr("Stopped. ") : "") + parts.join(", ")];
                    for (const f of report.failed)
                        lines.push(f[0] + ": " + f[1]);
                    for (const d of report.deleted)
                        lines.push(qsTr("Removed %1 (dropped from SirDank\u2019s Modpack)").arg(d));
                    return lines.join("\n");
                }
                dismissible: report !== null && !failed
                onDismissed: ModsModel.dismissReport()
            }

            // Code mods are on, but nothing here can run them.
            Banner {
                visible: page.codeNeedsJava
                kind: page.javaBusy ? "info" : "warn"
                title: qsTr("Code mods need another Java")
                text: page.javaChosen ? qsTr("The Java you chose in Settings cannot run them (they need Java 24 or newer with the java.instrument module), so the game starts without them. Choose another one, or clear the choice.") : GraphicsAgent.javaState === "downloading" ? qsTr("Downloading Java\u2026 %1%").arg(Math.round(GraphicsAgent.javaProgress * 100)) : GraphicsAgent.javaState === "installing" ? qsTr("Installing Java\u2026") : GraphicsAgent.javaState === "error" ? qsTr("Could not download Java. Check your internet connection and try again.") : qsTr("They need Java 24 or newer, and none was found, so the game starts without them. SKradle can download one for you.")
                actionText: page.javaChosen ? qsTr("Open Settings") : page.javaBusy ? "" : GraphicsAgent.javaState === "error" ? qsTr("Try again") : qsTr("Download Java")
                onAction: page.javaChosen ? Data.navigateSection(4, 1) : javaDlg.open()
            }

            // What the last action did, when it needs a word.
            Banner {
                visible: page.issues.length > 0
                kind: page.issues.some(i => i.bad) ? "warn" : "info"
                title: page.issues.some(i => i.bad) ? qsTr("Some files need attention") : qsTr("Done")
                text: page.issues.map(i => i.file + ": " + i.text).join("\n")
                dismissible: true
                onDismissed: page.issues = []
            }

            CodeModsView {
                visible: page.codeView
                mods: page.codeList
                offered: page.codeOffer["new"]
                usable: page.gameOk && !page.busy
                onToggled: (file, on) => {
                    page.javaWanted = on;
                    page.setEnabled([file], on);
                }
                onDownloadRequested: ids => ModsModel.syncCodeMods(JSON.stringify(ids))
                onSettingsRequested: item => settingsDlg.start(item)
                onRemoveRequested: file => page.askRemove([file])
                onRetry: ModsModel.checkCodeMods()
            }

            // Search and filters in one row (two in a narrow window). With mods selected the bulk bar takes the search
            // row's place, so the list never moves.
            Item {
                id: toolbar
                Layout.fillWidth: true
                visible: page.all.length > 0 && !page.codeView
                implicitHeight: tools.implicitHeight
                readonly property bool selecting: page.selectedFiles.length > 0
                GridLayout {
                    id: tools
                    width: parent.width
                    columns: page.wide ? 2 : 1
                    columnSpacing: Theme.s2
                    rowSpacing: Theme.s2
                    STextField {
                        id: search
                        glyph: "search"
                        Layout.fillWidth: true
                        visible: !toolbar.selecting || page.wide
                        opacity: toolbar.selecting ? 0 : 1
                        enabled: !toolbar.selecting
                        placeholderText: qsTr("Search mods")
                        label: qsTr("Search mods")
                        onTextChanged: page.query = text
                        Keys.onEscapePressed: event => {
                            if (text.length > 0)
                                text = "";
                            else
                                event.accepted = false;
                        }
                    }
                    Item {
                        visible: toolbar.selecting && !page.wide
                        implicitHeight: Theme.hMd
                    }
                    RowLayout {
                        opacity: toolbar.selecting && page.wide ? 0 : 1
                        enabled: opacity > 0
                        spacing: Theme.s2
                        SComboBox {
                            id: presetBox
                            quiet: true
                            visible: page.presetNames.length > 0
                            enabled: page.gameOk && !page.busy
                            Layout.preferredWidth: 168
                            model: page.presetNames
                            currentIndex: page.presetNames.indexOf(ModsModel.preset)
                            displayText: qsTr("Preset: %1").arg(ModsModel.preset !== "" ? ModsModel.preset : qsTr("Custom"))
                            Accessible.name: displayText
                            onActivated: index => page.switchPreset(page.presetNames[index])
                        }
                        Segmented {
                            Layout.preferredHeight: Theme.hMd
                            label: qsTr("Show by status")
                            model: page.statusModel
                            currentId: page.activeStatus
                            onPicked: id => page.status = id
                        }
                        SComboBox {
                            quiet: true
                            visible: page.typeModel.length > 1
                            Layout.preferredWidth: 136
                            Layout.fillWidth: !page.wide
                            Layout.maximumWidth: 200
                            model: page.typeModel.map(t => t.label)
                            currentIndex: Math.max(0, page.typeModel.findIndex(t => t.id === page.activeTag))
                            Accessible.name: qsTr("Show by type")
                            Accessible.description: displayText
                            onActivated: i => page.tag = page.typeModel[i].id
                        }
                        Item {
                            Layout.fillWidth: true
                            visible: !page.wide
                        }
                        IconButton {
                            id: moreBtn
                            glyph: "more"
                            tip: qsTr("Presets and help")
                            onClicked: moreMenu.popup(moreBtn, moreBtn.width - moreMenu.width, moreBtn.height + Theme.s1)
                        }
                    }
                }
                SelectionBar {
                    width: parent.width
                    height: Theme.hMd
                    visible: toolbar.selecting
                    count: page.selectedFiles.length
                    canAct: page.gameOk && !page.busy
                    onEnable: page.setEnabled(page.selectedFiles, true)
                    onDisable: page.setEnabled(page.selectedFiles, false)
                    onRemove: page.askRemove(page.selectedFiles)
                    onClear: page.clearSelection()
                }
            }

            // The mods with a problem: which, and a way to see only them and back.
            Banner {
                visible: page.warnCount > 0 && !page.codeView
                kind: "warn"
                text: qsTr("%n mod(s) need a look", "", page.warnCount) + (page.warnCount === 1 ? ": " + page.all.find(m => m.warning).name : "")
                actionText: page.activeStatus === "warning" ? qsTr("Show all mods") : qsTr("Show")
                onAction: {
                    const only = page.activeStatus !== "warning";
                    page.clearFilters();
                    if (only)
                        page.status = "warning";
                }
            }

            // The rows: one tab stop, arrow keys inside.
            FocusScope {
                id: rowsScope
                Layout.fillWidth: true
                visible: page.shown.length > 0 && !page.codeView
                activeFocusOnTab: true
                implicitHeight: rowCol.implicitHeight
                Accessible.role: Accessible.List
                Accessible.name: qsTr("Installed mods")
                onActiveFocusChanged: if (activeFocus && page.cur < 0 && page.shown.length > 0)
                    page.cur = 0

                Keys.onPressed: event => {
                    if (event.matches(StandardKey.SelectAll)) {
                        page.selectAll();
                        event.accepted = true;
                        return;
                    }
                    switch (event.key) {
                    case Qt.Key_Up:
                        if ((event.modifiers & Qt.AltModifier) && page.canReorder && page.cur >= 0) {
                            page.moveMod(page.cur, -1);
                            page.cur = Math.max(0, page.cur - 1);
                        } else
                            page.moveFocus(-1, event.modifiers & Qt.ShiftModifier);
                        event.accepted = true;
                        break;
                    case Qt.Key_Down:
                        if ((event.modifiers & Qt.AltModifier) && page.canReorder && page.cur >= 0) {
                            page.moveMod(page.cur, 1);
                            page.cur = Math.min(page.shown.length - 1, page.cur + 1);
                        } else
                            page.moveFocus(1, event.modifiers & Qt.ShiftModifier);
                        event.accepted = true;
                        break;
                    case Qt.Key_Home:
                        page.moveFocus(-page.shown.length, event.modifiers & Qt.ShiftModifier);
                        event.accepted = true;
                        break;
                    case Qt.Key_End:
                        page.moveFocus(page.shown.length, event.modifiers & Qt.ShiftModifier);
                        event.accepted = true;
                        break;
                    case Qt.Key_Space:
                        page.keyboardNav = true;
                        page.toggleTargets();
                        event.accepted = true;
                        break;
                    case Qt.Key_Delete:
                    case Qt.Key_Backspace:
                        page.askRemove(page.targets());
                        event.accepted = true;
                        break;
                    case Qt.Key_Escape:
                        if (page.selectedFiles.length > 0) {
                            page.clearSelection();
                            event.accepted = true;
                        }
                        break;
                    }
                }

                Card {
                    anchors.fill: parent
                }
                Column {
                    id: rowCol
                    width: parent.width
                    Repeater {
                        id: rows
                        model: rowModel
                        delegate: ModRow {
                            required property string file
                            required property int index
                            width: rowCol.width
                            item: page.byFile[file] ?? page.gone
                            first: index === 0
                            last: index === rowModel.count - 1
                            tagsWidth: page.tagsCol
                            selected: page.sel[file] === true
                            canToggle: page.gameOk && !page.busy
                            reorderable: page.canReorder
                            onMoveRequested: steps => page.moveMod(index, steps)
                            showFocus: rowsScope.activeFocus && page.keyboardNav && page.cur === index
                            onClicked: mods => page.clickRow(index, mods)
                            onToggled: on => page.setEnabled([file], on)
                        }
                    }
                }
            }

            // Search or filter with no result.
            EmptyState {
                visible: page.all.length > 0 && page.shown.length === 0 && !page.codeView
                glyph: "search"
                title: qsTr("No mods match")
                text: qsTr("Try a different search or filter.")
                actionText: qsTr("Show all mods")
                onAction: page.clearFilters()
            }
            // Nothing in the folder.
            EmptyState {
                visible: page.all.length === 0 && ModsModel.error === "" && page.gameOk && !page.codeView
                glyph: "mods"
                title: qsTr("No mods yet")
                text: qsTr("Drop .zip, .jar or .modpack files anywhere on this page, or choose them. Each file is checked before it is copied in. You can also install SirDank\u2019s Modpack above.")
                actionText: qsTr("Add mods\u2026")
                actionGlyph: "plus"
                onAction: fileDialog.open()
            }
            // No game.
            EmptyState {
                visible: page.all.length === 0 && ModsModel.error === "" && !page.gameOk
                glyph: "warning"
                title: GameModel.state === "searching" ? qsTr("Looking for Spiral Knights\u2026") : qsTr("Spiral Knights was not found")
                text: qsTr("Mods are applied when the game starts, so the game has to be set up first.")
                actionText: GameModel.state === "searching" ? "" : qsTr("Open Home")
                onAction: Data.navigate(0)
            }
            // The folder could not be read.
            EmptyState {
                visible: ModsModel.error !== ""
                glyph: "warning"
                title: qsTr("The mods folder could not be read")
                text: ModsModel.error
                actionText: qsTr("Try again")
                onAction: page.load()
            }
        }
    }

    // The whole page accepts a drop; the zone only shows it.
    DropArea {
        id: drops
        anchors.fill: parent
        enabled: page.gameOk && !page.busy
        onDropped: drop => page.addUrls(drop.urls)
    }
    DropZone {
        anchors.fill: parent
        anchors.margins: Theme.s4
        enabled: page.gameOk && !page.busy
        dragging: drops.containsDrag
        forceActive: page.dropForced
    }

    // Keyboard and order help, opened from the "..." menu.
    Popup {
        id: help
        parent: moreBtn
        x: moreBtn.width - width
        y: moreBtn.height + Theme.s1
        width: 320
        padding: Theme.s4
        modal: false
        closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
        background: Card {
            fill: Theme.overlay
            elevation: 2
            radius: Theme.rMd
        }
        contentItem: ColumnLayout {
            spacing: Theme.s2
            Txt {
                text: qsTr("Selecting and switching")
                kind: "heading"
                Accessible.role: Accessible.Heading
                Accessible.name: text
            }
            Repeater {
                model: [[qsTr("Click"), qsTr("Select one mod")], [page.cmd + " + " + qsTr("click"), qsTr("Add or remove one")], [qsTr("Shift + click"), qsTr("Select a range")], [page.cmd + " + A", qsTr("Select all")], [qsTr("Up, Down"), qsTr("Move")], [qsTr("Space"), qsTr("Switch on or off")], [qsTr("Delete"), qsTr("Remove")], [qsTr("Esc"), qsTr("Clear the selection")]]
                delegate: RowLayout {
                    required property var modelData
                    Layout.fillWidth: true
                    spacing: Theme.s3
                    Txt {
                        Layout.preferredWidth: 112
                        text: modelData[0]
                        font.weight: Font.Medium
                        wrapMode: Text.NoWrap
                    }
                    Txt {
                        Layout.fillWidth: true
                        text: modelData[1]
                        color: Theme.textSecondary
                    }
                }
            }
            Divider {}
            Txt {
                Layout.fillWidth: true
                text: qsTr("Order")
                kind: "heading"
                Accessible.role: Accessible.Heading
                Accessible.name: text
            }
            Txt {
                Layout.fillWidth: true
                paragraph: true
                color: Theme.textSecondary
                text: ModsModel.autoSort ? qsTr("Automatic order is on, so SKradle sorts the mods for you. Turn it off in Settings to sort them yourself.") : page.filtering ? qsTr("Clear the search and filters to change the order.") : qsTr("Drag the handle (or press Alt with the arrow keys) to change the order. A mod lower in the list wins when two change the same file.")
            }
        }
    }

    FileDialog {
        id: fileDialog
        title: qsTr("Choose mod files")
        fileMode: FileDialog.OpenFiles
        nameFilters: [qsTr("Mod files (*.zip *.jar *.modpack)"), qsTr("All files (*)")]
        onAccepted: page.addUrls(selectedFiles)
    }

    SMenu {
        id: moreMenu
        width: 240
        readonly property bool usable: page.gameOk && !page.busy
        SMenuItem {
            text: qsTr("Save as preset\u2026")
            enabled: moreMenu.usable
            onTriggered: nameDlg.start("save", page.ownPresetCurrent ? ModsModel.preset : "", page.ownPresets)
        }
        SMenuItem {
            text: qsTr("Rename preset\u2026")
            enabled: moreMenu.usable
            visible: page.ownPresetCurrent
            height: visible ? implicitHeight : 0
            onTriggered: nameDlg.start("rename", ModsModel.preset, page.ownPresets)
        }
        SMenuItem {
            danger: true
            enabled: moreMenu.usable
            text: qsTr("Delete preset\u2026")
            visible: page.ownPresetCurrent
            height: visible ? implicitHeight : 0
            onTriggered: deletePresetDlg.openFrom(moreBtn)
        }
        SMenuSeparator {}
        SMenuItem {
            text: qsTr("Keyboard shortcuts and order")
            onTriggered: help.open()
        }
    }
    PresetNameDialog {
        id: nameDlg
        onChosen: name => nameDlg.mode === "save" ? ModsModel.savePreset(name) : ModsModel.renamePreset(nameDlg.oldName, name)
    }
    ConfirmDialog {
        id: deletePresetDlg
        title: qsTr("Delete preset \u201c%1\u201d?").arg(ModsModel.preset)
        message: qsTr("Your mods stay as they are. Only the preset is removed.")
        confirmText: qsTr("Delete")
        danger: true
        onConfirmed: ModsModel.deletePreset(ModsModel.preset)
    }
    ConfirmDialog {
        id: codeDlg
        title: qsTr("Turn on %n mod(s) with code?", "", page.codeMods.length)
        message: page.codeMods.map(m => m.name + (m.author.length > 0 ? " \u00B7 " + qsTr("by %1").arg(m.author) : "") + (m.uses.length > 0 ? "\n" + ModsText.rightsLine(m.uses) : "")).join("\n") + "\n\n" + qsTr("A mod with code runs as a program: it can read your files and accounts and use the internet, just like you can. Only allow it when you trust who made it and where you got it.")
        confirmText: qsTr("Allow and turn on")
        onConfirmed: page.codeAction(page.codeAllow)
        onClosed: {
            presetBox.currentIndex = Qt.binding(() => page.presetNames.indexOf(ModsModel.preset));
            if (!page.codeView)
                rowsScope.forceActiveFocus();
        }
    }
    CodeSettingsDialog {
        id: settingsDlg
        onSaved: (id, changes) => ModsModel.saveCodeSettings(id, JSON.stringify(changes))
    }
    ConfirmDialog {
        id: javaDlg
        title: qsTr("Download Java?")
        message: qsTr("Code mods need Java 24 or newer, and none was found on this computer. SKradle can download one now: about 50 MB from Eclipse Adoptium (Temurin), kept in SKradle's own folder and used only for the game. Nothing else on this computer is changed.")
        confirmText: qsTr("Download Java")
        onConfirmed: GraphicsAgent.installJava()
    }
    ConfirmDialog {
        id: confirm
        title: qsTr("Remove %n mod(s)?", "", page.pendingRemove.length)
        message: (page.pendingRemove.length <= 4 ? page.pendingRemove.join("\n") + "\n\n" : "") + qsTr("The files are deleted from the mods folder. This cannot be undone.")
        confirmText: qsTr("Remove")
        danger: true
        onConfirmed: ModsModel.remove(JSON.stringify(page.pendingRemove))
        onClosed: if (!page.codeView)
            rowsScope.forceActiveFocus()
    }
}
