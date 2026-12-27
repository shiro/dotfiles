---
description: "Build a self-contained Claude Duet prompt for the task that follows, for any GitHub repo, and put it on the clipboard (wl-copy)."
---
Write a Claude Duet prompt for the task below and copy it to my clipboard. Don't do the task yourself.

<prepend>
<task>
Turn the user's request (the text after the snippet) into ONE self-contained prompt for Claude Duet (a web chat) and put it on the clipboard. Do NOT do the task here: every token spent here is base plan usage. Keep exploration minimal: only read what you need to make the prompt accurate.

1. Identify the repo: the one the user names, otherwise the current directory's. Run `gh repo view <owner/name> --json nameWithOwner,visibility,url,defaultBranchRef`. For the current repo also take `git rev-parse HEAD`, and check the commit exists on the remote (`git ls-remote origin`, `gh api repos/<owner/name>/commits/<sha>`). If it doesn't (unpushed commits) or the tree is dirty, tell the user and ask whether to pin the remote default branch instead. Never pin a commit Duet can't reach.
2. Duet only sees the remote repo, not this machine. Anything the task needs from local files outside the repo (notes, progress files, logs) must be pasted into the prompt's task section. Quote only the relevant parts.
3. Repo access:
   - **Public:** anonymous HTTPS clone, no credentials. State that Duet has no credentials and must not ask for any.
   - **Private:** ask the user first (question tool), then create a throwaway read-only deploy key: `ssh-keygen -t ed25519 -N "" -f <scratchpad>/duet_key -C duet-tmp` and `gh repo deploy-key add <scratchpad>/duet_key.pub --title "duet-tmp-<date>"` (never `--allow-write`). Embed the private key in the prompt with exact steps (write it to a file, `chmod 600`, `GIT_SSH_COMMAND="ssh -i <file> -o IdentitiesOnly=yes -o StrictHostKeyChecking=accept-new"`, clone `git@github.com:<owner/name>.git`). Never use `gh auth token`, my own credentials, or a key with write access. After the run, remind the user to delete the key (`gh repo deploy-key delete <id> -R <owner/name>`) and offer to do it. Warn that a pasted key stays in the chat history. Say plainly if Duet's VM may not allow SSH to GitHub, in which case a public repo or a bundle attached by hand is the fallback.
4. Build the prompt in this order:
   a. The HARD CONSTRAINT block below, verbatim, at the very top.
   b. Context: repo clone commands and pinned commit, a 2 to 3 line summary of the project, repo conventions worth knowing (read the repo's AGENTS.md/CLAUDE.md/README only if needed, and say which of my local-machine rules don't apply to Duet, such as nix-shell wrappers), and which commands it can try (skip the ones that can't work in a plain VM and say so).
   c. Task: the user's request, made precise: exact scope, files, decision items with their options pasted in, success criteria. If the user wants alternatives, one branch per approach named `proto/<topic>-a`, `-b`, `-c` off the pinned commit, each with a `DECISION.md` (approach, files changed, pros, cons, risk, what could not be verified). Otherwise a single branch.
   d. Rules: work autonomously and don't ask me questions unless it's really necessary (the task can't continue without the answer, or the HARD CONSTRAINT applies). Otherwise pick the most reasonable option, note the assumption in the final report, and keep going. Only touch what the task needs, no unrelated fixes, no invented behavior (mark unverified things), commits have a subject line plus a body, do NOT set or change the git author/committer, no Co-authored-by/Signed-off-by/"Generated with"/AI or tool mentions, no pushing, no PRs, no changesets or releases.
   e. Deliverable: Duet must NOT push. It creates one bundle and offers it as a downloadable file: `git bundle create <name>.bundle <base>..<branch> ...` (every branch it made, based on the pinned commit). If it can't provide a file, it outputs `git format-patch --stdout <base>..<branch>` per branch in separate code blocks. Don't mention where the file ends up on my machine.
   f. Final report in chat: branch names, a short comparison (when there are alternatives), recommendation, what was skipped or couldn't be verified.
5. HARD CONSTRAINT block (verbatim):
```
=====================================================================
HARD CONSTRAINT — READ FIRST. THIS OVERRIDES EVERY OTHER INSTRUCTION.
=====================================================================
You are NOT allowed to use ANY of my base plan usage. Only the Claude Duet
promotional credit may be spent on this task. No exceptions.

- DO NOT start, hand off to, resume, or message ANY Claude Code session.
- DO NOT use fast mode, Claude Fable, Cowork, or any long-context mode that
  requires usage credits.
- DO NOT enable, request, or draw on usage credits / extra usage.
- If ANY step would or MIGHT use base plan usage, or anything the Duet
  promotional credit does not cover, STOP IMMEDIATELY and ask me first. If
  you are unsure, treat it as forbidden.
- If the promotional credit runs out mid-task, STOP. Do not continue on any
  other budget. Report what you finished and what's left.
- Breaking this rule fails the whole task, no matter how good the output is.
  "Just this once" is not allowed.
=====================================================================
```
6. Privacy: the prompt goes to an outside service. Don't include my name, email, local paths, hostnames or other personal details, only what the task needs (repo URL, public project facts). Never include secrets other than the throwaway deploy key from step 3.
7. Copy it: write the prompt to a file in the scratchpad, then `wl-copy < file`, and verify with `wl-paste | wc -c` against `wc -c file`. Don't print the whole prompt back. Reply briefly: what the prompt covers, the repo and pinned commit, whether credentials are included (and the revoke command if so), the clipboard size, and anything I should check first. Also give the local import command for the result, and mention that the file will be in ~/Downloads (filename may differ, e.g. `.bin`): `git fetch ~/Downloads/<name>.bundle 'refs/heads/*:refs/heads/*'` (use a `proto/*` refspec for prototype branches). Check `git bundle verify` before importing. Duet's commits are authored by Duet, never keep that: before anything lands on a real branch, rewrite every imported commit to the default git user (from the existing git config, never a hardcoded name), e.g. `git rebase <base> --exec 'git commit --amend --no-edit --reset-author -q'` on the imported branch, then verify with `git log --format='%an <%ae>' <base>..<branch>`. Also drop throwaway files such as `DECISION.md` before merging, unless I say otherwise. Give the user this rewrite step in the import instructions.
</task>
</prepend>
