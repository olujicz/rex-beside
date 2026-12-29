# Configuring rex-beside

Everything you can set for rex-beside: the `setup{}` options, the Markdown
viewer, the file viewer, the review tool and the palette actions.
[Using beside](usage.md) covers the commands themselves.

**Contents:** [Options](#options) · [A full example](#a-full-example) ·
[Markdown viewers](#markdown-viewers) · [File viewer](#file-viewer) ·
[Review tools](#review-tools) ·
[Actions](#actions) · [Your themes and settings](#your-themes-and-settings)

## Options

```lua
require("rex-beside").setup{
  ratio = 45,              -- size of a new column or row, in percent (1-99)
  review_ratio = nil,      -- the same for a review; nil uses ratio
  markdown_viewer = nil,   -- see Markdown viewers; nil picks one for you
  file_viewer = nil,       -- for beside view; nil uses leaf from leaf.dipxsy.app
  review_tool = nil,       -- "leaf", "tuicr" or a table; see Review tools
  agent = {},              -- features agents use on their own; see below
}
```

With Amber, put the same table in `opts`. An unknown or invalid option logs
a warning and falls back to the default, so a typo never stops the rest of
`init.lua` from loading.

`agent` turns off the features agents use on their own: `changes`, `plans`,
`output`, `slow_work`, `hidden`, `prompts`, `cowork`, `files`, `agents` and
`threads`. All are on unless you set one to `false`. `wake` is the other way
round: `true` turns it on. [Agent features](agents.md#agent-features) says
what each covers.

The editor isn't a `setup{}` option: `beside edit` uses `$VISUAL`, then
`$EDITOR`, then `nvim`, then `vi`. Their words are split as the shell
would, quotes and all (`emacsclient -a ''`, a quoted path with spaces),
but nothing in them is expanded. Run `beside doctor` after a
`rex config reload` to see the ratio, viewer, editor and review tool it
picked up.

## A full example

An `init.lua` that sets every option and puts the palette actions on keys:

```lua
require("rex-beside").setup{
  -- New side panes take 40% of the column or row they split.
  ratio = 40,
  -- Use glow with a fixed width instead of the first viewer found.
  markdown_viewer = { "glow", "-p", "-w", "100", "{file}" },
  -- Review with tuicr even if another review tool is added later.
  review_tool = "tuicr",
  -- Agents run slow work in their own shell instead of a pane.
  agent = { slow_work = false },
}

rex.bind("ctrl+cmd+r", "beside_run")      -- asks for a command, runs it beside you
rex.bind("ctrl+cmd+m", "beside_markdown") -- picks a Markdown file in this repository
rex.bind("ctrl+cmd+e", "beside_edit")     -- picks a file and opens it in your editor
rex.bind("ctrl+cmd+v", "beside_review")   -- asks what to review, opens it beside you
rex.bind("ctrl+cmd+s", "beside_status")   -- lists side panes; focus, zoom or close one
rex.bind("ctrl+cmd+w", "beside_close")    -- asks which side panes to close, keeps editors
```

The same with Amber. The options go in `opts`, and the `rex.bind` lines stay
in `init.lua`:

```lua
amber.setup({
  plugins = {
    {
      "olujicz/rex-beside",
      version = "^0.4.0",
      opts = {
        ratio = 40,
        markdown_viewer = { "glow", "-p", "-w", "100", "{file}" },
        review_tool = "tuicr",
      },
      build = "./install.sh --bin-only",
    },
  },
})
```

## Markdown viewers

Without `markdown_viewer`, `beside show` uses the first of these it finds on
your `PATH`:

1. `leaf` (live reload): `leaf open` for the reader from
   [leaf.dipxsy.app](https://leaf.dipxsy.app), `leaf -w` for
   `leaf-markdown-viewer`
2. `glow -t` (live reload since glow 2.1)
3. `bat --paging=always -l md`
4. `less`

Two programs are called `leaf`: the reader, which also serves
`beside view` and `beside review`, and `leaf-markdown-viewer`, which only
shows Markdown. rex-beside tells them apart by their `--help`.

To use another viewer, give its command. `{file}` marks where the path goes;
without it the path goes last.

```lua
markdown_viewer = { "mdcat", "--paginate", "{file}" }
```

Other terminal viewers that work: `mdfried`, `mdt` (md-tui), `frogmouth`,
`mdless`. To pick a theme by light or dark mode, run the viewer through
`sh -c` and choose the theme there.

## File viewer

`beside view` shows any file or web page. Without `file_viewer` it uses the
reader from [leaf.dipxsy.app](https://leaf.dipxsy.app) as `leaf open`; it
reads PDF, EPUB, Word, PowerPoint, Excel, CSV, pictures, HTML, Markdown and
code. It reloads a file when it changes. `leaf-markdown-viewer` can't do this,
so with it `beside view` only opens Markdown, in the Markdown pane.

To use another viewer, give its command, with `{file}` as for
`markdown_viewer`:

```lua
file_viewer = { "zathura", "{file}" }
```

## Review tools

`beside review` uses the first of these it finds:

1. [leaf](https://leaf.dipxsy.app) (`brew install deepanshumishraa/tap/leaf`),
   as `leaf review` (`leaf diff` before leaf 0.16). It reviews uncommitted,
   staged (`--staged`), committed (`--commits`) and branch (`--branch`,
   `--base REF`) changes, in Git and jj repositories, and sends a verdict
   with the comments. `leaf-markdown-viewer`, also called `leaf`, is
   skipped.
2. [tuicr](https://tuicr.dev/) (`brew install tuicr`), which has no staged
   scope.

Set `review_tool = "leaf"` or `"tuicr"` to pick one, or describe another
tool with two commands:

```lua
review_tool = {
  name = "mytool",                              -- optional; defaults to the program's name
  open = { "mytool", "{scope}" },               -- runs in the review pane
  scopes = {                                    -- what replaces {scope}, per kind of review
    worktree = { "--uncommitted" },
    commits = { "--range", "{revset}" },
    -- staged = { ... } if the tool can review only staged changes
    -- branch = { ... } for --branch, base = { "--base", "{base}" } for --base REF
  },
  comments = { "mytool-comments", "{repo}" },   -- runs after the review closes
}
```

`open` runs in the repository root. `worktree` is what `beside review` asks
for by default, `commits` is `--commits REVSET`, `staged` is `--staged`,
`branch` is `--branch` and `base` is `--base REF` (tuicr has none of the
last three). If `scopes` lacks the kind of review asked
for, beside refuses and names the tool.

`comments` also runs in the root, after the review closes, with `{repo}`
replaced by the root. It prints the comments as JSON on stdout:

```json
{
  "status": "ok",
  "reviewed_files": 2,
  "files": 3,
  "comments": [
    {
      "path": "src/app.ts",
      "start_line": 42,
      "end_line": 42,
      "side": "new",
      "type": "issue",
      "body": "Handle the empty list here."
    },
    { "path": "README.md", "body": "A file comment." },
    { "body": "A comment on the whole review." }
  ]
}
```

`status` is `ok`, or `nothing_reviewed` when the user closed the review
without doing anything. `reviewed_files` and `files` may be `null`, and a
comment needs only `body`. A tool that sends a verdict adds `verdict`
(`approved`, `approved_with_notes` or `changes_requested`) and may add
`review`, the whole review as Markdown. Then `beside review -w` prints the
verdict and that text in place of the comments.

beside passes every comment `comments` prints on to you: `--all` and the
time the review opened apply to leaf and tuicr only. If your tool keeps
comments from earlier reviews, `comments` must leave those out itself.

If `comments` exits non-zero or prints anything but this object, the comments
couldn't be read. `beside` says so with the tool's stderr and exits 1. `beside
review --json` and `beside review --comments --json` print the same shape.

With leaf, beside reads the comments leaf saved on the diff it opened, written
after the review opened; `--all` adds the earlier ones on the same diff. If
leaf's comments couldn't be read as the review opened, beside can't tell the
new ones from the old. It says so, and `--all` shows them all. leaf counts no
reviewed files, so its result has no `Reviewed N of M files` line.

With tuicr, beside reads the comments of the review it opened. tuicr keeps
one session per change, so `--all` adds the comments from earlier reviews
of the same changes. `beside review --comments` reads the review beside last opened
for this repository in this Rex session.

## Actions

rex-beside's actions are grouped under "Beside" in the command palette. Run
from the palette or a key, the ones in this table (all but `beside_info`)
ask for what they need. The file pickers list the most recently changed
files first, with how long ago each changed.

| Action               | In the palette                                                                                                               |
| -------------------- | ---------------------------------------------------------------------------------------------------------------------------- |
| `beside_run`         | Run Command Beside…: asks for a command and runs it beside you.                                                              |
| `beside_markdown`    | Show Markdown Beside…: picks a Markdown file in this repository.                                                             |
| `beside_view`        | View File Beside…: opens leaf's own document picker in your folder.                                                          |
| `beside_play`        | Play Music Beside…: asks for a song, an artist, a link or a file and plays it in leaf.                                       |
| `beside_edit`        | Edit File Beside…: picks a file in this repository and opens it in your editor.                                              |
| `beside_review`      | Review Changes Beside…: asks what to review (uncommitted, the last turn, staged if your tool can, this branch against main). |
| `beside_status`      | Side Panes…: lists the side panes with their state; focuses, zooms or closes one.                                            |
| `beside_close`       | Close Side Panes…: closes the finished panes, all of them (running ones too), or the one you pick; never editors.            |
| `beside_cowork`      | Cowork Shell: opens the shared shell on the right and moves focus to it.                                                     |
| `beside_agents`      | Other Agents…: lists the other agents, where they work and whether they share your checkout; focuses the one you pick.       |
| `beside_handoff`     | Hand Off Conversation…: asks which agent should continue this pane's conversation, and opens it beside you.                  |
| `beside_resume`      | Resume Conversation…: picks an earlier agent conversation, this folder's first, and opens it beside you.                     |
| `beside_show_hidden` | Show Hidden Panes…: picks a pane started with `-p hidden` and brings its float into view with the cursor.                    |
| `beside_info`        | Reports the version, Markdown viewer, file viewer and editor.                                                                |

More actions back `beside review --comments`, `beside suggest` and
`beside next`: `beside_review_comments` (Review Comments),
`beside_cowork_suggest` (Suggest in the Cowork Shell) and
`beside_cowork_next` (Check the Cowork Shell). `beside_move` (Move Side
Pane) backs `beside move` and `beside_news` (Pane News) `beside news`. `beside_doctor` (rex-beside Doctor) reports on
the module for `beside doctor`.

The `beside` command calls the same actions with arguments, as do
`rex do beside_run label=tests argv='["npm","test"]'` and scripts. To put the actions on keys, run `beside keys --install` (see
[Palette and keys](usage.md#palette-and-keys)), or use `rex.bind` in
your `init.lua`, for example `rex.bind("ctrl+cmd+m", "beside_markdown")`.

For a pane on a remote host, the actions open commands, watches, Markdown,
files and editors on that host. Anything that looks at files there needs Rex
Server 1.1.0 (in preview) or later on your Mac; `rex version` shows yours.
The Mac app has its own version numbers: app 1.0.2 comes with server 1.0.1.
The viewer and editor must be installed on the host and on its `PATH`, and your Mac's `VISUAL` and `EDITOR` don't count for it. Reviews,
databases, music and conversations (`handoff`, `resume`) don't work there
yet; run `beside` on that host instead.

## Your themes and settings

rex-beside sets no colors and no fonts of its own:

- Side panes are ordinary Rex terminals, so they use your Rex theme, font,
  line height and Improve Text Contrast setting.
- Commands run with your `PATH` and Rex's other environment variables, and
  draw their own colors, exactly as they would anywhere else.
- Markdown opens in the viewer you choose, with that viewer's own config
  and theme.
- Status reports carry only a state and a message; Rex decides how its tab
  and session indicators look.
- `beside status`, `beside doctor` and the palette lists are plain text and
  Rex's own palette.

So a theme change in Rex, your shell or your viewer applies to rex-beside's
panes too, with nothing to change here.
