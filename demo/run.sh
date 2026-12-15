#!/bin/sh
# A guided tour of rex-beside in the panes beside you. It works the way a
# coding agent would on a small project: a plan, a dev server, a log tail,
# a failing test run, a fix, and a summary. It runs a copy of demo/project
# in a temporary folder, so nothing in the repository changes.
#
# Usage: demo/run.sh [--step | --fast] [--keep]
#   --step   wait for Enter before each step
#   --fast   don't pause between steps (the tests use this)
#   --keep   leave the demo's panes and project open at the end
# Run it from a Rex pane. Needs python3 and curl for the dev server step.
# REX_BESIDE_DEMO_DELAY sets the pause between steps in seconds (default 3).

repo=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
rp=$repo/bin/beside
pace=auto keep=''
for arg; do
    case $arg in
        --step) pace=step ;;
        --fast) pace=fast ;;
        --keep) keep=1 ;;
        -h | --help)
            sed -n '7,11s/^# \{0,1\}//p' "$0"; exit 0
            ;;
        *)
            sed -n '7,11s/^# \{0,1\}//p' "$0" >&2; exit 2
            ;;
    esac
done

if [ -t 1 ]; then bold=$(printf '\033[1m') dim=$(printf '\033[2m') off=$(printf '\033[0m'); else bold='' dim='' off=''; fi
n=0
step() {
    n=$((n + 1))
    printf '\n%s%2d. %s%s\n' "$bold" "$n" "$1" "$off"
}
say() { printf '    %s\n' "$*"; }
shown() { printf '    %s$ %s%s\n' "$dim" "$*" "$off"; }
indent() { sed 's/^/      | /'; }
pause() {
    case $pace in
        fast) ;;
        step)
            printf '   %s[Enter]%s ' "$dim" "$off"
            read -r _ </dev/tty
            ;;
        *) sleep "${REX_BESIDE_DEMO_DELAY:-3}" ;;
    esac
}
tick() { # tick TEXT: check off the plan item that starts with TEXT
    sed "s/^- \[ \] $1/- [x] $1/" PLAN.md >PLAN.md.part && mv PLAN.md.part PLAN.md
}

if [ -z "${REX_BLOCK:-}" ]; then
    echo "demo: run this from a Rex pane" >&2
    exit 1
fi
if ! "$rp" doctor >/dev/null 2>&1 && [ -z "${REX_BESIDE_SCRIPT:-}" ]; then
    echo "demo: rex-beside isn't set up; run $rp doctor to see why" >&2
    exit 1
fi

tmp=${TMPDIR:-/tmp}
work=$(mktemp -d "${tmp%/}/rex-beside-demo.XXXXXX") || exit 1
cp -R "$repo/demo/project/." "$work/" && : >"$work/app.log" || exit 1
cd "$work" || exit 1
git init -q && git add -A && git -c user.name=demo -c user.email=demo@example.com commit -qm "Start the demo project"

# An editor pane you already had is yours; the demo never closes it.
had_editor=$("$rp" status editor >/dev/null 2>&1 && echo 1)
editor_block=''
cleanup() {
    [ -n "$keep" ] && return
    for label in live deploy check ticker tests logs devserver markdown viewer review; do "$rp" close "$label" 2>/dev/null; done
    # The editor pane only if the demo started it, not one you had. It shows
    # the demo's own copy of add.sh, removed below, so close it directly.
    [ -n "$had_editor" ] || [ -z "$editor_block" ] || rex block close "$editor_block" >/dev/null 2>&1
    cd / && rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 130' INT TERM

printf '%srex-beside demo%s: watch the panes open beside this one. Focus stays here.\n' "$bold" "$off"
say "Project copy: $work"

step "A plan beside you"
say "Agents keep a plan open where you can see it. Edits show up live."
shown "beside show -p right PLAN.md"
"$rp" show -p right PLAN.md >/dev/null || exit 1
say "Documents go in a full-height column on the right."
pause

step "A dev server"
if command -v python3 >/dev/null 2>&1 && command -v curl >/dev/null 2>&1; then
    port=$(python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')
    shown "beside run devserver -p below -- python3 -m http.server $port --directory public"
    "$rp" run devserver -p below -- python3 -m http.server "$port" --bind 127.0.0.1 --directory public >/dev/null || exit 1
    i=0
    until curl -fs "http://127.0.0.1:$port/" >/dev/null 2>&1; do
        i=$((i + 1))
        [ $i -le 50 ] || {
            say "the server didn't start"; exit 1
        }
        sleep 0.1
    done
    say "Output goes in a row below you. Running it again with the label devserver"
    say "and --force would restart it in this pane."
    tick "Start the dev server"
else
    say "Skipped: needs python3 and curl."
    port=''
fi
pause

step "Watch the app log"
shown "beside run logs -- tail -f app.log"
"$rp" run logs -- tail -f app.log >/dev/null || exit 1
sleep 0.5
for path in / /about /missing; do
    [ -z "$port" ] || curl -s -o /dev/null "http://127.0.0.1:$port$path"
    echo "$(date +%H:%M:%S) INFO  GET $path" >>app.log
    sleep 0.3
done
echo "$(date +%H:%M:%S) ERROR add() returned the wrong total" >>app.log
tick "Watch the app log"
say "Without -p it joins the row below, where the last pane went. Requests reach"
say "the server, and the log tail shows an error."
pause

step "Read a pane"
say "An agent reads a pane's text instead of asking you to copy it:"
shown "rex capture -b logs --trim --unwrap | grep ERROR"
sleep 0.5
rex capture -b logs --trim --unwrap 2>/dev/null | grep ERROR | indent
pause

step "Run the tests and wait for the result"
say "-w waits for the command, hands back what the pane shows and its exit status."
shown "beside run tests -w -- sh test.sh"
out=$("$rp" run tests -w -- sh test.sh)
status=$?
printf '%s\n' "$out" | indent
say "exit status: $status"
tick "Run the tests"
pause

step "Check on everything at once"
say "Panes report their state to Rex's own UI; beside status lists it."
shown "beside status"
"$rp" status | indent
pause

step "Other agents"
say "Agents running in parallel check who else works where, and what a blocked one waits for, before they edit."
shown "beside agents"
"$rp" agents | indent
pause

step "What agents use on their own"
say "Agents use beside without being asked. setup's agent option turns a feature off."
shown "beside doctor --features"
"$rp" doctor --features | indent
pause

step "Hand off a conversation"
say "Codex, Claude Code and Antigravity (agy) can continue each other's captured conversations."
say "Choosing the same agent opens a fork beside you."
shown "beside handoff claude"
say "Use a local brief for a fresh session without Atuin."
shown "beside handoff --brief NEXT.md codex"
say "The demo leaves these handoffs for when you have work to pass on."
pause

step "A shared shell"
say "For a deploy or a production change, you run the commands; the agent"
say "suggests and follows. The shared shell opens on the left, your own shell."
shown "beside cowork"
"$rp" cowork >/dev/null
sleep 1
shown "beside suggest 'ls'"
if "$rp" suggest 'ls' 2>/dev/null; then
    say "ls is typed at its prompt, and nothing runs until you press Enter."
else
    say "Your prompt wasn't recognised, so the agent would say ls in chat; nothing runs until you press Enter."
fi
say "The agent waits with beside next and comments on what happened."
pause
"$rp" close cowork >/dev/null

step "Fix the bug and rerun in the same pane"
say "add.sh subtracted instead of adding. After the fix, the same label replaces the"
say "pane in its place."
# shellcheck disable=SC2016 # editing the literal text $1 - $2
sed 's/\$1 - \$2/$1 + $2/' add.sh >add.sh.part && mv add.sh.part add.sh
shown "beside run tests -w -- sh test.sh"
out=$("$rp" run tests -w -- sh test.sh)
status=$?
printf '%s\n' "$out" | indent
say "exit status: $status"
tick "Fix the failures"
git -c user.name=demo -c user.email=demo@example.com commit -qam "Fix add: sum instead of difference"
pause

step "Work only the agent reads, out of sight"
say "-p hidden runs it in a minimized float: it closes when it succeeds, and comes"
say "into view by itself when it fails."
shown "beside run check -p hidden -w -- sh test.sh"
out=$("$rp" run check -p hidden -w -- sh test.sh)
status=$?
printf '%s\n' "$out" | indent
say "exit status: $status; the hidden pane closed after the success."
pause

step "Bring hidden work into view, and hide it again"
say "beside move shows a hidden pane without restarting its command."
# shellcheck disable=SC2016 # expanded by the ticker's sh
"$rp" run ticker -p hidden -- sh -c 'i=0; while :; do i=$((i + 1)); echo "tick $i"; sleep 1; done' >/dev/null
shown "beside move ticker -p right"
"$rp" move ticker -p right >/dev/null
pause
shown "beside move ticker -p hidden"
"$rp" move ticker -p hidden >/dev/null
say "Still ticking, out of sight again."
"$rp" close ticker
pause

step "A deploy that turns out slow"
say "When an agent can't tell how long a command takes, it waits with a limit."
say "A quick command just returns its output. This one is still running, so"
say "beside exits 75 (still running) and the deploy goes on in its pane."
shown "beside run deploy -w --timeout 1 -p below -- sh deploy.sh"
cat >deploy.sh <<'EOF'
echo "building release"; sleep 0.8
echo "uploading"; sleep 0.8
echo "deployed v2"
EOF
"$rp" run deploy -w --timeout 1 -p below -- sh deploy.sh >/dev/null 2>&1
say "exit status: $?"
say "The agent works on, and collects the result when it is done:"
shown "beside wait deploy"
"$rp" wait deploy 2>&1 | indent
say "Work that succeeded doesn't need its pane any more:"
shown "beside close deploy"
"$rp" close deploy
pause

step "Watch until the change takes effect"
say "A deploy often returns before the change is live. beside watch runs a status"
say "command until a check passes, or a --fail check matches, or time runs out."
shown "beside watch live -p below -w --every 1 --timeout 30 --until 'grep -q v2' -- cat status"
echo "v1" >status
(sleep 2 && echo "v2" >status) &
"$rp" watch live -p below -w --every 1 --timeout 30 --until 'grep -q v2' -- cat status 2>&1 | indent
say "Converged: the agent tells you and closes the watcher."
"$rp" close live
pause

step "Long work as a small progress bar"
say "For any long work (a pipeline, a sync, a rollout, a migration, a backup),"
say "--bar gives the watcher a small pane right below yours, and --progress reads"
say "how far along it is (N/M, N of M or N%) from the status output."
shown "beside watch migrate -w --bar --every 1 --timeout 30 --progress 'grep batch' --until 'grep -q 4/4' -- cat batches"
echo "batch 1/4" >batches
(for n in 2 3 4; do sleep 1 && echo "batch $n/4" >batches; done) &
"$rp" watch migrate -w --bar --every 1 --timeout 30 --progress 'grep batch' --until 'grep -q 4/4' -- cat batches 2>&1 | indent
"$rp" close migrate
pause

step "Open a file for you to edit"
say "When you ask an agent to open a file for you, it opens your editor beside you"
say "at the exact line. Focus moves there; --no-focus keeps this demo running."
shown "beside edit --no-focus add.sh:4"
editor_block=$("$rp" edit --no-focus add.sh:4) || exit 1
say "Opened add.sh at line 4 ($("$rp" status | awk '$2 == "editing" { print $1; exit }'))"
pause

step "View any document"
if "$rp" doctor 2>/dev/null | grep -q '^ok    file viewer:'; then
    say "PDFs, EPUBs, Office files, pictures, web pages and code open in leaf beside you."
    shown "beside view public/index.html"
    "$rp" view public/index.html >/dev/null || exit 1
    say "Opened public/index.html ($("$rp" status viewer | awk '{ print $1; exit }'))"
    pause
    if command -v sqlite3 >/dev/null 2>&1; then
        say "SQLite files open too, so you can see what a migration or a test wrote."
        sqlite3 todo.db "create table todo (id integer primary key, task text, done integer);
            insert into todo (task, done) values ('write add()', 1), ('fix add()', 0);" || exit 1
        shown "beside view todo.db"
        "$rp" view todo.db >/dev/null || exit 1
        say "Opened todo.db ($("$rp" status viewer | awk '{ print $1; exit }'))"
        pause
    fi
    say "A whiteboard (.excalidraw) opens in leaf board, where you and the agent draw;"
    say "a .leaf design opens on leaf's design canvas, which sends your comments to the agent."
    printf '%s\n' '{"type":"excalidraw","version":2,"source":"rex-beside demo","elements":[],"appState":{},"files":{}}' >sketch.excalidraw
    shown "beside view sketch.excalidraw"
    "$rp" view sketch.excalidraw >/dev/null || exit 1
    say "Opened sketch.excalidraw ($("$rp" status viewer | awk '{ print $1; exit }'))"
    pause
    "$rp" close viewer
else
    say "No file viewer found (beside doctor says why); install leaf from leaf.dipxsy.app to try it. Skipping."
fi

step "Review the fix"
if "$rp" doctor 2>/dev/null | grep -q '^ok    review tool:'; then
    say "Before it moves on, an agent can open the change in your review tool beside you."
    say "With -w it waits until you close the review, then reads your comments back."
    shown "beside review --commits HEAD~1..HEAD --no-focus"
    "$rp" review --commits HEAD~1..HEAD --no-focus >/dev/null || exit 1
    say "Opened a review of the fix ($("$rp" status review | awk '{ print $1; exit }'))"
    pause
    "$rp" close review
else
    say "No review tool found (beside doctor says why); install leaf or tuicr to try it. Skipping."
fi
pause

own=$(rex block inspect "$REX_BLOCK" --json 2>/dev/null | sed -n 's/.*"label": *"\([^"]*\)".*/\1/p' | sed -n 1p)
if [ -n "$own" ]; then
    step "Your panes are safe"
    say "rex-beside only replaces panes it opened. This pane is labelled \"$own\":"
    shown "beside run $own -- true"
    "$rp" run "$own" -- true 2>&1 | indent
    pause
fi

step "Pipe a summary into the Markdown pane"
say "Piped Markdown replaces the plan in the same pane."
shown "git log --format='- %s' | beside show"
{
    echo "# Session summary"
    echo
    git log --reverse --format='- %s'
    echo
    echo "Tests: all passing."
} | "$rp" show >/dev/null || exit 1
pause

step "Keys for the palette actions"
say "beside keys prints a block for your Rex config that puts the actions on"
say "ctrl+cmd+b, then a letter; beside keys --install adds it. The demo only prints it."
shown "beside keys"
"$rp" keys | grep '^rex.bind' | indent
pause

step "Close panes by label"
shown "beside close tests"
"$rp" close tests
shown "beside close logs"
"$rp" close logs
say "The rest even out. The dev server and the summary stay open."
pause

echo
if [ -n "$keep" ]; then
    say "Left open. Close them with: beside close --finished"
    say "Project copy: $work"
else
    say "Done. Closing the demo's panes."
fi
