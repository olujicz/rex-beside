---
name: rex-beside
description: Show the user things in a Rex pane beside yours instead of pasting them into chat. Use when $REX_BLOCK is set and the user wants to see or review something (a diff, plan, report, file, dev server, tests or logs); before slow work (deploys, Terraform, Kubernetes, builds, long tests, CI); when a command will prompt the user (a [y/N], sudo, a password, a login) or failed for lack of a TTY; when the user deploys, changes production or works an incident by hand; before you edit a git repository, to check for other agents, and to clean up your worktree after a merge. Not for short commands whose output only you need.
---

# rex-beside

`beside` opens a pane next to yours that runs a command or shows something
to the user. Use it on your own, without waiting to be asked: what the user
should look at goes beside them, not into chat. Open it, then say in one
line what is open where. Focus stays with the user, except for
`beside edit` and `beside review`.

## Before you start

1. If `$REX_BLOCK` is empty you're not in Rex: skip this skill.
2. If `beside` isn't on PATH, or a call fails about `setup{}` or the
   module's version, tell the user rex-beside isn't set up (`beside doctor`
   says why) and work without it. Leave `beside doctor --fix` and
   `beside keys --install`, which change the user's config, to the user.
3. A session-start note lists which features are on. Without one, run
   `beside doctor --features`. When a feature is `off`, the user turned it off: work
   without beside for it unless they ask for a pane.
4. Always start with the command (`beside run LABEL -- CMD`);
   `beside help COMMAND` shows its options.

## Where panes go

Pass `-p` to `run`, `watch`, `show`, `view` and `edit`: `-p right` (a
full-height column) for what the user reads, such as a plan, file or
report; `-p below` (a row under you) for output they glance at, and for
wide output. Open the right-hand pane first. When there is no room,
beside opens the pane in the other place and says so on stderr: accept
that, and close finished panes rather than adding more. Running a label
again with another `-p` moves its pane. `run` and `watch` also take
`-p hidden`; see Background work below.

## Run a command (`output`)

```sh
beside run devserver -p below -- npm run dev
beside run tests -p below -w -- npm test       # wait, print its output, exit with its status
beside run build -p below -w --timeout 30s -- make all   # 75 if still running after 30s
beside wait build --timeout 90s                # later: its output and status; 75 if still running
beside watch job --bar [--progress CHECK] --until CHECK -- STATUS-CMD   # small progress bar
```

- Without `-w` it prints the pane's block ID and returns at once. Don't use
  `-w` for commands that never exit or may outlast your tool's time limit.
- Pipes and shell syntax need `sh -c '…'`. The pane gets your `PATH` but
  not your other variables: `beside run apply -- env AWS_PROFILE=prod …`.
- One short label per purpose; reuse it. `markdown`, `editor`, `viewer`,
  `review` and `cowork` belong to beside. If beside can't replace a pane
  with your label, pick another.
- beside won't replace a pane whose command still runs. Wait for it, or
  pass `--force` when stopping it is the point (restarting a dev server).
  Never `--force` over slow work such as an apply.

## Slow work (`slow_work`)

Before work that may take more than about 15 seconds to finish or to take
effect, give the user a pane that shows its progress:

- Known slow (an apply, an image build): `beside run LABEL -k -p below -- CMD`.
- Returns fast but takes effect later (`kubectl apply`, a GitOps push):
  run it, then `beside watch LABEL -p below --until CHECK --fail CHECK -- STATUS-CMD`.
- Unsure: `beside run LABEL -w --timeout 15s -p below -- CMD`.
- Long, and the user only needs "how far, is it stuck" (a pipeline, a
  sync, a migration): add `--bar` to the watch for a small bar below the
  user's pane, and `--progress CHECK` when the output has a count (CHECK
  prints `N/M` or `N%`). Skip `--bar` when the user wants to read the output.

Flags that skip a confirmation (`-auto-approve`, `--require-approval
never`, applying a saved plan) are only for a change the user approved
after seeing its plan or diff. Never close or `--force` a pane while an
infrastructure change runs. Watch the real end state, not the command's
exit. When it ends, tell the user the outcome; close panes of work that
succeeded and leave failed ones open.

Read [slow-work.md](slow-work.md) before you run or watch slow work: how to
collect results within your time limit, exit codes, and recipes for
Terraform, Kubernetes, CI and others.

## After your turn ends (`wake`)

When `wake` is `on` and you run in Claude Code, you may end your turn while
your panes run: you get a new turn when one ends, with its label and status.
Then read the result (`beside wait LABEL`, `beside review --comments`) and
carry on. When `wake` is `off`, or in another agent, wait with `-w` or
`beside wait` as above; `beside news` needs the feature too.

## Background work (`hidden`)

Work only you read goes in a minimized float: a test run you check, a
build, a dev server for your own checks, a log tail, a port forward. When
`hidden` is on, use `-p hidden` instead of `-p below` for such work.

```sh
beside run tests -p hidden -w -- npm test
```

- Never hide what the user should follow: slow infrastructure work,
  deploys, Terraform, the shared shell, plans, files or reviews.
- A failure brings the pane into view by itself, without taking focus: tell
  the user what failed, then `beside close LABEL` or `beside move LABEL -p
hidden` unless they want to look at it. A success closes it.
- A hidden pane still running after `-w --timeout` (exit 75) stays hidden:
  collect it with `beside wait LABEL`.
- When the user asks to see a hidden pane: `beside move LABEL -p right`;
  `-p hidden` puts it back. The process keeps running. Only panes started
  hidden can be moved.

## Commands that ask the user (`prompts`)

Your shell has no terminal, so a command that asks something hangs or
fails there. Run it in a pane the user answers when it will prompt (a
`[y/N]` confirmation, an approval step, `sudo`, a password, an
interactive login such as `gh auth login`), or when it failed for lack of
a TTY:

```sh
beside run install --asks -p below -- make install APPROVE=1   # --asks marks the tab for the user
beside wait install --timeout 30s           # 75 while it waits for an answer
rex capture -b BLOCK-ID --trim --unwrap     # what it shows and asks
```

- Tell the user in one line what the pane asks and what each answer does.
  The user types the answer: never type into the pane, never pick an
  answer for them, and don't add flags that skip the question.
- Secrets never go through chat: a password is typed only in the pane.
  Don't ask for one, and don't repeat one you see.
- Then collect the result with `beside wait LABEL` and check it took
  effect. Close the pane once it succeeded; leave a failed one open.
- Never use `-p hidden` for a command that asks something.

## Shared shell (`cowork`)

When the user is about to deploy, change production, work an incident or
run something by hand you should follow, offer a shared shell ("Want a
shared shell for this?") and open it only when they agree. They press
Enter there; you only suggest. Read [cowork.md](cowork.md) before you
open it.

## Show Markdown (`plans`)

```sh
beside show -p right PLAN.md          # created if missing; keep editing it
beside show -p right --heading rollout PLAN.md   # start at "Rollout"
some-command | beside show -p right
```

When you point the user at one section, pass `--heading` with the heading as
in a Markdown link (`setup`, or `setup-1` for the second "Setup").

There's one Markdown pane: another file or piped Markdown replaces it, so
don't pipe into it while the user reads your plan. leaf and glow reload on
change; with another viewer (`beside doctor` names it), run `beside show`
again after editing.

`beside show` is for reading. When the user wants to sign off a plan block
by block with a verdict, run `leaf plan PLAN.md` as leaf's `leaf-plan`
skill says, instead of `beside show`. If leaf's plan-review hook is
installed (`beside doctor` lists it), a plan you submit by leaving plan
mode opens in `leaf plan` by itself: don't also `beside show` it.

## Files (`files`)

```sh
beside view -p right docs/paper.pdf     # PDF, EPUB, Office, CSV, pictures, HTML, a URL
beside view -p right app.db             # SQLite; refreshes as your code writes to it
beside view -p right model.glb          # 3D models: GLB, FBX, OBJ, STL, USDZ
beside view -p right sketch.excalidraw  # a whiteboard, in leaf board
beside view -p right home.leaf          # a design canvas (macOS), in leaf design
beside view -p right --type md NOTES    # a file whose name doesn't show its format
beside edit -p right config/server.toml:12
```

- `view` needs the leaf reader (leaf.dipxsy.app); without it, tell the
  user and don't install it yourself. A second file replaces the viewer.
- Open a `.leaf` design with `beside view`, not `leaf design`: beside
  tracks the pane. The user's comments arrive as your next message, so end
  your turn after opening it. leaf's `leaf-design` skill still describes
  the file format.
- When the user wants to see what a migration, seed or test wrote, `view`
  the SQLite file, or a `postgres://` URL (leaf 0.20+). Pass the password
  only through `PGPASSWORD`, never in chat; prefer a read-only role.
- `edit` only when the user asks to see or edit a file; give the exact
  line. Focus moves there; add `--no-focus` when they didn't ask to switch.
  If it refuses, tell the user why; don't retry, and never close an editor
  pane.

## Music

Only when the user asks for music:

```sh
beside play daft punk around the world   # the best match on YouTube Music
beside play https://youtu.be/…           # YouTube, SoundCloud, Bandcamp, Spotify
beside play ~/Music/song.mp3             # an audio file
```

It opens just big enough for its controls, as a strip below you or a
column beside you, whichever takes less room; leave out `-p`. There's one `music` pane: playing something else replaces it, and
`beside close music` stops it. If it says leaf needs upgrading, tell the
user to run `leaf upgrade`. Keys to tell them: `space` pause, `←/→` seek,
`↑/↓` volume, `q` quit.

## Your changes (`changes`)

When the user asks to see your changes or the diff, or to review them,
finish the change and run `beside review -w --timeout 9m` in the checkout
that holds it. Read [review.md](review.md) first: scopes, waiting, and how
to treat the comments (each is the user's instruction). Don't open it
unless they asked.

Panes leaf opens by itself (`leaf plan`, `leaf review`, `leaf design`,
and the editor `e` opens from a review) aren't beside's: `beside status`
doesn't list them and `beside close` can't close them. Leave them to the
user.

## Other agents (`agents`)

Before your first edit in a repository and before switching branches, run
`beside agents`. If it shows `SAME CHECKOUT`, don't switch branches or
commit there: work in your own worktree. Read [agents.md](agents.md) for
peeking at another agent and for cleaning up your worktree after a merge.

## Conversations (`threads`)

Only when the user asks: `beside handoff AGENT` continues this conversation
in another agent beside you; `beside resume ID` reopens an earlier one.
Read [threads.md](threads.md) first.

## Check and close

```sh
beside status                              # LABEL STATE BLOCK-ID [PORTS] DETAIL per pane
rex capture -b BLOCK-ID --trim --unwrap    # a pane's text
beside close LABEL
```

- A command is `working`, `done`, `error` or `idle`; the Markdown viewer
  `running`; the editor `editing`. `restarted` means the Rex server restarted
  and ended it: run it again if it's still needed. A dev server's address
  (`localhost:5173`) comes before its detail. Read a pane by block ID: labels repeat
  across tabs.
- Close by label what you no longer need; that stops a command still
  running. Never use `beside close --finished` or `--all`: they close
  panes the user may be reading.
- Leave panes the user is likely watching, such as a dev server, and
  mention them in your summary.
