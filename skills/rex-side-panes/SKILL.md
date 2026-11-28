---
name: rex-side-panes
description: Show long-running output or a Markdown document in a Rex pane beside your own, without taking the user's focus. Use when $REX_BLOCK is set and the user should be able to watch something while you keep working - a dev server, test watcher, log tail, build, or a plan/report you are writing - or when the user asks to show, open or preview something "beside", "next to" or "in a pane". Not for short commands whose output you read yourself.
---

# Rex side panes

`rex-pane` opens a pane next to the pane you run in, either running a
command or showing Markdown. Focus stays with the user, and one label maps
to one pane per tab: running again with the same label replaces that pane
instead of adding another.

Rex's own `rex` skill and CLI cover tabs, sessions, layouts and other hosts.
Use rex-pane when the goal is a pane beside you: it replaces by label
instead of piling up panes, shows Markdown in the user's viewer, and with
`-w` hands you the output and exit status in one call.

## Before you start

1. Run `echo "$REX_BLOCK"`. Empty means you are not in Rex: run the command
   normally and skip this skill.
2. `command -v rex-pane` must find it. If it is missing, or a call fails
   with a message about `setup{}` or the module's version, tell the user
   rex-pane isn't set up (`rex-pane --doctor` shows what is wrong) and run
   the command normally.

## Run a command beside you

```sh
rex-pane LABEL -- CMD [ARGS...]
rex-pane devserver -- npm run dev
rex-pane tests -- cargo watch -x test
rex-pane logs -- sh -c 'kubectl logs -f deploy/api | grep -v healthz'
rex-pane report -k -- git log --oneline -20     # -k: keep the pane after it exits
rex-pane tests -w -- npm test                   # -w: wait, print its output, pass on its exit status
```

- rex-pane arranges the side panes itself: by default a column beside the
  user's pane or a row below it, picked from the pane's size, with the
  panes sharing that space evenly. Don't pass `-p`, `-r` or `-l`; the user
  sets the layout in their config. They only affect a tab's first pane.
- Without `-w` it prints the new pane's block ID and returns at once.
- Use `-w` for a one-shot command the user should watch and whose result you
  need: a test run or a build. It waits for the command to exit, prints what
  the pane shows, exits with the command's status and leaves the pane open.
  Don't use it for commands that never exit, such as a dev server.
- Pipes and shell syntax need `sh -c '…'`.
- Pick one short label per purpose (`devserver`, `tests`, `logs`) and reuse
  it, so re-running replaces the pane.
- rex-pane only replaces panes it opened. If it says a pane with that label
  exists that it didn't open (often your own pane, labelled `claude` or
  `codex`), pick another label; don't close the user's pane.

## Show Markdown beside you

```sh
rex-pane PLAN.md           # created if missing; write to it after opening
some-command | rex-pane    # piped Markdown
```

- Without `--`, rex-pane shows Markdown. The pane is always labelled
  `markdown`, so a second file replaces the first.
- The viewer belongs to the user (their config or environment). Don't pass
  `-v` or `--app` unless the user asks for a specific viewer.
- With a live-reloading viewer (the default `leaf -w` or `glow -t`), keep
  editing the file and the pane updates. Tell the user the plan is open
  beside them instead of pasting it into chat. A viewer can take a moment to
  reload: if a capture right after an edit shows the old text, capture once
  more before deciding reload is broken.

## Read, close

```sh
rex capture -b LABEL --trim --unwrap  # read a side pane's screen, e.g. a stack trace
rex-pane --close LABEL                # close that pane
rex-pane --close                      # close every pane rex-pane opened in this tab
```

- Without `-w`, rex-pane returns as soon as the pane exists, before CMD has
  printed anything. A capture chained right after it in the same shell call
  usually comes back empty; capture in a later call, or use `-w`.
- `--unwrap` joins lines the pane soft-wrapped at its width, which side panes
  do often because they are narrow.

Close panes you opened when they're no longer useful (a finished one-off
build). Leave panes the user is likely to keep watching, such as a dev
server, and mention them in your summary.

## Don't

- Don't open a pane for a command whose output only you need. Run it
  directly and read the result.
- Don't open several panes for the same purpose. Reuse the label.
- Don't move focus or send keys to the user's panes.
