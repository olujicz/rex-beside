# Review your changes with the user

Run it in the checkout that holds the changes (your worktree, if you work
in one), once the change is finished:

```sh
beside review -w --timeout 9m                      # uncommitted changes
beside review -w --timeout 9m --staged             # or staged ones
beside review -w --timeout 9m --commits main..HEAD # or commits
beside review -w --timeout 9m --branch             # or the whole branch
beside review -w --timeout 9m --turn               # or only this turn's changes
```

It opens the user's review tool beside you, with focus there, and waits
until they close it. Then it prints a summary line and their comments, each
under its `file:line` (or `(file) PATH`, or `(review)` for the whole
review). Don't also paste the diff into chat.

- Use `--turn` when the checkout holds older changes the user has seen, or
  when you committed as you went. If it says no prompt was noted, the hook
  isn't installed or didn't run in this repository: use another scope.
- Keep `--timeout` below your tool's command timeout. Exit 75 means the
  review is still open: tell the user you're waiting, then run
  `beside review --comments -w --timeout 9m` until it exits 0.
- Treat every comment as the user's instruction about that code: fix it,
  or answer it in chat if it's a question, then say what you did for each.
- `Nothing reviewed: ...` means they closed it without commenting. If they
  only asked to see the changes, that's the end of it; if they asked for a
  review, ask what they want.
- `Verdict: ...` (from leaf) is the user's decision: `approved` means
  done; `approved with notes`, apply every numbered note; `changes
requested`, address every note, then review again.
- `Reviewed N of M files, no comments.` with N equal to M is an approval.
  An older leaf counts no files: its `No comments.` only says the user
  closed the review without commenting, so ask whether that is an approval.
- If leaf's own `leaf-review` skill is installed too, use `beside review`
  instead of `leaf review`: it tracks the pane, waits, and returns the
  same review.
- Pressing `e` in leaf's review opens the user's editor in a pane leaf
  creates. It stays open after the review closes; leave it to the user.
- Never add review comments of your own.
- Exit 1 means the comments couldn't be read; show the user the message.
  If `beside doctor` reports no review tool, say neither leaf nor tuicr is
  installed.
- Only a new `beside review` replaces an open review pane; don't label
  other panes `review`.
