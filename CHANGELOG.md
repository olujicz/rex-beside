# Changelog

Versions follow [Semantic Versioning](https://semver.org). Releases are
tagged `vX.Y.Z`, which is what Amber's `version = "^0.1.0"` ranges match.

## 0.1.0 (unreleased)

First release.

- `rex-pane LABEL -- CMD` runs a command in a pane beside the caller without
  taking focus. Running it again with the same label replaces that pane.
  It only replaces panes it opened, never one you labelled yourself.
- `rex-pane FILE.md`, or Markdown piped to `rex-pane`, shows Markdown in your
  terminal viewer or a desktop app.
- Layouts: side panes stack in a column or row beside your pane, which
  keeps its size, or `mixed` puts Markdown on the right and commands below;
  `auto` picks one from the pane's size. Panes share the space evenly,
  replacing one keeps its place, and closing one evens out the rest.
- `rex-pane --arrange [LAYOUT]` moves open side panes into another layout
  without restarting them, and `--layout` shows the setting, what `auto`
  picks and the tab's layout. The skill uses them to fit the layout to the
  agent's work, unless the user chose a layout.
- `-w` waits for the command, prints what the pane shows and exits with the
  command's status.
- `rex-pane --close [LABEL]`, `--doctor` and `--version`.
- Actions `rex_pane_run`, `rex_pane_markdown`, `rex_pane_pick_markdown`,
  `rex_pane_close` and `rex_pane_info`, grouped as "Side Panes" in the
  command palette.
- `setup{}` warns about unknown or invalid options and uses the defaults.
- `demo/run.sh`, a guided tour of the features on a sample project.
- The `rex-side-panes` agent skill, a Claude Code and a Codex plugin, and
  `install-skills.sh` for installing it without a marketplace.
