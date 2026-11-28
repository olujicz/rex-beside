# rex-pane

Side panes for Rex: `bin/rex-pane` (POSIX sh) is a thin client for the
actions in `lua/rex-pane.lua` (Lua 5.1, run inside the Rex server).
`skills/rex-side-panes/SKILL.md` is the agent skill that ships to users.

## Where code goes

- Pane logic (placement, replacing panes, viewer choice, state) belongs in
  Lua. The shell script only does what needs the caller's shell: stdin,
  `$PWD` and `PATH`, running outside Rex, blocking for `-w`, exit codes.
- Scripts are POSIX `sh`, not bash. They must work with macOS and GNU tools.
- Use what Rex already provides (`rex wait`, `rex capture`, `rex block
inspect`, Lua API calls) before building your own. `rex <cmd> --help` and
  `rex skill show` describe them.
- When you use a new `rex.*` function in Lua, add its type to `types/rex.lua`.
- Keep the version in `.claude-plugin/plugin.json` and
  `.codex-plugin/plugin.json` the same.

## Before you commit

```sh
make fmt     # StyLua and Prettier
make lint    # StyLua, lua-language-server, shellcheck, Prettier
make test    # needs a running local Rex server and jq
```

`make test-offline` runs only the installer tests (what CI runs). Fix the
cause of a shellcheck warning; disable one only with a comment saying why.
New behaviour needs a test in `tests/`. Tests create their own Rex sessions
and temp folders and must clean them up.

When the CLI's behaviour changes, update `README.md` and the skill in the
same commit.
