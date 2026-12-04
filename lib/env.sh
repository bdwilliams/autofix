# Shared by `autofix` and `autofix.sh`: locate the install dir and load .env.
# Sourced, never executed.

# Real directory of the autofix checkout (follows the ~/.local/bin symlink).
AUTOFIX_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." && pwd)"

# Load KEY=VALUE lines from a file WITHOUT executing it. Variables already set in the
# real environment win, so `AUTOFIX_AGENT=paseo autofix once` overrides .env.
load_env() {
  local f="$1" line k v
  [[ -f "$f" ]] || return 0
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line#"${line%%[![:space:]]*}"}"                   # trim leading space
    [[ -z "$line" || "$line" == \#* ]] && continue
    line="${line#export }"
    [[ "$line" == *=* ]] || continue
    k="${line%%=*}"; v="${line#*=}"
    [[ "$k" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || continue
    [[ -z "${!k+x}" ]] || continue                            # already set: keep it
    if   [[ "$v" =~ ^\"([^\"]*)\"[[:space:]]*(#.*)?$ ]]; then v="${BASH_REMATCH[1]}"
    elif [[ "$v" =~ ^\'([^\']*)\'[[:space:]]*(#.*)?$ ]]; then v="${BASH_REMATCH[1]}"
    else v="${v%%[[:space:]]#*}"; v="${v%"${v##*[![:space:]]}"}"; fi   # strip trailing " # comment"
    v="${v//\$HOME/$HOME}"; v="${v/#\~/$HOME}"
    export "$k=$v"
  done < "$f"
}

BASE="${AUTOFIX_HOME:-$AUTOFIX_DIR}"
load_env "$BASE/.env"
BASE="${AUTOFIX_HOME:-$AUTOFIX_DIR}"          # .env may have set AUTOFIX_HOME
AGENT_KIND="${AUTOFIX_AGENT:-claude}"         # claude | paseo | custom
