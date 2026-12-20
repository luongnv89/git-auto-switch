# Feature map: git-auto-switch (gas)

Rubric for `.claude/skills/verify/SKILL.md`. Keep this file identical to its copy in `.agents/skills/verify/`.
Base: 2242711 · App type: CLI

All rows run inside `scripts/e2e_test.sh` against a temporary `HOME`; "Mutates" changes only that temporary home.
"e2e checks" names the check labels the script prints (with its line).

| ID | Feature | How to reach | Action | Expected result | Mutates | e2e checks | Source |
|---|---|---|---|---|---|---|---|
| F1 | CLI starts, prints its version | `gas version`, `gas --version` | run | exit 0, "version <VERSION file>" | no | version, --version (:65-66) | lib/cli/router.sh:34, lib/cli/help.sh:5, VERSION |
| F2 | Help | `gas help` | run | exit 0, "USAGE" | no | help (:67) | lib/cli/router.sh:37, lib/cli/help.sh:12 |
| F3 | Unknown command (error path) | `gas no-such-command` | run | exit 1, "Unknown command" | no | unknown command (:68) | lib/cli/router.sh:40-44 |
| F4 | npm launcher | `node bin/git-auto-switch.js version` | run | exit 0, "version <VERSION>" | no | npm launcher (:69) | bin/git-auto-switch.js:61-81 |
| F5 | pip launcher | `git_auto_switch.cli.main` with argv `gas version` | run | exit 0, "version <VERSION>" | no | pip launcher (:70) | git_auto_switch/cli.py:72, pyproject.toml:39-40 |
| F6 | Commands refuse before init | `gas list` with no config | run | exit 1, "Not initialized" | no | list is refused (:75) | lib/commands/list.sh:7 |
| F7 | First-time setup (main path) | `gas init`, answers on stdin | run | exit 0, "Initialization complete" | yes: config, key, ssh/git config, hook | init applies the first account (:80) | lib/commands/common.sh:233, README.md (Set up your first two accounts) |
| F8 | List accounts | `gas list`, `gas ls` | run | exit 0, the account's email and SSH alias | no | list shows it, ls alias (:82-83) | lib/cli/router.sh:18, lib/commands/list.sh |
| F9 | Validate configuration | `gas validate --no-prompt` | run | exit 0, "Validation passed" | no | validate passes after init, validate passes (:84, :105) | lib/commands/common.sh:172 |
| F10 | Current account | `gas current` in a workspace repo; `gas whoami` outside | run | exit 0 with the account's email; outside: exit 1, "No account configured" | no | current names the account, whoami outside a workspace (:92-93) | lib/commands/current.sh:21, lib/cli/router.sh:30 |
| F11 | Identity hook | `git commit` in a workspace repo | commit with a wrong email, then the right one | wrong: exit 1, "identity mismatch"; right: exit 0 | yes: demo repo | hook blocks a wrong email, hook allows the right email (:94, :98) | lib/generators/hooks.sh:105-107 |
| F12 | Audit repositories | `gas audit`, `gas audit --fix` | run | finds 1 issue; --fix "Fixed 1 issue"; then "Issues found: 0", exit 0 | yes: demo repo config | audit reports the mismatch, audit --fix repairs it, audit is clean afterwards (:95-97) | lib/commands/common.sh:145-156, lib/cli/help.sh:30 |
| F13 | Add an account | `gas add`, answers on stdin | run | exit 0, "added successfully" | yes: config | add a second account (:102) | lib/commands/add.sh:38 |
| F14 | Apply system-wide | `gas apply --yes` | run | exit 0, "applied successfully" | yes: ssh/git config | apply --yes is repeatable (:104) | lib/commands/common.sh:193, lib/cli/help.sh:21-26 |
| F15 | Apply one account to a repo | `gas apply work`, `gas apply gh-personal`, `gas apply nobody` | run in the demo repo | "Applied 'work'", origin `git@gh-work:octo/demo.git`, "Applied 'personal'"; unknown: exit 1, "not found" | yes: demo repo | apply <id> to one repo, origin uses the new alias, apply <alias> switches back, apply rejects unknown id (:106-109) | lib/commands/apply.sh:121, :279 |
| F16 | Remove an account | `gas remove work`; `gas remove` (menu) | confirm on stdin | exit 0, "removed successfully"; then "No accounts configured" | yes: config | remove <id>, remove prompts without an id, removed account is gone (:110-112) | lib/commands/remove.sh:81, lib/cli/help.sh:19 |

## Not driven

- `gas validate --check-ssh`: connects to github.com and needs a key registered on GitHub (README.md, Commands). UNVERIFIED (network).
- `install-curl.sh`: downloads a release and writes `~/.local/bin` (README.md, Install). UNVERIFIED (writes outside the repo).
- `make install`: writes `~/.local/bin` (README.md, Install from source). UNVERIFIED (writes outside the repo).
