---
description: "Cheap-agent flow for Android screens → OpenPencil cases: scripts decide (check.sh), small fresh-context tasks, numeric gates, escalation to Sonnet."
---
Android screens to OpenPencil (cheap agents)

<append>
<info>
Flow for running `android-to-pen` with cheap agents (Haiku, Nemotron). Load `android-to-pen` and `pen` for the facts; this adds the process. Principle: scripts measure and decide, agents only run commands and apply numbers. The coordinator never trusts a report, only pasted script output plus one downscaled side-by-side per finished case.

## 0. Tooling (exists in the repo; check it before use)
- `design/capture.sh --gallery [--full] <screen> <state>`: fixture capture on the emulator → `design/ref/<case>.png/.xml` (+ `.base.xml` for popups). Exits non-zero on a failed assert. `design/check.sh` runs it for you.
- `design/check.sh [--no-capture] [--fig F] [--list] [case…|all]`: capture, headless export by exact frame name, diff, measure; one row per case; `PASS` is the only accept. Outputs in `design/out/`.
- `design/dump2jsx.py <case>.xml`: rough JSX draft (no icons or images). Paste it into `render` inline: `execute` cannot read files.
- `design/measure.py`: per-element ink-box deltas, container size checks, bands. Run by check.sh; read `design/out/<case>.measure.txt`.

## 1. Task templates (one task per agent call, fresh context, ≤ 12 line reply)
- **Capture** (Haiku): "Run `design/check.sh --no-capture --list` and `design/capture.sh --gallery [--full] <screen> <state>` for <case> (args from design/cases.tsv). Reply with its last 5 lines. Do not fix anything; on failure paste the error."
- **Component** (Nemotron/Haiku): "Build component <X> (variants: …) on the Components page from this source snippet <path:lines> and ref crop <png>. Colours via `designVar`. Reply with its id."
- **Case** (one agent per case, keeps its own context): "Read design/PIPELINE.md ('Cases'). Case `<case>`; open file `<fig>`; `agent_name` <name> on every call. Build or fix the top-level frame named exactly `<case>` (Screens page) from the gallery fixture and `design/ref/<case>.png/.xml`. Start from the most similar finished frame's `get_jsx` or the dump2jsx draft; reuse component instances. Then: `design/check.sh --no-capture <case>`; read `design/out/<case>.measure.txt`; fix the listed elements in ONE re-render; repeat ≤ 4 rounds. Save the .fig (save_document + cp to design/assistant.fig) after every round. Use no temporary frames unless a build step needs an image, and delete them. Reply ≤ 10 lines: check.sh row verbatim, components used, residuals."
- **Review** (coordinator, ~3 calls): run `design/check.sh --no-capture <case>` yourself, `magick design/out/<case>-sbs.png -resize 50%` into the scratchpad, view it once. Accept only on PASS plus a clean side-by-side. Send problems back to the same agent session; the coordinator never edits the design.

## 2. Gallery first
- Screens are a thin stateful wrapper + stateless `XContent(state, actions)`; the debug `GalleryActivity` renders the fixtures with a fixed "now". New hard state = a fixture + `when` branch + `gallery_text` in capture.sh + a tsv row, not a navigation script.
- Build a case from its gallery reference, not from the real app.

## 3. Gates and escalation
- Font gate first: after the first `render`, `get_font_status({scope:"page"})` must show no Inter (Inter is the fallback when `font="Roboto"` is missing). Text styles come from the Compose source (typography role; 14 sp → 13.7), or verbatim from a passing frame's identical Text. Never tune letterSpacing to compensate width.
- Accept a case only when check.sh prints PASS (diff < 2 %, no element > 1 px off, buttons/chips/cards within 2 px). A FAIL may stand only as a named residual after the coordinator looked at a crop (`magick ref -crop … design -crop … +append`).
- Agents may not call a flag "noise" or a "measure artifact" without that crop. Known real false positives: boxes hidden under an open popup, and titles dy from a line box that matches the ref bounds (accepted once, named).
- The coordinator views the whole frame side-by-side once per case, not only flagged crops.
- Escalate: the diff did not drop after 2 fix rounds, the agent edited outside its task, or it claimed success without pasted output → fresh Sonnet agent on that case only.
- Capture fails twice: fix `capture.sh` (Sonnet); no ad-hoc adb workarounds.
- Seed every fresh agent with these gates in its prompt; cheap agents do not apply PIPELINE.md calibrations on their own.

## 4. Order of work
1. Tooling (0), checked once: `check.sh --list` shows the cases and the frames that exist.
2. Captures for all cases (Haiku, one run per capture_args group).
3. Components used by ≥ 2 cases, each built and checked once.
4. Per case: Case task → Review → Sonnet escalation if needed.
5. Light theme: switch one finished case's mode to Light and check it against a light capture (the cases are dark by default).
6. Save + copy the .fig after EVERY fix round. The OpenPencil MCP connection can drop mid-session; if tools vanish, the agent stops and reports what is unsaved. The user reconnects.

## 5. Token rules
- One OpenPencil agent at a time (same document). Coordinator at session start: `list_documents`, `open_document` the working .fig if it is not open (ids change per session).
- Agents chain calls in one `execute` and return ids and short lists. Pass paths and ids, not content. Nobody views full-size images.
</info>
</append>
