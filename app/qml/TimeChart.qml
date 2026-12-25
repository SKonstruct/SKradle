import QtQuick
import com.skradle.app

// An area chart of players over time, drawn on a Canvas in the theme's colours: two grid lines, three time labels along
// the bottom, and a marker with the count under the pointer. `points` is a list of [seconds since 1970, count]. With fewer
// than three points it says there is not enough data yet instead of drawing nothing.
// `stage`: the launch card's version, fading in from the left, with no labels and a live dot at the last point.
Item {
    id: root
    property string title
    property var points: []
    // "hour" (HH:mm), "weekday" (Mon) or "date" (23 Nov): how the time labels read.
    property string labels: "hour"
    // Seconds the chart spans, ending now; fixes the left edge so a young history sits at the right, as it should.
    property real span: 86400
    property real now: Date.now() / 1000
    property bool stage: false
    readonly property bool enough: points.length >= 3
    readonly property var peak: PlayerStats.peakOf(points)
    // The plot area inside the canvas, in pixels (the canvas and the hover marker share it).
    readonly property real padRight: stage ? Theme.s6 : 0
    readonly property real padTop: stage ? Theme.s16 + Theme.s10 : Theme.s2
    readonly property real padBottom: stage ? 0 : Theme.s6
    // Index into `points` of the point under the pointer, -1 when none.
    property int hoverIndex: -1
    implicitHeight: 150
    Accessible.role: Accessible.Graphic
    Accessible.name: enough ? qsTr("%1: busiest %2 players").arg(title).arg(peak ? peak[1] : 0) : qsTr("%1: not enough data yet").arg(title)

    function stamp(sec) {
        const d = new Date(sec * 1000);
        return labels === "weekday" ? Qt.formatDate(d, "ddd") : labels === "date" ? Qt.formatDate(d, "d MMM") : Qt.formatTime(d, "HH:mm");
    }
    function niceMax(v) {
        if (v <= 10)
            return 10;
        const mag = Math.pow(10, Math.floor(Math.log10(v)));
        for (const m of [1, 1.5, 2, 2.5, 3, 4, 5, 6, 8, 10])
            if (m * mag >= v)
                return m * mag;
        return 10 * mag;
    }
    readonly property real topN: peak ? (stage ? peak[1] : niceMax(peak[1] * 1.08)) : 10
    function xAt(t, w) {
        return Math.max(0, Math.min(1, (t - now + span) / span)) * (w - padRight);
    }
    function yAt(n, h) {
        const ph = h - padTop - padBottom;
        return padTop + ph - n / Math.max(1, topN) * ph;
    }
    // The point nearest in time to the pointer at x, or -1 outside the plot.
    function indexAt(x, w) {
        if (!enough || x < 0 || x > w - padRight)
            return -1;
        const t = now - span + x / (w - padRight) * span;
        let best = -1, dist = Infinity;
        for (let i = 0; i < points.length; i++) {
            const d = Math.abs(points[i][0] - t);
            if (d < dist) {
                dist = d;
                best = i;
            }
        }
        return best;
    }
    onPointsChanged: {
        hoverIndex = -1;
        canvas.requestPaint();
    }
    onNowChanged: canvas.requestPaint()
    Connections {
        target: Theme
        function onDarkChanged() {
            canvas.requestPaint();
        }
    }

    Canvas {
        id: canvas
        anchors.fill: parent
        visible: root.enough
        onWidthChanged: requestPaint()
        onHeightChanged: requestPaint()
        // Solid, or on the stage fading in over the first 30 %.
        function ink(ctx, c) {
            if (!root.stage)
                return c;
            const g = ctx.createLinearGradient(0, 0, width, 0);
            g.addColorStop(0, Qt.rgba(c.r, c.g, c.b, 0));
            g.addColorStop(0.3, c);
            g.addColorStop(1, c);
            return g;
        }
        onPaint: {
            const ctx = getContext("2d");
            ctx.reset();
            const w = width, h = height, base = h - root.padBottom;
            if (w <= root.padRight || base <= root.padTop || !root.enough)
                return;
            ctx.lineWidth = 1;
            ctx.strokeStyle = Theme.border;
            if (!root.stage)
                for (const gy of [Math.round((root.padTop + base) / 2) + 0.5, Math.round(base) - 0.5]) {
                    ctx.beginPath();
                    ctx.moveTo(0, gy);
                    ctx.lineTo(w, gy);
                    ctx.stroke();
                }
            const pts = root.points;
            const line = () => {
                for (const p of pts)
                    ctx.lineTo(root.xAt(p[0], w), root.yAt(p[1], h));
            };
            const last = pts[pts.length - 1];
            ctx.beginPath();
            ctx.moveTo(root.xAt(pts[0][0], w), base);
            line();
            ctx.lineTo(root.xAt(last[0], w), base);
            ctx.closePath();
            ctx.fillStyle = ink(ctx, Theme.accentTint);
            ctx.fill();
            ctx.beginPath();
            ctx.moveTo(root.xAt(pts[0][0], w), root.yAt(pts[0][1], h));
            line();
            ctx.lineWidth = 2;
            ctx.lineJoin = "round";
            ctx.strokeStyle = ink(ctx, Theme.accentFg);
            ctx.stroke();
            if (root.stage) {
                ctx.beginPath();
                ctx.arc(root.xAt(last[0], w), root.yAt(last[1], h), 5, 0, Math.PI * 2);
                ctx.fillStyle = Theme.ok;
                ctx.fill();
            }
        }
    }
    Repeater {
        model: root.stage || !root.enough ? 0 : 3
        Txt {
            required property int index
            x: index * (root.width - width) / 2
            y: root.height - height
            kind: "caption"
            color: Theme.textTertiary
            numeric: true
            wrapMode: Text.NoWrap
            text: root.stamp(root.now - root.span * (1 - index / 2))
            Accessible.role: Accessible.StaticText
            Accessible.name: text
        }
    }
    HoverHandler {
        enabled: root.enough
        cursorShape: Qt.CrossCursor
        onPointChanged: root.hoverIndex = root.indexAt(point.position.x, root.width)
        onHoveredChanged: if (!hovered)
            root.hoverIndex = -1
    }
    // The guide line, the marked point and a tip with the count and the time under the pointer.
    Item {
        id: hoverLayer
        anchors.fill: parent
        visible: root.hoverIndex >= 0 && root.hoverIndex < root.points.length
        readonly property var pt: visible ? root.points[root.hoverIndex] : null
        readonly property real px: pt ? root.xAt(pt[0], width) : 0
        readonly property real py: pt ? root.yAt(pt[1], height) : 0
        Rectangle {
            x: hoverLayer.px - 0.5
            y: root.padTop
            width: 1
            height: hoverLayer.height - root.padTop - root.padBottom
            color: Theme.textTertiary
            opacity: 0.7
        }
        Rectangle {
            x: hoverLayer.px - 5
            y: hoverLayer.py - 5
            width: 10
            height: 10
            radius: 5
            color: Theme.accentFg
            border.width: 2
            border.color: Theme.card
        }
        Rectangle {
            readonly property bool flip: hoverLayer.px > hoverLayer.width / 2
            x: flip ? hoverLayer.px - width - Theme.s3 : hoverLayer.px + Theme.s3
            y: Math.max(0, Math.min(hoverLayer.height - root.padBottom - height, hoverLayer.py - height / 2))
            width: tipLabel.implicitWidth + 2 * Theme.s2
            height: tipLabel.implicitHeight + 2 * Theme.s1
            radius: Theme.rXs
            color: Theme.tipBg
            border.width: 1
            border.color: Theme.tipBorder
            Txt {
                id: tipLabel
                anchors.centerIn: parent
                kind: "caption"
                numeric: true
                wrapMode: Text.NoWrap
                color: Theme.tipText
                text: hoverLayer.pt ? qsTr("%n players", "", hoverLayer.pt[1]) + "\n" + Qt.formatDateTime(new Date(hoverLayer.pt[0] * 1000), "ddd d MMM HH:mm") : ""
            }
        }
    }
    Txt {
        anchors.centerIn: parent
        visible: !root.enough && !root.stage
        text: qsTr("Not enough data yet.")
        color: Theme.textSecondary
    }
}
