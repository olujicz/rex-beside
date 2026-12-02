# Working beside other agents

```sh
beside agents             # other agents, numbered: program, state, since, session, folder, branch, relation, message
beside agents --peek N    # the last 20 lines of agent N's screen (or --peek BLOCK)
```

- A blocked agent's message says what it waits for. To see more, peek at
  its screen: it only reads, never types into or focuses that pane.
- The folder is where each agent was started, not where its shell is now.
- If it shows `SAME CHECKOUT`, another agent works in your checkout: don't
  switch branches or commit there. Work in your own worktree: your
  harness's worktree feature, or `git worktree add ../REPO-BRANCH -b BRANCH`
  and tell the user to start you there, since `cd` alone doesn't change the
  folder others see.

## Clean up after a merge

After your work is merged, remove only your own worktree (TARGET is the
branch you merged into, such as `main`):

```sh
git worktree remove PATH   # refuses with uncommitted changes: don't force it
git merge-base --is-ancestor BRANCH TARGET && git branch -D BRANCH
git worktree prune
```

- The branch is deleted only once TARGET contains it. (`git branch -d`
  checks against whatever is checked out where you run it, so it refuses
  while another agent has that checkout on another branch.)
- Skip a worktree that `beside agents` shows another agent working in.
- `git worktree remove` also deletes ignored files such as `.env`: copy out
  anything you need first.
- After a squash or rebase merge the check fails: leave the branch and
  tell the user.
