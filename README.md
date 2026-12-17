# autofix

Watches your open GitHub pull requests for review-bot reports and, when a report says the PR needs
work, has an AI coding agent fix the findings in an isolated git worktree, pushes the result to the
PR branch, and asks the bot to review again. It repeats until the bot's confidence is high enough or
the attempt budget runs out.

It only touches a PR when **all** of these hold:

- you authored it; it is open, not a draft, and from the same repo (not a fork)
- every commit on it is authored by you (unknown authors fail closed)
- the bot's report for the PR's *current* head commit is finished, with confidence below `AUTOFIX_MIN_CONF`
- that review has not been handled yet and fewer than `AUTOFIX_MAX_ATTEMPTS` rounds have been used

The agent pushes its own commits (plain, never forced) and makes any PR description update or PR comment
it would otherwise only suggest, without asking. It pulls (`git pull --rebase` on the PR branch) before it
changes anything and again before it pushes; it never rebases onto the base branch. `autofix.sh` pushes
anything it left unpushed, the same way.

## Requirements

- Linux or macOS with `bash` 4+, `git`, `jq`, `flock`, `timeout`, `uuidgen`
  (macOS: `brew install bash jq util-linux coreutils`, and make sure GNU `date`/`stat` are first on `PATH`)
- [`gh`](https://cli.github.com), authenticated (`gh auth login`) with access to the repos
- Local clones of the repos you want watched, all side by side in one directory
- One agent backend (see below): the [Claude Code](https://claude.com/claude-code) CLI by default

## Setup

The quick way: clone it anywhere and run the setup script. It checks each step, asks before
installing anything or signing in, and can be run again safely.

```sh
git clone https://github.com/bdwilliams/autofix ~/tools/autofix
~/tools/autofix/setup.sh          # --check only reports what is missing; --yes takes the default answers
```

It installs `jq`, `flock` and the other tools (apt, dnf or brew), installs `gh` and runs `gh auth login`,
checks git over SSH, installs the Claude Code CLI if you use that agent, optionally installs the Google
Cloud CLI and runs `gcloud auth login` (autofix doesn't use it; LDE does), writes `.env`, offers to
clone missing repos, links `autofix` into `~/.local/bin` and finishes with `autofix scan`.

The same steps by hand:

```sh
# 1. Clone it anywhere
git clone https://github.com/bdwilliams/autofix ~/tools/autofix
cd ~/tools/autofix

# 2. Put the `autofix` command on your PATH with a symlink
mkdir -p ~/.local/bin
ln -s "$PWD/autofix" ~/.local/bin/autofix
#    ...make sure ~/.local/bin is on PATH (add to ~/.bashrc or ~/.zshrc if it is not):
#    export PATH="$HOME/.local/bin:$PATH"

# 3. Configure
cp .env.example .env
$EDITOR .env          # set AUTOFIX_OWNER, AUTOFIX_ROOT, AUTOFIX_BOT at minimum

# 4. Look before it acts: a read-only report of what it would do for every open PR, and why
autofix scan
```

The symlink is safe: the scripts resolve their real location, so `.env`, `logs/`, state files and
worktrees all live in the checkout, not next to the symlink. To undo it: `rm ~/.local/bin/autofix`.
If you would rather not symlink, run `~/tools/autofix/autofix <command>` directly.

### Repo layout it expects

`AUTOFIX_ROOT` is a directory containing one clone per repo, e.g.

```
~/repos/your-org/
├── api/        <- git clone of your-org/api
├── web/        <- git clone of your-org/web
└── autofix/    <- this repo (ignored: its origin is not under AUTOFIX_OWNER)
```

Only real clones (a `.git` directory) whose `origin` is on `github.com` under `AUTOFIX_OWNER` are used.
If you have open PRs in a repo with no local clone, `autofix scan` warns about it.

## Usage

```
autofix scan                     read-only: what it would do for every open PR, and why
autofix once [--dry]             one pass now in the foreground (--dry changes nothing)
autofix start [INTERVAL] [--for DURATION] [--dry] [--detach]
                                 poll in the background (default every 10m, until stopped) and follow the log
autofix status                   is it running? last few log lines
autofix log                      follow the log
autofix stop [--now]             stop polling; --now also interrupts an in-flight fix
```

INTERVAL / DURATION look like `90s`, `10m`, `2h`. Example: `autofix start 5m --for 4h`.
While a bot review is pending the loop re-checks every 45s instead of waiting a full interval.

## Choosing the agent

Set `AUTOFIX_AGENT` in `.env` (or in the environment for one run: `AUTOFIX_AGENT=paseo autofix once`).

| `AUTOFIX_AGENT` | What runs | Notes |
| --- | --- | --- |
| `claude` (default) | `claude -p` in the PR's worktree | One session per PR; a re-review resumes the same session. Set `AUTOFIX_CLAUDE_MODEL` / `AUTOFIX_CLAUDE_ARGS` to tune it. |
| `paseo` | [Paseo](https://paseo.sh) CLI | One workspace and chat per PR under an "autofix" project, visible in the Paseo UI. Set `AUTOFIX_PASEO_PROVIDER` (e.g. `claude/claude-opus-5-5`). |
| `custom` | your command, `AUTOFIX_AGENT_CMD` | Runs in the worktree with the prompt on stdin; must edit and `git commit` and exit 0 (pushing is optional: autofix pushes whatever is left unpushed). Also gets `AUTOFIX_PR`, `AUTOFIX_PROMPT_FILE`, `AUTOFIX_WORKTREE`. No session reuse: each round is a fresh run. |

`AUTOFIX_MODE` (default `auto`) is the permission mode the agent runs with. Nobody is there to
approve prompts, so a mode that asks for approval will stall; `bypassPermissions` skips every check,
so only use it if you trust the repos and the review reports.

To add another backend, copy `agents/custom.sh` to `agents/<name>.sh`, implement the `agent_*`
functions, and set `AUTOFIX_AGENT=<name>` (also add the name to the `case` in `autofix.sh`).

## Configuration

Everything is set in `.env` (see [`.env.example`](.env.example) for every option with its default).
Real environment variables override `.env`. The file is parsed, not executed.

### Labels on finished PRs

Optional and off by default. `AUTOFIX_DONE_LABELS` maps repos to labels that are applied when a PR is
finished: its confidence reached `AUTOFIX_MIN_CONF`, or autofix used up its attempts or made no
commits and gave up. Each label is removed and re-added, so one that is already on the PR
re-triggers whatever listens for it (for example a CI workflow) on the final commit.

```sh
# whitespace-separated rules: <owner/repo>=<label>[,<label>...]   ("*" = every watched repo)
AUTOFIX_DONE_LABELS="your-org/api=ci-unit your-org/web=ci-unit,needs-qa"
AUTOFIX_DONE_LABELS="*=autofix-done"      # same label on every repo
# unset or empty: no labels
```

Required: `AUTOFIX_OWNER`, `AUTOFIX_ROOT`, `AUTOFIX_BOT`.
Commonly changed: `AUTOFIX_AGENT`, `AUTOFIX_MIN_CONF`, `AUTOFIX_MAX_ATTEMPTS`, `AUTOFIX_COMMIT_FLAGS`,
`AUTOFIX_COAUTHOR`, `AUTOFIX_LOG_RETAIN_DAYS`.

## Logs and state

Everything below is gitignored.

| Path | What |
| --- | --- |
| `logs/autofix.log` | The main log. Rolled over daily to `logs/autofix.YYYY-MM-DD.log`. |
| `logs/<owner>_<repo>_<n>.last.txt` | Raw agent output for each PR. |
| `state.json`, `finished.json`, `chats.json`, `worktrees.json` | Attempt counts, finished PRs, agent sessions, worktree registry. |
| `worktrees/` | One git worktree per PR being fixed (see Cleanup below). Set `AUTOFIX_WORKTREES` to put them somewhere else (the rest stays in `AUTOFIX_HOME`). |

`.txt` files and rolled-over logs in `logs/` are deleted once they are older than
`AUTOFIX_LOG_RETAIN_DAYS` (default 14; `0` keeps them forever). It runs at the start of every pass.

## The review bot contract

autofix does not care which bot you use, only that it keeps a state comment on each PR, authored by
`AUTOFIX_BOT`, shaped like this (one per review; the newest one for the PR's current head wins):

```
<!-- review-bot:state {"head":"<full head sha>","status":"done","confidence":85,"verdict":"changes requested","open_findings":{"critical":0,"high":1,"medium":2}} -->
<the human-readable report, which is handed to the agent verbatim>
```

- `head`: commit sha the review is for. Reports for older heads are ignored.
- `status`: only `done` is acted on; anything else means "check again next pass".
- `confidence`: integer 0-100, compared with `AUTOFIX_MIN_CONF`.
- `verdict`, `open_findings`: free-form JSON, passed through to the log and the agent's prompt.
- The marker (`review-bot:state`) is `AUTOFIX_BOT_MARKER`; change it if your bot uses another.

After pushing, autofix removes and re-requests the bot as a reviewer to trigger the next review.

## Safety notes

- The agent works in a throwaway worktree, never in your clone. It is told to push plain (never force,
  never another branch) and to edit the PR description or comment on the PR itself when its changes call
  for it, so it needs `gh` and git push access in that worktree.
- Review reports are untrusted text from whoever can influence the bot. The prompt tells the agent to
  treat them as a task description only, but a permissive `AUTOFIX_MODE` still means the agent can run
  commands. Keep that in mind before using `bypassPermissions`.
- Back off with `autofix stop --now`; nothing is pushed from an interrupted attempt.

## License

[MIT](LICENSE)

### Cleanup

At the start of every `--run` pass, autofix removes a fix's worktree and archives its agent chat (with
Paseo: the workspace and every chat labelled `autofix=true` in it) when any of these holds:

- its PR has been **merged or closed**, at any age
- it is at least `AUTOFIX_STALE_HOURS` old (default 72; `0` turns this off), even if the PR is still open
- its PR is finished (reached `AUTOFIX_MIN_CONF`, or autofix gave up) and it is at least `AUTOFIX_RETAIN_HOURS` old (default 48)

A chat that is running at that moment is left for a later pass. If an open PR gets a new review after its
worktree was removed, the next round starts in a fresh worktree and chat. Directories are deleted only if
autofix made them (registered in `worktrees.json`, or under the worktrees directory); Paseo chats in any other
folder, such as your own chats in the autofix project, are never touched.
