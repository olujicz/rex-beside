#!/bin/sh
# beside outside Rex: a command runs in the current terminal; everything
# else says it needs Rex. Needs no Rex.
set -u
. "$(dirname "$0")/lib.sh"
trap 'rm -rf "$RP_TMP"' EXIT
mkdir -p "$RP_TMP"
cd "$RP_TMP" || rp_fail "cd"
out() { env -u REX_BLOCK "$RP_REPO/bin/beside" "$@"; }

# A command runs here and keeps its exit status, with or without -w.
[ "$(out run x -- echo hi)" = hi ] || rp_fail "command did not run here"
out run -w x -- sh -c 'exit 4'
[ $? -eq 4 ] || rp_fail "-w lost the exit status"

# Everything else needs Rex.
needs_rex() { # needs_rex ARGS...: beside ARGS fails with the one message
    err=$(out "$@" 2>&1 </dev/null)
    [ $? -eq 1 ] || rp_fail "beside $* outside Rex did not exit 1"
    [ "$err" = "beside: not in a Rex pane" ] || rp_fail "beside $* outside Rex said: $err"
}
needs_rex wait x
needs_rex run -w --timeout 08m x -- true
needs_rex watch w --every 1 -- true
needs_rex show notes.md
needs_rex edit a.txt:3
needs_rex review
needs_rex review --comments
needs_rex status
needs_rex close x
needs_rex agents
needs_rex doctor --features
[ ! -e notes.md ] || rp_fail "Markdown outside Rex created the file"

# Usage errors still come first.
for bad in '--every 0' '--timeout 0' '--every 0s'; do
    # shellcheck disable=SC2086 # an option and its value
    out watch w $bad -- true >/dev/null 2>&1
    [ $? -eq 2 ] || rp_fail "--watch $bad was accepted"
done
out run --timeout 5 x -- true >/dev/null 2>&1
[ $? -eq 2 ] || rp_fail "--timeout without -w was accepted"
out show --force notes.md >/dev/null 2>&1
[ $? -eq 2 ] || rp_fail "--force with Markdown was accepted"
out version | grep -q '^rex-beside ' || rp_fail "--version outside Rex"
# agents --peek takes exactly one target.
for bad in '--peek' '--peek 1 2' 'x' '--peek 1 x'; do
    # shellcheck disable=SC2086 # options and their values
    out agents $bad >/dev/null 2>&1
    [ $? -eq 2 ] || rp_fail "agents $bad was accepted"
done
needs_rex agents --peek 1

# A command name before -- is that command, not a label: only run and watch
# run a command, and they need a label before --.
for cmd in suggest show 'show f.md' wait status close next resume run 'run -k' 'watch -w'; do
    # shellcheck disable=SC2086 # a command and its options
    got=$(out $cmd -- echo ran 2>/dev/null)
    [ $? -eq 2 ] || rp_fail "beside $cmd -- echo ran did not exit 2"
    [ -z "$got" ] || rp_fail "beside $cmd -- echo ran ran the command"
done
# For suggest, -- ends the options: the next word is the text.
needs_rex suggest -- 'echo ran'
needs_rex suggest -- --
[ "$(out run x -- echo ran)" = ran ] || rp_fail "beside run x -- CMD did not run"
[ "$(out run x -- echo ran)" = ran ] || rp_fail "beside LABEL -- CMD did not run"

# Each command's help is its own section of libexec/help.txt: one help
# never runs into the next, and a name that is no section is no command.
[ "$(out help status | sed -n '$p')" = "doing or how it ended, after [hidden] for a pane in a minimized float." ] ||
    rp_fail "help status: $(out help status)"
[ "$(out help version)" = "Usage: beside version" ] || rp_fail "help version: $(out help version)"
[ "$(out help beside)" = "$(out help)" ] || rp_fail "help beside is not the list of commands"
for bad in '[run]' ''; do
    err=$(out help "$bad" 2>&1)
    [ $? -eq 2 ] || rp_fail "help '$bad' did not exit 2"
    [ "$err" = "beside: no command $bad; run beside help" ] || rp_fail "help '$bad': $err"
done

# beside finds libexec/ through links to it, as install.sh makes; a copy
# of the script alone says what is missing.
mkdir -p links copy
ln -s "$RP_REPO/bin/beside" links/b1
ln -s b1 links/beside
[ "$(env -u REX_BLOCK links/beside help run)" = "$(out help run)" ] || rp_fail "help through a link"
cp "$RP_REPO/bin/beside" copy/beside
err=$(env -u REX_BLOCK sh copy/beside help 2>&1)
[ $? -eq 1 ] || rp_fail "a copy without libexec/ did not exit 1"
case $err in "beside: can't find libexec/"*) ;; *) rp_fail "a copy without libexec/: $err" ;; esac
exit 0
