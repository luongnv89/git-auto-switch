#!/usr/bin/env bash
#
# git-auto-switch launcher bootstrap — entry point and orchestration
#
# The bootstrap is split into single-responsibility modules, all sourced
# from this file so every entry point keeps one path in
# (F-CLEAN-002, F-DEAD-002, F-DEAD-004):
#
#   lib/bootstrap.sh           this file: shared constants, the
#                              ensure_dependencies orchestration and main
#   lib/bootstrap_output.sh    the print_* banners and step lines
#   lib/bootstrap_detect.sh    OS / package-manager / dependency detection
#   lib/bootstrap_install.sh   the dependency install flows and summary
#
# Shared by every entry point:
#
#   bin/git-auto-switch.js    (npm install -g)  → bash lib/bootstrap.sh --target …
#   git_auto_switch/cli.py    (pip install)     → bash lib/bootstrap.sh --target …
#   install-curl.sh           (curl installer)  → bash lib/bootstrap.sh --ensure
#
# The Node and Python launchers stay thin: they locate the bash CLI, hand it
# to this script, and this script guarantees the runtime dependencies before
# exec'ing it. install-curl.sh cannot source repo files before download, so it
# invokes the extracted copy of this script to ensure dependencies instead.
#
# Usage:
#   bootstrap.sh --target <git-auto-switch> [args...]   ensure deps, exec the CLI
#   bootstrap.sh --ensure                               ensure deps only, exit
#
# Environment:
#   AUTO_INSTALL=true        install missing dependencies without prompting
#   GAS_SOURCE_ONLY=true     source this file for its helpers (tests)
#
# Exit codes: 0 ready / 1 failed / 2 cancelled by the user at the plan prompt.

set -euo pipefail

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
BOLD='\033[1m'
DIM='\033[2m'
NC='\033[0m' # No Color

# Symbols
CHECK="${GREEN}✓${NC}"
CROSS="${RED}✗${NC}"
ARROW="${BLUE}→${NC}"
WARN="${YELLOW}!${NC}"

AUTO_INSTALL="${AUTO_INSTALL:-false}"

# Runtime dependencies of the git-auto-switch CLI. bash is implied: this
# script cannot run without it (see bash_version_ok for the 3.2+ floor).
REQUIRED_DEPS=("git" "jq")

HOMEBREW_INSTALL_URL="https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh"

# Sibling modules, sourced here so every invocation — the npm and pip
# launchers, install-curl.sh's extracted tree, tests under GAS_SOURCE_ONLY —
# gets the whole family from this one path. Every one of those runs with the
# full lib/ directory present next to this script.
_BOOTSTRAP_LIB_DIR="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$_BOOTSTRAP_LIB_DIR/bootstrap_output.sh"
source "$_BOOTSTRAP_LIB_DIR/bootstrap_detect.sh"
source "$_BOOTSTRAP_LIB_DIR/bootstrap_install.sh"
unset _BOOTSTRAP_LIB_DIR

# ============================================================================
# Orchestration
# ============================================================================

# Ensure every runtime dependency is present; install what's missing.
# $1: context — "launcher" (default, prints the quick-start summary after a
#     successful install) or "installer" (neutral success line for
#     install-curl.sh, which prints its own summary later).
# Returns 0 ready, 1 failed, 2 cancelled by the user.
ensure_dependencies() {
  local context="${1:-launcher}"
  local missing
  missing="$(get_missing_deps)"

  if [[ -z "$missing" ]] && bash_version_ok; then
    if [[ "$context" == "installer" ]]; then
      print_success "All dependencies satisfied"
    fi
    return 0
  fi

  local deps=()
  if [[ -n "$missing" ]]; then
    read -ra deps <<< "$missing"
  fi

  local os pkg_manager
  os=$(detect_os)
  pkg_manager=$(detect_package_manager "$os")

  print_header
  print_system_status

  print_section "Installation Plan"

  echo -e "  ${BOLD}Actions to perform:${NC}"
  echo ""
  if ! bash_version_ok; then
    # bash itself is below the floor: nothing here can install it reliably.
    echo -e "    ${ARROW} Install bash 3.2+ using $pkg_manager"
  fi
  local dep
  if [[ ${#deps[@]} -gt 0 ]]; then
    for dep in "${deps[@]}"; do
      echo -e "    ${ARROW} Install $dep using $pkg_manager"
    done
  fi
  echo ""

  local response=""
  if [[ "$AUTO_INSTALL" == "true" ]]; then
    response="y"
  elif ! read -rp "  Proceed with installation? [Y/n] " response; then
    response="n"  # stdin closed (non-interactive): cancel rather than install
  fi
  if [[ "$response" =~ ^[Nn] ]]; then
    echo ""
    print_warn "Installation cancelled"
    return 2
  fi

  if ! bash_version_ok; then
    print_error "bash 3.2+ is required — please upgrade bash and retry"
    return 1
  fi

  if ! install_dependencies "$os" "$pkg_manager" "${deps[@]}"; then
    return 1
  fi

  # Verify installation
  local still_missing
  still_missing="$(get_missing_deps)"
  if [[ -n "$still_missing" ]]; then
    echo ""
    print_error "Dependencies still missing: $still_missing"
    return 1
  fi

  if [[ "$context" == "launcher" ]]; then
    print_success_summary
  else
    print_success "All dependencies satisfied"
  fi
  return 0
}

# ============================================================================
# Main
# ============================================================================

main() {
  case "${1:-}" in
    --ensure)
      shift
      ensure_dependencies installer || exit $?
      exit 0
      ;;
    --target)
      shift
      local target="${1:-}"
      if [[ -z "$target" ]]; then
        print_error "--target needs the path to the git-auto-switch script"
        exit 1
      fi
      shift
      if [[ ! -f "$target" ]]; then
        print_error "git-auto-switch script not found: $target"
        exit 1
      fi
      # `completion` only prints a file and usually runs from a shell startup
      # file, which would evaluate the install plan and stop at its prompt.
      local command="${1:-}"
      if [[ "$command" == "--no-color" ]]; then command="${2:-}"; fi
      if [[ "$command" == "completion" ]]; then
        exec bash "$target" "$@"
      fi
      local rc=0
      ensure_dependencies launcher || rc=$?
      case "$rc" in
        0) exec bash "$target" "$@" ;;
        2) exit 0 ;;  # cancelled: clean exit, the CLI does not run
        *) exit "$rc" ;;
      esac
      ;;
    --help|-h)
      echo "Usage: bootstrap.sh --target <git-auto-switch> [args...]"
      echo "       bootstrap.sh --ensure"
      echo ""
      echo "Ensures git-auto-switch runtime dependencies (git, jq), offering to"
      echo "install missing ones via the detected package manager."
      exit 0
      ;;
    *)
      print_error "Unknown argument: ${1:-} (try --help)"
      exit 1
      ;;
  esac
}

# GAS_SOURCE_ONLY=true lets tests source this file for its helpers without
# running main.
if [[ "${GAS_SOURCE_ONLY:-false}" != "true" ]]; then
  main "$@"
fi
