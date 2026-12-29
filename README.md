# rex-beside

[![CI](https://github.com/olujicz/rex-beside/actions/workflows/ci.yml/badge.svg)](https://github.com/olujicz/rex-beside/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/olujicz/rex-beside)](https://github.com/olujicz/rex-beside/releases/latest)
[![License: MIT](https://img.shields.io/github/license/olujicz/rex-beside)](LICENSE)

Side panes for the [Rex](https://www.superlogical.com/rex) terminal. `beside`
runs a command, shows a document or opens a code review in a pane next to the
one you're typing in, and your cursor stays where it was.

It is built for coding agents: they put the dev server, the test run or the plan
beside themselves while you watch. It works just as well by hand.

```
┌──────────────────────────┬─────────────────────┐
│ $ claude                 │ ▲ next dev          │
│ > start the dev server   │   ready on :3000    │
│   and keep fixing the    │   compiled /login   │
│   login bug              │                     │
│                          │                     │
│  (you keep typing here)  │  beside devserver   │
└──────────────────────────┴─────────────────────┘
```

## What you can do

- **Run commands** beside you, wait for their result, or hide them until they
  fail.
- **Watch slow work** such as a rollout or a pipeline until it settles, with a
  progress bar.
- **Review changes** in [leaf](https://leaf.dipxsy.app) or
  [tuicr](https://tuicr.dev/) and hand your comments back to the agent.
- **Read anything**: live Markdown, PDFs, databases, web pages and designs.
- **Share a shell** where the agent suggests commands and you press Enter.
- **Keep agents apart**: see who works in your checkout, and hand a
  conversation from one agent to another.

rex-beside doesn't render Markdown itself, unlike rex-md-viewer and mddog. It
uses the viewer you already have.

## Quick start

You need Rex 0.1.0-preview.25 or later (tested with Rex Server 1.0.1 and 1.0.2-preview.3) on macOS or Linux. On
Ubuntu, see [Installing on Ubuntu and Linux](docs/ubuntu.md) for the optional tools too. In
a Rex pane:

```sh
git clone https://github.com/olujicz/rex-beside ~/.local/share/rex-beside
~/.local/share/rex-beside/install.sh
```

Add this line to your Rex `init.lua` (`~/.config/rex/init.lua`):

```lua
require("rex-beside").setup{}
```

Reload Rex and check the setup:

```sh
rex config reload
beside doctor
```

Then try it:

```sh
beside run tests -w -- npm test   # run the tests beside you and wait for the result
beside show PLAN.md               # show a Markdown file beside you
beside keys --install             # put the actions on ctrl+cmd+b, then a letter
```

To let your coding agent use it, [install the skill](#give-it-to-your-agent).

## Give it to your agent

In Claude Code:

```
/plugin marketplace add olujicz/rex-beside
/plugin install rex-beside@rex-beside
```

For Codex:

```sh
codex plugin marketplace add olujicz/rex-beside
codex plugin add rex-beside@rex-beside
```

Start a new session afterwards. The agent then opens panes without being asked.
[docs/agents.md](docs/agents.md) covers Antigravity and other agents, what the
skill does, and how to turn parts of it off.

## Everyday commands

```sh
beside run devserver -- npm run dev             # a pane named devserver
beside run tests -p hidden -w -- npm test       # out of sight; comes into view if it fails
beside run login --asks -- gh auth login        # marks the tab: it waits for you
beside watch deploy --until "grep -q ready" -- kubectl get pods
beside view paper.pdf                           # PDF, Office, database, picture, web page
beside edit src/app.ts:42                       # your editor, at line 42
beside review -w                                # review changes, then print your comments
beside review -w --turn                         # only what changed since your last prompt
beside status                                   # the panes in this tab
beside close --finished                         # close the finished ones
```

`beside help` lists every command, and [docs/usage.md](docs/usage.md) explains
each with examples. The same actions are in Rex's command palette under
"Beside".

### Demo

From a Rex pane in your clone, this plays an agent working on a small project
with panes beside you:

```sh
demo/run.sh           # pauses a few seconds between steps
demo/run.sh --step    # waits for Enter before each step
```

It works on a copy of `demo/project` and closes its panes when it ends.

## Other ways to install

### With Amber

[Amber](https://github.com/rawnly/amber) is a plugin manager for Rex. Add
rex-beside to your plugin list and run `amber install`:

```lua
amber.setup({
  plugins = {
    { "olujicz/rex-beside", version = "^0.4.0", opts = {}, build = "./install.sh --bin-only" },
  },
})
```

The build step links `beside` into `~/.local/bin`. Before 1.0, `^0.4.0` matches
0.4.x only, so raise it for a new 0.x release. Leave `version` out to track the
main branch.

### Installer options

`install.sh` links the module next to your `init.lua` and the `beside` command
into `~/.local/bin`, which must be on your `PATH`. It doesn't edit `init.lua`. `--prefix DIR` and
`--config-dir DIR` change where the links go, and `--skills` also links the
[agent skill and its hooks](docs/agents.md#without-a-plugin-marketplace).

To update, run `git pull` in the clone, then `rex config reload`. If you
installed with `--skills`, run that again too.

## Optional tools

### leaf

`beside view` and `beside play` need the [leaf](https://leaf.dipxsy.app) reader.
`beside review` and `beside show` use it too when it's installed:

```sh
brew install deepanshumishraa/tap/leaf
```

On Ubuntu, [download the release instead](docs/ubuntu.md#3-leaf).

`leaf-markdown-viewer` is another program that installs a `leaf` command. It only
shows Markdown.

### Others

- A terminal Markdown viewer for `beside show`, if you don't use leaf.
  `less` works; see [Markdown viewers](docs/configuration.md#markdown-viewers).
- [tuicr](https://tuicr.dev/) for `beside review` without leaf.
- [Atuin](https://atuin.sh) 18.25 or later to hand off and resume captured
  conversations. A handoff to the same agent needs a version with
  `resume --fork`.
- `jq` for `install.sh --skills`.
- [hwatch](https://github.com/blacknon/hwatch) and the kubectl plugins
  [status](https://github.com/bergerx/kubectl-status) and
  [tree](https://github.com/ahmetb/kubectl-tree). Agents use them for readable
  `beside watch` panes when they are installed, and plain commands when not.

## Documentation

| Page                                       | What's in it                                               |
| ------------------------------------------ | ---------------------------------------------------------- |
| [Using beside](docs/usage.md)              | Every command with examples, pane placement, keys          |
| [Coding agents](docs/agents.md)            | The skill, its hooks, agent features, waking an idle agent |
| [Ubuntu and Linux](docs/ubuntu.md)         | Installing and configuring rex-beside and its tools        |
| [Configuration](docs/configuration.md)     | `setup{}` options, viewers, review tools, palette actions  |
| [Troubleshooting](docs/troubleshooting.md) | Symptoms and what to do; start with `beside doctor`        |
| [How it works](docs/architecture.md)       | The parts, the state file, how waiting works               |
| [Changelog](CHANGELOG.md)                  | What changed in each release                               |

## Uninstall

1. Run `./install.sh --uninstall` in the checkout you installed from (with
   Amber, its folder for rex-beside). It removes the links, the
   `beside keys` block and the hooks it added.
2. Remove `require("rex-beside").setup{}` from your Rex `init.lua`, and the
   plugin's entry from Amber's list if you installed it that way.
3. Run `rex config reload`.
4. Remove the agent skill: `/plugin uninstall rex-beside@rex-beside` in
   Claude Code, `codex plugin remove rex-beside@rex-beside` for Codex, or
   `agy plugin uninstall rex-beside` for Antigravity.

Open side panes stay until you close them. The state file
(`~/.local/state/rex-beside/panes.json`, or the folder `beside doctor`
names) only lists panes; delete it if you like.

## Privacy

rex-beside runs on your machine and sends nothing anywhere itself.

- It reads Rex's view of your panes: their programs, folders, status and,
  for `beside agents --peek` and the shared shell, their text.
- `beside agents` reads other agent panes' command lines with `ps` and
  their git branch. It never types into them.
- Handoffs read your Atuin threads, and Claude Code's
  `~/.claude/sessions/PID.json`, to find the conversation.
- The state file holds pane IDs, labels and places. For the shared shell
  it also keeps its prompt and the few hundred bytes of text before where
  it last read, to find its place again.
- The turn-start hook keeps a snapshot of your files in your repository's own
  `.git` folder. No branch holds it, so a normal push doesn't send it, and Git
  removes it later.
- A database password from `PGPASSWORD` goes to a file only you can read,
  which the viewer pane deletes as it starts.

The programs it starts do their own networking: the viewer opens a URL you
pass to `beside view`, and the agents and commands you run talk to their
own services.

## Contributing

Bug reports and pull requests are welcome. [CONTRIBUTING.md](CONTRIBUTING.md)
covers setup, checks and releases.

## Licence

MIT. See [LICENSE](LICENSE).
