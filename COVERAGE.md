# Coverage (M3 baseline, F-TEST-002)

One command produces the coverage number:

```
make coverage
```

It runs Python coverage via `pytest --cov` (always) and bash coverage via
`kcov` when installed (graceful skip with exit 0 otherwise, so a clean
checkout without `kcov` stays green).

## Baseline (first measurement, 2026-09-15)

- Python (`pytest --cov=git_auto_switch tests/`): **32% total**
  (`git_auto_switch/__init__.py` 100%, `git_auto_switch/cli.py` 31%,
  11 tests in `tests/test_cli.py`, all passing).
- Bash (`lib/**/*.sh`, `git-auto-switch` via `kcov`): **54.64%**
  (1255/2297 lines), measured 2026-12-18 by the CI coverage job
  (workflow_dispatch run 50254204878 on this branch, ubuntu-latest,
  kcov 43+dfsg-2 via apt; artifact `coverage-kcov`). The full
  361-test suite ran under kcov and the step's count assertion held
  (360 ok + 1 not ok = 361 result lines). Tracing note: kcov's
  PS4/BASH_SOURCE helper perturbs `set -u` children, so the step
  allowlists 3 known artifact locations as an upper bound and fails
  on anything else; the runner observed 1 of 3 (`test/apply.bats:657`),
  local bash 5.2 evidence runs 3 of 3 (78.27%) — the artifact set
  and the traced percentage are bash-version-dependent.
- bats suite: **72/72 passing** (`bats test/`).

## Refresh (v0.3.0, 2026-09-16)

- Python (`pytest --cov=git_auto_switch tests/`): **98% total**
  (`git_auto_switch/__init__.py` 100%, `git_auto_switch/cli.py` 98%,
  17 tests in `tests/test_cli.py`, all passing).
- bats suite: **226/226 passing** (`bats test/`).

## Refresh (2026-12-18)

- bats suite: **361/361 passing** (`bats --count test/` = 361;
  `bash scripts/run-bats.sh` green).
- Python (`pre-commit run pytest --all-files`): **21 test functions**
  passing (17 in `tests/test_cli.py` + 4 in `tests/test_base_hook_gate.py`).

## Reproduce

```
python3 -m pytest --cov=git_auto_switch --cov-report=term-missing tests/ 2>&1 | tail -5
bats test/ 2>&1 | tail -3
```

## Tools

- Python: `pip install pytest pytest-cov` (both already used by CI).
- Bash (optional locally, installed in CI): the coverage job's "Install
  kcov" step (`.github/workflows/ci.yml`) tries `sudo apt-get install -y
  kcov` first; on the current target (ubuntu-latest, Ubuntu 26.04) that
  installs kcov 43+dfsg-2 — proved by workflow_dispatch run 50246080154
  (2026-12-18). When the target's apt has no kcov, the same step falls
  back to a source build pinned to the kcov v44 commit
  `d58aaa2e4d1e7448a138fb86504f21001d9294f6` (`git rev-parse HEAD`
  checked) with dev packages build-essential, cmake, binutils-dev,
  libssl-dev, libcurl4-openssl-dev, libelf-dev, libdw-dev, libiberty-dev
  and zlib1g-dev. Ubuntu 24.04 (noble) carries no kcov package, so a
  local Linux install needs that source build; on macOS
  `brew install kcov` (also printed by the Makefile's coverage target).
