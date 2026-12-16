# Installing and configuring on Ubuntu and Linux

rex-beside runs on Ubuntu and other Linux systems. The README's Homebrew
commands for [leaf](https://leaf.dipxsy.app) and the other tools don't apply
there, so this page installs each one from its release page. It was written and
tested on Ubuntu 26.04 (amd64) with Rex 1.0.1. The release downloads are the
same on other distributions; only the Rex step differs. On arm64, use the
`aarch64` file names instead of `x86_64`.

[Rex](#1-rex) · [rex-beside](#2-rex-beside) · [leaf](#3-leaf) ·
[tuicr](#4-tuicr) · [Atuin](#5-atuin) · [Configure](#6-configure) ·
[Check it](#7-check-it) · [Updating](#updating) ·
[Uninstalling](#uninstalling)

The tools besides Rex and rex-beside are optional. `beside doctor` says which
features lack one.

Everything below installs into `~/.local/bin`, so check that it comes before
`/usr/bin` on your `PATH`:

```sh
echo "$PATH" | tr ':' '\n' | head -3
```

## 1. Rex

Install Rex from [superlogical.com/rex](https://www.superlogical.com/rex),
which has an apt repository for Debian and Ubuntu and instructions for other
distributions. rex-beside needs Rex 0.1.0-preview.25 or later, and Rex's
server must be running: `beside` talks to it.

Don't run `apt install rex`. Ubuntu's own `rex` package, which `apt search`
also shows, is the Perl automation tool and has nothing to do with the
terminal. Check which one you have:

```sh
apt-cache policy rex   # the Installed line should come from pkgs.superlogical.com
```

## 2. rex-beside

In a Rex pane:

```sh
git clone https://github.com/olujicz/rex-beside ~/.local/share/rex-beside
~/.local/share/rex-beside/install.sh
```

`install.sh` links `beside` into `~/.local/bin` and the module next to your
`init.lua`. It doesn't edit `init.lua`, so add this line to
`~/.config/rex/init.lua`, which you may need to create:

```lua
require("rex-beside").setup{}
```

Then run `rex config reload`.

To give Claude Code and Codex the rex-beside skill, run
`~/.local/share/rex-beside/install.sh --skills`. It links the skill into
`~/.claude/skills` and `~/.agents/skills` and adds hooks to Claude Code's
`settings.json` and Codex's `hooks.json`, which needs `jq`
(`sudo apt install jq`). Start a new agent session afterwards. Codex runs a
new hook only once you trust it in its `/hooks` screen.
[Coding agents](agents.md) covers the skill and the other ways to install it.

## 3. leaf

leaf shows PDFs, databases and web pages, and reviews changes. Download the
release that matches your CPU and check it against its published checksum:

```sh
dir=$(mktemp -d) && cd "$dir"
base=https://github.com/deepanshumishraa/leaf/releases/latest/download
curl -fLO "$base/leaf-x86_64-unknown-linux-gnu.tar.gz"
curl -fLO "$base/leaf-x86_64-unknown-linux-gnu.tar.gz.sha256"
sha256sum -c leaf-x86_64-unknown-linux-gnu.tar.gz.sha256
tar -xzf leaf-x86_64-unknown-linux-gnu.tar.gz
install -m 755 leaf ~/.local/bin/leaf
```

The release also has smaller `leaf-core` and `leaf-reader` builds. Use the
plain `leaf` one: `beside review` needs its review and diff commands.

To let your coding agents use leaf too, install its agent skills:

```sh
leaf agent setup --dry-run   # lists what it would change
leaf agent setup --yes
```

This adds leaf's skills (`leaf-plan`, `leaf-review` and others) to
`~/.claude/skills` and `~/.agents/skills`, and a hook to Claude Code's
`settings.json` and Codex's `hooks.json` that opens a plan in `leaf plan` when
the agent leaves plan mode. Start a new agent session afterwards. Codex runs the
new hook only once you trust it in its `/hooks` screen. See
[leaf's own skills](agents.md#leafs-own-skills) for how they fit with
rex-beside's skill.

## 4. tuicr

[tuicr](https://tuicr.dev/) reviews changes if you don't use leaf. Its release
file names include the version, so look the version up first:

```sh
dir=$(mktemp -d) && cd "$dir"
v=$(curl -fsSL https://api.github.com/repos/agavra/tuicr/releases/latest |
  sed -n 's/.*"tag_name": *"v\([^"]*\)".*/\1/p')
curl -fLO "https://github.com/agavra/tuicr/releases/download/v$v/tuicr-$v-x86_64-unknown-linux-gnu.tar.gz"
tar -xzf "tuicr-$v-x86_64-unknown-linux-gnu.tar.gz"
install -m 755 tuicr ~/.local/bin/tuicr
```

tuicr publishes no checksum file, so there is nothing to compare the download
with.

## 5. Atuin

[Atuin](https://atuin.sh) is only needed to hand off and resume captured
conversations (`beside handoff`, `beside resume`). It must be 18.25 or later.
Ubuntu's `atuin` package is older and has no `atuin threads` command, so don't
use apt for it. Atuin doesn't publish an apt repository either. Download the
release binary from [GitHub](https://github.com/atuinsh/atuin/releases/latest):

```sh
dir=$(mktemp -d) && cd "$dir"
base=https://github.com/atuinsh/atuin/releases/latest/download
curl -fLO "$base/atuin-x86_64-unknown-linux-gnu.tar.gz"
curl -fLO "$base/atuin-x86_64-unknown-linux-gnu.tar.gz.sha256"
sha256sum -c atuin-x86_64-unknown-linux-gnu.tar.gz.sha256
tar -xzf atuin-x86_64-unknown-linux-gnu.tar.gz
install -m 755 atuin-x86_64-unknown-linux-gnu/atuin ~/.local/bin/atuin
```

If you installed Atuin from apt before, run `sudo apt remove atuin` so only one
copy is left. Check with `which -a atuin` and `atuin --version`.

Atuin's own installer, `curl https://setup.atuin.sh | sh`, also works. It
runs `atuin setup`, which changes your shell configuration and asks about
history import, sync and thread capture.

Atuin's thread commands talk to its background daemon, and Atuin only records
your coding agents' sessions when thread capture is on. Both are off by default,
and `beside doctor` warns until they are on. Capture stores your
conversations, so turn it on deliberately:

```sh
atuin setup --only --threads --daemon
```

`--only` changes just what the flags name and asks nothing else. It sets
`daemon.enabled`, `daemon.autostart` and `threads.enabled` in
`~/.atuin/config.toml` and starts the daemon. It also sets `search_mode` to
`daemon-fuzzy`, which only changes how Atuin's interactive history search
works; delete that line to go back to the default.

By default capture also records what each tool call was given and returned
(commands and their output, files read and written), with secrets redacted.
The records stay in a local encrypted store, and they sync only if you log in to
Atuin sync. To keep just each tool's name, add this to the same file:

```toml
[threads]
capture_tools = false
```

`autostart` starts the daemon from Atuin's shell hook. If you haven't set that
up, start the daemon yourself, and again after a reboot:

```sh
atuin daemon start &
atuin daemon status
```

Check that it captures with `atuin threads list`. Without capture,
`beside handoff --brief FILE AGENT` still hands a conversation over.

## 6. Configure

Most of rex-beside works without options. The ones people change are below;
[Configuring rex-beside](configuration.md) lists them all. Put them in the
`setup{}` call in `~/.config/rex/init.lua`, then run `rex config reload`:

```lua
require("rex-beside").setup{
  ratio = 40,                    -- size of a new pane, in percent
  review_tool = "tuicr",         -- leaf is tried first; this picks tuicr instead
  agent = { threads = false },   -- stop agents from handing off conversations
}
```

An unknown option logs a warning and falls back to the default, so a typo
doesn't stop the rest of `init.lua` from loading.

### Keys

`beside keys --install` binds the actions to `ctrl+cmd+b`, then a letter, in a
marked block in `init.lua`:

```sh
beside keys --install
rex config reload
```

On Linux `cmd` is the Super key, which some desktops use for their own
shortcuts. If a binding does nothing, change the keys in that block.
`beside keys --uninstall` removes the block.

### Editor

`beside edit` opens `$VISUAL`, then `$EDITOR`, then `nvim`, then `vi`. Set one
in your shell profile, for example `export EDITOR=nano`.

### Markdown viewer

`beside show` uses leaf when it is installed, and otherwise the first Markdown
viewer it finds. `less` also works; see
[Markdown viewers](configuration.md#markdown-viewers).

## 7. Check it

```sh
beside doctor
```

Every line should say `ok`. The `agent skill` line warns until you install
the skill (`install.sh --skills`), and `wake` is off by default. After `leaf agent setup`, the lines for
leaf's agent skills and plan-review hooks say `ok` too.

## Updating

Update rex-beside with `git pull` in its clone, then `rex config reload`. Update
leaf, tuicr and Atuin by repeating their steps above, which overwrite the old
binary. If Atuin's daemon is running, run `atuin daemon restart` afterwards.

## Uninstalling

Run `./install.sh --uninstall` in the clone. It removes the links, the keys
block and the hooks it added. Then remove `require("rex-beside").setup{}` from
`init.lua` and run `rex config reload`.

Remove leaf, tuicr and Atuin by deleting their files from `~/.local/bin`. For
Atuin, run `atuin daemon stop` first. leaf has no command to undo
`leaf agent setup`. To remove what it added, delete the `leaf`, `leaf-*` folders
from `~/.claude/skills` and `~/.agents/skills`, and the hook entries whose
command ends in `# leaf-margin` from `~/.claude/settings.json` and
`~/.codex/hooks.json`.
