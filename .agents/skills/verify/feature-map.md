# Feature map: git-auto-switch (gas)

Rubric for `.claude/skills/verify/SKILL.md`. Keep this file identical to its copy in `.agents/skills/verify/`.
Base: 2242711 · App type: CLI

All rows run inside `scripts/e2e_test.sh` against a temporary `HOME`; "Mutates" changes only that temporary home.
"e2e checks" names the check labels the script prints (with its line).

| ID | Feature | How to reach | Action | Expected result | Mutates | e2e checks | Source |
|---|---|---|---|---|---|---|---|
| F1 | CLI starts, prints its version | `gas version`, `gas --version` | run | exit 0, "version <VERSION file>" | no | version, --version (:65-66) | lib/cli/router.sh:42, lib/cli/help.sh:5, VERSION |
| F2 | Help | `gas help`, `gas <command> --help` | run | exit 0, "USAGE"; per command: exit 0, its own usage line | no | help (:67), <command> --help (:77) | lib/cli/router.sh:79, lib/cli/help.sh:75, lib/cli/help.sh:133 |
| F3 | Unknown command or flag (error path) | `gas no-such-command`, `gas audit --bogus`, `gas list --bogus` | run | exit 2, "Unknown command" or "Unknown option" on stderr, empty stdout (the script merges the streams; router.bats, audit.bats and list.bats check them apart) | no | unknown command (:68), audit rejects an unknown flag, list rejects an unknown flag (:79-80) | lib/cli/router.sh:90, lib/commands/common.sh:232, lib/core/logger.sh:72 |
| F4 | npm launcher | `node bin/git-auto-switch.js version` | run | exit 0, "version <VERSION>" | no | npm launcher (:69) | bin/git-auto-switch.js:62-82 |
| F5 | pip launcher | `git_auto_switch.cli.main` with argv `gas version` | run | exit 0, "version <VERSION>" | no | pip launcher (:70) | git_auto_switch/cli.py:72, pyproject.toml:39-40 |
| F6 | Commands refuse before init | `gas list` with no config | run | exit 1, "Not initialized" | no | list is refused (:75) | lib/commands/list.sh:19 |
| F7 | First-time setup (main path) | `gas init`, answers on stdin | run | exit 0, "Initialization complete" | yes: config, key, ssh/git config, hook | init applies the first account (:85) | lib/commands/common.sh:368, README.md (Set up your first two accounts) |
| F8 | List accounts | `gas list`, `gas ls` | run | exit 0, the account's email and SSH alias | no | list shows it, ls alias (:87-88) | lib/cli/router.sh:59, lib/commands/list.sh |
| F9 | Validate configuration | `gas validate --no-prompt` | run | exit 0, "Validation passed" | no | validate passes after init, validate passes (:89, :185) | lib/commands/common.sh:312 |
| F10 | Current account | `gas current` in a workspace repo; `gas whoami` outside | run | exit 0 with the account's email; outside: exit 1, "No account configured" | no | current names the account, whoami outside a workspace (:97-98) | lib/commands/current.sh:51, :63, :211, lib/cli/router.sh:61 |
| F11 | Identity hook | `git commit` in a workspace repo | commit with a wrong email, then the right one | wrong: exit 1, "identity mismatch"; right: exit 0 | yes: demo repo | hook blocks a wrong email, hook allows the right email (:99, :103) | lib/generators/hooks.sh:105-107 |
| F12 | Audit repositories | `gas audit`, `gas audit --fix` | run | "1 repo, 2 issues, 0 failed", exit 1; --fix "Fixed 2 issues", exit 1; then "1 repo, 0 issues, 0 failed", exit 0 | yes: demo repo config | audit reports the mismatch, audit --fix repairs it, audit is clean afterwards (:100-102) | lib/commands/audit.sh, lib/cli/help.sh:91 |
| F13 | Add an account | `gas add`, answers on stdin | run | exit 0, "added successfully" | yes: config | add a second account (:182) | lib/commands/add.sh:53 |
| F14 | Apply system-wide | `gas apply --yes` | run | exit 0, "applied successfully" | yes: ssh/git config | apply --yes is repeatable (:184) | lib/commands/common.sh:330, lib/cli/help.sh:89 |
| F15 | Apply one account to a repo | `gas apply work`, `gas apply gh-personal`, `gas apply nobody` | run in the demo repo | "Applied 'work'", origin `git@gh-work:octo/demo.git`, "Applied 'personal'"; unknown: exit 1, "not found" | yes: demo repo | apply <id> to one repo, origin uses the new alias, apply <alias> switches back, apply rejects unknown id (:186-189) | lib/commands/apply.sh:149, :161, :308 |
| F16 | Remove an account | `gas remove work`; `gas remove` (menu) | confirm on stdin | exit 0, "removed successfully"; then "No accounts configured" | yes: config | remove <id>, remove prompts without an id, removed account is gone (:196-198) | lib/commands/remove.sh:29, :89, lib/cli/help.sh:87 |
| F17 | List as JSON | `gas list --json` | run | exit 0, one JSON document: `accounts`, each with the documented fields | no | list --json (:134) | lib/commands/list.sh:24, lib/state/state_query.sh:150 |
| F18 | Current account as JSON | `gas current --json` in a workspace repo with a wrong email, and outside | run | exit 0, `account` with its `workspace` and one `email` issue; outside: exit 1, `account` is null | no | current --json names the mismatch, current --json outside a workspace (:138, :143) | lib/commands/current.sh:140, :63 |
| F19 | Validation as JSON | `gas validate --json` | run | exit 0, `checks` for the state, the account and the hook, 0 `errors`, 0 `warnings` | no | validate --json (:145) | lib/commands/validate.sh:234 |
| F20 | Audit as JSON | `gas audit --json`, `gas audit --fix --json` | run in a workspace with a wrong email | exit 1, one issue, `fixed` false; --fix: exit 1, `status` "fixed"; then exit 0, no issue | yes: demo repo config | audit --json reports the mismatch, audit --fix --json repairs it, audit --json is clean afterwards (:161, :167, :170) | lib/commands/audit.sh:340, :379 |
| F21 | Plain records in a pipe | `gas list`, `gas current`, `gas validate`, `gas audit`, stdout piped | run | tab-separated records without a frame on stdout; audit exits 1 on the wrong email, the others 0 | no | list prints a record in a pipe, current prints field lines in a pipe, validate prints records in a pipe, audit prints a record in a pipe (:150-158) | lib/commands/list.sh:71, lib/commands/current.sh:202, lib/commands/validate.sh:224, lib/commands/audit.sh:321 |
| F22 | Color control | `gas list` piped, with `FORCE_COLOR=1`, `NO_COLOR=1`, `--no-color`, `--json` | run | escape codes only with `FORCE_COLOR=1` alone; `--no-color`, `NO_COLOR` and `--json` win over it | no | a pipe gets no color, FORCE_COLOR colors a pipe, --no-color wins over FORCE_COLOR, NO_COLOR wins over FORCE_COLOR, --json ignores FORCE_COLOR (:172-176) | lib/core/style.sh:59, git-auto-switch:64 |
| F23 | Help for one command | `gas help list` | run | exit 0, the usage line of `gas list` | no | help <command> (:178) | lib/cli/router.sh:82, lib/cli/help.sh:157 |
| F24 | Shell completion | `gas completion bash`, `gas completion zsh`, `gas completion fish`, `gas completion tcsh` | run with no account left; evaluate the bash script and complete `gas ap` | exit 0, the script of that shell; bash completes `gas ap` to `apply`; unknown shell: exit 2, "Unknown shell" | no | completion bash completes a command, completion zsh, completion fish, completion rejects an unknown shell (:211-214) | lib/commands/completion.sh:11, completions/gas.bash:18 |
| F25 | Update an account | `gas update work` with `--add-workspace`, `--remove-workspace`, `--name` | add and remove a folder, rename to `job` and back; remove the last workspace | exit 0, "updated successfully", the removed folder in the summary, "has the id 'job'"; `gas validate` passes; last workspace: exit 1, "at least one" | yes: config, git config | update adds a workspace, update removes a workspace, update renames the account, validate passes after update, update refuses the last workspace, update back to the old name (:190-195) | lib/commands/update.sh:58, :107, lib/state/account.sh:172 |

## Not driven

- `gas validate --check-ssh`: connects to github.com and needs a key registered on GitHub (README.md, Commands). UNVERIFIED (network).
- `install-curl.sh`: downloads a release and writes `~/.local/bin` (README.md, Install). UNVERIFIED (writes outside the repo).
- `make install`: writes `~/.local/bin` (README.md, Install from source). UNVERIFIED (writes outside the repo).
