# Contributing

Thanks for helping with rex-beside.
[docs/architecture.md](docs/architecture.md) explains how the parts fit
together. [AGENTS.md](AGENTS.md) has the project's rules: where code goes,
the version and changelog, and how coding agents share the repository.

## Report a bug

Open an issue with what you ran, what you expected and what happened. The
output of `beside doctor` and `beside version` helps, along with your
Rex version.

## Set up

```sh
brew install stylua lua-language-server shfmt shellcheck prettier jq
git clone https://github.com/olujicz/rex-beside
cd rex-beside
make hooks   # lint before each commit
```

CI runs ShellCheck 0.12.0 and shfmt 3.15.0 (`SHELLCHECK_VERSION` and
`SHFMT_VERSION` in `.github/workflows/ci.yml`). Versions disagree on what they
flag and how they format, so use the same ones, and raise them together.

To try your changes in Rex, run `./install.sh` from your clone. It links
the module folder and the `beside` command, so Rex runs whatever the clone
holds. Run `rex config reload` after changing Lua.

To keep what Rex runs stable while you switch branches, run
`./install.sh` from a checkout you don't edit and work in a separate
worktree.

## Check your change

```sh
make fmt            # StyLua, shfmt and Prettier
make lint           # StyLua, lua-language-server, shfmt, shellcheck, Prettier
make test           # every test; needs a running local Rex server and jq
make test-offline   # the unit tests, the fake Rex tests and the tests that need no Rex
make test-scratch   # every test, on a Rex server of its own that it starts and stops
make test-stress    # two full suites at once, twice: finds races a busy machine shows
```

CI runs `make lint` on macOS, `make test-offline` on macOS and Linux, and
`make test-scratch` on macOS with the latest stable Rex. Run `make test`
before you open a pull request, and `make test-stress` when you change how
panes start, end or close.

`tests/unit_fake.lua` runs the pane logic (placement, replacing, closing, the
state file, the cowork shell) against `tests/fake_rex.lua`, an in-memory Rex,
so CI covers it too. When the Lua starts using another Rex call, teach the
fake that call. The tests make their own Rex sessions and temp folders and
remove them. If a layout test fails while other tests run in Rex, run it again
on its own before you look for a bug.

New behaviour needs a test in `tests/`. Fix the cause of a shellcheck
warning; disable one only with a comment that says why.

When the command's behaviour changes, update `docs/usage.md`, the skill in
`skills/rex-beside/` and `demo/run.sh` in the same commit, and `README.md`
when its examples change. `tests/test_demo.sh` runs the demo. Record
user-visible changes in `CHANGELOG.md`.

## Write for both shells and both systems

- Shell scripts are POSIX `sh`, not bash, and must work with the macOS and
  GNU versions of the tools they call.
- Lua is 5.1, as Rex runs it. A new `rex.*` call needs its type in
  `types/rex.lua`.
- `setup` only registers actions and warns about bad options. It must never
  raise, write files or start processes.

## Release

1. Set the new version in `bin/beside`, `lua/rex-beside/core.lua`,
   `.claude-plugin/plugin.json`, `.codex-plugin/plugin.json` and
   `.antigravity-plugin/plugin.json`.
2. Give it a dated section in `CHANGELOG.md` that lists the user-visible
   changes.
3. Run `make lint test`. `tests/test_versions.sh` checks that the versions
   agree.
4. Merge, then tag the merge commit `vX.Y.Z` and push the tag. Amber's
   `version` ranges match these tags.
5. Publish a GitHub release for the tag, with that version's `CHANGELOG.md`
   section as its notes:

   ```sh
   awk '/^## X.Y.Z/{f=1;next} /^## /{f=0} f' CHANGELOG.md >notes.md
   gh release create vX.Y.Z --verify-tag --title "rex-beside X.Y.Z" --notes-file notes.md
   ```
