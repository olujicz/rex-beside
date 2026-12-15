# rex-beside

Side panes for Rex: `bin/beside` (POSIX sh) is a thin client for the
actions in `lua/rex-beside/` (Lua 5.1, run inside the Rex server): `init.lua`
registers them, and each other module holds one concern (`layout`, `panes`,
`viewer`, `markdown`, `reader`, `editor`, `agents`, `review`, `cowork`, `threads`, `news`, `palette`, `config`, `state`, shared
helpers in `core`). Shell that runs in panes lives in real files there (`run.sh`,
`watch.sh`), never in Lua strings, so shellcheck covers it. `bin/beside`
keeps only the option parsing and dispatch; its help text, its Lua client
(`client.lua`, which also formats results) and the shell it sources for
waiting, `keys` and `doctor` live in `libexec/`.
`skills/rex-beside/SKILL.md` is the agent skill that ships to users.
`docs/architecture.md` describes the call flow, the state file, pane
placement and how waiting works; update it when you change them.

## Where code goes

- Pane logic (placement, replacing panes, viewer choice, state) belongs in
  Lua. The shell script only does what needs the caller's shell: stdin,
  `$PWD` and `PATH`, running outside Rex, blocking for `-w`, exit codes.
- Scripts are POSIX `sh`, not bash. They must work with macOS and GNU tools.
- Use what Rex already provides (`rex wait`, `rex capture`, `rex block
inspect`, Lua API calls) before building your own. `rex <cmd> --help` and
  `rex skill show` describe them.
- When you use a new `rex.*` function in Lua, add its type to `types/rex.lua`.
- The version lives in `bin/beside`, `lua/rex-beside/core.lua` (`M.version`),
  the plugin manifests and `CHANGELOG.md`; `tests/test_versions.sh` checks
  they agree. Record user-visible changes in `CHANGELOG.md`.
- Actions are named `beside_*` and grouped in the "Beside" palette
  category. `setup` must only register actions and warn about bad options;
  it must never raise, write files or start processes.
- Only touch panes rex-beside opened (they're recorded in the state file).

## Before you commit

```sh
make fmt     # StyLua, shfmt and Prettier
make lint    # StyLua, lua-language-server, shfmt, shellcheck, Prettier
make test    # needs a running local Rex server and jq
```

`install.sh` links the folder it runs from, so Rex runs whatever that
folder holds. Run it from a worktree you don't edit to keep what Rex runs
stable while you switch branches.

`make test-offline` runs the offline unit tests, the pane logic against a
fake Rex (`tests/unit_fake.lua` with `tests/fake_rex.lua`; teach the fake
any new Rex call you use) and the tests that need no Rex (what CI runs).
`make test-scratch` runs every test on a Rex server of its own (what CI's
`rex` job runs).
`make test-stress` runs two full suites at once, twice, as several agents
testing at once would; run it when you change how panes start, end or
close (timing-dependent code), and before a release. A test that fails only
there is a race to fix, not noise.
Fix the cause of a shellcheck warning; disable one only with a comment saying why.
New behaviour needs a test in `tests/`. Tests create their own Rex sessions
and temp folders and must clean them up.

When the CLI's behaviour changes, update `docs/usage.md` (and `README.md`
when its examples change), the skill and `demo/run.sh` in the same commit; `tests/test_demo.sh` runs the demo.

## Working beside other agents

Several agents often work on this repo at once. Before your first edit,
run `beside agents`; if another agent shows `SAME CHECKOUT`, work in your
own worktree and never switch the branch of a checkout another agent is
using. After your branch is merged, remove your worktree and branch as the
skill's "Working beside other agents" section says. Tests run the module
from the checkout they're in (through `tests/harness.lua`), so a worktree
tests its own code; tests running at the same time in other checkouts can
make layout tests flaky, so rerun a failure once on its own before chasing
it.
