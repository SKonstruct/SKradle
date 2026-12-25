import QtQuick
import com.skradle.app
import QtQuick.Layouts

// Custom-drawn navigation rail. The selection pill is one item whose top and bottom edges animate with different
// durations, so it stretches toward the target and then settles (a "morph"), never a cross-fade.
Rectangle {
    id: root
    property int current: 0
    property bool collapsed: false
    readonly property int expandedWidth: 224
    readonly property int collapsedWidth: 72
    readonly property int targetWidth: collapsed ? collapsedWidth : expandedWidth
    property var items: []            // [{ label, icon }]
    property var itemRefs: []
    property var hidden: []           // indices of items left out
    signal activated(int index)
    signal toggleCollapsed

    width: targetWidth
    color: Theme.sidebar
    clip: true
    Behavior on width {
        NumberAnimation {
            duration: Motion.slow
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Motion.standard
        }
    }

    // Hairline on the content side.
    Rectangle {
        anchors.right: parent.right
        width: 1
        height: parent.height
        color: Theme.border
    }

    Item {
        id: brand
        x: Theme.s3
        y: Theme.s5
        width: root.targetWidth - 2 * Theme.s3
        height: Theme.hLg
        Logo {
            x: Theme.s2
            anchors.verticalCenter: parent.verticalCenter
            tile: false
            size: 40
        }
        Txt {
            x: Theme.s2 + 40 + Theme.s3
            anchors.verticalCenter: parent.verticalCenter
            text: "SKradle"
            kind: "heading"
            font.family: Theme.titleFamily
            font.weight: Font.Medium
            wrapMode: Text.NoWrap
            opacity: root.collapsed ? 0 : 1
            Behavior on opacity {
                NumberAnimation {
                    duration: root.collapsed ? Motion.instant : Motion.base
                }
            }
        }
    }

    property real pillTop: 0
    property real pillBottom: 0
    property int topDur: 0
    property int botDur: 0
    property bool pillReady: false
    Behavior on pillTop {
        enabled: root.pillReady
        NumberAnimation {
            duration: root.topDur
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Motion.standard
        }
    }
    Behavior on pillBottom {
        enabled: root.pillReady
        NumberAnimation {
            duration: root.botDur
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Motion.standard
        }
    }

    function syncPill() {
        const it = rep.itemAt(current);
        if (!it)
            return;
        const top = navCol.y + it.y;
        const bottom = top + it.height;
        const down = top > pillTop;
        topDur = down ? Motion.pillTrail : Motion.pillLead;
        botDur = down ? Motion.pillLead : Motion.pillTrail;
        pillTop = top;
        pillBottom = bottom;
    }
    function snapPill() {
        const ready = pillReady;
        pillReady = false;
        syncPill();
        pillReady = ready;
    }
    onCurrentChanged: syncPill()
    Component.onCompleted: {
        syncPill();
        pillReady = true;
    }

    Item {
        id: pill
        x: navCol.x
        y: root.pillTop
        width: navCol.width
        height: root.pillBottom - root.pillTop
        Rectangle {
            anchors.fill: parent
            radius: Theme.rSm
            color: Theme.stateSelected
        }
        // Accent bar rides along with the pill.
        Rectangle {
            x: 0
            width: 3
            radius: Theme.rXs / 2
            height: Math.min(parent.height - Theme.s4, 20)
            anchors.verticalCenter: parent.verticalCenter
            color: Theme.accent
        }
    }

    ColumnLayout {
        id: navCol
        x: Theme.s3
        y: Theme.s5 + Theme.hLg + Theme.s6
        width: root.targetWidth - 2 * Theme.s3
        spacing: Theme.s1
        Repeater {
            id: rep
            model: root.items
            NavItem {
                required property int index
                required property var modelData
                Layout.fillWidth: true
                text: modelData.label
                glyph: modelData.icon
                visible: !root.hidden.includes(index)
                selected: root.current === index
                collapsed: root.collapsed
                // The rows below an item that appears or goes move at once, and the pill with them.
                onYChanged: if (selected)
                    root.snapPill()
                onClicked: root.activated(index)
                Keys.onUpPressed: root.focusItem(index - 1, -1)
                Keys.onDownPressed: root.focusItem(index + 1, 1)
                Keys.onReturnPressed: root.activated(index)
            }
        }
    }

    // Focuses item `i`, or the next one shown in the direction of `step`.
    function focusItem(i, step) {
        const n = items.length;
        let idx = (i + n) % n;
        while (hidden.includes(idx))
            idx = (idx + step + n) % n;
        const it = rep.itemAt(idx);
        if (it) {
            it.forceActiveFocus(Qt.TabFocusReason);
            activated(idx);
        }
    }

    // Community and support links (brand icons), one above the other: icon and label, icon only when collapsed.
    ColumnLayout {
        id: links
        x: Theme.s3
        width: root.targetWidth - 2 * Theme.s3
        anchors.bottom: collapseBtn.top
        anchors.bottomMargin: Theme.s3
        spacing: Theme.s1
        NavItem {
            Layout.fillWidth: true
            glyph: "discord"
            text: qsTr("Discord")
            collapsed: root.collapsed
            Accessible.role: Accessible.Button
            Accessible.description: qsTr("Join the Discord")
            onClicked: Qt.openUrlExternally("https://dankware.alwaysdata.net/discord")
        }
        NavItem {
            Layout.fillWidth: true
            glyph: "bmc"
            text: qsTr("Buy me a coffee")
            collapsed: root.collapsed
            Accessible.role: Accessible.Button
            onClicked: Qt.openUrlExternally("https://buymeacoffee.com/sirdankk")
        }
    }

    NavItem {
        id: collapseBtn
        x: Theme.s3
        width: root.targetWidth - 2 * Theme.s3
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Theme.s4
        glyph: "panel"
        text: qsTr("Collapse sidebar")
        collapsed: root.collapsed
        Accessible.role: Accessible.Button
        Accessible.name: root.collapsed ? qsTr("Expand sidebar") : qsTr("Collapse sidebar")
        onClicked: root.toggleCollapsed()
        Tip {
            text: qsTr("Expand sidebar")
            wanted: root.collapsed && collapseBtn.hovered
        }
    }
}
