#!/usr/bin/env bash
# Toggle mute for every PulseAudio sink input belonging to the focused
# Hyprland window. Sink inputs are matched by process id against the window's
# pid and all its descendants (Chromium/Electron/Firefox play audio from a
# child process). If any matching stream is unmuted, all are muted; otherwise
# all are unmuted.
set -euo pipefail

notify() { notify-send -a mute-focused -t 1500 "$@" 2>/dev/null || true; }

pid=$(hyprctl activewindow -j | jq -r '.pid // empty')
if [[ -z "$pid" || "$pid" -le 0 ]]; then
  notify "No focused window"
  exit 1
fi
title=$(hyprctl activewindow -j | jq -r '.class // .title')

# pid + all descendants
pids=("$pid")
queue=("$pid")
while ((${#queue[@]})); do
  p=${queue[0]}
  queue=("${queue[@]:1}")
  while read -r child; do
    [[ -n "$child" ]] || continue
    pids+=("$child")
    queue+=("$child")
  done < <(pgrep -P "$p" || true)
done

pids_json=$(printf '%s\n' "${pids[@]}" | jq -R . | jq -s .)

streams=$(pactl -f json list sink-inputs | jq -c --argjson pids "$pids_json" \
  '[.[] | select(.properties."application.process.id" as $p | $pids | index($p))]')

count=$(jq 'length' <<<"$streams")
if ((count == 0)); then
  notify "$title" "No audio streams"
  exit 0
fi

if jq -e 'any(.[]; .mute == false)' <<<"$streams" >/dev/null; then
  action=1
  label="Muted"
else
  action=0
  label="Unmuted"
fi

jq -r '.[].index' <<<"$streams" | while read -r idx; do
  pactl set-sink-input-mute "$idx" "$action"
done

notify "$title" "$label ($count stream$( ((count > 1)) && echo s))"
