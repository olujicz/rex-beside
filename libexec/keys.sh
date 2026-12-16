#!/bin/sh
# Sourced by bin/beside: beside keys, which prints the block of rex.bind
# lines for beside's actions or adds it to or removes it from the Rex
# config. Needs no Rex pane. beside doctor uses keys_state and keys_install.

# The block beside keys --install adds to the Rex config, marked like
# leaf's own, so --uninstall removes exactly it.
keys_begin='-- >>> rex-beside keys >>>'
keys_end='-- <<< rex-beside keys <<<'

keys_config() { printf '%s\n' "${REX_CONFIG:-${XDG_CONFIG_HOME:-$HOME/.config}/rex/init.lua}"; }

keys_block() {
    printf '%s\n' "$keys_begin" \
        "-- Added by beside keys --install; --uninstall removes it. Change keys here." \
        'rex.bind("ctrl+cmd+b>r", "beside_review")' \
        'rex.bind("ctrl+cmd+b>m", "beside_markdown")' \
        'rex.bind("ctrl+cmd+b>v", "beside_view")' \
        'rex.bind("ctrl+cmd+b>e", "beside_edit")' \
        'rex.bind("ctrl+cmd+b>s", "beside_status")' \
        'rex.bind("ctrl+cmd+b>c", "beside_close")' \
        'rex.bind("ctrl+cmd+b>a", "beside_agents")' \
        'rex.bind("ctrl+cmd+b>w", "beside_cowork")' \
        'rex.bind("ctrl+cmd+b>h", "beside_handoff")' \
        'rex.bind("ctrl+cmd+b>u", "beside_resume")' \
        "$keys_end"
}

# keys_state FILE: none, block, or broken (markers missing, repeated or out
# of order). Lines may end in CRLF. Fails when FILE can't be read.
keys_state() {
    [ -e "$1" ] || {
        echo none; return 0
    }
    awk -v b="$keys_begin" -v e="$keys_end" '
        { sub(/\r$/, "") }
        $0 == b { nb++; if (!lb) lb = NR }
        $0 == e { ne++; if (!le) le = NR }
        END {
            if (!nb && !ne) print "none"
            else if (nb == 1 && ne == 1 && lb < le) print "block"
            else print "broken"
        }' "$1"
}

keys_reload() {
    if rex config reload >/dev/null; then echo "reloaded Rex's config"; else return 1; fi
}

# keys_reload_after_edit: reloads after the keys block changed. The edit
# took place either way, so a reload that fails (Rex isn't running, or
# the config can't load) is a note, not a failure.
keys_reload_after_edit() {
    keys_reload 2>/dev/null || echo "Rex's config wasn't reloaded; run: rex config reload"
}

# keys_edit CONFIG PRODUCER: writes PRODUCER's whole output to a temporary
# file next to the file CONFIG leads to, with its mode, then, only if it
# succeeded, renames it over that file, so CONFIG is never left half
# written (as install.sh's settings_edit does).
keys_edit() {
    if ! ke_dst=$(link_target "$1") || ! ke_tmp=$(mktemp "$ke_dst.XXXXXX"); then
        echo "beside: couldn't write $1" >&2
        return 1
    fi
    if { [ ! -e "$ke_dst" ] || cp -p "$ke_dst" "$ke_tmp"; } &&
        "$2" "$1" >"$ke_tmp" && mv -f "$ke_tmp" "$ke_dst"; then
        return 0
    fi
    rm -f "$ke_tmp"
    echo "beside: couldn't write $1" >&2
    return 1
}

keys_appended() { # CONFIG with a blank line and the block after it
    if [ -s "$1" ]; then
        cat "$1" || return 1
        [ -z "$(tail -c 1 "$1")" ] || echo
        echo
    fi
    keys_block
}

keys_removed() { # CONFIG without the block and the blank line before it
    awk -v b="$keys_begin" -v e="$keys_end" '
        { l = $0; sub(/\r$/, "", l) }
        skip { if (l == e) skip = 0; next }
        l == b { hold = 0; skip = 1; next }
        { if (hold) print held; hold = 0 }
        l == "" { hold = 1; held = $0; next }
        { print }
        END { if (hold) print held }' "$1"
}

keys_install() {
    ki_cfg=$(keys_config)
    ki_state=$(keys_state "$ki_cfg") || return 1
    case $ki_state in
        block)
            echo "the rex-beside keys are already in $ki_cfg"; return 0
            ;;
        broken)
            echo "beside: $ki_cfg has a broken rex-beside keys block; mend its markers by hand" >&2
            return 1
            ;;
    esac
    # Lua refuses code after the return that ends a file. That return may
    # span lines (return { ... }), so an unindented one anywhere counts too:
    # one in a function is indented.
    if [ -s "$ki_cfg" ] && awk '
        /^return([^A-Za-z0-9_]|$)/ { found = 1 }
        NF { last = $0 }
        END { exit !(found || last ~ /^[ \t]*return([^A-Za-z0-9_]|$)/) }' "$ki_cfg"; then
        echo "beside: $ki_cfg ends with return; paste this before that return:" >&2
        keys_block >&2
        return 1
    fi
    mkdir -p "$(dirname -- "$ki_cfg")" && keys_edit "$ki_cfg" keys_appended || return 1
    echo "added the rex-beside keys to $ki_cfg"
    keys_reload_after_edit
}

keys_uninstall() {
    ku_cfg=$(keys_config)
    ku_state=$(keys_state "$ku_cfg") || return 1
    case $ku_state in
        none)
            echo "no rex-beside keys in $ku_cfg"; return 0
            ;;
        broken)
            echo "beside: $ku_cfg has a broken rex-beside keys block; mend its markers by hand" >&2
            return 1
            ;;
    esac
    keys_edit "$ku_cfg" keys_removed || return 1
    echo "removed the rex-beside keys from $ku_cfg"
    keys_reload_after_edit
}

# keys_main ARGS...: beside keys [--install | --uninstall].
keys_main() {
    case $#:${1:-} in
        0:)
            echo "Add this to $(keys_config), or run beside keys --install:"
            keys_block
            ;;
        1:--install) keys_install ;;
        1:--uninstall) keys_uninstall ;;
        *)
            help_for keys >&2; exit 2
            ;;
    esac
}
