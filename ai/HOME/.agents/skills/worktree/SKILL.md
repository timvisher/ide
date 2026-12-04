---
name: worktree
description: Create and manage git worktrees via ntmux3, including detached (-d) mode for scripted/agent use and terminal (-T) mode to open one in a window the human can watch.
---

# Worktree management with ntmux3

## When to use
- Spinning up a new worktree for a branch or PR.
- Creating a worktree from an agent without stealing the terminal.
- Opening a worktree for the human in a new terminal window (`-T`).
- Putting the worktree and its session on a workspace (`-W`, or
  `--workspace=<ws>` to name one).
- Starting an agent-shell with a prompt in a worktree's Emacs, in a new
  session or an existing one.
- Understanding the worktree directory layout under ~/git/.

## Usage

```
ntmux3 [-d | -T] [GitHub PR URL | org/repo[/branch] | path] [file]
ntmux3 [-d | -T] org/repo/branch branch-ish
ntmux3 [-d | -T] (-W | --workspace[=ws]) target...
ntmux3 [-d | -T] --workspace=ws --session session
ntmux3 get-editor-pid [session | path]
ntmux  [-d] [namespace/]session_name [base_dir | file]
```

Neither command has `--help`; invalid or missing arguments print a
usage line to stderr.

## How to create a worktree from an agent

**Important**: `ntmux3` and `ntmux` are shell functions (not
binaries on PATH). They are sourced from `~/.functions/tmux.bash`
via the user's profile. The Bash tool does NOT source the
interactive profile automatically, so you **MUST** run
`source ~/.bashrc` before calling them:

```bash
source ~/.bashrc && session_name=$(ntmux3 -d org/repo/branch-name)
```

Always use `-d` (detached) so the command returns without attaching
to the tmux session. It still blocks until the worktree is built. The
one exception is when the human wants to watch: then use `-T` (see
below).

**Critical**: The first positional argument is a **single
slash-delimited path**, NOT separate arguments. The format is
`org/repo/branch/path/parts` — all as one string. Do NOT pass
org, repo, and branch as separate arguments.

```bash
# CORRECT — single slash-delimited argument:
source ~/.bashrc && ntmux3 -d timvisher-dd/agent-shell-plus/timvisher/my-feature

# WRONG — these are NOT separate arguments:
ntmux3 -d timvisher-dd agent-shell-plus timvisher/my-feature
```

- **stdout**: the tmux session name (capture this).
- **stderr**: an INFO line with the attach command (for humans).
- The worktree directory will be at `~/git/org/repo/branch-name/`.
- If the session already exists, its name is printed without
  creating a new one.
- `-d` skips the "inside tmux" guard, so it works from within an
  existing session.

## Opening a worktree in a terminal window (-T)

**On a workspace, `-T` never opens a local window.** A workspace has no
screen. There, `-T` creates the worktree and session on the workspace,
as `-d` would, and prints the session's name. Then it asks the laptop,
through the provider (`timvisher_ntmux3_remote window`) and the agent
relay, to open a window on the laptop. That window is attached to the
session through a proxy: what `ntmux3 --workspace=<this workspace>
--session <session>` gives you on the laptop. It needs the relay's window
op (timvisher-ide-datadog-system-extensions #55) live on the laptop. If
the laptop can't be reached or refuses, the session is still there, and
`-T` fails with `ntmux3_failed`: "tmux session '<session>' is ready here,
but the laptop could not open a window on it; attach with ntmux3
--workspace=<ws> --session <session> from the laptop." See "On a
workspace (-W, --workspace)" for `-T --workspace=<other>` from a
workspace. The rest of this section is the laptop's `-T`.

On the laptop, `-T` opens a new terminal window (Ghostty, via the `timvisher
Terminal` AppleScript library) and types a readable `ntmux3 <args>`
command into it, so the human watches the clone, ends up attached to
the tmux session, and has the command in their history to rerun.
Use it when the human asked to see or use the worktree themselves.

The typed command carries `cd <your directory> &&`, then
`TIMVISHER_NTMUX3_EXECUTION=<id>` when there is an agent to start or a
waiter, and the agent variables (see "Starting an agent-shell in a
worktree"), with the prompt as the path of its copy in the execution,
never its text. A terminal takes only 1024 bytes before its shell
reads them, so `-T` refuses a longer command with
`ntmux3_terminal_command_too_long` and types nothing.

```bash
source ~/.bashrc && session_name=$(ntmux3 -T org/repo/branch-name)
```

From an agent (`TIMVISHER_AGENT` set), `-T` gives you the same contract
as `-d`:

- It **blocks** until ntmux3 in the window has created the session
  or failed, and, when you asked for an agent, until the window's
  Emacs reports it as `-d` would. That spans the whole clone, so use
  `run_in_background` or a long timeout.
- **stdout**: the tmux session name.
- **stderr**: the window's aictl instructions, streamed live —
  `ntmux3_started`, `ntmux3_worktree_building`,
  `ntmux3_worktree_ready`, `ntmux3_session_ready` (with
  `data.session` and `data.path`), or `ntmux3_failed`, then
  `ntmux3_agent_started` or `ntmux3_agent_not_started` for an agent.
  The window's ntmux3 also writes them to the execution's log,
  `$XDG_STATE_HOME/timvisher/ntmux3/executions/<id>/log`, which is kept.
- **exit status**: 0 once the session (and any agent) is ready, 1
  otherwise. A session that is ready is printed even when its agent
  is not. The failure codes:
  - `ntmux3_failed`: ntmux3 in the window stopped before the session
    was ready — an error, an early return, or an interrupt.
  - `ntmux3_terminal_closed`: ntmux3 in the window died without
    reporting.
  - `ntmux3_terminal_not_started`: ntmux3 never reported starting
    within `TIMVISHER_NTMUX3_TERMINAL_STARTUP_DEADLINE` seconds
    (default 60), e.g. the window did not open a bash shell.
  - `ntmux3_terminal_timeout`: no outcome within
    `TIMVISHER_NTMUX3_TERMINAL_DEADLINE` seconds (default 3600).
    ntmux3 may still be running in the window.
  - `ntmux3_terminal_log_lost`: the instruction stream from the
    window ended unexpectedly.
  - `ntmux3_terminal_open_failed`: no window opened.
  - `ntmux3_terminal_command_too_long`: nothing was typed.
  - `ntmux3_agent_not_started`: the session is ready but its agent is
    not (see below).

ntmux3 runs in the window from your current working directory, so
relative paths mean the same thing they would with `-d`.

Without `TIMVISHER_AGENT`, `-T` just opens the window and returns.
`-T` cannot be combined with `-d`: the window has to attach to report
that its session is ready.

The first `-T` from a new process may trigger a macOS Automation
permission prompt that the human has to approve.

## On a workspace (-W, --workspace)

`--workspace=<ws>` decides where the worktree and session live; `-d`,
`-T` or neither still decide how you attach, so all of them combine with
it. `-W`, or `--workspace` with no value, means "some workspace": the
provider picks one, and ntmux3 then goes on as if you'd named it. The
value only ever follows `=`, so the word after `-W` is always the target.
A proxy here already started with the same target wins first. Then the
Datadog provider prefers a running workspace that already has the
target's worktree or session (asked of each workspace, for an
`org/repo/branch` target), else picks a running one at random. It never
creates one; with none running it fails, saying to top one up.

ntmux3 on the workspace resolves the target and owns the session; this
host never works out its name. Locally you get a proxy session
`<ws>|pending/<execution>` whose one pane runs ntmux3 on `<ws>` under
mosh, and which is renamed `<ws>|<session>` when `<ws>` reports the
session ready (through its `ntmux3/executions/<execution>/log`, which the
proxy follows over ssh). The proxy has prefix `C-M-]`, so `C-]` reaches
the remote tmux, and a dim status bar reading `<ws>:<session>`.

```bash
source ~/.bashrc && session_name=$(ntmux3 -W -d org/repo/branch)
source ~/.bashrc && session_name=$(ntmux3 --workspace=<ws> -d org/repo/branch)
```

- `-d` waits for the owner's session and prints the proxy's name
  (`<ws>|<session>`), passing the owner's instructions through on
  stderr; on failure it kills the proxy.
- Without `-d` you're attached to the pending proxy at once and watch it
  build.
- `-T` opens a window typing `ntmux3 --workspace=<ws> target`. With `-W`
  the workspace is picked first, so the window names it.
- `--workspace=<ws> --session <session>` attaches to an existing session
  on `<ws>` by name, resolving nothing. `--session` needs a named
  workspace.
- A rerun that resolves to a session that already has a proxy hands off
  to that one.
- Naming the workspace you're on is a plain local run.
- On a workspace, `-T` never opens a local window; it asks the laptop
  for one, through the provider (`timvisher_ntmux3_remote window <ws>
  <session> <execution>`) and the agent relay's window op (#55, which
  must be live on the laptop). Which workspace owns the session:
  - plain `-T` on workspace A: A creates and owns the session, as `-d`
    would, and prints its name. The laptop's window shows it through
    `ntmux3 --workspace=A --session <session>`.
  - `-T --workspace=B` on workspace A: B resolves the target and owns
    the session. A gets a proxy `B|<session>`, as `-d --workspace=B`
    would, and prints that name. The laptop's window attaches to B's
    session directly (`ntmux3 --workspace=B --session <session>`), not
    through A's proxy.

  The window request carries the owner, the session and the execution
  id, never the target, so the laptop resolves nothing. If the laptop
  can't be reached or refuses, `-T` exits 1 with `ntmux3_failed` saying
  the session is ready and giving the laptop command to attach to it.
  The session (and A's proxy) stay.

The workspace pieces (picking one, the ssh destination and options, mosh
options, which workspace this is) come from `timvisher_ntmux3_remote`,
which an overlay provides; without one `-W` and `--workspace` fail saying
so. ntmux3 on the workspace needs execution ids
(`TIMVISHER_NTMUX3_EXECUTION`); an older one makes the proxy fail at its
startup deadline.

## Stacked worktrees

Pass a branch-ish as the second argument to start the new worktree from
an existing branch instead of the trunk. The new worktree is reset to
the base branch's HEAD.

A branch-ish names a branch. It is **complete** when it resolves on its
own (a worktree path, a URL, `org/repo/branch`) and **relative** when it
is a bare branch name that needs a repo for context. Stacking only works
within one repo, so the target supplies that context: a relative base is
a branch of the target's repo.

```bash
# CORRECT — the base is a branch of the target's repo, given bare:
source ~/.bashrc && ntmux3 -d ddoghq/appgate/timvisher/feature-top timvisher/feature-base

# CORRECT — or qualified with the same org/repo as the target:
source ~/.bashrc && ntmux3 -d ddoghq/appgate/timvisher/feature-top ddoghq/appgate/timvisher/feature-base
```

Arg 2 resolves in this order:

- An existing **file** opens in the editor. It is never a stack base.
- A **worktree path** (`/…`, `./…`, `../…`, `~/…`, or a relative
  directory that is a managed worktree) or a **GitHub URL** is used as
  given.
- `org/repo/branch` whose org/repo is the **target's** (org aliases and
  case differences count) is used as given.
- `org/repo/branch` whose org shares an **org alias group** with the
  target's (for example `DataDog` and `ddoghq`) names the same repo, so
  it is moved onto the target's org with a
  `timvisher_git_stack_base_alias_sibling` notice. The notice also says
  when the repo it named is archived.
- **Anything else is a relative branch-ish**, resolved as a branch of
  the target's repo. A base with a
  slash that doesn't start with the target's org/repo is ambiguous —
  `timvisher/feature-base` could also be read as org `timvisher`, repo
  `feature-base` — so it is used as a branch of the target's repo and a
  `timvisher_git_stack_base_inherited` notice says so. Qualify the base
  to make the intent explicit and silence the notice.
- A value that is neither an existing file nor a branch-ish (for
  example, one containing a space) is ignored with an
  `ntmux3_arg2_ignored` notice, and nothing is stacked.

A base that explicitly names a *different* repo (a URL or worktree path
into another repo) fails with `timvisher_git_stack_base_repo_mismatch`,
which names the repo it resolved to and suggests a corrected base.

The base branch must already exist, as a local branch or on origin. A
missing base fails with `timvisher_git_stack_base_missing` instead of
being created off the trunk, so a misspelled base is caught rather than
quietly giving you a worktree on the trunk.

The target must be a new branch. Stacking resets the target to the
base's HEAD, so stacking a branch that already exists would drop its own
commits from your local copy, and `ntmux3 -d org/repo <base>` would move
your local trunk onto the base. Neither is allowed:

- The trunk fails with `timvisher_git_stack_target_is_trunk`, whether or
  not its worktree already exists.
- Any other branch that exists locally or on origin fails with
  `timvisher_git_stack_target_exists`.

Re-running is still safe. If the target worktree already exists it is
left alone rather than re-stacked, and an interrupted stack (an
`x.ntmux3-building` marker in the target) is resumed.

## Starting an agent-shell in a worktree

To have a new session start an agent-shell in its editor Emacs, set
the agent, a first prompt file, or both, for that one invocation:

```bash
source ~/.bashrc && TIMVISHER_AGENT_SHELL_AGENT=claude \
  TIMVISHER_AGENT_SHELL_INITIAL_PROMPT_FILE=/tmp/x.prompt \
  ntmux3 -d org/repo/branch-name
```

- `claude` or `codex`; setting only the prompt file means `claude`.
  Write the prompt to a file outside any worktree. ntmux3 copies it to
  `$XDG_STATE_HOME/timvisher/agent-shell/executions/<id>/prompt.md`,
  which is kept, so yours can go once ntmux3 returns.
- ntmux3 starts the editor Emacs with those variables and
  `TIMVISHER_NTMUX3_EXECUTION=<id>`. The Emacs takes them out of its
  environment, starts the agent once its startup is done, and writes
  the outcome to `$XDG_STATE_HOME/timvisher/ntmux3/executions/<id>/agent-shell.json`.
  A failure is also a warning in that Emacs's `*Warnings*` buffer.
- With `-d` (and `-T` under an agent), ntmux3 waits for that outcome
  and reports it as an `ntmux3_agent_started` instruction whose `data`
  has its `session_id`, `buffer`, `emacs_pid`, and for claude its
  `name` and `ref`. It fails with `ntmux3_agent_not_started`, carrying
  the Emacs's reason, when the agent did not start, or when no outcome
  arrived within `TIMVISHER_NTMUX3_AGENT_DEADLINE` seconds (default 240).
- Without `-d`, ntmux3 attaches without waiting.
- Only a session ntmux3 creates gets an agent. For an existing session,
  start one directly:

```bash
source ~/.bashrc && timvisher_emacs agent-shell start \
  --emacs "$(ntmux3 get-editor-pid org/repo/branch-name)" \
  --agent claude --prompt-file /tmp/x.prompt
```

`ntmux3 get-editor-pid` takes a session name or a path, and defaults
to the current directory. A path finds the nearest session named after
it or a directory above it, up to its git toplevel. A prompt reaches
the new agent as though Tim typed it, so open it with a "From the ...
agent (session ...)" line.

## When is the worktree ready? (read this before editing)

**The worktree is ready when `ntmux3 -d` completes — NOT when the
directory appears.** Creating a worktree is a long-running operation
(clone, checkout, maintenance/gc, and — for stacked worktrees — a
final `git reset --hard`). To make premature use impossible, ntmux3
builds the worktree in a **hidden temp sibling** and only moves it to
its canonical `~/git/org/repo/branch/` path as the very last step. So:

- The canonical path **does not exist** until the worktree is fully
  ready. Do not pre-create it or poll for "directory has files."
- When you run `ntmux3 -d` in the background, **wait for the task to
  complete** before touching the worktree. As an agent you also get
  two structured signals on stderr:
  - `ntmux3_worktree_building` (a `warning`-level notice) at the
    start — the run is long and the worktree is not ready yet.
  - `ntmux3_worktree_ready` (an `info` instruction with the path)
    when it is safe to use and edit.
- While a worktree is mid-build (or mid-stack-reset), it carries an
  `x.ntmux3-building` marker file in its root. Its presence means
  "not ready"; it is removed once the worktree is ready.

Editing a worktree before it is ready races the build, and a stacked
worktree's `reset --hard` will silently discard those edits.

<!--
  ide-8hi: the prevention above (temp-build+move, the building marker,
  and the building/ready instructions) is INSTRUCTION-based — it relies
  on the agent waiting for the completion signal. If we observe agents
  still editing worktrees before they are ready, escalate to a hard
  guard: a PreToolUse hook on Write/Edit that refuses when the target
  file's worktree root contains an x.ntmux3-building marker. That makes
  premature edits impossible rather than merely discouraged.
-->

## References
- See references/worktree.md for directory layout, lower-level
  ntmux usage, and additional examples.
