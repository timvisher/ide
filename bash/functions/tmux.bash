shopt -s extglob

function ntmux3__define_code() {
    [[ -v $1 ]] || declare -gr "$1=$2"
}

ntmux3__define_code NTMUX3_CODE_STARTED ntmux3_started
ntmux3__define_code NTMUX3_CODE_FAILED ntmux3_failed
ntmux3__define_code NTMUX3_CODE_SESSION_READY ntmux3_session_ready
ntmux3__define_code NTMUX3_CODE_WORKTREE_BUILDING ntmux3_worktree_building
ntmux3__define_code NTMUX3_CODE_WORKTREE_READY ntmux3_worktree_ready
ntmux3__define_code NTMUX3_CODE_TERMINAL_OPEN_FAILED ntmux3_terminal_open_failed
ntmux3__define_code NTMUX3_CODE_TERMINAL_CLOSED ntmux3_terminal_closed
ntmux3__define_code NTMUX3_CODE_TERMINAL_LOG_LOST ntmux3_terminal_log_lost
ntmux3__define_code NTMUX3_CODE_TERMINAL_TIMEOUT ntmux3_terminal_timeout
ntmux3__define_code NTMUX3_CODE_TERMINAL_NOT_STARTED ntmux3_terminal_not_started
ntmux3__define_code NTMUX3_CODE_TERMINAL_COMMAND_TOO_LONG ntmux3_terminal_command_too_long
ntmux3__define_code NTMUX3_CODE_AGENT_STARTED ntmux3_agent_started
ntmux3__define_code NTMUX3_CODE_AGENT_NOT_STARTED ntmux3_agent_not_started

function ntmux3__aictl_listening() {
    aictl_listening
}

function ntmux3__emit_started() {
    if [[ -n ${TIMVISHER_AICTL_LOG:-} ]]
    then
        aictl_info \
            --code "$NTMUX3_CODE_STARTED" \
            --message "ntmux3 started in process ${BASHPID}." \
            --data "{\"pid\":${BASHPID}}" \
            --doc "ai/HOME/.agents/skills/worktree/SKILL.md"
    fi
}

function ntmux3__emit_session_ready() {
    local session_name=$1 message=$2

    ntmux3__aictl_listening || return 0

    if ! tmux has-session -t="$session_name" >/dev/null 2>&1
    then
        ntmux3__fail "tmux session '${session_name}' does not exist, so it cannot be reported as ready."
        return 1
    fi

    local session_path data
    session_path=$(tmux display-message -p -t="$session_name" '#{session_path}' 2>/dev/null) || true
    data=$(jq -nc --arg session "$session_name" --arg path "$session_path" \
        '{session: $session, path: $path}') ||
        {
            ntmux3__fail "jq is required to report tmux session '${session_name}' as ready."
            return 1
        }
    aictl_info \
        --code "$NTMUX3_CODE_SESSION_READY" \
        --message "$message" \
        --data "$data" \
        --doc "ai/HOME/.agents/skills/worktree/SKILL.md"
    ntmux3__mark_verdict
}

function ntmux3__attach() {
    local session_name=$1

    ntmux3__emit_session_ready "$session_name" \
        "tmux session '${session_name}' is ready; attaching." ||
        return 1

    tmux attach -t="$session_name"
}

function ntmux3__mark_verdict() {
    if [[ -n ${ntmux3__verdict_marker:-} ]]
    then
        printf 'x' >> "$ntmux3__verdict_marker"
    fi
}

function maybe_set_beads_topic {
    local repo_root="$1"

    if [[ ! -s "$repo_root/.timvisher_bd_topics/topic.txt" &&
              ! -s "$repo_root/.timvisher_EXP_bd_topics/topic.txt" ]]
    then
        return 0
    fi

    if ! command -v timvisher_bd_topics >/dev/null 2>&1
    then
        warn "timvisher_bd_topics not found; skipping beads topic set"
        return 0
    fi

    if ! (cd "$repo_root" && command timvisher_bd_topics set)
    then
        warn "timvisher_bd_topics set failed; continuing without beads topic redirect"
        return 0
    fi
}

function new_tmux_session {
    local session_name="${1//./_}"

    if tmux has-session -t="$session_name" > /dev/null 2>&1
    then
        echo "# Attempted to create new tmux session $session_name when it already exists!" 2>&1
        return 1
    fi

    local base_dir=$2

    local target_file="$3"

    local detached="$4"

    local default_command="bash"

    (
        if ! cd "$base_dir"
        then
            echo "# $base_dir does not exist." >&2
            return 1
        fi

        local nofile_soft
        nofile_soft=$(ulimit -Sn)
        if [[ $nofile_soft != unlimited ]] && (( nofile_soft < 1024 ))
        then
            ulimit -Sn 1024
        fi

        # These are removed because the new-session that starts the tmux
        # server seeds its global environment, which every future pane in
        # every session inherits. Unset them even when a server is already
        # running: the client's environment never reaches new panes then,
        # so it costs nothing.
        local -a agent_env_vars=(
            CLAUDECODE
            CLAUDE_CODE_MESSAGING_SOCKET
            CLAUDE_CODE_MESSAGING_TOKEN
            CLAUDE_CODE_SESSION_ID
            CLAUDE_PID
            TIMVISHER_AGENT
            TIMVISHER_AGENT_NIRMI
            TIMVISHER_AGENT_NIRMI_REASON
            TIMVISHER_AICTL_LOG
            TIMVISHER_CLAUDE
            TIMVISHER_CODEX
            TIMVISHER_AGENT_SHELL_AGENT
            TIMVISHER_AGENT_SHELL_INITIAL_PROMPT_FILE
            TIMVISHER_NTMUX3_EXECUTION
        )
        local -a env_unsets=()
        local agent_env_var
        for agent_env_var in "${agent_env_vars[@]}"
        do
            env_unsets+=(-u "$agent_env_var")
        done

        # tmux -vvvv new-session -d -s "$session_name" -n editor "$default_command" # for debugging
        if ! env "${env_unsets[@]}" tmux new-session -d -s "$session_name" -n editor "$default_command"
        then
            echo "# Unable to create tmux session $session_name." >&2
            return 1
        fi
        local editor_command='' editor_env
        for editor_env in "${ntmux3__editor_env[@]}"
        do
            editor_command+="${editor_env%%=*}=$(printf '%q' "${editor_env#*=}") "
        done
        tmux send-keys -t="$session_name":editor -l "${editor_command}emacs"
        if [[ -n $target_file ]]
        then
            tmux send-keys -t="$session_name":editor " '${target_file}'"
        fi
        tmux send-keys -t="$session_name":editor 'C-m'
        tmux set-option -g default-command "$default_command"
        tmux new-window -t="$session_name" -n admin
        tmux new-window -t="$session_name" -n services
        tmux new-window -t="$session_name" -n db
        tmux new-window -t="$session_name" -n tests
        tmux select-window -t "$session_name":1
        tmux select-window -t "$session_name":0
    ) || return 1

    if [[ -z $detached ]]
    then
        ntmux3__attach "$session_name"
    else
        ntmux3__emit_session_ready "$session_name" "tmux session '${session_name}' is ready." ||
            return 1
        printf '%s\n' "$session_name"
        info 'attach with: ntmux %q' "$session_name"
    fi
}

function matching_git_project() {
    local session_name="$1"
    local unnamespaced="${session_name##*/}"

    gps=("$HOME"/!(Library)/{,*,*/*,*/*/*}/.git)

    # FIXME, this and the below should be the same
    for gp in "${gps[@]}"
    do
        project_name="${gp%/.git}"
        project_name="${project_name##*/}"
        if [[ $project_name = "$unnamespaced"* ]]
        then
            return 0
        fi
    done

    return 1
}

function attach_to_git_project() {
    local session_name="$1"
    local detached="$2"
    local ns="${session_name%/*}"
    local unnamespaced="${session_name##*/}"

    gps=("$HOME"/!(Library)/{,*,*/*,*/*/*}/.git)

    # FIXME, this and the above should be the same
    for gp in "${gps[@]}"
    do
        project_directory="${gp%/.git}"
        project_name="${project_directory##*/}"
        if [[ $project_name = "$unnamespaced"* ]]
        then
            new_tmux_session "$ns/$project_name" "$project_directory" "" "$detached"
            return 0
        fi
    done

    echo "Couldn't find a matching git project for $session_name ($unnamespaced)" >&2
    return 1

}

function matching_in_current_dir() {
    local session_name="$1"

    shopt -s nullglob

    for match in "$session_name"*
    do
        if [[ -d $match ]]
        then
            echo "$match"
            shopt -u nullglob
            return
        fi
    done
    shopt -u nullglob
    return 1
}

function ntmux {
    local detached=
    if [[ $1 == -d ]]
    then
        detached=true
        shift
    fi

    local session_name="${1//./_}"
    local base_dir="$2"
    local target_file

    if [[ -f "$base_dir" ]]
    then
        target_file="$base_dir"
        base_dir="${base_dir%/*}"
    fi

    if [[ -z $session_name ]]
    then
        echo 'Usage: ntmux [-d] [namespace/]session_name [base_dir | file]'
        return 1
    fi

    # Used properly

    if tmux has-session -t="$session_name" >/dev/null 2>&1
    then
        if [[ -z $detached ]]
        then
            # Attach to Existing Session
            ntmux3__attach "$session_name"
        else
            ntmux3__emit_session_ready "$session_name" "tmux session '${session_name}' is ready." ||
                return 1
            printf '%s\n' "$session_name"
            info 'attach with: ntmux '\''%s'\''' "$session_name"
        fi
    elif [[ -n $base_dir ]]
    then
        new_tmux_session "$session_name" "$base_dir" "$target_file" "$detached"
    elif matching_in_current_dir "$session_name" > /dev/null
    then
        # shellcheck disable=SC2155
        local session_and_dir_name="$(matching_in_current_dir "$session_name")"
        new_tmux_session "$session_and_dir_name"  "$session_and_dir_name" "" "$detached"
    elif matching_git_project "$session_name"
    then
        # Create a session for a git project
        attach_to_git_project "$session_name" "$detached"
    else
        echo "Could not find existing session or git project for '$session_name' and you specified no base directory." >&2
        return 1
    fi
}

alias nt=ntmux

function ntmux3__usage() {
    echo 'Usage: ntmux3 [-d | -T] [GitHub PR URL | org/repo[/branch] | path] [file]' >&2
    echo '       ntmux3 [-d | -T] org/repo/branch branch-ish' >&2
    echo '       ntmux3 [-d | -T] (-W | --workspace[=ws]) target...' >&2
    echo '       ntmux3 [-d | -T] --workspace=ws --session session' >&2
    echo '       ntmux3 get-editor-pid [session | path]' >&2
    echo '  -d creates the session detached.  -T runs ntmux3 in a new terminal window; under an agent it' >&2
    echo '  waits for the session and reports it like -d.' >&2
    echo '  org may be an org alias.  An existing file as arg 2 opens in the editor.' >&2
    echo '  The second form stacks a new worktree for org/repo/branch on branch-ish; the target must be a' >&2
    echo '  new branch.  branch-ish may be relative: a bare branch name is resolved against org/repo.' >&2
    echo '  --workspace=ws puts the worktree and session on workspace ws: ntmux3 there resolves the target' >&2
    echo '  and owns the session, and a local proxy session '"'"'ws|session'"'"' shows it over mosh (prefix' >&2
    echo '  C-M-]).  The proxy starts as '"'"'ws|pending/<execution>'"'"' and is renamed when ws reports the' >&2
    echo '  session.  -W, or --workspace with no value, lets the provider pick the workspace.  --session' >&2
    echo '  attaches to an existing session on ws by name.  Naming the workspace you are on is a' >&2
    echo '  local run.  The host pieces come from timvisher_ntmux3_remote, which an overlay provides.' >&2
    echo '  On a host that is itself a remote (a workspace), -T creates the session as -d would and asks' >&2
    echo '  the laptop, through the provider, to open a window on it.' >&2
    echo '  get-editor-pid prints the pid of the Emacs in a session'"'"'s editor window; the session is a' >&2
    echo '  name, or a path whose session ntmux3 would use, and defaults to the current worktree'"'"'s.' >&2
    echo '  TIMVISHER_AGENT_SHELL_AGENT=claude|codex starts that agent-shell in a new session'"'"'s editor' >&2
    echo '  Emacs, submitting the contents of TIMVISHER_AGENT_SHELL_INITIAL_PROMPT_FILE (setting only the' >&2
    echo '  file means claude).  With -d, or -T under an agent, ntmux3 waits for it and reports it.' >&2
    return 1
}

function ntmux3__fail() {
    aictl_error \
        --code "$NTMUX3_CODE_FAILED" \
        --message "$1" \
        --doc "ai/HOME/.agents/skills/worktree/SKILL.md"
    ntmux3__mark_verdict
    return 1
}

function ntmux3__classify_instruction() {
    local instruction
    instruction=$(aictl_parse "$1") || return 1

    jq -c \
        --arg started "$NTMUX3_CODE_STARTED" \
        --arg session_ready "$NTMUX3_CODE_SESSION_READY" \
        --arg failed "$NTMUX3_CODE_FAILED" \
        '((.data | objects) // {}) as $data
         | if .code == $started then
             {state: "started", pid: (($data.pid | numbers) // null)}
           elif .code == $session_ready then
             if (($data.session | strings) // "") != "" then
               {state: "ready", session: $data.session, path: $data.path}
             else
               {state: "failed", code: .code, message: "\(.code) carried no session name"}
             end
           elif .code == $failed then
             {state: "failed", code: .code, message: .message}
           else
             {state: "progress", code: .code}
           end' <<<"$instruction"
}

function ntmux3__terminal_number() {
    local value=$1 default=$2

    if [[ $value =~ ^[0-9]+$ ]] && (( 0 < 10#$value ))
    then
        printf '%s' "$(( 10#$value ))"
    else
        printf '%s' "$default"
    fi
}

function ntmux3__wait_for_terminal() {
    local log=$1 execution=$2 agent=$3 offset=${4:-0} subject=${5:-'ntmux3 in the terminal window'}
    local poll deadline startup_deadline agent_deadline
    poll=$(ntmux3__terminal_number "${TIMVISHER_NTMUX3_TERMINAL_POLL:-}" 5)
    deadline=$(ntmux3__terminal_number "${TIMVISHER_NTMUX3_TERMINAL_DEADLINE:-}" 3600)
    startup_deadline=$(ntmux3__terminal_number "${TIMVISHER_NTMUX3_TERMINAL_STARTUP_DEADLINE:-}" 60)
    agent_deadline=$(ntmux3__terminal_number "${TIMVISHER_NTMUX3_AGENT_DEADLINE:-}" 240)
    (( deadline += SECONDS ))
    (( startup_deadline += SECONDS ))

    local tail_fd
    local -a from=(-n +1)
    if (( 0 < offset ))
    then
        from=(-c "+$(( offset + 1 ))")
    fi
    exec {tail_fd}< <(exec tail "${from[@]}" -F "$log" 2>/dev/null)
    ntmux3__tail_pid=$!

    local started='' started_pid='' partial='' line instruction verdict timeout rc result=''
    local ready_session='' agent_since=''
    while [[ -z $result ]]
    do
        if [[ -n $ready_session ]] &&
            { [[ -s $(ntmux3__agent_record "$execution") ]] || (( agent_since + agent_deadline <= SECONDS )); }
        then
            printf '%s\n' "$ready_session"
            result=0
            ntmux3__report_agent "$execution" "$ready_session" "$agent" "$agent_deadline" || result=1
            break
        fi

        if (( deadline <= SECONDS ))
        then
            aictl_error \
                --code "$NTMUX3_CODE_TERMINAL_TIMEOUT" \
                --message "${subject} did not report a session or a failure in time. It may still be running; check the window." \
                --doc "ai/HOME/.agents/skills/worktree/SKILL.md"
            result=1
            break
        fi

        if [[ -z $started ]] && (( startup_deadline <= SECONDS ))
        then
            aictl_error \
                --code "$NTMUX3_CODE_TERMINAL_NOT_STARTED" \
                --message "${subject} never reported starting. The window may not have opened a bash shell with ntmux3 loaded; check it." \
                --doc "ai/HOME/.agents/skills/worktree/SKILL.md"
            result=1
            break
        fi

        timeout=$(( deadline - SECONDS ))
        if [[ -z $started ]] && (( startup_deadline - SECONDS < timeout ))
        then
            timeout=$(( startup_deadline - SECONDS ))
        fi
        if (( poll < timeout ))
        then
            timeout=$poll
        fi
        if (( timeout < 1 ))
        then
            timeout=1
        fi

        rc=0
        IFS= read -r -t "$timeout" -u "$tail_fd" line || rc=$?
        if (( rc == 0 ))
        then
            line=$partial$line
            partial=''
            instruction=$(aictl_parse "$line") || continue
            printf '%s\n' "$instruction" >&2
            verdict=$(ntmux3__classify_instruction "$instruction") || continue
            case $(jq -r .state <<<"$verdict") in
                started)
                    started=true
                    started_pid=$(jq -r '.pid // empty' <<<"$verdict")
                    ;;
                ready)
                    ready_session=$(jq -r .session <<<"$verdict")
                    if [[ -z $agent ]]
                    then
                        printf '%s\n' "$ready_session"
                        result=0
                    fi
                    agent_since=$SECONDS
                    ;;
                failed)
                    result=1
                    ;;
            esac
        elif (( 128 < rc ))
        then
            partial+=$line
            if [[ -z $ready_session && -n $started_pid ]] && ! kill -0 "$started_pid" 2>/dev/null
            then
                aictl_error \
                    --code "$NTMUX3_CODE_TERMINAL_CLOSED" \
                    --message "${subject} (process ${started_pid}) exited before reporting a session or a failure." \
                    --doc "ai/HOME/.agents/skills/worktree/SKILL.md"
                result=1
            fi
        else
            aictl_error \
                --code "$NTMUX3_CODE_TERMINAL_LOG_LOST" \
                --message "Lost the instruction log '${log}' before ${subject} reported a session or a failure." \
                --doc "ai/HOME/.agents/skills/worktree/SKILL.md"
            result=1
        fi
    done

    exec {tail_fd}<&-
    return "$result"
}

function ntmux3__terminal() (
    local ntmux3__tail_pid=''
    trap '[[ -n $ntmux3__tail_pid ]] && kill "$ntmux3__tail_pid" 2>/dev/null' EXIT
    trap 'exit 130' INT
    trap 'exit 129' HUP
    trap 'exit 143' TERM

    local agent=${TIMVISHER_AGENT_SHELL_AGENT-}
    local prompt_file=${TIMVISHER_AGENT_SHELL_INITIAL_PROMPT_FILE-}

    local command execution=''
    command="cd $(printf '%q' "$PWD") && "

    if [[ -n ${TIMVISHER_AGENT:-} || -n $agent || -n $prompt_file ]]
    then
        execution=$(ntmux3__execution) || return 1
        command+="TIMVISHER_NTMUX3_EXECUTION=${execution} "
    fi

    if [[ -n $agent ]]
    then
        command+="TIMVISHER_AGENT_SHELL_AGENT=$(printf '%q' "$agent") "
    fi

    if [[ -n $prompt_file ]]
    then
        prompt_file=$(ntmux3__execution_prompt "$execution" "$prompt_file") || return 1
        command+="TIMVISHER_AGENT_SHELL_INITIAL_PROMPT_FILE=$(printf '%q' "$prompt_file") "
    fi

    command+=ntmux3
    if (( 0 < $# ))
    then
        command+=$(printf ' %q' "$@")
    fi

    # Refused, not typed: the line reaches the tty before the window's
    # shell reads it, so it waits in the canonical line buffer, which holds
    # MAX_CANON (1024 bytes on macOS) with its newline and drops the rest.
    local bytes
    bytes=$(printf '%s\n' "$command" | wc -c)
    if (( 1024 < bytes ))
    then
        aictl_error \
            --code "$NTMUX3_CODE_TERMINAL_COMMAND_TOO_LONG" \
            --message "The command for the terminal window is $(( bytes )) bytes with its newline, over the 1024 a terminal takes before its shell reads it, so nothing was typed: ${command}" \
            --suggestion "Run ntmux3 from a shorter directory, or use ntmux3 -d" \
            --doc "ai/HOME/.agents/skills/worktree/SKILL.md"
        return 1
    fi

    local log=''
    if [[ -n ${TIMVISHER_AGENT:-} ]]
    then
        log="$(ntmux3__executions_dir ntmux3)/${execution}/log"
        if ! : >> "$log"
        then
            ntmux3__fail "Unable to create the instruction log '${log}' for ntmux3 -T"
            return 1
        fi
    fi

    local applescript_command=${command//\\/\\\\}
    applescript_command=${applescript_command//\"/\\\"}

    if ! osascript -e "tell script \"timvisher Terminal\" to runCommandInteractively(\"${applescript_command}\")" >/dev/null
    then
        aictl_error \
            --code "$NTMUX3_CODE_TERMINAL_OPEN_FAILED" \
            --message "Unable to open a terminal window running: ${command}" \
            --doc "ai/HOME/.agents/skills/worktree/SKILL.md"
        return 1
    fi

    if [[ -z $log ]]
    then
        return 0
    fi

    if [[ -z $agent && -n $prompt_file ]]
    then
        agent=claude
    fi
    ntmux3__wait_for_terminal "$log" "$execution" "$agent"
)

# Return 0 if $1 is a working tree backed by one of timvisher_git's
# trunks (a worktree linked to a bare repo under either trunk root, see
# git_trunks.bash), else 1.  This mirrors timvisher_git's own
# classification: a managed worktree is one whose git common dir lives in
# a trunk.  The check is cheap — a couple of local `git rev-parse` calls,
# no network.
function ntmux3__is_managed_worktree() {
    local dir=$1
    local common_dir

    common_dir=$(git -C "$dir" rev-parse --git-common-dir 2>/dev/null) || return 1
    # --git-common-dir may be relative to $dir; canonicalize from there.
    common_dir=$(cd "$dir" && cd "$common_dir" && pwd -P 2>/dev/null) || return 1

    # shellcheck source=bash/functions/git_trunks.bash
    source "${BASH_SOURCE[0]%/*}/git_trunks.bash" || return 1
    timvisher_git_trunk_relpath "$common_dir" >/dev/null
}

function ntmux3__handle_bd_topic() {
    local dir=$1
    local topic_rel=$2
    local target_file=$3

    if [[ ! -d $dir/.beads ]]
    then
        info 'creating bd topic %s' "$topic_rel"
        # Run from a neutral CWD so `timvisher_bd_topics new` doesn't
        # auto-subscribe whatever repo the user invoked ntmux3 from.
        (cd / && command timvisher_bd_topics new "$topic_rel") ||
            {
                ntmux3__fail "timvisher_bd_topics new '${topic_rel}' failed"
                return 1
            }
    fi

    if [[ -n $target_file && ! -f $target_file ]]
    then
        touch "$target_file" ||
            {
                ntmux3__fail "Unable to create '${target_file}'"
                return 1
            }
    fi
}

# ~/git with its symlinks resolved: the prefix every `pwd -P` path under
# it carries, which is not ${home_real}/git once ~/git is a symlink to
# another volume.
function ntmux3__git_root_real() {
    if (cd "${HOME}/git" 2>/dev/null && pwd -P)
    then
        return 0
    fi

    local home_real
    home_real=$(cd "$HOME" && pwd -P) || return 1
    printf '%s\n' "${home_real}/git"
}

function ntmux3__session_name_from_path() {
    local raw_path="$1"

    [[ -n $raw_path ]] || return 1

    local path="$raw_path"
    if [[ $path == '~' ]]
    then
        path="$HOME"
    elif [[ $path == \~/* ]]
    then
        path="${HOME}/${path#'~'/}"
    fi

    local candidate_path="$path"
    local file_path=

    # Handle file paths by using the parent directory.  Capture the
    # absolute, symlink-resolved file path so file-level aliases match
    # the same canonical form `cd ... && pwd -P` produces below.  Bare
    # filenames (no slash) are treated as CWD-relative.
    if [[ -f $candidate_path && ! -d $candidate_path ]]
    then
        local input_basename input_parent file_dir
        input_basename=$(basename "$candidate_path")
        if [[ $candidate_path == */* ]]
        then
            input_parent="${candidate_path%/*}"
        else
            input_parent="."
        fi
        file_dir=$(cd "$input_parent" 2>/dev/null && pwd -P) || true
        if [[ -n $file_dir ]]
        then
            file_path="${file_dir}/${input_basename}"
        fi
        candidate_path="$input_parent"
    fi

    if [[ ! -d $candidate_path ]]
    then
        return 1
    fi

    local resolved
    resolved=$(cd "$candidate_path" 2>/dev/null && pwd -P) || return 1

    local home_real
    home_real=$(cd "$HOME" && pwd -P) || return 1

    local git_real
    git_real=$(ntmux3__git_root_real) || return 1

    local config_dir=${XDG_CONFIG_HOME:-${HOME}/.config}/timvisher/ide
    local aliases_file=${config_dir}/ntmux3_path_aliases

    # File-level aliases beat every other rule: most-specific wins.
    # Only consulted when the input was a file.  We canonicalize the
    # alias key the same way we canonicalized $file_path (resolve the
    # parent dir's symlinks, append basename) so symlinks in either the
    # alias key or the input don't silently bypass the match.
    if [[ -n $file_path && -r $aliases_file ]]
    then
        local line key value expanded_key key_dir key_basename key_parent
        while IFS= read -r line || [[ -n $line ]]
        do
            [[ -z $line ]] && continue
            [[ $line == \#* ]] && continue
            key=${line%%=*}
            value=${line#*=}
            case $key in
                '~')   expanded_key="$home_real" ;;
                \~/*)  expanded_key="${home_real}/${key#'~'/}" ;;
                *)     expanded_key="$key" ;;
            esac
            if [[ $expanded_key == */* ]]
            then
                key_basename=$(basename "$expanded_key")
                key_parent="${expanded_key%/*}"
                key_dir=$(cd "$key_parent" 2>/dev/null && pwd -P) || key_dir=
                if [[ -n $key_dir ]]
                then
                    expanded_key="${key_dir}/${key_basename}"
                fi
            fi
            if [[ $file_path == "$expanded_key" ]]
            then
                printf '%s' "$value"
                return 0
            fi
        done < "$aliases_file"
    fi

    # Try ~/git/ prefix first (existing worktree path)
    local relative="${resolved#"${git_real}"/}"
    if [[ $relative != "$resolved" && -n $relative ]]
    then
        printf '%s' "$relative"
        return 0
    fi

    # Try path aliases from config
    if [[ -r $aliases_file ]]
    then
        local line key value expanded_key
        while IFS= read -r line || [[ -n $line ]]
        do
            [[ -z $line ]] && continue
            [[ $line == \#* ]] && continue
            key=${line%%=*}
            value=${line#*=}
            # Expand tilde in key
            case $key in
                '~')   expanded_key="$home_real" ;;
                \~/*)  expanded_key="${home_real}/${key#'~'/}" ;;
                *)     expanded_key="$key" ;;
            esac
            # Resolve the alias path
            if [[ -d $expanded_key ]]
            then
                expanded_key=$(cd "$expanded_key" && pwd -P) || continue
            fi
            if [[ $resolved == "$expanded_key"/* ]]
            then
                local suffix="${resolved#"${expanded_key}"/}"
                printf '%s/%s' "$value" "$suffix"
                return 0
            elif [[ $resolved == "$expanded_key" ]]
            then
                printf '%s' "$value"
                return 0
            fi
        done < "$aliases_file"
    fi

    # Fallback: $HOME-relative path
    local home_relative="${resolved#"${home_real}"/}"
    if [[ $home_relative != "$resolved" && -n $home_relative ]]
    then
        printf '%s' "$home_relative"
        return 0
    fi

    return 1
}

# Resolve the tmux session name for a path using the full mechanism: try
# ntmux3__session_name_from_path first (file/dir aliases, the ~/git/
# prefix, and $HOME-relative names), then fall back to a canonicalized
# ~/git/-relative name, then basename.  Both the managed-worktree path
# and the existing-repo/open path resolve names through here so they stay
# identical.
#   $1 — path to look up (may be a file, so file-level aliases can win)
#   $2 — directory to fall back on for basename (defaults to $1)
function ntmux3__resolve_session_name() {
    local lookup=$1
    local fallback_dir=${2:-$1}

    local name
    name=$(ntmux3__session_name_from_path "$lookup") || true
    if [[ -n $name ]]
    then
        printf '%s' "$name"
        return 0
    fi

    local fallback_real
    fallback_real=$(cd "$fallback_dir" && pwd -P) || true
    if [[ -n $fallback_real ]]
    then
        local git_real
        git_real=$(ntmux3__git_root_real) || true
        name=${fallback_real#"${git_real}"/}
        if [[ $name == "$fallback_real" ]]
        then
            name=$(basename "$fallback_real")
        fi
    else
        name=$(basename "$fallback_dir")
    fi
    printf '%s' "$name"
}

function ntmux3__get_editor_pid() {
    if (( 1 < $# ))
    then
        ntmux3__usage
        return
    fi

    local target=${1:-$PWD}

    local session_name=$target
    if ! tmux has-session -t "=${session_name}" 2>/dev/null
    then
        session_name=$(ntmux3__resolve_session_name "$target" 2>/dev/null)
        session_name=${session_name//./_}
    fi

    # Not just the git toplevel: a repo that holds many session
    # directories (the bd topics tree) would collapse them all into one
    # name.  The nearest directory between the path and its toplevel
    # with a live session wins.
    if ! tmux has-session -t "=${session_name}" 2>/dev/null
    then
        local target_dir=$target target_real worktree_root
        [[ -d $target_dir ]] || target_dir=$(dirname -- "$target")
        target_real=$(cd "$target_dir" 2>/dev/null && pwd -P) || target_real=
        if [[ -n $target_real ]] &&
               worktree_root=$(git -C "$target_real" rev-parse --show-toplevel 2>/dev/null)
        then
            local -a dirs=()
            local dir=$target_real candidate
            while [[ $dir == "$worktree_root"/* ]]
            do
                dirs+=("$dir")
                dir=${dir%/*}
            done
            dirs+=("$worktree_root")
            for dir in "${dirs[@]}"
            do
                candidate=$(ntmux3__resolve_session_name "$dir" 2>/dev/null)
                candidate=${candidate//./_}
                if tmux has-session -t "=${candidate}" 2>/dev/null
                then
                    session_name=$candidate
                    break
                fi
            done
        fi
    fi

    if ! tmux has-session -t "=${session_name}" 2>/dev/null
    then
        aictl_error \
            --code ntmux3_no_such_session \
            --message "No tmux session '${session_name}' (from '${target}')." \
            --suggestion "Pass the session name ntmux3 printed, or a path inside its worktree" \
            --suggestion "List sessions with: tmux list-sessions" \
            --doc "ai/HOME/.agents/skills/worktree/SKILL.md"
        return 1
    fi

    local pane_pid
    if ! pane_pid=$(tmux list-panes -t "=${session_name}:editor" -F '#{pane_pid}' 2>/dev/null) ||
            [[ -z $pane_pid ]]
    then
        aictl_error \
            --code ntmux3_no_editor_window \
            --message "tmux session '${session_name}' has no editor window." \
            --reason "ntmux3 starts Emacs in a window named editor; this session was made some other way, or the window was closed." \
            --doc "ai/HOME/.agents/skills/worktree/SKILL.md"
        return 1
    fi
    pane_pid=${pane_pid%%$'\n'*}

    local -A children=() names=()
    local pid ppid comm
    while read -r pid ppid comm
    do
        children[$ppid]+=" $pid"
        names[$pid]=${comm##*/}
    done < <(ps -A -o pid=,ppid=,comm=)

    local -a queue=("$pane_pid")
    local -l name
    while (( 0 < ${#queue[@]} ))
    do
        pid=${queue[0]}
        queue=("${queue[@]:1}")
        name=${names[$pid]-}
        if [[ $name =~ ^emacs(-[0-9.]+)?$ ]]
        then
            printf '%s\n' "$pid"
            return 0
        fi
        # shellcheck disable=SC2206
        queue+=(${children[$pid]-})
    done

    aictl_error \
        --code ntmux3_no_editor_emacs \
        --message "No Emacs is running in the editor window of tmux session '${session_name}'." \
        --suggestion "Start one there: tmux send-keys -t '=${session_name}:editor' emacs C-m" \
        --doc "ai/HOME/.agents/skills/worktree/SKILL.md"
    return 1
}

function ntmux3__executions_dir() {
    printf '%s/timvisher/%s/executions\n' "${XDG_STATE_HOME:-${HOME}/.local/state}" "$1"
}

# Plain mkdir, not -p, for the id's own directories, so two runs in the
# same second cannot share one: the loser waits for the next second.
function ntmux3__execution_mint() {
    local ntmux3_dir agent_dir
    ntmux3_dir=$(ntmux3__executions_dir ntmux3)
    agent_dir=$(ntmux3__executions_dir agent-shell)
    if ! mkdir -p -- "$ntmux3_dir" "$agent_dir"
    then
        ntmux3__fail "Unable to create the execution directories '${ntmux3_dir}' and '${agent_dir}'."
        return 1
    fi

    local id _
    for _ in {1..5}
    do
        id=$(timvisher_date now +%Y-%m-%dT%H-%M-%S%z)
        if mkdir -m 700 -- "${ntmux3_dir}/${id}" 2>/dev/null
        then
            if mkdir -m 700 -- "${agent_dir}/${id}" 2>/dev/null
            then
                printf '%s\n' "$id"
                return 0
            fi
            rmdir -- "${ntmux3_dir}/${id}"
        fi
        sleep 1
    done

    ntmux3__fail "Unable to create a new execution directory under '${ntmux3_dir}' and '${agent_dir}'."
    return 1
}

function ntmux3__execution() {
    local id=${TIMVISHER_NTMUX3_EXECUTION:-}
    if [[ -z $id ]]
    then
        ntmux3__execution_mint
        return
    fi

    if [[ ! $id =~ ^[0-9A-Za-z+-]+$ ]]
    then
        ntmux3__fail "TIMVISHER_NTMUX3_EXECUTION '${id}' is not an execution id."
        return 1
    fi

    local dir
    for dir in "$(ntmux3__executions_dir ntmux3)/${id}" "$(ntmux3__executions_dir agent-shell)/${id}"
    do
        if [[ ! -d $dir ]] && ! (umask 077 && mkdir -p -- "$dir")
        then
            ntmux3__fail "Unable to create the execution directory '${dir}'."
            return 1
        fi
    done
    printf '%s\n' "$id"
}

# Copied rather than used where it is: the command -T types points at it,
# and the caller's file may be gone when that command is rerun.
function ntmux3__execution_prompt() {
    local id=$1 source=$2
    local copy
    copy="$(ntmux3__executions_dir agent-shell)/${id}/prompt.md"

    if [[ ! -f $source || ! -r $source ]]
    then
        ntmux3__fail "The initial prompt file '${source}' is not a readable file."
        return 1
    fi

    if [[ ! $source -ef $copy ]] && ! cp -- "$source" "$copy"
    then
        ntmux3__fail "Unable to copy the initial prompt file '${source}' to '${copy}'."
        return 1
    fi
    printf '%s\n' "$copy"
}

function ntmux3__agent_record() {
    printf '%s/%s/agent-shell.json\n' "$(ntmux3__executions_dir ntmux3)" "$1"
}

function ntmux3__report_agent() {
    local id=$1 session_name=$2 agent=$3 waited=$4
    local record by_hand
    record=$(ntmux3__agent_record "$id")
    by_hand="timvisher_emacs agent-shell start --emacs \$(ntmux3 get-editor-pid '${session_name}') --agent ${agent}"
    local host=''
    if [[ $session_name == *'|'* ]]
    then
        host=${session_name%%|*}
        by_hand="on ${host}, timvisher_emacs agent-shell start --emacs \$(ntmux3 get-editor-pid '${session_name#*|}') --agent ${agent}"
    fi

    if [[ ! -s $record ]]
    then
        aictl_error \
            --code "$NTMUX3_CODE_AGENT_NOT_STARTED" \
            --message "The editor Emacs of '${session_name}' reported no ${agent} agent-shell within ${waited}s." \
            --suggestion "Look in that Emacs's *Warnings* buffer, then start it by hand: ${by_hand}" \
            --doc "ai/HOME/.agents/skills/worktree/SKILL.md"
        return 1
    fi

    if [[ $(jq -r '.state // empty' "$record" 2>/dev/null) != started ]]
    then
        local message
        message=$(jq -r '.message // empty' "$record" 2>/dev/null)
        if [[ -z $message ]]
        then
            message="The editor Emacs of '${session_name}' wrote an agent-shell record ntmux3 cannot read: '${record}'."
        fi
        aictl_error \
            --code "$NTMUX3_CODE_AGENT_NOT_STARTED" \
            --message "$message" \
            --suggestion "Start it by hand: ${by_hand}" \
            --doc "ai/HOME/.agents/skills/worktree/SKILL.md"
        return 1
    fi

    local identity='{}'
    # Not asked of this host's Emacsen for a proxy: the session lives in
    # the owner's, which none of them can see.
    if [[ -z $host && $(jq -r .agent "$record") == claude ]]
    then
        identity=$(timvisher_emacs agent-shell identify "$(jq -r .session_id "$record")" 2>/dev/null) ||
            identity='{}'
    fi

    local data
    data=$(jq -c --argjson identity "$identity" \
        'del(.state) + {name: ($identity.name // null), ref: ($identity.ref // null)}' "$record") ||
        {
            ntmux3__fail "Unable to read the agent-shell record '${record}'."
            return 1
        }
    aictl_info \
        --code "$NTMUX3_CODE_AGENT_STARTED" \
        --message "Started a $(jq -r .agent <<< "$data") agent-shell in the editor Emacs of '${session_name}': $(jq -r '"\(.name // .session_id) [\(.ref // "no ref")]"' <<< "$data")." \
        --data "$data" \
        --doc "ai/HOME/.agents/skills/worktree/SKILL.md"
}

function ntmux3__await_agent() {
    local id=$1 session_name=$2 agent=$3
    local deadline record start=$SECONDS
    deadline=$(ntmux3__terminal_number "${TIMVISHER_NTMUX3_AGENT_DEADLINE:-}" 240)
    record=$(ntmux3__agent_record "$id")

    until [[ -s $record ]] || (( start + deadline <= SECONDS ))
    do
        sleep 1
    done
    ntmux3__report_agent "$id" "$session_name" "$agent" "$deadline"
}

# Only new sessions get an agent: re-attaching to an existing session
# with the variables still exported must not start another one.
function ntmux3__new_session() {
    local detached=$1 session_name=$2 target=$3

    local agent=${TIMVISHER_AGENT_SHELL_AGENT-}
    local prompt_file=${TIMVISHER_AGENT_SHELL_INITIAL_PROMPT_FILE-}
    if [[ -z $agent && -n $prompt_file ]]
    then
        agent=claude
    fi

    if [[ -z $agent ]]
    then
        ntmux ${detached:+-d} "$session_name" "$target"
        return
    fi

    case $agent in
        claude|codex)
            ;;
        *)
            ntmux3__fail "TIMVISHER_AGENT_SHELL_AGENT '${agent}' is not claude or codex."
            return 1
            ;;
    esac

    local execution
    execution=$(ntmux3__execution) || return 1

    local -a ntmux3__editor_env=("TIMVISHER_AGENT_SHELL_AGENT=${agent}")
    if [[ -n $prompt_file ]]
    then
        prompt_file=$(ntmux3__execution_prompt "$execution" "$prompt_file") || return 1
        ntmux3__editor_env+=("TIMVISHER_AGENT_SHELL_INITIAL_PROMPT_FILE=${prompt_file}")
    fi
    ntmux3__editor_env+=("TIMVISHER_NTMUX3_EXECUTION=${execution}")

    if [[ -z $detached ]]
    then
        ntmux "$session_name" "$target"
        return
    fi

    ntmux -d "$session_name" "$target" || return
    ntmux3__await_agent "$execution" "$session_name" "$agent"
}

function ntmux3__history() {
    if [[ -n ${ntmux3__state_dir:-} ]]
    then
        printf '%s' "$1" > "${ntmux3__state_dir}/history"
    else
        history -s ntmux3 "$1"
    fi
}

function ntmux3__report_exit() {
    local status=$1 why=$2

    if [[ ! -s $ntmux3__verdict_marker ]]
    then
        ntmux3__fail "ntmux3 ${why} before a tmux session was ready."
    fi
    return "$status"
}

function ntmux3__reporting_run() (
    local ntmux3__verdict_marker="${ntmux3__state_dir}/verdict"

    ntmux3__emit_started

    trap 'ntmux3__report_exit 130 "was interrupted"; exit 130' INT
    trap 'ntmux3__report_exit 129 "was hung up"; exit 129' HUP
    trap 'ntmux3__report_exit 143 "was terminated"; exit 143' TERM

    local status=0
    ntmux3__main "$@" || status=$?
    ntmux3__report_exit "$status" "exited with status ${status}"
)

function ntmux3__reporting() {
    local ntmux3__state_dir
    if ! ntmux3__state_dir=$(mktemp -d "${TMPDIR:-/tmp}/ntmux3-state.XXXXXX")
    then
        ntmux3__emit_started
        ntmux3__fail 'Unable to create the state directory ntmux3 needs to report its outcome.'
        return 1
    fi

    local status=0
    ntmux3__reporting_run "$@" || status=$?

    if [[ -s ${ntmux3__state_dir}/history ]]
    then
        history -s ntmux3 "$(< "${ntmux3__state_dir}/history")"
    fi
    rm -rf -- "$ntmux3__state_dir"
    return "$status"
}

# A proxy session never computes the remote session's name: only the
# host that owns the session resolves the target (trunk caches, gh
# accounts and branch-prefix config differ between hosts), so the proxy
# starts under a temporary name and timvisher_ntmux3_proxy renames it
# when the owner reports ntmux3_session_ready.
function ntmux3__remote() {
    local mode=$1 host=$2 session=$3
    shift 3

    if [[ ! $host =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]]
    then
        ntmux3__fail "ntmux3 --workspace: '${host}' is not a workspace name."
        return 1
    fi

    if [[ -n $session && $session == *[!A-Za-z0-9._/@+-]* ]]
    then
        ntmux3__fail "ntmux3 --session: '${session}' is not a session name."
        return 1
    fi

    if { [[ -n $session ]] && (( 0 < $# )); } || { [[ -z $session ]] && (( 0 == $# )); }
    then
        ntmux3__fail 'ntmux3 --workspace takes a target, or --session with no target.'
        return 1
    fi

    local id='' name
    if [[ -n $session ]]
    then
        name="${host}|${session}"
        id=$(ntmux3__remote_find "$name") || id=''
    fi

    local agent='' prompt_file=''
    if [[ -z $session ]]
    then
        agent=${TIMVISHER_AGENT_SHELL_AGENT-}
        prompt_file=${TIMVISHER_AGENT_SHELL_INITIAL_PROMPT_FILE-}
        if [[ -z $agent && -n $prompt_file ]]
        then
            agent=claude
        fi
        case $agent in
            ''|claude|codex)
                ;;
            *)
                ntmux3__fail "TIMVISHER_AGENT_SHELL_AGENT '${agent}' is not claude or codex."
                return 1
                ;;
        esac
    fi

    local execution='' log='' offset=0
    if [[ -z $id ]]
    then
        execution=$(ntmux3__execution) || return 1
        if [[ -n $prompt_file ]]
        then
            prompt_file=$(ntmux3__execution_prompt "$execution" "$prompt_file") || return 1
        fi
        log="$(ntmux3__executions_dir ntmux3)/${execution}/log"
        if ! : >> "$log"
        then
            ntmux3__fail "Unable to create the instruction log '${log}' for ntmux3 -W"
            return 1
        fi
        offset=$(wc -c < "$log") || offset=0
        offset=${offset//[[:space:]]/}

        local runner
        runner=$(command -v timvisher_ntmux3_proxy) || {
            ntmux3__fail 'ntmux3 -W needs timvisher_ntmux3_proxy on PATH.'
            return 1
        }
        local -a runner_command=("$runner" --host "$host" --execution "$execution" --log "$log")
        if [[ -n $agent ]]
        then
            runner_command+=(--agent "$agent")
        fi
        if [[ -n $prompt_file ]]
        then
            runner_command+=(--prompt-file "$prompt_file")
        fi
        if [[ -n $session ]]
        then
            runner_command+=(--session "$session")
        else
            runner_command+=(-- "$@")
        fi

        name="${host}|pending/${execution}"
        id=$(tmux new-session -d -P -F '#{session_id}' -s "$name" "$(printf '%q ' "${runner_command[@]}")") || {
            ntmux3__fail "Unable to create the tmux session '${name}'."
            return 1
        }

        local -a options=(
            prefix C-M-]
            @ntmux3_host "$host"
            @ntmux3_name "${session:-pending}"
            @ntmux3_execution "$execution"
            @ntmux3_target "${1-}"
            status on
            status-style 'fg=colour88,bg=default'
            status-left '#{@ntmux3_host}:#{@ntmux3_name}'
            status-left-length 200
            status-right ''
            window-status-format ''
            window-status-current-format ''
        )
        local i
        for (( i = 0; i < ${#options[@]}; i += 2 ))
        do
            if ! tmux set-option -t "$id" "${options[i]}" "${options[i + 1]}" > /dev/null
            then
                ntmux3__fail "Unable to set '${options[i]}' on the tmux session '${name}'."
                return 1
            fi
        done
    fi

    case $mode in
        detached)
            if [[ -z $log ]]
            then
                printf '%s\n' "$name"
                return 0
            fi
            if ! ntmux3__wait_for_terminal "$log" "$execution" "$agent" "$offset" "ntmux3 --workspace=${host}"
            then
                if [[ $(cat -- "${log%/*}/proxy.state" 2>/dev/null) != ready ]]
                then
                    tmux kill-session -t "$id" 2>/dev/null
                fi
                return 1
            fi
            ;;
        *)
            if [[ -n ${TMUX:-} ]]
            then
                tmux switch-client -t "$id"
            else
                tmux attach-session -t "$id"
            fi
            ;;
    esac
}

# By exact name, then addressed by id: a name target also prefix-matches
# other sessions.
function ntmux3__remote_find() {
    local want=$1 id name
    while IFS=' ' read -r id name
    do
        if [[ $name == "$want" ]]
        then
            printf '%s\n' "$id"
            return 0
        fi
    done < <(tmux list-sessions -F '#{session_id} #{session_name}' 2>/dev/null)
    return 1
}

function ntmux3__remote_host() {
    local host=$1 self
    if ! command -v timvisher_ntmux3_remote > /dev/null
    then
        ntmux3__fail 'ntmux3 -W needs a remote provider: timvisher_ntmux3_remote is not on PATH.'
        return 1
    fi
    self=$(timvisher_ntmux3_remote self 2>/dev/null) || self=''
    if [[ $host != "$self" ]]
    then
        printf '%s\n' "$host"
    fi
}

# A proxy here started with the same target names its workspace without
# anything resolving the target: the same string, not the same branch.
function ntmux3__remote_pick() {
    local target=${1-} picked host proxy_target
    if [[ -n $target ]]
    then
        while IFS=$'\t' read -r host proxy_target
        do
            if [[ -n $host && $proxy_target == "$target" ]]
            then
                printf '%s\n' "$host"
                return 0
            fi
        done < <(tmux list-sessions -F $'#{@ntmux3_host}\t#{@ntmux3_target}' 2>/dev/null)
    fi
    if ! command -v timvisher_ntmux3_remote > /dev/null
    then
        ntmux3__fail 'ntmux3 -W needs a remote provider: timvisher_ntmux3_remote is not on PATH.'
        return 1
    fi
    if ! picked=$(timvisher_ntmux3_remote pick ${target:+"$target"}) || [[ -z $picked ]]
    then
        ntmux3__fail 'ntmux3 -W: the provider could not pick a workspace; name one with --workspace=<ws>.'
        return 1
    fi
    printf '%s\n' "$picked"
}

function ntmux3__self() {
    command -v timvisher_ntmux3_remote > /dev/null || return 1
    timvisher_ntmux3_remote self 2>/dev/null
}

# A host that is itself a remote (a workspace) has no window to open, so
# -T creates the session here as -d would, and the provider asks the
# laptop to show it, by identity: host, session and execution id. The
# laptop never resolves the target.
function ntmux3__terminal_elsewhere() {
    local self=$1 remote=$2 session=$3
    shift 3

    local execution
    execution=$(ntmux3__execution) || return 1
    local -x TIMVISHER_NTMUX3_EXECUTION=$execution

    local name host shown
    if [[ -n $remote ]]
    then
        local -a args=(-d "--workspace=${remote}")
        [[ -z $session ]] || args+=(--session "$session")
        name=$(ntmux3 "${args[@]}" "$@") || return 1
        host=$remote
        shown=${name#*|}
    else
        name=$(ntmux3 -d "$@") || return 1
        host=$self
        shown=$name
    fi

    if ! timvisher_ntmux3_remote window "$host" "$shown" "$execution" >&2
    then
        ntmux3__fail "tmux session '${name}' is ready here, but the laptop could not open a window on it; attach with ntmux3 --workspace=${host} --session ${shown} from the laptop."
        return 1
    fi
    printf '%s\n' "$name"
}

function ntmux3() {
    if [[ ${1-} == get-editor-pid ]]
    then
        shift
        ntmux3__get_editor_pid "$@"
        return
    fi

    local mode='' remote='' session='' remote_given='' named=''
    while (( 0 < $# ))
    do
        case $1 in
            -d|-T)
                if [[ -n $mode && $mode != "$1" ]]
                then
                    ntmux3__fail "ntmux3 ${mode} cannot be combined with ${1}: the terminal window has to attach to report that its session is ready."
                    return
                fi
                mode=$1
                shift
                ;;
            -W|--workspace)
                remote=''
                remote_given=true
                named=''
                shift
                ;;
            --workspace=*)
                remote=${1#--workspace=}
                if [[ -z $remote ]]
                then
                    ntmux3__usage
                    return
                fi
                remote_given=true
                named=true
                shift
                ;;
            --session)
                if [[ -z ${2-} ]]
                then
                    ntmux3__usage
                    return
                fi
                session=$2
                shift 2
                ;;
            *)
                break
                ;;
        esac
    done

    if [[ -n $session && -z $named ]]
    then
        ntmux3__fail 'ntmux3 --session needs --workspace=<ws>.'
        return
    fi

    if [[ -n $remote_given && -z $named ]]
    then
        remote=$(ntmux3__remote_pick "${1-}") || return 1
    fi

    if [[ -n $remote_given ]]
    then
        remote=$(ntmux3__remote_host "$remote") || return 1
    fi

    local self
    if [[ $mode == -T ]] && self=$(ntmux3__self) && [[ -n $self ]]
    then
        ntmux3__terminal_elsewhere "$self" "$remote" "$session" "$@"
        return
    fi

    if [[ $mode == -T ]]
    then
        if [[ -n $remote ]]
        then
            if [[ -n $session ]]
            then
                set -- --session "$session" "$@"
            fi
            set -- "--workspace=${remote}" "$@"
        fi
        ntmux3__terminal "$@"
        return
    fi

    if [[ -n $remote ]]
    then
        if [[ -n ${TIMVISHER_NTMUX3_EXECUTION:-} && -z ${TIMVISHER_AICTL_LOG:-} ]]
        then
            local execution
            execution=$(ntmux3__execution) || return 1
            local -x TIMVISHER_AICTL_LOG
            TIMVISHER_AICTL_LOG="$(ntmux3__executions_dir ntmux3)/${execution}/log"
        fi
        ntmux3__remote "${mode:+detached}" "$remote" "$session" "$@"
        return
    fi

    if [[ -n $session ]]
    then
        ntmux3__fail 'ntmux3 --session names a session on another workspace, but --workspace names this one.'
        return
    fi

    if [[ $mode == -d ]]
    then
        set -- -d "$@"
    fi

    if [[ -n ${TIMVISHER_NTMUX3_EXECUTION:-} && -z ${TIMVISHER_AICTL_LOG:-} ]]
    then
        local execution
        execution=$(ntmux3__execution) || return 1
        local -x TIMVISHER_AICTL_LOG
        TIMVISHER_AICTL_LOG="$(ntmux3__executions_dir ntmux3)/${execution}/log"
    fi

    if [[ -n ${TIMVISHER_AICTL_LOG:-} ]]
    then
        ntmux3__reporting "$@"
    else
        ntmux3__main "$@"
    fi
}

function ntmux3__main() {
    local detached=
    if [[ $1 == -d ]]
    then
        detached=true
        shift
    fi

    local clone_target=
    local target_file=
    local stack_on_base=
    local expected_pr_md_url=
    local base_dir_or_target_file=

    # --- Parse arguments ---
    if [[ $# == 0 ]]
    then
        if [[ $(pbpaste) == 'ntmux3 '* ]]
        then
            local ntmux3_command_from_clipboard
            ntmux3_command_from_clipboard=$(pbpaste)
            clone_target=${ntmux3_command_from_clipboard#ntmux3 }
        else
            clone_target="$(timvisher_browser tab info .url)"

            if [[ $clone_target == https://github.com/*/pull/* ]]
            then
                # Handle PR URL
                local head_ref
                head_ref="$(timvisher_browser tab js 'document.querySelector(".head-ref").textContent')"
                expected_pr_md_url=${clone_target%/*}
                if [[ $expected_pr_md_url == */pull ]]
                then
                    expected_pr_md_url=${clone_target}
                fi
                local pr_path=${clone_target#https://github.com/}
                local repo_name=${pr_path#*/}
                repo_name=${repo_name%%/*}
                local pr_branch_dir
                if [[ $head_ref == *:* ]]
                then
                    # Cross-fork PR: head_ref is "fork-owner:branch-name"
                    local fork_org="${head_ref%%:*}"
                    local fork_branch="${head_ref#*:}"
                    pr_branch_dir="${fork_org}/${repo_name}/${fork_branch}"
                else
                    pr_branch_dir=${pr_path%/pull/*}
                    pr_branch_dir="${pr_branch_dir}/${head_ref}"
                fi
                # Optimization: if the worktree already exists, use the
                # branch-ish shorthand to avoid a gh API call.
                if [[ -d ${HOME}/git/${pr_branch_dir} ]]
                then
                    clone_target="$pr_branch_dir"
                fi
            elif [[ $clone_target == https://github.com/*/* ]]
            then
                # Handle repo URL - extract org/repo
                local repo_path=${clone_target#https://github.com/}
                local org=${repo_path%%/*}
                repo_path=${repo_path#*/}
                local repo=${repo_path%%/*}
                clone_target="${org}/${repo}"
            else
                ntmux3__fail "'${clone_target}' does not look like a PR or repo URL"
                return
            fi
            ntmux3__history "$clone_target"
        fi
    else
        clone_target="$1"
        base_dir_or_target_file="${2:-}"
    fi

    # --- Pre-processing for non-URL targets ---
    if [[ $clone_target != http*://* ]]
    then
        # Expand tilde (command-line args are already expanded, but
        # clipboard/variable values may not be)
        case $clone_target in
            '~')   clone_target="$HOME" ;;
            \~/*)  clone_target="${HOME}/${clone_target#'~'/}" ;;
        esac

        # Resolve relative FILE paths to absolute (editor needs full path).
        # Relative DIRECTORIES are left as-is so clone() can try remote
        # first — resolving here would turn "org/repo" into an absolute
        # path that bypasses remote-first resolution.
        if [[ $clone_target != /* && -f $clone_target ]]
        then
            local abs_dir
            abs_dir=$(cd "$(dirname "$clone_target")" && pwd -P) || true
            if [[ -n $abs_dir ]]
            then
                clone_target="${abs_dir}/$(basename "$clone_target")"
            fi
        fi

        # File-path inputs: strip to parent dir, preserve file for editor
        if [[ -f $clone_target ]]
        then
            target_file="$clone_target"
            clone_target="$(dirname "$clone_target")"
        fi
    fi

    # Handle arg2: stacked worktree or file
    if [[ -n $base_dir_or_target_file ]]
    then
        if [[ -f $base_dir_or_target_file ]]
        then
            if [[ -z $target_file ]]
            then
                target_file="$base_dir_or_target_file"
            fi
        elif timvisher_git is-branch-ish "$base_dir_or_target_file" "$clone_target"
        then
            info 'arg 2 is a branch-ish; stacking %s on %s' \
                "$clone_target" "$base_dir_or_target_file"
            stack_on_base="$base_dir_or_target_file"
        else
            aictl_notice \
                --code "ntmux3_arg2_ignored" \
                --message "arg 2 '${base_dir_or_target_file}' is neither an existing file nor a branch-ish, so it was ignored and nothing is stacked." \
                --doc "ai/HOME/.agents/skills/worktree/SKILL.md"
        fi
    fi

    if [[ -z $detached && -n $TMUX ]]
    then
        aictl_error \
            --code "ntmux3_inside_tmux" \
            --message "ntmux3 cannot attach a new tmux session from inside an existing one — use -d for detached mode." \
            --reason "Without -d, ntmux3 tries to replace the current tmux client, which isn't supported. Detached mode creates the worktree + session without attaching." \
            --doc "ai/HOME/.agents/skills/worktree/SKILL.md" \
            --suggestion "ntmux3 -d ${clone_target:-<org/repo/branch>}"
        return 1
    fi

    # --- Non-git directory: open as local session ---
    # Only fires as a pre-clone fast path for absolute paths that are
    # clearly not remotes and not under ~/git/.  Relative paths (which
    # could be org/repo shorthands) always go through clone first;
    # non-git dirs are handled as a post-clone fallback below.
    local home_real_ngd git_real_ngd
    home_real_ngd=$(cd "$HOME" && pwd -P 2>/dev/null) || true
    git_real_ngd=$(ntmux3__git_root_real 2>/dev/null) || true

    ntmux3__open_nonrepo_dir() {
        local dir=$1
        local session_name
        # Resolve via the shared resolver so an existing repo is named by
        # exactly the same mechanisms as a managed worktree.  Look up the
        # original file path when the user passed one so that file-level
        # aliases in ntmux3_path_aliases win over the parent-directory
        # match; fall back on the directory for basename.
        session_name=$(ntmux3__resolve_session_name "${target_file:-$dir}" "$dir")
        local sanitized_session_name=${session_name//./_}

        info 'local path: sanitized_session_name=%s base_dir=%s' \
            "$sanitized_session_name" "$dir"

        (
            cd "$dir" ||
                {
                    ntmux3__fail "Unable to cd to '${dir}'"
                    return $?
                }

            maybe_set_beads_topic "$dir"

            if tmux has-session -t="$sanitized_session_name" >/dev/null 2>&1
            then
                if [[ -z $detached ]]
                then
                    ntmux3__attach "$sanitized_session_name"
                else
                    ntmux3__emit_session_ready "$sanitized_session_name" \
                        "tmux session '${sanitized_session_name}' is ready." ||
                        return 1
                    printf '%s\n' "$sanitized_session_name"
                    info 'attach with: ntmux3 '\''%s'\''' "$session_name"
                fi
            else
                ntmux3__new_session "$detached" "${sanitized_session_name}" "${target_file:-.}"
            fi
        )
    }

    # --- bd_topics path: handle as standalone beads topic ---
    # If the target path resolves under the configured bd topics root,
    # treat it as a topic directory rather than a git clone target.
    # Creates the topic via `timvisher_bd_topics new` if missing.
    if [[ $clone_target == /* ]] &&
        command -v timvisher_bd_topics >/dev/null 2>&1
    then
        local bd_candidate=${clone_target%/}
        # Normalize /.beads[/...] suffixes so a user passing the topic's
        # internals (e.g. `.beads/` itself) still routes to the topic dir.
        bd_candidate=${bd_candidate%%/.beads*}
        local bd_dir=$bd_candidate
        local bd_file=$target_file
        # Any trailing path component with an extension is treated as a
        # file; otherwise the whole path is treated as the topic dir.
        if [[ -z $bd_file && ${bd_candidate##*/} == *.* && ! -d $bd_candidate ]]
        then
            bd_file=$bd_candidate
            bd_dir=${bd_candidate%/*}
        fi
        local bd_topic_rel
        if bd_topic_rel=$(command timvisher_bd_topics resolve "$bd_dir")
        then
            ntmux3__handle_bd_topic "$bd_dir" "$bd_topic_rel" "$bd_file" ||
                return $?
            clone_target=$bd_dir
            target_file=$bd_file
            ntmux3__open_nonrepo_dir "$clone_target"
            return
        fi
    fi

    # --- Existing non-managed working tree: just open a session ---
    # If the target is already a checked-out git working tree that is NOT
    # one of our managed worktrees, ntmux3 must do nothing to it but
    # (re)attach a tmux session — it must not route through
    # `timvisher_git clone`.  clone() -> ensure_worktree() calls
    # cache_trunk() unconditionally, deriving the origin from
    # github.com/<org>/<repo>; for a foreign repo that is already present
    # locally (e.g. a clone of a non-GitHub remote) that fetch 404s and
    # the clone dies.
    #
    # Managed worktrees (git common dir under the trunk cache) deliberately
    # fall through to clone so they still get the full managed treatment
    # (fetch, tracking, stacking).  Distinguishing the two is cheap: a
    # couple of local `git rev-parse` calls, no network.
    #
    # Skipped when a stack base is requested (that path needs clone).  PR
    # URLs are http:// so they never match the absolute-path test.
    if [[ -z $stack_on_base ]] &&
        [[ $clone_target == /* && -d $clone_target ]] &&
        git -C "$clone_target" rev-parse --is-inside-work-tree >/dev/null 2>&1 &&
        ! ntmux3__is_managed_worktree "$clone_target"
    then
        ntmux3__open_nonrepo_dir "$clone_target"
        return
    fi

    if [[ $clone_target == /* && -d $clone_target ]] &&
        [[ -z $home_real_ngd || $clone_target != "${home_real_ngd}/git/"* ]] &&
        [[ -z $git_real_ngd || $clone_target != "${git_real_ngd}/"* ]] &&
        ! git -C "$clone_target" rev-parse --is-inside-work-tree >/dev/null 2>&1 &&
        ! [[ $(git -C "$clone_target" rev-parse --is-bare-repository 2>/dev/null) == true ]]
    then
        ntmux3__open_nonrepo_dir "$clone_target"
        return
    fi

    # --- Everything else: pass to timvisher_git clone ---
    # Remote is always tried first.  If clone fails on a non-git
    # directory (e.g. relative path that isn't an org/repo shorthand),
    # fall back to opening it as a local session.

    # Tell an agent up front that this is a long-running op and that the
    # worktree it produces is NOT ready until the completion instruction.
    # The worktree is built in a hidden temp dir and only moved to its
    # canonical path when fully ready, so the canonical path does not even
    # exist until then — editing earlier races the build (ide-8hi).
    if ntmux3__aictl_listening
    then
        aictl_notice \
            --code "$NTMUX3_CODE_WORKTREE_BUILDING" \
            --message "Creating a worktree for '${clone_target}' — a long-running operation (clone, checkout, maintenance, any stacking). Do NOT use or edit the worktree until you see the 'ntmux3_worktree_ready' instruction with its path." \
            --reason "ntmux3 builds the worktree in a hidden temp dir and moves it into its canonical path only when fully ready, so the canonical path does not exist until then. Touching it earlier races the build and edits can be clobbered (e.g. by a stacking reset --hard)." \
            --doc "ai/HOME/.agents/skills/worktree/SKILL.md"
    fi

    local branch_dir
    branch_dir=$(TIMVISHER_NTMUX=1 timvisher_git clone "$clone_target" ${stack_on_base:+"$stack_on_base"}) || {
        if [[ -d $clone_target ]] &&
            ! git -C "$clone_target" rev-parse --is-inside-work-tree >/dev/null 2>&1 &&
            ! [[ $(git -C "$clone_target" rev-parse --is-bare-repository 2>/dev/null) == true ]]
        then
            ntmux3__open_nonrepo_dir "$clone_target"
            return
        fi
        ntmux3__fail "Unable to clone '${clone_target}'"
        return
    }

    [[ -n $branch_dir ]] ||
        {
            ntmux3__fail "Unable to set branch_dir"
            return 1
        }

    # The clone returns only once the worktree is fully built and moved
    # into place, so this is the readiness signal the opener promised.
    if ntmux3__aictl_listening
    then
        aictl_info \
            --code "$NTMUX3_CODE_WORKTREE_READY" \
            --message "Worktree ready at '${branch_dir}'. It is now safe to use and edit." \
            --doc "ai/HOME/.agents/skills/worktree/SKILL.md"
    fi

    # Derive session name from the returned directory (shared resolver).
    local session_name
    session_name=$(ntmux3__resolve_session_name "$branch_dir")

    (
        {
            [[ -n $branch_dir ]] &&
                cd "${branch_dir}"
        } ||
            {
                ntmux3__fail "Unable to cd to ${branch_dir}"
                return $?
            }

        if [[ -n $expected_pr_md_url ]] &&
               ! timvisher_gh pr info --schema-version 1 "$expected_pr_md_url" .url >/dev/null
        then
            warn "Couldn't record %s in timvisher_gh's state; 'timvisher_gh pr info %s' retries it" \
                 "$expected_pr_md_url" "$expected_pr_md_url"
        fi

        local branch_dir_real
        branch_dir_real=$(cd . && pwd -P) || true
        maybe_set_beads_topic "${branch_dir_real:-.}"

        local sanitized_session_name=${session_name//./_}

        info 'sanitized_session_name=%s' "$sanitized_session_name"

        if tmux has-session -t="$sanitized_session_name" >/dev/null 2>&1
        then
            if [[ -z $detached ]]
            then
                # Attach to Existing Session
                ntmux3__attach "$sanitized_session_name"
            else
                ntmux3__emit_session_ready "$sanitized_session_name" \
                    "tmux session '${sanitized_session_name}' is ready." ||
                    return 1
                printf '%s\n' "$sanitized_session_name"
                info 'attach with: ntmux3 '\''%s'\''' "$session_name"
            fi
        else
            ntmux3__new_session "$detached" "${sanitized_session_name}" "${target_file:-.}"
        fi
    )
}

# Local Variables:
# sh-indentation: 4
# End:
