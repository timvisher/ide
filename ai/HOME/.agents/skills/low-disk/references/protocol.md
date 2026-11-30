# low-disk plugin protocol

`scripts/low-disk` finds plugins, runs them, and merges what they print.
Everything about a disk consumer — what exists, how big it is, whether it
is safe to reclaim — lives in its plugin.

## Discovery

A plugin is an executable file. `low-disk` loads every executable in:

1. `scripts/plugins/` in this skill (general plugins, ide repo)
2. `${XDG_CONFIG_HOME:-~/.config}/timvisher/ide/low-disk/plugins/`
   (machine- or employer-specific plugins, such as the system extensions
   repo)

The file name is the plugin name. Only names of lowercase letters, digits
and dashes (`^[a-z0-9][a-z0-9-]*$`) are loaded, so editor backups and
`x.`/`y.`/`z.` scratch scripts sitting in a plugin directory are ignored.
The same name in both directories is an error.

## Interface

A plugin is called with one subcommand and prints exactly one JSON object
on stdout. Logs and diagnostics go to stderr. A non-zero exit means the
plugin failed.

### `measure`

Report what exists and how much disk it uses:

```json
{"targets": {"<target>": {"bytes": 123, "path": "/some/path"}}}
```

`<target>` is whatever the plugin needs to identify the thing again in
`reclaim`. `bytes` is the disk it uses. Any other fields are the plugin's
own; add them when something reads them.

### `reclaim <target>...`

Reclaim the named targets and report what happened to each, keyed the same
way. The plugin decides whether each target is safe to reclaim and refuses
the ones that are not, saying why:

```json
{"targets": {"<target>": {"reclaimed": false, "reason": "..."}}}
```

## Environment

`low-disk` exports `LOW_DISK`, the path to itself, so a plugin can call
back into it. Plugins that need it should refuse to run without it.

## Activity

`low-disk activity` prints every timvisher_git worktree with what it knows
about whether it is in use:

```json
{"worktrees": {"/path/to/worktree": {
  "repo": "org/repo",
  "protected": false,
  "attached": true,
  "sessions": [{"name": "org/repo/branch", "attached": true}]
}}}
```

- `attached`: a tmux client is attached to a session in the worktree right
  now. That is the strongest sign the user is working in it; never reclaim
  from an attached worktree.
- `protected`: `timvisher_dev_ci worktrees active` lists it. Without
  `timvisher_dev_ci` installed nothing is protected.
- `sessions`: tmux sessions with the worktree as their path or a pane whose
  current directory is in it, attached or not, on every socket in
  `${TMUX_TMPDIR:-/tmp}/tmux-$UID/`. A session in a worktree nested inside
  another counts for both.

`activity` fails rather than guess: when a tmux socket cannot be connected
to for any reason other than there being no server behind it, the tmux
client cannot talk to a running server (after a `brew upgrade tmux`,
until the old server exits), the socket directory or a pane's directory
inside a worktree cannot be inspected, tmux prints something it cannot
parse, an attached session has a pane tmux cannot place (it reports an
empty path while, say, `sudo` runs), or `timvisher_dev_ci` fails.

A stale socket (no server behind it) just has no sessions, and a pane in a
directory outside every worktree is ignored. A pane whose directory was
deleted inside a worktree (`make clean`) still counts for that worktree.
A relative session path (`tmux new -c .`) is ignored rather than resolved
against where `activity` runs; the session's panes still place it.

Trunks are found where `~/.functions/git_trunks.bash` says they live
(`timvisher_git_trunks_root`), with the root resolved first, so a root
linked onto another volume works. low-disk fails if that file is missing.

Until something records detach times, "no client attached right now" is
the only idle signal.

## Sizes

`low-disk size <path>...` sizes paths for plugins, in parallel, staying on
each path's filesystem:

```json
{"sizes": {"/a/path": {"bytes": 123, "incomplete": false, "device": 16}}}
```

`incomplete` is true when part of the tree could not be read, so `bytes`
is a lower bound; a missing path has `"bytes": null`. `device` is the
filesystem the path is on. An empty path is an error.

## What low-disk adds

- `low-disk measure [<plugin>...]` prints
  `{"filesystems": {...}, "plugins": {"<plugin>": <its measure output>}}`.
  `filesystems` is keyed by `device`, for every device a target with a
  `path` and a `device` is on, and gives that filesystem's mount point,
  df's name for it, its size and the bytes `available`:
  `{"16777229": {"mount": "/", "filesystem": "/dev/disk3s1s1", "bytes":
  994662584320, "available": 417535275008}}`. Targets on different
  filesystems free space on different filesystems, so match a target's
  `device` to the filesystem that is short. A plugin's targets should
  carry the `device` from `low-disk size` for this to work.
- `low-disk reclaim <plugin>:<target>...` groups targets by plugin, drops
  repeats, calls each plugin's `reclaim` once, and prints the same
  `{"plugins": ...}` shape. An empty plugin name or target is an error.
- A plugin that exits non-zero or prints anything other than exactly one
  JSON object is reported as `{"plugins": {"<plugin>": {"error": "..."}}}`.
  The other plugins still report, and `low-disk` exits non-zero.

Nothing times out: a wedged tmux server or `timvisher_dev_ci` blocks
`activity`, and with it `measure`.

- `go`: the Go build cache (`build-cache`, `go env GOCACHE`) and module
  cache (`module-cache`, `go env GOMODCACHE`). Reclaiming runs `go clean
  -cache` or `go clean -modcache`; both rebuild on demand, the module cache
  by downloading again. Reports nothing when `go` is not installed.

- `brew`: the Homebrew download cache (`cache`, `brew --cache`).
  Reclaiming runs `brew cleanup --prune=all -s`, which also removes
  outdated installed versions. Never auto-updates. Reports nothing when
  `brew` is not installed.

- `colima`: each Colima profile's VM disk (target: the profile name),
  measured by what the sparse disk images really allocate under
  `${COLIMA_HOME:-~/.colima}/_lima`. Reclaiming a running profile runs
  `docker system prune -af` (docker runtime only) and then `sudo fstrim
  -av` inside the VM: deleting images frees nothing on the host until the
  VM's filesystem is trimmed. A stopped profile is refused. Volumes are
  never pruned. Reports nothing when `colima` is not installed.

- `archives`: the workflow files `timvisher_git worktree gc` saved from
  removed worktrees, one target per `<org>/<repo>`, with the date of the
  newest file in each. Reclaiming moves that repo's archive to the Trash
  rather than deleting it, since these may be wanted back.

- `caches`: timvisher_git's bare trunks, found where
  `~/.functions/git_trunks.bash` says they live, one target per
  `<org>/<repo>`, with how many worktrees each serves. Refuses every
  reclaim, permanently: a trunk can hold the only copy of unpushed
  commits and stashes, so dropping one or garbage-collecting its objects
  is a decision a person makes about a named trunk, never low-disk's.

## Requirements

`jq` 1.7 or newer, which ends option parsing at `--` after `--args`;
bash 4.4 or newer.

## Working with no free space

The point of these tools is to run when the disk is full, so the code in
`low-disk` and its plugins does not intentionally write to disk: no temp
files, no heredocs or here-strings (bash may back them with temp files), no
caches. Pass data through pipes and command substitution. Deleting things
is the only disk activity, and it is assumed to work.

This is a principle for this code, not a guarantee about the commands it
runs: `timvisher_dev_ci`, `tmux` and the plugins' own tools are outside it.

## Bundled plugins

- `worktrees`: timvisher_git worktrees (bare and not-yet-migrated trunks)
  with their activity and size. A worktree nested in another on the same
  filesystem is counted only in itself. Refuses every reclaim: removing
  worktrees is `timvisher_git worktree gc`'s job, in an agent session.
- `biggest`: every directory directly under `$HOME` and
  `/private/var/tmp`, largest first, so you can spot what no plugin covers.
  `LOW_DISK_BIGGEST_ROOTS` replaces those roots with a colon-separated list
  (empty means the defaults). Loose files, symlinks and mount points are
  skipped; a root that cannot be listed fails the plugin. Without Full
  Disk Access, sizing `~/Documents`, `~/Desktop`, `~/Downloads` or
  `~/Library` can raise macOS privacy prompts or come back incomplete.
  Refuses every reclaim.
