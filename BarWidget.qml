import QtQuick
import QtQuick.Layouts
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

// Matrix Rain — bar widget.
//
// Left click  : start / stop the rain (the plugin's fullscreen overlay).
// Right click : settings popup (font size, speed, density, trail length,
//               color, leading cursor, idle auto-start).
//
// The rain itself lives in Matrix.qml (the overlay entry point). This widget
// only flips it on and off through the scoped shell API and edits the widget
// entry in shell.json. Settings are read through Model.resolveSettings so a
// broken or partial entry can never crash the bar.

BarWidget {
    id: root

    moduleName: "vpinto.matrix"

    implicitWidth: widgetButton.implicitWidth
    implicitHeight: widgetButton.implicitHeight

    readonly property string pluginId: "vpinto.matrix"

    // Resolved (clamped, complete) settings, recomputed whenever the host
    // injects a new settings object or we apply a local change.
    readonly property var resolved: Model.resolveSettings(root.settings)

    property bool popupOpen: false
    property bool rainRunning: false
    property string statusText: ""
    // True when the idle monitor (not the user) opened the rain, so it can be
    // closed again the moment the user comes back.
    property bool autoStartedByIdle: false

    // ----- idle timeout source ----------------------------------------------
    //
    // The Power Saving plugin (Omarchy's idle replacement) is where the user
    // picks how long until the idle experience kicks in. While it is on the
    // bar the rain follows its screensaver timeout — one knob, and the two can
    // never drift apart. This plugin's own "Idle after" slider is the fallback
    // for when that plugin is not installed. The shell keeps the scoped
    // barConfig copy in sync, so a change in the Power Saving panel lands here
    // live (the re-arm pulse below covers the monitor rebind).

    readonly property var hostBarConfig: (root.bar && root.bar.shell) ? root.bar.shell.barConfig : null
    readonly property var powerSavingScreensaverSeconds: Model.powerSavingScreensaverSeconds(root.hostBarConfig)
    readonly property bool followsPowerSaving: root.powerSavingScreensaverSeconds !== null
    readonly property int effectiveIdleSeconds: root.followsPowerSaving
        ? root.powerSavingScreensaverSeconds
        : root.resolved.idleSeconds

    // ----- idle auto-start ---------------------------------------------------
    //
    // Quickshell's IdleMonitor watches the seat for input. After the configured
    // number of quiet seconds it flips isIdle and we start the rain through the
    // same summon/hide path the glyph uses; the first movement back stops a
    // rain we started ourselves. A rain the user started manually is left
    // running until they close it.
    //
    // The monitor lives here rather than in Matrix.qml because the bar widget
    // is always loaded, while the overlay's Loader only instantiates Matrix.qml
    // after its first summon — a monitor inside the overlay could never fire
    // before the rain exists.

    // Retiming an IdleMonitor can reuse the old notification's address and
    // never rebind isIdle (the shell's own idle service documents this and
    // works around it the same way: pulse the monitor off, through a null
    // notification, and back on ~150 ms later). Every timeout change — the
    // settings arriving after creation, a slider move, an IPC edit — goes
    // through this pulse. While idle the pulse would read as the user coming
    // back, so it waits for activity first.
    Timer {
        id: idleMonitorRearmTimer
        interval: 150
        repeat: false
    }

    IdleMonitor {
        id: idleMonitor
        enabled: root.resolved.idleAutoStart && !idleMonitorRearmTimer.running
        timeout: root.effectiveIdleSeconds
        // Respect idle inhibitors: while a window is inhibiting idle (a media
        // player such as IPTVnator/mpv, or an `idleinhibit` windowrule) the
        // rain stays away — the same rule the Omarchy screensaver follows, so
        // the rain never covers something you are watching.
        respectInhibitors: true

        onTimeoutChanged: {
            if (!isIdle) idleMonitorRearmTimer.restart()
        }
        onIsIdleChanged: {
            // The overlay can also be closed by clicking it, so re-sync the
            // tracked state before deciding anything.
            root.refreshRainState()
            if (isIdle) {
                if (!root.rainRunning) {
                    var s = root.shellApi()
                    if (s && typeof s.summon === "function") {
                        root.autoStartedByIdle = true
                        s.summon(root.pluginId, "")
                        root.rainRunning = true
                    }
                }
            } else if (root.autoStartedByIdle) {
                root.autoStartedByIdle = false
                if (root.rainRunning) {
                    var h = root.shellApi()
                    if (h && typeof h.hide === "function") {
                        h.hide(root.pluginId)
                        root.rainRunning = false
                    }
                }
            }
        }
    }

    // ----- scoped shell API -------------------------------------------------
    // Third-party plugins get a scoped shell: summon/hide/toggle plus a deep
    // JSON copy of barConfig. updateEntryInline is present but may be a no-op
    // in unusual placements, so every caller degrades gracefully.

    function shellApi() {
        return root.bar && root.bar.shell ? root.bar.shell : null
    }

    function refreshRainState() {
        var s = shellApi()
        if (s && typeof s.isPluginOpen === "function") {
            root.rainRunning = s.isPluginOpen(root.pluginId) === true
        }
    }

    // PopupCard closes itself through its owner when the outside-click focus
    // grab is cleared, and the bar closes the active popout through its owner
    // when another widget opens one (Bar.requestPopout). Without these two
    // callbacks PopupCard falls back to forcing its own `open` false, which
    // breaks the `open: popupOpen` binding below and leaves popupOpen stuck
    // true — the popup could then never be reopened. Every first-party widget
    // that binds a PopupCard to an owner property defines the same callbacks
    // (services/media, panels/clock, panels/weather); this plugin must too.
    function close() {
        root.popupOpen = false
    }

    function closeForPopoutSwitch() {
        root.popupOpen = false
    }

    function toggleRain() {
        var s = shellApi()
        if (!s || typeof s.summon !== "function") {
            root.statusText = "Shell API unavailable"
            return
        }
        // Manual control wins: whatever the idle monitor decides next starts
        // from a clean slate.
        root.autoStartedByIdle = false
        if (root.rainRunning) {
            s.hide(root.pluginId)
            root.rainRunning = false
        } else {
            s.summon(root.pluginId, "")
            root.rainRunning = true
        }
    }

    function openSettings() {
        root.popupOpen = !root.popupOpen
        root.statusText = ""
        if (root.popupOpen) refreshRainState()
    }

    // ----- settings persistence ---------------------------------------------

    // Apply one setting locally (live slider feedback). The overlay reads its
    // own settings live from shell.json, so persisting is what makes a change
    // visible to the rain; local application keeps the UI responsive.
    function applyLocal(name, value) {
        var delta = {}
        delta[name] = value
        root.settings = Model.mergedEntry(root.settings, delta)
    }

    function persistSettings() {
        var next = Model.resolveSettings(root.settings)
        root.settings = next
        var s = shellApi()
        if (s && typeof s.updateEntryInline === "function") {
            s.updateEntryInline(root.pluginId, next)
            root.statusText = "Saved to shell.json"
        } else {
            root.statusText = "Saved for this session only"
        }
    }

    function setShowCursor(on) {
        root.applyLocal("showCursor", on === true)
        root.persistSettings()
    }

    // Apply a color from a swatch or the hex field. Anything Model cannot
    // normalize is rejected: the field snaps back to the current color and
    // nothing is persisted.
    function applyColor(value) {
        var normalized = Model.normalizeColor(value)
        if (!normalized) {
            colorField.text = root.resolved.color
            root.statusText = "Not a color — use #RRGGBB"
            return
        }
        colorField.text = normalized
        root.applyLocal("color", normalized)
        root.persistSettings()
    }

    function setIdleAutoStart(on) {
        root.applyLocal("idleAutoStart", on === true)
        root.persistSettings()
    }

    function setIdleMinutes(minutes) {
        root.applyLocal("idleSeconds", Model.idleSecondsForMinutes(minutes))
        root.persistSettings()
    }

    function resetSettings() {
        root.settings = Model.resolveSettings({})
        root.persistSettings()
    }

    // ----- bar glyph ---------------------------------------------------------

    WidgetButton {
        id: widgetButton

        anchors.fill: parent
        bar: root.bar
        text: "ｱ"
        active: root.rainRunning
        activeColor: root.resolved.color
        tooltipText: "Matrix rain — click: start/stop, right-click: settings"

        onPressed: function(button) {
            if (button === Qt.RightButton) {
                root.openSettings()
            } else {
                root.toggleRain()
            }
        }
    }

    // ----- settings popup ----------------------------------------------------

    readonly property color popupText: Commons.Color.popups.text
    readonly property color popupDim: Util.alpha(Commons.Color.popups.text, 0.65)

    PopupCard {
        id: popup

        anchorItem: root
        bar: root.bar
        owner: root
        open: root.popupOpen
        contentWidth: popup.fittedContentWidth(Style.space(320))
        contentHeight: popup.fittedContentHeight(popupColumn.implicitHeight)

        Column {
            id: popupColumn

            anchors.fill: parent
            spacing: Style.space(10)

            // Header: title + status line.
            Column {
                width: parent.width
                spacing: Style.space(2)

                Text {
                    text: "Matrix Rain"
                    color: root.popupText
                    font.family: Style.font.family
                    font.pixelSize: Style.font.subtitle
                    font.bold: true
                }
                Text {
                    text: root.statusText
                    color: root.popupDim
                    font.family: Style.font.family
                    font.pixelSize: Style.font.bodySmall
                    visible: root.statusText !== ""
                }
            }

            PanelSeparator {
                width: parent.width
                foreground: root.popupDim
            }

            // Font size.
            Column {
                width: parent.width
                spacing: Style.space(4)

                RowLayout {
                    width: parent.width
                    spacing: Style.space(8)

                    Text {
                        Layout.fillWidth: true
                        text: "Font Size"
                        color: root.popupText
                        font.family: Style.font.family
                        font.pixelSize: Style.font.body
                    }
                    Text {
                        text: root.resolved.fontSize + " px"
                        color: root.popupDim
                        font.family: Style.font.family
                        font.pixelSize: Style.font.bodySmall
                    }
                }

                PanelSlider {
                    width: parent.width
                    bar: root.bar
                    value: root.resolved.fontSize
                    minimum: Model.MIN_FONT_SIZE
                    maximum: Model.MAX_FONT_SIZE
                    step: 1
                    integer: true
                    onMoved: function(value) {
                        root.applyLocal("fontSize", Math.round(value))
                    }
                    onReleased: function(value) {
                        root.applyLocal("fontSize", Math.round(value))
                        root.persistSettings()
                    }
                }
            }

            // Animation speed.
            Column {
                width: parent.width
                spacing: Style.space(4)

                RowLayout {
                    width: parent.width
                    spacing: Style.space(8)

                    Text {
                        Layout.fillWidth: true
                        text: "Speed"
                        color: root.popupText
                        font.family: Style.font.family
                        font.pixelSize: Style.font.body
                    }
                    Text {
                        text: root.resolved.speed + " / " + Model.MAX_SPEED
                        color: root.popupDim
                        font.family: Style.font.family
                        font.pixelSize: Style.font.bodySmall
                    }
                }

                PanelSlider {
                    width: parent.width
                    bar: root.bar
                    value: root.resolved.speed
                    minimum: Model.MIN_SPEED
                    maximum: Model.MAX_SPEED
                    step: 1
                    integer: true
                    onMoved: function(value) {
                        root.applyLocal("speed", Math.round(value))
                    }
                    onReleased: function(value) {
                        root.applyLocal("speed", Math.round(value))
                        root.persistSettings()
                    }
                }
            }

            // Density: how many of the columns carry rain. 10 is the classic
            // full rain; lower values thin the stream out.
            Column {
                width: parent.width
                spacing: Style.space(4)

                RowLayout {
                    width: parent.width
                    spacing: Style.space(8)

                    Text {
                        Layout.fillWidth: true
                        text: "Density"
                        color: root.popupText
                        font.family: Style.font.family
                        font.pixelSize: Style.font.body
                    }
                    Text {
                        text: root.resolved.density + " / " + Model.MAX_DENSITY
                        color: root.popupDim
                        font.family: Style.font.family
                        font.pixelSize: Style.font.bodySmall
                    }
                }

                PanelSlider {
                    width: parent.width
                    bar: root.bar
                    value: root.resolved.density
                    minimum: Model.MIN_DENSITY
                    maximum: Model.MAX_DENSITY
                    step: 1
                    integer: true
                    onMoved: function(value) {
                        root.applyLocal("density", Math.round(value))
                    }
                    onReleased: function(value) {
                        root.applyLocal("density", Math.round(value))
                        root.persistSettings()
                    }
                }
            }

            // Trail length: how many cells the fading tail behind each head
            // paints. Every column gets a small jitter around the base so the
            // streams do not all end at the same row. Applies live.
            Column {
                width: parent.width
                spacing: Style.space(4)

                RowLayout {
                    width: parent.width
                    spacing: Style.space(8)

                    Text {
                        Layout.fillWidth: true
                        text: "Trail length"
                        color: root.popupText
                        font.family: Style.font.family
                        font.pixelSize: Style.font.body
                    }
                    Text {
                        text: root.resolved.trailLength + " cells"
                        color: root.popupDim
                        font.family: Style.font.family
                        font.pixelSize: Style.font.bodySmall
                    }
                }

                PanelSlider {
                    width: parent.width
                    bar: root.bar
                    value: root.resolved.trailLength
                    minimum: Model.MIN_TRAIL_LENGTH
                    maximum: Model.MAX_TRAIL_LENGTH
                    step: 1
                    integer: true
                    onMoved: function(value) {
                        root.applyLocal("trailLength", Math.round(value))
                    }
                    onReleased: function(value) {
                        root.applyLocal("trailLength", Math.round(value))
                        root.persistSettings()
                    }
                }
            }

            PanelSeparator {
                width: parent.width
                foreground: root.popupDim
            }

            // Leading cursor toggle.
            RowLayout {
                width: parent.width
                spacing: Style.space(8)

                Text {
                    Layout.fillWidth: true
                    text: "Leading cursor"
                    color: root.popupText
                    font.family: Style.font.family
                    font.pixelSize: Style.font.body
                }
                ToggleSwitch {
                    checked: root.resolved.showCursor
                    foreground: root.popupText
                    // ToggleSwitch never flips `checked` itself — it emits
                    // toggled() and the owner owns the value. Invert the
                    // current state here; re-applying `checked` would be a
                    // no-op and the knob would never move.
                    onToggled: root.setShowCursor(!checked)
                }
            }

            // Rain color: preset swatches or a hand-typed hex value. Green is
            // the classic default; anything Model.normalizeColor accepts is
            // saved, anything else is rejected and the field snaps back.
            Column {
                width: parent.width
                spacing: Style.space(6)

                RowLayout {
                    width: parent.width
                    spacing: Style.space(8)

                    Text {
                        Layout.fillWidth: true
                        text: "Color"
                        color: root.popupText
                        font.family: Style.font.family
                        font.pixelSize: Style.font.body
                    }
                    Text {
                        text: root.resolved.color
                        color: root.popupDim
                        font.family: Style.font.family
                        font.pixelSize: Style.font.bodySmall
                    }
                }

                RowLayout {
                    width: parent.width
                    spacing: Style.space(6)

                    Repeater {
                        model: Model.PRESET_COLORS
                        delegate: Rectangle {
                            required property var modelData
                            width: 16
                            height: 16
                            radius: 4
                            color: modelData
                            // Case-insensitive: presets are spelled uppercase,
                            // resolved colors are normalized lowercase.
                            border.width: String(modelData).toLowerCase() === String(root.resolved.color).toLowerCase() ? 2 : 0
                            border.color: root.popupText
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.applyColor(modelData)
                            }
                        }
                    }

                    Item { Layout.fillWidth: true }

                    TextField {
                        id: colorField
                        Layout.preferredWidth: 92
                        text: root.resolved.color
                        placeholderText: "#RRGGBB"
                        foreground: root.popupText
                        font.family: Style.font.family
                        font.pixelSize: Style.font.bodySmall
                        validator: RegularExpressionValidator {
                            regularExpression: /^#?[0-9a-f]{6}$/i
                        }
                        onAccepted: root.applyColor(text)
                    }
                }
            }

            PanelSeparator {
                width: parent.width
                foreground: root.popupDim
            }

            // Idle auto-start: the rain behaves like a screensaver.
            RowLayout {
                width: parent.width
                spacing: Style.space(8)

                Text {
                    Layout.fillWidth: true
                    text: "Auto-start when idle"
                    color: root.popupText
                    font.family: Style.font.family
                    font.pixelSize: Style.font.body
                }
                ToggleSwitch {
                    checked: root.resolved.idleAutoStart
                    foreground: root.popupText
                    // Same owner-owns-the-value contract as above: invert.
                    onToggled: root.setIdleAutoStart(!checked)
                }
            }

            Column {
                width: parent.width
                spacing: Style.space(4)
                visible: root.resolved.idleAutoStart

                RowLayout {
                    width: parent.width
                    spacing: Style.space(8)

                    Text {
                        Layout.fillWidth: true
                        text: "Idle after"
                        color: root.popupText
                        font.family: Style.font.family
                        font.pixelSize: Style.font.body
                    }
                    Text {
                        text: root.followsPowerSaving
                            ? Model.idleMinutesForSeconds(root.powerSavingScreensaverSeconds) + " min · Power Saving"
                            : Model.idleMinutesForSeconds(root.resolved.idleSeconds) + " min"
                        color: root.popupDim
                        font.family: Style.font.family
                        font.pixelSize: Style.font.bodySmall
                    }
                }

                PanelSlider {
                    width: parent.width
                    bar: root.bar
                    // Hidden while following the Power Saving screensaver
                    // timeout — that panel is where the delay is set.
                    visible: !root.followsPowerSaving
                    value: Model.idleMinutesForSeconds(root.resolved.idleSeconds)
                    minimum: Model.MIN_IDLE_SECONDS / 60
                    maximum: Model.MAX_IDLE_SECONDS / 60
                    step: 1
                    integer: true
                    onMoved: function(value) {
                        root.applyLocal("idleSeconds", Model.idleSecondsForMinutes(Math.round(value)))
                    }
                    onReleased: function(value) {
                        root.applyLocal("idleSeconds", Model.idleSecondsForMinutes(Math.round(value)))
                        root.persistSettings()
                    }
                }
            }

            // Footer: reset.
            RowLayout {
                width: parent.width
                spacing: Style.space(8)

                Item { Layout.fillWidth: true }
                Button {
                    text: "Reset"
                    foreground: root.popupText
                    onClicked: root.resetSettings()
                }
            }
        }
    }
}
