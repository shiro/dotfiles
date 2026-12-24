---
description: "Unattended overnight opencode run on a remote host: set it up (tools, Claude Agent auth, timer, tmux, retry loop), check on it, or wrap it up (stop, pull branches back, report, clean the host)."
fields:
  action:
    label: Action
    type: select
    options: [set up, status, wrap up]
    default: set up
  host:
    label: SSH target (user@host)
    required: true
  repo:
    label: Local repo path (blank = current project)
  base:
    label: Base branch (blank = current branch)
  start:
    label: Start time HH:MM (blank = now)
    pattern: '^([01][0-9]|2[0-3]):[0-5][0-9]$|^$'
  end:
    label: Hard stop time HH:MM (blank = run until stopped)
    pattern: '^([01][0-9]|2[0-3]):[0-5][0-9]$|^$'
  tz:
    label: Timezone for the times (blank = this machine's)
  model:
    label: Model
    default: claude-agent/opus
  task:
    label: Overnight task (phases, what to branch, what not to touch)
    type: textarea
  cleanup:
    label: On wrap up, delete everything the run put on the host
    type: checkbox
    default: true
---
Night run: **{{action}}** on `{{host}}`.

<task>
{{#if (eq action "set up")}}
Set up an unattended overnight opencode run on `{{host}}` for {{#if repo}}`{{repo}}`{{else}}the current project{{/if}}, based on {{#if base}}branch `{{base}}`{{else}}the current branch{{/if}}, starting {{#if start}}at {{start}}{{else}}right away{{/if}}{{#if end}} and stopping by itself at {{end}}{{/if}}{{#if tz}} ({{tz}}){{/if}}, with model `{{model}}`.
{{#if task}}

The overnight task:
{{task}}
{{else}}

No task was given: ask me for it (phases, branch rules, what must not be touched) before writing the prompt.
{{/if}}
{{/if}}
{{#if (eq action "status")}}
Check the overnight run on `{{host}}` for {{#if repo}}`{{repo}}`{{else}}the current project{{/if}} and report: runner log tail, which iteration is running and since when, rate-limit retries, new branches and commits since the base, and the latest summary. Change nothing.
{{/if}}
{{#if (eq action "wrap up")}}
Wrap up the overnight run on `{{host}}` for {{#if repo}}`{{repo}}`{{else}}the current project{{/if}}: stop it so it can't run again, pull every branch back as separate local branches, copy the reports and notes back, give me a full summary{{#if cleanup}}, then delete everything the run put on the host{{/if}}.
{{/if}}
</task>

<guidance>
Everything below is the recipe from earlier night runs. Use it as written; the host, user and paths come only from the fields above, never from memory or earlier sessions. If the SSH target doesn't work or lands as an unexpected user, stop and ask.

## Layout on the host

Let `R` be the repo's directory name. Everything lives under `~/night/R/` on the host:
`run.sh` (runner), `env` (secrets, mode 600), `prompt.md` (the task), `NOTES.md` (agent's working notes), `summary.md` (morning report), `session` (opencode session ID), `STOP` (stop flag), `log/runner.log` and `log/iter-NNN.log`. The clone is `~/night/R/repo`, worktrees go in `~/night/R/wt/<name>`. tmux session name: `night-R`.

## Set up

1. **Preflight.** `ssh {{host}} 'whoami; echo $HOME; uname -a; command -v nix git tmux opencode claude node'`. Check `whoami` matches the user in the target (SSH aliases can log in as root). Note free disk (builds per worktree can take GBs).
2. **Tools.** On a Nix host install into the user profile: `nix profile install nixpkgs#_opencode nixpkgs#_tmux nixpkgs#_nodejs` and Claude Code with `NIXPKGS_ALLOW_UNFREE=1 nix profile install --impure nixpkgs#_claude-code` (drop the `_` after each `#`; it only stops the snippet plugin from treating these as references). Without Nix use the distro package manager or `npm i -g`. Project tools (compilers, test runners) come from the repo's own `shell.nix`/flake/devcontainer; the prompt tells the agent to use `nix-shell -p ...` (or the equivalent) for anything else it lacks.
3. **Claude Agent provider.** The provider runs the `claude` CLI on the host with a Claude Code login (Claude Code 2.1.248+).
   - Ask me to run `claude setup-token` locally (interactive, prints a long-lived OAuth token) and paste it, or to type it straight into the host. Write it to `~/night/R/env` as `export CLAUDE_CODE_OAUTH_TOKEN=...` with `chmod 600`. Never echo it into logs, commands shown to me, or the repo.
   - Register the provider with opencode on the host: `ssh -t {{host}} 'source ~/night/R/env; opencode auth login claude-agent'` (needs a TTY; if it can't run non-interactively, give me that exact command to run).
   - Copy this machine's opencode user config minimally: a `~/.config/opencode/opencode.json` with `"model": "{{model}}"`, `"update": "disable"`, and subagent permissions if the task uses subagents. Copy `~/.config/opencode/AGENTS.md` only if it has no personal details.
   - If the host can't fetch the model catalog, `scp ~/.cache/opencode/models.json` to the same path there and set `OPENCODE_DISABLE_MODELS_FETCH=1` (the runner sets it).
   - Verify: `ssh {{host}} 'source ~/night/R/env; opencode run --standalone -m {{model}} "say hi"'` answers.
4. **Repo.** The host usually has no push credentials, which is intended: nothing leaves the host until wrap up. Push the base branch first if the host clones from the remote (ask before pushing), or `git clone` over SSH from this machine. Init submodules. Set the host's git identity to the same name/email as this repo's `git config user.name/user.email` (repo-local in the clone, not global). Add the forge's host key to `known_hosts` if it clones from there.
5. **Prompt (`prompt.md`).** Self-contained, since the agent starts with no context. Include the task, then these rules:
   - Every idea/fix on its own branch off the base, every design alternative on its own branch; never commit to the main branch; never push; each branch gets tests and docs.
   - Use one git worktree per branch under `~/night/R/wt/` and a separate build/target dir per worktree; parallel subagents are fine, each on its own worktree.
   - Run the project's full test/lint gate before each commit; write the gate as `~/night/R/gate.sh` early and reuse it.
   - Keep `NOTES.md` current (status, running work, next ideas) so a resumed session can continue after a context reset or limit.
   - Keep `summary.md` current: TL;DR, what landed on the base, decisions to check, open questions, one table row per branch with its real commit hashes. Fill in hashes after committing, never before.
   - Commit messages: subject plus body, no AI attribution, no trailers.
   - Never stop on its own; when done with a phase, move to the next; in the last phase keep finding improvements.
6. **Runner.** Write `~/night/R/run.sh` from the template below, fill in the variables at the top, `chmod +x`. Test the timer first: `START_AT=<now + 15 s> DRY_RUN=1 ~/night/R/run.sh` must log "timer fired" on time.
7. **Start it** detached: `ssh {{host}} 'tmux new -d -s night-R "~/night/R/run.sh; exec bash"'`, then show the log line "waiting until ...".
8. **Tell me** what was verified and give me the commands (with the real host and paths filled in): watch live (`ssh -t {{host}} tmux attach -t night-R`, detach with Ctrl-b d), runner log, summary, stop after the current run (`touch ~/night/R/STOP`), stop now (`tmux kill-session -t night-R`), and `#_night-run` with action "status" or "wrap up" for later.

### Runner template (`run.sh`)

```bash
#!/usr/bin/env bash
# Overnight runner: waits for START_AT, then runs opencode in a loop until STOP exists or END_AT passes.
set -u
D="$HOME/night/R"            # fill in R
REPO="$D/repo"
MODEL="{{model}}"
RUN_TZ="{{tz}}"              # my timezone (fill in this machine's if blank); empty = host default
DEFAULT_START="{{start}}"    # HH:MM[:SS] today; empty = now
DEFAULT_END="{{end}}"        # HH:MM, next occurrence after start; empty = never
[ -n "$RUN_TZ" ] && export TZ="$RUN_TZ"   # never export an empty TZ: glibc treats it as UTC
START_AT="${START_AT-$DEFAULT_START}"   # START_AT= (empty) on the command line means now
END_AT="${END_AT-$DEFAULT_END}"
DRY_RUN="${DRY_RUN:-0}"
LIMIT_SLEEP="${LIMIT_SLEEP:-1800}"  # wait after a usage/rate limit or a quick failure
mkdir -p "$D/log"
source "$D/env"
export OPENCODE_DISABLE_MODELS_FETCH=1 OPENCODE_DISABLE_AUTOUPDATE=1 PATH="$HOME/.nix-profile/bin:$PATH"
log() { echo "[$(date '+%F %T %Z')] $*" | tee -a "$D/log/runner.log"; }

now=$(date +%s)
target=$now; [ -n "$START_AT" ] && target=$(date -d "today $START_AT" +%s)
deadline=0
if [ -n "$END_AT" ]; then
  deadline=$(date -d "today $END_AT" +%s); [ "$deadline" -le "$target" ] && deadline=$(date -d "tomorrow $END_AT" +%s)
fi
log "runner started; waiting until $(date -d @"$target" '+%F %T %Z')$( [ "$deadline" -gt 0 ] && echo "; hard stop $(date -d @"$deadline" '+%F %T %Z')")"
while [ "$(date +%s)" -lt "$target" ]; do
  [ -f "$D/STOP" ] && { log "STOP before start; exiting"; exit 0; }
  left=$(( target - $(date +%s) )); sleep $(( left < 20 ? (left > 0 ? left : 1) : 20 ))
done
log "timer fired"; [ "$DRY_RUN" = 1 ] && exit 0

past_deadline() { [ "$deadline" -gt 0 ] && [ "$(date +%s)" -ge "$deadline" ]; }
left_s() { local r=$(( deadline - $(date +%s) )); echo $(( r > 1 ? r : 1 )); }
nap() {  # sleep, but never past the deadline
  local s=$1
  if [ "$deadline" -gt 0 ]; then past_deadline && return; [ "$(left_s)" -lt "$s" ] && s=$(left_s); fi
  sleep "$s"
}

cd "$REPO" || exit 1
i=0
while [ ! -f "$D/STOP" ] && ! past_deadline; do
  i=$((i + 1)); out="$D/log/iter-$(printf %03d $i).log"; t0=$(date +%s)
  if [ "$deadline" -gt 0 ]; then
    # opencode is killed at the deadline; the agent commits as it goes, so little is lost
    run() { timeout --signal=TERM --kill-after=60 "$(left_s)" "$@"; }
  else
    run() { "$@"; }
  fi
  if [ ! -s "$D/session" ]; then
    log "iteration $i: new session"
    run opencode run --standalone --auto -m "$MODEL" --title "night-R" --format json "$(cat "$D/prompt.md")" 2>&1 | tee "$out"
    grep -o '"sessionID":"ses_[A-Za-z0-9]*"' "$out" | head -1 | cut -d'"' -f4 > "$D/session"
  else
    sid=$(cat "$D/session"); log "iteration $i: continuing session $sid"
    run opencode run --standalone --auto -m "$MODEL" -s "$sid" \
      "Continue the overnight work in $D/prompt.md. First re-read $D/summary.md and $D/NOTES.md to see where you left off, then keep going. Never stop on your own." \
      2>&1 | tee "$out"
  fi
  dt=$(( $(date +%s) - t0 ))
  past_deadline && { log "iteration $i: hit the hard stop after ${dt}s"; break; }
  if tail -n 60 "$out" | grep -qiE 'rate.?limit|usage limit|limit reached|429|overloaded|quota|credits|resets at|too many requests'; then
    log "iteration $i: usage/rate limit after ${dt}s; retrying in ${LIMIT_SLEEP}s"; nap "$LIMIT_SLEEP"
  elif [ "$dt" -lt 120 ]; then
    log "iteration $i: ended after ${dt}s, probably an error; retrying in ${LIMIT_SLEEP}s"; nap "$LIMIT_SLEEP"
  else
    log "iteration $i: ended after ${dt}s; continuing in 30s"; nap 30
  fi
done
log "stopped ($( [ -f "$D/STOP" ] && echo STOP file || echo hard stop time ))"
```

## Status

Read-only: `tail -30 ~/night/R/log/runner.log`, the tail of the newest `iter-*.log`, `git -C ~/night/R/repo branch -vv`, `git log --oneline <base>..` per branch, and `~/night/R/summary.md`. Use `ssh {{host}}` with explicit commands; nothing that writes.

## Wrap up

1. **Stop safely.** `touch ~/night/R/STOP` first (no new iterations). Check what the current iteration is doing (tail of its log) and whether any worktree is dirty; then `tmux kill-session -t night-R` and kill leftover `opencode`/`claude`/build processes **by PID** from `pgrep -u <user> -af ...`. Never use `pkill -f` with a pattern that also appears in your own SSH command line: it kills your own session. Confirm no processes, no tmux, no cron/systemd timers remain, and `chmod -x run.sh`.
2. **Uncommitted work.** For any dirty worktree, save it as a patch (`git diff` plus untracked files) into the local report folder; don't commit on my behalf.
3. **Pull branches back** into the local repo: `git fetch {{host}}:<path-to-clone> 'refs/heads/*:refs/remotes/night/*'`. Fast-forward the base branch if it's an ancestor (otherwise create `night/<base>` and tell me). Create every other branch as a local, non-tracking branch with the same name; on a name clash, use a `night/` prefix and say so. Verify each local branch equals its fetched ref, then delete the `refs/remotes/night/*` refs. Don't push anything.
4. **Copy back** `summary.md`, `NOTES.md`, review/fuzz/benchmark notes, gate logs and helper scripts into `<parent of repo>/<repo name>-night-report/` locally. Leave out `env` and `session`. Also copy any other files the run created on the host outside the repo.
5. **Audit the report** against the actual branches before summarizing: real hashes per branch, which branches are merged into any integration branch, which branches start from an older base commit, and whether the last commits on an integration branch passed the gate. Fix errors in the local copy and mention them.
6. **Full summary for me:** how the night went (iterations, limit waits, when it stopped), what landed on the base, every branch with one line each (grouped: decisions with alternatives, fixes, features, docs/CI, perf, integration), recommendations, open questions, unverified things, and where the report files are.
{{#if cleanup}}
7. **Clean the host.** First list the home directory with timestamps and separate what predates the setup from what the run created. Delete only the latter: `~/night/R`, the clone, build caches, `~/.claude*`, opencode config/data/cache, npm/pnpm/yarn/cargo caches it created, scratch dirs in `/tmp`, the git identity and `known_hosts` entries it added. Run `opencode auth logout claude-agent` (or delete opencode's data dir) so no credential stays behind. Then `nix profile remove` the packages it installed and `nix-collect-garbage`. Show me the final home listing.
{{/if}}
</guidance>
