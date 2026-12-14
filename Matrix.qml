import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.Commons
import qs.Ui
import "Model.js" as Model

// Matrix Rain — fullscreen overlay, one surface per monitor.
//
// A classic digital-rain canvas: columns of halfwidth katakana fall at
// slightly different rates, each column trailing a fading green tail behind a
// bright head. The whole surface is black; click anywhere to stop.
//
// Every open maps a fresh rain surface on each connected output (Variants over
// Quickshell.screens, the same pattern the shutdown cover uses), so a rain
// started while both monitors are on falls across all of them — and a monitor
// plugged in mid-rain picks up its own stream automatically.
//
// Settings (font size, speed, density, trail length, color, leading cursor)
// are read LIVE from the scoped shell API's barConfig copy, so edits made in
// the bar widget's settings popup apply to a running rain without a reload.
// The overlay owns no state of its own beyond the per-surface column model.

Item {
    id: root

    // ----- panel contract (injected by the shell's panel loader) ------------
    property string omarchyPath: Quickshell.env("OMARCHY_PATH")
    property var shell: null
    property var manifest: null

    property bool opened: false

    // ----- settings ---------------------------------------------------------
    // shell.barConfig is a deep JSON copy of the shell config given to the
    // plugin. Find our own bar entry and normalize it; if the widget was
    // removed from the bar mid-session we simply fall back to defaults.
    readonly property var shellEntry: Model.entryFromBarConfig(
        root.shell ? root.shell.barConfig : null, "vpinto.matrix")
    readonly property var settings: Model.resolveSettings(root.shellEntry)
    readonly property int fontSize: root.settings.fontSize
    readonly property int speed: root.settings.speed
    readonly property int density: root.settings.density
    readonly property int trailLength: root.settings.trailLength
    readonly property bool showCursor: root.settings.showCursor
    readonly property string rainColor: root.settings.color

    function open(payloadJson) {
        // Payload intentionally ignored: settings come from shell.json.
        // The Variants model below maps the surfaces; each one starts its own
        // hint fade once its canvas exists.
        root.opened = true
    }

    function close() {
        root.opened = false
    }

    function dismiss() {
        root.opened = false
    }

    // ----- one rain surface per connected output ------------------------------

    Variants {
        model: root.opened ? Quickshell.screens : []

        OverlayWindow {
            // Pin this surface to its own output instead of letting the
            // compositor place it on the focused one.
            screen: modelData
            required property var modelData

            shown: root.opened
            // No keyboard focus: the rain is ambient; clicking is the way out.
            shownKeyboardFocus: WlrKeyboardFocus.None
            WlrLayershell.namespace: "omarchy-matrix"

            // ----- per-surface rain state ---------------------------------
            // One object per column: head (float row, can be negative = above
            // the screen), rate (rows per frame), trail length, and a ring of
            // glyphs. Each monitor gets its own independent column model.
            property var columns: []
            property int gridRows: 0
            property int gridColumns: 0
            property bool hintVisible: true

            // (Re)build the column model for this surface's canvas size and
            // the current font size. Called on open, on resize, and whenever
            // the font size changes.
            function rebuild() {
                var w = rainCanvas.width
                var h = rainCanvas.height
                if (w <= 1 || h <= 1) return

                var metrics = Model.gridMetrics(w, h, root.fontSize)
                gridColumns = metrics.columns
                gridRows = metrics.rows

                var next = []
                // Density is a fraction of the columns: 10 -> every column
                // rains (the classic look), lower values thin the stream out.
                var fraction = root.density / Model.MAX_DENSITY
                for (var i = 0; i < metrics.columns; i++) {
                    // Base trail from the setting, with a per-column jitter so
                    // the streams do not all end at the same row.
                    var trail = Model.columnTrail(root.trailLength)
                    var cells = new Array(metrics.rows)
                    for (var r = 0; r < metrics.rows; r++) cells[r] = Model.randomGlyph()
                    // Most columns start above the screen (staggered entrance); a
                    // third start mid-screen so the first frame is not empty.
                    var head = Math.random() < 0.35
                        ? Math.floor(Math.random() * metrics.rows)
                        : -Math.floor(Math.random() * Math.max(2, metrics.rows * 0.6))
                    next.push({
                        active: Math.random() <= fraction,
                        head: head,
                        acc: 0,
                        rate: 0.55 + Math.random() * 0.9,
                        trail: trail,
                        cells: cells
                    })
                }
                columns = next
                rainCanvas.requestPaint()
            }

            // ----- per-frame update -------------------------------------------

            function step() {
                var rows = gridRows
                if (rows <= 0) return
                var cols = columns
                for (var i = 0; i < cols.length; i++) {
                    var c = cols[i]
                    // Inactive columns (the part of the grid the density
                    // setting switched off) sit still and paint nothing.
                    if (!c.active) continue
                    // Fractional advance: rate is rows/frame, acc accumulates the
                    // remainder so slow speeds still move smoothly over time.
                    c.acc += c.rate
                    while (c.acc >= 1) {
                        c.head += 1
                        c.acc -= 1
                    }
                    // Once the whole trail has left the screen, respawn above it.
                    if (Math.floor(c.head) - c.trail > rows) {
                        c.head = -Math.floor(Math.random() * Math.max(2, rows * 0.5))
                        c.acc = 0
                        // Re-derive the trail from the current setting rather
                        // than drifting, so the slider stays authoritative.
                        c.trail = Model.columnTrail(root.trailLength)
                        // Turnover: a respawned column re-rolls whether it is
                        // still part of the active set, so the density stays
                        // honest as the rain cycles.
                        c.active = Math.random() <= root.density / Model.MAX_DENSITY
                    }
                    // Shimmer: re-randomize a couple of glyphs inside the visible
                    // trail so cells twinkle even while the head advances slowly.
                    for (var s = 0; s < 2; s++) {
                        var row = Math.floor(c.head) - Math.floor(Math.random() * c.trail)
                        if (row >= 0 && row < rows) c.cells[row] = Model.randomGlyph()
                    }
                }
            }

            // ----- painting -----------------------------------------------------

            function draw(ctx) {
                var w = rainCanvas.width
                var h = rainCanvas.height
                if (w <= 1 || h <= 1) return

                // Black field (the canvas paints over the previous frame).
                ctx.fillStyle = "#000000"
                ctx.fillRect(0, 0, w, h)

                var metrics = Model.gridMetrics(w, h, root.fontSize)
                ctx.font = metrics.fontSize + "px monospace"
                ctx.textBaseline = "top"

                var cols = columns
                var count = Math.min(cols.length, metrics.columns)
                var padX = Math.max(1, Math.round(metrics.cellWidth * 0.15))
                var padY = Math.max(1, Math.round(metrics.cellHeight * 0.08))
                // Trail ramp + head shade for the configured color; the
                // default green maps onto the hand-tuned ramp untouched.
                var ramp = Model.rampForColor(root.rainColor)
                var rampLast = ramp.length - 1
                var headFill = Model.headColorFor(root.rainColor)

                for (var i = 0; i < count; i++) {
                    var c = cols[i]
                    if (!c.active) continue
                    var x = i * metrics.cellWidth + padX
                    var headRow = Math.floor(c.head)
                    var trail = Math.min(c.trail, metrics.rows)
                    for (var t = 0; t < trail; t++) {
                        var row = headRow - t
                        if (row < 0 || row >= metrics.rows) continue
                        if (t === 0 && root.showCursor) {
                            ctx.fillStyle = headFill
                        } else {
                            ctx.fillStyle = t < ramp.length ? ramp[t] : ramp[rampLast]
                        }
                        ctx.fillText(c.cells[row], x, row * metrics.cellHeight + padY)
                    }
                }
            }

            // ----- surface --------------------------------------------------------

            // Black field. Kept inside the content item (not PanelWindow.color)
            // so OverlayWindow's reveal fade applies to it like everything else.
            Rectangle {
                id: rainSurface

                anchors.fill: parent
                color: "#000000"
                opacity: root.opened ? 1 : 0
                Behavior on opacity { NumberAnimation { duration: 220 } }

                Canvas {
                    id: rainCanvas

                    anchors.fill: parent
                    onWidthChanged: Qt.callLater(rebuild)
                    onHeightChanged: Qt.callLater(rebuild)

                    onPaint: {
                        var ctx = getContext("2d")
                        draw(ctx)
                    }
                }

                // Click anywhere to stop the rain (on every monitor).
                MouseArea {
                    anchors.fill: parent
                    onClicked: root.close()
                }

                // Transient hint; fades out a couple of seconds after opening.
                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: Style.space(28)
                    text: "click anywhere to stop the rain"
                    color: root.rainColor
                    opacity: hintVisible ? 0.85 : 0
                    Behavior on opacity { NumberAnimation { duration: 700 } }
                    font.family: Style.font.family
                    font.pixelSize: Style.font.bodySmall
                }
            }

            // ----- frame pacing ------------------------------------------------------

            // Interval comes straight from the speed setting; changing speed in
            // the popup retimes the running rain immediately.
            Timer {
                id: frameTimer

                interval: Model.frameIntervalMs(root.speed)
                repeat: true
                running: root.opened && columns.length > 0
                onTriggered: {
                    step()
                    rainCanvas.requestPaint()
                }
            }

            // Rebuild this surface's grid when the font size changes (cell
            // metrics depend on it).
            Connections {
                target: root
                function onFontSizeChanged() { Qt.callLater(rebuild) }
            }

            // Re-roll which columns are active when the density changes, so
            // the slider applies to a running rain immediately. Newly active
            // columns enter from above the screen instead of popping in.
            Connections {
                target: root
                function onDensityChanged() {
                    var fraction = root.density / Model.MAX_DENSITY
                    var cols = columns
                    for (var i = 0; i < cols.length; i++) {
                        var active = Math.random() <= fraction
                        if (active === cols[i].active) continue
                        cols[i].active = active
                        if (active) {
                            cols[i].head = -Math.floor(Math.random() * Math.max(2, gridRows * 0.6))
                            cols[i].acc = 0
                        }
                    }
                    rainCanvas.requestPaint()
                }
            }

            // Re-roll every column's trail when the trail-length setting
            // changes, so the slider applies to a running rain immediately.
            // The grid does not depend on trail length, so no rebuild is
            // needed — only the per-column trail values change.
            Connections {
                target: root
                function onTrailLengthChanged() {
                    var cols = columns
                    for (var i = 0; i < cols.length; i++) {
                        cols[i].trail = Model.columnTrail(root.trailLength)
                    }
                    rainCanvas.requestPaint()
                }
            }

            Component.onCompleted: hintTimer.start()

            Timer {
                id: hintTimer

                interval: 2600
                repeat: false
                onTriggered: hintVisible = false
            }
        }
    }
}