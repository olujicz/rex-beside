#!/bin/sh
# Starts leaf, the Markdown viewer, when rex-beside picked it. Unless the
# user chose a leaf theme (LEAF_THEME, or theme = in leaf's config.toml),
# the theme follows the system's appearance: leaf's built-in arctic in
# light mode, and its default (ocean) in dark mode or when unknown.
#
# Usage: leaf.sh LEAF_PATH [LEAF_ARGS...]
leaf=$1
shift
config=${XDG_CONFIG_HOME:-$HOME/.config}/leaf/config.toml
if [ -z "${LEAF_THEME:-}" ] &&
    ! grep -qE '^[[:space:]]*theme[[:space:]]*=' "$config" 2>/dev/null; then
    case $(uname -s) in
        Darwin)
            [ "$(defaults read -g AppleInterfaceStyle 2>/dev/null)" = Dark ] || LEAF_THEME=arctic
            ;;
        *)
            case $(gsettings get org.gnome.desktop.interface color-scheme 2>/dev/null) in
                *prefer-light* | *default*) LEAF_THEME=arctic ;;
            esac
            ;;
    esac
    [ -z "${LEAF_THEME:-}" ] || export LEAF_THEME
fi
exec "$leaf" "$@"
