#!/bin/bash
# Setup script for a Claude Code cloud environment: paste it into the environment's
# "Setup script" field. It installs the agents, the rules and the
# skills from https://gitlab.com/nicholaskmitchell/claude-agents into the VM's ~/.claude, and
# Google's agy command, which the gemini skill uses.
#
# rev: 5
# The environment runs this script again only when its text changes, or after about a week.
# Change the number above to pick up changes to the repository straight away.

set +e +u   # whatever options bash was started with, this script has to reach "exit 0"

if [[ $(id -u) != 0 && ${CLAUDE_CODE_REMOTE:-} != true ]]; then
    echo "claude-agents: this script is for a cloud environment; nothing changed" >&2
    exit 0
fi

repo=nicholaskmitchell/claude-agents
git_url=${CA_GIT_URL:-https://gitlab.com/$repo.git}
tar_url=${CA_TAR_URL:-https://gitlab.com/$repo/-/archive/main/claude-agents-main.tar.gz}
raw_url=${CA_RAW_URL:-https://gitlab.com/$repo/-/raw/main}
agy_url=${CA_AGY_URL:-https://antigravity.google/cli/install.sh}
cfg=${CLAUDE_CONFIG_DIR:-${HOME:-/root}/.claude}
why=
tmp=$(mktemp -d 2>/dev/null) || tmp=
src=$tmp/src

# Every network command is bounded and nothing may prompt: an environment build that passes five
# minutes is thrown away and its sessions stall. A route is not started after 150 seconds.
get() { ((SECONDS < 150)) && curl -fsSL --connect-timeout 10 --max-time 20 "$@"; }
usable() { [[ $(head -n 1 "$src/cloud/install.sh" 2>/dev/null) == '#!'* ]]; }

# three routes to the same files, because which of them a cloud VM allows is not documented
fetch() {
    local f
    GIT_TERMINAL_PROMPT=0 timeout -k 5 45 git clone -q --depth 1 "$git_url" "$src" </dev/null
    why+=" git=$?"; usable && return
    rm -rf "$src"; mkdir -p "$src"
    get "$tar_url" | tar -xz -C "$src" --strip-components=1 2>/dev/null
    why+=" tarball=${PIPESTATUS[0]}/${PIPESTATUS[1]}"; usable && return
    rm -rf "$src"; mkdir -p "$src"
    get "$raw_url/cloud/files.txt" -o "$tmp/files.txt"; why+=" raw=$?"
    [[ -s $tmp/files.txt ]] || return 1
    while read -r f || [[ -n $f ]]; do
        f=${f%$'\r'}
        [[ -n $f ]] || continue
        # a manifest line is a plain relative path; anything else means this is not the manifest
        [[ $f =~ ^[A-Za-z0-9_][A-Za-z0-9._/-]*$ && $f != *..* ]] || { why+=" raw-manifest=bad"; return 1; }
        mkdir -p "$src/$(dirname "$f")"
        get "$raw_url/$f" -o "$src/$f" || { why+=" raw:$f=$?"; return 1; }
    done < "$tmp/files.txt"
    usable || { why+=" raw-tree=unusable"; return 1; }
}

ok=0
if [[ -z $tmp ]]; then
    why=" no-temporary-directory"
elif fetch; then
    bash "$src/cloud/install.sh" && ok=1 || why+=" install=$?"
fi
if ((!ok)); then
    # the environment caches this result, so leave a note that every session will see
    mkdir -p "$cfg/rules"
    cat > "$cfg/rules/claude-agents-setup-failed.md" <<EOF
The claude-agents setup script failed when this cloud environment was built (exit codes:${why:- not recorded}),
so the Explore, test-runner, implementer and reviewer agents, the delegation rules and the rules for
repositories mirrored from GitLab may be missing here. One of those rules cannot wait: in a repository
that contains .github/workflows/sync-to-gitlab.yml, GitHub is only a mirror, so work on a branch, open
a pull request, and never push to main or merge a pull request on GitHub.
If you are the main agent of the session, tell the user about the failed setup once, in your first
reply, and say that changing the "rev:" line of the environment's setup script makes the environment
run it again. Then carry on with what the user asked. Do not try to repair the setup yourself, and do
not write anything into ~/.claude. If you are a subagent, do not report the failure; the mirror rule
above still applies to you.
EOF
    echo "claude-agents: setup failed (exit codes:${why:- not recorded}); sessions will be told" >&2
fi
# Google's Antigravity CLI (agy). Signing in is done later, by hand, in each session. A failure here
# is reported and never stops the session.
if [[ -n $tmp && ! -x ${HOME:-/root}/.local/bin/agy ]]; then
    get "$agy_url" -o "$tmp/agy.sh" && timeout -k 5 60 bash "$tmp/agy.sh" </dev/null >/dev/null ||
        echo "claude-agents: agy was not installed" >&2
fi
[[ -n $tmp ]] && rm -rf "$tmp"
exit 0
