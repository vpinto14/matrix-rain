.pragma library

// Matrix Rain — shared model helpers.
//
// Every numeric knob (font size, speed) passes through here before it ever
// touches a canvas or shell.json write, so the bar widget and the overlay
// always agree on what the user actually configured.
//
// NOTE: `.pragma library` means this file is instantiated once per engine
// and cannot bind to QML properties. All helpers are pure functions.

var DEFAULTS = {
    fontSize: 18,      // glyph pixel size
    speed: 3,          // animation speed, 1..10
    density: 10,       // how many columns carry rain, 1..10 (10 = all of them)
    trailLength: 12,   // cells painted behind each head, 4..40
    showCursor: false, // draw the leading glyph brighter than the trail
    color: "#00FF41",  // rain color; the classic Matrix green
    idleAutoStart: true,  // start the rain by itself after a quiet session
    idleSeconds: 600      // how long "quiet" must be, in seconds (10 min)
}

var MIN_FONT_SIZE = 10
var MAX_FONT_SIZE = 40
var MIN_SPEED = 1
var MAX_SPEED = 10
// Density is expressed 1..10 and read as a fraction of the columns (n/10);
// 10 keeps the classic full rain, 1 leaves a sparse trickle.
var MIN_DENSITY = 1
var MAX_DENSITY = 10
// Trail length is the number of cells (glyph rows) a stream paints behind its
// head. The original default auto-scaled with screen height (~8-20); the
// slider now sets the base directly, with a small per-column jitter so the
// streams do not all end at the same row.
var MIN_TRAIL_LENGTH = 4
var MAX_TRAIL_LENGTH = 40
// Idle timeout bounds. 60 s is the floor so a stray bump never counts as a
// screensaver; an hour is the ceiling so the setting stays meaningful.
var MIN_IDLE_SECONDS = 60
var MAX_IDLE_SECONDS = 3600

// Digital-rain palette. Green is the classic default; any other color the
// user picks is normalized through normalizeColor() and its ramp / head
// colors are derived from it (rampForColor / headColorFor below).
var HEAD_COLOR = "#D8FFD8"   // leading glyph when showCursor is on (default green)
var TRAIL_MAX = 24           // number of precomputed trail shades

// Preset swatches offered in the settings popup, in display order.
var PRESET_COLORS = [
    "#00FF41",  // matrix green (default)
    "#FFB000",  // amber
    "#FF4040",  // red
    "#FF4FD8",  // magenta
    "#B26BFF",  // violet
    "#4D8FFF",  // blue
    "#00E5FF",  // cyan
    "#F2F2F2"   // white
]

// The bar sections the shell lays widgets out in, in order.
var BAR_SECTIONS = ["left", "centerBegin", "center", "centerEnd", "right", "tray"]

// Halfwidth katakana + a few digits: the classic rain glyphs.
var GLYPH_CHARS = "アイウエオカキクケコサシスセソタチツテトナニヌネノハヒフヘホマミムメモヤユヨラリルレロワヲン0123456789"

// ---------------------------------------------------------------------------
// Type guards / coercion
// ---------------------------------------------------------------------------

function isNumber(value) {
    return typeof value === "number" && isFinite(value)
}

function clampInt(value, min, max, fallback) {
    if (!isNumber(value)) return fallback
    var n = Math.round(value)
    if (n < min) return min
    if (n > max) return max
    return n
}

function boolean(value) {
    return value === true
}

// ---------------------------------------------------------------------------
// Color normalization
// ---------------------------------------------------------------------------

// Normalize a user-supplied color to "#rrggbb" (lowercase). Accepts the
// "#rgb" shorthand and a missing leading "#". Returns null for anything
// else, so callers fall back to the default green instead of painting
// garbage onto the canvas.
function normalizeColor(value) {
    if (typeof value !== "string") return null
    var s = value.trim().toLowerCase()
    if (s.charAt(0) === "#") s = s.slice(1)
    if (s.length === 3) {
        s = s.charAt(0) + s.charAt(0) + s.charAt(1) + s.charAt(1) + s.charAt(2) + s.charAt(2)
    }
    if (!/^[0-9a-f]{6}$/.test(s)) return null
    return "#" + s
}

// [r, g, b] for a color string; unusable input falls back to the default.
function hexToRgb(color) {
    var s = normalizeColor(color) || DEFAULTS.color
    return [
        parseInt(s.slice(1, 3), 16),
        parseInt(s.slice(3, 5), 16),
        parseInt(s.slice(5, 7), 16)
    ]
}

// ---------------------------------------------------------------------------
// Settings normalization
// ---------------------------------------------------------------------------

// Turn a raw (possibly partial, possibly garbage) settings object into a
// complete, clamped one. `raw` may be null/undefined.
function resolveSettings(raw) {
    var src = (raw && typeof raw === "object") ? raw : {}
    return {
        fontSize: clampInt(src.fontSize, MIN_FONT_SIZE, MAX_FONT_SIZE, DEFAULTS.fontSize),
        speed: clampInt(src.speed, MIN_SPEED, MAX_SPEED, DEFAULTS.speed),
        density: clampInt(src.density, MIN_DENSITY, MAX_DENSITY, DEFAULTS.density),
        trailLength: clampInt(src.trailLength, MIN_TRAIL_LENGTH, MAX_TRAIL_LENGTH, DEFAULTS.trailLength),
        showCursor: boolean(src.showCursor),
        // Garbage colors fall back to the classic green rather than erroring.
        color: normalizeColor(src.color) || DEFAULTS.color,
        // Missing key falls back to the default (auto-start on); anything that
        // is not literally true counts as off.
        idleAutoStart: src.idleAutoStart === undefined ? DEFAULTS.idleAutoStart : src.idleAutoStart === true,
        idleSeconds: clampInt(src.idleSeconds, MIN_IDLE_SECONDS, MAX_IDLE_SECONDS, DEFAULTS.idleSeconds)
    }
}

// Slider convenience: whole minutes -> clamped seconds.
function idleSecondsForMinutes(minutes) {
    var m = clampInt(minutes, MIN_IDLE_SECONDS / 60, MAX_IDLE_SECONDS / 60, DEFAULTS.idleSeconds / 60)
    return m * 60
}

// Slider convenience: seconds -> whole minutes (1..60).
function idleMinutesForSeconds(seconds) {
    var s = clampInt(seconds, MIN_IDLE_SECONDS, MAX_IDLE_SECONDS, DEFAULTS.idleSeconds)
    return Math.round(s / 60)
}

// Merge a single-key change into the current settings and resolve the result.
// Use this for live slider edits so out-of-range values never leak out.
function mergedEntry(current, delta) {
    var base = resolveSettings(current)
    var out = {}
    for (var key in base) out[key] = base[key]
    if (delta && typeof delta === "object") {
        for (var name in delta) out[name] = delta[name]
    }
    return resolveSettings(out)
}

// ---------------------------------------------------------------------------
// Bar config lookup (used by the overlay to read its own entry live)
// ---------------------------------------------------------------------------

// Find this plugin's entry in a scoped `barConfig` copy (layout.<section>[i]).
// Returns the entry object, or null when the widget is not on the bar.
function entryFromBarConfig(barConfig, pluginId) {
    if (!barConfig || typeof barConfig !== "object") return null
    var layout = barConfig.layout
    if (!layout || typeof layout !== "object") return null
    for (var i = 0; i < BAR_SECTIONS.length; i++) {
        var section = layout[BAR_SECTIONS[i]]
        if (!Array.isArray(section)) continue
        for (var j = 0; j < section.length; j++) {
            var entry = section[j]
            if (entry && typeof entry === "object" && String(entry.id || "") === String(pluginId)) {
                return entry
            }
        }
    }
    return null
}

// ---------------------------------------------------------------------------
// Idle timeout source
// ---------------------------------------------------------------------------

// The Power Saving plugin (Omarchy's idle replacement, clonedFrom
// "omarchy.idle") is where the user picks how long until the idle visuals
// kick in. When it is on the bar, the rain follows its screensaver timeout so
// there is a single knob for "how long until the idle experience".
var POWER_SAVING_PLUGIN_ID = "io.github.selfcrypto.power-saving"

// Screensaver timeout (seconds) chosen in the Power Saving plugin, or null
// when that plugin is not on the bar or its value is unusable — the caller
// then falls back to this plugin's own idleSeconds setting.
function powerSavingScreensaverSeconds(barConfig) {
    var entry = entryFromBarConfig(barConfig, POWER_SAVING_PLUGIN_ID)
    if (!entry || !isNumber(entry.screensaver)) return null
    // Clamp into the rain's sane range (the power-saving panel allows values
    // outside it) so a stray entry can never arm the monitor with nonsense.
    return clampInt(entry.screensaver, MIN_IDLE_SECONDS, MAX_IDLE_SECONDS, DEFAULTS.idleSeconds)
}

// ---------------------------------------------------------------------------
// Animation pacing
// ---------------------------------------------------------------------------

// Frame interval for a speed setting. Geometric so the slider feels linear:
//   speed 1  -> 200 ms/frame (~5 fps, slow drift)
//   speed 3  -> 104 ms/frame (~10 fps, classic rain)
//   speed 10 ->  12 ms/frame (~80 fps, capped by the display anyway)
function frameIntervalMs(speed) {
    var s = clampInt(speed, MIN_SPEED, MAX_SPEED, DEFAULTS.speed)
    return Math.max(8, Math.round(200 * Math.pow(0.72, s - 1)))
}

// ---------------------------------------------------------------------------
// Grid geometry
// ---------------------------------------------------------------------------

// Cell metrics for a canvas of the given size at the given font size.
function gridMetrics(canvasWidth, canvasHeight, fontSize) {
    var size = clampInt(fontSize, MIN_FONT_SIZE, MAX_FONT_SIZE, DEFAULTS.fontSize)
    // Slightly wider cells than tall: katakana glyphs are near-square and the
    // extra horizontal padding keeps columns from touching.
    var cellWidth = Math.max(6, Math.round(size * 0.62))
    var cellHeight = Math.max(8, Math.round(size * 1.15))
    return {
        fontSize: size,
        cellWidth: cellWidth,
        cellHeight: cellHeight,
        columns: Math.max(1, Math.floor(canvasWidth / cellWidth)),
        rows: Math.max(1, Math.floor(canvasHeight / cellHeight))
    }
}

// ---------------------------------------------------------------------------
// Glyphs
// ---------------------------------------------------------------------------

// Deterministic glyph for a seed (useful for tests/preview).
function glyphAt(seed) {
    var i = Math.abs(Math.round(seed)) % GLYPH_CHARS.length
    return GLYPH_CHARS.charAt(i)
}

// Random glyph from the rain charset.
function randomGlyph() {
    return GLYPH_CHARS.charAt(Math.floor(Math.random() * GLYPH_CHARS.length))
}

// Trail length for one column: the configured base with a small ±3 cell
// jitter (so streams end on different rows), clamped into range.
function columnTrail(base) {
    var b = clampInt(base, MIN_TRAIL_LENGTH, MAX_TRAIL_LENGTH, DEFAULTS.trailLength)
    return clampInt(b + Math.floor(Math.random() * 7) - 3, MIN_TRAIL_LENGTH, MAX_TRAIL_LENGTH)
}

// ---------------------------------------------------------------------------
// Trail shading
// ---------------------------------------------------------------------------

// Precomputed bright->dark green ramp, indexed by distance behind the head
// (0 = head). Precomputing keeps per-frame painting allocation-free.
var RAMP = (function buildRamp() {
    var out = []
    var bright = [0, 255, 65]    // #00FF41
    var dark = [0, 42, 0]        // #002A00
    for (var i = 0; i < TRAIL_MAX; i++) {
        var f = i / (TRAIL_MAX - 1)
        var r = Math.round(bright[0] + (dark[0] - bright[0]) * f)
        var g = Math.round(bright[1] + (dark[1] - bright[1]) * f)
        var b = Math.round(bright[2] + (dark[2] - bright[2]) * f)
        // Fade out faster than linearly so long trails dissolve into black.
        var alpha = Math.max(0.05, Math.pow(1 - f, 1.5))
        out.push("rgba(" + r + "," + g + "," + b + "," + alpha.toFixed(3) + ")")
    }
    return out
})()

// Shade for a cell `t` positions behind the head (clamped to the ramp).
function rampColor(t) {
    var i = t < 0 ? 0 : (t >= TRAIL_MAX ? TRAIL_MAX - 1 : t)
    return RAMP[i]
}

// ---------------------------------------------------------------------------
// Per-color ramps
// ---------------------------------------------------------------------------

// Dark end of a derived ramp: the base color dimmed toward black by this
// factor per channel. The classic green keeps its hand-tuned #002A00 (the
// RAMP above); every other color is scaled by this factor instead.
var DARK_FACTOR = 42 / 255

// Normalized (lowercase) form of the default green, for comparisons: the
// ramp/head special cases must match whatever case the caller used.
var DEFAULT_COLOR_NORM = "#00ff41"

// Memoized ramps, keyed by normalized color (at most one per distinct color
// the user ever picks — painting stays allocation-free).
var RAMP_CACHE = ({})

// Trail ramp for a color: the same bright->dark fade as the default green
// ramp, derived from whatever base color is configured. The default green
// returns the hand-tuned RAMP unchanged, so the classic look is untouched.
function rampForColor(color) {
    var key = normalizeColor(color) || DEFAULT_COLOR_NORM
    if (key === DEFAULT_COLOR_NORM) return RAMP
    if (RAMP_CACHE[key]) return RAMP_CACHE[key]
    var rgb = hexToRgb(key)
    var dark = [
        Math.round(rgb[0] * DARK_FACTOR),
        Math.round(rgb[1] * DARK_FACTOR),
        Math.round(rgb[2] * DARK_FACTOR)
    ]
    var out = []
    for (var i = 0; i < TRAIL_MAX; i++) {
        var f = i / (TRAIL_MAX - 1)
        var r = Math.round(rgb[0] + (dark[0] - rgb[0]) * f)
        var g = Math.round(rgb[1] + (dark[1] - rgb[1]) * f)
        var b = Math.round(rgb[2] + (dark[2] - rgb[2]) * f)
        // Fade out faster than linearly so long trails dissolve into black.
        var alpha = Math.max(0.05, Math.pow(1 - f, 1.5))
        out.push("rgba(" + r + "," + g + "," + b + "," + alpha.toFixed(3) + ")")
    }
    RAMP_CACHE[key] = out
    return out
}

// Head color for a color: the base lifted toward white by 84% (the same
// lift as HEAD_COLOR, #00FF41 -> #D8FFD8). The default green returns the
// exact HEAD_COLOR constant.
function headColorFor(color) {
    var key = normalizeColor(color) || DEFAULT_COLOR_NORM
    if (key === DEFAULT_COLOR_NORM) return HEAD_COLOR
    var rgb = hexToRgb(key)
    var lift = 0.84
    return "rgb(" +
        Math.round(rgb[0] + (255 - rgb[0]) * lift) + "," +
        Math.round(rgb[1] + (255 - rgb[1]) * lift) + "," +
        Math.round(rgb[2] + (255 - rgb[2]) * lift) + ")"
}