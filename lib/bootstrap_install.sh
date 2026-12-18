#!/usr/bin/env bash
# Bootstrap installation: the dependency install flows — the Homebrew
# bootstrap (download -> verify -> exec, F-SEC-001), the per-package install
# and the missing-deps loop — plus the post-install summary. Sourced by
# lib/bootstrap.sh; prints through the print_* helpers in
# lib/bootstrap_output.sh and reads the constants defined in lib/bootstrap.sh.

# ============================================================================
# Dependency installation
# ============================================================================

# Install Homebrew on macOS via download -> verify -> exec. The installer is
# saved to a temp file first and executed as a file argument to bash, so no
# network stream is ever piped into a shell (F-SEC-001).
install_homebrew() {
  print_step "Installing Homebrew..."
  print_info "Prefer the official instructions at https://brew.sh"
  local tmp_file
  tmp_file=$(mktemp)
  if ! curl -fsSL "$HOMEBREW_INSTALL_URL" -o "$tmp_file"; then
    print_error "Failed to download the Homebrew installer"
    rm -f "$tmp_file"
    return 1
  fi
  if [[ ! -s "$tmp_file" ]]; then
    print_error "Downloaded Homebrew installer is empty; refusing to run it"
    rm -f "$tmp_file"
    return 1
  fi
  if ! /bin/bash "$tmp_file"; then
    rm -f "$tmp_file"
    return 1
  fi
  rm -f "$tmp_file"

  # Add to PATH for the rest of this session
  if [[ -f /opt/homebrew/bin/brew ]]; then
    eval "$(/opt/homebrew/bin/brew shellenv)"
  elif [[ -f /usr/local/bin/brew ]]; then
    eval "$(/usr/local/bin/brew shellenv)"
  fi
  return 0
}

# Install a single package through the detected package manager.
install_package() {
  local pkg_manager="$1"
  local package="$2"
  print_step "Installing $package..."

  local rc=0
  case "$pkg_manager" in
    brew)   brew install "$package" || rc=$? ;;
    apt)
      sudo apt-get update -qq || rc=$?
      if [[ $rc -eq 0 ]]; then
        sudo apt-get install -y -qq "$package" || rc=$?
      fi
      ;;
    dnf)    sudo dnf install -y -q "$package" || rc=$? ;;
    yum)    sudo yum install -y -q "$package" || rc=$? ;;
    pacman) sudo pacman -S --noconfirm --quiet "$package" || rc=$? ;;
    apk)    sudo apk add --quiet "$package" || rc=$? ;;
    *)
      print_error "Unsupported package manager: $pkg_manager"
      return 1
      ;;
  esac

  if [[ $rc -ne 0 ]]; then
    print_error "Failed to install $package"
    return 1
  fi
  print_success "Installed $package"
  return 0
}

# Install the missing deps through the detected package manager. Returns
# 0 on success, 1 on failure (including a declined Homebrew offer).
install_dependencies() {
  local os="$1"
  local pkg_manager="$2"
  shift 2
  local deps=("$@")
  local dep

  # Contractually non-empty (ensure_dependencies only calls us with missing
  # deps), but guard anyway: empty "${arr[@]}" is an unbound error on bash 3.2.
  if [[ ${#deps[@]} -eq 0 ]]; then
    return 0
  fi

  print_section "Installing Dependencies"

  # Handle macOS without Homebrew
  if [[ "$os" == "macos" && "$pkg_manager" == "none" ]]; then
    print_warn "Homebrew not found"
    echo ""
    local response=""
    if [[ "$AUTO_INSTALL" == "true" ]]; then
      response="y"
    elif ! read -rp "  Install Homebrew? [Y/n] " response; then
      response="n"  # stdin closed (non-interactive): decline rather than install
    fi
    if [[ "$response" =~ ^[Nn] ]]; then
      print_error "Cannot install dependencies without Homebrew"
      echo ""
      echo "    Please install manually (see https://brew.sh):"
      echo "      /bin/bash -c \"\$(curl -fsSL $HOMEBREW_INSTALL_URL)\""
      for dep in "${deps[@]}"; do
        echo "      brew install $dep"
      done
      return 1
    fi
    if ! install_homebrew; then
      return 1
    fi
    pkg_manager="brew"
  fi

  if [[ "$pkg_manager" == "none" ]]; then
    print_error "No supported package manager found"
    echo ""
    echo "    Please install the following manually:"
    for dep in "${deps[@]}"; do
      echo "      - $dep"
    done
    return 1
  fi

  local installed=()
  for dep in "${deps[@]}"; do
    if install_package "$pkg_manager" "$dep"; then
      installed+=("$dep")
    else
      echo ""
      print_error "Failed to install all dependencies"
      return 1
    fi
  done

  echo ""
  print_success "All dependencies installed: ${installed[*]}"
  return 0
}

# ============================================================================
# Post-install summary
# ============================================================================

print_success_summary() {
  print_section "Ready to Use"

  echo -e "  ${CHECK} All dependencies satisfied"
  echo ""
  echo -e "  ${BOLD}Quick start:${NC}"
  echo ""
  echo "    gas init          # First-time setup"
  echo "    gas add           # Add a new GitHub account"
  echo "    gas --help        # Show all commands"
  echo ""
}
