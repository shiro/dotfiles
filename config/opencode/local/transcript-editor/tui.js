// Ctrl+T opens the current session transcript straight in $EDITOR.
// The built-in export (<leader>x) can only copy it or save it to a file.
import { spawn } from "node:child_process"
import { mkdtemp, rm, writeFile } from "node:fs/promises"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { Plugin } from "@opencode/plugin/tui"

const toMarkdown = (messages) =>
  messages
    .flatMap((message) => {
      if (message.type === "user") return [`## User\n\n${message.text}`]
      if (message.type !== "assistant") return []
      const text = message.content
        .filter((part) => part.type === "text" && part.text.trim())
        .map((part) => part.text.trim())
      return text.length ? [`## Assistant\n\n${text.join("\n\n")}`] : []
    })
    .join("\n\n") + "\n"

// Only letters and digits survive, so markdown syntax and wrapping don't matter.
const squash = (text) => text.toLowerCase().replace(/[^\p{L}\p{N}]/gu, "")

// The transcript is the largest scrollbox on screen.
const findViewport = (node, best) => {
  const box = node.viewport
  if (box && node.content && box.width * box.height > (best ? best.width * best.height : 0)) best = box
  for (const child of node.getChildren()) best = findViewport(child, best)
  return best
}

const visibleLines = (renderer) => {
  const box = findViewport(renderer.root)
  if (!box) return []
  const screen = new TextDecoder().decode(renderer.currentRenderBuffer.getRealCharBytes(true)).split("\n")
  return screen.slice(box.y, box.y + box.height).map((line) => [...line].slice(box.x, box.x + box.width).join(""))
}

// Finds the topmost visible line that is also in the transcript. Returns a 1-based
// line and byte column, as vim's cursor() expects.
const locate = (markdown, screen) => {
  let haystack = ""
  const positions = []
  markdown.split("\n").forEach((line, row) => {
    let column = 1
    for (const char of line) {
      const kept = squash(char)
      haystack += kept
      for (let i = 0; i < kept.length; i++) positions.push([row + 1, column])
      column += Buffer.byteLength(char)
    }
  })

  const lines = screen.map(squash).filter(Boolean)
  for (let start = 0; start < lines.length; start++) {
    let needle = ""
    let matches = []
    // Add following lines until only one place in the transcript fits.
    for (let end = start; end < lines.length && matches.length !== 1; end++) {
      needle += lines[end]
      const found = []
      for (let at = haystack.indexOf(needle); at !== -1; at = haystack.indexOf(needle, at + 1)) found.push(at)
      if (!found.length) break
      matches = found
    }
    // Short matches are too likely to be chance hits from tool output or thinking.
    if (matches.length && needle.length >= 12) return positions[matches.at(-1)]
  }
}

export default Plugin.define({
  id: "local.transcript-editor",
  setup(context) {
    const open = async () => {
      const route = context.ui.router.current()
      if (route.type !== "session") return

      // Read the screen first, before anything redraws it.
      let screen = []
      try {
        screen = visibleLines(context.renderer)
      } catch {
        // Relies on renderer internals; without them the cursor goes to the end.
      }

      let dir
      try {
        const { messages } = await context.client.experimental.session.export({ sessionID: route.sessionID })
        dir = await mkdtemp(join(tmpdir(), "opencode-transcript-"))
        const file = join(dir, "transcript.md")
        const markdown = toMarkdown(messages)
        await writeFile(file, markdown)

        // Start on the line at the top of opencode's view, else on the last line.
        const found = locate(markdown, screen)
        const jump = found ? `+call cursor(${found[0]}, ${found[1]}) | normal! zt` : "+"

        const [editor, ...args] = (process.env.VISUAL || process.env.EDITOR || "vim").split(" ")
        await context.renderer.suspend()
        // Let late terminal replies arrive before the editor takes over the tty.
        await new Promise((resolve) => setTimeout(resolve, 100))
        try {
          await new Promise((resolve, reject) => {
            spawn(editor, [...args, jump, file], { stdio: "inherit" }).on("error", reject).on("exit", resolve)
          })
        } finally {
          await context.renderer.resume()
          context.renderer.requestRender()
        }
      } catch (error) {
        context.ui.toast.show({ message: `Could not open transcript: ${error.message}`, variant: "error" })
      } finally {
        if (dir) await rm(dir, { recursive: true, force: true })
      }
    }

    context.keymap.layer(() => ({
      mode: "global",
      commands: [
        {
          id: "local.transcript.editor",
          title: "Open transcript in editor",
          group: "Session",
          bind: "ctrl+t",
          palette: true,
          run: open,
        },
      ],
      bindings: ["local.transcript.editor"],
    }))
  },
})
