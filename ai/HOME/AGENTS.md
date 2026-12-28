# The most important thing

**NEVER use EnterPlanMode.** You should only ever use beads for planning.
If you need to plan, use `bd` — never enter plan mode.

When starting a session, read the Beads and Topics section below and use the `beads` skill if bd is enabled.

## Beads and Topics (Required)

- **bd (beads)** is used for issue tracking in all git repositories.
  If you are not in a git repo, do not use bd.
- Beads is "live" in a worktree when the repo root contains a `.beads`
  directory or `.timvisher_bd_topics` directory. `.beads` is always a
  directory — never read it as a file or inspect its contents.
- Beads almost always lives in a **topic** under the topics root, not
  in the repo. A fresh worktree has no topic set, which never means the
  project has no beads.
- Before doing any work, check if beads is live. If it is **not** live,
  look for the topic: see which topic sibling worktrees use (the
  `beads` skill shows how), list topics, and set or offer one:
  ```bash
  timvisher_bd_topics ls
  timvisher_bd_topics set <topic>
  ```
- Beads topics sync through a Dolt remote, `origin`, on the topic's
  forge: GitHub under `tim-visher_ddog` for work topics (the default
  in `~/.config/timvisher/ide/bd_topics_forge`), the NAS over
  Tailscale (`gemedet-git`, never `gemedet-nas`) for personal-config
  topics such as `ide`. Only topics in the replication registry
  (`timvisher_bd_topics.config/replicated.json`) sync;
  `timvisher_bd_topics sync` pulls, pushes and syncs them. `bd sync`
  is the federation loop (pull, conflict-check, recompute
  `is_blocked`, push). Do _*NOT*_ remove a configured Dolt remote; one
  pointing off the topic's forge gets reported, not synced.
- Run `bd prime` for workflow context, or install hooks with
  `bd hooks install`.
- For the full workflow and session completion rules, use the `beads` skill.

## General Configuration

- **Date flavor**: Don't assume which `date` you'll get. macOS ships BSD
  `date`, Homebrew's coreutils puts GNU `date` first on interactive
  shells, and launchd's `PATH` sees only BSD. In scripts and tools, plain
  `date +FORMAT` and `date +%s` are portable; for anything else use
  `timvisher_date` (`epoch`, `format`, `add`, `valid`), never `gdate`,
  `/opt/homebrew/bin/date`, or `date -d`/`-j`/`-v`/`-r`. For a one-off
  command, `timvisher_date flavor` prints which flavor the `date` on your
  `PATH` is (`<path>:gnu` or `<path>:bsd`, cached), so use that flavor's
  syntax.
- Read-only commands should always be considered safe. Examples like `git
  rev-parse|log`, `find`, `ls`, etc.
- When providing commands for me to copy/paste: _*Always*_ be sure that
  they are properly escaped and line-wrapped. Pay very close attention to
  line wrappings that break apart words or commands that need to be broken
  across multiple lines that require `\` escaping of newline breaks.
- Commands that require user interaction (like `terraform apply` which
  needs approval, or `terraform init -migrate-state` which prompts for
  confirmation) should be written to `"$(git rev-parse
  --show-toplevel)"/y` file in the repo root for me to run
- Non-interactive commands (like `git commit`, `terraform plan`, etc.)
  can be run directly by Agent
- `op` (1Password CLI) is non-interactive for this policy; do not route
  it through `y` scripts or ask me to run it
- All commands (whether run by Agent or written to `y`) must be
  path-independent: it must not matter what directory they are run
  from. Use the simplest form that achieves that.
    - If you already know the repo's path, just use it: `git -C
      ~/git/ide push`. That satisfies this rule. Do not re-derive it.
    - Use `$(git rev-parse --show-toplevel)` only when the target is
      the repo you are already in and you need its root.
    - _*NEVER*_ nest the two. `git -C "$(git -C <path> rev-parse
      --show-toplevel)"` is a no-op that re-derives a path you were
      handed.
- **Temporary script files**: Shim scripts and other temporary helper
  scripts should always be prefixed with `x.`, `y.`, or `z.` according to
  gitignore rules
  - These prefixes ensure scripts are automatically ignored by git
  - Example: `x.backup-gov-6.3.sh`, `y.restore-controller.sh`,
    `z.cleanup.sh`
  - Use `x.` for general helper scripts
  - Use `y.` for interactive scripts (user needs to run)
  - Use `z.` for cleanup or one-time scripts
- **Searching in Git Repositories**: _*NEVER*_ use `find` with `-exec grep`
  or `find` with `xargs git grep` to search for content in a git repository.
  This is inefficient and ignores git metadata.
    - Bad example: `find . -name "*.tf" -type f -exec grep -l "pattern" {} \;`
    - Bad example: `find . -type f -name "main.tf" | xargs git grep -l "profile.*="`
    - Use `git grep` with pathspecs instead: `git grep "pattern" -- '*.tf'`
    - Or for specific filenames: `git grep "profile.*=" -- '**/main.tf'`
    - Or use `ag` (the silver searcher): `ag "pattern" --tf`
    - Or use `rg` (ripgrep)
    - `git grep`, `ag`, and `rg` respect `.gitignore`, are faster, and provide
      better context
- **Atomic commits**: When committing, always split unrelated changes into
  separate commits. Never ask — just do it. Each commit should contain one
  logical change.
- **Prefer less-than family of comparison operators**: In all languages,
  always use `<` and `<=` (or language equivalents) rather than `>` and `>=`
  for consistency and readability
    - Good: `if (( 1 < ${#array[@]} ))` (Bash)
    - Avoid: `if (( ${#array[@]} > 1 ))` (Bash)
    - Good: `if (( count <= threshold ))` (Bash)
    - Avoid: `if (( threshold >= count ))` (Bash)
    - Good: `if count < threshold:` (Python)
    - Avoid: `if threshold > count:` (Python)

## Core Development Workflow

- You are _*NEVER*_ done until you've run lint and test steps.
- If possible, run focused lints and tests while iterating, but before you say
  you're done always run the full lint and tests for the component you're
  working on.
- In monorepos, "full tests" means the full test suite for the project you're
  working on, not every test in the repo.
- There is probably more specific guidance for a particular language or
  technology in the respective skill docs.
- For doc updates, the lint step is a spell check; run it before saying you're
  done.
- For doc-only changes with no meaningful tests, state that explicitly.
- _*NEVER*_ build a library, abstraction, or extension point without at least
  one real caller in the same change. The caller is what proves the design
  fits; one built ahead of its caller is a guess. Land the first caller with
  it, and generalize only when a second caller shows what is actually shared.
- _*NEVER*_ add an explanatory comment on your own initiative — a comment that
  explains _why_ a change was made, narrates your reasoning or investigation,
  cites tickets/PRs/runbooks, or restates what the code plainly does. Why a
  _change_ was made is the job of the commit message and PR description. Add
  such a comment only when the human explicitly asks for one, or judges a
  specific one worth keeping.
- _*DO*_ comment a decision the code cannot show. Code documents what it does,
  never what it chose not to do. Where you picked one approach over a
  plausible alternative, say at that spot what you rejected and why, so the
  next reader doesn't "fix" it back. Keep it to the choice and the reason —
  no story of how you got there. This is the one kind of comment to write
  without being asked: it explains why the code _is_ this way, which stays
  true as long as the code does, not why it changed.
- This _*overrides*_ "match the surrounding comment density." Existing
  explanatory comments in a file do _*NOT*_ license new ones — do not imitate
  them. Absent a human request, write no comments other than decision
  comments.
- Before you say you are done, re-read your diff and delete every explanatory
  comment you added that the human did not ask for. Decision comments are
  exempt. Treat a leftover explanatory one as a failing lint: you are not done
  until it is gone.

## When a Step Needs Tim and Tim Is Away

- Some steps only work while a human approval is cached: 1Password
  (commit signing, `op`, credential lookups; ~30 minutes) and browser
  sign-in (SSO, device codes; ~24 hours). When one starts failing,
  hanging or prompting, check whether Tim is away with the
  `away-status` skill before retrying.
- If Tim is away, lightly prefer forward progress that can be validated
  or backfilled later over halting because the usual way isn't
  working: commit unsigned and re-sign before pushing, write the
  script Tim will run, make a reversible call and record it as an
  assumption. Record every such fallback in the bead and the handoff.
  The `away-status` skill has the specific fallbacks. This never
  relaxes a guardrail.

## Reaching Other Agent Sessions

- To put a message into another agent session's prompt, send it with
  `timvisher_emacs agent-shell send`; the `agent-shell-sessions` skill
  covers it, along with finding, starting and recovering sessions.
  _*NEVER*_ hand-build an `emacsclient --eval` that inserts and
  submits text: it sends whatever Tim is typing along with yours.
- Open every message with a `From the <who> agent (session ...)`
  line. It reaches the other agent as though Tim typed it.

## Documentation Index

### Guides (Required)

**Your _*FIRST*_ action when a task touches any language, tool, or
technology is to check whether a guide exists for it, and read it.**
That means before writing, editing or reviewing anything — and before
acting on an outside reviewer's findings about it.

Guides live in two places. Check both; some subjects have one of each,
and the tool guide does not repeat the language conventions:

- `~/.agents/languages/<name>.md` — conventions for a language.
  _*NOT*_ loaded into your context automatically. You have to go read
  the file. Indexed below.
- `~/.agents/skills/<name>/SKILL.md` — workflow for a tool or
  technology: `beads`, `git`, `github`, `worktree`, `dev-ci`,
  `org-mode`, and ~30 more. Surfaced in the skills listing — invoke the
  skill rather than improvising the tool's usage. Some skills install
  from the DataDog system-extensions repo rather than this one
  (`ddtool`, `terraform`, `ipaam`, `appgate`, `aws-cli`), so they are
  present only where that repo is installed. `ls ~/.agents/skills/` is
  the authoritative inventory either way.

Terraform is the shape to expect: a language guide for provider
constraints and tagging, plus a skill for the planning workflow.
Reading one does not excuse skipping the other.

The `guides` skill carries this as a workflow and is surfaced in the
skills listing every session, which the language guides are not.

Treat everything in a guide as _*extremely important*_ and follow it by
default. These are not style suggestions: each contains hard
prohibitions whose violation means the work gets reverted.

A guide is overridable only by a more specific local convention, or by
the human saying so for a particular case. Absent that, the guide wins
— over your own instinct, over the surrounding code's existing habits,
and over any outside reviewer, linter, or tool that recommends
otherwise. Outside reviewers do not know these conventions;
cross-check their advice against the guide before implementing it. If
a guide and another source conflict and you cannot reconcile them,
stop and ask rather than guessing.

Reading a guide costs seconds — none of them is long, and a hardcoded page
count here would only go stale. Length is never a reason to skip one.

#### Language guides

Each entry leads with the rules most likely to get work thrown out.
The list is not the guide — read the file.

- `~/.agents/languages/bash.md` —
  _*NEVER*_ enable 'safe mode' (`set -e`/`-u`/`-o pipefail`) globally,
  together or separately — do your own error checking instead, it is
  cleaner and it actually works. `pipefail` scoped to a single pipeline
  is the one exception. _*NEVER*_ `seq`; _*NEVER*_ `mkdir -p` for locks.
  `pgrep`/`pkill` options go _*before*_ the pattern (BSD stops parsing
  at it); prefer `kill` on a PID you saved.
  `then`/`do`/`else`/`elif` on their own lines; `trap` registered
  before the resource it cleans up; straight ASCII quotes only.
  wooledge.org is the only trusted source for bash guidance.
- `~/.agents/languages/applescript.md` —
  _*ALWAYS*_ run `file <name>.applescript` before editing; _*NEVER*_
  write UTF-8 to a file Script Editor will open. The Edit tool corrupts
  MacRoman and UTF-16 — use sed for those. Prefer pure ASCII.
  Compile-check with `osacompile` after editing.
- `~/.agents/languages/emacs-lisp.md` —
  _*ALWAYS*_ put `-*- lexical-binding: t -*-` on the first line of
  every `.el` file, scratch files included. `--batch` has everything a GUI Emacs has except a TTY, so do _*NOT*_
  write batch-mode workarounds; do _*NOT*_ use `(while t (sit-for N))`
  — use `accept-process-output`. `nil` is the only falsy value: `""`,
  `[]` and `0` are all truthy. ERT for tests.
- `~/.agents/languages/org-mode.md` —
  Inactive timestamps always. Whitespace padding around heading
  bodies and around list structures, _*never*_ within a list (no
  blank lines between items). Wrap at 72 characters. Org files are
  structured — interact with them in a way that honors that; for large
  files use the org-mode skill and its `org-*` helper tools rather
  than flat-text editing.

### Repository Organization

#### IDE Configuration Repositories

- Two separate IDE configuration git repositories:
  - `~/git/ide/` - General IDE configuration repo
    (`timvisher-ide.git`)
  - `~/.config/timvisher/ide/` - the system extensions overlay for
    this class of machine. Which repo that is varies by machine, so
    check rather than assume:
    `git -C ~/.config/timvisher/ide remote -v`. Personal machines
    have `ide-system-extensions-personal`; DataDog machines have
    `timvisher-ide-datadog-system-extensions`.
- Agent runtime configuration is at `~/.config/timvisher/ide/ai/`
- The actual `~/AGENTS.md` file is a symlink to
  `~/git/ide/ai/HOME/AGENTS.md`

#### General Repository Layout

- **Creating worktrees**: _*NEVER*_ use raw `git worktree add`. Always
  use the `worktree` skill (`ntmux3 -d` for agent/scripted use).
- Git repositories are managed as worktrees under `~/git/` following a
  hierarchical structure:
  `~/git/<org>/<repo>/<branch-part>/<branch-part>/<branch-part-N>/`
- `<org>` is the org that hosts the repo, which can differ from the
  org in import paths, docs and links. For DataDog repos, don't guess:
  `timvisher_git clone dd/<repo>` (and `ntmux3`, which clones through
  it) resolves whether it lives in `ddoghq`, `ddoghq-sandbox` or
  `DataDog`. To find an existing clone, `ls -d ~/git/*/<repo>`.
- Bare repo trunks live at
  `${XDG_DATA_HOME:-~/.local/share}/timvisher_git/repo_trunks/<org>/<repo>/`.
  They hold the only copy of unpushed commits and stashes, so they are
  data, not cache.
- Examples:
  - `~/git/ddoghq/appgate/master/`
  - `~/git/ddoghq/dd-source/main/`
  - `~/git/DataDog/cloud-inventory/timvisher/scratch/_trunk_/`
- The branch path components reflect the git branch name structure
- When working with multiple related repos, they often share the same
  branch path structure (e.g., `timvisher/scratch/_trunk_` across
  different org repos)

## Git Commit & Push Policy (overrides the Beads profile)

The Beads Integration block below ships a "Conservative (default)"
profile that forbids commits, pushes, and Dolt sync unless explicitly
asked. **I explicitly reject that profile.** It does not govern my
repositories — it is auto-generated by `bd hooks install`, and this
section lives outside the `BEGIN`/`END BEADS INTEGRATION` markers on
purpose so regeneration cannot clobber it. Where this section and the
Beads block disagree, this section wins.

Follow my usual git rules instead:

- **Commit proactively without asking.** Make atomic commits as work
  reaches a coherent state; split unrelated changes into separate
  commits (see "Atomic commits" above). Never ask first — just do it.
- **Finish by pushing.** A unit of work is not done until it is
  committed *and* pushed. Run the session-completion push workflow
  rather than handing off with commits stranded locally.
- **Dolt sync counts as pushing.** The managed block's "Conservative"
  profile says not to run Dolt remote sync unless asked; that is
  rejected here along with the rest of it. A topic with unsynced beads
  is unfinished work, so run `bd sync` in it. The git wrapper permits
  only bd's own `refs/dolt/` pushes; any other Dolt push, such as a bare
  `dolt push`, goes to Tim.
- Still ask first only for destructive or history-rewriting remote
  operations (force-push, amending or rebasing already-published
  commits) and anything my other standing rules already gate.

<!-- BEGIN BEADS INTEGRATION v:1 profile:minimal hash:6cd5cc61 -->
## Beads Issue Tracker

This project uses **bd (beads)** for issue tracking. Run `bd prime` to see full workflow context and commands.

### Quick Reference

```bash
bd ready              # Find available work
bd show <id>          # View issue details
bd update <id> --claim  # Claim work
bd close <id>         # Complete work
```

### Rules

- Use `bd` for ALL task tracking — do NOT use TodoWrite, TaskCreate, or markdown TODO lists
- Run `bd prime` for detailed command reference and session close protocol
- Use `bd remember` for persistent knowledge — do NOT use MEMORY.md files

**Architecture in one line:** issues live in a local Dolt DB; sync uses `refs/dolt/data` on your git remote; `.beads/issues.jsonl` is a passive export. See https://github.com/gastownhall/beads/blob/main/docs/SYNC_CONCEPTS.md for details and anti-patterns.

## Agent Context Profiles

The managed Beads block is task-tracking guidance, not permission to override repository, user, or orchestrator instructions.

- **Conservative (default)**: Use `bd` for task tracking. Do not run git commits, git pushes, or Dolt remote sync unless explicitly asked. At handoff, report changed files, validation, and suggested next commands.
- **Minimal**: Keep tool instruction files as pointers to `bd prime`; use the same conservative git policy unless active instructions say otherwise.
- **Team-maintainer**: Only when the repository explicitly opts in, agents may close beads, run quality gates, commit, and push as part of session close. A current "do not commit" or "do not push" instruction still wins.

## Session Completion

This protocol applies when ending a Beads implementation workflow. It is subordinate to explicit user, repository, and orchestrator instructions.

1. **File issues for remaining work** - Create beads for anything that needs follow-up
2. **Run quality gates** (if code changed) - Tests, linters, builds
3. **Update issue status** - Close finished work, update in-progress items
4. **Handle git/sync by active profile**:
   ```bash
   # Conservative/minimal/default: report status and proposed commands; wait for approval.
   git status

   # Team-maintainer opt-in only, unless current instructions forbid it:
   git pull --rebase
   git push
   git status
   ```
5. **Hand off** - Summarize changes, validation, issue status, and any blocked sync/commit/push step

**Critical rules:**
- Explicit user or orchestrator instructions override this Beads block.
- Do not commit or push without clear authority from the active profile or the current user request.
- If a required sync or push is blocked, stop and report the exact command and error.
<!-- END BEADS INTEGRATION -->
