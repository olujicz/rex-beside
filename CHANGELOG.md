# Changelog

Versions follow [Semantic Versioning](https://semver.org). Releases are
tagged `vX.Y.Z`, which is what Amber's `version = "^0.1.0"` ranges match.

## 0.1.0 (unreleased)

First release.

- `beside LABEL -- CMD` runs a command in a pane beside the caller without
  taking focus. Running it again with the same label replaces that pane.
  It only replaces panes it opened, never one you labelled yourself.
- `beside FILE.md`, or Markdown piped to `beside`, shows Markdown in your
  terminal viewer or a desktop app.
- Layouts: side panes stack in a column or row beside your pane, which
  keeps its size, or `mixed` puts Markdown on the right and commands below;
  `auto` picks one from the pane's size. Panes share the space evenly,
  replacing one keeps its place, and closing one evens out the rest.
- `beside --edit FILE[:LINE[:COL]]...` opens files in your editor beside
  you, at the line, and moves focus there (`--no-focus` keeps it). Neovim
  is shared: later files open in the same editor over its socket, keeping
  unsaved changes. Other editors get one pane per file. A bare `--close`
  leaves editors open, closing Neovim refuses while it has unsaved
  changes, and an editor pane is never replaced, even when Neovim is busy
  and doesn't answer.
- `beside --arrange [LAYOUT]` moves open side panes into another layout
  without restarting them, and `--layout` shows the setting, what `auto`
  picks and the tab's layout. The skill uses them to fit the layout to the
  agent's work, unless the user chose a layout.
- Command panes report their state to Rex with the Program Status Protocol
  (working, done, error with the exit status, idle), shown in Rex's tab and
  session indicators. `beside --status` lists them and `beside --tail LABEL`
  shows a pane's last lines, or a failed command's saved output after its
  pane is closed.
- In the command palette, Run Command Beside… asks for a command, Side
  Panes… lists the side panes with their state to focus, zoom or close one,
  and Arrange Side Panes… offers the layouts.
- When rex-beside picks leaf and the user chose no leaf theme, leaf starts
  in its light `arctic` or dark `ocean` theme to match the system
  appearance.
- `-w` waits for the command, prints what the pane shows and exits with the
  command's status.
- `beside --close [LABEL]`, `--doctor` and `--version`.
- Actions `beside_run`, `beside_markdown`, `beside_status`,
  `beside_arrange`, `beside_close` and `beside_info`, grouped as "Beside"
  in the command palette.
- `setup{}` warns about unknown or invalid options and uses the defaults.
- `demo/run.sh`, a guided tour of the features on a sample project.
- The `rex-beside` agent skill, a Claude Code and a Codex plugin, and
  `install-skills.sh` for installing it without a marketplace.
