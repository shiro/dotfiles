---
description: "Recreate an Android app's screens 1:1 in OpenPencil from emulator captures: cases, check.sh gate, dp math, components, diff loop."
---
Android screens to OpenPencil

<append>
<info>
Goal: each screen state is an OpenPencil frame whose headless export matches an emulator capture (PASS = `design/check.sh`: diff < 2 %, every element within 1 px). Also load `pen` (MCP facts). Project: /home/shiro/project/assistant (`design/PIPELINE.md` "Cases").

## 0. Cases (the unit of work)
- A **case** = `<screen>-<state>` (e.g. `overlay-error`), one row in `design/cases.tsv` (case, screen, state, capture args `--full` or `-`, note). A case links four things by name: the debug gallery fixture (`GalleryActivity` screen/state), the reference `design/ref/<case>.png/.xml` (+ `.base.xml` for popups), ONE top-level frame named exactly `<case>` on the Screens page of `design/assistant.fig`, and its row in the check table.
- The .fig holds finished design frames only. References live on disk, never as `ref/` frames. Build steps that need an image use a temporary frame, deleted afterwards. No `old/`, slice or scratch frames are left in the file.
- Gate: `design/check.sh [--no-capture] [--fig F] [--list] [case…|all]` captures on the emulator (`adb -s <serial>`, never a real phone), exports each frame headless by exact name (`node ~/project/openpencil/packages/cli/bin/openpencil.js export FILE --node ID -s 2.625 -o out.png`; no running app needed), diffs, and measures. One row per case: `case diff% PASS|FAIL|NOFRAME|DUPFRAME|NOREF n_off frame_id`. Outputs in `design/out/` (git-ignored): `<case>.png`, `<case>-sbs.png`, `<case>.measure.txt`. Exit 1 unless all PASS. `--list` shows cases without a frame and frames without a case.
- Adding a case: fixture + `when` branch in `GalleryActivity` (+ `gallery_text` in `capture.sh`), tsv row, build the frame named `<case>`, then `check.sh <case>` until PASS.

## 1. Reference capture (scripted; no ad-hoc adb)
- Fixed emulator size and density (1080x2400 @ 420 dpi = 411.43x914.29 dp, scale 2.625). Prefer the debug gallery (stateless `XContent(state, actions)` + fixtures, fixed clock) over navigating the real app: any state is one `am start -n <pkg>/.debug.GalleryActivity --es screen S --es state T`.
- Clean state: animations off, demo mode for clock/battery/network, status bar collapsed. Full-length screens (`--full`) use a tall `wm size`, always reset (trap on EXIT). Popups: `<case>.base.xml` is captured without the popup.
- The dump's px bounds are the layout truth: text line-box top = design Text `y`, left = `x`. Colours: sample dominant pixels, do not guess.

## 2. Design file setup
- px to dp: `dp = px * 160 / density` (= px / 2.625). Sizes are literal numbers, no size tokens; fractional dp is fine.
- One collection "Theme" with Dark and Light modes: Material roles (`m3/*`) and palette (`ctp/*`) copied from the app's theme source. Bind every colour with `designVar`; a screen is `mode={designMode("Theme","Dark")}`.
- Components first (Components page), then instances: buttons, switches, fields, cards, rows. A part whose geometry depends on a value needs one variant per value.
- Frame per case: named exactly `<case>`, full reference height, status/nav/top bars as components.

## 3. Typography
- Every `<Text>` has `font="Roboto"`. Without it OpenPencil falls back to Inter (~5 % wider). Check `get_font_status({scope:"page"})` after the first render: no Inter.
- Styles come from the Compose source (typography role: size, weight, line height, letter spacing), or verbatim from a passing frame's identical Text. Never tune letter spacing to fix a width; find the source value.
- OpenPencil's Roboto runs ~2 % wider at 14 sp: use 13.7 (check other sizes one by one). Wrapped text gets the reference width +12 px so line breaks match.

## 4. Per-case loop (max 4 rounds, then list residuals)
1. Read the screen's Compose source once and look at the reference once (downscaled).
2. ONE `render` of the whole frame (JSX built from a px table; `k = n => n / 2.625`), instances for components.
3. `design/check.sh --no-capture <case>`; read `design/out/<case>.measure.txt`, view `<case>-sbs.png` downscaled once.
4. Fix every listed offset in one re-render. Save the .fig (save_document + copy to `design/assistant.fig`) after each round.
5. Fix residuals in shared frames or components BEFORE cloning them into variants; after a shared change, re-run every case using it, and the full table at the end.
6. Accept only on PASS. A FAIL stands only as a named residual after a ref|design crop was looked at. Never claim "noise" without that crop.

## 5. Working efficiently
- Never trust a "done" without pasted `check.sh` output. One OpenPencil agent at a time; Haiku for mechanical steps, Sonnet for build and fix loops, Opus only for planning.
- Chain calls in one `execute`; return only ids and numbers. Document working snippets in `design/PIPELINE.md`.
</info>
</append>
- System UI (status/nav bar, menus, dialogs, scrim, bar surfaces) lives on the "System components" page and is only used as instances; never inline frames.
