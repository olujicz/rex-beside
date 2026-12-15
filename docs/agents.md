# rex-beside for coding agents

How to give your agent the `rex-beside` skill, what the agent then does on its
own, and how to turn parts of that off.

**Contents:** [Install the skill](#install-the-skill) · [Hooks](#hooks) ·
[What the skill does](#what-the-skill-does) ·
[Agent features](#agent-features) ·
[Wake an idle agent](#wake-an-idle-agent) · [leaf's own skills](#leafs-own-skills)

## Install the skill

Install the `beside` command first, as the [README](../README.md#quick-start)
shows. Then add the plugin for your agent.

Claude Code:

```
/plugin marketplace add olujicz/rex-beside
/plugin install rex-beside@rex-beside
```

Codex:

```sh
codex plugin marketplace add olujicz/rex-beside
codex plugin add rex-beside@rex-beside
```

Antigravity (`agy`), from your clone:

```sh
agy plugin install ~/.local/share/rex-beside
```

Any other agent that reads Agent Skills:

```sh
npx skills add olujicz/rex-beside --skill rex-beside
```

Start a new session afterwards so the agent loads the skill.

### Without a plugin marketplace

```sh
~/.local/share/rex-beside/install.sh --skills
```

This links the skill and adds the hooks for each agent you have installed:

| Agent       | Skill                     | Hooks                         |
| ----------- | ------------------------- | ----------------------------- |
| Claude Code | `~/.claude/skills`        | `~/.claude/settings.json`     |
| Codex       | `~/.agents/skills`        | `~/.codex/hooks.json`         |
| Antigravity | `~/.gemini/config/skills` | `~/.gemini/config/hooks.json` |

It adds each hook once and leaves the rest of the file as it is. Run it again
after an update to add new hooks. `install.sh --uninstall` takes them out.

## Hooks

The plugins and `install.sh --skills` add these. Outside Rex they do nothing.

| Hook            | Runs when             | Does                                                                                | Agents                          |
| --------------- | --------------------- | ----------------------------------------------------------------------------------- | ------------------------------- |
| `session-start` | a session starts      | Tells the agent to use beside unasked, and which [features](#agent-features) are on | Claude Code, Codex, Antigravity |
| `turn-start`    | you send a prompt     | Saves what your files look like, for `beside review --turn`                         | Claude Code, Codex              |
| `wake`          | the agent's turn ends | Waits for panes it opened, when [`wake`](#wake-an-idle-agent) is on                 | Claude Code                     |

Codex asks you to trust a new hook once before it runs it.

### Add the hooks by hand

`install.sh` needs `jq` to edit the files. Without it, or when a file isn't
valid JSON, the installer says so and you add the hooks yourself. Claude Code
and Codex use the same form:

```json
{
  "hooks": {
    "SessionStart": [
      {
        "hooks": [
          {
            "type": "command",
            "command": "~/.local/share/rex-beside/hooks/session-start.sh"
          }
        ]
      }
    ]
  }
}
```

Add `hooks/turn-start.sh` the same way under `UserPromptSubmit`. For waking
Claude Code, copy the two entries in [hooks/wake.json](../hooks/wake.json)
with the path to your clone.

Antigravity's file has another form, and its hook takes `--agy`:

```json
{
  "rex-beside": {
    "SessionStart": [
      {
        "type": "command",
        "command": "~/.local/share/rex-beside/hooks/session-start.sh --agy"
      }
    ]
  }
}
```

## What the skill does

The skill tells an agent to:

- show what you should look at (a diff, a plan, a report, a file) beside you
  instead of in chat
- put documents and the editor in the right column, and logs, servers and test
  runs in the row below
- give slow work (a deploy, a build, a migration, a CI run) a pane, wait for
  the real end state and tell you how it ended
- close the panes of work that succeeded and leave failed ones open
- run a command that asks you something (a `[y/N]`, `sudo`, a password, a
  login) in a pane below you and leave the answer to you
- check for other agents before editing, and use its own worktree when it
  shares a checkout
- hand its conversation to another agent when you ask ("give this to codex"),
  and reopen an earlier one when you refer back to it

[SKILL.md](../skills/rex-beside/SKILL.md) is the skill. The agent reads these
files only when it needs them:

- [slow-work.md](../skills/rex-beside/slow-work.md): recipes for Terraform,
  Kubernetes, CI, long test suites and dev servers
- [cowork.md](../skills/rex-beside/cowork.md): the shared shell
- [review.md](../skills/rex-beside/review.md): reviewing changes with you
- [agents.md](../skills/rex-beside/agents.md): working beside other agents
- [threads.md](../skills/rex-beside/threads.md): handing off conversations

## Agent features

Each thing agents do with beside on their own is a feature you can turn off in
`setup{}`:

```lua
require("rex-beside").setup{
  agent = {
    changes = true,    -- show their changes and diffs with beside review
    plans = true,      -- plans and reports they write in the Markdown pane
    output = true,     -- dev servers, tests and logs in a pane to watch
    slow_work = true,  -- a pane for work that takes a while (-w --timeout, beside watch)
    hidden = true,     -- background work only they read, in a minimized float (-p hidden)
    prompts = true,    -- commands that ask you (y/N, passwords, logins) run in a pane you answer
    cowork = true,     -- work with you in a shared shell for deploys and production changes
    files = true,      -- open files for you with beside edit or view
    agents = true,     -- check for other agents before editing; clean up worktrees
    threads = true,    -- hand off a conversation or resume a captured thread
    wake = false,      -- wake an idle Claude Code session when a pane it opened ends
  },
}
```

All but `wake` are on unless you set one to `false`. With a feature off, an
agent uses it only when you ask for a pane. Your own `beside` commands keep
every feature. `beside doctor --features` lists them, and the session-start
hook hands that list to agents.

## Wake an idle agent

An agent hears how a pane ended only while it waits for it. With
`wake = true`, Claude Code also hears about it after its turn has ended. When a
`run`, `watch` or `review` it opened ends, a new turn starts with a line such
as `tests: error, Exit 1 after 42s`.

Results the agent already read don't wake it, nor do commands you stopped.
`wake` is off by default because each wake is a turn you didn't ask for.

Waking goes through Claude Code's own background hooks, so nothing is typed
into its pane. beside wakes no other agent. With `wake` on, those can ask with
`beside news`.

## leaf's own skills

`leaf agent setup` installs leaf's agent skills (`leaf-review`, `leaf-plan`,
`leaf-design` and others). It also adds a hook that sends a plan to
`leaf plan` when an agent leaves plan mode. They work alongside rex-beside, and
`beside doctor` lists them.

The rex-beside skill tells agents which to use:

- `beside review` for your changes
- `beside view` for designs and boards
- `beside show` for a plan you read
- `leaf plan` for a plan you sign off with a verdict

beside doesn't track panes that leaf opens itself.
