import QtQuick
import com.skradle.app
import QtQuick.Controls
import QtQuick.Layouts

// One mod, 64 px: picture, then two lines (title with version and author; one line of description, or the problem
// when there is one), the type tags and the switch on the right. Clicking selects (the page decides what that means
// with the modifier keys). Selected = a 3 px accent bar on the left edge plus the raised fill; the switch stays the
// only thing that is pink for "on".
Control {
    id: root
    required property var item
    property bool selected: false
    property bool showFocus: false
    property bool canToggle: true
    property int tagsWidth: 132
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
    readonly property int shownTags: Math.min(item.tags.length, 2)
    readonly property string firstWarning: item.warnings.length > 0 ? item.warnings[0] : ""
    readonly property string fileInfo: (item.file_note.length > 0 ? item.file_note + " \u00B7 " : "") + ModsText.sizeText(item.size) + (item.container === "modpack" ? " \u00B7 " + (item.parts === 1 ? qsTr("1 mod") : qsTr("%1 mods").arg(item.parts)) : "")
    // Mods that change the same files: who wins is the one lower in the list. Not a "warning" (nothing is wrong), but said.
    readonly property var conflictLines: item.enabled ? item.conflicts.map(c => c.other_wins ? qsTr("Overridden by %1 on %n file(s)", "", c.count).arg(c.other) : qsTr("Overrides %1 on %n file(s)", "", c.count).arg(c.other)) : []
    readonly property string conflictText: conflictLines.length === 0 ? "" : conflictLines[0] + (conflictLines.length > 1 ? " " + qsTr("(+%1 more)").arg(conflictLines.length - 1) : "")
    readonly property string conflictDetail: item.conflicts.map(c => (c.other_wins ? qsTr("Overridden by %1 on %n file(s)", "", c.count).arg(c.other) : qsTr("Overrides %1 on %n file(s)", "", c.count).arg(c.other)) + ": " + c.examples.join(", ") + (c.count > c.examples.length ? ", \u2026" : "")).join("\n")
    readonly property string problem: broken ? item.error : item.incompatible ? qsTr("Built for another game version, so it is skipped at launch") : firstWarning + (item.warnings.length > 1 ? " " + qsTr("(+%1 more)").arg(item.warnings.length - 1) : "")
    // Not a problem to fix, so not a warning: it waits for the player's answer.
    readonly property string note: item.needs_ok ? qsTr("Runs its own code, so it stays off until you allow it") : conflictText
    hoverEnabled: true
    activeFocusOnTab: false
    // The picture is a square tile flush to the card's left, top and bottom edges (inside its 1 px border), so the
    // text block starts after it. The height follows the text when a font runs tall, never below 64.
    readonly property int tile: Math.max(0, height - 2)
    implicitHeight: Math.max(Theme.hRow + Theme.s2, (contentItem ? contentItem.implicitHeight : 0) + topPadding + bottomPadding)
    leftPadding: tile + Theme.s3
    rightPadding: Theme.s4
    topPadding: Theme.s3
    bottomPadding: Theme.s3
    Accessible.role: Accessible.ListItem
    Accessible.selected: selected
    Accessible.focusable: true
    Accessible.name: [item.name, ...item.tags.map(t => ModsText.tagLabel(t))].join(", ") + ", " + (item.enabled ? qsTr("enabled") : qsTr("disabled")) + (problem.length > 0 ? ", " + problem : "")
    Accessible.description: fileInfo + (note.length > 0 ? ". " + note : "")
    transform: Translate {
        y: root.dragging ? dragHandler.translation.y : 0
    }
    z: root.dragging ? 10 : 0
    opacity: root.dragging ? 0.85 : 1

    background: Card {
        elevation: 0
        fill: root.selected ? Theme.raised : (root.hovered ? Theme.cardHover : Theme.card)
        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.LeftButton
            onClicked: mouse => root.clicked(mouse.modifiers)
        }
    }

    contentItem: RowLayout {
        spacing: Theme.s3
        // Picture and text; dims when the mod is off.
        RowLayout {
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignVCenter
            spacing: Theme.s3
            opacity: root.item.enabled ? 1 : 0.65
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
                        font.weight: Font.Medium
                        wrapMode: Text.NoWrap
                        elide: Text.ElideRight
                    }
                    Txt {
                        id: metaTxt
                        Layout.fillWidth: true
                        Layout.preferredWidth: 0
                        visible: text.length > 0
                        readonly property var bits: [root.item.version.length > 0 ? "v" + root.item.version : "", root.item.author.length > 0 ? qsTr("by %1").arg(root.item.author) : ""]
                        text: bits.filter(b => b.length > 0).join(" \u00B7 ")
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
                        visible: root.problem.length > 0 || root.note.length > 0
                        name: root.broken ? "error" : root.problem.length > 0 ? "warning" : "info"
                        size: 14
                        color: root.broken ? Theme.danger : root.problem.length > 0 ? Theme.amberText : Theme.accentFg
                    }
                    Txt {
                        id: lineTxt
                        Layout.fillWidth: true
                        text: root.problem.length > 0 ? root.problem : root.note.length > 0 ? root.note : root.item.description.length > 0 ? root.item.description.replace(/\s+/g, " ") : root.fileInfo
                        kind: "caption"
                        color: root.broken ? Theme.danger : root.problem.length > 0 ? Theme.amberText : root.note.length > 0 ? Theme.text : Theme.textSecondary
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
        // Type tags; at most two, the rest as a count.
        Row {
            Layout.preferredWidth: root.tagsWidth
            Layout.alignment: Qt.AlignVCenter
            layoutDirection: Qt.RightToLeft
            spacing: Theme.s1
            opacity: root.item.enabled ? 1 : 0.65
            visible: root.item.tags.length > 0
            Tag {
                visible: root.item.tags.length > 2
                text: "+" + (root.item.tags.length - 2)
                Accessible.ignored: true
            }
            Repeater {
                model: root.item.tags.slice(0, 2).reverse()
                delegate: Tag {
                    required property string modelData
                    text: ModsText.tagLabel(modelData)
                    kind: modelData === "code" ? "warn" : "neutral"
                    Accessible.ignored: true
                }
            }
        }
        // The drag handle (only when the order can be changed).
        Item {
            Layout.alignment: Qt.AlignVCenter
            Layout.preferredWidth: root.reorderable ? 28 : 0
            Layout.preferredHeight: 36
            visible: root.reorderable
            Accessible.role: Accessible.Button
            Accessible.name: qsTr("Drag to change the order of %1").arg(root.item.name)
            Icon {
                anchors.centerIn: parent
                name: "grip"
                size: 18
                color: gripHover.hovered || root.dragging ? Theme.text : Theme.textTertiary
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
    // Flush left, top and bottom; the card's rounded corners clip it.
    ModImage {
        x: 1
        y: 1
        width: root.tile
        height: root.tile
        radius: Theme.rMd - 1
        source: root.item.image
        name: root.item.name
        warned: root.warned
        opacity: root.item.enabled ? 1 : 0.65
        Behavior on opacity {
            NumberAnimation {
                duration: Motion.base
            }
        }
    }
    // The selection cue, over the picture's edge.
    Rectangle {
        visible: root.selected
        x: 0
        y: Theme.s2
        width: 3
        height: root.height - 2 * Theme.s2
        radius: Theme.rXs
        color: Theme.accent
    }
    FocusRing {
        active: root.showFocus
        grow: 3
        radius: Theme.rMd + 3
    }
    Tip {
        text: root.broken ? root.item.error_detail : root.fileInfo
        wanted: root.hovered
        placement: "bottom"
    }
}
