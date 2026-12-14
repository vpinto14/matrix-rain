# Matrix Rain (`vpinto.matrix`)

A classic "Matrix digital rain" for the Omarchy shell: full-screen falling
glyphs on a black field (green by default), started and stopped from the bar.

## Files

| File            | Role                                                          |
|-----------------|---------------------------------------------------------------|
| `manifest.json` | Plugin metadata: id, kinds (`bar-widget` + `overlay`), entry points, settings schema |
| `Model.js`      | Pure logic: defaults, clamping, grid metrics, frame pacing, color normalization + ramp. Shared by widget and overlay |
| `BarWidget.qml` | Bar glyph (`ｱ`) + popup settings card (font size, speed, density, trail length, color, leading cursor, idle auto-start, reset) + the `IdleMonitor` that auto-starts the rain |
| `Matrix.qml`    | Full-screen overlay that renders the rain on a canvas          |

## Install / activate

The plugin lives in `~/.config/omarchy/plugins/vpinto.matrix/`. To (re)install:

```sh
# 1. Check the plugin is well-formed
omarchy plugin validate ~/.config/omarchy/plugins/vpinto.matrix

# 2. Make the running shell see it
omarchy-shell shell rescanPlugins

# 3. Put it on the bar (center section, after the clock)
omarchy plugin enable vpinto.matrix --section center
```

`omarchy plugin list` should show it as `enabled`.

## Using it

- **Left-click** the `ｱ` glyph on the bar: start / stop the rain.
- **Right-click** the glyph: settings popup.
- While the rain runs, **click anywhere** to stop it.
- The rain covers **every connected monitor**; a monitor plugged in
  mid-rain gets its own stream automatically. It is ambient (no keyboard
  focus), so you can keep typing while it falls.
- **Idle auto-start** (on by default): after the session has been quiet with
  no input, the rain starts by itself like a screensaver, and the first
  movement stops it again. The delay follows the **Power Saving** plugin's
  screensaver timeout when that plugin is on the bar (otherwise this plugin's
  own `idleSeconds`); see "Interaction with the idle timers" below. A rain you
  started manually is never auto-stopped — only one the monitor opened is.

Headless control:

```sh
omarchy-shell shell summon vpinto.matrix   # start
omarchy-shell shell hide   vpinto.matrix   # stop
```

## Settings

| Key            | Range   | Default   | Meaning                                          |
|----------------|---------|-----------|--------------------------------------------------|
| `fontSize`     | 10–40   | 18        | Glyph size in px                                 |
| `speed`        | 1–10    | 3         | Frame rate / drop velocity                       |
| `density`      | 1–10    | 10        | How many columns carry rain; 10 = the classic full rain |
| `trailLength`  | 4–40    | 12        | Cells painted behind each head; each column gets a small jitter so streams end on different rows |
| `showCursor`   | bool    | false     | Bright "leading cursor" glyph                    |
| `color`        | hex     | `#00FF41` | Rain color; green is the classic default. Preset swatches or any `#RRGGBB` / `#RGB` value |
| `idleAutoStart`| bool    | true      | Start the rain when the session goes idle        |
| `idleSeconds`  | 60–3600 | 600       | Quiet seconds before auto-start (fallback; the rain follows the Power Saving screensaver timeout when that plugin is on the bar) |

They are stored in the plugin's bar entry in `~/.config/omarchy/shell.json`:

```json
{ "id": "vpinto.matrix", "fontSize": 18, "speed": 3, "density": 10,
  "trailLength": 12, "showCursor": false, "color": "#00FF41",
  "idleAutoStart": true, "idleSeconds": 600 }
```

Change them in the popup (slider moves apply live to a running rain) or via
IPC:

```sh
omarchy-shell shell setBarWidget vpinto.matrix speed 7 '{}'
```

## Interaction with the idle timers (Power Saving / screensaver / lock)

Idle timers are provided by an idle *plugin*: the built-in `omarchy.idle`, or
a replacement for it. On this system the replacement is **Power Saving**
(`io.github.selfcrypto.power-saving`, cloned from `omarchy.idle`), whose bar
panel is where you pick the screensaver / lock / standby / suspend delays.

The rain plugs into that system:

- While the Power Saving plugin is on the bar, the rain auto-starts after its
  **screensaver** timeout — the same moment your screensaver would fire. The
  popup shows that delay (tagged "· Power Saving") and hides this plugin's
  own "Idle after" slider; remove Power Saving and the slider comes back.
- Power Saving's screensaver stage can be switched off without touching lock
  or suspend: `omarchy-toggle screensaver-off on` / `off`. With the
  screensaver off and the rain on the same timeout, the rain *becomes* your
  idle visual at the same moment.
- While a window inhibits idle — a media player such as IPTVnator/mpv, or an
  `idleinhibit` windowrule — neither the screensaver nor the rain fires. The
  rain respects the same inhibitors, so it never covers something you are
  watching.
- Lock (and standby/suspend, if enabled) keep their own timers and are
  unaffected by the rain.

If you ever switch back to the built-in `omarchy.idle` service, the rain has
no entry to follow there, so it falls back to its own `idleSeconds` popup
setting.

## Tweaks (changing things later)

Everything the popup does *not* expose is a small, isolated edit. The names
below are the exact constants/functions to look for:

| To change…                          | Where                                                                 | What to edit |
|-------------------------------------|-----------------------------------------------------------------------|--------------|
| A setting's slider range            | `Model.js` + `BarWidget.qml`                                          | `MIN_*`/`MAX_*` constants (`MIN_FONT_SIZE`, `MIN_SPEED`, `MIN_DENSITY`, `MIN_TRAIL_LENGTH`, `MIN_IDLE_SECONDS`) **and** the slider's `minimum`/`maximum` — keep both in sync, plus the matching `manifest.json` schema entry |
| The default value of a setting      | `Model.js` + `manifest.json`                                          | `DEFAULTS` and `barWidget.defaults` (the popup shows resolved values, so `DEFAULTS` is what matters at render time) |
| The color preset swatches           | `Model.js`                                                            | `PRESET_COLORS` — add or remove `#RRGGBB` strings; the swatch row lays itself out automatically |
| The swatch size / corner roundness  | `BarWidget.qml`, color section                                        | the delegate Rectangle's `width`/`height` (currently 16) and `radius` (currently 4) |
| The falling characters              | `Model.js`                                                            | `GLYPH_CHARS` (currently halfwidth katakana + digits). Any string works; wider glyphs need a larger `fontSize` to avoid crowding |
| Trail fade (how the tail darkens)   | `Model.js`                                                            | `RAMP` (shade table), `TRAIL_MAX` (number of shades), `DARK_FACTOR` (darkest tail brightness as a fraction of the rain color — lower = longer visible fade) |
| The bright head glyph color         | `Model.js`                                                            | `HEAD_COLOR` — used for the default green; other colors get an auto-brightened head via `headColorFor()` |
| Per-column trail jitter             | `Model.js`                                                            | `columnTrail()` — currently the base ±3 cells; widen the window for a more ragged look, or return the base for perfectly even trails |
| How speed maps to frame interval    | `Model.js`                                                            | `frameIntervalMs()` |
| Click-anywhere-to-stop              | `Matrix.qml`                                                          | the `MouseArea`'s `onClicked: root.close()` — remove or rebind it |
| All settings back to defaults       | popup, or `shell.json`                                                | the popup's **Reset** button, or delete the `vpinto.matrix` entry from the bar layout in `~/.config/omarchy/shell.json` |

## Editing the code

File watching is disabled (`QS_DISABLE_FILE_WATCHER=1`), and in-place plugin
reloads (`omarchy-shell shell reloadPlugins`) do not reliably recompile
changed QML on this setup. After editing plugin files — including any of the
tweaks above — validate and restart the shell:

```sh
omarchy plugin validate ~/.config/omarchy/plugins/vpinto.matrix
omarchy restart shell
```

Then check for load errors (the shell logs under the `omarchy-shell`
identifier, not a systemd unit, so search the user journal by keyword):

```sh
journalctl --user -n 200 --no-pager | grep -iE "matrix|vpinto"
```