import QtQuick
import com.skradle.app
import QtQuick.Controls
import QtQuick.Layouts

// One mod, a row of the list card, 60 px: picture, then two lines (title with version and author; one quiet line with the
// problem, who wins a shared file, the description or the size), the types in words and the switch. Clicking selects (the
// page decides what that means with the modifier keys). Selected = a 3 px accent bar on the left edge plus the raised fill.
// Only a real problem is coloured.
Control {
    id: root
    required property var item
    property bool selected: false
    property bool showFocus: false
    property bool canToggle: true
    property int tagsWidth: 132
    // The card's corners the row touches.
    property bool first: false
    property bool last: false
    signal clicked(int modifiers)
    signal toggled(bool on)
    // Reordering: the handle at the right drags the row; the page turns the distance into a new position. Mods lower in
    // the list win the files two mods both change.
    property bool reorderable: false
    property real rowStep: height
    readonly property bool dragging: dragHandler.active
    signal moveRequested(int steps)

    readonly property bool broken: item.error !== null
    readonly property bool warned: item.warning
    readonly property string firstWarning: item.warnings.length > 0 ? item.warnings[0] : ""
    readonly property string fileInfo: (item.file_note.length > 0 ? item.file_note + " \u00B7 " : "") + ModsText.sizeText(item.size) + (item.container === "modpack" ? " \u00B7 " + (item.parts === 1 ? qsTr("1 mod") : qsTr("%1 mods").arg(item.parts)) : "")
    // Mods that change the same files: who wins is the one lower in the list. Not a "warning" (nothing is wrong), but said.
    function conflictLine(c) {
        return c.other_wins ? qsTr("%1 wins on %n file(s)", "", c.count).arg(c.other) : qsTr("Wins over %1 on %n file(s)", "", c.count).arg(c.other);
    }
    readonly property var conflictLines: item.enabled ? item.conflicts.map(conflictLine) : []
    readonly property string conflictText: conflictLines.length === 0 ? "" : conflictLines[0] + (conflictLines.length > 1 ? " " + qsTr("(+%1 more)").arg(conflictLines.length - 1) : "")
    readonly property string conflictDetail: item.conflicts.map(c => conflictLine(c) + ": " + c.examples.join(", ") + (c.count > c.examples.length ? ", \u2026" : "")).join("\n")
    readonly property string problem: broken ? item.error : item.incompatible ? qsTr("Built for another game version, so it is skipped at launch") : firstWarning + (item.warnings.length > 1 ? " " + qsTr("(+%1 more)").arg(item.warnings.length - 1) : "")
    // Not a problem to fix, so not a warning: it waits for the player's answer.
    readonly property string note: item.needs_ok ? qsTr("Runs its own code, so it stays off until you allow it") : conflictText
    hoverEnabled: true
    activeFocusOnTab: false
    implicitHeight: Math.max(60, (contentItem ? contentItem.implicitHeight : 0) + topPadding + bottomPadding)
    leftPadding: mirrored ? Theme.s4 : Theme.s5
    rightPadding: mirrored ? Theme.s5 : Theme.s4
    topPadding: Theme.s2
    bottomPadding: Theme.s2
    Accessible.role: Accessible.ListItem
    Accessible.selected: selected
    Accessible.focusable: true
    Accessible.name: [item.name, ...item.tags.map(t => ModsText.tagLabel(t))].join(", ") + ", " + (item.enabled ? qsTr("enabled") : qsTr("disabled")) + (problem.length > 0 ? ", " + problem : "")
    Accessible.description: fileInfo + (note.length > 0 ? ". " + note : "")
    transform: Translate {
        y: root.dragging ? dragHandler.translation.y : 0
    }
    z: root.dragging ? 10 : 0

    background: Rectangle {
        readonly property int corner: Theme.rMd - 1
        // A dragged row floats over the others, so it is opaque.
        color: root.selected || root.dragging ? Theme.raised : root.hovered ? Theme.stateHover : "transparent"
        topLeftRadius: root.first ? corner : 0
        topRightRadius: topLeftRadius
        bottomLeftRadius: root.last ? corner : 0
        bottomRightRadius: bottomLeftRadius
        Rectangle {
            visible: !root.first && !root.dragging
            width: parent.width
            height: 1
            color: Theme.border
        }
        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.LeftButton
            onClicked: mouse => root.clicked(mouse.modifiers)
        }
    }

    contentItem: RowLayout {
        spacing: Theme.s4
        ModImage {
            Layout.alignment: Qt.AlignVCenter
            source: root.item.image
            name: root.item.name
            dimmed: !root.item.enabled
            Accessible.ignored: true
        }
        // The text dims when the mod is off.
        RowLayout {
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignVCenter
            opacity: root.item.enabled ? 1 : 0.72
            Behavior on opacity {
                NumberAnimation {
                    duration: Motion.base
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                Layout.alignment: Qt.AlignVCenter
                spacing: 2
                // Title, then version and author on the same line.
                RowLayout {
                    Layout.fillWidth: true
                    spacing: Theme.s2
                    TextMetrics {
                        id: nameMetrics
                        text: root.item.name
                        font: nameTxt.font
                    }
                    Txt {
                        id: nameTxt
                        Layout.preferredWidth: Math.ceil(nameMetrics.advanceWidth) + 1
                        Layout.maximumWidth: Math.ceil(nameMetrics.advanceWidth) + 1
                        text: root.item.name
                        font.weight: Font.DemiBold
                        wrapMode: Text.NoWrap
                        elide: Text.ElideRight
                    }
                    Txt {
                        id: metaTxt
                        Layout.fillWidth: true
                        Layout.preferredWidth: 0
                        visible: text.length > 0
                        readonly property var bits: [root.item.version.length > 0 ? "v" + root.item.version : "", root.item.author.length > 0 ? qsTr("by %1").arg(root.item.author) : ""]
                        text: bits.filter(b => b.length > 0).join(" ")
                        horizontalAlignment: Text.AlignLeft
                        kind: "caption"
                        wrapMode: Text.NoWrap
                        elide: Text.ElideRight
                    }
                }
                // A problem (with its icon), else the description, else the file facts.
                RowLayout {
                    Layout.fillWidth: true
                    spacing: Theme.s1
                    Icon {
                        visible: root.problem.length > 0
                        name: root.broken ? "error" : "warning"
                        size: 14
                        color: root.broken ? Theme.danger : Theme.amberText
                    }
                    Txt {
                        id: lineTxt
                        Layout.fillWidth: true
                        horizontalAlignment: Text.AlignLeft
                        text: root.problem.length > 0 ? root.problem : root.note.length > 0 ? root.note : root.item.description.length > 0 ? root.item.description.replace(/\s+/g, " ") : root.fileInfo
                        kind: "caption"
                        color: root.broken ? Theme.danger : root.problem.length > 0 ? Theme.amberText : Theme.textSecondary
                        wrapMode: Text.NoWrap
                        elide: Text.ElideRight
                        HoverHandler {
                            id: lineHover
                        }
                        Tip {
                            text: root.conflictDetail
                            wanted: lineHover.hovered && root.conflictDetail.length > 0 && root.problem.length === 0 && !root.item.needs_ok
                        }
                    }
                }
            }
        }
        Tag {
            Layout.alignment: Qt.AlignVCenter
            visible: root.item.tags.indexOf("code") >= 0
            text: ModsText.tagLabel("code")
            kind: "warn"
            Accessible.ignored: true
        }
        Txt {
            Layout.maximumWidth: root.tagsWidth
            Layout.alignment: Qt.AlignVCenter
            visible: text !== ""
            text: root.item.tags.filter(t => t !== "code").map(t => ModsText.tagLabel(t)).join(", ")
            kind: "caption"
            wrapMode: Text.NoWrap
            elide: Text.ElideRight
            Accessible.ignored: true
        }
        SSwitch {
            Layout.alignment: Qt.AlignVCenter
            enabled: root.canToggle
            focusPolicy: Qt.NoFocus   // the list is one tab stop; Space toggles the focused or selected mods
            checked: root.item.enabled
            onToggled: {
                root.toggled(checked);
                // The page asks first: show what is true until the player has answered.
                if (root.item.needs_ok)
                    checked = Qt.binding(() => root.item.enabled);
            }
            Accessible.name: qsTr("Enable %1").arg(root.item.name)
        }
    }
    // The drag handle in the row's left margin (only when the order can be changed), quiet until the row is hovered.
    Item {
        anchors.left: parent.left
        width: Theme.s5
        height: root.height
        visible: root.reorderable
        Accessible.role: Accessible.Button
        Accessible.name: qsTr("Drag to change the order of %1").arg(root.item.name)
        Icon {
            anchors.centerIn: parent
            name: "grip"
            size: 16
            color: gripHover.hovered || root.dragging ? Theme.text : Theme.textTertiary
            opacity: root.hovered || root.dragging || root.showFocus ? 1 : 0
            Behavior on opacity {
                NumberAnimation {
                    duration: Motion.fast
                }
            }
        }
        HoverHandler {
            id: gripHover
            cursorShape: root.dragging ? Qt.ClosedHandCursor : Qt.OpenHandCursor
        }
        DragHandler {
            id: dragHandler
            target: null
            xAxis.enabled: false
            cursorShape: Qt.ClosedHandCursor
            onActiveChanged: {
                if (active)
                    return;
                const steps = Math.round(translation.y / root.rowStep);
                if (steps !== 0)
                    root.moveRequested(steps);
            }
        }
        Tip {
            text: qsTr("Drag to change the order. A mod lower in the list wins when two change the same file.")
            wanted: gripHover.hovered && !root.dragging
        }
    }
    // The selection cue.
    Rectangle {
        visible: root.selected
        anchors.left: parent.left
        y: Theme.s3
        width: 3
        height: root.height - 2 * Theme.s3
        radius: Theme.rXs
        color: Theme.accent
    }
    FocusRing {
        active: root.showFocus
        grow: -2
        radius: Theme.rSm
    }
    Tip {
        text: root.broken ? root.item.error_detail : root.fileInfo
        wanted: root.hovered
        placement: "bottom"
    }
}
