import QtQuick
import com.skradle.app
import QtQuick.Layouts

// The settings a code mod offers in its mod.json. A running game reads them again as soon as they are saved.
ServerDialog {
    id: dlg
    property var item: null
    property var changed: ({})
    signal saved(string id, var changes)

    title: item ? qsTr("Settings of %1").arg(item.name) : ""
    subtitle: qsTr("They count at once, also while the game runs.")
    size: "reading"
    function start(mod) {
        changed = {};
        item = mod;
        openFrom(null);
    }
    function put(key, value) {
        const next = Object.assign({}, changed);
        next[key] = value;
        changed = next;
    }
    // A mod of several parts has a switch for each; "clock.minutes" belongs to the switch "clock".
    function partOf(key) {
        const dot = key.indexOf("."), part = dot < 0 ? "" : key.slice(0, dot);
        return item && part ? item.settings.find(s => s.key === part && s.kind === "switch") ?? null : null;
    }
    function shows(key) {
        const part = partOf(key);
        return !part || (changed[part.key] ?? part.value) === "true";
    }
    onFocusFirst: cancelBtn.forceActiveFocus()

    Repeater {
        model: dlg.item ? dlg.item.settings : []
        delegate: SettingRow {
            id: row
            required property var modelData
            visible: dlg.shows(modelData.key)
            Layout.leftMargin: dlg.partOf(modelData.key) ? 24 : 0
            Layout.rightMargin: 0
            label: modelData.name
            hint: modelData.hint
            controlWidth: modelData.kind === "text" ? 280 : 150
            SSwitch {
                visible: row.modelData.kind === "switch"
                checked: row.modelData.value === "true"
                Accessible.name: row.modelData.name
                onToggled: dlg.put(row.modelData.key, checked ? "true" : "false")
            }
            SSpinBox {
                visible: row.modelData.kind === "number"
                from: row.modelData.min
                to: row.modelData.max
                value: parseInt(row.modelData.value) || row.modelData.min
                Accessible.name: row.modelData.name
                onValueModified: dlg.put(row.modelData.key, String(value))
            }
            SComboBox {
                visible: row.modelData.kind === "choice"
                Layout.fillWidth: true
                model: row.modelData.options
                currentIndex: Math.max(0, row.modelData.options.indexOf(row.modelData.value))
                Accessible.name: row.modelData.name
                onActivated: index => dlg.put(row.modelData.key, row.modelData.options[index])
            }
            STextField {
                visible: row.modelData.kind === "text"
                Layout.fillWidth: true
                label: row.modelData.name
                text: row.modelData.value
                maximumLength: 300
                onTextEdited: dlg.put(row.modelData.key, text)
            }
        }
    }
    buttons: [
        Item {
            Layout.fillWidth: true
        },
        SButton {
            id: cancelBtn
            text: qsTr("Cancel")
            onClicked: dlg.close()
        },
        SButton {
            text: qsTr("Save")
            variant: "primary"
            enabled: Object.keys(dlg.changed).length > 0
            onClicked: {
                dlg.close();
                dlg.saved(dlg.item.id, dlg.changed);
            }
        }
    ]
}
