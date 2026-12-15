# Hand off or pick up a conversation

Use handoff only when the user asks to start or switch agents. This includes the brief fallback. Captured-thread
handoffs and resume need working Atuin thread capture. `beside doctor`
checks local lookup and reports command output capture separately. Use it
to check local Atuin after an Atuin MCP error.

```sh
beside handoff codex           # continue in Codex, or fork from Codex
beside handoff claude          # continue in Claude Code, or fork from Claude Code
beside handoff agy             # continue in Antigravity, or fork from Antigravity
beside handoff --brief NEXT.md codex
beside resume THREAD-ID        # "where were we" / "that thing from yesterday": reopen it beside you
beside resume --search "WORDS" # the same, best match for some words
```

- Codex, Claude Code and Antigravity (`agy`) hand off in any direction. A
  handoff to the same agent creates a new session through Atuin's
  `resume --fork`. Cross-agent handoffs also accept `pi` and `opencode`. For
  captured threads, the command finds your conversation: Claude Code's by its
  session, other agents' as the one your agent has been busy with in the
  folder you started in. When another agent of your kind works in the same
  folder, or none of your agent's conversations changed since it started, it
  refuses and names the candidates: pass yours with `--thread ID`.
- If Atuin lookup fails, or the user wants a fresh session from a brief, write
  the task, ownership, constraints and relevant file paths to a local file.
  Use `beside handoff --brief FILE AGENT` with `codex`, `claude` or `agy`.
- A shortened id must match one conversation only; otherwise it says
  "ambiguous id" and you give more of it.
- Before `handoff`, finish what you're writing so the other agent gets the
  whole conversation, then tell the user it's open beside them and stop:
  the other agent takes over from there.
- To find a thread's id, use Atuin's MCP tools (`atuin_threads_search`,
  `atuin_threads_list`) when you have them, else
  `atuin threads search WORDS`. Read it there when you only need what was
  said; `resume` is for continuing it.
- Each prints the pane's block ID, the agent and the title.
  `beside: already open` means the captured-thread handoff already has a
  pane. `resume` refuses to reopen the conversation running in your pane.
