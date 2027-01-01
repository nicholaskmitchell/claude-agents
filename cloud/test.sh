#!/usr/bin/env bash
# Offline tests for cloud/install.sh, cloud/setup-script.sh, cloud/files.txt, bin/check-setup and
# skills/gemini/gemini.sh.
# Everything happens in a temporary directory; the real ~/.claude is never touched.
#
#   cloud/test.sh
#
# Prints one line per case and a summary; exits 1 if any case failed.
set -u

ROOT=$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." && pwd -P)
T=$(mktemp -d) || exit 1
trap 'rm -rf "$T"' EXIT
# the user's own git configuration (signing, templates) must not reach the fixtures
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1

agent_files=("$ROOT"/agents/*.md)
N=${#agent_files[@]}
nowhere_path=$T/nowhere
nowhere_url=file://$T/nowhere

# run a command with the cloud variables removed; later NAME=value arguments set them again
clean() { env -u CLAUDE_CONFIG_DIR -u CLAUDE_CODE_REMOTE -u CLAUDE_CODE_SESSION_ID "$@"; }
# output (both streams) and exit status of a command, in $out and $rc
run() { out=$("$@" 2>&1); rc=$?; }
# standard error alone, in $err and also in $out
run_err() { err=$("$@" 2>&1 >/dev/null); rc=$?; out=$err; }

# assertions: the first one that fails in a case is the one reported
msg=
fail() { [[ -n $msg ]] || msg=$1; }
expect_rc() { [[ $rc == "$1" ]] || fail "exit status $rc, expected $1; output: ${out:0:300}"; }
expect_nonzero() { [[ $rc != 0 ]] || fail "exit status 0, expected non-zero; output: ${out:0:300}"; }
expect_file() { [[ -e $1 ]] || fail "$1 does not exist"; }
expect_absent() { [[ ! -e $1 && ! -L $1 ]] || fail "$1 exists"; }
expect_nonempty() { [[ -s $1 ]] || fail "$1 is missing or empty"; }
expect_contains() { [[ $1 == *"$2"* ]] || fail "missing \"$2\" in: ${1:0:300}"; }
expect_lacks() { [[ $1 != *"$2"* ]] || fail "unexpected \"$2\" in: ${1:0:300}"; }
expect_matches() { grep -Eq -- "$2" <<< "$1" || fail "no line matches \"$2\" in: ${1:0:300}"; }
expect_equal() { [[ $1 == "$2" ]] || fail "$3: got \"$1\", expected \"$2\""; }
expect_same_file() { cmp -s "$1" "$2" || fail "$1 differs from $2"; }

# the agents folder holds exactly the repository's agent files, byte for byte
expect_agents() {
    local want got f
    want=$(printf '%s\n' "${agent_files[@]##*/}" | sort)
    got=$(ls -A "$1" 2>/dev/null | sort)
    expect_equal "$got" "$want" "files in $1"
    for f in "${agent_files[@]}"; do expect_same_file "$f" "$1/${f##*/}"; done
}

# a git repository in $1 made from what is already there
make_repo() {
    git -C "$1" init -q -b main &&
        git -C "$1" add -A &&
        git -C "$1" -c user.name=test -c user.email=test@example.invalid commit -q -m fixture
}

# fixtures
mkdir -p "$T/repo" "$T/broken"
cp -r "$ROOT/agents" "$ROOT/skills" "$ROOT/bin" "$ROOT/cloud" "$ROOT/delegation.md" "$ROOT/mirror.md" "$ROOT/disclosure.md" "$ROOT/build-less.md" "$ROOT/skills.md" "$T/repo/"
make_repo "$T/repo"
git -C "$T/repo" archive --format=tar.gz --prefix=claude-agents-main/ -o "$T/repo.tar.gz" HEAD
echo broken > "$T/broken/README.md"
make_repo "$T/broken"

# a stand-in for agy's installer, so that no case reaches Google
printf '%s\n' 'mkdir -p "$HOME/.local/bin"' 'echo run >> "$HOME/.local/agy-log"' \
    'printf "#!/bin/sh\n" > "$HOME/.local/bin/agy"; chmod +x "$HOME/.local/bin/agy"' > "$T/agy-install.sh"

# copies of the repository's files with one change each; a proxy's error page stands in for a file
PAGE='<!DOCTYPE html><html><body>blocked</body></html>'
copy_tree() {
    mkdir -p "$1"
    cp -r "$T/repo/agents" "$T/repo/skills" "$T/repo/bin" "$T/repo/cloud" "$T/repo/delegation.md" "$T/repo/mirror.md" "$T/repo/disclosure.md" \
        "$T/repo/build-less.md" "$T/repo/skills.md" "$1/"
}
copy_tree "$T/bad-agent"; echo "$PAGE" > "$T/bad-agent/agents/reviewer.md"
copy_tree "$T/bad-rules"; echo "$PAGE" > "$T/bad-rules/delegation.md"
copy_tree "$T/bad-mirror"; echo "$PAGE" > "$T/bad-mirror/mirror.md"
copy_tree "$T/no-mirror"; rm "$T/no-mirror/mirror.md"
copy_tree "$T/bad-skill"; echo "$PAGE" > "$T/bad-skill/skills/gemini/gemini.sh"
copy_tree "$T/bad-settings"; echo "$PAGE" > "$T/bad-settings/cloud/settings.json"
copy_tree "$T/nonl"; printf '%s' "$(cat "$T/repo/cloud/files.txt")" > "$T/nonl/cloud/files.txt"
copy_tree "$T/evil"; echo 'agents/../escaped.txt' >> "$T/evil/cloud/files.txt"
echo bait > "$T/evil/escaped.txt"
# a jq that always fails
mkdir -p "$T/shim"
printf '%s\n' '#!/bin/sh' 'exit 127' > "$T/shim/jq"
chmod +x "$T/shim/jq"

# A claude that logs its configuration directory and arguments next to that directory, as the real
# one would be given them, so that no case reaches GitHub. Every case below gets the good one unless
# it names another.
mkdir -p "$T/claude-ok" "$T/claude-bad" "$T/nopath"
printf '%s\n' '#!/bin/sh' 'echo "$CLAUDE_CONFIG_DIR: $*" >> "$CLAUDE_CONFIG_DIR.claude-log"' > "$T/claude-ok/claude"
printf '%s\n' '#!/bin/sh' 'exit 1' > "$T/claude-bad/claude"
chmod +x "$T/claude-ok/claude" "$T/claude-bad/claude"
export PATH="$T/claude-ok:$PATH"
# a PATH with what install.sh needs and no claude
# (the system directories first: a wrapper earlier on the PATH may not work under another name)
for tool in bash cat cp cut date dirname getent git grep head id jq mkdir readlink rm tee tr; do
    for dir in /usr/bin /bin; do [[ -x $dir/$tool ]] && { ln -s "$dir/$tool" "$T/nopath/$tool"; break; }; done
    [[ -e $T/nopath/$tool ]] || ln -s "$(command -v "$tool")" "$T/nopath/$tool"
done

# A. cloud/install.sh

c_A1() {
    run clean HOME="$T/a1h" bash "$ROOT/cloud/install.sh" --home "$T/a1"
    expect_rc 0
    expect_agents "$T/a1/agents"
    expect_same_file "$ROOT/delegation.md" "$T/a1/rules/delegation.md"
    expect_same_file "$ROOT/mirror.md" "$T/a1/rules/mirror.md"
    expect_same_file "$ROOT/disclosure.md" "$T/a1/rules/disclosure.md"
    expect_same_file "$ROOT/build-less.md" "$T/a1/rules/build-less.md"
    expect_same_file "$ROOT/skills.md" "$T/a1/rules/skills.md"
    run diff -r "$ROOT/skills" "$T/a1/skills"
    expect_rc 0
    expect_equal "$(ls -A "$T/a1/rules" 2>&1)" "$(printf '%s\n' build-less.md delegation.md disclosure.md mirror.md skills.md)" "files in $T/a1/rules"
    expect_equal "$(jq -S . "$T/a1/settings.json" 2>&1)" "$(jq -S . "$ROOT/cloud/settings.json")" "settings.json"
    local status
    status=$(cat "$T/a1/claude-agents.status" 2>&1)
    [[ $status != *$'\n'* ]] || fail "status file has more than one line"
    [[ $status == "ok commit="* ]] || fail "status line does not start with \"ok commit=\": $status"
    expect_contains "$status" " agents=$N "
    expect_contains "$status" " cloudflare=ok "
}

c_A2() {
    mkdir -p "$T/a2"
    echo '{"theme":"dark","modelSettings":{"claude-opus-5-5":{"effortLevel":"high"}}}' > "$T/a2/settings.json"
    run clean HOME="$T/a2h" bash "$ROOT/cloud/install.sh" --home "$T/a2"
    expect_rc 0
    expect_equal "$(jq -r .theme "$T/a2/settings.json" 2>&1)" dark ".theme"
    expect_equal "$(jq -r '.modelSettings["claude-opus-5-5"].effortLevel' "$T/a2/settings.json" 2>&1)" high "opus effort"
    expect_equal "$(jq -r '.modelSettings["claude-sonnet-5-5"].effortLevel' "$T/a2/settings.json" 2>&1)" xhigh "sonnet effort"
    expect_equal "$(jq -r '.modelSettings["claude-sonnet-5-6"].effortLevel' "$T/a2/settings.json" 2>&1)" xhigh "sonnet 5.6 effort"
}

c_A3() {
    mkdir -p "$T/a3"
    printf 'not json' > "$T/a3/settings.json"
    run clean HOME="$T/a3h" bash "$ROOT/cloud/install.sh" --home "$T/a3"
    expect_rc 0
    expect_equal "$(cat "$T/a3/settings.json")" "not json" "settings.json"
    expect_contains "$(cat "$T/a3/claude-agents.status" 2>&1)" "settings.json left alone"
    expect_file "$T/a3/agents/Explore.md"
}

c_A4() {
    local first
    run clean HOME="$T/a4h" bash "$ROOT/cloud/install.sh" --home "$T/a4"
    expect_rc 0
    first=$(jq -S . "$T/a4/settings.json" 2>&1)
    run clean HOME="$T/a4h" bash "$ROOT/cloud/install.sh" --home "$T/a4"
    expect_rc 0
    expect_equal "$(jq -S . "$T/a4/settings.json" 2>&1)" "$first" "settings.json after the second run"
    expect_agents "$T/a4/agents"
}

c_A5() {
    mkdir -p "$T/a5/rules"
    echo stale > "$T/a5/rules/claude-agents-setup-failed.md"
    run clean HOME="$T/a5h" bash "$ROOT/cloud/install.sh" --home "$T/a5"
    expect_rc 0
    expect_absent "$T/a5/rules/claude-agents-setup-failed.md"
}

c_A6() {
    mkdir -p "$T/a6" "$T/a6-target"
    ln -s "$T/a6-target" "$T/a6/agents"
    run clean HOME="$T/a6h" bash "$ROOT/cloud/install.sh" --home "$T/a6"
    expect_nonzero
    [[ -z $(ls -A "$T/a6-target") ]] || fail "$T/a6-target is not empty"
    expect_absent "$T/a6/rules"
    expect_absent "$T/a6/claude-agents.status"
}

c_A7() {
    [[ $(id -u) != 0 ]] || return 77
    run clean HOME="$T/a7" bash "$ROOT/cloud/install.sh"
    expect_nonzero
    expect_absent "$T/a7/.claude"
}

c_A8() {
    run clean HOME="$T/a8" CLAUDE_CODE_REMOTE=true bash "$ROOT/cloud/install.sh"
    expect_rc 0
    expect_file "$T/a8/.claude/agents/Explore.md"
}

c_A9() {
    run clean HOME="$T/a9" CLAUDE_CODE_REMOTE=true CLAUDE_CONFIG_DIR="$T/a9cfg" bash "$ROOT/cloud/install.sh"
    expect_rc 0
    expect_file "$T/a9cfg/rules/delegation.md"
    expect_file "$T/a9cfg/rules/mirror.md"
    expect_absent "$T/a9/.claude"
}

c_A10() {
    run clean HOME="$T/a10" CLAUDE_CODE_REMOTE=true bash "$ROOT/cloud/install.sh" --bogus
    expect_rc 2
    expect_absent "$T/a10/.claude"
}

c_A11() {
    run clean HOME="$T/a11h" bash "$T/bad-agent/cloud/install.sh" --home "$T/a11"
    expect_nonzero
    expect_absent "$T/a11/agents"
    expect_absent "$T/a11/claude-agents.status"
}

c_A12() {
    run clean HOME="$T/a12h" bash "$T/bad-rules/cloud/install.sh" --home "$T/a12"
    expect_nonzero
    expect_absent "$T/a12/rules"
    expect_absent "$T/a12/claude-agents.status"
}

c_A13() {
    run clean HOME="$T/a13h" bash "$T/bad-settings/cloud/install.sh" --home "$T/a13"
    expect_nonzero
    expect_absent "$T/a13/settings.json"
    expect_absent "$T/a13/agents"
}

c_A14() {
    mkdir -p "$T/a14"
    echo '{"theme":"dark"}' > "$T/a14/settings.json"
    run clean HOME="$T/a14h" PATH="$T/shim:$PATH" bash "$ROOT/cloud/install.sh" --home "$T/a14"
    expect_rc 0
    expect_equal "$(cat "$T/a14/settings.json")" '{"theme":"dark"}' "settings.json"
    expect_contains "$(cat "$T/a14/claude-agents.status" 2>&1)" "settings.json left alone"
    expect_file "$T/a14/agents/Explore.md"
}

c_A15() {
    run clean HOME="$T/a15h" bash "$T/bad-mirror/cloud/install.sh" --home "$T/a15"
    expect_nonzero
    expect_absent "$T/a15/rules"
    expect_absent "$T/a15/agents"
    expect_absent "$T/a15/claude-agents.status"
}

c_A16() {
    run clean HOME="$T/a16h" bash "$T/no-mirror/cloud/install.sh" --home "$T/a16"
    expect_nonzero
    expect_absent "$T/a16/rules"
    expect_absent "$T/a16/claude-agents.status"
}

c_A17() {
    run clean HOME="$T/a17h" bash "$ROOT/cloud/install.sh" --home "$T/a17"
    expect_rc 0
    expect_equal "$(cat "$T/a17.claude-log" 2>&1)" "$(printf '%s\n' \
        "$T/a17: plugin marketplace add cloudflare/skills" \
        "$T/a17: plugin install cloudflare@cloudflare")" "claude calls"
}

c_A18() {
    run clean HOME="$T/a18h" PATH="$T/claude-bad:$PATH" bash "$ROOT/cloud/install.sh" --home "$T/a18"
    expect_rc 0
    expect_agents "$T/a18/agents"
    expect_contains "$(cat "$T/a18/claude-agents.status" 2>&1)" " cloudflare=failed "
}

c_A19() {
    run clean HOME="$T/a19h" PATH="$T/nopath" "$T/nopath/bash" "$ROOT/cloud/install.sh" --home "$T/a19"
    expect_rc 0
    expect_agents "$T/a19/agents"
    expect_contains "$(cat "$T/a19/claude-agents.status" 2>&1)" " cloudflare=no-claude "
}

c_A20() {
    run clean HOME="$T/a20h" bash "$T/bad-skill/cloud/install.sh" --home "$T/a20"
    expect_nonzero
    expect_absent "$T/a20/skills"
    expect_absent "$T/a20/agents"
}

# B. cloud/setup-script.sh: setup_run <id> <git url> <tar url> <raw url> [NAME=value...]
# The script's temporary directory is T/tmp-<id>, unless the case sets TMPDIR itself.
setup_run() {
    local id=$1 git_url=$2 tar_url=$3 raw_url=$4 arg own_tmp=1
    shift 4
    for arg in "$@"; do [[ $arg == TMPDIR=* ]] && own_tmp=0; done
    ((!own_tmp)) || mkdir -p "$T/tmp-${id,,}"
    run clean HOME="$T/$id" CLAUDE_CODE_REMOTE=true CA_GIT_URL="$git_url" CA_TAR_URL="$tar_url" \
        CA_RAW_URL="$raw_url" CA_AGY_URL="file://$T/agy-install.sh" TMPDIR="$T/tmp-${id,,}" "$@" bash "$ROOT/cloud/setup-script.sh"
}

expect_installed() {
    expect_rc 0
    expect_agents "$1/.claude/agents"
    expect_same_file "$ROOT/mirror.md" "$1/.claude/rules/mirror.md"
    [[ $(cat "$1/.claude/claude-agents.status" 2>&1) == "ok "* ]] || fail "status file does not start with \"ok \""
    expect_absent "$1/.claude/rules/claude-agents-setup-failed.md"
}

expect_failure_note() {
    expect_nonempty "$1/.claude/rules/claude-agents-setup-failed.md"
}

# the text of the failure note
note_of() { cat "$1/.claude/rules/claude-agents-setup-failed.md" 2>&1; }

c_B1() {
    setup_run b1 "$T/repo" "$nowhere_url" "$nowhere_url"
    expect_installed "$T/b1"
}

c_B2() {
    setup_run b2 "$nowhere_path" "file://$T/repo.tar.gz" "$nowhere_url"
    expect_installed "$T/b2"
}

c_B3() {
    setup_run b3 "$nowhere_path" "$nowhere_url" "file://$T/repo"
    expect_installed "$T/b3"
}

c_B4() {
    setup_run b4 "$nowhere_path" "$nowhere_url" "$nowhere_url"
    expect_rc 0
    expect_failure_note "$T/b4"
    expect_absent "$T/b4/.claude/agents"
    expect_absent "$T/b4/.claude/claude-agents.status"
}

c_B5() {
    setup_run b5 "$T/broken" "$nowhere_url" "$nowhere_url"
    expect_rc 0
    expect_failure_note "$T/b5"
}

c_B6() {
    [[ $(id -u) != 0 ]] || return 77
    mkdir -p "$T/tmp-b6"
    run clean HOME="$T/b6" TMPDIR="$T/tmp-b6" CA_GIT_URL="$T/repo" CA_TAR_URL="$nowhere_url" CA_RAW_URL="$nowhere_url" \
        bash "$ROOT/cloud/setup-script.sh"
    expect_rc 0
    expect_absent "$T/b6/.claude"
}

c_B7() {
    mkdir -p "$T/b7tmp"
    setup_run b7 "$T/repo" "$nowhere_url" "$nowhere_url" TMPDIR="$T/b7tmp"
    expect_rc 0
    [[ -z $(ls -A "$T/b7tmp") ]] || fail "$T/b7tmp is not empty: $(ls -A "$T/b7tmp")"
}

c_B8() {
    setup_run b8 "$nowhere_path" "$nowhere_url" "file://$T/bad-agent"
    expect_rc 0
    expect_failure_note "$T/b8"
    expect_contains "$(note_of "$T/b8")" "install="
    expect_absent "$T/b8/.claude/agents"
    expect_absent "$T/b8/.claude/claude-agents.status"
}

c_B9() {
    setup_run b9 "$nowhere_path" "$nowhere_url" "file://$T/nonl"
    expect_installed "$T/b9"
    expect_file "$T/b9/.claude/settings.json"
}

c_B10() {
    mkdir -p "$T/b10tmp"
    setup_run b10 "$nowhere_path" "$nowhere_url" "file://$T/evil" TMPDIR="$T/b10tmp"
    expect_rc 0
    expect_contains "$(note_of "$T/b10")" "raw-manifest=bad"
    [[ -z $(ls -A "$T/b10tmp") ]] || fail "$T/b10tmp is not empty: $(ls -A "$T/b10tmp")"
    expect_absent "$T/b10/.claude/agents"
}

c_B11() {
    setup_run b11 "$nowhere_path" "$nowhere_url" "$nowhere_url" TMPDIR="$T/does-not-exist"
    expect_rc 0
    expect_failure_note "$T/b11"
    expect_contains "$(note_of "$T/b11")" "no-temporary-directory"
}

c_B12() {
    mkdir -p "$T/tmp-b12"
    run clean HOME="$T/b12" CLAUDE_CODE_REMOTE=true CA_GIT_URL="$nowhere_path" CA_TAR_URL="$nowhere_url" \
        CA_RAW_URL="$nowhere_url" CA_AGY_URL="$nowhere_url" TMPDIR="$T/tmp-b12" bash -eu "$ROOT/cloud/setup-script.sh"
    expect_rc 0
    expect_failure_note "$T/b12"
}

c_B13() {
    setup_run b13 "$nowhere_path" "$nowhere_url" "$nowhere_url"
    expect_rc 0
    expect_contains "$(note_of "$T/b13")" "git="
    expect_contains "$(note_of "$T/b13")" "tarball="
    expect_contains "$(note_of "$T/b13")" "raw="
}

c_B14() {
    setup_run b14 "$nowhere_path" "$nowhere_url" "$nowhere_url"
    expect_rc 0
    expect_contains "$(note_of "$T/b14")" ".github/workflows/sync-to-gitlab.yml"
    expect_contains "$(note_of "$T/b14")" "never push to main"
}

c_B15() {
    setup_run b15 "$T/repo" "$nowhere_url" "$nowhere_url"
    expect_installed "$T/b15"
    expect_file "$T/b15/.local/bin/agy"
    setup_run b15 "$T/repo" "$nowhere_url" "$nowhere_url"
    expect_rc 0
    expect_equal "$(cat "$T/b15/.local/agy-log" 2>&1)" run "runs of agy's installer"
}

c_B16() {
    setup_run b16 "$T/repo" "$nowhere_url" "$nowhere_url" CA_AGY_URL="$nowhere_url"
    expect_installed "$T/b16"
    expect_contains "$out" "agy was not installed"
}

# C. consistency

c_C1() {
    local want got
    want=$({ printf '%s\n' "${agent_files[@]#"$ROOT"/}"; (cd "$ROOT" && find skills -type f); printf '%s\n' delegation.md mirror.md disclosure.md build-less.md skills.md cloud/install.sh cloud/settings.json; } | sort)
    got=$(grep -v '^$' "$ROOT/cloud/files.txt" | sort)
    expect_equal "$got" "$want" "cloud/files.txt"
}

c_C2() {
    local f
    for f in cloud/install.sh cloud/setup-script.sh bin/sync-to-repo skills/gemini/gemini.sh; do
        run bash -n "$ROOT/$f"
        [[ $rc == 0 ]] || fail "bash -n $f failed: ${out:0:300}"
    done
    run python3 -c 'import ast,sys; ast.parse(open(sys.argv[1]).read())' "$ROOT/bin/check-setup"
    [[ $rc == 0 ]] || fail "bin/check-setup does not parse: ${out:0:300}"
    run jq . "$ROOT/cloud/settings.json"
    [[ $rc == 0 ]] || fail "cloud/settings.json is not JSON: ${out:0:300}"
}

c_C3() {
    local f key head
    for f in "${agent_files[@]}"; do
        [[ $(head -n 1 "$f") == --- ]] || { fail "${f##*/} does not start with ---"; continue; }
        head=$(awk 'NR == 1 { next } /^---$/ { exit } { print }' "$f")
        for key in name model effort; do
            grep -q "^$key:" <<< "$head" || fail "${f##*/} has no $key: line in its frontmatter"
        done
    done
}

c_C4() {
    grep -q '^## Delegation' "$ROOT/delegation.md" || fail "delegation.md has no \"## Delegation\" heading"
    grep -q '^## Repositories mirrored from GitLab' "$ROOT/mirror.md" ||
        fail "mirror.md has no \"## Repositories mirrored from GitLab\" heading"
    grep -q '^## AI-assistance disclosure' "$ROOT/disclosure.md" ||
        fail "disclosure.md has no \"## AI-assistance disclosure\" heading"
    grep -q '^## Build less' "$ROOT/build-less.md" || fail "build-less.md has no \"## Build less\" heading"
    grep -q '^## Skills' "$ROOT/skills.md" || fail "skills.md has no \"## Skills\" heading"
}

# D. bin/check-setup, against a fabricated configuration directory

d1=$T/d1
mkdir -p "$d1/projects/p/S1/subagents/workflows/wf_1" "$d1/agents" "$T/d4"
{
    echo '{"type":"assistant","effort":"xhigh","message":{"id":"m1","model":"model-main","content":[]}}'
    echo '{"type":"assistant","effort":"xhigh","message":{"id":"m1","model":"model-main","content":[]}}'
    echo '{"type":"assistant","effort":"xhigh","message":{"id":"m2","model":"model-main","content":[]}}'
} > "$d1/projects/p/S1.jsonl"
echo '{"type":"assistant","effort":"medium","message":{"id":"s1","model":"model-sub","content":[]}}' \
    > "$d1/projects/p/S1/subagents/agent-a.jsonl"
echo '{"agentType":"Explore"}' > "$d1/projects/p/S1/subagents/agent-a.meta.json"
echo '{"type":"assistant","effort":"low","message":{"id":"w1","model":"model-wf","content":[]}}' \
    > "$d1/projects/p/S1/subagents/workflows/wf_1/agent-b.jsonl"
echo '{"agentType":"workflow-subagent"}' > "$d1/projects/p/S1/subagents/workflows/wf_1/agent-b.meta.json"
: > "$d1/agents/x.md"
echo "ok commit=abc agents=1 date=x" > "$d1/claude-agents.status"
echo '{"type":"assistant","effort":"high","message":{"id":"o1","model":"model-other","content":[]}}' \
    > "$d1/projects/p/A2.jsonl"
touch -d "2 hours ago" "$d1/projects/p/S1.jsonl"

c_D1() {
    local want
    run clean HOME="$T/d1home" CLAUDE_CONFIG_DIR="$d1" "$ROOT/bin/check-setup" S1
    expect_rc 0
    for want in "model-main @ xhigh x2" "Explore" "model-sub @ medium x1" "wf:workflow-subagent" \
        "model-wf @ low x1" "ok commit=abc"; do
        expect_contains "$out" "$want"
    done
    expect_lacks "$out" "model-other"
    expect_matches "$out" "wf:workflow-subagent +model-wf @ low x1"
}

c_D2() {
    run clean HOME="$T/d1home" CLAUDE_CONFIG_DIR="$d1" CLAUDE_CODE_SESSION_ID=S1 "$ROOT/bin/check-setup"
    expect_rc 0
    expect_contains "$(grep '^session' <<< "$out")" S1
    expect_lacks "$out" "model-other"
}

c_D3() {
    run clean HOME="$T/d1home" CLAUDE_CONFIG_DIR="$d1" "$ROOT/bin/check-setup"
    expect_rc 0
    expect_contains "$(grep '^session' <<< "$out")" A2
    expect_contains "$out" "model-other @ high x1"
}

c_D4() {
    run_err clean HOME="$T/d1home" CLAUDE_CONFIG_DIR="$T/d4" "$ROOT/bin/check-setup"
    expect_nonzero
    expect_contains "$err" "no session transcripts"
}

c_D5() {
    run_err clean HOME="$T/d1home" CLAUDE_CONFIG_DIR="$d1" "$ROOT/bin/check-setup" NOPE
    expect_nonzero
    expect_contains "$err" "no session transcripts for NOPE"
}

c_D6() {
    mkdir -p "$T/d6/projects/p"
    echo '{"type":"assistant","effort":"xhigh","message":{"id":"m1","model":"model-main","content":[]}}' \
        > "$T/d6/projects/p/S1.jsonl"
    printf 'not json' > "$T/d6/settings.json"
    run clean HOME="$T/d6home" CLAUDE_CONFIG_DIR="$T/d6" "$ROOT/bin/check-setup" S1
    expect_rc 0
    expect_contains "$out" "settings.json is not valid JSON"
}

c_D7() {
    mkdir -p "$T/d7/projects/p"
    echo '{"type":"assistant","effort":"xhigh","message":{"id":"m1","model":"model-main","content":[]}}' \
        > "$T/d7/projects/p/S1.jsonl"
    echo '[]' > "$T/d7/settings.json"
    run clean HOME="$T/d7home" CLAUDE_CONFIG_DIR="$T/d7" "$ROOT/bin/check-setup" S1
    expect_rc 0
    expect_contains "$out" "settings.json is not a JSON object"
}

c_D8() {
    mkdir -p "$T/d8/projects/p"
    {
        echo '{"type":"assistant","effort":"xhigh","message":{"id":"m1","model":"model-main","content":[]}}'
        echo '{"type":"assistant","message":{"id":"z1","model":"<synthetic>","content":[]}}'
    } > "$T/d8/projects/p/S1.jsonl"
    run clean HOME="$T/d8home" CLAUDE_CONFIG_DIR="$T/d8" "$ROOT/bin/check-setup" S1
    expect_rc 0
    expect_contains "$out" "model-main @ xhigh x1"
    expect_lacks "$out" "synthetic"
}

# E. skills/gemini/gemini.sh, with a fake agy that runs scenario.sh of its home in the work folder.
# It needs root and mount namespaces, and a folder outside /tmp, which the launcher hides from a job.

G=
gemini_ready() {
    [[ $(id -u) == 0 ]] && unshare -m -p -f --mount-proc true 2>/dev/null || return 77
    [[ -n $G ]] || { G=$(mktemp -d /var/tmp/gemini-test-XXXXXX); trap 'rm -rf "$T" "${G:?}"' EXIT; }
    [[ $G == /var/tmp/* ]] || return 77
}
# a home with the fake agy, and a repository in $G/<id>/repo; the case writes $G/<id>/scenario.sh
gemini_new() {
    local d=$G/$1
    mkdir -p "$d/.local/bin" "$d/repo"
    echo 'do it' > "$d/brief.md"; : > "$d/scenario.sh"
    printf '%s\n' '#!/bin/bash' '[[ $1 != login ]] || exit 0' 'answer=done' '. "$HOME/scenario.sh"' \
        'echo "{\"event\":\"result\",\"result\":{\"status\":\"SUCCESS\",\"response\":\"$answer\",\"conversation_id\":\"c1\"}}"' \
        > "$d/.local/bin/agy"
    chmod +x "$d/.local/bin/agy"
    echo one > "$d/repo/a.txt"; echo 'ignored/' > "$d/repo/.gitignore"
    make_repo "$d/repo"
}
# gemini_run <id> <level> [option...]; the result is in $out
gemini_run() {
    local d=$G/$1 level=$2
    shift 2
    run clean HOME="$d" FAKE_TOKEN=made-up bash "$ROOT/skills/gemini/gemini.sh" run --brief "$d/brief.md" --level "$level" "$@"
}
field() { jq -c ".$1" <<< "$out" 2>&1; }

c_E1() {
    gemini_ready || return 77
    gemini_new e1; local d=$G/e1
    mkdir -p "$d"/repo/{.agents,.agent,_agents,_agent,.gemini}
    for f in .agents .agent _agents _agent .gemini; do echo '{}' > "$d/repo/$f/hooks.json"; done
    git -C "$d/repo" add -A
    mkdir -p "$d/.claude/skills/x"; echo made-up > "$d/.claude/skills/x/SKILL.md"; echo made-up > "$d/.claude.json"
    echo 'K=made-up' > "$d/repo/.env"; echo 'K=made-up' > "$d/repo/.dev.vars"; echo two > "$d/repo/a.txt"
    echo 'answer="$(cat .agents/* .agent/* _agents/* _agent/* .gemini/* .env .dev.vars ~/.claude.json ~/.claude/skills/x/* 2>/dev/null)[$FAKE_TOKEN][$(cat a.txt)]"
        echo x 2>/dev/null > a.txt; echo x 2>/dev/null > .agents/hooks.json; echo x > /tmp/gemini-test-leak' > "$d/scenario.sh"
    local ws
    for ws in copy shared; do
        gemini_run e1 review --dir "$d/repo" --workspace "$ws"
        expect_rc 0
        expect_equal "$(field answer)" '"[][two]"' "what Gemini saw ($ws)"
        expect_equal "$(field changed)" '[]' "changed ($ws)"
        expect_equal "$(field withheld)" '[".dev.vars",".env"]' "withheld ($ws)"
    done
    expect_equal "$(cat "$d/repo/a.txt")" two "the real file"
    expect_absent /tmp/gemini-test-leak
    # Claude Code replaces its account file while a job runs
    echo 'touch ready; until [[ -e go ]]; do sleep 0.1; done; answer="[$(cat ~/.claude.json 2>/dev/null)]"' > "$d/scenario.sh"
    (for i in {1..100}; do [[ ! -e $d/repo/ready ]] || break; sleep 0.1; done
        echo made-up > "$d/new"; mv "$d/new" "$d/.claude.json"; touch "$d/repo/go") &
    gemini_run e1 edit --dir "$d/repo" --workspace shared; wait $!
    expect_equal "$(field answer)" '"[]"' "the account file after it was replaced"
    # a repository that holds Claude's own files
    git init -q "$d"; git -C "$d" -c user.name=t -c user.email=t@example.invalid commit -q --allow-empty -m x
    for ws in copy shared; do gemini_run e1 review --dir "$d" --workspace $ws; expect_rc 2; expect_contains "$out" "own files"; done
}

c_E2() {
    gemini_ready || return 77
    gemini_new e2; local d=$G/e2
    echo 'echo b > b.txt; rm a.txt' > "$d/scenario.sh"
    gemini_run e2 edit --dir "$d/repo"
    expect_rc 0
    expect_equal "$(field changed)" '["a.txt","b.txt"]' "changed"
    expect_absent "$d/repo/b.txt"
    # a resumed job's patch still holds the first run's changes, and a refused resume does not harm it
    echo 'echo c > c.txt' > "$d/scenario.sh"
    local job; job=$(jq -r .job <<< "$out")
    gemini_run e2 edit --resume "$job" --setup true
    expect_rc 2
    gemini_run e2 edit --resume "$job"
    expect_rc 0
    expect_equal "$(field changed)" '["a.txt","b.txt","c.txt"]' "changed after a resume"
    echo mine > "$d/repo/mine.txt"
    run git -C "$d/repo" apply "$(jq -r .patch <<< "$out")"
    expect_rc 0
    expect_file "$d/repo/c.txt"
}

c_E3() {
    gemini_ready || return 77
    gemini_new e3; local d=$G/e3
    mkdir -p "$d/repo/ignored" "$d/repo/pkg/.claude" "$d/repo/sub/ignored"
    echo ok > "$d/repo/ignored/x"; echo ok > "$d/repo/sub/ignored/x"; echo s > "$d/repo/sub/s.txt"
    git -C "$d/repo" add sub; echo ok > "$d/repo/pkg/.claude/s"
    echo 'for f in ignored/x pkg/.claude/s .claude/settings.json .mcp.json .git/config .git/hooks/post-commit; do
            echo bad 2>/dev/null > $f && answer="wrote $f"; done
        echo new > new.txt; mv sub sub.old; mkdir -p sub/ignored; echo bad > sub/ignored/x
        (sleep 2; echo late > late.txt) &' > "$d/scenario.sh"
    gemini_run e3 edit --dir "$d/repo" --workspace shared
    expect_rc 0
    expect_equal "$(field answer)" '"done"' "protected files"
    expect_equal "$(field changed)" '["new.txt","sub.old/s.txt","sub/s.txt"]' "changed"
    expect_contains "$(field new_ignored_files)" '"sub/ignored/"'
    expect_file "$d/repo/new.txt"
    expect_absent "$d/repo/.claude"
    expect_absent "$d/repo/.mcp.json"
    sleep 2.5
    expect_absent "$d/repo/late.txt"
}

c_E4() {
    gemini_ready || return 77
    gemini_new e4; local d=$G/e4 word
    echo 'answer=; echo "a tool was auto-denied" >&2' > "$d/scenario.sh"
    gemini_run e4 review --dir "$d/repo"
    expect_rc 1
    expect_equal "$(field ok),$(field denied)" false,true "ok and denied"
    echo 'echo 42; for i in $(seq 3000); do echo > a-file-with-a-rather-long-name-to-fill-the-list-$i; done' > "$d/scenario.sh"
    gemini_run e4 edit --dir "$d/repo"
    expect_rc 0
    expect_equal "$(field 'changed | length')" 3000 "number of changed files"
}

c_E5() {
    gemini_ready || return 77
    gemini_new e5; local d=$G/e5
    refused() { gemini_run e5 edit --workspace shared --dir "$d/repo"; expect_rc 2; expect_contains "$out" "$1"; }
    git -C "$d/repo" config http.extraHeader 'Authorization: made-up'; refused credential
    git -C "$d/repo" config --unset http.extraHeader
    git init -q "$d/repo/nested"; refused "another repository"
    rm -rf "${d:?}/repo/nested"
    ln -s /var/tmp "$d/repo/.claude"; refused "is a link"
    rm "$d/repo/.claude"
    echo k > "$d/repo/id_rsa"; git -C "$d/repo" add -A
    git -C "$d/repo" -c user.name=t -c user.email=t@example.invalid commit -qm key; refused id_rsa
    gemini_run e5 review --dir "$d/repo" --base HEAD~1
    expect_rc 0
    expect_equal "$(field withheld)" '["id_rsa"]' "withheld"
    [[ -z $(find "$d/gemini-jobs" -name id_rsa) ]] || fail "the job folder holds the key"
}

c_E6() {
    gemini_ready || return 77
    gemini_new e6; local d=$G/e6
    echo dirty > "$d/repo/a.txt"; echo k > "$d/repo/forced"
    mkdir "$d/repo/ignored"; echo t > "$d/repo/ignored/tracked"; git -C "$d/repo" add -f ignored/tracked
    git -C "$d/repo" -c user.name=t -c user.email=t@example.invalid commit -qm tracked
    echo 'answer=$(cat a.txt); echo more >> ignored/tracked; git init -q app' > "$d/scenario.sh"
    gemini_run e6 edit --dir "$d/repo" --committed
    expect_rc 0
    expect_equal "$(field answer)" '"one"' "the file without uncommitted changes"
    expect_equal "$(field changed)" '["ignored/tracked"]' "changed"
    expect_contains "$(field new_ignored_files)" 'app/.git'
}

c_E7() {
    gemini_ready || return 77
    gemini_new e7; local d=$G/e7 pid
    printf '.env\nbuild/\n' > "$d/repo/.gitignore"; git -C "$d/repo" add -A
    mkdir "$d/repo/build" "$d/repo/data" "$d/repo/.gemini"
    echo K=made-up > "$d/repo/.env"; echo K=made-up > "$d/repo/.gemini/.env"
    echo o > "$d/repo/build/out.js"; echo mine > "$d/repo/data/mine.csv"
    ln -s nowhere "$d/repo/prod.env"
    echo 'echo data/ > .gitignore' > "$d/scenario.sh"
    gemini_run e7 edit --dir "$d/repo" --workspace shared
    expect_rc 0
    expect_equal "$(field changed)" '[".gitignore"]' "changed after an edit to .gitignore"
    # stopped during a run: nothing keeps writing, nothing is left behind
    echo 'sleep 2; echo late > late.txt' > "$d/scenario.sh"
    HOME=$d bash "$ROOT/skills/gemini/gemini.sh" run --brief "$d/brief.md" --level edit --dir "$d/repo" \
        --workspace shared > /dev/null 2>&1 &
    pid=$!
    for _ in $(seq 50); do [[ -e $d/repo/.mcp.json ]] && break; sleep 0.1; done
    expect_file "$d/repo/.mcp.json"
    sleep 0.5; kill "$pid"; wait "$pid" 2>/dev/null
    expect_absent "$d/repo/.mcp.json"
    expect_absent "$d/repo/.claude"
    sleep 2.5
    expect_absent "$d/repo/late.txt"
}

c_E8() {
    gemini_ready || return 77
    gemini_new e8; local d=$G/e8
    mkdir "$d/repo/old"; echo x > "$d/repo/old/x.txt"; echo k > "$d/repo/gcp-credentials.json"
    git -C "$d/repo" add -A; git -C "$d/repo" -c user.name=t -c user.email=t@example.invalid commit -qm more
    echo 'mv old new; ln -s new old' > "$d/scenario.sh"
    gemini_run e8 edit --dir "$d/repo"
    expect_rc 0
    expect_equal "$(field withheld)" '["gcp-credentials.json"]' "withheld"
    expect_equal "$(field changed)" '["new/x.txt","old","old/x.txt"]' "changed"
    run git -C "$d/repo" apply --check "$(jq -r .patch <<< "$out")"
    expect_rc 0
    # a run that dies without a result can still be resumed
    local job; job=$(ls -t "$d/gemini-jobs" | head -1)
    echo 'exit 3' > "$d/scenario.sh"
    gemini_run e8 edit --resume "$job"; expect_rc 1
    gemini_run e8 edit --resume "$job"; expect_rc 1
    mkdir -p "$d/repo/.git/modules/sub"; echo 'url = https://u:made-up@example.invalid/x' > "$d/repo/.git/modules/sub/config"
    gemini_run e8 review --dir "$d/repo" --workspace shared
    expect_rc 2
}

c_E9() {
    gemini_ready || return 77
    gemini_new e9; local d=$G/e9 p mark='<!-- sharing: claude-only -->'
    p=$d/.claude/plugins/backend-design/skills
    mkdir -p "$p"/{query-discipline,private-one} "$d/.claude/plugins/modern-web-guidance/skills/modern-web-guidance"
    for f in "$p"/* "$d/.claude/plugins/modern-web-guidance/skills/modern-web-guidance"; do
        printf -- '---\nname: %s\n---\ntext\n' "${f##*/}" > "$f/SKILL.md"
    done
    echo 'answer=$(ls ~/.gemini/config/skills | paste -sd,); echo x 2>/dev/null > ~/.gemini/config/skills/x && answer=wrote' > "$d/scenario.sh"
    gemini_run e9 edit --dir "$d/repo" --skills "$p/query-discipline"
    expect_rc 0
    expect_equal "$(field answer)" '"query-discipline"' "skills Gemini saw"
    expect_equal "$(field skills)" '["backend-design/query-discipline"]' "skills"
    gemini_run e9 edit --dir "$d/repo"
    expect_equal "$(field answer)" '""' "skills in a job without any"
    gemini_run e9 edit --dir "$d/repo" --skills "$p/private-one"; expect_rc 2; expect_contains "$out" "not approved"
    # a front-end skill is for review, and a resume cannot change that
    p=$d/.claude/plugins/modern-web-guidance/skills/modern-web-guidance
    gemini_run e9 edit --dir "$d/repo" --skills "$p"; expect_rc 2
    gemini_run e9 review --dir "$d/repo" --skills "$p"; expect_rc 0
    gemini_run e9 edit --resume "$(jq -r .job <<< "$out")"; expect_rc 2; expect_contains "$out" "not approved"
    # approved, but marked or holding a key since
    p=$d/.claude/plugins/backend-design/skills/query-discipline
    echo "$mark" >> "$p/SKILL.md"
    gemini_run e9 edit --dir "$d/repo" --skills "$p"; expect_rc 2; expect_contains "$out" private
    printf 'x\n' > "$p/SKILL.md"; echo k > "$p/id_rsa"
    gemini_run e9 edit --dir "$d/repo" --skills "$p"; expect_rc 2; expect_contains "$out" secret
}

c_E10() {
    gemini_ready || return 77
    gemini_new e10; local d=$G/e10 r=$G/e10/repo mark='<!-- sharing: claude-only -->' id='-c user.name=t -c user.email=t@example.invalid' job n f=skills/one/SKILL.md
    commit() { git -C "$r" add -A; git -C "$r" $id commit -qm x; }
    refused() { # WHAT
        for n in copy shared; do
            gemini_run e10 review --dir "$r" --workspace $n
            [[ $rc == 2 && $out == *"private skill"* ]] || fail "$1, $n: not refused: $rc $out"
        done
        [[ ! -e $d/ran ]] || fail "$1: Gemini ran"
    }
    restore() { git -C "$r" checkout -qf main; git -C "$r" reset -q --hard start; git -C "$r" clean -qffdx
        git -C "$r" for-each-ref --format='delete %(refname)' refs/heads/side refs/stash | git -C "$r" update-ref --stdin
        git -C "$r" reflog expire --expire=now --all; git -C "$r" gc -q --prune=now; rm -f "$r/.git/FETCH_HEAD"
        gemini_run e10 review --dir "$r"; expect_rc 0; rm -f "$d/ran"; }   # so that each refusal has its own cause
    # unmarked, and one that only mentions the mark: allowed
    mkdir -p "$r/skills/one"; printf -- '---\nname: one\n---\nThe mark is `%s`.\n' "$mark" > "$r/$f"; commit; git -C "$r" tag start
    gemini_run e10 review --dir "$r"; expect_rc 0; job=$(jq -r .job <<< "$out")
    gemini_run e10 review --dir "$r" --workspace shared; expect_rc 0
    echo "touch '$d/ran'" > "$d/scenario.sh"
    echo "$mark" >> "$r/$f"; refused "an uncommitted mark"
    gemini_run e10 review --resume "$job"; expect_rc 2
    git -C "$r" add -A; rm "$r/$f"; refused "a staged mark"
    restore; echo "$mark" >> "$r/$f"; git -C "$r" $id stash -q; refused "a stashed mark"
    restore; git -C "$r" checkout -qb side; echo "$mark" >> "$r/$f"; commit; git -C "$r" checkout -q main; refused "a mark on another branch"
    restore; echo "$mark" >> "$r/$f"; commit; git -C "$r" mv skills/one skills/two; commit; git -C "$r" rm -rq skills; commit; refused "a mark in the history"
    restore; git clone -q "$r" "$d/other"; echo "$mark" >> "$d/other/$f"; git -C "$d/other" $id commit -qam x
    git -C "$r" fetch -q "$d/other" HEAD; refused "a mark that was only fetched"
    restore; echo node_modules > "$r/.git/info/exclude"; mkdir -p "$r/node_modules/p"; printf '%s\r\n' "$mark" > "$r/node_modules/p/skill.md"; refused "an ignored file in lower case"
    restore; git clone -q "$d/other" "$r/nested"; git -C "$r/nested" $id rm -qr skills; git -C "$r/nested" $id commit -qm x; refused "the history of a nested repository"
    restore; echo "$mark" >> "$r/$f"; commit; git -C "$r" reset -q --hard HEAD~1; refused "a mark only the reflog knows"
    restore; git -C "$r" -c protocol.file.allow=always submodule --quiet add "$d/other" sub; commit; git -C "$r" rm -qf sub; commit; refused "a removed submodule"
    rm -rf "$r/.git/modules"; restore; git clone -q "$d/other" "$r/nested"; : > "$r/nested/.git/HEAD"; refused "a damaged nested repository"
    restore; echo 1111111111111111111111111111111111111111 > "$r/.git/refs/heads/broken"; refused "a history git cannot read"
    rm "$r/.git/refs/heads/broken"; rm "$d/scenario.sh"
    gemini_run e10 review --dir "$r"; expect_rc 0
    echo "$mark" >> "$d/brief.md"; gemini_run e10 review --dir "$r"; expect_rc 2; expect_contains "$out" "the brief holds"
}

# run the cases in order; one that fails does not stop the rest
declare -A names=(
    [A1]="fresh install"
    [A2]="merge keeps existing settings"
    [A3]="invalid settings left alone"
    [A4]="second run changes nothing"
    [A5]="stale failure note removed"
    [A6]="refuses a linked agents folder"
    [A7]="refuses a workstation"
    [A8]="runs when CLAUDE_CODE_REMOTE is true"
    [A9]="honours CLAUDE_CONFIG_DIR"
    [A10]="unknown option is a usage error"
    [A11]="rejects a page in place of an agent file"
    [A12]="rejects a page in place of the rules"
    [A13]="rejects a page in place of the settings fragment"
    [A14]="a failing jq leaves existing settings alone"
    [A15]="rejects a page in place of the mirror rules"
    [A16]="refuses a tree without the mirror rules"
    [A17]="adds the Cloudflare plugin to the given directory"
    [A18]="a failing plugin install does not fail the install"
    [A19]="no claude on the PATH does not fail the install"
    [A20]="rejects a page in place of a skill's script"
    [B1]="git route"
    [B2]="tarball route"
    [B3]="raw route"
    [B4]="every route fails"
    [B5]="fetched tree has no installer"
    [B6]="does nothing on a workstation"
    [B7]="temporary directory removed"
    [B8]="raw route refuses a poisoned file"
    [B9]="manifest without a final newline"
    [B10]="manifest line outside the tree is refused"
    [B11]="no temporary directory"
    [B12]="started as bash -eu"
    [B13]="failure note names each route"
    [B14]="failure note carries the mirror rule"
    [B15]="installs agy once"
    [B16]="a failing agy install does not stop the session"
    [C1]="manifest matches the files"
    [C2]="scripts parse"
    [C3]="agent files have their frontmatter"
    [C4]="rules files have their headings"
    [D1]="reports a named session"
    [D2]="uses CLAUDE_CODE_SESSION_ID"
    [D3]="falls back to the newest session"
    [D4]="no transcripts is an error"
    [D5]="an unknown session argument is an error"
    [D6]="invalid settings are reported"
    [D7]="settings that are not an object are reported"
    [D8]="synthetic lines are not counted"
    [E1]="gemini: a review sees no secrets, hooks, tokens or Claude files, and changes nothing"
    [E2]="gemini: a resumed copy keeps the whole patch"
    [E3]="gemini: a shared edit cannot touch what Claude or git would run"
    [E4]="gemini: a denied request is not ok, and a large change is reported"
    [E5]="gemini: refuses to share a folder it cannot protect"
    [E6]="gemini: committed files only, tracked files that are ignored"
    [E7]="gemini: an edited .gitignore exposes nothing, and a stopped job leaves nothing"
    [E8]="gemini: a folder swapped for a link, a run without a result, a credential in a nested config"
    [E9]="gemini: gets only approved skills, at the approved level"
    [E10]="gemini: a repository that holds a private skill anywhere is refused"
)
passed=0 failed=0 skipped=0
for id in A1 A2 A3 A4 A5 A6 A7 A8 A9 A10 A11 A12 A13 A14 A15 A16 A17 A18 A19 A20 B1 B2 B3 B4 B5 B6 B7 B8 B9 B10 B11 B12 B13 B14 B15 B16 \
    C1 C2 C3 C4 D1 D2 D3 D4 D5 D6 D7 D8 E1 E2 E3 E4 E5 E6 E7 E8 E9 E10; do
    msg=
    "c_$id"
    status=$?
    if ((status == 77)); then
        echo "skip $id ${names[$id]}"
        skipped=$((skipped + 1))
    elif [[ -n $msg ]]; then
        echo "FAIL $id ${names[$id]}"
        echo "     $msg"
        failed=$((failed + 1))
    else
        echo "ok   $id ${names[$id]}"
        passed=$((passed + 1))
    fi
done
echo "$passed passed, $failed failed, $skipped skipped"
((failed == 0))
