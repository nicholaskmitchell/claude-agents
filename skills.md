## Skills

A skill's description is easy to skim past, so these triggers are rules. The table holds the triggers that are easiest to miss; it is not the whole list. Check each request against the table, and also against every skill in the available-skills list. If a skill outside the table looks as if it might be relevant, call it: use your best judgement, and lean towards calling it, because a skill that turns out not to apply costs a few seconds and a missed one costs the work. When a skill matches and is listed, call it with the Skill tool as your first action: before replying, searching, reading code or asking a question. Do not decide the task is too small to bother; the skill decides how much of itself to use. If a skill is not in the list, carry on without it. If you think a match does not apply, say so in one line.

| When | Skill |
|---|---|
| Frontend or UI work of any kind: building, redesigning, critiquing, polishing or fixing a website, page, component, dashboard, form or native screen; UX copy, accessibility, responsive behaviour, design systems | `impeccable` |
| Anything visual for me: nicholaskmitchell.com, my apps (Smylte, Søren, Frettir, Varde), "in my style" | `nkm-design`, as well as `impeccable` for UI |
| Working out what to build or design: I say "brainstorm", or bring a feature, product or design whose shape is not settled | `brainstorming` |
| An approved design or spec for a multi-step task, before touching code | `writing-plans` |
| Any bug, test failure or unexpected behaviour, before proposing a fix | `systematic-debugging` |
| About to say work is done, fixed or passing, and before a commit or pull request | `verification-before-completion` |
| Review feedback has arrived on my work, before acting on it | `receiving-code-review` |
| Reviewing someone else's pull request, merge request or a branch diff | `mr-review` |
| Auditing a whole repository or a large subsystem | `audit-sweep` |
| A security scan or review of code | `claude-security` |
| Designing a backend component (endpoint, worker, CLI, consumer, cron) | `backend-design:design`, and the matching `backend-design` skill for schema, migration, query, auth or security work |
| Any Cloudflare product (Workers, Wrangler, Durable Objects, and so on) | the matching `cloudflare` skill, such as `workers-best-practices` |
| Any AWS service | the matching `aws-core` skill |
| Any chart, graph or dashboard, before writing its code | `dataviz` |
| A .docx, .pdf, .pptx, .xlsx, .odt or Anki deck | `docx`, `pdf`, `pptx`, `xlsx`, `odt` or `anki` |
| The Claude or Anthropic API or SDK | `claude-api` |
| Research that needs several sources compared | `deep-research` |
| I ask for Gemini, or for a second opinion from another model; before any use of `agy`; or a risky change (sign-in, encryption, deleting or migrating data, concurrency) has just been finished | `gemini` |
| The origin of a word | `etymology-explorer` |

`brainstorming` is for deciding what to make. It does not apply to thinking out loud about ideas, philosophy or how something works: there, engage with me directly and call no skill. It also does not apply to small, reversible tasks (a fix, a rename, a one-file change); do those and say what you did.

Do not call these unless I ask for them by name: `requesting-code-review`, `subagent-driven-development`, `dispatching-parallel-agents` and `executing-plans` (they pick their own agents and models, which `delegation.md` decides), `finishing-a-development-branch` (it offers a local merge, which `mirror.md` forbids on a mirrored repository), `test-driven-development` and `using-git-worktrees`.
