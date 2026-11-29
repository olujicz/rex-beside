---
name: rex-beside
description: Show what the user should look at in a Rex pane beside yours instead of pasting it into chat. Use whenever $REX_BLOCK is set and the user wants to see something - a diff or your changes ("show me the diff", "what did you change"), a plan or report you write, a file to read or edit, or output to watch while you keep working (a dev server, test watcher, log tail, build); when the user wants to review your changes and comment on them; or when you are about to start something that may take a while to finish or take effect, such as an infrastructure change (Terraform, Kubernetes, Helm, GitOps, cloud deploys, DNS), a build, a long test suite, a migration, or a CI run. Also before you edit a git repository, to see whether another agent works in the same checkout, and to clean up your worktree after a merge. Not for short commands whose output only you need.
---

# rex-beside

`beside` opens a pane next to yours that runs a command or shows Markdown.
Focus stays with the user, except for `--edit` and `--review`. Each label has one pane per
tab: running again with the same label replaces that pane.

Use it on your own, without waiting to be asked. What the user should
look at goes beside them, not into chat: a diff, a plan, a report, a file,
long output. Open it, then say in one line what is open where.

## Before you start

1. Run `echo "$REX_BLOCK"`. If it's empty you're not in Rex: run the command
   normally and skip this skill.
2. If `beside` isn't on PATH, or a call fails with a message about `setup{}`
   or the module's version, tell the user rex-beside isn't set up
   (`beside --doctor` shows why) and run the command normally.
3. Run `beside --features`, unless a session-start note already listed
   them. Each section below names its feature. When one is `off`, the user
   turned it off: do what you would without beside, unless they ask for a
   pane.

## Arrange the tab

A tab has two places for side panes: a full-height column on the right
(`-p right`) and a row under your pane (`-p below`). Panes in one place
share it evenly. Always pass `-p`, chosen by what the pane holds:

| Pane                                            | Place                           |
| ----------------------------------------------- | ------------------------------- |
| Something the user reads: a plan, report, file  | `-p right` (Markdown, `--edit`) |
| Output the user glances at: server, logs, tests | `-p below`                      |
| Wide output, such as a table or long log lines  | `-p below`                      |

- Open the right-hand pane first. A column started after the row below is
  only as tall as your pane.
- beside checks the room. If a pane would be too small to read where you
  asked, it opens in the other place and prints a note on stderr, such as
  `beside: not enough room on the right; opened tests below`. Accept that;
  don't retry with the same `-p`. If you see it often, close finished panes
  (see below) instead of adding more.
- Running a label again with a different `-p` moves that pane.

## Run a command (`output`)

```sh
beside -p below devserver -- npm run dev
beside -p below logs -- sh -c 'kubectl logs -f deploy/api | grep -v healthz'
beside -p below tests -w -- npm test    # wait, print its output, exit with its status
beside --after 30s build -- make all    # output and status if done in 30s, else a pane and exit 75
beside --wait build [--timeout 5m]      # later: its output and status; 75 if still running
beside tf --watch [--every 5s] [--timeout 30m] [--until CHECK] [--fail CHECK] [-w] -- STATUS-CMD
```

- Without `-w` it prints the new pane's block ID and returns at once, before
  the command has printed anything. Keep the ID to read the pane later.
- Use `-w` for a one-shot command the user should watch and whose result you
  need, such as a test run or a build. The pane stays open. Don't use `-w`
  for commands that never exit, or that may outlast your shell tool's time
  limit (see Slow work).
- Pipes and other shell syntax need `sh -c '…'`.
- Use one short label per purpose and reuse it. If beside says it can't
  replace a pane with that label (often your own pane), pick another label.
  `markdown` and `editor` are taken by beside itself.

## Slow work (`slow_work`)

Before you start work that may take more than about 15 seconds to finish or
to take effect, give the user a pane that shows its progress. Skip this for
read-only and quick commands.

- **Known slow** (an apply, an image build, a long suite):
  `beside --after 0 -p below LABEL -- CMD`.
- **Returns fast but takes effect later** (`kubectl apply`, a git push to a
  GitOps repo, an API call that starts an operation): run it, then watch
  the result. Either poll a status command,
  `beside -p below LABEL --watch --until CHECK --fail CHECK -- STATUS-CMD`,
  where CHECK is an `sh` command that reads one round's output on stdin, or
  run a native waiter that prints progress, such as `kubectl rollout status`,
  under `--after 0`.
- **Unsure:** `beside --after 15s -p below LABEL -- CMD`. A pane opens only
  if it is still running then.

The work runs in your environment and folder with stdin at `/dev/null`, so
a command that asks for confirmation fails. The flags that skip the prompt
(applying a saved Terraform plan, `--require-approval never`, `--quiet`,
`-auto-approve`) also skip the user's chance to say no. Use them only for a
change the user asked for, after you have shown them the plan or diff
(`terraform plan`, `cdk diff`, `helm diff`) and they approved it. Closing
its pane never stops the work; never stop an infrastructure change halfway
yourself.

Watch the real end state, not the command's exit: rollout complete, app
Synced and Healthy at the new revision, stack `*_COMPLETE`, the record
resolving to the new value. If the status can still show the old "done"
state right after the change, make CHECK require something only the new
state has. Prefer status commands that show progress (events, replica
counts) over silent waiters such as `aws … wait`.

Your shell tool has a time limit; don't block past it. For work that may
outlast it, leave out `-w` and collect the result with `beside --wait LABEL --timeout DUR`, with DUR below
that limit (`90s` under a 2-minute limit). Exit 75 means still running: do
other work or call it again. `--wait` hands the result back once, and a
build's output can be long, so redirect it to a file and read what you need.
`--watch` ends with 0 (done), 1 (`--fail` matched), 124 (timed out) or 130
(stopped in the pane). `beside --status` lists everything in flight. A label
can't be reused while its `--after` or `--watch` work runs: collect it with
`--wait` first, or use another label. If its pane can't be opened, beside
says so and waits for the result instead.

When it ends, tell the user the outcome. Close the panes of work that
succeeded; leave failed or timed-out ones open and say so.

Recipes for Terraform, Kubernetes, Helm, Argo CD, Flux, cert-manager, AWS,
GCP, Azure, DNS, health checks, builds, tests, installs, migrations, CI and
in-house tools are in [slow-work.md](slow-work.md). Read it before you run or
watch one of these.

## Show Markdown (`plans`)

```sh
beside -p right PLAN.md    # created if missing; keep editing it
some-command | beside -p right
```

There's one Markdown pane: a second file, or piped Markdown, replaces what
it shows, so don't pipe into it while the user is reading your plan.
`beside --doctor` names the viewer. leaf and glow reload when the file
changes; with any other, run `beside -p right PLAN.md` again after editing
the file. Tell the user the plan is open beside them instead of pasting it
into chat.

## Open a file for the user (`files`)

```sh
beside --edit -p right config/server.toml:12
```

Only do this when the user asks to see or edit a file. Give the exact line.
Focus moves to the editor; add `--no-focus` when the user didn't ask to
switch to it. If `--edit` refuses (the editor is busy or already open), tell
the user what it said; don't retry, and never close an editor pane.

## Show or review your changes (`changes`)

When the user asks to see your changes or the diff, or to review them, or
has asked for a review before you commit, finish the change, then run, in
the checkout that holds the changes (your worktree, if you work in one):

```sh
beside --review -w --timeout 9m                      # uncommitted changes
beside --review -w --timeout 9m --commits main..HEAD # or commits
```

It opens the user's review tool beside you, with focus there, and waits
until they close it. Then it prints a summary line and their comments, each
under its `file:line` (or `(file) PATH`, or `(review)` for the whole
review). Don't also paste the diff into chat.

- Keep `--timeout` below your tool's command timeout. Exit 75 means the
  review is still open: tell the user you're waiting, then run
  `beside --review-comments -w --timeout 9m` until it exits 0.
- Treat every comment as the user's instruction about that code: fix it,
  or answer it in chat if it's a question, then say what you did for each.
- `Nothing reviewed: ...` means they closed it without commenting. If they
  only asked to see the changes, that's the end of it; if they asked for a
  review, ask what they want. `Reviewed N of M files, no comments.` with N
  equal to M is an approval.
- Never add review comments of your own, and don't open it unless the user
  asked to see or review your changes.
- Exit 1 means the comments couldn't be read; show the user the message.
  If `beside --doctor` reports no review tool, say tuicr isn't installed.

## Working beside other agents (`agents`)

```sh
beside --agents   # other agents: program, state, session, folder, branch, relation
```

- Run it before your first edit in a repository and before switching
  branches. The folder is where each agent was started, not where its shell
  is now.
- If it shows `SAME CHECKOUT`, another agent works in your checkout: don't
  switch branches or commit there. Work in your own worktree: your
  harness's worktree feature, or `git worktree add ../REPO-BRANCH -b BRANCH`
  and tell the user to start you there, since `cd` alone doesn't change the
  folder others see.
- After your work is merged, remove only your own worktree (TARGET is the
  branch you merged into, such as `main`):

  ```sh
  git worktree remove PATH   # refuses with uncommitted changes: don't force it
  git merge-base --is-ancestor BRANCH TARGET && git branch -D BRANCH
  git worktree prune
  ```

  The branch is deleted only once TARGET contains it. (`git branch -d`
  checks against whatever is checked out where you run it, so it refuses
  while another agent has that checkout on another branch.)

  Skip a worktree that `beside --agents` shows another agent working in.
  `git worktree remove` also deletes ignored files such as `.env`: copy out
  anything you need first. After a squash or rebase merge the check fails:
  leave the branch and tell the user.

## Check and close

```sh
beside --status                            # LABEL STATE BLOCK-ID DETAIL per pane
rex capture -b BLOCK-ID --trim --unwrap    # a pane's text
beside --close LABEL
```

- States: a command is `working`, `done`, `error` or `idle`; one started
  with `--after` or `--watch` whose pane is closed is `detached` while it
  runs; the Markdown viewer is `running`; the editor is `editing`.
- Between steps, run `beside --status` rather than reading every pane. Read
  a pane by its block ID: labels repeat across tabs.
- Close by label the panes you no longer need, such as a finished build.
  Never run a bare `beside --close`: it closes every pane beside opened in
  the tab, including ones the user is watching or opened themselves.
- Leave the panes the user is likely watching, such as a dev server, and
  mention them in your summary.
