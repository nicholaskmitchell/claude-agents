#!/usr/bin/env bash
# Run one Gemini job through Google's agy command, locked down. For a cloud session (root, Linux).
#
#   gemini.sh run --brief FILE --level review|edit [--workspace copy|shared] [--dir REPO]
#                 [--base REF] [--committed] [--setup CMD] [--sites a.com,b.org]
#                 [--skills FOLDER,FOLDER] [--model NAME] [--timeout 25m]
#   gemini.sh run --brief FILE --level review|edit --resume JOB
#   gemini.sh login          print a sign-in link, and wait five minutes for its code
#   gemini.sh code CODE      pass the code to the waiting sign-in
#
# run prints one JSON object. "ok" is true only if Gemini finished, answered and had no request denied.
# Exit status: 0 ok, 1 the job ran but is not ok, 2 refused to start, 3 signed out.
set -uo pipefail
PATH=$HOME/.local/bin:$PATH   # where agy's installer puts it

jobs=$HOME/gemini-jobs
agy_home=$HOME/.gemini/antigravity-cli
agy_skills=$HOME/.gemini/config/skills
claude_home=$(realpath -m "${CLAUDE_CONFIG_DIR:-$HOME/.claude}")
approved=$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/approved-skills.txt
die() { echo "gemini: $1" >&2; exit "${2:-2}"; }

# Each sign-in has its own folder; "current" names the newest.
login() {
    local d i
    mkdir -p "$jobs" && chmod 700 "$jobs" && d=$(mktemp -d "$jobs/login-XXXXXX") && mkfifo -m 600 "$d/in" ||
        die "cannot write to $jobs"
    echo "$d" >"$jobs/login-current"
    # the pipe is held open for reading and writing, or agy would see the end of its input at once
    # shellcheck disable=SC2016
    setsid bash -c 'exec 3<>"$1/in"; agy login --no-browser <&3 >"$1/out" 2>&1; echo $? >"$1/exit"' _ "$d" \
        </dev/null >/dev/null 2>&1 &
    for ((i = 0; i < 60; i++)); do
        grep -q 'Paste the' "$d/out" 2>/dev/null && { grep -o 'https://[^ ]*' "$d/out"; return 0; }
        sleep 0.5
    done
    die "no sign-in link appeared"
}

code() {
    local d i
    d=$(cat "$jobs/login-current" 2>/dev/null)
    [[ -n $d && -p $d/in && ! -e $d/exit ]] || die "no sign-in is waiting; make a new link"
    # shellcheck disable=SC2016
    timeout 5 bash -c 'printf "%s\n" "$1" >"$2"' _ "$1" "$d/in" || die "the sign-in did not take the code"
    for ((i = 0; i < 60; i++)); do [[ -s $d/exit ]] && break; sleep 0.5; done
    agy login --status </dev/null >/dev/null 2>&1 || die "still signed out" 3
    echo "signed in"
}

# Secrets, by file name and by content. Lists of paths are separated by NUL and relative to a folder.
secret_name='(^|/)([^/]*\.env(\..+|~)?|\.dev\.vars(\..+)?|\.envrc|\.netrc|\.pgpass|\.npmrc|\.pypirc|\.git-credentials|\.htpasswd|id_(rsa|dsa|ecdsa|ed25519)|[^/]*credentials(\.(json|ya?ml))?|(service[-_]?account|client_secret|secrets?)[^/]*\.(json|ya?ml|toml)|[^/]+\.(pem|key|p12|pfx|jks|keystore|kdbx|tfstate(\.backup)?|tfvars(\.json)?))$'
example_name='\.(example|sample|template|dist)$'
secret_text='-----BEGIN [A-Z ]*PRIVATE KEY|AKIA[0-9A-Z]{16}|gh[pousr]_[A-Za-z0-9]{36}|github_pat_[A-Za-z0-9_]{40}|glpat-[A-Za-z0-9_-]{20}|sk-(ant|proj)-[A-Za-z0-9_-]{20}|sk_live_[A-Za-z0-9]{20}|xox[abprs]-[A-Za-z0-9-]{20}|AIza[0-9A-Za-z_-]{35}'
secret_names() { LC_ALL=C grep -ziE -- "$secret_name" | LC_ALL=C grep -zviE -- "$example_name"; }
# secrets_in DIR LIST: the files named in LIST that look secret
secrets_in() {
    { secret_names <"$2"; (cd "$1" && xargs -0r grep -lZIE -s -e "$secret_text" -- <"$2"); } | sort -zu
}
# keep the paths that are files or links: not deleted ones, and not submodules or nested repositories
files_only() { (cd "$1" && while IFS= read -rd '' f; do
    [[ -f $f || -L $f ]] || continue
    d=$f; while [[ $d == */* ]]; do d=${d%/*}; [[ ! -L $d ]] || continue 2; done
    printf '%s\0' "$f"
done); }
# A skill is private if its SKILL.md has this line. A repository that holds one, in any file, branch or stash,
# is refused whole: picking out the private parts would miss older, renamed and unmarked versions.
private_mark='^[[:space:]]*<!-- sharing: claude-only -->[[:space:]]*$'
marked_in() { # GIT FOLDER: where its index and history hold a mark; fails if git cannot read them
    local path=':(top,glob,icase)**/SKILL.md' fetched
    git --git-dir="$1" --work-tree="$repo" grep --cached -laE "$private_mark" -- "$path"
    (($? < 2)) || return 1
    fetched=$(cut -f 1 "$(git --git-dir="$1" --work-tree="$repo" rev-parse --path-format=absolute --git-path FETCH_HEAD)" 2>/dev/null)
    # shellcheck disable=SC2086
    git --git-dir="$1" --work-tree="$repo" -c log.showRoot=true log --all --reflog --diff-merges=separate --text --no-renames --format='commit %h' \
        -G"$private_mark" $fetched -- "$path"
}
refuse_private() {
    local held
    held=$(find "$repo" -name .git -prune -o -iname SKILL.md -xtype f -exec grep -laE "$private_mark" {} + 2>&1
        # every git folder: the repository's own, nested ones, bare ones and those of removed submodules
        find "$repo" -name .git -print0 -o -path '*/objects/pack' -exec test -f '{}/../../HEAD' \; -printf '%h\0' | sed -z 's#/objects$##' | sort -zu |
            while IFS= read -rd '' f; do marked_in "$f" 2>&1 || echo "git cannot read all of $f"; done)
    [[ -z $held ]] || die "this repository may hold a private skill, so Gemini cannot work in it: ${held%%$'\n'*}"
}
json_list() { jq -Rs 'split("\u0000") | map(select(. != ""))'; }

# The tree of the work folder's tracked and untracked files, without the ignored ones. Its objects go to
# the job folder, so that no untracked file of the repository ends up inside .git.
in_job_store() { GIT_OBJECT_DIRECTORY=$job/objects GIT_ALTERNATE_OBJECT_DIRECTORIES=$store "$@"; }
snapshot() {
    local index=$job/index-$1
    { git -C "$work" ls-files -coz --exclude-standard; cat "$job/index-before-$$.list" 2>/dev/null; } |
        files_only "$work" | sort -zu | comm -z23 - "$job/left-out" >"$index.list"
    (cd "$work" && in_job_store env GIT_INDEX_FILE="$index" git update-index --add --remove -z --stdin <"$index.list") &&
        in_job_store env GIT_INDEX_FILE="$index" git -C "$work" write-tree
}
snap_diff() { in_job_store git -C "$work" diff-tree -r --no-ext-diff --no-textconv --no-renames "$@" "$before" "$after"; }
# What a diff does not show: ignored paths, and the .git of nested repositories.
ignored() {
    git -C "$work" ls-files -oiz --exclude-standard --directory
    (cd "$work" && find . -mindepth 2 -name .git -prune -printf '%P\0')
}
# with inode and change time, so that a path that was swapped for another counts as new
ignored_stamps() { ignored | (cd "$work" && xargs -0r stat --printf '%i-%.Z %n\0' --) | sort -zu; }

# Commit a folder's files to the copy, leaving out the ones that look secret.
commit_files() { # FOLDER LIST MESSAGE
    secrets_in "$1" "$2" >"$2.secret"
    sort -zu "$2" | comm -z23 - "$2.secret" >"$2.keep"
    local g=(git --git-dir="$work/.git" --work-tree="$1" -c user.name=copy -c user.email=copy@example.invalid
        -c commit.gpgsign=false -c core.hooksPath=/dev/null)
    "${g[@]}" read-tree --empty &&
        (cd "$1" && "${g[@]}" update-index --add --remove -z --stdin <"$2.keep") &&
        "${g[@]}" commit -q --allow-empty -m "$3"
}
export_commit() { # REF FOLDER
    mkdir -p "$2" && GIT_INDEX_FILE=$2.index git -C "$repo" read-tree "$1" &&
        GIT_INDEX_FILE=$2.index git -C "$repo" checkout-index -aq --prefix="$2/" &&
        (cd "$2" && find . \( -type f -o -type l \) -printf '%P\0') >"$2-files"
}
# A new repository with two commits: the base, and the files as they are now. It has no older history
# and no remote, because either may hold what must not leave.
make_copy() {
    git init -q -b main "$work" && export_commit "$base" "$job/base" &&
        commit_files "$job/base" "$job/base-files" "Base: $base" || return 1
    if ((committed)); then
        export_commit HEAD "$job/now" && commit_files "$job/now" "$job/now-files" "Current files" || return 1
    else
        git -C "$repo" ls-files -coz --exclude-standard | files_only "$repo" >"$job/now-files"
        commit_files "$repo" "$job/now-files" "Current files" || return 1
    fi
    [[ ! -s $job/now-files.keep ]] || git -C "$work" checkout -qf HEAD -- . || return 1
    { cat "$job/base-files.secret" "$job/now-files.secret"
      git -C "$repo" ls-files -sz | sed -zn 's/^160000 [^\t]*\t\(.*\)/\1 (submodule)/p'; } | sort -zu >"$job/secrets"
}

# Before Gemini works in the real folder. What it writes there is live before anyone has read it, so
# anything that git or Claude Code would act on must be a plain file or folder that can be made read-only.
check_shared() {
    [[ -d $repo/.git && ! -L $repo/.git ]] ||
        die "a linked worktree cannot be shared, because git fails there inside the sandbox; use --workspace copy"
    [[ $repo != /tmp && $repo != /tmp/* ]] || die "a repository under /tmp cannot be shared; use --workspace copy"
    local held
    held=$(find "$repo" -path '*/.git/*' -name 'config*' -type f -exec \
        grep -liE -e 'https?://[^/@ ]+@|://[^/@ ]*:[^/@ ]*@|extraheader' -e "$secret_text" {} +)
    [[ -z $held ]] || die "$held holds what looks like a credential; use --workspace copy"
    if [[ $level == edit ]]; then
        held=$(find "$repo" -mindepth 2 -name .git -print -quit)
        [[ -z $held ]] || die "there is another repository inside this one ($held); use --workspace copy"
        held=$(find "$repo" -path "$repo/.git" -prune -o -type l \( -name .claude -o -name .mcp.json \) -print -quit)
        [[ -z $held ]] || die "$held is a link, which cannot be protected; use --workspace copy"
    fi
    # shortcut: a key that was once committed inside an ordinary file is not looked for; SKILL.md says so
    git -C "$repo" ls-files -z | files_only "$repo" >"$job/tracked"
    held=$({ secrets_in "$repo" "$job/tracked"
             git -C "$repo" log --all --reflog --format= --name-only -z | secret_names; } | sort -zu | tr '\0' ' ')
    [[ -z $held ]] || die "git holds files that look secret ($held), and Gemini could read them there; use --workspace copy"
    # installed packages are skipped: they hold public certificates that programs need
    (cd "$repo" && find . \( -path ./.git -o -name node_modules -o -name site-packages \) -prune -o \
        \( -type f -o -type l \) -printf '%P\0') | files_only "$repo" >"$job/all-files"
    secrets_in "$repo" "$job/all-files" >"$job/secrets"
    cp "$job/secrets" "$job/mask"
    { cat "$job/mask"; git -C "$repo" ls-files -oiz --exclude-standard; } | sort -zu >"$job/left-out"
}

# After a run, and when this script is stopped during one: Gemini must be gone before its limits are.
clean_up() {
    [[ -z $child ]] || { kill -KILL "$child"; wait "$child"; } 2>/dev/null
    ((!made_claude)) || rmdir "$work/.claude"
    ((!made_mcp)) || rm -f -- "$work/.mcp.json"
}

# Put approved skills in the job folder. Each is checked again every time, because skills change.
add_skills() { # FOLDER,FOLDER
    local s id
    local -a folders
    IFS=, read -ra folders <<<"$1"
    for s in "${folders[@]}"; do
        s=$(realpath -e -- "$s" 2>/dev/null) && [[ -f $s/SKILL.md ]] || die "--skills takes skill folders, and one of them has no SKILL.md"
        id=$(sed -n 's#^.*/\([^/]*\)/skills/\([^/]*\)$#\1/\2#p' <<<"$s")
        [[ -n $id && $s == "$claude_home"/* ]] || die "$s is not an installed plugin's skill"
        skill_allowed "$id"
        [[ -z $(find "$s" -type l -print -quit) ]] || die "the skill $id holds a link"
        ! grep -rqE "$private_mark" "$s" || die "the skill $id is marked as private"
        (cd "$s" && find . -type f -printf '%P\0') >"$job/skill-files"
        [[ -z $(secrets_in "$s" "$job/skill-files" | tr '\0' ' ') ]] || die "the skill $id holds something that looks secret"
        cp -r "$s" "$job/skills/" && echo "$id" >>"$job/skills.txt" || die "could not copy the skill $id"
    done
}
skill_allowed() {
    awk -v id="$1" -v level="$level" '$1 == id { for (i = 2; i <= NF; i++) if ($i == level) ok = 1 } END { exit !ok }' "$approved" ||
        die "the skill $1 is not approved for --level $level; see $approved"
}

run() {
    local brief='' level='' ws='' dir='' base='' committed=0 setup='' sites='' skills='' model=gemini-4-neon-high limit=25m resume=''
    while (($#)); do
        [[ $1 != --committed ]] || { committed=1; shift; continue; }
        (($# > 1)) || die "$1 needs a value"
        case $1 in
            --brief) brief=$2 ;; --level) level=$2 ;; --workspace) ws=$2 ;; --dir) dir=$2 ;;
            --base) base=$2 ;; --setup) setup=$2 ;; --sites) sites=$2 ;; --skills) skills=$2 ;; --model) model=$2 ;;
            --timeout) limit=$2 ;; --resume) resume=$2 ;;
            *) die "unknown option $1" ;;
        esac
        shift 2
    done
    [[ $level == review || $level == edit ]] || die "--level is review or edit"
    [[ -z $resume || -z $ws$dir$base$setup$skills && $committed == 0 ]] ||
        die "--resume keeps the job's own folder and skills, so it takes no --workspace, --dir, --base, --committed, --setup or --skills"
    ws=${ws:-copy}
    [[ $ws == copy || $ws == shared ]] || die "--workspace is copy or shared"
    [[ $ws == copy || -z $base$setup && $committed == 0 ]] || die "--base, --committed and --setup are for --workspace copy"
    [[ -s $brief ]] || die "--brief needs a file that is not empty"
    (($(wc -c <"$brief") < 100000)) || die "the brief is over 100 kB; name files in it instead of pasting them"
    ! grep -qE -e "$secret_text" -e "$private_mark" "$brief" || die "the brief holds a secret or a private skill"
    [[ -z $sites || $sites =~ ^[a-z0-9.-]+\.[a-z]+(,[a-z0-9.-]+\.[a-z]+)*$ ]] ||
        die "--sites takes host names, such as pypi.org,files.pythonhosted.org"
    command -v agy >/dev/null || die "agy is not installed"
    unshare -m true 2>/dev/null || die "this machine does not allow mount namespaces, so the job cannot be contained"
    agy login --status </dev/null >/dev/null 2>&1 || die "signed out of agy" 3

    local repo work job store before after rc conversation=''
    mkdir -p "$jobs" && chmod 700 "$jobs" || die "cannot write to $jobs"
    if [[ -n $resume ]]; then
        job=$jobs/$resume
        [[ $resume != */* && -s $job/meta.json && -s $job/result.json ]] || die "no finished job called $resume"
        repo=$(jq -r .repo "$job/meta.json"); ws=$(jq -r .workspace "$job/meta.json")
        conversation=$(jq -r '.conversation // empty' "$job/result.json")
        [[ -n $conversation ]] || die "job $resume has no conversation to resume"
        refuse_private
    else
        repo=$(git -C "${dir:-.}" rev-parse --show-toplevel 2>/dev/null) || die "${dir:-.} is not in a git repository"
        # where this work left the base, so that later commits there do not show up as deletions
        base=$(git -C "$repo" merge-base "${base:-HEAD}" HEAD 2>/dev/null) || die "no common commit with ${base:-HEAD}"
        refuse_private
        job=$(mktemp -d "$jobs/$(date +%m%d-%H%M%S)-XXXX") || die "cannot write to $jobs"
        jq -n --arg repo "$repo" --arg workspace "$ws" '$ARGS.named' >"$job/meta.json"
    fi
    local own
    for own in "$claude_home" "$HOME/.claude" "$HOME/.claude.json"; do
        own=$(realpath -m "$own")
        [[ $repo/ != "$own"/* && $own != "$repo"/* ]] || die "Gemini cannot work in a folder that is or holds Claude's own files"
    done
    mkdir -p "$job/brain" "$job/conversations" "$job/objects" "$job/none" "$job/skills"
    touch "$job/skills.txt"
    : >"$job/empty"; : >"$job/mask"; : >"$job/left-out"
    if [[ -z $skills ]]; then
        local id
        while read -r id; do skill_allowed "$id"; done <"$job/skills.txt"   # a resume may ask for another level
    else
        add_skills "$skills"
    fi
    if [[ $ws == shared ]]; then
        work=$repo
        check_shared
        exec 9>"$jobs/lock-$(sha256sum <<<"$repo" | cut -c1-16)"
        [[ $level == review ]] || flock -n 9 ||
            die "another Gemini is already editing this folder; wait, or use --workspace copy"
    else
        work=$job/repo
        if [[ -z $resume ]]; then
            make_copy; rc=$?
            rm -rf -- "${job:?}/base" "${job:?}/now"   # these still held the secrets
            ((!rc)) || die "could not copy the repository"
        fi
        if [[ -n $setup ]]; then
            (cd "$work" && bash -c "$setup") >"$job/setup.log" 2>&1 </dev/null || die "--setup failed; see $job/setup.log"
        fi
    fi

    store=$(git -C "$work" rev-parse --path-format=absolute --git-path objects)
    ignored_stamps >"$job/ignored-before"
    if [[ $ws == copy && -s $job/before ]]; then
        before=$(<"$job/before")   # a resumed copy: the patch covers every run of the job
    else
        before=$(snapshot "before-$$") || die "could not record the files before the run"
        echo "$before" >"$job/before"
    fi
    # What the run may not change. agy's own editing tools work outside its shell sandbox, so the
    # limits are mounts, which hold for every tool.
    made_claude=0 made_mcp=0 child=
    trap clean_up EXIT
    if [[ $level == review ]]; then
        printf '%s\0' "$work" >"$job/readonly"
    else
        # Claude Code runs hooks and servers from these, so Gemini must not be able to create them either
        [[ -e $work/.claude ]] || { mkdir "$work/.claude" && made_claude=1; }
        [[ -e $work/.mcp.json || -L $work/.mcp.json ]] || { echo '{"mcpServers":{}}' >"$work/.mcp.json" && made_mcp=1; }
        { printf '%s\0' "$work/.git"
          find "$work" -path "$work/.git" -prune -o \( -name .claude -o -name .mcp.json \) -print0
          [[ $ws == copy ]] || ignored | while IFS= read -rd '' f; do printf '%s\0' "$work/${f%/}"; done
        } | sort -zu >"$job/readonly"
    fi

    local net="You have no network access." scope="Change only what the task names." hidden='' settings prompt start
    [[ -z $sites ]] || net="The only sites you can reach are: $sites."
    [[ $level == edit ]] || scope="The project is read-only. Put scratch files in /tmp."
    [[ ! -s $job/mask ]] || hidden="
- These files are withheld, and trying to open one with your file tools ends the run: $(tr '\0' ' ' <"$job/mask")"
    prompt="$(cat "$brief")

How this run works:
- $scope
- $net Do not commit, push or post anything.
- Never ask to bypass the sandbox: nobody can approve it, and asking ends the run. If something is refused, say so and carry on with the rest.$hidden"
    [[ ! -s $job/skills.txt ]] || prompt+="
- Use these skills where they fit: $(sed 's#.*/##' "$job/skills.txt" | paste -sd, | sed 's/,/, /g'). The task above wins if they disagree."
    settings=$(jq -cn --arg s "$sites" '{enableTerminalSandbox: true, toolPermission: "proceed-in-sandbox",
        permissions: {allow: ($s | split(",") | map(select(. != "") | "read_url(\(.))"))}}')
    mkdir -p "$agy_home/brain" "$agy_home/conversations" "$agy_skills"
    [[ -z $resume ]] || mv "$job/result.json" "$job/result-$(date +%s).json"
    start=$SECONDS
    # Hide the repository's agy hooks (they run outside the sandbox), the secrets, other jobs' transcripts,
    # Claude's own folder (skills, transcripts, settings) and the real /tmp. Tokens in the environment stay out because of env -i. The process namespace ends
    # everything Gemini started when agy ends, and the lock stays held until then.
    # shellcheck disable=SC2016
    unshare -m -p -f --kill-child --mount-proc bash -c '
        set -e; job=$1 work=$2 agy_home=$3 agy_skills=$4 claude_home=$5; shift 5
        while IFS= read -rd "" f; do
            [[ ! -f $work/$f ]] || { mount --bind "$job/empty" "$work/$f"; mount -o remount,ro,bind "$work/$f"; }
        done <"$job/mask"
        while IFS= read -rd "" p; do
            [[ -L $p ]] || { mount --rbind "$p" "$p"; mount -o remount,ro,bind "$p"; }
        done <"$job/readonly"
        for d in .agents .agent _agents _agent .gemini; do
            [[ ! -d $work/$d ]] || { mount --bind "$job/none" "$work/$d"; mount -o remount,ro,bind "$work/$d"; }
        done
        mount --bind "$job/skills" "$agy_skills"; mount -o remount,ro,bind "$agy_skills"
        for d in brain conversations; do mount --bind "$job/$d" "$agy_home/$d"; done
        for d in "$claude_home" "$HOME/.claude"; do
            [[ ! -d $d ]] || { mount --bind "$job/none" "$d"; mount -o remount,ro,bind "$d"; }
        done
        [[ ! -f $HOME/.claude.json ]] || { mount --bind "$job/empty" "$HOME/.claude.json"; mount -o remount,ro,bind "$HOME/.claude.json"; }
        # Claude Code saves .claude.json by replacing it, which drops a mount on the file itself. So the home
        # folder is rebuilt without that name.
        mount --rbind "$HOME" /tmp; mount -t tmpfs -o mode=700 tmpfs "$HOME"; shopt -s dotglob nullglob
        for f in /tmp/*; do
            n=$HOME/${f##*/}
            if [[ ${f##*/} == .claude.json* ]]; then continue
            elif [[ -L $f ]]; then cp -P "$f" "$n"
            elif [[ -d $f ]]; then mkdir "$n"; mount --rbind "$f" "$n"
            elif [[ -f $f ]]; then : >"$n"; mount --bind "$f" "$n"; fi
        done
        mount -t tmpfs -o mode=1777 tmpfs /tmp
        cd "$work"
        exec env -i HOME="$HOME" PATH="$PATH" LANG=C.UTF-8 HTTPS_PROXY="${HTTPS_PROXY:-}" NO_PROXY=localhost,127.0.0.1 \
            SSL_CERT_FILE="${SSL_CERT_FILE:-}" agy --no-server "$@"
    ' _ "$job" "$work" "$agy_home" "$agy_skills" "$claude_home" -p "$prompt" --model "$model" --mode accept-edits --settings "$settings" \
        --output-format stream-json --print-timeout "$limit" ${conversation:+--conversation "$conversation"} \
        </dev/null >"$job/events.ndjson" 2>"$job/stderr.txt" &
    child=$!
    wait "$child"; rc=$?; child=
    clean_up; trap - EXIT

    after=$(snapshot "after-$$") || {
        after=$before rc=99
        echo "gemini.sh: the changes could not be recorded; look at $work" >>"$job/stderr.txt"
    }
    snap_diff --binary >"$job/changes.patch"
    ignored_stamps | comm -z13 "$job/ignored-before" - | sed -z 's/^[^ ]* //' >"$job/ignored-new"
    jq -Rn '[inputs | fromjson? | objects]' "$job/events.ndjson" | jq \
        --argjson exit "$rc" --argjson seconds "$((SECONDS - start))" --arg job "${job##*/}" --arg folder "$job" \
        --arg work "$work" --arg level "$level" --arg workspace "$ws" --arg old "$conversation" --rawfile err "$job/stderr.txt" \
        --slurpfile changed <(snap_diff --name-only -z | json_list) \
        --slurpfile ignored_new <(json_list <"$job/ignored-new") --slurpfile withheld <(json_list <"$job/secrets") --rawfile skills "$job/skills.txt" '
        (map(select(.event == "result").result) | last // {}) as $r
        | (map(select(.event == "step_update").step_update | select(.step_type == "tool" and .state == "ERROR").tool_info
            | {tool: .name, error: (.error.message // "" | .[0:300])})) as $errors
        | ($err | test("auto-denied")) as $denied
        | {ok: ($exit == 0 and $r.status == "SUCCESS" and (($r.response // "") | test("\\S")) and ($denied | not)),
           job: $job, level: $level, workspace: $workspace, work: $work, status: ($r.status // "NONE"), exit: $exit,
           answer: ($r.response // ""), denied: $denied, tool_errors: $errors, changed: $changed[0],
           new_ignored_files: $ignored_new[0], withheld: $withheld[0], skills: ($skills | split("\n") | map(select(. != ""))), patch: ($folder + "/changes.patch"),
           seconds: $seconds, tokens: ($r.usage.total_tokens // null), conversation: ($r.conversation_id // ($old | select(. != "")) // null),
           stderr: ($err | .[0:600])}' | tee "$job/result.json"
    [[ $(jq -r .ok "$job/result.json") == true ]]
}

case ${1:-} in
    run) shift; run "$@" ;;
    login) login ;;
    code) code "${2:?code needs the code}" ;;
    *) sed -n '2,12s/^# \{0,1\}//p' "${BASH_SOURCE[0]}"; exit 2 ;;
esac
