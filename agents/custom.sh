# Agent backend: any command you configure.
#
#   AUTOFIX_AGENT=custom
#   AUTOFIX_AGENT_CMD='my-agent --headless'
#
# The command runs inside the PR's worktree with the prompt on stdin. It must edit files and
# `git commit` (not push); exit 0 when it is done. Extra context is exported:
#   AUTOFIX_PR (owner/repo#n)   AUTOFIX_PROMPT_FILE (the same prompt as a file)   AUTOFIX_WORKTREE
# There is no session to resume, so a re-review gets a fresh worktree and a fresh run.

agent_label="custom command"
agent_reuses_chats=0

agent_preflight() {
  [[ -n "${AUTOFIX_AGENT_CMD:-}" ]] || { log "AUTOFIX_AGENT=custom needs AUTOFIX_AGENT_CMD"; return 1; }
}

agent_start() { # key title wt prompt  -> A_ID A_WS A_OUT A_RC
  local pf; pf=$(mktemp)
  printf '%s' "$4" > "$pf"
  A_ID=""; A_WS=""
  A_OUT=$(cd "$3" && AUTOFIX_PR="$1" AUTOFIX_PROMPT_FILE="$pf" AUTOFIX_WORKTREE="$3" \
          timeout "$AGENT_TIMEOUT" bash -c "$AUTOFIX_AGENT_CMD" < "$pf" 2>&1)
  A_RC=$?
  rm -f "$pf"
}

agent_reusable() { return 1; }
agent_send()     { A_OUT="custom agents have no session to resume"; A_RC=1; }
agent_archive()  { :; }
agent_dirs()     { :; }
agent_stop_all() { [[ -n "${1:-}" ]] && kill -TERM -- "-$1" 2>/dev/null && echo "interrupted any in-flight agent"; return 0; }
