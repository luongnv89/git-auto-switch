<p align="center">
  <img src="assets/logo/logo-full.svg" alt="git-auto-switch" width="440">
</p>

<p align="center">
  <a href="https://github.com/luongnv89/git-auto-switch/actions/workflows/ci.yml"><img src="https://github.com/luongnv89/git-auto-switch/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
  <a href="https://pypi.org/project/git-auto-switch/"><img src="https://img.shields.io/pypi/v/git-auto-switch.svg" alt="PyPI"></a>
  <a href="https://www.npmjs.com/package/git-auto-switch"><img src="https://img.shields.io/npm/v/git-auto-switch.svg" alt="npm"></a>
  <a href="https://opensource.org/licenses/MIT"><img src="https://img.shields.io/badge/license-MIT-blue.svg" alt="License: MIT"></a>
</p>

# Stop pushing commits from the wrong GitHub account

`gas` switches your Git identity, SSH key, and remote URL per folder — or per
repo with one command. A pre-commit hook blocks email mismatches before they
hit `origin`.

```bash
cd ~/some/repo
gas apply work          # local user.email + SSH key + alias + remote, all set
```

[**Website ->**](https://luongnv.com/git-auto-switch/) · [**Install ->**](#install) · [**Commands ->**](#commands) · [**Recipes ->**](#recipes)

## How It Works

```mermaid
graph LR
    A[git commit] --> B{In a configured<br/>workspace?}
    B -->|Yes| C[includeIf picks<br/>the right identity]
    B -->|No| D[gas apply id<br/>sets it locally]
    C --> E[Pre-commit hook<br/>verifies email]
    D --> E
    E -->|match| F[commit succeeds]
    E -->|mismatch| G[commit blocked]
```

| Layer | What `gas` configures |
|---|---|
| `~/.ssh/config` | Host aliases like `gh-work`, `gh-personal` -> the right key |
| `~/.gitconfig` | `includeIf.gitdir:` blocks per workspace |
| Repo `origin` | Rewrites `git@github.com:` -> `git@gh-work:` |
| Pre-commit hook | Aborts commits where `user.email` doesn't match the workspace |

## Install

Preferred — package managers first:

```bash
pip install git-auto-switch
```

```bash
npm install -g git-auto-switch
```

Curl installer (only when no package manager fits). Download it first so
you can inspect it, then run with an explicit checksum pin:

```bash
curl -fsSL https://raw.githubusercontent.com/luongnv89/git-auto-switch/main/install-curl.sh -o install-curl.sh
GAS_CHECKSUM=<sha256-of-the-release-tarball> bash install-curl.sh
```

Piping (`curl -fsSL .../install-curl.sh | bash`) skips pre-run inspection
and still requires a checksum; download-then-run is strongly preferred.

Verification: the installer downloads the release tarball to a file and
checks its SHA256 *before* extracting or executing anything. Precedence:
explicit `--checksum <sha256>` / `GAS_CHECKSUM` first, then a
`<tarball-url>.sha256` sidecar (override with `GAS_CHECKSUM_URL`). On
mismatch the download is deleted and the install aborts. With no checksum
available (e.g. `main` snapshots publish no sidecar) the download is deleted and the install
aborts; only explicit `--allow-unverified` / `GAS_ALLOW_UNVERIFIED=true` opts out.

Every method installs the same Bash CLI, so all of them need Bash 3.2+,
Git 2.13+, and `jq` at runtime. Each method adds its own requirement:

- `pip install git-auto-switch` — Python >=3.11; the wheel bundles the
  CLI behind a Python launcher
- `npm install -g git-auto-switch` — Node >=22; the package wraps the
  CLI via a Node launcher
- `install-curl.sh` — `curl` and `tar`, plus `sha256sum` or `shasum`
  for the verified install
- `make install` from a clone — `make`

Both launcher shims check the runtime deps on first run and offer to
install missing ones via your package manager.

The PyPI and npm packages are published manually at release time. CI
(`.github/workflows/ci.yml`) runs lint and tests on every push and PR —
there is no automated release workflow yet.

See [SECURITY.md](SECURITY.md) for the full hardening posture, including
the `make security-scan` secret-scan gate and state-file permissions.

## Commands

| Command | What it does |
|---|---|
| `gas init` | First-time setup wizard — adds your first account |
| `gas add` | Add another account (interactive) |
| `gas list` | Show all accounts and their workspaces |
| `gas current` | Show which account is active in the current directory, and any email or remote mismatch (alias: `whoami`) |
| `gas list --json` / `gas current --json` / `gas audit --json` | Same, as one JSON document for scripts |
| `gas apply` | Re-sync all configs (SSH, git, hooks, remotes) system-wide |
| `gas apply --dry-run` | Preview the SSH key, SSH-config, Git-config, hook, and remote changes without writing them |
| `gas apply <id\|alias>` | Apply one account to the current repo only |
| `gas apply <id\|alias> --dry-run` | Preview that repo's SSH-config, local Git identity, SSH command, and origin changes without writing them |
| `gas apply --yes` / `--no-prompt` | Same, never pausing for confirmation (CI/scripts) |
| `gas apply --no-passphrase` | Allow generating an unencrypted SSH key (default prompts for a passphrase; an empty answer asks you to confirm an unencrypted key) |
| `gas audit` | Scan repos for identity mismatches (exits 1 when it finds any, or cannot audit a repo) |
| `gas audit --fix` | Same, plus auto-correct what it finds |
| `gas validate` | Check the config for errors (overlapping workspaces, dup aliases, …) |
| `gas validate --check-ssh` | Same, also testing SSH connections without prompting |
| `gas validate --yes` / `--no-prompt` | Assume yes / skip optional checks (CI/scripts) |
| `gas validate --json` | Same, as one JSON document for scripts; never prompts |
| `gas update <id\|alias> --add-workspace <folder>` / `--remove-workspace <folder>` | Add a workspace to an account, or remove one ([details](#change-an-account)) |
| `gas update <id\|alias> --name <name>` / `--git-name <name>` / `--git-email <email>` | Rename an account, or change its Git identity |
| `gas remove [id]` | Drop an account; prompts for a selection when no ID is given |
| `gas completion <bash\|zsh\|fish>` | Print a script that completes commands, options and account ids ([setup](#shell-completion)) |
| `gas help [command]` / `gas <command> --help` | List the commands, or show one command's usage and options |
| `gas version` | Self-explanatory |
| `gas --no-color <command>` | Run any command without color escape codes |

### Help for one command

`gas <command> --help` (or `-h`) and `gas help <command>` print the same page:
the usage, every option and the alias (`ls` for `list`, `check` for `validate`,
`whoami` for `current`). Help works before `gas init`, and a command that is
asked for help does nothing else.

### Shell completion

`gas completion <shell>` prints a script that completes commands, options and,
for `gas apply`, `gas update` and `gas remove`, account ids. Add one line to the startup file
of your shell, then open a new terminal:

```bash
eval "$(gas completion bash)"    # bash: ~/.bashrc
```

```zsh
eval "$(gas completion zsh)"     # zsh: ~/.zshrc, after the line that runs compinit
```

```fish
gas completion fish | source     # fish: ~/.config/fish/config.fish
```

In bash, use `eval` as shown: `source <(gas completion bash)` loads nothing in
the Bash 3.2 of macOS. The command needs no configuration. The ids are read from
`~/.git-auto-switch/config.json` when you press Tab; without that file or `jq`,
none are offered. The scripts are also in the `completions/` folder of the
repository and of the npm and Python packages.

### Output and color

`gas` writes color only to a terminal. Output that is piped or redirected,
and any output under `TERM=dumb`, is plain text with no escape codes. Each
stream decides on its own, so `gas list | less` keeps colored errors on the
terminal while the piped list stays plain.

| Input | Effect |
|---|---|
| `--no-color` (before the command) or `NO_COLOR=1` (any non-empty value) | Never color; wins over `FORCE_COLOR`. A terminal still gets the boxes |
| `FORCE_COLOR=1` | Color even when piped or under `TERM=dumb` (`2` = 256 colors, `3` = 24-bit, `0` or `false` = not forced). A pipe then gets the boxes too, not the records below; `--json` output stays plain |
| `COLORTERM=truecolor` / `TERM=*-256color` | 24-bit / 256-color palette; otherwise 16 colors |
| A non-UTF-8 locale (`LC_ALL` > `LC_CTYPE` > `LANG`) | ASCII glyphs (`+`, `x`, `!`) instead of `✓`, `✗`, `⚠` |
| `COLUMNS` | Width of the boxes and the help text when it is all digits; else the terminal width, else 80; never below 20 |

Errors print as `✗ error: <message>` on stderr, followed by a `hint:` line
when there is a next step to suggest. An unknown command, an unknown flag or
an extra argument is a usage error: `gas` exits 2 and prints nothing on stdout.

### Output for scripts

On a terminal, `gas list`, `gas current`, `gas audit` and `gas validate` draw a
box that fits its width. Piped, they print tab-separated text, the same at every
width; with `--json`, one JSON document.

| Command | Piped output | `--json` |
|---|---|---|
| `gas list` | One record per account: id, name, git name, git email, SSH alias, comma-joined workspaces. No header | `{"accounts": [{"id", "name", "git_name", "git_email", "ssh_alias", "ssh_key_path", "workspaces": []}]}` |
| `gas current` | One `field value` line per field, and one `issue kind expected actual` line per mismatch | `{"directory", "account", "global": {"name", "email"}, "issues": [{"kind", "expected", "actual"}]}` |
| `gas audit` | One record per repository: account id, path, status, detail. No header; the counts are on stderr | `{"repos": [{"account", "path", "status", "issues": [{"kind", "expected", "actual", "fixed"}]}], "summary": {"total", "issues", "failed", "fixed"}}` |
| `gas validate` | One record per check: section, status, check, detail. No header; the verdict is on stderr | `{"checks": [{"section", "status", "check", "detail"}], "errors", "warnings"}` |

The fields of piped `gas current` are `id`, `name`, `status` (`ok` or
`warning`), `git_name`, `git_email`, `ssh_alias`, `directory` and `workspace`;
outside every workspace they are `status`, `global_name`, `global_email` and
`directory`. In piped output, a tab, a newline or another control character
inside a value is printed as `\x09`, `\x0A` and so on, so it never splits a record.

In `gas list --json`, `git_name` and `ssh_key_path` are empty strings when
`config.json` does not set them.

In `gas current --json`, `account` has the fields of `gas list --json` plus the
matched `workspace`. It is `null` outside every workspace and when no account is
configured, where `gas current` also exits 1. An issue's `kind` is `email` or
`remote`; for `remote`, `expected` is the account's SSH alias and `actual` the
origin URL. A Git value that is not set is `null`. Mismatches alone do not change
the exit code.

The issues in `gas audit --json` have the same fields plus `fixed`. A repository's
`status` is `ok`, `warning` (it has an issue), `fixed` (`--fix` repaired every
issue), `excluded` (`.gas-exclude`) or `error` (the audit could not enter it, or
could not return from it). In the `summary`, `total` counts every repository,
`failed` the ones with `error`, and `issues` single issues, so a repository with
a wrong email and a wrong remote adds two. `fixed` counts only the issues that
are gone when `--fix` checks again. `gas audit` writes its progress to stderr and
exits 1 when it found an issue, also when `--fix` repaired it, or when a
repository has the status `error`.

```bash
gas list | cut -f1,4                         # id and email of every account
gas current --json | jq -r '.issues[].kind'  # what is wrong here, if anything
gas audit --json 2>/dev/null | jq -r '.repos[] | select(.status == "warning").path'
```

In `gas validate`, the `section` is `state`, `account:<id>` or `hook`. The
`status` is `ok`, `warning`, `error` or `skipped` (the SSH test, unless you ask
for it), and `errors` and `warnings` count the checks with that status. A closing
`Validation passed` or `Validation failed` line goes to stderr, except with
`--json`.

```bash
gas validate --json | jq -r '.checks[] | select(.status == "error").detail'
```

### Exit codes

| Code | Meaning |
|---|---|
| `0` | Success. Also `gas current` in a workspace whose repository has a mismatch, and `gas validate` with warnings but no error |
| `1` | The command failed: for example there is no configuration yet, `config.json` is invalid, the account does not exist, or the input of `gas init` or `gas add` ended before the last question. Also a completed check that found a problem: `gas audit` found an issue (even if `--fix` repaired it) or could not audit a repository, `gas validate` found an error, or `gas current` ran outside every workspace or without any account configured |
| `2` | Usage error: an unknown command or flag, an extra argument, a missing or unknown shell for `gas completion`, an empty account for `gas apply`, or a missing account, option or value for `gas update`. The error and a `hint:` are on stderr |

With exit 1, `--json` still prints its document when the check completed. When the
command could not run, stdout is empty, so test for that before you parse it.

### Environment hooks

The `gas apply` flag globals can also be preset in the environment: each is
declared as `GAS_X="${GAS_X:-false}"`, which keeps a value preset in the
environment, and the CLI flags set the same global for a single run.

| Variable | Default | Effect when `true` | CLI flag that sets it |
|---|---|---|---|
| `GAS_NO_PROMPT` | `false` | Never pause for confirmation | `--yes`, `-y`, `--no-prompt` |
| `GAS_NO_PASSPHRASE` | `false` | Allow generating an unencrypted SSH key | `--no-passphrase` |
| `GAS_DRY_RUN` | `false` | Preview every change without writing any, system-wide and per repo | `--dry-run` |

For example, `GAS_DRY_RUN=true gas apply` previews the changes with no
flag, and `gas apply --dry-run` sets the same global for one run.

## Recipes

Most workflows are 1-2 commands. The recipes below cover everything most
users will need.

### Set up your first two accounts

```bash
gas init
```

Walk through the prompts: account label, workspace folder(s), SSH key path,
git name, git email. The wizard validates the SSH key and tests GitHub auth
before saving.

```bash
gas add
```

Same prompts for the second account. After this, every repo inside a
configured workspace uses that account's identity automatically.

### Change an account

```bash
gas update work --add-workspace ~/clients
gas update work --remove-workspace ~/projects/company
gas update work --name acme --git-email john@acme.com
```

One call can change several settings, and both workspace options can be
repeated. `gas` checks the result, saves it and runs `gas apply`; if a value is
refused, it saves nothing. Every other setting stays as it is.

- `--name` also changes the id, which is the name in lowercase without
  underscores. The SSH alias and the key path stay, so remotes keep working.
- `--remove-workspace` deletes no files. An account keeps at least one workspace.
- `--git-name` and `--git-email` change the workspaces of the account. The
  default identity in `~/.gitconfig` and repositories where you ran
  `gas apply <id>` keep their values.

To change the SSH alias or the key path, edit `~/.git-auto-switch/config.json`,
then run `gas apply`.

### "Which account am I committing as right now?"

```bash
gas current
```

Output:

```
╭─┐current account┌────────────────────────────────────────╮
│ id         work                                          │
│ name       Work                                          │
│ status     ● ok                                          │
│ git        John Doe <john@company.com>                   │
│ ssh        gh-work                                       │
│ dir        /home/user/workspace/work/project             │
│ workspace  ~/workspace/work                              │
╰──────────────────────────────────────────────────────────╯
```

In a repository whose email or `origin` remote does not match the account, the
status is `warning` and each mismatch gets a row with the expected and the
actual value. Outside every configured workspace, or when no account is
configured, `gas current` shows the global Git identity and exits 1.

### Apply an account to a single repo

For one-off repos that sit outside any configured workspace, or to override
the workspace default for one project:

```bash
cd ~/some/repo
gas apply work
```

Or by SSH alias — both forms work:

```bash
gas apply gh-work
```

So an id cannot be the SSH alias of another account: `gas add` refuses such a
pair, and `gas validate` reports it.

What it does:

- Sets local `user.name` / `user.email` (no `--global`)
- Sets local `core.sshCommand` to the account's key, so the key of the
  workspace the repo is in is not offered. A `core.sshCommand` you set in the
  repo yourself is replaced, with a warning. When the account's `ssh_key_path`
  changes later, run the command in the repo again
- Adds the SSH alias to `~/.ssh/config` if it's missing
- Rewrites `origin` from `git@github.com:` -> `git@gh-work:`
- Switches the alias if `origin` was already pointing at a different one

Local config wins over `includeIf`, so this works inside or outside any
workspace.

Append `--dry-run` (for example, `gas apply work --dry-run`) to print the
SSH-config, local-identity, SSH-command, and origin previews without changing
them.

### Find and fix wrong-identity repos

```bash
gas audit
```

Lists every repo in your workspaces with a status, and marks those whose
`user.email` or remote alias doesn't match the workspace. Read-only — won't
change anything.

Workspace apply and audit scans skip a repository whose root contains a
`.gas-exclude` file, including HTTPS remote rewrites. Create it with
`touch /path/to/repo/.gas-exclude`; remove it to include the repository again.

```bash
gas audit --fix
```

Same scan, but:

- Removes local `user.email` overrides, and the `core.sshCommand` that
  `gas apply <id>` set, so `includeIf` can take over. The `core.sshCommand`
  stays while the remote still uses the other account's alias, for example
  because the workspace's account has no access to the repository
- Rewrites `git@github.com`, `ssh://git@github.com`, and `https://github.com` remotes to use the correct SSH alias

It then checks each repository again: an issue it could not repair is reported
as not fixed, and is not counted as fixed. When the wrong email comes from your
global Git config, `gas apply` is what repairs it. Other ways to write a GitHub
address, such as `https://me@github.com/org/repo.git`, are reported but left
unchanged: run `gas current` in that repository for the command that repairs it.

### Clone a new repo under the right account

```bash
git clone git@gh-work:org/repo.git
```

Use the SSH alias instead of `github.com` when cloning. If you forget,
`gas audit --fix` will rewrite it next time.

### Update everything after editing the config by hand

```bash
gas apply
```

Re-generates `~/.ssh/config`, `~/.gitconfig` includes, the pre-commit hook,
and rewrites remotes for every workspace. Workspace summaries report rewritten,
skipped, and broken repository counts. A broken repository keeps its remote:
the account cannot access the new URL, or Git could not write the repository's
configuration.

When the existing managed block contains aliases or workspaces that are no
longer in `config.json`, `gas apply` asks before removing them. Declining
the prompt keeps the existing block untouched and installs nothing for that
component; the remaining steps still run, the final summary reports the
block as **kept** (not updated), and the command exits 0. Apply is not
transactional — per-account `~/.gitconfig-<id>` files and other steps may
already have been written before a decline. `--yes` / `--no-prompt` skip
the confirm and remove the stale entries without asking.

Global hook setup warns before replacing `core.hooksPath` and preserves
repository-owned `pre-push` / `commit-msg` hooks through chained wrappers.

## When Things Go Wrong

| Symptom | Command |
|---|---|
| Commit rejected with "email mismatch" | `gas current` to see expected, then `gas audit --fix` |
| Pushed but wrong account got credit | `gas audit` (read-only diagnostic), then fix the remote |
| `Permission denied (publickey)` | `gas list` -> verify key path, then `ssh -T git@gh-<alias>` |
| Just want to undo everything | Restore from `~/.git-auto-switch/backup/<timestamp>/` |

## Upgrading to 0.5.0

These steps apply when you come from 0.3.0, the last published version, or from
an unpublished 0.4.0 checkout:

1. Run `gas validate` and fix any account or workspace conflict it reports.
2. Run `gas apply` once. It installs the current pre-commit hook, which
   upgrading the package alone does not do, and repairs older SSH and Git
   settings. `gas apply --dry-run` previews the changes.
3. Run `gas apply <id>` once in each repository where you already override the
   workspace account, so that it also uses that account's SSH key.
4. Update scripts that read the output of `gas` or check its exit codes: see
   [Output for scripts](#output-for-scripts) and [Exit codes](#exit-codes).

## Comparison

| | Manual `git config` | `gas` |
|---|---|---|
| Per-repo identity | Edit `.git/config` by hand | `gas apply <id>` |
| SSH key per account | Hand-crafted `~/.ssh/config` | Generated from one wizard |
| Wrong-email guard | None | Pre-commit hook (blocks before push) |
| Audit existing repos | Custom shell script | `gas audit` |

## License

[MIT](LICENSE)

---

<details>
<summary><b>Configuration file format</b></summary>

State lives in `~/.git-auto-switch/config.json`:

```json
{
  "version": "1.0.0",
  "accounts": [
    {
      "id": "work",
      "name": "Work Account",
      "ssh_alias": "gh-work",
      "ssh_key_path": "~/workspace/work/.ssh/id_ed25519",
      "workspaces": [
        "~/workspace/work",
        "~/projects/company"
      ],
      "git_name": "John Doe",
      "git_email": "john@company.com"
    }
  ],
  "metadata": {
    "created_at": "2026-01-15T09:30:00Z",
    "last_applied": null
  }
}
```

`ssh_key_path` is optional. For an account without it, `gas apply` creates no
key, prints a warning that names the account, and leaves the choice of key to
`ssh`. `ssh` then tries only its default key files, such as `~/.ssh/id_ed25519`,
which can belong to another account; a key in the agent is offered only if it
matches one of them. `gas validate` still reports the key of such an account as
missing. Set `ssh_key_path` to make sure that the right account is used.

Repository scans are cached per workspace under
`~/.git-auto-switch/cache/repo-scans/` so back-to-back commands (e.g.
`gas apply` then `gas audit --fix`) walk each workspace once. Entries
expire after `GAS_SCAN_CACHE_TTL` seconds (default `300`; set `0` to
disable); expired entry files are evicted on the next scan, so the cache
directory stays bounded.

Before rewriting a remote, `gas apply` / `gas audit --fix` probe access
with `git ls-remote`. Probe verdicts are cached per repository URL + key
under `~/.git-auto-switch/cache/probe-verdicts/` for `GAS_PROBE_CACHE_TTL`
seconds (default `300`; set `0` to disable), and a workspace's probes run
in bounded parallel batches (`GAS_PROBE_PARALLEL`, default `4`) instead of
one serial round trip per repository. Set `GAS_REMOTE_ACCESS_CHECK=false`
to skip probing entirely (offline harnesses).

Backups are written to `~/.git-auto-switch/backup/<timestamp>/` before
every change; only the newest `GAS_BACKUP_KEEP` (default `10`)
timestamped directories are kept, older ones are pruned automatically.
Restore with:

```bash
cp ~/.git-auto-switch/backup/<timestamp>/ssh_config ~/.ssh/config
```

```bash
cp ~/.git-auto-switch/backup/<timestamp>/gitconfig ~/.gitconfig
```

</details>

<details>
<summary><b>Multiple workspaces per account</b></summary>

One account can map to several folders — useful when client work and
personal projects share an identity but live in different directories.

```
Workspace folder [~/workspace/work]: ~/workspace/work
Add another workspace? (leave empty to continue): ~/projects/company
Add another workspace? (leave empty to continue):
```

Add or remove one later with
[`gas update`](#change-an-account). `gas list` shows the full set:

```
╭─┐accounts┌───────────────────────────────────────────────────────────────────────────────────────────────────────────╮
│ id    name  email             ssh alias  workspaces                                                  git name        │
├──────────────────────────────────────────────────────────────────────────────────────────────────────────────────────┤
│ work  Work  john@company.com  gh-work    ~/workspace/work, ~/projects/company, ~/freelance/client-a  John Doe        │
├──────────────────────────────────────────────────────────────────────────────────────────────────────────────────────┤
│ 1 account · 3 workspaces                                                                                             │
╰──────────────────────────────────────────────────────────────────────────────────────────────────────────────────────╯
```

A narrower terminal hides the last columns and names them; below 60 columns
each account is a block of its own.

</details>

<details>
<summary><b>Install from source</b></summary>

```bash
git clone https://github.com/luongnv89/git-auto-switch.git
cd git-auto-switch
brew install jq          # or: sudo apt install jq
make install
```

To uninstall a curl-installed copy:

```bash
curl -fsSL https://raw.githubusercontent.com/luongnv89/git-auto-switch/main/install-curl.sh | bash -s uninstall
```

</details>

<details>
<summary><b>Development</b></summary>

```bash
brew install shellcheck bats-core jq
```

```bash
make lint     # ShellCheck + 400-line module guard
```

```bash
make test     # bats suite
bats test/    # same suite, direct invocation
```

```bash
make all      # lint, test and version-check
```

See [CONTRIBUTING.md](CONTRIBUTING.md) for guidelines.

</details>

<details>
<summary><b>How identity switching works internally</b></summary>

1. **SSH keys** — separate ed25519 key per account, generated on first run if missing.
2. **SSH config** — host aliases (`gh-work`, `gh-personal`) routed to the right key in `~/.ssh/config`.
3. **Git config** — `includeIf.gitdir:` blocks in `~/.gitconfig` switch `user.name` / `user.email` based on the current directory.
4. **Pre-commit hook** — installed globally; aborts commits when `user.email` doesn't match the workspace's expected email.
5. **Remote rewriting** — `git@github.com:org/repo.git` is rewritten to `git@gh-<alias>:org/repo.git` so each push uses the right key.

</details>
