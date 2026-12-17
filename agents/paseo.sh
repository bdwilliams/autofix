# Agent backend: the Paseo CLI (https://paseo.sh). One Paseo workspace and chat per PR, grouped in an
# "autofix" project, so every fix is visible (and resumable) in the Paseo UI.
#
#   AUTOFIX_PASEO_PROVIDER   provider for `paseo run`, e.g. claude or claude/claude-opus-5-5
#   AUTOFIX_MODE             permission mode; Paseo's own default is Always Ask, which would stall unattended

agent_label="paseo"
agent_reuses_chats=1
PASEO_PROVIDER="${AUTOFIX_PASEO_PROVIDER:-${AUTOFIX_PROVIDER:-claude}}"   # AUTOFIX_PROVIDER: old name, still honoured

# If launched from inside a Paseo agent, `paseo run` is agent-scoped and silently ignores the
# workspace we pass (the fix agent would land in the caller's workspace). Never inherit that scope.
for v in $(env | grep -o '^PASEO_[A-Z_]*' | grep -v -E '^PASEO_(HOME|PROVIDER)$'); do unset "$v"; done

agent_preflight() {
  command -v paseo >/dev/null 2>&1 || { log "paseo CLI not found on PATH"; return 1; }
  paseo status >/dev/null 2>&1 || { log "paseo daemon not reachable, skipping (start it with: paseo start)"; return 1; }
}

# Find (or create) the Paseo project that groups every autofix workspace; prints its id.
paseo_project() {
  local id
  id=$(paseo project ls --json 2>/dev/null | jq -r --arg p "$BASE" '[.[]|select(.path==$p)][0].projectId // empty')
  if [[ -z "$id" ]]; then
    paseo project create "$BASE" >/dev/null 2>&1
    id=$(paseo project ls --json 2>/dev/null | jq -r --arg p "$BASE" '[.[]|select(.path==$p)][0].projectId // empty')
    [[ -n "$id" ]] && paseo project rename "$id" "autofix" >/dev/null 2>&1
  fi
  [[ -n "$id" ]] && echo "$id"
}
paseo_workspace() { # path title -> workspace id, inside the autofix project
  local proj; proj=$(paseo_project) || return 1
  paseo workspace create --project "$proj" --isolation local --path "$1" --title "$2" --json 2>/dev/null | jq -er '.workspaceId'
}

agent_start() { # key title wt prompt  -> A_ID A_WS A_OUT A_RC   (A_SETUP_FAIL=1 if no workspace)
  local key="$1" title="$2" wt="$3" prompt="$4"
  A_SETUP_FAIL=0; A_ID=""
  A_WS=$(paseo_workspace "$wt" "$title") || { A_SETUP_FAIL=1; A_WS=""; A_OUT="could not create Paseo workspace"; A_RC=1; return; }
  local -a pargs=(run "$prompt" --workspace "$A_WS" --title "$title"
                  --label autofix=true --label "pr=$key"
                  --wait-timeout "$AGENT_TIMEOUT" --json)
  [[ -n "$PASEO_PROVIDER" ]] && pargs+=(--provider "$PASEO_PROVIDER")
  [[ -n "$MODE" ]] && pargs+=(--mode "$MODE")
  A_OUT=$(paseo "${pargs[@]}" 2>&1)
  A_RC=$?
  A_ID=$(sed -n '/^{/,$p' <<<"$A_OUT" | jq -r '.agentId // empty' 2>/dev/null)
}

agent_reusable() { # agent-id wt -> 0 reuse it, 1 start a fresh one, 2 busy
  local info
  [[ -n "$1" && -d "$2" ]] || return 1
  info=$(paseo inspect "$1" 2>/dev/null)
  grep -q '^Archived  *false' <<<"$info" || return 1
  grep -q '^Status  *\(idle\|error\)' <<<"$info" || return 2
  return 0
}

agent_send() { # agent-id wt prompt -> A_OUT A_RC
  A_OUT=$(timeout "$AGENT_TIMEOUT" paseo send "$1" "$3" --json 2>&1)
  A_RC=$?
}

# Every autofix chat and workspace Paseo knows about, as "<dir>\t<status>" lines (for sweep()):
# chats labelled autofix=true, plus workspaces in the autofix project (status "-").
agent_dirs() {
  paseo ls -g --label autofix=true --json 2>/dev/null \
    | jq -r --arg h "$HOME" '.[] | "\(.cwd | sub("^~"; $h))\t\(.status)"'
  paseo workspace ls --json 2>/dev/null | jq -r '.[] | select(.project=="autofix") | "\(.cwd)\t-"'
  return 0
}

agent_archive() { # wt: archive the Paseo workspace(s) rooted there, and any autofix chat left in it
  local id
  for id in $(paseo workspace ls --json 2>/dev/null | jq -r --arg d "$1" '.[]|select(.cwd==$d)|.workspaceId'); do
    paseo workspace archive "$id" >/dev/null 2>&1
  done
  for id in $(paseo ls -g --label autofix=true --json 2>/dev/null \
              | jq -r --arg d "$1" --arg h "$HOME" '.[] | select((.cwd | sub("^~"; $h)) == $d) | .id'); do
    paseo archive "$id" >/dev/null 2>&1
  done
}

agent_stop_all() {
  local id
  for id in $(paseo ls --label autofix=true -q 2>/dev/null); do paseo stop "$id" >/dev/null 2>&1 && echo "interrupted agent $id"; done
  return 0
}
