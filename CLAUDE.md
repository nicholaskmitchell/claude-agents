## Build less

Before adding code, stop at the first step that settles it:
1. Does it need to exist? If the task doesn't call for it, don't build it. Ask if unsure.
2. Is it already here? Search the repo for a function, type or helper that does it.
3. Does the language or platform already do it? Prefer the stdlib and native APIs.
4. Does a dependency we already have do it? Never add a new dependency without asking.
5. Can it be a few lines inline instead of a new abstraction?
6. Only then write the smallest version that works.

Never cut: input validation, error handling, security checks, accessibility, tests for changed behaviour.

No speculative config, flags, interfaces or layers "for later". One implementation until a second real caller exists.

Mark any deliberate shortcut with a `shortcut:` comment saying what was skipped and why.

Before finishing, reread the diff and delete anything the task didn't need.
