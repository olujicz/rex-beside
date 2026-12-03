# Work together in a shared shell

The user runs commands in the shared shell on the right; you suggest and
follow. Open it only when they agreed or asked for it.

```sh
beside cowork                    # open it on the right (or get the tab's one): block ID
beside suggest 'kubectl rollout status deploy/api'   # type it at the prompt, no Enter
beside next --timeout 90s        # wait for what happens next and print it
```

- Tell the user the shell is on the right and that nothing runs until they
  press Enter.
- Start `beside next --timeout DUR` right after opening (its first look
  only notes what is already there, such as a login banner) and keep one
  running whenever you wait on the user, with DUR below your shell tool's
  limit. Exit 75 means nothing new yet: call it again. Exit 1 means the
  shell is gone (the user closed it or typed `exit`).
- `beside next` prints one header line, then the new output (at most the last
  200 lines, saying how many aren't shown):
  - `finished (exit unknown)`: the shell is back at its prompt; several
    commands come together if they all finished meanwhile.
  - `still running: PROGRAM`: a running program's output has been still
    for 3 seconds. A streaming command (`logs -f`) that never pauses isn't
    reported until it does.
  - `full-screen program: PROGRAM`: an editor, pager or `k9s` holds the
    screen; nothing is read until it exits.
  - `cancelled or interrupted`: a line ends in `^C`.
- `next` prints whatever the shell showed, secrets too (`cat .env`, a
  token in a deploy log). Never repeat a secret in chat, a file or a
  command; say only that one was shown, and suggest rotating it if it
  went somewhere it shouldn't.
- After each report, say in chat what happened, whether it worked, and
  what you'd do next. Exit status is unknown: judge success from the
  output, and say so when you can't tell. A command line with no output
  after it may have been cancelled (bash and zsh print no `^C`): ask
  rather than assume it ran.
- Suggest one command at a time with `beside suggest`. Exit 3 means it refused
  (no cowork shell, the line isn't empty, a command, `read` or an
  `ssh`/`kubectl exec` session runs there, or the text has a newline): give
  the command in chat instead. Exit 4 means it was typed but the line
  doesn't show it as sent (vi mode, an abbreviation, a history search):
  tell the user to check the line before pressing Enter.
- When the user says "just tell me", stop using `beside suggest` and give
  commands in chat; when they say "type it for me", use it again.
- Show what a change will do (`terraform plan`, `helm diff`, `kubectl
diff`) and let the user read it before you suggest the command that
  applies it.
- Never press Enter or send keys or text there any other way (`rex send`,
  `rex send-key`), never type while a command runs, never put a secret in
  a suggestion, and don't run the same production commands in your own
  shell meanwhile.
- When the work is done, say so; leave the shell open for the user to
  close.
