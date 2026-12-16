# Setting up on Ubuntu

rex-beside runs on Ubuntu and other Debian-based systems. The README's
Homebrew commands for [leaf](https://leaf.dipxsy.app) and the other tools don't
apply there, so this page installs each one from its release page or from apt.
It was written on Ubuntu 26.04 (amd64) with Rex 1.0.1. On arm64, use the
`aarch64` file names instead of `x86_64`.

[Rex](#1-rex) · [rex-beside](#2-rex-beside) · [leaf](#3-leaf) ·
[tuicr](#4-tuicr) · [Atuin](#5-atuin) · [Check it](#6-check-it) ·
[Keys](#keys) · [Updating](#updating)

Everything below installs into `~/.local/bin`, so check that it comes before
`/usr/bin` on your `PATH`:

```sh
echo "$PATH" | tr ':' '\n' | head -3
```

## 1. Rex

Install Rex from [superlogical.com/rex](https://www.superlogical.com/rex),
which has an apt repository for Debian and Ubuntu. rex-beside needs Rex
0.1.0-preview.25 or later.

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

Add this line to `~/.config/rex/init.lua`, which you may need to create:

```lua
require("rex-beside").setup{}
```

Then run `rex config reload`. To give a coding agent the skill too, see
[Coding agents](agents.md).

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

The thread commands talk to Atuin's background daemon. Turn it on in
`~/.config/atuin/config.toml`:

```toml
[daemon]
enabled = true
autostart = true
```

`autostart` starts the daemon from Atuin's shell hook. If you haven't set that
up, start the daemon yourself, and again after a reboot:

```sh
atuin daemon start &
atuin daemon status
```

Atuin records your coding agents' sessions only when thread capture is on.
It is off by default, and `beside doctor` says so. It stores your
conversations, so turn it on deliberately, with
`atuin setup --only --threads --daemon`. Without it, `beside handoff --brief
FILE AGENT` still hands a conversation over.

## 6. Check it

```sh
beside doctor
```

Every line should say `ok`. The `agent skill` line warns until you install
the skill, and `wake` is off by default. After `leaf agent setup`, the lines for
leaf's agent skills and plan-review hooks say `ok` too.

## Keys

`beside keys --install` binds the actions to `ctrl+cmd+b`, then a letter. On
Linux `cmd` is the Super key, which some desktops use for their own
shortcuts. If a binding does nothing, edit the keys in the block that command
added to `init.lua`, or choose another prefix.

## Updating

Update rex-beside with `git pull` in its clone, then `rex config reload`. Update
leaf, tuicr and Atuin by repeating their steps above, which overwrite the old
binary. If Atuin's daemon is running, run `atuin daemon restart` afterwards.
