import QtQuick
import com.skradle.app
import QtQuick.Layouts

// Asks for a preset name: to keep what is on now ("save"), or to rename one of the player's ("rename").
ServerDialog {
    id: dlg
    property string mode: "save"
    property string oldName: ""
    property var taken: []              // names already used by the player's presets
    readonly property string typed: field.text.trim()
    readonly property bool replaces: mode === "save" && taken.indexOf(typed) >= 0
    readonly property bool valid: typed.length > 0 && typed.length <= 60 && typed.toLowerCase() !== "sirdank's modpack" && !(mode === "rename" && typed !== oldName && taken.indexOf(typed) >= 0)
    signal chosen(string name)

    title: mode === "save" ? qsTr("Save as preset") : qsTr("Rename preset")
    size: "form"
    function start(m, current, names) {
        mode = m;
        oldName = current;
        taken = names;
        field.text = current;
        openFrom(null);
    }
    function submit() {
        if (!valid)
            return;
        close();
        chosen(typed);
    }
    onFocusFirst: {
        field.forceActiveFocus();
        field.selectAll();
    }

    Txt {
        Layout.fillWidth: true
        visible: dlg.mode === "save"
        text: qsTr("A preset keeps which mods are on. Choose it later to switch to exactly those mods.")
        paragraph: true
        color: Theme.textSecondary
    }
    STextField {
        id: field
        Layout.fillWidth: true
        label: qsTr("Preset name")
        placeholderText: qsTr("Preset name")
        maximumLength: 60
        invalid: dlg.typed.length > 0 && !dlg.valid
        onAccepted: dlg.submit()
    }
    Txt {
        Layout.fillWidth: true
        visible: dlg.replaces || (dlg.typed.length > 0 && !dlg.valid)
        kind: "caption"
        color: dlg.valid ? Theme.amberText : Theme.danger
        text: dlg.valid ? qsTr("A preset with this name exists. Saving replaces it.") : qsTr("This name is not available.")
    }
    buttons: [
        Item {
            Layout.fillWidth: true
        },
        SButton {
            text: qsTr("Cancel")
            onClicked: dlg.close()
        },
        SButton {
            text: dlg.mode === "save" ? qsTr("Save") : qsTr("Rename")
            variant: "primary"
            enabled: dlg.valid
            onClicked: dlg.submit()
        }
    ]
}
