pragma Singleton
import QtQuick
import com.skradle.app

// Words for what the mods bridge reports (tag ids, container kinds, sizes), so every page says them the same way.
QtObject {
    function tagLabel(id) {
        switch (id) {
        case "modpack":
            return qsTr("Modpack");
        case "code":
            return qsTr("Code");
        case "textures":
            return qsTr("Textures");
        case "audio":
            return qsTr("Audio");
        case "text":
            return qsTr("Text");
        case "resources":
            return qsTr("Game files");
        case "broken":
            return qsTr("Problem");
        }
        return id;
    }
    // What a code mod reaches for beyond the mod API, as "It wants to ...".
    function rightLabel(id) {
        switch (id) {
        case "network":
            return qsTr("use the internet");
        case "files":
            return qsTr("read and write files");
        case "process":
            return qsTr("start programs");
        case "native":
            return qsTr("run native code");
        case "reflection":
            return qsTr("look into other code");
        case "game":
            return qsTr("use the game's own code");
        }
        return id;
    }
    function rightsLine(uses) {
        return uses.length > 0 ? qsTr("It wants to %1.").arg(uses.map(u => rightLabel(u)).join(", ")) : "";
    }
    function sizeText(bytes) {
        if (bytes >= 1048576)
            return qsTr("%1 MB").arg((bytes / 1048576).toFixed(bytes >= 10485760 ? 0 : 1));
        if (bytes >= 1024)
            return qsTr("%1 KB").arg(Math.round(bytes / 1024));
        return qsTr("%1 B").arg(bytes);
    }
    readonly property string cmdKey: Qt.platform.os === "osx" ? qsTr("Cmd") : qsTr("Ctrl")
}
