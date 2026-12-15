#!/bin/sh
# Installs rex-beside from this checkout by symlinking its files. It never
# edits your Rex init.lua (only --uninstall takes out the block beside keys
# --install added); it prints the line to add. With --skills it adds
# the hooks to Claude Code's settings.json, Codex's hooks.json and
# Antigravity's ~/.gemini/config/hooks.json (needs jq).
#
# Usage: install.sh [--prefix DIR] [--config-dir DIR] [--bin-only] [--skills] [--uninstall]
#   --prefix DIR      where the beside command goes (default ~/.local/bin)
#   --config-dir DIR  where the rex-beside module goes (default: the folder of your init.lua)
#   --bin-only        link only the command (for Amber's build step)
#   --skills          also link the agent skill into ~/.claude/skills,
#                     ~/.agents/skills (Codex) and ~/.gemini/config/skills
#                     (Antigravity), for the agents you have, and add the
#                     hooks to ~/.claude/settings.json, ~/.codex/hooks.json
#                     and ~/.gemini/config/hooks.json (session start only)
#   --uninstall       remove the links this checkout made, the skill's and
#                     the hooks too
set -u

repo=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
prefix=$HOME/.local/bin
config_file=${REX_CONFIG:-${XDG_CONFIG_HOME:-$HOME/.config}/rex/init.lua}
config_dir=$(dirname "$config_file")
bin_only='' skills='' uninstall=''
tab=$(printf '\t')

usage() { sed -n '8,18s/^# \{0,1\}//p' "$0"; }
while [ $# -gt 0 ]; do
    case $1 in
        --prefix)
            [ $# -ge 2 ] || {
                usage >&2; exit 2
            }
            prefix=$2; shift 2
            ;;
        --config-dir)
            [ $# -ge 2 ] || {
                usage >&2; exit 2
            }
            config_dir=$2
            config_file=$2/init.lua; shift 2
            ;;
        --bin-only)
            bin_only=1; shift
            ;;
        --skills)
            skills=1; shift
            ;;
        --uninstall)
            uninstall=1; shift
            ;;
        -h | --help)
            usage; exit 0
            ;;
        *)
            usage >&2; exit 2
            ;;
    esac
done

# The skill folders of the agents installed here, one per line.
skill_dirs() {
    claude=${CLAUDE_CONFIG_DIR:-$HOME/.claude}
    [ -d "$claude" ] && echo "$claude/skills"
    { [ -d "${CODEX_HOME:-$HOME/.codex}" ] || [ -d "$HOME/.agents" ]; } && echo "$HOME/.agents/skills"
    [ -d "$HOME/.gemini/config" ] && echo "$HOME/.gemini/config/skills"
    return 0
}

# SOURCE<TAB>TARGET pairs, one per line (paths may contain spaces).
links() {
    printf '%s\t%s\n' "$repo/bin/beside" "$prefix/beside"
    [ -n "$bin_only" ] || printf '%s\t%s\n' "$repo/lua/rex-beside" "$config_dir/rex-beside"
    if [ -n "$skills" ]; then
        skill_dirs | while IFS= read -r d; do
            printf '%s\t%s\n' "$repo/skills/rex-beside" "$d/rex-beside"
        done
    fi
    return 0
}

# The hooks: session-start.sh, turn-start.sh and, for Claude Code only,
# wake.sh (hook_list), for Claude Code in its settings.json, for Codex in
# its hooks.json (both take the same format). The first one also for
# Antigravity in ~/.gemini/config/hooks.json (named top-level hook with a
# flat SessionStart list, invoked with --agy). A linked skill doesn't get
# the plugins' hook files, so --skills adds the hooks itself. jq rewrites a
# file in place (through a link, keeping its mode), and only when it holds
# a JSON object.
claude_dir=${CLAUDE_CONFIG_DIR:-$HOME/.claude}
codex_dir=${CODEX_HOME:-$HOME/.codex}
agy_dir=$HOME/.gemini/config
session_hook=$repo/hooks/session-start.sh
hook=$session_hook event=SessionStart

# EVENT SCRIPT NAME JSON lines for a settings file: JSON is merged into the
# hook's entry. Only Claude Code (hook_list claude) can be woken.
hook_list() {
    echo 'SessionStart session-start.sh session-start {"timeout":10}'
    echo 'UserPromptSubmit turn-start.sh turn-start {"timeout":10}'
    [ "$1" = claude ] || return 0
    echo 'Stop wake.sh wake {"async":true,"asyncRewake":true,"timeout":86400}'
    echo 'StopFailure wake.sh wake-on-failure {"async":true,"asyncRewake":true,"timeout":86400}'
}
# A hook entry is ours when its command is this checkout's hook, quoted or not.
# shellcheck disable=SC2016 # $hook is jq's --arg, not the shell's
hook_jq='def ours: ((.command? // "") | tostring | ltrimstr("\"") | rtrimstr("\"")) == $hook;
def agy_ours: ((.command? // "") | tostring) as $c | ($c == $hook) or ($c == ("\"" + $hook + "\"")) or ($c == ($hook + " --agy")) or ($c == ("\"" + $hook + "\" --agy"));'

hook_count() { # hook_count FILE
    jq --arg hook "$hook" --arg event "$event" "$hook_jq"' [.hooks[$event][]?.hooks[]? | select(ours)] | length' "$1"
}

agy_hook_count() { # agy_hook_count FILE
    jq --arg hook "$hook" "$hook_jq"' [to_entries[] | select((.value | type) == "object") | .value.SessionStart[]? | select(agy_ours)] | length' "$1"
}

# link_target FILE: the file FILE leads to through links (FILE itself
# when it is none), so a link such as a dotfile manager's stays a link.
# Fails for a loop.
link_target() {
    lt_file=$1 lt_n=0
    while [ -L "$lt_file" ]; do
        # A link loop fails instead of going round for ever.
        lt_n=$((lt_n + 1))
        [ "$lt_n" -le 40 ] || return 1
        lt_to=$(readlink "$lt_file") || return 1
        case $lt_to in
            /*) lt_file=$lt_to ;;
            *) lt_file=$(dirname -- "$lt_file")/$lt_to ;;
        esac
    done
    printf '%s\n' "$lt_file"
}

# settings_edit FILE FILTER [JSON]: applies the jq FILTER, which may use
# $event and JSON as $extra, to FILE: into a copy next to the file FILE
# leads to, with its mode, renamed over it only when jq succeeded, so FILE
# is never left half written.
settings_edit() {
    if ! se_dst=$(link_target "$1") || ! se_tmp=$(mktemp "$se_dst.XXXXXX"); then
        return 1
    fi
    if cp -p "$se_dst" "$se_tmp" &&
        jq --arg hook "$hook" --arg event "$event" --argjson extra "${3:-null}" "$hook_jq $2" "$1" >"$se_tmp" && mv -f "$se_tmp" "$se_dst"; then
        return 0
    fi
    rm -f "$se_tmp"
    return 1
}

settings_ok() { jq -e 'type == "object"' "$1" >/dev/null 2>&1; }

add_hooks() { # add_hooks claude|codex FILE
    if ! command -v jq >/dev/null 2>&1; then
        echo "Note: jq not found, so the hooks weren't added to $2; see docs/agents.md."
        return 0
    fi
    if [ ! -e "$2" ] && ! printf '{}\n' >"$2"; then
        echo "install.sh: couldn't create $2" >&2
        return 1
    fi
    if ! settings_ok "$2"; then
        echo "install.sh: $2 isn't valid JSON, so the hooks weren't added; add them by hand (see docs/agents.md)" >&2
        return 1
    fi
    ah_status=0
    while read -r event ah_script ah_name ah_extra; do
        hook=$repo/hooks/$ah_script
        [ "$(hook_count "$2")" = 0 ] || continue
        # shellcheck disable=SC2016 # $hook and the others are jq's, not the shell's
        if settings_edit "$2" '.hooks[$event] = ((.hooks[$event] // []) + [{hooks: [{type: "command", command: ("\"" + $hook + "\"")} + $extra]}])' "$ah_extra"; then
            echo "added the $ah_name hook to $2"
        else
            echo "install.sh: couldn't add the $ah_name hook to $2" >&2
            ah_status=1
        fi
    done <<EOF
$(hook_list "$1")
EOF
    hook=$session_hook event=SessionStart
    return $ah_status
}

remove_hooks() { # remove_hooks FILE
    command -v jq >/dev/null 2>&1 || return 0
    [ -f "$1" ] && settings_ok "$1" || return 0
    while read -r event rh_script rh_name rh_extra; do
        hook=$repo/hooks/$rh_script
        [ "$(hook_count "$1")" != 0 ] || continue
        # shellcheck disable=SC2016 # $event is jq's --arg, not the shell's
        settings_edit "$1" '.hooks[$event] |= (map(.hooks |= map(select(ours | not))) | map(select((.hooks | length) > 0)))
            | if .hooks[$event] == [] then del(.hooks[$event]) else . end' "$rh_extra" &&
            echo "removed the $rh_name hook from $1"
    done <<EOF
$(hook_list claude)
EOF
    hook=$session_hook event=SessionStart
}

add_agy_hook() { # add_agy_hook FILE
    if ! command -v jq >/dev/null 2>&1; then
        echo "Note: jq not found, so the session-start hook wasn't added to $1; see docs/agents.md."
        return 0
    fi
    if [ ! -e "$1" ] && ! printf '{}\n' >"$1"; then
        echo "install.sh: couldn't create $1" >&2
        return 1
    fi
    if ! settings_ok "$1"; then
        echo "install.sh: $1 isn't valid JSON, so the session-start hook wasn't added; add it by hand (see docs/agents.md)" >&2
        return 1
    fi
    [ "$(agy_hook_count "$1")" = 0 ] || return 0
    # shellcheck disable=SC2016 # $hook is jq's --arg, not the shell's
    if ! settings_edit "$1" '.["rex-beside"].SessionStart = ((.["rex-beside"].SessionStart // []) + [{type: "command", command: ("\"" + $hook + "\" --agy"), timeout: 10}])'; then
        echo "install.sh: couldn't add the session-start hook to $1" >&2
        return 1
    fi
    echo "added the session-start hook to $1"
}

remove_agy_hook() { # remove_agy_hook FILE
    command -v jq >/dev/null 2>&1 || return 0
    [ -f "$1" ] && settings_ok "$1" || return 0
    [ "$(agy_hook_count "$1")" != 0 ] || return 0
    settings_edit "$1" 'with_entries(
        if (.value | type) == "object" and (.value.SessionStart? | type) == "array" then
            .value.SessionStart |= map(select(agy_ours | not))
            | if .value.SessionStart == [] then del(.value.SessionStart) else . end
        else . end
    ) | if .["rex-beside"] == {} then del(.["rex-beside"]) else . end' &&
        echo "removed the session-start hook from $1"
}

ours() { [ -L "$1" ] && case $(readlink "$1") in "$repo"/*) true ;; *) false ;; esac; }

if [ -n "$uninstall" ]; then
    bin_only='' skills=1
    links | while IFS="$tab" read -r src dst; do
        if ours "$dst"; then rm "$dst" && echo "removed $dst"; fi
    done
    remove_hooks "$claude_dir/settings.json"
    remove_hooks "$codex_dir/hooks.json"
    remove_agy_hook "$agy_dir/hooks.json"
    # Without the module, Rex can't load a config that still requires it.
    if grep -qF -- '-- >>> rex-beside keys >>>' "$config_file" 2>/dev/null; then
        REX_CONFIG=$config_file sh "$repo/bin/beside" keys --uninstall ||
            echo "Note: remove the rex-beside keys block from $config_file by hand."
    fi
    if grep -qF 'require("rex-beside")' "$config_file" 2>/dev/null; then
        echo "Remove require(\"rex-beside\").setup{} from $config_file, or Rex can't load it."
    fi
    exit 0
fi

# Refuse before changing anything.
blocked=$(links | while IFS="$tab" read -r src dst; do
    if { [ -e "$dst" ] || [ -L "$dst" ]; } && ! ours "$dst"; then
        echo "install.sh: $dst already exists and is not a link to this checkout; move it away first"
    fi
done)
if [ -n "$blocked" ]; then
    printf '%s\n' "$blocked" >&2
    exit 1
fi

# A here-document, not a pipe, so a failed link sets the exit status.
status=0
while IFS="$tab" read -r src dst; do
    if mkdir -p "$(dirname "$dst")" && ln -sfn "$src" "$dst"; then
        echo "linked $dst"
    else
        echo "install.sh: couldn't link $dst" >&2
        status=1
    fi
done <<EOF
$(links)
EOF

if [ -n "$skills" ] && [ -d "$claude_dir" ]; then
    add_hooks claude "$claude_dir/settings.json" || status=1
fi
if [ -n "$skills" ] && [ -d "$codex_dir" ]; then
    add_hooks codex "$codex_dir/hooks.json" || status=1
fi
if [ -n "$skills" ] && [ -d "$agy_dir" ]; then
    add_agy_hook "$agy_dir/hooks.json" || status=1
fi
if [ -n "$skills" ] && [ -z "$(skill_dirs)" ]; then
    echo "Note: found neither ~/.claude, ~/.codex nor ~/.gemini/config, so the agent skill wasn't linked."
fi
if [ -z "$bin_only" ]; then
    echo "Add this line to $config_file: require(\"rex-beside\").setup{}"
fi
case ":$PATH:" in
    *":$prefix:"*) ;;
    *) echo "Note: $prefix is not on your PATH." ;;
esac
exit $status
