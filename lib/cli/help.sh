#!/usr/bin/env bash
# Help and version display

show_version() {
  echo "git-auto-switch version $GAS_VERSION"
}

show_help() {
  cat <<EOF
git-auto-switch - Manage multiple GitHub accounts with automatic identity switching

USAGE:
  git-auto-switch [--no-color] <command> [options]
  gas [--no-color] <command> [options]

GLOBAL OPTIONS:
  --no-color  Never write color escape codes (same as NO_COLOR=1).
              Color is also off when output is piped or TERM=dumb;
              FORCE_COLOR=1 turns it on anyway, NO_COLOR wins over it.

COMMANDS:
  init        Initialize configuration (first-time setup)
  add         Add a new account
  remove [id] Remove an account (interactive if no ID provided)
  list        List all configured accounts
  apply [id]  Apply configuration to system (no id) or a single account
              to the current repository (id or ssh_alias given).
              Options: --yes, --no-prompt (never pause for confirmation),
              --no-passphrase (allow generating unencrypted SSH keys;
              default prompts for a key passphrase; an empty answer
              asks to confirm an unencrypted key),
              --dry-run (preview remote changes without applying them)
  validate    Validate configuration and check for issues.
              Options: --check-ssh (run SSH tests without prompting),
              --yes (assume yes), --no-prompt (skip optional checks)
  audit       Audit repositories for identity mismatches (--fix to auto-fix)
  current     Show current active account for this directory
  help        Show this help message
  version     Show version information

EXAMPLES:
  # First-time setup
  git-auto-switch init

  # Add a new account
  git-auto-switch add

  # Remove an account
  git-auto-switch remove personal

  # List all accounts
  git-auto-switch list

  # Apply configuration after changes (system-wide)
  git-auto-switch apply

  # Preview remote changes without applying them
  git-auto-switch apply --dry-run

  # Apply a specific account to the current repository only
  # (argument may be the account id or its ssh_alias)
  cd ~/some/repo
  git-auto-switch apply gh-work

  # Check for issues
  git-auto-switch validate

  # Audit repositories
  git-auto-switch audit

  # Audit and fix issues
  git-auto-switch audit --fix

  # Show current active account
  git-auto-switch current

CONFIG FILE:
  $CONFIG_FILE

DOCUMENTATION:
  https://github.com/luongnv89/git-auto-switch

EOF
}
