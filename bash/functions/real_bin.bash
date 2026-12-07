#!/usr/bin/env bash

# The one resolver for wrappers that stand in for a real binary of the same
# name (claude, codex, gh, the system extensions' bzl, go, workspaces, ...).
#
#   real=$(timvisher_real_bin <name> <wrapper> [<dir>...]) || die ...
#   timvisher_real_bin_skip_self <wrapper>     # in the wrapper, before exec
#   exec "$real" "$@"
#
# timvisher_real_bin prints the first executable <name> among, in order:
#   1. <dir>/<name> for each <dir> given: the tool's preferred source
#      (bzl passes dogbrew's bin, which Datadog ships it through)
#   2. <Homebrew prefix>/bin/<name>: $HOMEBREW_PREFIX, or else
#      $(brew --prefix) when brew runs
#   3. <name> in each PATH entry
# It skips anything whose realpath is <wrapper>, that sits in the
# wrapper's directory, or that sits in a directory listed in
# TIMVISHER_REAL_BIN_SKIP, so a wrapper never resolves to itself or to
# another copy of itself. It returns 1 when nothing is found.
#
# Under timvisher_tests, a unit suite's TIMVISHER_TESTS_DENY_DIR holds
# stubs for tools a unit suite must never reach for real (gh, curl, ssh).
# When it holds <name>, a candidate outside the suite's own scratch (the
# deny dir's parent, which holds its HOME and TMPDIR) resolves to the
# stub instead. Skipping the deny dir would let a wrapper under test
# reach Homebrew's gh, which comes before PATH; returning the stub
# unconditionally would beat the fakes suites put on PATH or behind a
# mocked brew --prefix. A fake lives in the suite's scratch; a real
# binary never does.
#
# timvisher_real_bin_skip_self adds the wrapper's directory to the exported
# TIMVISHER_REAL_BIN_SKIP. With two checkouts of the wrappers on PATH (e.g.
# during a move of ~/git) each copy then skips the other instead of the two
# exec'ing each other.
#
# Wrappers find this file relative to themselves, so they work before
# ~/.functions is installed and from any checkout.

timvisher_real_bin_skip_self() {
  local self_real
  self_real=$(realpath "$1" 2>/dev/null) || self_real=$1
  export TIMVISHER_REAL_BIN_SKIP="${TIMVISHER_REAL_BIN_SKIP:+${TIMVISHER_REAL_BIN_SKIP}:}${self_real%/*}"
}

# Prints the first usable candidate of those given; see timvisher_real_bin.
timvisher_real_bin__first() {
  local candidate candidate_real skip skipped
  for candidate in "$@"
  do
    [[ -f $candidate && -x $candidate ]] || continue
    candidate_real=$(realpath "$candidate" 2>/dev/null) || candidate_real=$candidate
    [[ $candidate_real == "$timvisher_real_bin__self_real" ]] && continue
    skipped=false
    for skip in "${timvisher_real_bin__skip_dirs[@]}"
    do
      if [[ -n $skip && ${candidate_real%/*} == "$skip" ]]
      then
        skipped=true
        break
      fi
    done
    [[ $skipped == true ]] && continue
    if [[ -n $timvisher_real_bin__deny && -x $timvisher_real_bin__deny/$timvisher_real_bin__name &&
            $candidate_real != "${timvisher_real_bin__deny%/*}"/* ]]
    then
      candidate=$timvisher_real_bin__deny/$timvisher_real_bin__name
    fi
    printf '%s\n' "$candidate"
    return 0
  done
  return 1
}

# The given dirs are tried before brew runs at all, and $HOMEBREW_PREFIX
# before brew --prefix: brew is dogbrew's brew-shim, whose telemetry runs
# 'ddtool appgate probe', and the ddtool shim resolves through here, so
# running brew to find ddtool fed itself forever.
timvisher_real_bin() {
  local timvisher_real_bin__name=$1 self=$2
  shift 2
  local timvisher_real_bin__self_real prefix dir
  local timvisher_real_bin__deny=${TIMVISHER_TESTS_DENY_DIR-}
  local -a candidates=() path_entries=() timvisher_real_bin__skip_dirs=()

  timvisher_real_bin__self_real=$(realpath "$self" 2>/dev/null) || timvisher_real_bin__self_real=$self
  IFS=: read -ra timvisher_real_bin__skip_dirs <<< "${TIMVISHER_REAL_BIN_SKIP-}"
  timvisher_real_bin__skip_dirs+=("${timvisher_real_bin__self_real%/*}")

  for dir in "$@"
  do
    candidates+=("$dir/$timvisher_real_bin__name")
  done
  (( 0 < ${#candidates[@]} )) && timvisher_real_bin__first "${candidates[@]}" && return 0

  candidates=()
  prefix=${HOMEBREW_PREFIX-}
  if [[ -z $prefix ]] && command -v brew >/dev/null 2>&1
  then
    prefix=$(brew --prefix 2>/dev/null)
  fi
  [[ -n $prefix ]] && candidates+=("$prefix/bin/$timvisher_real_bin__name")
  IFS=: read -ra path_entries <<< "$PATH"
  for dir in "${path_entries[@]}"
  do
    [[ -n $dir ]] && candidates+=("$dir/$timvisher_real_bin__name")
  done
  (( 0 < ${#candidates[@]} )) && timvisher_real_bin__first "${candidates[@]}"
}

# timvisher_real_bin_script_dirs <name> prints, ':'-separated for
# TIMVISHER_REAL_BIN_SKIP, the directory of every <name> on PATH that is a
# script (starts with '#!'). A real git, bash or gh is a binary, so this
# names every wrapper checkout on PATH, including ones the caller isn't, such
# as the installed ide's ~/bin/git seen from a worktree's tests.
timvisher_real_bin_script_dirs() {
  local name=$1 candidate dirs=
  while IFS= read -r candidate
  do
    [[ $(head -c 2 -- "$candidate" 2> /dev/null) == '#!' ]] || continue
    candidate=$(realpath -- "$candidate" 2> /dev/null) || continue
    dirs+=${dirs:+:}${candidate%/*}
  done < <(type -ap "$name")
  printf '%s\n' "$dirs"
}
