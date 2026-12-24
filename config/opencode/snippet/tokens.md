---
aliases: t
---
Use subagents, especially haiku/sonnet, as much as possible and conserve tokens. Chain commands, etc. to avoid unnecessary back and forth. Conserving tokens is a top priority!
- Give sub-agents small, exact tasks with the numbers already in the prompt (measured value, target value, file).
- Ask for short structured replies: script output verbatim (summary rows, offender lines), not the agent's interpretation. Verify claims with one grep or one crop instead of re-reading everything.
- When a cheap agent needs more than 2 fix rounds without progress or contradicts the code, switch that one task to claude-agent/sonnet instead of diagnosing it yourself.
