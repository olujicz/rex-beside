---
name: rex-beside
description: Show long-running output or a Markdown document in a Rex pane beside your own, without taking the user's focus. Use when $REX_BLOCK is set and the user should watch something while you keep working (a dev server, test watcher, log tail, build, or a plan you are writing), or when the user asks to show something "beside" or "in a pane", or to open a file for them to edit. Not for short commands whose output only you need.
---

# rex-beside

`beside` opens a pane next to yours that runs a command or shows Markdown.
Focus stays with the user. Each label has one pane per tab: running again
with the same label replaces that pane.

## Before you start

1. Run `echo "$REX_BLOCK"`. If it's empty you're not in Rex: run the command
   normally and skip this skill.
2. If `beside` isn't on PATH, or a call fails with a message about `setup{}`
   or the module's version, tell the user rex-beside isn't set up
   (`beside --doctor` shows why) and run the command normally.

## Arrange the tab

A tab has two places for side panes: a full-height column on the right
(`-p right`) and a row under your pane (`-p below`). Panes in one place
share it evenly. Choose the place by what the pane holds:

| Pane                                            | Place                           |
| ----------------------------------------------- | ------------------------------- |
| Something the user reads: a plan, report, file  | `-p right` (Markdown, `--edit`) |
| Output the user glances at: server, logs, tests | `-p below`                      |
| Wide output, such as a table or long log lines  | `-p below`                      |

- Pass `-p` on the first pane of each kind. Later panes without `-p` go
  where the last one went, so add `-p` whenever you switch kinds.
- Open the right-hand pane first. A column started after the row below is
  only as tall as your pane.
- beside checks the room. If a pane would be too small to read where you
  asked, it opens in the other place and prints `beside: not enough room
…; opened LABEL below` (or `on the right`) on stderr. Accept that; don't
  retry with the same `-p`. If you see it often, close finished panes
  (see below) instead of adding more.
- One pane of a single kind: leave out `-p` and let beside choose.
- Running a label again with a different `-p` moves that pane.

## Run a command

```sh
beside -p below devserver -- npm run dev
beside logs -- sh -c 'kubectl logs -f deploy/api | grep -v healthz'
beside tests -w -- npm test    # wait, print its output, exit with its status
```

- Without `-w` it prints the new pane's block ID and returns at once, before
  the command has printed anything.
- Use `-w` for a one-shot command the user should watch and whose result you
  need, such as a test run or a build. The pane stays open. Don't use `-w`
  for commands that never exit.
- Pipes and other shell syntax need `sh -c '…'`.
- Use one short label per purpose and reuse it. If beside says it can't
  replace a pane with that label (often your own pane), pick another label.

## Show Markdown

```sh
beside -p right PLAN.md  # created if missing; keep editing it
some-command | beside    # piped Markdown
```

There's one Markdown pane, so a second file replaces the first. The viewer
reloads when the file changes, so tell the user the plan is open beside them
instead of pasting it into chat.

## Open a file for the user

```sh
beside --edit -p right config/server.toml:12
```

Only do this when the user asks to see or edit a file. Give the exact line,
and don't close editor panes.

## Check and close

```sh
beside --status                       # each pane: working, done, error or idle
rex capture -b LABEL --trim --unwrap  # a pane's text
beside --close LABEL
```

Between steps, run `beside --status` rather than reading every pane. Close
panes you no longer need, such as a finished build. Leave the ones the user
is likely watching, such as a dev server, and mention them in your summary.
