import QtQuick
import qs.Common

// Line chart of `values` (and `secondaryValues`), 0..maximum unless autoRange.
Canvas {
    id: root
    property var values: []
    property var secondaryValues: []
    property real maximum: 0
    property real minimum: 0
    property bool autoRange: false
    property int historyLength: 0
    property color lineColor: Theme.primary
    property color secondaryLineColor: Theme.tertiary

    onValuesChanged: requestPaint()
    onSecondaryValuesChanged: requestPaint()
    onWidthChanged: requestPaint()
    onHeightChanged: requestPaint()

    function range() {
        const all = (values || []).concat(secondaryValues || []).filter(v => typeof v === "number" && isFinite(v));
        let lo = minimum, hi = maximum;
        if (autoRange || hi <= lo) {
            lo = all.length ? Math.min.apply(null, all) : 0;
            hi = all.length ? Math.max.apply(null, all) : 1;
            const p = (hi - lo || 1) * 0.15;
            lo -= p; hi += p;
        }
        return [lo, hi];
    }
    function line(ctx, series, color, lo, hi) {
        const s = series || [];
        if (s.length < 2) return;
        const n = Math.max(historyLength, s.length);
        ctx.beginPath();
        for (let i = 0; i < s.length; i++) {
            const x = (n - s.length + i) / (n - 1) * width;
            const y = height - 1 - (s[i] - lo) / (hi - lo) * (height - 2);
            i ? ctx.lineTo(x, y) : ctx.moveTo(x, y);
        }
        ctx.strokeStyle = color;
        ctx.lineWidth = 2;
        ctx.stroke();
        ctx.lineTo(width, height);
        ctx.lineTo((n - s.length) / (n - 1) * width, height);
        ctx.closePath();
        ctx.fillStyle = Theme.withAlpha(color, 0.12);
        ctx.fill();
    }
    onPaint: {
        const ctx = getContext("2d");
        ctx.reset();
        const r = range();
        line(ctx, values, lineColor, r[0], r[1]);
        line(ctx, secondaryValues, secondaryLineColor, r[0], r[1]);
    }
}
