# Hand off or pick up a conversation

Needs atuin with thread capture (`beside doctor` shows it). Use it when the
user asks, never on your own initiative to switch agents.

```sh
beside handoff codex           # "give this to codex": your conversation continues in Codex beside you
beside resume THREAD-ID        # "where were we" / "that thing from yesterday": reopen it beside you
beside resume --search "WORDS" # the same, best match for some words
```

- `handoff` takes `claude`, `codex`, `pi` or `opencode`. It finds your own
  conversation: Claude Code's by its session, other agents' as the one
  your agent has been busy with in the folder you started in. When
  another agent of your kind works in the same folder it refuses and
  lists the candidates: pass yours with `--thread ID`.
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
  `beside: already open` means it went to the pane that already has it. It
  refuses to reopen the conversation running in your own pane.
