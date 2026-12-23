# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.5.0] - 2026-12-23

### Added
- Global `--no-color` flag (`gas --no-color <command>`) and an output style
  layer (`lib/core/style.sh`, issue #213): color only on a terminal, never
  when piped, under `TERM=dumb`, `NO_COLOR` or `--no-color`; `FORCE_COLOR`
  forces it; 16/256/24-bit palettes; ASCII glyphs outside a UTF-8 locale;
  control characters in messages are escaped
- Every command answers `-h`/`--help` with its own usage and options, before
  `gas init` too, and `gas help <command>` prints the same text (issue #214).
  Help is styled on a terminal and wrapped to its width
- Render primitives for the coming command output (`lib/core/render.sh`, issue
  #215): titled boxes, tables that hide low-priority columns or stack one block
  per record on a narrow terminal, status badges, and tab-separated records for
  pipes
- `gas list --json`, `gas current --json` and `gas audit --json` print one JSON
  document for scripts (issues #216, #217, #218)
- README documents the exit codes 0, 1 and 2, what `--json` prints when a
  command fails, the field names of piped `gas current`, the help of one
  command, and how `NO_COLOR` and `FORCE_COLOR` affect the boxes. The end-to-end
  script and the verify feature map now cover `--json`, piped records and color
  (issue #221)
- `gas completion <bash|zsh|fish>` prints a script that completes commands,
  options and account ids. The scripts are in `completions/`, and the npm and
  Python packages include them (issue #222)
- `gas update <id|alias>` changes an existing account: `--add-workspace` and
  `--remove-workspace` (both repeatable), `--name`, `--git-name` and
  `--git-email`. It saves only a valid result, then applies it. A new name also
  changes the id and moves `~/.gitconfig-<id>`; the SSH alias and the key path
  stay (issue #224)
- `make lint` and the pre-commit ShellCheck hook also check the Bash completion
  script (issue #257)

### Changed
- `gas validate` draws one box with a section for the state, each account and
  the hook, and prints one tab-separated record per check when piped, instead of
  the log lines and the `====` summary. `--json` prints one JSON document and
  never prompts. The `Validation passed`/`Validation failed` line is now on
  stderr. Every problem in the state or the hook counts as its own error, a kept
  `core.hooksPath` that is not the one of `gas` counts as a warning, and an
  error without any account now exits 1. A workspace path with characters such
  as `[1]` no longer reports a missing `includeIf` entry (issue #219)
- `gas list` draws a boxed table on a terminal and prints one tab-separated
  record per account when piped, instead of the indented text. Without
  accounts, its message is now on stderr (issue #216)
- `gas current` draws one boxed record with a status and one row per mismatch,
  and prints tab-separated `field value` lines when piped, instead of the
  `====` banner. It now checks `origin` like `gas audit`, so another account's
  alias is reported, and so is an email that is not set (issue #217)
- `gas audit` draws a boxed table of the repositories, with the counts under it,
  and prints one tab-separated record per repository when piped, instead of the
  indented text and the `====` summary. Its progress is now on stderr. It counts
  single issues, so a repository with a wrong email and a wrong remote adds two,
  and `--fix` counts an issue as fixed only when a second check finds it gone
  (issue #218)
- `gas audit` and `gas current` no longer report a non-GitHub remote because
  `github.com` appears in its path or inside its host name (issue #217)
- An unknown command, an unknown flag or an extra argument now exits 2, with
  the error and a `hint:` on stderr and nothing on stdout (issue #214).
  Unknown commands, and bad arguments to `apply` and `validate`, exited 1;
  the other commands ignored extra arguments, so `gas audit --bogus --fix` ran
  without fixing. `--no-color` after the command is now rejected: put it first
- Errors now print as `✗ error: <message>` on stderr, and an unknown command
  adds a `hint:` line
- `gas init`, `add`, `remove` and `apply` draw their headers, the account to
  remove and the final summary as boxes on a terminal, instead of the `====`
  banners, and print the same text without a frame when piped. Their errors
  say what to do next on a `hint:` line, and `gas apply <id|alias>` ends with
  a summary of the repository (issue #220)
- `gas apply ""`, for example from an unset script variable, is now a usage
  error (exit 2) instead of a system-wide apply (issue #214)
- `gas audit` accepts a remote only when its SSH host is exactly the account's
  alias: another account's alias, or a repository name that contains the alias,
  is now reported, and `--fix` rewrites it. A remote on a non-GitHub host no
  longer ends the audit early without a summary (issue #214)
- `gas apply` no longer aborts when the new-SSH-key passphrase prompt is
  answered empty on a terminal: it asks `Create an UNENCRYPTED SSH key ...?
  [y/N]` and generates an unencrypted key on `y`. Non-interactive runs still
  require `--no-passphrase` or `GAS_SSH_PASSPHRASE`
- `gas apply --no-passphrase` on a terminal now asks `Generate a new SSH key
  for account ... at <path>? [y/N]` before generating a missing key (issue
  #72); `--yes`/`--no-prompt` and non-interactive runs still skip it

### Fixed
- `gas` no longer stops with `ACCT_WORKSPACES[@]: unbound variable` under the
  Bash 3.2 of macOS when an account in `config.json` has no workspaces
- The bats suite passes on macOS again. Its tests run in the physical path of
  the temporary folder, not through the `/var` symlink, and the terminal driver
  no longer loses input that is longer than macOS buffers
- `gas apply <id>` no longer applies another account whose SSH alias is the same
  text as the id. `gas init` and `gas add` refuse such a pair of accounts, and
  `gas validate` reports it. If your configuration already has one, `gas apply`
  now stops until you rename the account with `gas update <id> --name <name>` or
  change the alias in `config.json` (issue #266)
- The CI coverage job passes again on `main`. It kept its own list of known kcov
  failures, keyed on line numbers that had moved; it now runs
  `scripts/kcov-bats-coverage.sh` like `make coverage`. The script no longer
  mixes kcov's trace text into the test results, which could cut a result line
  in two and fail the run (issue #274)
- `gas init` and `gas add` refuse a workspace folder that is not an absolute path,
  or that contains `//`, `/.` or `/..`, and ask again, by the same rule as
  `gas update`. They saved it before, and Git then never used the account in that
  folder, or used it in every folder with that name (issue #267)
- `gas init` and `gas add` refuse an account whose SSH alias another account
  already uses, or whose workspace overlaps another workspace, and name that
  account. They saved it before, and every later `gas apply` then failed for all
  accounts (issue #275)
- When the fix menu of `gas init` and `gas add` renames the account, the
  workspace, SSH alias and SSH key path that came from the defaults now follow
  the new name. Before, they kept the old one, so each of them had to be changed
  by hand. Typed values stay as they are (issue #280)
- A workspace of `/` now overlaps every other workspace, as any other parent
  folder does: `gas init`, `gas add` and `gas update` refuse it next to another
  one, and `gas validate` and `gas apply` report it. They accepted both before
  (issue #279)
- `gas apply --dry-run` without an account no longer writes the SSH config, Git
  config, hooks, SSH keys, `known_hosts`, backups or the repository scan cache:
  it prints the change to each of them and writes nothing, as it already did for
  the remotes. Its count of remotes to rewrite now includes HTTPS, `ssh://` and
  stale-alias remotes, and `gas apply <id> --dry-run` no longer deletes the
  legacy `.bak` copies (issue #227)
- `gas apply` now also rewrites a remote whose SSH alias was renamed or removed
  in `config.json`. It removed the alias from `~/.ssh/config` first and then left
  the remote on it, so Git could no longer reach the repository. An alias that
  the managed block or a `Host` entry of your own maps to another host than
  github.com is left alone (issue #227)
- `gas apply <id>` no longer leaves `origin` on `git@github.com:` when it does not
  rewrite a remote that uses another account's alias, because the account has no
  access or the repository has a `.gas-exclude`: the URL stays as it was
  (issue #227)
- Bash completion for `gas update` offers the account ids again after an unquoted
  value with an `@`, such as `--git-email john@x.com` (issue #268)
- `gas init` and `gas add` no longer repeat a question forever when their input
  ends, for example with piped answers or `</dev/null`: they stop with an error
  and exit 1, and do not save the unfinished account. Accounts that `gas init`
  already finished stay saved (issue #226)
- `gas apply <id>` in a repository inside another account's workspace now also
  sets the local `core.sshCommand`, so SSH offers the key of that account and
  not the key of the workspace. `gas audit --fix`, and a system-wide `gas apply`
  that rewrites the remote, remove the value again; it stays while the remote
  still uses the other account's alias. Run `gas apply <id>` once in a
  repository that already has an override (issue #258)
- `gas audit --fix` and `gas apply` no longer stop early, or go on with another
  account's workspaces, after a remote that uses an SSH alias other than the
  account's own, when an account has several workspaces (issue #218)
- `gas audit --fix` no longer reports a fix for a remote it left unchanged, or
  for an email that comes from the global Git config (issue #218)
- The configuration sample in README has the `metadata` object that gas requires,
  so a copy of it loads instead of failing with "Invalid state schema"
  (issue #250)
- `gas current` and `gas current --json` no longer exit 1 without any output when
  no account is configured: the first says so and shows the global Git identity,
  the second prints its document with a null `account` (issue #249)
- `gas apply` and `gas audit --fix` no longer say that they rewrote a remote when
  Git could not write the repository's configuration, for example because it is
  locked: they warn that the remote is left unchanged, and the `gas apply`
  summary counts the repository as broken (issue #242)
- The hint of `gas current` for a GitHub remote that `gas audit --fix` leaves
  unchanged, such as `https://me@github.com/o/r.git` or
  `git@github.com-work:o/r.git`, is now the `git remote set-url` command that
  repairs it (issue #238)
- `gas apply` no longer creates the key files `null` and `null.pub` in the current
  directory for an account without `ssh_key_path`, and warns about that account
  instead. It no longer writes an empty `IdentityFile` to `~/.ssh/config` either,
  which made `ssh` reject the file for every host, nor an empty key path to the
  account's Git config: run `gas apply` once to repair both files. Such an
  account uses plain `ssh` with `IdentitiesOnly yes`, so neither a
  `core.sshCommand` in `~/.gitconfig` nor unrelated keys in the agent apply to
  it, but a default key file of `ssh` can still belong to another account. The
  SSH connection test through the host alias now shows the GitHub login
  (issue #245)
- `make test-docker` passes again: the container now also gets `curl`, `python3`
  and GNU `tar`, so the installer and coverage tests no longer fail there and the
  tests that need a terminal are no longer skipped (issue #235)
- The CI job that re-runs the pre-commit hooks installs the pinned bats v1.14.0
  from its Git tag, like the other CI jobs. It no longer fails when GitHub refuses
  a lookup of the latest bats release (issue #261)

## [0.4.0] - 2026-12-20

### Added
- Bats regression tests pin `cmd_apply`'s help early-return branch for the
  first time: `cmd_apply --help` and `cmd_apply -h` print the usage text and
  exit 0 without running any apply work, so a regression that drops the
  `GAS_APPLY_HELP_SHOWN` check is caught (#185)
- Bats regression tests pin the remote-rewrite dispatch's catch-all skip arm
  for the first time: an origin URL that matches no recognized shape (https on
  a non-GitHub host) is left unchanged and reports the skipped result (#171)
- Bats regression tests pin the managed-block rewrite's failure paths on both
  applicators and in the shared helper: Git rename failure now runs
  independently, and symlink-loop, `mktemp`, `sed`, block-append and `chmod`
  failures assert untouched originals and no `.gas-managed.*` temp litter
  (#167)
- Bats regression tests pin `ensure_ssh_key`'s encrypted-key error paths for
  the first time: a failing `mktemp` aborts before keygen with the askpass
  helper message, and a failing `ssh-keygen` returns non-zero with the
  `gas-askpass.*` helper removed from `TMPDIR` (#158)
- Bats regression tests pin the documented fallback behavior of the probe
  environment variables for the first time: `GAS_PROBE_PARALLEL=0` is raised
  to the cap floor of 1 and a non-numeric value falls back to the default
  cap of 4, so the drain still completes and rewrites every repo, and a
  non-numeric `GAS_PROBE_CACHE_TTL` falls back to the default 300-second TTL
  so the verdict cache stays enabled (#153)
- Bats regression tests pin the probe-verdict cache's TTL behavior for the
  first time: a verdict entry older than `GAS_PROBE_CACHE_TTL` triggers a
  fresh access probe, and the next prime (`gas_prime_probe_verdicts`) evicts
  expired `probe-*` files from the cache directory while fresh ones are
  kept (#152)
- `scripts/check-module-lines.sh` guards the 400-line module ceiling with an
  awk line count over every `lib/**/*.sh` module — the whole library tree,
  no whitelist — and `test/module_lines_check.bats` pins the guard, so a
  module cannot regrow past the ceiling undetected; `make lint` runs it
  (#175)

- Repository automation now includes pre-commit and pre-push quality gates,
  lean Linux/macOS CI, static analysis, end-to-end verification skills, and
  agent instructions (#75)
- A repository can now contain a `.gas-exclude` file to opt out of apply and
  audit scans, with HTTPS remotes following the same exclusion rules (#74)
- Workspace summaries now report rewritten, skipped, and broken repository
  counts, and stale bare-alias remotes already known to gas can be repaired
  during apply (#71)
- Bats regression tests pin managed-SSH-alias extraction across multiple
  hosts, missing blocks or files, irregular whitespace, and non-managed
  `Host` lines, and the flag-refactor guard now catches unquoted positional
  reads as well as quoted ones (#92, #178)

### Changed
- The per-repo apply function no longer accretes every step inline:
  `apply_to_current_repo` routes its Step 1/3 SSH-alias check and key
  warning, Step 2/3 local Git identity, Step 3/3 origin-remote normalization
  and closing summary through the `_apply_repo_*` helpers in
  `lib/commands/apply.sh` — moved verbatim, with flag state re-read from the
  `GAS_DRY_RUN` global per issue #110 — shrinking from 125 to 44 lines with
  no behavior change, and `test/apply.bats` pins the 80-line ceiling #112
  set for the four command functions (#183)
- The five copy-pasted fix-menu editors are collapsed into one parameterized
  helper with no behavior change: `fix_menu_edit_field` takes the prompt
  label, current value, target `PROMPT_*` global, validator and warning
  message as arguments, and the five `fix_account_menu` choices route
  through it, so the read-validate-assign skeleton lives in one place
  (#114)
- The two nesting hotspots are flattened to at most 3 indentation levels with
  no behavior change: `validate_state` routes its duplicate ID/alias and
  workspace-overlap checks through focused `_state_*` helpers (early-continue
  guards, overlap detection extracted), and `cmd_audit` / `_audit_repo` move
  their per-workspace, remote-validation and report/fix bodies into
  `_audit_workspace` / `_audit_check_remote` / `_audit_report_*` helpers.
  `scripts/check-nesting.sh` (awk indent counter, embedded jq/heredoc data
  excluded) pins the limit, with bats coverage in `test/nesting_check.bats`
  (#113)
- The probe-drain pre-computation no longer re-classifies origin URLs with
  its own five-branch case: `gas_probe_requests_for_repos` routes every URL
  shape through `classify_remote_url` — the same helper the serial rewrite
  path uses — and emits a probe request exactly when the classification is a
  rewrite, so URL-shape knowledge lives in one place with no behavior
  change (#115)
- The four command functions no longer mix flag parsing, step orchestration
  and summary output inline: the shared `parse_flags` / `run_steps` /
  `print_summary` helpers live in `lib/commands/common.sh` (each command
  file self-sources it, resolving the repo root from `BASH_SOURCE`), and
  `cmd_audit` / `cmd_validate` / `cmd_apply` / `cmd_init` shrink from
  204 / 169 / 145 / 119 lines to 74 / 52 / 67 / 78 with no behavior
  change (#112)
- `gas apply` flags are now named globals (`GAS_NO_PROMPT`,
  `GAS_NO_PASSPHRASE`, `GAS_DRY_RUN`) declared with set -u safe defaults in
  `lib/core/constants.sh` and set once in `cmd_apply`; the applicators read
  them instead of `"true"`/`"false"`/`"dry-run"` string parameters threaded
  through positional arguments (#110). CLI-flag behavior is unchanged, but
  the `:-` defaults preserve a value preset in the environment, so an
  exported `GAS_NO_PROMPT` / `GAS_DRY_RUN` now takes effect where the
  string-parameter version ignored it — environment hooks the refactor
  introduced, now documented in README.md (#177). `GAS_NO_PASSPHRASE` was
  already an environment hook before #110: `cmd_apply` and `ensure_ssh_key`
  honored an env-preset value at base 87f828a (#15), and the named global
  keeps it working
- The two god modules are split into single-responsibility siblings with no
  behavior change: `lib/state/account.sh` keeps account CRUD and per-field
  validation while the interactive prompt flow and the fix menu move to
  `lib/state/account_prompt.sh` and `lib/state/account_fix_menu.sh`, and
  `lib/bootstrap.sh` keeps the shared constants, the `ensure_dependencies`
  orchestration and the entry point while sourcing `lib/bootstrap_output.sh`,
  `lib/bootstrap_detect.sh` and `lib/bootstrap_install.sh` (#111)
- `add_account` takes a single account JSON object instead of seven
  positional parameters: the prompt boundary builds one `ACCOUNT_JSON`
  object, all three call sites pass it, and fields are decoded by name
  through the same projection the read path uses, so a misordered argument
  can no longer silently write the wrong field (#109)
- `rewrite_repo_remotes` no longer repeats its dry-run/probe/log skeleton
  five times: the URL-shape classification lives in `classify_remote_url`
  and the shared sequence in `apply_remote_rewrite`, shrinking the function
  from 163 to 57 lines with no behavior change (#108)
- The CI coverage job now runs the full bats suite under `kcov` and publishes
  the bash coverage percentage (step summary + `coverage-kcov` artifact);
  `COVERAGE.md` records the measured number (54.64%, 2026-12-18) instead of
  claiming an unmeasured CI number, with the kcov tracing-artifact allowlist
  documented (#102)
- The pre-rewrite access probe (`git ls-remote`) is cached per repository
  URL + key (`GAS_PROBE_CACHE_TTL`, default 300s; `0` disables) and
  `gas apply` / `gas audit --fix` drain a workspace's probes in bounded
  parallel batches (`GAS_PROBE_PARALLEL`, default 4) instead of one serial
  round trip per repository; the audit loop also drops its per-repo `pwd`
  fork, per-account jq alias list, and per-mismatch grep/awk forks, and
  alias/hostname lookups are memoized once per run (#116, #121)
- Account reads reuse one jq projection across load validation and command
  loops, cutting `gas list` / `gas current` from 22 / 14 jq calls to 6 / 6 on
  the same two-account fixture (#123)
- `gas apply` skips the `ssh-keyscan` round trip when github.com's host keys
  are already pinned in `known_hosts` and parses the scan in a single pass, so
  back-to-back applies no longer re-verify host keys on every run (#127)
- Repository scans prune the `find` walk at each `.git` (`-prune`) and drop
  the per-repo `dirname` fork, and on-disk retention is now bounded:
  scan-cache files older than `GAS_SCAN_CACHE_TTL` are evicted on the next
  scan, and `~/.git-auto-switch/backup/` keeps only the newest
  `GAS_BACKUP_KEEP` (default 10) timestamped directories (#119, #125)
- the uncalled `create_git_config_file` JSON-argument wrapper is deleted from
  `lib/applicators/git.sh`: the `apply_git_config` loop moved to
  `read_account_fields` + `_create_git_config_file_from_fields` in #148,
  leaving the wrapper with zero callers repo-wide, with no behavior change
  (#149)
- The three oversized library modules are split into single-responsibility
  siblings with no behavior change: `lib/applicators/remotes.sh` (1010 to
  334 lines) sources `remotes_scan.sh`, `remotes_alias.sh` and
  `remotes_probe.sh`, `lib/state/state.sh` (497 to 318) sources
  `state_query.sh`, and `lib/applicators/ssh.sh` (442 to 215) sources
  `ssh_known_hosts.sh` and `ssh_keygen.sh`, so no module in the library
  tree exceeds the 400-line ceiling (#175)

- CI and local hooks now pin pip-installed tools and every pre-commit hook
  to immutable versions or commit SHAs; a weekly workflow proposes hook
  updates only after the SHA-pin guard passes (#77, #79, #76, #100)
- Local verification and IDD artifacts (`.verify/`, `.idd/cache/`,
  `.idd.yml`, and local analysis reports) are ignored so runs no longer
  dirty the working tree or get committed accidentally (#78, #209)
- The PR template and contributor/agent documentation now record the
  Decision Record/Reproduction convention, toolchain and test commands,
  and the `AGENTS.md` / `CLAUDE.md` entry-point relationship (#83, #84,
  #88, #89, #90)
- SSH-key setup now names the account in prompts, detects suspicious
  doubled-HOME paths, asks before generating keys for an existing account,
  and fails clearly when non-interactive (#72)
- Removing managed SSH/Git configuration now lists aliases and workspaces
  absent from `config.json`, asks for interactive confirmation, and warns
  instead in non-interactive runs (#70)
- Global hook setup now warns before replacing an existing
  `core.hooksPath`, and chained `pre-push` / `commit-msg` wrappers preserve
  repository-owned hooks (#73)
- The full CI suite now runs on pull requests as well as pushes (#93)

### Fixed
- The bats suite's absence assertions no longer pass vacuously mid-body:
  bash exempts `!`-inverted commands from errexit and the ERR trap, so a
  bare `! grep -q` failed the test only as the body's last command. All 35
  bare-`!` sites across seven test files now route through `run` plus a
  `[ "$status" -ne 0 ]` check (the `test/apply.bats` idiom), and
  `test/negated_assertions.bats` demonstrates on a nested bats run that a
  mid-body absence assertion fails when the asserted-absent content is
  present (#165)
- The `GAS_NO_PROMPT` / `GAS_DRY_RUN` environment hooks the #110 named-global
  refactor introduced are now documented instead of undocumented: README.md
  gains an "Environment hooks" table (each global's effect, its `false`
  default, and the CLI flag that sets it), and the #110 entry above no longer
  claims "no behavior change" — the `:-` init preserves an env-preset value,
  which the string-parameter version ignored for those two hooks (#177)
- `gas apply` no longer claims success and "updated" configs when the user
  interactively declines a managed-block confirm: the decline keeps the
  existing block, installs nothing for that component, and now records the
  keep (`GAS_SSH_BLOCK_KEPT` / `GAS_GIT_BLOCK_KEPT`, reset at the start of
  every run) so the final summary reports the block as kept instead of
  updated; the outcome stays exit 0 with the remaining steps continuing, is
  documented in README.md, and is pinned by real-PTY bats fixtures for both
  the SSH and the Git confirm (#166)
- `gas apply` now removes the legacy world-readable `~/.gitconfig.bak` /
  `~/.ssh/config.bak` copies that pre-#159 versions left beside the configs:
  every apply run — system-wide and per-repo — deletes them through the new
  `cleanup_legacy_config_backups` helper, so an upgraded machine no longer
  keeps an over-permissive config copy next to the originals (#160)
- `gas audit` no longer reports an unmapped dotless remote host as an unknown
  alias: `unknown_alias_in_remote` now reports a host only when
  `host_is_github_alias` — the same predicate `gas apply` and the workspace
  remote rewrite use — accepts it, so audit flags exactly the remotes apply
  would rewrite and leaves internal hosts like `git@git:org/repo` (issue #107)
  unreported instead of printing `[unknown alias: git]` (#169)
- The bats jq-call stub in `test/test_helper.bash` now bakes its log path in
  at creation time instead of expanding `JQ_CALLS_LOG` from its own
  environment, so a test that calls a sourced function directly (PATH prefix
  only, no env pass-through) records every jq invocation in
  `jq_call_count()` / `jq_projection_count()` instead of silently counting
  zero and passing vacuously (#150)
- `host_is_github_alias` no longer treats an unmapped dotless host as a stale
  gas alias: an internal remote like `git@git:org/repo` (resolved via internal
  DNS/search domains) is left unchanged by `gas apply` and the workspace remote
  rewrite, while hosts known from state or mapped to github.com in
  `~/.ssh/config` are still rewritten (#107)
- CONTRIBUTING.md "run specific test file" example pointed at a nonexistent
  `test/cleanup.bats`; it now uses the existing `test/apply.bats` (#128)
- `gas apply` / `gas audit` no longer abort mid-run when a workspace contains
  an unreadable directory: the repository scan tolerates `find` errors,
  reports them on stderr instead of discarding them, and never caches a
  partial repository list (#103)
- AGENTS.md and AGENT_ENVIRONMENT.md stated a stale bats baseline count
  (282/282 at baseline) that drifts stale with every test-adding PR; the
  count is omitted so the contributor documentation cannot go stale again
  (#145)
- AGENTS.md and AGENT_ENVIRONMENT.md stated a stale pytest baseline count
  (17/17 at baseline) that drifts stale with every test-adding PR and reads
  differently per environment (the hook reports 17 passed + 1 skipped while
  `tests/` holds 21 test functions); the count is omitted so the contributor
  documentation cannot go stale again (#155)
- The pre-edit safety backup taken when `gas apply` removes a stale managed
  block no longer leaves a world-readable `~/.gitconfig.bak` /
  `~/.ssh/config.bak` next to the config: both remove paths now back up
  through `create_backup`, so the copy is owner-only `0600` under
  `~/.git-auto-switch/backup/<timestamp>/` and rotates out with the
  `GAS_BACKUP_KEEP` cap (#105)
- The managed-block rewrite in `gas apply` is now atomic and symlink-safe:
  both apply paths generate the replacement first, compose the full new file
  (existing content minus the old managed block, plus the new block) in a
  temp file in the same directory as the resolved target, `chmod 600`, and
  rename once, so an interrupted apply leaves the previous managed block
  intact and a symlinked `~/.ssh/config` / `~/.gitconfig` is written through
  instead of being replaced by a plain file (#106)
- The `make coverage` kcov install hint no longer names `sudo apt-get install
  kcov` unqualified: Ubuntu 24.04 (noble) carries no kcov package, so the hint
  now keeps the working methods (`brew install kcov` on macOS, apt where apt
  carries kcov, e.g. Ubuntu 26.04) and points to COVERAGE.md's pinned source
  build for noble (#162)
- `make coverage` with kcov installed no longer exits non-zero on the
  documented kcov PS4/BASH_SOURCE `set -u` tracing artifacts: the coverage
  target's kcov branch delegates to `scripts/kcov-bats-coverage.sh`, which
  pair-parses the bats TAP stream, tolerates the allowlisted artifacts
  matched by test file + test name (line numbers drift), prints the bash
  coverage percentage from coverage.json, and fails closed on any
  non-allowlisted failure or malformed stream (#163)
- `gas apply <id> --dry-run` now previews the per-repo apply instead of
  refusing the combination: the #174 refusal is replaced with `[dry-run]`
  guards at every mutation the per-repo path makes — the `~/.ssh/config`
  refresh, the local `user.name`/`user.email` sets and both
  origin-normalization `set-url` calls print a preview and write nothing,
  and the shared rewriter prints its existing `[dry-run]` Old/New preview —
  so the origin remote and local identity stay unchanged while the preview
  is printed (#179)
- `gas remove` without an ID now prompts for an account instead of aborting
  on an unbound `$1` under `set -u` (#75)
- SSH authentication checks now bypass `~/.ssh/config`, disable agent and
  extra identities, and parse the GitHub login so another key cannot cause
  a false positive (#69)
- Managed SSH alias extraction now uses portable `sed -E`, fixing alias
  detection with BSD/macOS sed (#91)
- Workspace and generated-hook path matching now canonicalizes logical and
  physical paths, fixing the pre-commit email guard behind macOS symlinked
  temp directories (#93)
- State loading now schema/type-checks account fields with clear errors,
  and workspace JSON is built with jq so spaces and quotes no longer abort
  `gas add` or corrupt state (#94, #101)
- Git and SSH config emission now validates and escapes account IDs,
  workspaces, aliases, and key paths; spaced key paths are quoted and
  unsafe shell/config characters are rejected before anything is written
  (#95, #96, #97, #98)
- `install-curl.sh` now fails closed when no checksum is supplied, deletes
  unverified downloads, rejects absolute or `../` tar members, and requires
  `--allow-unverified` as the explicit override (#99)
- Encrypted SSH-key generation now feeds the passphrase through a scoped
  `SSH_ASKPASS` helper instead of `ssh-keygen -N`, keeping it out of
  world-readable process arguments while preserving `--no-passphrase`
  (#104)

## [0.3.0] - 2026-09-16

### Added
- `gas validate` and `gas apply` are now scriptable: new `--yes` /
  `--no-prompt` flags skip confirmations, and `gas validate --check-ssh`
  runs SSH connection tests without prompting (#29)
- `gas apply --no-passphrase` flag plus `GAS_SSH_PASSPHRASE` /
  `GAS_NO_PASSPHRASE` environment variables for non-interactive control
  of SSH-key passphrase generation (#15)
- Repository scan cache: repo discovery results are cached per workspace
  under `~/.git-auto-switch/cache/repo-scans/` for `GAS_SCAN_CACHE_TTL`
  seconds (default 300, `0` disables), so back-to-back `gas apply` /
  `gas audit` runs skip re-walking the tree (#25)
- CI `security` job running gitleaks over full git history with a pinned,
  checksum-verified binary; `make security-scan` / `make security-setup`
  local gate and matching pre-commit hook; `SECURITY.md` policy (#32)
- CI and pre-commit gates now cover every shipped language (ShellCheck,
  ruff, `node --check`), the npm lockfile is verified in CI, and
  Dependabot keeps GitHub Actions current (#17, #33)
- Bats coverage for previously untested commands and a pytest suite for
  the install and main flows (#27, #28)
- Contributor/agent docs: `CLAUDE.md`, `AGENTS.md`, and recorded
  environment notes (#6, #7, #8)

### Changed
- Raised runtime floors off EOL versions: the pip package now requires
  Python >=3.11 and the npm package requires Node >=22 (#18, #19)
- Generated SSH keys are now passphrase-protected by default — an empty
  passphrase is rejected unless explicitly opted out via
  `--no-passphrase` / `GAS_NO_PASSPHRASE` (#15)
- All three install paths (pip shim, npm shim, `install-curl.sh`) share a
  single bootstrap implementation (`lib/bootstrap.sh`) — OS detection,
  package-manager detection, and dependency installs behave identically
  across install methods (#23)
- Interactive account prompts (`gas init` / `gas add`) refactored into
  single-responsibility helpers — behavior-identical internal cleanup
  with no user-visible change (#22)
- Release version is single-sourced from `VERSION` and kept in sync
  across `package.json`, `pyproject.toml`, and the launcher shims by
  `scripts/check-version.sh` (`make version-check`) (#26)
- README rewritten as a command-focused landing page; install docs now
  list per-method runtime requirements and state that PyPI/npm
  publishing is manual — CI runs lint and tests only, there is no
  automated release workflow yet (#31)

### Removed
- Deprecated `install.sh` legacy installer shim — install via
  `pip install git-auto-switch`, `npm install -g git-auto-switch`, or
  `install-curl.sh` instead (#30)
- Dead internal helpers (`validate_git_config`, `validate_directory`,
  `is_path_inside`) with zero callers — workspace/includeIf validation
  stays with `gas validate` (#34)

### Fixed
- Unified workspace path canonicalization on `expand_path` so `gas
  current`, `gas apply`, and the pre-commit hook agree on every input —
  workspaces stored with a trailing slash or a mid-path `~` now match
  correctly (#20)
- Remote rewriting now covers `ssh://git@github.com/...` origins
  (normalized to the same scp-style `git@<alias>:<path>` form as `git@`
  and `https://` remotes, including `gas apply <id>` alias switching),
  and the generated `core.sshCommand` quotes the key path after
  expanding `~` so SSH key paths containing spaces produce a working
  gitconfig (#21)
- `install-curl.sh` no longer exits 1 after a successful install — its
  EXIT trap referenced a function-local `tmp_dir`, which is unbound
  under `set -u` once `main` returns (#23)
- Account state queries no longer spawn one jq process per field —
  fields are extracted in a single jq projection in `validate_state`,
  `audit`, `validate`, and `apply` (~53% faster state validation on a
  10-account fixture), and `update_account` allowlists writable fields
  with type-preserving writes so `workspaces` keeps its array type (#24)
- `gas validate` / `gas apply` no longer hang on prompts or abort
  mid-run when stdin is not a TTY (CI, scripts, `</dev/null`) — every
  interactive prompt is now gated on `[[ -t 0 ]]` (#29)
- `gas audit` no longer aborts when a discovered repo cannot be entered —
  unreadable entries are skipped and reported under a new "Failed to
  audit" summary count; account lookups use `jq --arg` instead of string
  interpolation so account IDs cannot break the query (#13)
- The `gas` symlink is now relative, fixing a dangling link when the
  repo is checked out somewhere other than its original path (#11)

### Security
- Enforce `0700` on `~/.git-auto-switch` (and backup dirs) and `0600` on
  `config.json` and its backups; enforce `0700` on `~/.ssh` when
  applying SSH config (#32)
- github.com SSH host keys are verified against GitHub's published
  fingerprints before being written to `known_hosts` — `gas apply`
  refuses to trust unverified `ssh-keyscan` results (#15)
- Installers verify downloaded payloads before executing them:
  `install-curl.sh` supports SHA-256 verification via `GAS_CHECKSUM`,
  `--checksum`, or a `.sha256` sidecar and refuses to run on mismatch;
  the pip shim downloads-then-verifies instead of piping `curl` output
  into a shell (#14)

## [0.2.0] - 2026-04-28

### Added
- `gas apply <id|ssh_alias>` applies a single account's identity to the
  current repository (sets local user.name/user.email and rewrites the
  origin remote to use the SSH alias) (#2, #3)
- `gas current` command to show the active account for the current
  directory
- `gas audit --fix` option to auto-correct detected issues
- `gas whoami` remote URL validation
- Multiple workspaces per account
- SSH authentication check during account validation
- Validation and confirmation step after entering account info
- Save progress on Ctrl+C during init
- Packaging for pip and npm, plus curl install script
- Brand logo in README
- MIT License, Contributing guidelines
- GitHub Actions CI workflow (ShellCheck + bats tests)
- Makefile, EditorConfig, expanded bats test suite

### Fixed
- False email mismatch warning in `whoami`
- Arithmetic increment failures under `set -e`
- `mapfile` and unbound-variable issues on Bash 3.2
- Empty account ID bug in `init`/`add`
- Symlink resolution in install targets
- ShellCheck warnings (variable quoting, `read -r` flag)

## [0.1.0] - 2024-01-01

### Added
- Initial release
- Multi-account SSH key management
- Folder-based Git identity switching using `includeIf.gitdir:`
- Pre-commit email guard hook
- Remote URL rewriting to use SSH aliases
- Automatic backup before changes
