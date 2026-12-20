#!/usr/bin/env bash
# Core constants for git-auto-switch

# Version
readonly GAS_VERSION="0.3.0"

# Paths
readonly CONFIG_DIR="$HOME/.git-auto-switch"
readonly CONFIG_FILE="$CONFIG_DIR/config.json"
readonly BACKUP_DIR="$CONFIG_DIR/backup"
readonly HOOKS_DIR="$HOME/.git-hooks"

# Markers for managed config sections
readonly MARKER_START="# === GIT-AUTO-SWITCH MANAGED START ==="
readonly MARKER_END="# === GIT-AUTO-SWITCH MANAGED END ==="

# SSH config path
readonly SSH_CONFIG="$HOME/.ssh/config"

# Git config path
readonly GIT_CONFIG="$HOME/.gitconfig"

# Apply-flag globals (issue #110, F-CLEAN-003): named flags set once in
# cmd_apply and read by the applicators, replacing the "true"/"false"/
# "dry-run" string params formerly threaded through positional arguments.
# Not readonly — cmd_apply sets them per run. The :- form is the repo's
# set -u guard (safe on Bash 3.2) and preserves a value preset in the
# environment, e.g. the GAS_NO_PASSPHRASE=true test hook.
GAS_NO_PROMPT="${GAS_NO_PROMPT:-false}"
GAS_NO_PASSPHRASE="${GAS_NO_PASSPHRASE:-false}"
GAS_DRY_RUN="${GAS_DRY_RUN:-false}"

# Kept-block globals (issue #166): set to true by apply_ssh_config /
# apply_git_config when the user interactively declines the managed-block
# confirm, so print_summary reports that block as kept instead of updated.
# Reset to false at the top of every cmd_apply run, next to the GAS_REMOVED_*
# collectors. The :- form is the repo's set -u guard (Bash 3.2 safe).
GAS_SSH_BLOCK_KEPT="${GAS_SSH_BLOCK_KEPT:-false}"
GAS_GIT_BLOCK_KEPT="${GAS_GIT_BLOCK_KEPT:-false}"
