# Agent environment (Pre.1 note, epic #87)

Recorded so a later agent can install and run this repo from project files
alone. Setup details live in `CONTRIBUTING.md`; user-facing install in
`README.md`.

## Toolchain

| Tool | Version | Install |
|---|---|---|
| bash | 3.2+ (macOS system bash; scripts stay 3.2-compatible) | system |
| git | 2.13+ | system |
| node | >=22.0.0 (`package.json` `engines`) | `brew install node` / `apt-get install nodejs` |
| python | >=3.11 (pytest launcher) | `brew install python3` / `apt-get install python3` |
| bats-core | v1.14.0 pinned (`Makefile` `BATS_VERSION`; CI and `make test-docker` use the same pin) | `brew install bats-core` / `apt-get install bats`; no bats? `make test-docker` (Docker only) |
| pre-commit | 4.7.0 | `brew install pre-commit` / `pip install pre-commit` |
| shellcheck, jq | any recent | `brew install shellcheck jq` / `apt-get install shellcheck jq` |

Verify with `make check-deps` (prints the exact install hint when a tool is
missing). Hooks, once per clone:
`pre-commit install && pre-commit install --hook-type pre-push`.

## Env vars

No required env vars beyond `HOME`; no `.env` file is read (`.env` is
gitignored). Runtime state lives under `~/.git-auto-switch/`.

- `GAS_SCAN_CACHE_TTL` — optional, repository-scan cache TTL in seconds,
  default 300; `0` disables (tests that create repositories between commands
  set it to `0`)
- `GAS_CHECKSUM` — optional, sha256 of the release tarball for the verified
  `install-curl.sh` install; `GAS_CHECKSUM_URL` overrides the sidecar URL.
  Without any checksum the installer fails closed; only explicit
  `--allow-unverified` / `GAS_ALLOW_UNVERIFIED=true` opts out
- `GAS_REMOTE_ACCESS_CHECK` — optional, set to `false` to skip access probes
  in offline harnesses (default `true`)
- `GAS_PROBE_CACHE_TTL` — optional, access-probe verdict TTL in seconds,
  default 300; `0` disables the cache and non-numeric values use 300
- `GAS_PROBE_PARALLEL` — optional, access-probe batch cap, default 4;
  non-numeric values use 4 and values below 1 are raised to 1
- `GAS_BACKUP_KEEP` — optional, newest timestamped backup directories kept,
  default 10
- `GAS_NO_PROMPT`, `GAS_NO_PASSPHRASE`, `GAS_DRY_RUN` — optional `gas apply`
  flag globals, default `false`; see README.md "Environment hooks"
- `NO_COLOR`, `FORCE_COLOR` — optional, turn color off or force it; see README.md
  "Output and color"

## Recorded build/test commands

- `make lint` — ShellCheck over `git-auto-switch`, `install-curl.sh`, `completions/gas.bash`, `lib/**/*.sh`, `scripts/*.sh`, plus `scripts/check-module-lines.sh` (400-line ceiling across `lib/**/*.sh`); the `node --check` gate for the npm launcher runs in the pre-commit/CI hook stage
- `bash scripts/run-bats.sh` — full bats suite, files in parallel (about 2 min in CI)
- `make test` — same suite serially (`bats test/`); one file: `bats test/<command>.bats`
- `pre-commit run pytest --all-files` — Python launcher tests (pytest is not installed system-wide)
- `bash scripts/e2e_test.sh` — CLI end to end against a temporary `HOME`
- `make version-check` — shipped version copies match `VERSION`; `make all` = lint + test + version-check
- `make install` then `gas --help` — user-local install to `~/.local/bin` (ensure it is on `PATH`) and a CLI smoke test

Baseline (2026-12-23, f38571f): main CI green. CI runs on Linux only; macOS
is checked locally, see "macOS check" in `CONTRIBUTING.md`.
