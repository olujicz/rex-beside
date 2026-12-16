# Troubleshooting

Start with `beside doctor`: most `WARN` and `FAIL` lines end with their fix.

| Symptom                                                     | What to do                                                                                                                                              |
| ----------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `beside: command not found`                                 | Add `~/.local/bin` to your `PATH`, or run `install.sh` again.                                                                                           |
| It says to add `setup{}` or to run `rex config reload`      | Add `require("rex-beside").setup{}` to your Rex `init.lua`, then run `rex config reload`. After an update, a reload is all it needs.                    |
| `beside: not in a Rex pane`                                 | Outside Rex only `beside run LABEL -- CMD`, `doctor` and `version` work. Run the rest in a Rex pane (`$REX_BLOCK` set).                                 |
| A pane opened below instead of on the right (or back)       | There was no room for it there; stderr says so. Close panes you're done with, or make the pane you type in bigger.                                      |
| `beside show` doesn't follow your edits                     | Your viewer doesn't reload on change (leaf does). Run `beside show` again, or install [leaf](../README.md#leaf).                                        |
| `beside view` or `beside review` can't use your leaf        | It may be `leaf-markdown-viewer`, which only shows Markdown. Install the [leaf reader](../README.md#leaf).                                              |
| `beside close --finished` or `--all` left panes open        | Both leave the editor, the shared shell and agent conversations, and `--finished` leaves open reviews and running commands. Close those by their label. |
| An editor stays open after a leaf review closes             | Pressing `e` in leaf's review opens your editor in a pane leaf makes, which beside doesn't track. Quit the editor to close it.                          |
| A leaf plan, review or design pane isn't in `beside status` | leaf opened it itself (its skills and plan-mode hook do). beside only tracks panes it opens, such as `beside review` and `beside view FILE.leaf`.       |
| `beside agents` misses an agent                             | It knows `claude`, `codex`, `opencode`, `pi`, `gemini`, `aider` and `agy`. Another program isn't listed.                                                |
| A handoff says there are several threads, or none           | Pass the thread with `--thread ID`; `beside resume` lists them. Handoffs of captured threads need Atuin 18.25 or later.                                 |
| Agents don't use beside on their own                        | `beside doctor` checks the skill and its session-start hook. Start a new agent session after installing them; Codex asks to trust the hook.             |
| `beside review --turn` says no prompt was noted             | The turn-start hook didn't run for this pane in this repository. Update the plugin or run `install.sh --skills` again, then send a new prompt.          |
| `beside news` says it needs `wake = true`                   | Turn the feature on in `setup{}`; see [Wake an idle agent](agents.md#wake-an-idle-agent).                                                               |

Still stuck? Open an issue with the output of `beside doctor` and
`beside version`, as [CONTRIBUTING.md](../CONTRIBUTING.md#report-a-bug) says.
