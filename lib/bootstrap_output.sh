#!/usr/bin/env bash
# Bootstrap output helpers: the banners, section headers and step/success/
# error lines every bootstrap module prints through. Sourced by
# lib/bootstrap.sh, which defines the color and symbol constants these
# helpers use before sourcing this file.

# ============================================================================
# Output helpers
# ============================================================================

print_header() {
  echo ""
  echo -e "${BOLD}╔════════════════════════════════════════════════════════════╗${NC}"
  echo -e "${BOLD}║            git-auto-switch                                 ║${NC}"
  echo -e "${BOLD}╚════════════════════════════════════════════════════════════╝${NC}"
}

print_section() {
  echo ""
  echo -e "${BOLD}${BLUE}━━━ $1 ━━━${NC}"
  echo ""
}

print_step() {
  echo -e "  ${ARROW} $1"
}

print_success() {
  echo -e "  ${CHECK} $1"
}

print_error() {
  echo -e "  ${CROSS} $1" >&2
}

print_warn() {
  echo -e "  ${WARN} $1"
}

print_info() {
  echo -e "  ${DIM}$1${NC}"
}
