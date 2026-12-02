---
name: agent-shell-sessions
description: Message, find, start, and recover other agent-shell sessions (Claude Code or Codex running in Emacs) with timvisher_emacs. Use whenever you need to put a message into another agent session's prompt (named by its ListAgents name or ref, or its session id), find which Emacs hosts a session, start a new agent-shell with a first prompt, check whether a session is wedged, recover a wedged one, or (only when Tim has said to) answer a session's pending permission prompt or cancel its turn. Never hand-build emacsclient --eval forms for any of this.
---

# Agent-shell sessions

## When to use
- Handing a message, request or handoff to another agent session.
- Spawning a new agent in a worktree's Emacs with a first prompt.
- A session looks stuck: busy for a long time with nothing happening.
- Tim has told you to answer a session's permission prompt or cancel
  its turn.

## Naming a session

Every `<session>` below takes any of the forms `ListAgents` shows:
a name (`ide-3f`), a ref (`4b1e9a`), both as printed
(`"ide-3f [4b1e9a]"`), or a full session id. Names and refs come
from Claude Code's session files, so a Codex session has neither:
reach it by its full session id. An ambiguous name or short ref fails
with `timvisher_emacs_ambiguous_session`, listing each match.

A full session id is **not** a guarantee of one shell. A session that
was handed off has a shell in its new Emacs and a stale one in its old,
both carrying the same id, name and ref, and they differ only by which
Emacs holds them. When the search falls back to scanning the servers
and one of them cannot answer, `send` and `get-server` now refuse with
`timvisher_emacs_session_scan_ambiguous` rather than delivering to
whichever Emacs replied -- that is how a message used to land in a
shell nobody was reading and still report `submitted`. Wait for the
silent Emacs and retry.

`send` reports on stderr which Emacs it resolved to and how
(`timvisher_emacs_send_resolved`), so `submitted` is checkable without
a separate `ls` diff. `found_by` is `process` when the session's own
process led there, `scan` when the servers were asked, and `directed`
when you named the Emacs yourself.

`send --emacs <pid>` names the host outright and skips resolution. Use
it when resolution refuses and `ls` can show you which Emacs actually
holds the shell -- that is the supported way through, not a
hand-built `emacsclient --eval`. It names an Emacs on this host, so
it does not combine with a `<peer>:<session>` address; on a peer, run
the send there.

A session on another host (a peer, such as a workspace or the laptop)
is `<peer>:<session>`, for example `timvisher-ide:cfctl-3a`. A bare
name that no session here has is looked up on the peers, and resolves
when exactly one peer has it; a local session always wins. Peers are
the files in `~/.config/timvisher/agent-shell/peers.d/`;
`timvisher_emacs agent-shell peers` lists them and whether each
answers.

## Sending a message

1. Write the message to a file outside any worktree (`/tmp/x.<name>`)
   so writing it takes no worktree lock.
2. Start it with a `From the <who> agent (session <name or id>)` line.
   Text you send shows up as though Tim typed it. Sending to another
   host, name your session as that host can reach it:
   `(session <your peer name>:<name>)`.
3. Send it:

   ```bash
   timvisher_emacs agent-shell send <session> /tmp/x.message
   ```

It prints `submitted` when the shell was idle, or `queued` when it
was busy or Tim had something half-typed at its prompt. Queued
messages run after the current or next turn ends. To a peer it can
also print `duplicate` (that message was already delivered) or
`deferred`: the peer is unreachable and the message waits in an outbox
until it reconnects. `deferred` is not delivered yet; do not treat it
as `queued`. Do not build your
own `emacsclient --eval` to insert and submit text: that sends
whatever Tim is typing along with your message.

## Finding and starting sessions

- `timvisher_emacs agent-shell ls` lists every agent-shell in every live
  Emacs with its name, ref, status, queued prompts, buffer and
  directory, and a `blocked` session's pending permission prompt
  title: JSON when you run it (no terminal), a table for Tim. With
  peers configured it lists theirs too: each row has `host` (null
  here) and `address` (what to pass to `send`), under
  `schema_version` 2. Peer listings are cached for 30s (`--refresh`
  skips the cache). `--local` lists only this host, exactly as before;
  use it whenever you look for a session here, such as your own row.
- `timvisher_emacs agent-shell get-server <session>` prints the Emacs
  pid and server socket hosting a session, as JSON. It, `is-wedged`
  and `recover` work only on this host's sessions.
- Both probe every live Emacs, and an Emacs busy running Lisp cannot
  answer until it yields. `ls` reports one that does not answer within
  `--timeout` (default 60 seconds) under `.unreachable` and leaves
  **all of its shells out of `.sessions`**, so read `.unreachable`
  before concluding a session is gone. `ls` **exits 3** when that
  happens, so you can tell a complete roster from a partial one
  without knowing the field exists: 0 every server answered, 3 listed
  but incomplete, 1 failed, 2 usage. A missing session is only missing
  if `ls` exited 0. With peers, `.unreachable` also carries the
  Emacsen a peer could not reach, with that peer as `host`, and they
  count toward exit 3 too; an unreachable peer itself is in `.peers`.
  `get-server` says
  `timvisher_emacs_session_scan_unreachable` rather than
  `timvisher_emacs_no_such_session` when a busy Emacs could have been
  hosting the shell it was looking for. Every Emacs is probed at once,
  so the budget is paid once for the whole run, not once per Emacs.
- Each `.unreachable` entry says why, and the two reasons want
  different responses. `timeout` means the Emacs did not yield inside
  the budget: raise `--timeout` and try again. `refused` means its
  server socket already holds a backlog of abandoned probes and the
  kernel is turning new ones away in milliseconds -- a longer budget
  cannot help that, only waiting can, and probing it again makes it
  worse for everyone. Either way, check the Emacs itself with
  `timvisher_emacs server eval --timeout 60 <pid> '(emacs-pid)'`.
- `timvisher_emacs server ls` lists every live Emacs server by pid.
- Start a new agent-shell with a first prompt in a given Emacs:

  ```bash
  timvisher_emacs agent-shell start --emacs <pid> --agent claude \
    --prompt-file /tmp/x.prompt
  ```

  It prints the new session's id, and for Claude its name and ref
  (Codex gets only the id; keep it). For a worktree's Emacs, get the
  pid with `ntmux3 get-editor-pid <session or path>`. To start one in a
  brand-new worktree, use the `worktree` skill's
  `TIMVISHER_AGENT_SHELL_AGENT` and
  `TIMVISHER_AGENT_SHELL_INITIAL_PROMPT_FILE` variables.

  Do not call agent-shell's start commands through emacsclient
  instead: they paste the current line of whatever buffer Tim has open
  into the new prompt.
- Resume an existing session (one copied in by a handoff, say) in a
  given Emacs, with its first prompt:

  ```bash
  timvisher_emacs agent-shell resume --emacs <pid> \
    --prompt-file /tmp/x.resume-<id> <session-id>
  ```

  It takes the full session id, and prints the resumed shell's row as
  start does. The agent must find the session from the shell's
  directory: pass `--cwd <dir>` (the session's worktree) when that
  Emacs works somewhere else. First check `agent-shell ls --local` for a shell that
  already has that session id; resuming it again opens a second shell
  on the same session.

## Wedged sessions

```bash
timvisher_emacs agent-shell is-wedged <session>        # jq -e .wedged
timvisher_emacs agent-shell recover fork <session>     # [--message-file F]
```

`is-wedged` calls a busy session wedged when its agent process is
dead, no prompt request is in flight, or it has been silent for 300s
with no tool call running; `.reasons` says which. Silence during a
running tool call is a long tool call, not a wedge.

`recover fork` forks the session into a new shell, shows the new shell
in the old one's windows, kills the old one, and tells the new one it
is a recovery fork, carrying the old shell's queued prompts in that
one note. It kills a shell, so recover only a session that is yours
or that Tim asked you to recover.

## Permission prompts and turns

A `blocked` session is waiting on a permission prompt. `agent-shell
send` only queues text behind it, so it cannot answer one.

```bash
timvisher_emacs agent-shell permission-prompt --show <session>
timvisher_emacs agent-shell permission-prompt approve <session>
timvisher_emacs agent-shell permission-prompt approve-always <session>
timvisher_emacs agent-shell permission-prompt deny <session>
timvisher_emacs agent-shell turn cancel <session>
```

These answer and cancel on another session's behalf. Run `approve`,
`approve-always`, `deny` or `turn cancel` only when Tim has explicitly
told you to answer that prompt or cancel that turn, in Tim's own words
or relayed by another agent. Never on your own judgment, however long
the session has waited. Every call is logged with your session as the
caller.

- `--show` prints the latest pending prompt's title and its options
  (`allow_once`, `allow_always`, `reject_once`) as JSON. It exits 1
  with `timvisher_emacs_no_permission_prompt` when none is pending.
  Show it first and check it is the prompt Tim meant.
- `approve`, `approve-always` and `deny` pick that prompt's
  `allow_once`, `allow_always` or `reject_once` option. `deny` also
  interrupts the turn, as the prompt's reject key does. Each prints
  the outcome, and `.next_prompt` if another is now pending.
- `turn cancel` interrupts the running turn the way the shell's
  interrupt key does, waits for the shell to go idle, and leaves an
  idle shell alone.

Do not answer a prompt or cancel a turn through a hand-built
`emacsclient --eval`. Calling a permission button's command from a
server eval has locked an Emacs at full CPU.

## Errors

Failures are aictl instructions on stderr (`code`, `message`,
`suggestions`); `timvisher_emacs --help` documents every subcommand.
