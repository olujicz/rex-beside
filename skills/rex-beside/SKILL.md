---
name: rex-beside
description: Show long-running output or a Markdown document in a Rex pane beside your own, without taking the user's focus. Use when $REX_BLOCK is set and the user should be able to watch something while you keep working - a dev server, test watcher, log tail, build, or a plan/report you are writing - or when the user asks to show, open or preview something "beside", "next to" or "in a pane", or asks you to open a file for them to edit. Not for short commands whose output you read yourself.
---

# rex-beside

`beside` opens a pane next to the pane you run in, either running a
command or showing Markdown. Focus stays with the user, and one label maps
to one pane per tab: running again with the same label replaces that pane
instead of adding another.

Rex's own `rex` skill and CLI cover tabs, sessions, layouts and other hosts.
Use rex-beside when the goal is a pane beside you: it replaces by label
instead of piling up panes, shows Markdown in the user's viewer, and with
`-w` hands you the output and exit status in one call.

## Before you start

1. Run `echo "$REX_BLOCK"`. Empty means you are not in Rex: run the command
   normally and skip this skill.
2. `command -v beside` must find it. If it is missing, or a call fails
   with a message about `setup{}` or the module's version, tell the user
   rex-beside isn't set up (`beside --doctor` shows what is wrong) and run
   the command normally.

## Run a command beside you

```sh
beside LABEL -- CMD [ARGS...]
beside devserver -- npm run dev
beside tests -- cargo watch -x test
beside logs -- sh -c 'kubectl logs -f deploy/api | grep -v healthz'
beside report -k -- git log --oneline -20     # -k: keep the pane after it exits
beside tests -w -- npm test                   # -w: wait, print its output, pass on its exit status
```

- rex-beside arranges the side panes itself, with your pane keeping its size
  and the side panes sharing their space evenly. Choose the layout as
  described in "Choose the layout" below; don't pass `-p` or `-r`.
- Without `-w` it prints the new pane's block ID and returns at once.
- Use `-w` for a one-shot command the user should watch and whose result you
  need: a test run or a build. It waits for the command to exit, prints what
  the pane shows, exits with the command's status and leaves the pane open.
  Don't use it for commands that never exit, such as a dev server.
- Pipes and shell syntax need `sh -c '…'`.
- Pick one short label per purpose (`devserver`, `tests`, `logs`) and reuse
  it, so re-running replaces the pane.
- rex-beside only replaces panes it opened. If it says a pane with that label
  exists that it didn't open (often your own pane, labelled `claude` or
  `codex`), pick another label; don't close the user's pane.

## Choose the layout

The first side pane in a tab sets its layout; later panes join it. Before
opening that first pane, run `beside --layout` and read its `setting:`
line.

- If the setting is not `auto` (the user set it in `setup{}` or with
  `REX_BESIDE_LAYOUT`), use it: don't pass `-l` and don't run `--arrange`
  unless the user asks.
- If it is `auto`, pick from the work you're about to show, and pass `-l`
  on the first pane only:

  | Work beside you                                                   | Layout                 |
  | ----------------------------------------------------------------- | ---------------------- |
  | A plan or document you'll keep editing, plus commands to watch    | `-l mixed`             |
  | Commands whose output has long lines (logs, stack traces, tables) | `-l row`               |
  | Anything else: servers, watchers, a plan or document on its own   | no `-l` (auto decides) |

  A plan beside long-line logs is `mixed`: the plan matters most. Use
  `mixed` and `row` only when `auto picks:` says `column` or `mixed`; on a
  narrow pane (`auto picks: row`), don't pass `-l`.

  ```sh
  beside -l mixed PLAN.md                          # first pane: a plan
  beside -l row logs -- kubectl logs -f deploy/api # first pane: long lines
  ```

When the work changes kind after panes are open, for example you start a
plan beside running commands, or a log with long lines appears, and the
setting is `auto`, run `beside --arrange LAYOUT` once with the layout the
table gives, after opening the new pane. It moves the open panes without
restarting them. Don't arrange again for the same work. `beside --arrange` alone re-picks the layout for
the pane's current size, which helps after the user resizes the window.

## Show Markdown beside you

```sh
beside PLAN.md           # created if missing; write to it after opening
some-command | beside    # piped Markdown
```

- Without `--`, rex-beside shows Markdown. The pane is always labelled
  `markdown`, so a second file replaces the first.
- The viewer belongs to the user (their config or environment). Don't pass
  `-v` or `--app` unless the user asks for a specific viewer.
- With a live-reloading viewer (the default `leaf -w` or `glow -t`), keep
  editing the file and the pane updates. Tell the user the plan is open
  beside them instead of pasting it into chat. A viewer can take a moment to
  reload: if a capture right after an edit shows the old text, capture once
  more before deciding reload is broken.

## Open a file for the user to edit

```sh
beside --edit config/server.toml:12     # at line 12; focus moves there
beside --edit src/app.ts:42:7 README.md # several files; column too
```

- Only when the user asks you to open a file for them ("open the config so
  I can fix the port"). Files you change yourself, you edit yourself; don't
  open files they didn't ask to see.
- Always give the exact line they need: the setting to change, the line an
  error points at.
- Focus moves to the editor, because the user asked for the file. Add
  `--no-focus` only if they ask to stay where they are.
- With Neovim there's one shared editor pane, labelled `editor`: later
  files open in it and its unsaved changes stay. Other editors get one pane
  per file (`edit:NAME`); a file already open there is focused, not
  reopened, and beside says the line wasn't applied.
- Don't close editor panes. A bare `beside --close` leaves them alone, and
  `beside --close editor` refuses while there are unsaved changes.

## Check, read, close

```sh
beside --status                       # every side pane: working, done, error or idle, with detail
beside --tail LABEL                   # a pane's last 20 lines (-n N for more)
rex capture -b LABEL --trim --unwrap  # a pane's whole screen and scrollback
beside --close LABEL                # close that pane
beside --close                      # close every pane rex-beside opened in this tab, except editors
```

- Command panes report their state to Rex, so the user sees it in Rex's tab
  and session indicators. Between steps, run `beside --status` instead of
  reading each pane: it says which commands are still working and which
  failed, with the exit status. Read a failed one with `beside --tail
LABEL`; it still works after the pane is closed, from the output saved
  when the command failed.
- Without `-w`, rex-beside returns as soon as the pane exists, before CMD has
  printed anything. A capture chained right after it in the same shell call
  usually comes back empty; check in a later call, or use `-w`.
- `--unwrap` joins lines the pane soft-wrapped at its width, which side panes
  do often because they are narrow.

Close panes you opened when they're no longer useful (a finished one-off
build). Leave panes the user is likely to keep watching, such as a dev
server, and mention them in your summary.

## Don't

- Don't open a pane for a command whose output only you need. Run it
  directly and read the result.
- Don't open several panes for the same purpose. Reuse the label.
- Don't move focus or send keys to the user's panes. The one exception is
  `beside --edit`, when the user asked for the file.
