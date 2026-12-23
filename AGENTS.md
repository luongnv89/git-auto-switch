# AGENTS.md

## Project

`gas` (git-auto-switch) routes Git identity, SSH key, and `origin` URL by
workspace folder, with a per-repo override (`gas apply <id|alias>`) and a
pre-commit hook that blocks email mismatches. Invariant: local repo config
must never commit as the wrong account; the hook is the last guard.

Agent instructions: this file is the cross-agent source of truth;
`CLAUDE.md` is a thin `@AGENTS.md` wrapper.

## Commands

- Hooks, once per clone: `pre-commit install && pre-commit install --hook-type pre-push`
- Lint: `make lint` (ShellCheck on `git-auto-switch`, `install-curl.sh`, `completions/gas.bash`, `lib/**/*.sh`, `scripts/*.sh`; `scripts/check-module-lines.sh` enforces the 400-line ceiling across `lib/**/*.sh`)
- Test one file: `bats test/<command>.bats`
- Test all: `bash scripts/run-bats.sh` (about 2 min, files in parallel); `make test` runs the same suite serially
- Python launcher tests: `pre-commit run pytest --all-files` (pytest is not installed system-wide)
- Environment: toolchain pins, env vars, and install/run notes in `AGENT_ENVIRONMENT.md`; verify the toolchain with `make check-deps`. No required env vars beyond `HOME`
- CLI end to end: `bash scripts/e2e_test.sh` (runs `gas` against a temporary `HOME`)
- Versions: `make version-check`; on a release bump run `scripts/check-version.sh --sync`, never edit the copies of `VERSION` by hand

## Constraints

- Never: `--no-verify` on commit or push (CI re-runs both hook stages), commit secrets, push to `main`
- Never run `gas init`, `gas apply`, `gas add` or `make install` with your real `HOME`: they rewrite `~/.ssh/config`, `~/.gitconfig` and the global `core.hooksPath`. Use `scripts/e2e_test.sh` or a bats test
- `set -euo pipefail` lives only in scripts that run as a process (`git-auto-switch`, `lib/bootstrap.sh`, `scripts/*.sh`) and in the hook `lib/generators/hooks.sh` emits; other modules under `lib/` never call `set`, and use `return` for errors (`exit` only for fatal top-level paths). `install-curl.sh` handles errors per command, with no global `set -e`
- Keep Bash 3.2 compatible (macOS system bash): no `declare -A`, `mapfile` or `${var,,}`; guard empty arrays under `set -u` (`lib/bootstrap_detect.sh` shows the `:-` form). CI runs Linux only, so check shell changes on a Mac (`CONTRIBUTING.md`, "macOS check") or say in the PR that nobody did
- Ask first: a new runtime dependency (the packages declare none), renaming a `gas` subcommand or flag (see `README.md`)

## Done when

- `make all` passes (lint, bats, version check)
- `pre-commit run --all-files --hook-stage pre-push` passes (bats, end to end, `npm pack`)
- New or changed `gas <command>` behavior has a matching `test/<command>.bats`. Bats does not enable `set -u` for sourced functions, so test unset-argument paths through `bash "$PROJECT_ROOT/git-auto-switch"`
- A CLI change was checked with `.agents/skills/verify/SKILL.md`

## Conventions

- Test setup comes from `test/test_helper.bash` (a temporary `HOME` per test); copy the closest existing `test/*.bats`
- Repository scans are cached for 300 s; a test that creates repositories between commands sets `GAS_SCAN_CACHE_TTL=0`. Scan-cache files older than the TTL are evicted on the next scan, and `~/.git-auto-switch/backup/` keeps only the newest `GAS_BACKUP_KEEP` (default 10) timestamped dirs — retention stays bounded (issues #119, #125)

## Read when needed

- User-facing commands and flags: `README.md`
- Contributor setup and toolchain: `CONTRIBUTING.md`
- Agent environment note (Pre.1: toolchain, env vars, recorded build/test commands): `AGENT_ENVIRONMENT.md`
- Coverage baseline: `COVERAGE.md`

## Token Efficiency
- Never re-read files you just wrote or edited. You know the contents.
- Never re-run commands to "verify" unless the outcome was uncertain.
- Don't echo back large blocks of code or file contents unless asked.
- Batch related edits into single operations. Don't make 5 edits when 1 handles it.
- Skip confirmations like "I'll continue..." Just do it.
- If a task needs 1 tool call, don't use 3. Plan before acting.
- Do not summarize what you just did unless the result is ambiguous or you need additional input.
