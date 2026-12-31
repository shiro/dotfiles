#!/bin/sh
#
# flash-jump: enter tmux copy mode by jumping to a flash.nvim label.
#
# usage: flash-jump.sh <pane_id>
#
# The visible text of the pane is opened in nvim (see picker.lua), in a hidden
# session of the same size. Once the labels can be drawn that pane is swapped
# with the real one, and swapped back after a jump, with the copy mode cursor
# already on the match. Swapping finished panes avoids any flicker.
# Cancelling the jump leaves copy mode altogether.
#
# Falls back to plain copy mode when nvim or its plugins aren't usable.

pane=$1
dir=$(dirname "$(readlink -f "$0")")
session=flash-jump-$$

# already running in this pane, or the pane is a picker itself
[ -n "$(tmux display -p -t "$pane" '#{@flash-jump}')" ] && exit
tmux set -p -t "$pane" @flash-jump 1

# keep automatic-rename from showing the picker in the window list, unless the
# window has its own setting (e.g. it was renamed by hand)
hold_name=
window=$(tmux display -p -t "$pane" '#{window_id}')
[ -z "$(tmux show -wv -t "$window" automatic-rename)" ] && hold_name=1
[ "$hold_name" ] && tmux set -w -t "$window" automatic-rename off

tmp=$(mktemp -d)
cleanup() {
	[ "$hold_name" ] && tmux set -wu -t "$window" automatic-rename
	tmux set -pu -t "$pane" @flash-jump
	tmux kill-session -t "=$session" 2>/dev/null
	rm -rf "$tmp"
}
trap cleanup EXIT

# what is on screen right now, which may be a scrolled up copy mode
set -- $(tmux display -p -t "$pane" \
	'#{pane_width} #{pane_height} #{?scroll_position,#{scroll_position},0}')
width=$1 height=$2 scroll=$3
tmux capture-pane -p -e -t "$pane" -S "-$scroll" -E "$((height - 1 - scroll))" >"$tmp/screen"

# the picker never exits by itself, so anything after nvim means it failed
picker=$(tmux new-session -d -P -F '#{pane_id}' -s "$session" -x "$width" -y "$height" \
	-e "FLASH_JUMP_DIR=$tmp" -e "FLASH_JUMP_CHANNEL=$session" \
	"nvim --noplugin -n -i NONE -u '$dir/picker.lua'
	touch '$tmp/failed'
	tmux wait-for -S $session-ready
	tmux wait-for -S $session-done
	sleep 5")
tmux set -p -t "$picker" @flash-jump 1

tmux wait-for "$session-ready"
if [ -e "$tmp/failed" ]; then
	tmux copy-mode -t "$pane"
	tmux display -t "$pane" "flash-jump: picker failed, open nvim once to install its plugins"
	exit
fi

tmux swap-pane -Z -s "$picker" -t "$pane"
tmux wait-for "$session-done"

# place the cursor while the real pane is still hidden
if [ -s "$tmp/match" ]; then
	tmux copy-mode -t "$pane"
	read -r first row col <"$tmp/match"
	tmux send -t "$pane" -X top-line
	# coming from blank lines, cursor-down restores the column the cursor had
	# before the jump; reset it on the first line that has text
	if [ "$first" -gt 0 ]; then
		tmux send -t "$pane" -N "$first" -X cursor-down
		tmux send -t "$pane" -X start-of-line
	fi
	[ "$row" -gt "$first" ] && tmux send -t "$pane" -N "$((row - first))" -X cursor-down
	[ "$col" -gt 0 ] && tmux send -t "$pane" -N "$col" -X cursor-right
elif [ -e "$tmp/failed" ]; then
	tmux copy-mode -t "$pane"
elif [ "$(tmux display -p -t "$pane" '#{pane_in_mode}')" != 0 ]; then
	# cancelled: leave copy mode too, if the jump was started from there
	tmux send -t "$pane" -X cancel
fi

tmux swap-pane -Z -s "$pane" -t "$picker"
