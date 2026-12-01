# leaf

Two different programs install a command called `leaf`, and a third
Homebrew formula has the name too. rex-beside works with the first two but
does more with the reader. This page says which is which, how rex-beside
tells them apart, and how to switch.

|                                                  | The leaf reader                            | leaf-markdown-viewer                         |
| ------------------------------------------------ | ------------------------------------------ | -------------------------------------------- |
| Site                                             | [leaf.dipxsy.app](https://leaf.dipxsy.app) | [leaf.rivolink.mg](https://leaf.rivolink.mg) |
| Install                                          | `brew install deepanshumishraa/tap/leaf`   | `brew install leaf-markdown-viewer`          |
| `leaf --help` starts with                        | `Usage: leaf [open] …`                     | `Usage:  leaf [OPTIONS] …`                   |
| `beside show` (Markdown)                         | yes, as `leaf open`                        | yes, as `leaf -w`                            |
| `beside view` (PDF, Office, pictures, web pages) | yes                                        | no                                           |
| `beside review`                                  | yes, as `leaf diff`                        | no, tuicr instead                            |
| Colors                                           | Rex's theme, light and dark                | its own themes                               |

`brew install leaf` installs a third, unrelated tool (a Go file-watcher);
rex-beside never uses it.

## How rex-beside tells them apart

rex-beside runs `leaf --help` on the `leaf` it finds on `PATH`. Help text
that contains `leaf [open]` means the reader; anything else, or no help at
all, means leaf-markdown-viewer. `install.sh` uses the same test.

`beside doctor` prints one line about it:

```
ok    leaf: the reader from leaf.dipxsy.app (/opt/homebrew/bin/leaf)
warn  /opt/homebrew/bin/leaf is leaf-markdown-viewer, which shows only Markdown; …
warn  leaf reader at /opt/homebrew/bin/leaf can't load its config: …
warn  leaf not found (optional; …)
```

## Switch to the reader

Both programs read `~/.config/leaf/config.toml`, in different formats. The
reader stops with `unknown field …` on leaf-markdown-viewer's config, and
`beside doctor` shows that as the third line above. So move the old config
away when you switch:

```sh
brew uninstall leaf-markdown-viewer
brew install deepanshumishraa/tap/leaf
mv ~/.config/leaf/config.toml ~/.config/leaf/config.toml.old
leaf config check
```

leaf-markdown-viewer's `themes/` folder is no use to the reader, which takes
its colors from Rex. If `setup{}` sets a `markdown_viewer` that runs
`leaf -w` or `LEAF_THEME`, take it out: without it rex-beside runs
`leaf open`. Then run `rex config reload` and `beside doctor`.

To keep leaf-markdown-viewer, do nothing: `beside show` keeps using it,
`beside view` reports that it needs the reader, and `beside review` uses
tuicr.

## Optional extras

- `leaf rex install` adds leaf's own actions to Rex's palette (Open
  Document, Review Diff, Pull Requests & Issues, Open Browser). It adds a
  marked block to `init.lua`; `leaf rex uninstall` removes it.
  `install.sh` reminds you while the block is missing.
- `leaf ui dither` turns on the dithered look; `leaf ui classic` turns it
  off.

## Reader settings

A few settings in `~/.config/leaf/config.toml` make Markdown easier to
read. `leaf config check` validates the file, and `leaf config keys` lists
every key binding.

```toml
[reader]
max_width = 80             # reading column, default 76
colorful_markdown = true   # headings and links in the theme's colors
hide_link_urls = true      # links stay clickable without the printed URL

[outline]
width = 24                 # table of contents, default 32
```
