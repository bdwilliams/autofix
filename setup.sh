#!/usr/bin/env bash
# One-shot setup for autofix: installs what it needs, signs you in where it needs access, writes .env,
# puts `autofix` on your PATH and ends with a read-only scan. Safe to run again: every step checks first.
#
#   ./setup.sh            interactive; asks before installing anything or signing in
#   ./setup.sh --check    only report what is missing; changes nothing and asks nothing
#   ./setup.sh --yes      take the default answer to every yes/no question (sign-ins still need you)
set -uo pipefail

DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
CHECK=0; YES=0
for a in "$@"; do
  case "$a" in
    --check) CHECK=1 ;;
    --yes|-y) YES=1 ;;
    -h|--help) sed -n '2,8p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "setup.sh: unknown option $a" >&2; exit 2 ;;
  esac
done
TTY=0; [[ -t 0 ]] && TTY=1
(( CHECK )) && TTY=0

if [[ -t 1 ]]; then B=$'\033[1m'; G=$'\033[32m'; Y=$'\033[33m'; R=$'\033[31m'; N=$'\033[0m'; else B="" G="" Y="" R="" N=""; fi
step() { echo; echo "${B}==> $*${N}"; }
ok()   { echo "  ${G}ok${N}    $*"; }
warn() { echo "  ${Y}warn${N}  $*"; }
bad()  { echo "  ${R}miss${N}  $*"; PROBLEMS=$((PROBLEMS+1)); }
info() { echo "        $*"; }
PROBLEMS=0

# ask <question> <default y|n>: yes/no. --yes takes the default; with no terminal the answer is no.
ask() {
  local q="$1" def="${2:-y}" hint reply
  (( CHECK )) && return 1
  if (( YES )); then [[ "$def" == y ]]; return; fi
  (( TTY )) || return 1
  [[ "$def" == y ]] && hint="Y/n" || hint="y/N"
  read -r -p "  $q [$hint] " reply || return 1
  reply="${reply:-$def}"
  [[ "$reply" =~ ^[Yy] ]]
}
# prompt <question> <default>: free text; prints the answer.
prompt() {
  local q="$1" def="${2:-}" reply
  if (( ! TTY || YES )); then echo "$def"; return; fi
  read -r -p "  $q${def:+ [$def]} " reply || reply=""
  echo "${reply:-$def}"
}
have() { command -v "$1" >/dev/null 2>&1; }

OS=$(uname -s); PM=""
if   [[ "$OS" == Darwin ]] && have brew; then PM=brew
elif have apt-get; then PM=apt
elif have dnf;     then PM=dnf
fi
SUDO=""; [[ $EUID -ne 0 ]] && have sudo && SUDO=sudo

# sudo_note: said once, before the first command that will ask for your password.
SUDO_SAID=0
sudo_note() {
  [[ -n "$SUDO" && "$PM" != brew && $SUDO_SAID -eq 0 ]] || return 0
  SUDO_SAID=1
  info "This uses sudo, so it may ask for your password."
}

# ---------------------------------------------------------------- 1. tools from the package manager
step "1/7 Tools: bash 4+, git, jq, flock, timeout, uuidgen, curl"
declare -A PKG_APT=( [git]=git [jq]=jq [flock]=util-linux [timeout]=coreutils [uuidgen]=uuid-runtime [curl]=curl )
declare -A PKG_BREW=( [git]=git [jq]=jq [flock]=util-linux [timeout]=coreutils [uuidgen]=util-linux [curl]=curl )
declare -A PKG_DNF=( [git]=git [jq]=jq [flock]=util-linux [timeout]=coreutils [uuidgen]=util-linux [curl]=curl )
missing=(); pkgs=()
for t in git jq flock timeout uuidgen curl; do
  # macOS' coreutils installs GNU tools as gtimeout, gdate...; autofix wants the plain names first on PATH.
  if have "$t"; then ok "$t"; else
    missing+=("$t")
    case "$PM" in
      apt) pkgs+=("${PKG_APT[$t]}") ;;
      brew) pkgs+=("${PKG_BREW[$t]}") ;;
      dnf) pkgs+=("${PKG_DNF[$t]}") ;;
    esac
  fi
done
if (( BASH_VERSINFO[0] >= 4 )); then ok "bash ${BASH_VERSION%%(*}"; else
  bad "bash ${BASH_VERSION%%(*} is too old (autofix needs 4+)"
  [[ "$PM" == brew ]] && info "brew install bash, then run this again with the new bash first on PATH"
fi
if (( ${#missing[@]} )); then
  bad "not installed: ${missing[*]}"
  if [[ -z "$PM" ]]; then
    info "No apt, dnf or brew found: install those yourself."
  elif ask "Install ${pkgs[*]} with $PM?" y; then
    sudo_note
    case "$PM" in
      apt) $SUDO apt-get update -qq && $SUDO apt-get install -y "${pkgs[@]}" ;;
      brew) brew install "${pkgs[@]}" ;;
      dnf) $SUDO dnf install -y "${pkgs[@]}" ;;
    esac
    for t in "${missing[@]}"; do have "$t" && PROBLEMS=$((PROBLEMS-1)) || warn "$t is still missing"; done
  fi
fi
if [[ "$OS" == Darwin ]] && ! date --version >/dev/null 2>&1; then
  warn "macOS: autofix needs GNU date and stat first on PATH (brew install coreutils, then add its gnubin folder to PATH)."
fi

# ---------------------------------------------------------------- 2. gh
step "2/7 GitHub CLI (gh)"
if have gh; then ok "gh $(gh --version | head -1 | cut -d' ' -f3)"; else
  bad "gh is not installed"
  if [[ -z "$PM" ]]; then info "Install it from https://cli.github.com"
  elif ask "Install gh?" y; then
    sudo_note
    case "$PM" in
      brew) brew install gh ;;
      dnf) $SUDO dnf install -y gh ;;
      apt)
        $SUDO mkdir -p -m 755 /etc/apt/keyrings
        curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg | $SUDO tee /etc/apt/keyrings/githubcli-archive-keyring.gpg >/dev/null
        $SUDO chmod go+r /etc/apt/keyrings/githubcli-archive-keyring.gpg
        echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" \
          | $SUDO tee /etc/apt/sources.list.d/github-cli.list >/dev/null
        $SUDO apt-get update -qq && $SUDO apt-get install -y gh ;;
    esac
    have gh && PROBLEMS=$((PROBLEMS-1))
  fi
fi
if have gh; then
  if gh auth status >/dev/null 2>&1; then ok "signed in to GitHub as $(gh api user -q .login 2>/dev/null)"; else
    bad "gh is not signed in"
    # repo: read PRs and push fix commits; read:org: see the org's repos; workflow: push to branches that touch workflows.
    if ask "Sign in to GitHub now? (opens gh's login: choose SSH, and let it upload a key if you have none)" y; then
      gh auth login --scopes repo,read:org,workflow && PROBLEMS=$((PROBLEMS-1))
    fi
  fi
  if gh auth status >/dev/null 2>&1; then
    # ssh -T exits 1 even on success, so read what it says instead of its status.
    ssh_out=$(ssh -o BatchMode=yes -o ConnectTimeout=8 -T git@github.com 2>&1 || true)
    if [[ "$ssh_out" == *"successfully authenticated"* ]]; then
      ok "git over SSH works (clones and pushes use your SSH key)"
    else
      warn "git over SSH to github.com didn't work. Clones with git@github.com: URLs and pushes need a key:"
      info "gh ssh-key add ~/.ssh/id_ed25519.pub   (ssh-keygen -t ed25519 first if you have none), or run: gh auth setup-git for HTTPS."
    fi
  fi
fi

# ---------------------------------------------------------------- 3. the agent
step "3/7 The agent that does the fixing"
AGENT=$(sed -n 's/^AUTOFIX_AGENT=\([a-z]*\).*/\1/p' "$DIR/.env" 2>/dev/null | head -1)
if [[ -z "$AGENT" ]]; then AGENT=$(prompt "Which agent backend? claude, paseo or custom" claude); fi
AGENT=${AGENT:-claude}
case "$AGENT" in
  claude|paseo|custom) ;;
  *) warn "unknown agent '$AGENT', using claude"; AGENT=claude ;;
esac
ok "agent: $AGENT"
if [[ "$AGENT" == claude || "$AGENT" == paseo ]]; then
  if have claude; then ok "claude CLI ($(claude --version 2>/dev/null | head -1))"; else
    bad "Claude Code CLI is not installed"
    if ask "Install Claude Code with its official installer (curl https://claude.ai/install.sh | bash)?" y; then
      curl -fsSL https://claude.ai/install.sh | bash
      export PATH="$HOME/.local/bin:$PATH"
      have claude && PROBLEMS=$((PROBLEMS-1))
    fi
  fi
  if have claude; then
    info "Claude Code must be signed in too: run 'claude' once in a terminal and follow the login if you haven't."
  fi
fi
if [[ "$AGENT" == paseo ]]; then
  if have paseo; then ok "paseo CLI"; else bad "paseo CLI is not installed (https://paseo.sh): install it, then run this again"; fi
fi
if [[ "$AGENT" == custom ]]; then
  grep -q '^AUTOFIX_AGENT_CMD=' "$DIR/.env" 2>/dev/null && ok "AUTOFIX_AGENT_CMD is set" || warn "set AUTOFIX_AGENT_CMD in .env"
fi

# ---------------------------------------------------------------- 4. gcloud (optional)
step "4/7 Google Cloud CLI (optional: LDE's dev secrets come from Secret Manager)"
info "autofix itself doesn't use gcloud. Skip this unless you also run LDE (lde install reads secrets through it)."
if have gcloud; then
  ok "gcloud installed"
  if gcloud auth list --filter=status:ACTIVE --format='value(account)' 2>/dev/null | grep -q .; then
    ok "gcloud signed in as $(gcloud auth list --filter=status:ACTIVE --format='value(account)' | head -1)"
  elif ask "Sign in to gcloud now (gcloud auth login)?" y; then
    gcloud auth login
    ask "Also set up application-default credentials (gcloud auth application-default login)?" n && gcloud auth application-default login
  else
    warn "gcloud isn't signed in: run gcloud auth login before lde install"
  fi
elif ask "Install the Google Cloud CLI and sign in? (only needed for LDE)" n; then
  sudo_note
  case "$PM" in
    brew) brew install --cask google-cloud-sdk ;;
    apt)
      $SUDO apt-get install -y apt-transport-https ca-certificates gnupg >/dev/null
      curl -fsSL https://packages.cloud.google.com/apt/doc/apt-key.gpg | $SUDO gpg --dearmor --yes -o /usr/share/keyrings/cloud.google.gpg
      echo "deb [signed-by=/usr/share/keyrings/cloud.google.gpg] https://packages.cloud.google.com/apt cloud-sdk main" \
        | $SUDO tee /etc/apt/sources.list.d/google-cloud-sdk.list >/dev/null
      $SUDO apt-get update -qq && $SUDO apt-get install -y google-cloud-cli ;;
    *) info "Install it from https://cloud.google.com/sdk/docs/install, then run this again." ;;
  esac
  have gcloud && gcloud auth login
else
  info "skipped"
fi

# ---------------------------------------------------------------- 5. .env
step "5/7 Configuration (.env)"
ENVF="$DIR/.env"
# env_get KEY: the value of an uncommented KEY= line.
env_get() { sed -n "s/^$1=\([^#]*\).*/\1/p" "$ENVF" 2>/dev/null | head -1 | sed 's/[[:space:]]*$//; s/^"\(.*\)"$/\1/'; }
# env_set KEY VALUE: replaces KEY's line (commented out or not), or adds one at the end.
env_set() {
  local k="$1" v="$2" tmp
  tmp=$(mktemp)
  K="$k" V="$v" awk '
    BEGIN { k = ENVIRON["K"]; v = ENVIRON["V"] }
    !done && ($0 ~ "^" k "=" || $0 ~ "^# ?" k "=") { print k "=" v; done = 1; next }
    { print }
    END { if (!done) print k "=" v }' "$ENVF" > "$tmp" && cat "$tmp" > "$ENVF"
  rm -f "$tmp"
}
# Keep $HOME unexpanded in .env, as .env.example does: autofix expands it when it loads the file.
home_form() { local p="${1/#\~/$HOME}"; echo "${p/#$HOME/\$HOME}"; }
expand() { local p="${1/#\~/$HOME}"; echo "${p/\$HOME/$HOME}"; }

if [[ ! -f "$ENVF" ]]; then
  if (( CHECK )); then bad ".env doesn't exist yet (setup.sh creates it from .env.example)"; else
    cp "$DIR/.env.example" "$ENVF"; ok "created .env from .env.example"
  fi
fi
if [[ -f "$ENVF" ]]; then
  guess_owner=$(gh repo list --limit 1 --json owner -q '.[0].owner.login' 2>/dev/null || true)
  cur=$(env_get AUTOFIX_OWNER); [[ "$cur" == your-org ]] && cur=""
  if [[ -z "$cur" ]]; then
    v=$(prompt "GitHub org or user whose repos to watch (AUTOFIX_OWNER)" "${guess_owner:-}")
    [[ -n "$v" ]] && env_set AUTOFIX_OWNER "$v" && cur=$v
  fi
  [[ -n "$cur" ]] && ok "AUTOFIX_OWNER=$cur" || bad "AUTOFIX_OWNER isn't set"
  OWNER=$cur

  cur=$(env_get AUTOFIX_ROOT); [[ "$cur" == *your-org* ]] && cur=""
  if [[ -z "$cur" ]]; then
    v=$(prompt "Folder holding your local clones, one per repo (AUTOFIX_ROOT)" "$(dirname "$DIR")")
    [[ -n "$v" ]] && env_set AUTOFIX_ROOT "$(home_form "$v")" && cur=$(home_form "$v")
  fi
  [[ -n "$cur" ]] && ok "AUTOFIX_ROOT=$cur" || bad "AUTOFIX_ROOT isn't set"
  ROOT=$(expand "${cur:-}")
  if [[ -n "$ROOT" && ! -d "$ROOT" ]]; then
    if ask "$ROOT doesn't exist. Create it?" y; then mkdir -p "$ROOT" && ok "created $ROOT"; else warn "$ROOT doesn't exist"; fi
  fi

  cur=$(env_get AUTOFIX_BOT); [[ "$cur" == your-review-bot ]] && cur=""
  if [[ -z "$cur" ]]; then
    v=$(prompt "GitHub login of the review bot whose reports drive fixes (AUTOFIX_BOT)" "")
    [[ -n "$v" ]] && env_set AUTOFIX_BOT "$v" && cur=$v
  fi
  [[ -n "$cur" ]] && ok "AUTOFIX_BOT=$cur" || bad "AUTOFIX_BOT isn't set"

  [[ -n "$(env_get AUTOFIX_AGENT)" ]] || env_set AUTOFIX_AGENT "$AGENT"
  if [[ -z "$(env_get AUTOFIX_WORKTREES)" ]] && (( TTY && ! YES )); then
    v=$(prompt "Where should the per-PR worktrees go? Empty keeps the default (worktrees/ in this folder)" "")
    [[ -n "$v" ]] && { env_set AUTOFIX_WORKTREES "$(home_form "$v")"; mkdir -p "$(expand "$v")"; }
  fi
  [[ -n "$(env_get AUTOFIX_WORKTREES)" ]] && ok "AUTOFIX_WORKTREES=$(env_get AUTOFIX_WORKTREES)"
fi

# ---------------------------------------------------------------- 6. local clones
step "6/7 Local clones of the repos to watch"
if [[ -n "${OWNER:-}" && -n "${ROOT:-}" && -d "${ROOT:-}" ]] && have gh && gh auth status >/dev/null 2>&1; then
  mapfile -t repos < <(gh repo list "$OWNER" --limit 200 --no-archived --json name -q '.[].name' 2>/dev/null)
  have_n=0; absent=()
  for r in "${repos[@]}"; do
    if [[ -d "$ROOT/$r/.git" ]]; then have_n=$((have_n+1)); else absent+=("$r"); fi
  done
  ok "$have_n of ${#repos[@]} $OWNER repos are cloned under $ROOT"
  if (( ${#absent[@]} )); then
    info "autofix only works on PRs in repos it has a clone of. Not cloned: ${absent[*]:0:12}$([[ ${#absent[@]} -gt 12 ]] && echo " … (${#absent[@]} in all)")"
    if ask "Clone any of them now?" n; then
      want=$(prompt "Repo names, space separated (or 'all')" "")
      [[ "$want" == all ]] && want="${absent[*]}"
      for r in $want; do
        [[ -d "$ROOT/$r/.git" ]] && continue
        gh repo clone "$OWNER/$r" "$ROOT/$r" -- --quiet && ok "cloned $r" || warn "couldn't clone $r"
      done
    fi
  fi
else
  info "skipped: needs AUTOFIX_OWNER, AUTOFIX_ROOT and a signed-in gh"
fi

# ---------------------------------------------------------------- 7. autofix on PATH
step "7/7 The autofix command"
LINK="$HOME/.local/bin/autofix"
if [[ "$(readlink -f "$LINK" 2>/dev/null)" == "$DIR/autofix" ]]; then ok "$LINK -> $DIR/autofix"
elif (( CHECK )); then bad "$LINK isn't set up"
elif [[ -e "$LINK" && ! -L "$LINK" ]]; then warn "$LINK exists and isn't a symlink: left alone"
else
  if [[ -L "$LINK" ]]; then ask "$LINK points at $(readlink "$LINK"). Point it here instead?" y || LINK=""; fi
  if [[ -n "$LINK" ]]; then mkdir -p "$(dirname "$LINK")" && ln -sfn "$DIR/autofix" "$LINK" && ok "linked $LINK"; fi
fi
case ":$PATH:" in *":$HOME/.local/bin:"*) ;; *)
  warn "$HOME/.local/bin isn't on your PATH. Add this to ~/.bashrc or ~/.zshrc:"
  info 'export PATH="$HOME/.local/bin:$PATH"' ;;
esac

# ---------------------------------------------------------------- done
echo
if (( PROBLEMS > 0 )); then
  echo "${Y}${B}$PROBLEMS thing(s) still need attention (see 'miss' above). Run ./setup.sh again after fixing them.${N}"
  exit 1
fi
echo "${G}${B}Everything autofix needs is in place.${N}"
if ask "Run a read-only scan now ('autofix scan')?" y; then "$DIR/autofix" scan; fi
echo
echo "Next: autofix start       (poll every 10m in the background; autofix log follows it, autofix stop ends it)"
