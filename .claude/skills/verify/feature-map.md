# Feature map: git-auto-switch (gas)

Rubric for `.claude/skills/verify/SKILL.md`. Keep this file identical to its copy in `.agents/skills/verify/`.
Base: 2242711 · App type: CLI

All rows run inside `scripts/e2e_test.sh` against a temporary `HOME`; "Mutates" changes only that temporary home.
"e2e checks" names the check labels the script prints (with its line).

| ID | Feature | How to reach | Action | Expected result | Mutates | e2e checks | Source |
|---|---|---|---|---|---|---|---|
| F1 | CLI starts, prints its version | `gas version`, `gas --version` | run | exit 0, "version <VERSION file>" | no | version, --version (:65-66) | lib/cli/router.sh:36, lib/cli/help.sh:5, VERSION |
| F2 | Help | `gas help`, `gas <command> --help` | run | exit 0, "USAGE"; per command: exit 0, its own usage line | no | help (:67), <command> --help (:77) | lib/cli/router.sh:73, lib/cli/help.sh:75, lib/cli/help.sh:130 |
| F3 | Unknown command or flag (error path) | `gas no-such-command`, `gas audit --bogus`, `gas list --bogus` | run | exit 2, "Unknown command" or "Unknown option" on stderr, empty stdout (the script merges the streams; router.bats, audit.bats and list.bats check them apart) | no | unknown command (:68), audit rejects an unknown flag, list rejects an unknown flag (:79-80) | lib/cli/router.sh:84, lib/commands/common.sh:172, lib/core/logger.sh:68 |
| F4 | npm launcher | `node bin/git-auto-switch.js version` | run | exit 0, "version <VERSION>" | no | npm launcher (:69) | bin/git-auto-switch.js:61-81 |
| F5 | pip launcher | `git_auto_switch.cli.main` with argv `gas version` | run | exit 0, "version <VERSION>" | no | pip launcher (:70) | git_auto_switch/cli.py:72, pyproject.toml:39-40 |
| F6 | Commands refuse before init | `gas list` with no config | run | exit 1, "Not initialized" | no | list is refused (:75) | lib/commands/list.sh:19 |
| F7 | First-time setup (main path) | `gas init`, answers on stdin | run | exit 0, "Initialization complete" | yes: config, key, ssh/git config, hook | init applies the first account (:85) | lib/commands/common.sh:286, README.md (Set up your first two accounts) |
| F8 | List accounts | `gas list`, `gas ls` | run | exit 0, the account's email and SSH alias | no | list shows it, ls alias (:87-88) | lib/cli/router.sh:53, lib/commands/list.sh |
| F9 | Validate configuration | `gas validate --no-prompt` | run | exit 0, "Validation passed" | no | validate passes after init, validate passes (:89, :110) | lib/commands/common.sh:225 |
| F10 | Current account | `gas current` in a workspace repo; `gas whoami` outside | run | exit 0 with the account's email; outside: exit 1, "No account configured" | no | current names the account, whoami outside a workspace (:97-98) | lib/commands/current.sh:33, lib/cli/router.sh:55 |
| F11 | Identity hook | `git commit` in a workspace repo | commit with a wrong email, then the right one | wrong: exit 1, "identity mismatch"; right: exit 0 | yes: demo repo | hook blocks a wrong email, hook allows the right email (:99, :103) | lib/generators/hooks.sh:105-107 |
| F12 | Audit repositories | `gas audit`, `gas audit --fix` | run | "1 repo, 2 issues, 0 failed", exit 1; --fix "Fixed 2 issues", exit 1; then "1 repo, 0 issues, 0 failed", exit 0 | yes: demo repo config | audit reports the mismatch, audit --fix repairs it, audit is clean afterwards (:100-102) | lib/commands/audit.sh, lib/cli/help.sh:90 |
| F13 | Add an account | `gas add`, answers on stdin | run | exit 0, "added successfully" | yes: config | add a second account (:107) | lib/commands/add.sh:50 |
| F14 | Apply system-wide | `gas apply --yes` | run | exit 0, "applied successfully" | yes: ssh/git config | apply --yes is repeatable (:109) | lib/commands/common.sh:246, lib/cli/help.sh:88 |
| F15 | Apply one account to a repo | `gas apply work`, `gas apply gh-personal`, `gas apply nobody` | run in the demo repo | "Applied 'work'", origin `git@gh-work:octo/demo.git`, "Applied 'personal'"; unknown: exit 1, "not found" | yes: demo repo | apply <id> to one repo, origin uses the new alias, apply <alias> switches back, apply rejects unknown id (:111-114) | lib/commands/apply.sh:121, :279 |
| F16 | Remove an account | `gas remove work`; `gas remove` (menu) | confirm on stdin | exit 0, "removed successfully"; then "No accounts configured" | yes: config | remove <id>, remove prompts without an id, removed account is gone (:115-117) | lib/commands/remove.sh:94, lib/cli/help.sh:86 |

## Not driven

- `gas validate --check-ssh`: connects to github.com and needs a key registered on GitHub (README.md, Commands). UNVERIFIED (network).
- `install-curl.sh`: downloads a release and writes `~/.local/bin` (README.md, Install). UNVERIFIED (writes outside the repo).
- `make install`: writes `~/.local/bin` (README.md, Install from source). UNVERIFIED (writes outside the repo).
