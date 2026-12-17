# Agent backend: Claude Code CLI (`claude -p`). The default.
#
# One headless session per PR, run inside that PR's worktree. A re-review of the same PR resumes
# the session (--resume), so the agent keeps its context. Runs are synchronous: the pass waits for
# claude to exit (bounded by AUTOFIX_TIMEOUT).
#
#   AUTOFIX_CLAUDE_MODEL   passed as --model (empty = claude's own default)
#   AUTOFIX_CLAUDE_ARGS    extra flags, e.g. "--effort high --max-budget-usd 5"
#   AUTOFIX_MODE           permission mode; default "auto" (see README)

agent_label="claude CLI"
agent_reuses_chats=1

agent_preflight() {
  command -v claude >/dev/null 2>&1 || { log "claude CLI not found on PATH (set AUTOFIX_AGENT to use another backend)"; return 1; }
  command -v uuidgen >/dev/null 2>&1 || { log "uuidgen not found (needed for claude session ids)"; return 1; }
}

_claude_run() { # session-flag session-id wt prompt  -> A_OUT, A_RC
  local flag="$1" sid="$2" wt="$3" prompt="$4"
  local -a args=(-p "$flag" "$sid" --permission-mode "$MODE")
  [[ -n "${AUTOFIX_CLAUDE_MODEL:-}" ]] && args+=(--model "$AUTOFIX_CLAUDE_MODEL")
  # shellcheck disable=SC2206  # word-splitting the user's extra flags is the point
  [[ -n "${AUTOFIX_CLAUDE_ARGS:-}" ]] && args+=($AUTOFIX_CLAUDE_ARGS)
  A_OUT=$(cd "$wt" && printf '%s' "$prompt" | timeout "$AGENT_TIMEOUT" claude "${args[@]}" 2>&1)
  A_RC=$?
}

agent_start() { # key title wt prompt  -> A_ID A_WS A_OUT A_RC
  A_ID=$(uuidgen); A_WS=""
  _claude_run --session-id "$A_ID" "$3" "$4"
}

agent_reusable() { # agent-id wt -> 0 reuse it, 1 start a fresh one, 2 busy
  [[ -n "$1" && -d "$2" ]] || return 1
  return 0
}

agent_send() { # agent-id wt prompt  -> A_OUT A_RC
  _claude_run --resume "$1" "$2" "$3"
}

agent_archive() { :; }   # nothing outside the worktree to clean up
agent_dirs()    { :; }   # no chats outside the worktree registry

agent_stop_all() { # loop-pid: the loop runs in its own session, so its process group is everything it started
  [[ -n "${1:-}" ]] && kill -TERM -- "-$1" 2>/dev/null && echo "interrupted any in-flight claude run"
  return 0
}
