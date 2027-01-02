# claude-agents

One place for the Claude Code subagents and delegation rules I use everywhere, so that local
sessions and cloud sessions do not drift apart.

Work is split between two tiers of model. Delegated work that the upper tier reads before anything
rests on it (searching, running tests, carrying out a fully specified plan) runs on the lower tier.
Anything nobody checks afterwards (planning, root-causing, design, review) stays on the upper tier.
The main session's model sets the tiers: on Mythos the split is Mythos and Opus, on Fable it is
Fable and Opus, and on Opus or any other model it is Opus and Sonnet.

## What is here

| Path | What |
|---|---|
| `agents/Explore.md` | Replaces the built-in Explore agent. Lower tier, medium effort, read-only. |
| `agents/test-runner.md` | Runs checks and reports failures; never fixes. Lower tier, low effort. |
| `agents/implementer.md` | Carries out a fully specified plan. Lower tier, high effort. |
| `agents/reviewer.md` | Reviews changes against their plan. Upper tier, xhigh effort, read-only. |
| `agents/analyst.md` | Other work that judges: planning, diagnosis, verifying, scoring, synthesis. Upper tier, xhigh effort, read-only. |
| `delegation.md` | Rules for the delegating agent: what goes to which agent, on which model. |
| `mirror.md` | Rules for repositories whose home is GitLab and whose GitHub copy is a mirror: branch, pull request, never push to or merge on GitHub `main`. |
| `disclosure.md` | Rules for what is committed and posted to GitHub and GitLab: proofread it, strip any Claude header, footer or trailer the harness added, and end pull request descriptions with an AI-assistance disclosure line instead. |
| `build-less.md` | Rules for building: the working agreement once an idea is decided (say it back, recommend, then execute and report), and for adding code, check whether it needs to exist, is already here, or comes from the platform or a current dependency, then write the smallest version that works. Also for unpushed work: check for it before reporting work as done, and before archiving or deleting a session. |
| `skills.md` | Rules for calling skills: a table of triggers (UI work, building something whose shape is not settled, bugs, finishing work, file formats, Cloudflare and AWS, and so on) and the skill each one must call before anything else, because a skill's description alone is easy to skim past. It also lists the skills that are not to be called unprompted because they clash with the other rules files. |
| `skills/gemini/` | Skill and launcher for handing a job to Gemini through Google's `agy` command: Claude picks the workspace and the permissions, and the launcher contains the job. `approved-skills.txt` lists the skills Gemini may be given. A skill with the line `<!-- sharing: claude-only -->` in its `SKILL.md` is private, and the launcher refuses any repository that holds one. Cloud sessions only. |
| `cloud/setup-script.sh` | Setup script for a cloud environment; fetches this repository, runs the installer and installs `agy`. |
| `cloud/install.sh` | Installs the agents, the five rules files, the skills and `cloud/settings.json` into a cloud VM's `~/.claude`, and adds Cloudflare's skills plugin. |
| `cloud/test.sh` | Offline tests for the cloud scripts. Run it after any change; it also checks that `cloud/files.txt` lists every agent, which the last fetch route depends on. |
| `bin/check-setup` | Shows what is installed and which model and effort each agent of a session ran on. |
| `bin/sync-to-repo` | Copies the agents and rules into another repository instead (the alternative cloud route). |

## Local setup

1. Link the agents into the user configuration. Link the `agents/` folder, not the repository
   root:

   ```sh
   ln -sn ~/projects/claude-agents/agents ~/.claude/agents
   ```

   `-n` makes a second run fail instead of putting a link inside `agents/` itself. If
   `~/.claude/agents` already exists as a folder, move its files into `agents/` here first.

2. Import the rules from `~/.claude/CLAUDE.md`, each on a line of its own:

   ```
   @~/projects/claude-agents/delegation.md
   @~/projects/claude-agents/mirror.md
   @~/projects/claude-agents/disclosure.md
   @~/projects/claude-agents/build-less.md
   @~/projects/claude-agents/skills.md
   ```

3. In `~/.claude/settings.json`, make Sonnet the default for delegated agents, give it an effort
   level for agents that set none, and keep copies of the rules that `bin/sync-to-repo` put in a
   repository from loading a second time:

   ```json
   {
     "env": { "CLAUDE_CODE_SUBAGENT_MODEL": "sonnet" },
     "modelSettings": { "claude-sonnet-5-5": { "effortLevel": "xhigh" }, "claude-sonnet-5-6": { "effortLevel": "xhigh" } },
     "claudeMdExcludes": ["**/.claude/rules/delegation.md", "**/.claude/rules/mirror.md", "**/.claude/rules/disclosure.md", "**/.claude/rules/build-less.md", "**/.claude/rules/skills.md"]
   }
   ```

   If the file already has an `env` or `modelSettings` object (`/effort` creates `modelSettings`),
   add these entries inside it: a second key of the same name replaces the first, which would
   discard the levels saved for other models.

Restart Claude Code after this setup. A session that was already running may pick up the variable
and the agent files, but it keeps the effort levels it read at startup. `/context all` lists the
memory files that loaded, the import among them. `/tasks` shows the model of each running
subagent, and `/workflows` the model of each workflow agent. `bin/check-setup` prints the model
and effort every agent of the current session ran on.

## Cloud sessions

A cloud session runs in a new VM on a fresh clone and sees nothing in your `~/.claude`.

The setup script fetches this repository from GitLab without credentials, so the repository has
to be public there, with the `cloud/` folder on `main`, before the script is pasted anywhere.
This prints the file list once it is:

```sh
curl -fsSL https://gitlab.com/nicholaskmitchell/claude-agents/-/raw/main/cloud/files.txt
```

Each cloud environment you use (claude.ai/code, in the environment's settings) then needs two
things, with its network access left at Trusted (the default) or set to Full:

1. **Environment variables**: add `CLAUDE_CODE_SUBAGENT_MODEL=sonnet`. A value for it in a
   settings file is not applied in a cloud session.
2. **Setup script**: paste in the contents of `cloud/setup-script.sh`. When the environment is
   built, it fetches this repository and runs `cloud/install.sh`, which copies the agents to
   `~/.claude/agents`, the five rules files to `~/.claude/rules/` and the skills to
   `~/.claude/skills/` inside the VM, and merges
   `cloud/settings.json` into the VM's `~/.claude/settings.json`. That file holds the effort level
   for Sonnet agents that set none, and turns off the attribution lines Claude Code adds to
   commits and pull requests; take the `attribution` block out if you want those lines.

   It then runs `claude plugin marketplace add cloudflare/skills` and
   `claude plugin install cloudflare@cloudflare`, which are the two commands in
   [Cloudflare's agent setup](https://developers.cloudflare.com/agent-setup/prompt.md). They give
   the VM Cloudflare's skills (Workers, Wrangler, Durable Objects and others). The plugin also
   registers Cloudflare's MCP server, but that one signs in through a browser, which a cloud session
   does not have, so its tools stay unavailable. A failure here does not fail the install; it shows
   as `cloudflare=failed` (or `no-claude`) in `~/.claude/claude-agents.status`.

   Last, it runs Google's own installer for `agy`, the command the `gemini` skill uses. Nothing
   signs in at this point: each new session asks you to sign in the first time it needs Gemini.
   Never put agy's sign-in file in the script or in this repository, which is public.

The environment keeps the result for about a week and runs the script again only when its text
changes. To pick up a change sooner: push it to GitLab, wait two minutes
(gitlab.com can serve the previous version of a file for that long), change the
`rev:` number in the pasted script, and start a new session. A session that is already open keeps
what it started with. If the script cannot fetch or install the files, it leaves a note that
tells every session so, with the exit code of each route it tried.

To check a cloud session, have it start an agent or two, and then run:

```sh
curl -fsSL https://gitlab.com/nicholaskmitchell/claude-agents/-/raw/main/bin/check-setup | python3 -
```

The main session's own effort is not set by any of this: a cloud session starts at its model's
default unless you choose a level there.

If `bin/check-setup` shows `saved efforts {}` in a cloud session although the install status says
`ok`, something rewrote the VM's `~/.claude/settings.json` after the setup script ran. Claude Code
2.1.289 contains a feature that can do this: when a cloud session is started from a machine whose
user settings hold a `permissions` block or one of a few display settings, it copies those into
the VM as a new settings file.

This route depends on the VM reading its own `~/.claude`. The documentation does not promise
that, but it worked when checked on Claude Code 2.1.289 in October 2026: the fetch used the git
route, and the agents and the rules loaded. If it stops working, the alternative is to commit
copies into each repository that is used from the cloud:

```sh
bin/sync-to-repo ~/projects/some-repo
bin/sync-to-repo --check ~/projects/some-repo   # exit 1 if a copy is missing or has drifted
```

The copies land in `.claude/agents/` and `.claude/rules/`. Edit the files here, never
the copies: a repository's own copy of an agent wins over the one in `~/.claude`, in local
sessions too, and the next sync replaces whatever the copy contained. After changing a file here,
run the script again for every repository that has copies, and read `git diff` there before
committing. A file deleted or renamed here is not removed from those repositories: delete the old
copy by hand. Use one route or the other for a given repository; with both, a cloud session loads
the rules twice.

## How Claude Code behaves (checked against 2.1.289, and against 2.1.322 for the model names)

- `CLAUDE_CODE_SUBAGENT_MODEL` is a default, not an override. The order is the per-call `model`,
  then the agent file's `model`, then the variable, then the caller's model. Do not set
  `CLAUDE_CODE_SUBAGENT_MODEL_FORCE`: it disables the first two.
- The built-in Explore and Plan agents say `model: inherit`, so the variable does not move them.
  `agents/Explore.md` is what puts exploration on the lower tier. Plan stays on the main model.
- The agent files cannot see the main session's model, so on their own they give the split for an
  Opus main session: the lower-tier agents say `model: sonnet`, and `reviewer` and `analyst` say
  `model: inherit`, which follows the main model past the variable (on 2.1.322, Plan ran on Opus
  with the variable set to `sonnet`). Everything else rests on the main agent following
  `delegation.md`: on Mythos or Fable it passes `opus` to the lower-tier agents, and on any other
  model (Sonnet, Haiku) it passes `opus` to `reviewer` and `analyst`. Before the tiers,
  `reviewer`'s file pinned Opus, so on those other models the old split now depends on that rule.
- The model aliases are `sonnet`, `opus`, `haiku` and `fable` (with `best`, `opusplan` and the
  `[1m]` forms); there is no `mythos` alias, and the Agent tool's `model` takes only those four.
  So no Agent tool call can name Mythos, and `model: inherit` in an agent file is what puts
  `reviewer` and `analyst` on it without pinning one model version. That is why upper-tier work
  goes to `analyst` rather than to `general-purpose` with a model.
- The variable is also the default for workflow agents, so a workflow stage that should run on
  Opus has to say so.
- An agent that sets no `effort` runs at the level chosen for the session with `--effort` or
  `/effort <level>`, if there is one. Otherwise it runs at the level saved for its own model (the
  `modelSettings` entries above), not at the main session's, and failing that at its model's default
  (medium). `CLAUDE_CODE_EFFORT_LEVEL` overrides all of this and the agent files' `effort` too, so
  leave it unset.
- Those `modelSettings` entries are the levels `/effort` saves for Sonnet 5.5 and 5.6. A main
  session switched to Sonnet starts at its model's entry, and `/effort <level>` typed while on that
  model overwrites it. Each names one model version: add an entry when `sonnet` starts to resolve
  to a newer model.
- Native builds have no separate Grep and Glob tools; searching goes through Bash. The names stay
  in the `tools` lists for builds that do have them, and are ignored where they do not exist.
- Frontmatter keys must be spelled exactly (`disallowedTools`, `omitClaudeMd`). A misspelled key or
  an unknown tool name is ignored without a warning.

## Licence

MIT. See `LICENSE`.
