---
aliases:
  - p2a
description: "Implement OpenPencil design frames in the Android app with cheap sub-agents: coordinator designs and reviews, agents implement in small exact steps, scripts decide."
---
Implement OpenPencil designs in the Android app (cheap sub-agents)

<append>
<info>
Roles: the coordinator (you) does all design work in OpenPencil itself and reviews; sub-agents do all implementation (code, builds, emulator, `design/check.sh`). Load `pen` for OpenPencil facts. Principle: scripts measure and decide, agents apply numbers, the coordinator never trusts a report, only pasted script output and one image per case.

## 1. Design pass (coordinator, before any delegation)
- Make the frame right first: Android guidelines (main-switch pattern, no duplicate controls, ≥ 48 dp targets, labelled sections, readable slider end labels), consistent with the finished frames (same StatusBar instance, Type/Space modes, section labels, group shapes). Fix numbering and notes.
- Check the design against the app's real data before handing it off (pack names/notes, enum values, setting ranges): no invented content.
- Export the spec once: `get_jsx({id, path})` of the frame and of each group + `export_image` at 2.625, written into the share root itself (never a new subfolder there), then moved to the scratchpad. Hand agents paths, not content.
- Read the frame's block heights / text y positions once (`get_page_tree` + `get_bounds`) and keep them: they become the numbers in fix prompts.

## 2. Steps (one per agent call, ≤ 6 line reply)
1. **Implement** one page (or one section of a big page) following the newest passing page (name the commit and files). Build + unit tests.
2. **Case**: gallery fixture matching the frame's texts/states, `capture.sh` probe, `cases.tsv` row (copy the newest case's commit as the pattern), install, `design/check.sh <case>`.
3. **Fix rounds**: each prompt names the exact element, the measured delta and the spec value ("subtitle→labels must be 52 dp; app has 53.4"), never "match the design".
4. **Regressions**: after shared-helper changes, re-run every settings case.
Big pages (> 2 sections): split step 1 by section.

## 3. Reply format (put it in every prompt)
"Reply ≤ N lines: the check.sh summary row verbatim, then the offender lines from design/out/<case>.measure.txt verbatim (label + deltas). No interpretation, no claims that something is an artifact."
Paste-only replies stop the two costly failure modes: reports that don't match the code, and app/design image mix-ups. Remind every agent: `design/ref/<case>.*` = APP capture, `design/out/<case>.png` = DESIGN export; `dy` = design − app.

## 4. Coordinator review (cheap, fixed cost per round)
- Crop, don't view whole images: `magick ref -crop WxH+0+Y` + `out -crop …` `-append -resize 600x` into a NEW file name each time (the image reader caches by path).
- Verify claims in code with one grep (e.g. `grep -n "lineHeight" File.kt`) instead of trusting the reply.
- Position table when drift is involved: design text y from `get_bounds`, app text y from the ref xml (`bounds / 2.625`); the step where the delta jumps is the source.
- No fudges: an agent may not change a spec value (line height, padding) to make numbers match; residuals only for a named, crop-checked cause.

## 5. Model choice and escalation
- Free models (DeepSeek Flash, Nemotron): implement, case setup, well-specified fixes. S05/S07/S08 took 1–3 rounds.
- Escalate to `claude-agent/sonnet` when: the diff didn't drop after 2 rounds, a reply contradicts the code once, or the task is fiddly layout calibration (sub-dp drift across many blocks). One fresh Sonnet session for that case only, seeded with the position table.
- On "usage limit" errors: stop and ask which model to use; resume in a fresh session that first inspects the partial `git diff`.

## 6. Finish
- Accept on PASS (or PASS* with named residuals) plus one cropped side-by-side the coordinator viewed. Also spot-check behaviour the case can't see (disabled states, accessibility semantics on custom controls, empty/error states).
- `cp` the saved .fig to `design/assistant.fig`; commit only when asked; install on the phone (Wi-Fi: pick the `192.168.*` device whose `ro.serialno` matches).
</info>
</append>
