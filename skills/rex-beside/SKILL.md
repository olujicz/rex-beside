---
name: rex-beside
description: Show long-running output or a Markdown document in a Rex pane beside your own, without taking the user's focus. Use when $REX_BLOCK is set and the user should watch something while you keep working (a dev server, test watcher, log tail, build, or a plan you are writing), or when the user asks to show something "beside" or "in a pane", or to open a file for them to edit. Also before you edit a git repository, to see whether another agent works in the same checkout, and to clean up your worktree after a merge. Not for short commands whose output only you need.
---

# rex-beside

`beside` opens a pane next to yours that runs a command or shows Markdown.
Focus stays with the user, except for `--edit`. Each label has one pane per
tab: running again with the same label replaces that pane.

## Before you start

1. Run `echo "$REX_BLOCK"`. If it's empty you're not in Rex: run the command
   normally and skip this skill.
2. If `beside` isn't on PATH, or a call fails with a message about `setup{}`
   or the module's version, tell the user rex-beside isn't set up
   (`beside --doctor` shows why) and run the command normally.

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

## Run a command

```sh
beside -p below devserver -- npm run dev
beside -p below logs -- sh -c 'kubectl logs -f deploy/api | grep -v healthz'
beside -p below tests -w -- npm test    # wait, print its output, exit with its status
```

- Without `-w` it prints the new pane's block ID and returns at once, before
  the command has printed anything. Keep the ID to read the pane later.
- Use `-w` for a one-shot command the user should watch and whose result you
  need, such as a test run or a build. The pane stays open. Don't use `-w`
  for commands that never exit.
- Pipes and other shell syntax need `sh -c '…'`.
- Use one short label per purpose and reuse it. If beside says it can't
  replace a pane with that label (often your own pane), pick another label.
  `markdown` and `editor` are taken by beside itself.

## Show Markdown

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

## Open a file for the user

```sh
beside --edit -p right config/server.toml:12
```

Only do this when the user asks to see or edit a file. Give the exact line.
Focus moves to the editor; add `--no-focus` when the user didn't ask to
switch to it. If `--edit` refuses (the editor is busy or already open), tell
the user what it said; don't retry, and never close an editor pane.

## Working beside other agents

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

- States: a command is `working`, `done`, `error` or `idle`; the Markdown
  viewer is `running`; the editor is `editing`.
- Between steps, run `beside --status` rather than reading every pane. Read
  a pane by its block ID: labels repeat across tabs.
- Close by label the panes you no longer need, such as a finished build.
  Never run a bare `beside --close`: it closes every pane beside opened in
  the tab, including ones the user is watching or opened themselves.
- Leave the panes the user is likely watching, such as a dev server, and
  mention them in your summary.
