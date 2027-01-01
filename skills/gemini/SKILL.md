---
name: gemini
description: Use in a cloud session when a risky change has just been finished (sign-in, encryption, deleting or migrating data, concurrency), or the user asks for Gemini, agy, Antigravity or a second opinion from another model. Also for signing in to agy, and for a Gemini job that failed or came back empty.
---

# Gemini

You are the orchestrator. Gemini does a job you define, in a workspace and with permissions you choose. You check the result, and you alone commit, push and post. This is for cloud sessions; the launcher refuses to run where it cannot contain the job.

Always go through the launcher, never `agy` directly. By itself `agy` can leave its sandbox, runs a repository's `.agents/hooks.json` outside it, and passes your tokens on to its commands.

## When

- **A second review of a risky change**: without being asked, if `agy` is signed in. If it is not, offer it and carry on. This comes on top of `reviewer`, never instead of it.
- **Writing code**: when the user asks for it, from a plan with no decision left open and a test that settles it.
- **Front-end**: review only. Gemini never writes or changes interface code, styles or UX copy, even inside a larger job: split that part out and do it yourself. Ask it about bugs, accessibility, performance and behaviour.
- Planning, finding an unknown cause and the last review stay with you. So does any job that takes longer to explain and check than to do.

Never send, in a brief or a workspace: secrets, other people's personal data, or a security hole that is not yet fixed or disclosed. Google's staff may read what is sent.

A design system kept as a Claude artifact stays with Claude: send neither its contents nor a summary, and check the work against it yourself.

## Run a job

Write the brief to a file in your scratchpad, then start this with `run_in_background`. It prints one JSON object; if it refuses to start, the reason is in the error file and the JSON is empty.

```sh
bash ~/.claude/skills/gemini/gemini.sh run --brief /path/brief.md --level edit --dir /path/repo >/path/result.json 2>/path/error.txt
```

| Option | Choose |
|---|---|
| `--level review` | Reading, reviewing, answering, running tests. The project is read-only. |
| `--level edit` | Changing files and running tests. |
| `--workspace copy` (default) | Parallel jobs, risky or large edits, and reviews while anything else is editing. Edits come back as a patch. |
| `--workspace shared` | A small edit you want in place, or a review while nobody edits. One Gemini writes at a time, and you leave the folder alone until it ends. |
| `--committed` | Leaves your uncommitted changes out of the copy. Without it the copy includes them, and untracked files too. |
| `--base main` | The copy has two commits: where this work left `main`, and the files now. Tell Gemini to review `git diff HEAD~1`. By default the first commit is `HEAD`, so that command shows the uncommitted changes. |
| `--setup 'npm ci'` | Runs in the copy before Gemini starts, as you, with your network and tokens. Copies leave out ignored files such as `node_modules`. |
| `--sites pypi.org,files.pythonhosted.org` | Only when the job needs the network. Without it there is none. |
| `--skills FOLDER,FOLDER` | Gives Gemini skills from `approved-skills.txt`, by their base directories. See below. |
| `--resume JOB` | One follow-up in the same conversation and folder. Give `--brief` and `--level` again, and nothing about the folder. |

A brief holds: the goal, the files that matter, what to leave alone, the command that proves it works, and what the answer should contain. Gemini reads `AGENTS.md` but not `CLAUDE.md` or your rules, so include any that matter. For a review, ask for at most ten findings, each with a file, a line and a way to prove it, and leave out what you already found.

## Give it skills

Gemini has none of your skills unless you pass them, because the launcher hides `~/.claude`. It seldom needs more than two. The launcher accepts only the ones in `approved-skills.txt`, at the levels given there.

1. Read the skill's folder before you send it, every time. Look for secrets, personal details, confidentiality terms and licence limits. If something is doubtful, leave the skill out and ask the user.
2. To add a skill to the list, ask the user.
3. A skill whose `SKILL.md` has the line `<!-- sharing: claude-only -->` is private. So is one that says it is confidential, marked or not. Never send, quote, summarise or reword it. Once a session has used a private skill, do not use Gemini in that session again.

The launcher refuses a repository that holds a marked skill in any file, branch or stash. Do the work yourself then: do not copy files elsewhere to get round it. It sees only the history in this clone, and it cannot recognise private material in other words or another file: that is for you to catch.

## Check the result

1. `ok: false` means the job did not finish, whatever `status` says. `denied: true` means Gemini asked for something that was refused, which ends the run with an empty answer. Resume it once, saying what to avoid. Read `changed` even then, because edits made before that point stay, and in a shared folder the next patch covers only the next run.
2. Read the whole patch (the `patch` field) before you run any of it: your test runs have your tokens and network, and Gemini's did not. Read anything in `new_ignored_files` too, since no diff shows it. In a shared folder the changes are already live, so read them before any other command there.
3. Bring a copy's changes in with `git apply PATCH`. Without `--committed` it fits the files as they were, uncommitted changes included. With `--committed` it fits `HEAD`: `git apply --cached PATCH` and a commit keep it apart from your own changes, and then `git apply PATCH` brings it into your files, by hand if it clashes. Then run the tests yourself.
4. An answer is a claim. Prove each finding in the code before you act on it or pass it on, and tell the user how many held up.
5. Tell the user what Gemini did, what was `withheld`, and which `skills` it had. Ignored files never reach a copy and are not listed there.

A change Gemini wrote goes to `reviewer` like any agent's change. Gemini may be a second reviewer, never the only one for its own work.

## Limits that do not move

- Gemini never commits to the real repository, pushes, merges or posts.
- Never use `--dangerously-skip-permissions`, and never work around a refusal by running `agy` yourself.
- The launcher withholds files that look secret, by name and by well-known key formats. It cannot spot a password in ordinary code, nor, in a shared folder, a key that was once committed inside an ordinary file: use a copy for a repository where that happened.
- Gemini's quota is the user's own, shared with their chats (`agy usage --json`). Ask before an `agy` swarm. If quota runs out, use your own agents and say so: no retries, no smaller model, no AI credits.

Call the launcher yourself. Use a workflow only for a large job, because every workflow stage that runs Gemini also costs a Claude agent.

## Sign in

Exit status 3 means signed out. A link works for five minutes, so first ask the user whether they are ready. Then:

```sh
bash ~/.claude/skills/gemini/gemini.sh login        # prints the link; send it to the user
bash ~/.claude/skills/gemini/gemini.sh code 'CODE'  # the code they paste back
```

Never open, print, copy or commit agy's sign-in files. Until the user is ready, carry on without Gemini. Jobs stay in `~/gemini-jobs` until the machine is gone.

If `agy` is missing, install it with `curl -fsSL https://antigravity.google/cli/install.sh | bash`.
