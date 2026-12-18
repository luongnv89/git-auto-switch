#!/usr/bin/env bash
# Bootstrap detection: OS and package-manager detection, the dependency
# checks (including the bash version floor) and the system-status report.
# Sourced by lib/bootstrap.sh; prints through the print_* helpers in
# lib/bootstrap_output.sh and reads the constants defined in lib/bootstrap.sh.

# ============================================================================
# System detection
# ============================================================================

detect_os() {
  case "$(uname -s)" in
    Darwin*) echo "macos" ;;
    Linux*)
      if [[ -f /etc/debian_version ]]; then
        echo "debian"
      elif [[ -f /etc/redhat-release ]]; then
        echo "redhat"
      elif [[ -f /etc/arch-release ]]; then
        echo "arch"
      elif [[ -f /etc/alpine-release ]]; then
        echo "alpine"
      else
        echo "linux"
      fi
      ;;
    *) echo "unknown" ;;
  esac
}

detect_package_manager() {
  local os="$1"
  case "$os" in
    macos)
      if command -v brew &> /dev/null; then
        echo "brew"
      else
        echo "none"
      fi
      ;;
    debian) echo "apt" ;;
    redhat)
      if command -v dnf &> /dev/null; then
        echo "dnf"
      else
        echo "yum"
      fi
      ;;
    arch)   echo "pacman" ;;
    alpine) echo "apk" ;;
    *)      echo "none" ;;
  esac
}

get_os_display_name() {
  local os="$1"
  case "$os" in
    macos)  echo "macOS" ;;
    debian) echo "Debian/Ubuntu" ;;
    redhat) echo "RHEL/CentOS/Fedora" ;;
    arch)   echo "Arch Linux" ;;
    alpine) echo "Alpine Linux" ;;
    linux)  echo "Linux" ;;
    *)      echo "$os" ;;
  esac
}

# ============================================================================
# Dependency checking
# ============================================================================

check_command() {
  command -v "$1" &> /dev/null
}

get_version() {
  local cmd="$1"
  case "$cmd" in
    git)
      git --version 2>/dev/null | awk '{print $3}' || echo "unknown"
      ;;
    jq)
      jq --version 2>/dev/null | sed 's/jq-//' || echo "unknown"
      ;;
    *)
      echo "unknown"
      ;;
  esac
}

# This script runs in bash, so the runtime check is the version floor.
bash_version_ok() {
  [[ "${BASH_VERSINFO[0]:-0}" -ge 3 ]]
}

get_missing_deps() {
  local missing=()
  local dep
  for dep in "${REQUIRED_DEPS[@]}"; do
    if ! check_command "$dep"; then
      missing+=("$dep")
    fi
  done
  # bash 3.2 (the project floor) treats "${arr[*]}" on an empty array as an
  # unbound variable under set -u — keep the :- default so the all-present
  # fast path stays clean.
  echo "${missing[*]:-}"
}

print_system_status() {
  print_section "System Status"

  local os
  os=$(detect_os)
  local pkg_manager
  pkg_manager=$(detect_package_manager "$os")

  echo -e "  ${BOLD}Operating System:${NC} $(get_os_display_name "$os")"
  echo -e "  ${BOLD}Package Manager:${NC}  $pkg_manager"
  echo ""

  echo -e "  ${BOLD}Required Dependencies:${NC}"
  echo ""

  # Bash (the bootstrap is already running under it — only the floor can fail)
  local bash_version="${BASH_VERSINFO[0]:-?}.${BASH_VERSINFO[1]:-?}"
  if bash_version_ok; then
    echo -e "    ${CHECK} bash     ${DIM}v$bash_version (required: 3.2+)${NC}"
  else
    echo -e "    ${CROSS} bash     ${DIM}v$bash_version (required: 3.2+)${NC}"
  fi

  # Git
  if check_command git; then
    echo -e "    ${CHECK} git      ${DIM}v$(get_version git) (required: 2.13+)${NC}"
  else
    echo -e "    ${CROSS} git      ${DIM}not installed (required: 2.13+)${NC}"
  fi

  # jq
  if check_command jq; then
    echo -e "    ${CHECK} jq       ${DIM}v$(get_version jq)${NC}"
  else
    echo -e "    ${CROSS} jq       ${DIM}not installed${NC}"
  fi

  echo ""
}
