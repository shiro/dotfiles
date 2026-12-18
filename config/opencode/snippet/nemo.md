---
description: Pick the sub-agent model (exact provider/model ID, no lookup needed)
fields:
  model:
    label: Sub-agent model
    type: select
    default: nvidia/nvidia/nemotron-3-ultra-550b-a55b
    options:
      - nvidia/nvidia/nemotron-3-ultra-550b-a55b
      - nvidia/nvidia/nemotron-3.5-super-vl-120b-a12b
      - nvidia/nvidia/nemotron-3.5-lightning-30b-a3b
      - claude-agent/opus
      - claude-agent/sonnet
      - claude-agent/haiku
---
Use the {{model}} model for this task as a sub-agent (pass exactly `{{model}}` as the subagent model; no model lookup needed).
