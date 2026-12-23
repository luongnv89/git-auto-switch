# Contributing to git-auto-switch

Thank you for your interest in contributing!

## Development Setup

1. Clone the repository:
   ```bash
   git clone https://github.com/luongnv89/git-auto-switch.git
   cd git-auto-switch
   ```

2. Install the toolchain (bash, git, jq, shellcheck, bats, python3, node):
   ```bash
   # macOS
   brew install bash git jq shellcheck bats-core python3 node

   # Ubuntu/Debian
   sudo apt-get install bash git jq shellcheck bats python3 nodejs
   ```

    Minimum versions: Bash 3.2+, Git 2.13+, bats-core 1.14.0 (pinned, see
     below), Node >=22, Python >=3.11.
   Check yours with:
   ```bash
   bash --version && git --version && jq --version
   shellcheck --version && bats --version
   python3 --version && node --version
   ```

3. Verify your setup:
    ```bash
    make check-deps
    ```

4. Install the Git hooks (`brew install pre-commit` or `pip install pre-commit`):
    ```bash
    pre-commit install
    pre-commit install --hook-type pre-push
    ```

    Commits run lint, secret and version checks on the changed files. Pushes
    run the bats suite (`scripts/run-bats.sh`) and the CLI end-to-end tests
    (`scripts/e2e_test.sh`), in a few minutes. CI re-runs both stages, so
    `--no-verify` only delays a failure. `pre-commit install` refuses while a
    global `core.hooksPath` is set, which `gas apply` does.

## macOS check (local)

CI runs the suite on Linux only. macOS, and the Bash 3.2 it ships, are checked
on a Mac. Run both commands there before merging a change to shell code:

```bash
PATH="/bin:$PATH" bash scripts/run-bats.sh
PATH="/bin:$PATH" bash scripts/e2e_test.sh
```

The `PATH` prefix selects the system Bash 3.2. Without it a Homebrew bash runs
the suite and hides Bash 3.2 failures. No Mac? Say so in the PR, so that
someone with one can run the check.

## Fresh checkout → working suite (recorded)

From a clean checkout, this single sequence ends with `bats test/`
executing (F-TEST-004):

```bash
git clone https://github.com/luongnv89/git-auto-switch.git
cd git-auto-switch
make check-deps && bats test/
```

Toolchain pin: **bats-core v1.14.0** everywhere — local install, CI, and
the `bats/bats:1.14.0` image used by `make test-docker` below. Install the
pin exactly with:

```bash
git clone --branch v1.14.0 --depth 1 https://github.com/bats-core/bats-core.git /tmp/bats-core
sudo /tmp/bats-core/install.sh /usr/local
# ...or user-local (ensure ~/.local/bin is on your PATH):
/tmp/bats-core/install.sh ~/.local
```

No bats and can't install? Run the same suite containerized — only
Docker is needed (git, jq, an ssh client, curl, python3, and GNU tar are
added inside the container for you):

```bash
make test-docker
```

## Environment Variables

No required env vars beyond `HOME`.

- Runtime state lives under `~/.git-auto-switch/` (config + backups).
- `make install` targets `~/.local/bin`, so ensure `~/.local/bin` is on
  your `PATH`. No API keys, tokens, or service URLs are needed for
  build/test.

## Build and Test (recorded commands)

 ```bash
 make lint     # ShellCheck + 400-line module guard across lib/**/*.sh
 bats test/    # bats suite
 make test     # same suite via Make (wraps `bats test/`)
 make version-check  # all shipped version copies must match VERSION
 make all      # all three: lint + test + version-check
 ```

 ## Security Scan

 ```bash
 make security-scan   # gitleaks over full git history (fails closed)
 make security-setup  # alias for the same gate
 ```

 CI runs the same scan in the `security` job on every push and PR, using
 a pinned, checksum-verified gitleaks binary; `pre-commit install` adds
 the matching local hook. See `SECURITY.md` for the full posture.

 ## Running Tests

 ```bash
 # Run all tests
 make test

 # Direct equivalent (recorded):
 bats test/

 # Run specific test file
 bats test/apply.bats

 # Run with verbose output
 bats --verbose-run test/
 ```

 ## Running Linter

 ```bash
 make lint
 ```

 ## Code Style

 - Use 2-space indentation
 - Quote variables: `"$var"` not `$var`
 - Use `[[ ]]` for conditionals (bash-specific)
 - Use `read -r` to avoid backslash escaping issues
 - Add comments for non-obvious logic
 - Follow existing patterns in the codebase
 - Keep scripts ShellCheck-clean (`make lint` must pass, see `.shellcheckrc`)

 ## Repo Etiquette

 - Bash style: 2-space indent, quoted vars, `[[ ]]`, `read -r`
   (enforced via `make lint` / ShellCheck).
 - bats per command: every `gas <command>` has a matching
   `test/<command>.bats` file; add/update the bats file with the command.
 - Version single-source: `VERSION` is canonical; `package.json`,
   `package-lock.json`, `pyproject.toml` (`project.version`),
   `git_auto_switch/__init__.py` (`__version__`), `GAS_VERSION` in
   `lib/core/constants.sh`, and the release link in
   `landing-page/index.html` are derived copies. `make version-check` fails
   on divergence; `scripts/check-version.sh --sync` rewrites them from
   `VERSION` on a release bump.

## Pull Request Process

1. Fork the repository
2. Create a feature branch: `git checkout -b feature/my-feature`
3. Make your changes
4. Run `make all` to ensure lint and tests pass
5. Commit with a descriptive message
6. Push and open a Pull Request
7. Write the PR body so it links its issue and carries a durable analysis
   record (`.github/PULL_REQUEST_TEMPLATE.md` provides both sections):
   - The first line links the issue: `Closes #<issue-number>`.
   - A `## Decision Record` section with the five stable labels — **Root
     cause**, **Options considered**, **Options rejected**, **Selected option**,
     **Residual risk** — so the record survives the squash merge into git
     history even when the PR was written outside the resolver flow.
   - When the linked issue is a bug, the Decision Record also carries a
     **Reproduction** line citing a runnable regression test or reproduction
     command (e.g. `bats test/<file>.bats --filter '<name>'`), so the
     bug-proof gate can run it red at the merge base and green at the PR
     head instead of reading "not reproduced".

## Branch Protection (maintainers)

`main` is protected through the GitHub branch-protection API (enabled for
#93 under the owner's standing approval; the settings themselves live in the
repository admin page and are not changed by this file). The enforced rule
set, as returned by
`gh api repos/:owner/:repo/branches/main/protection` (HTTP 200):

- **Required status checks** (`strict: true` — branches must be up to date
  with `main` before merging), with these exact check-run contexts:
  - `Full suite (ubuntu-latest)` (`.github/workflows/ci.yml`, `full-suite`
    job — runs on push **and** `pull_request`, so this context also appears
    as a check run on PR heads and the base-branch policy can let PRs merge)
  - `Secret scan (gitleaks)` (`.github/workflows/ci.yml`, `security` job)
  - `Analyze (actions)`, `Analyze (python)`,
    `Analyze (javascript-typescript)` (`.github/workflows/codeql.yml`)
- **Enforce admins**: enabled — the rules apply to administrators too.
- **Allow force pushes**: disabled. **Allow deletions**: disabled.
- No `required_pull_request_reviews` and no push `restrictions` are
  configured beyond the above.

## Reporting Issues

Please include:
- Your operating system and version
- Bash version (`bash --version`)
- Steps to reproduce the issue
- Expected vs actual behavior
