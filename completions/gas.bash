# shellcheck shell=bash
# Bash completion for gas (git-auto-switch). Setup: gas completion --help
# Runs in the user's own shell, so it must work in Bash 3.2 (macOS), under
# `set -u`, and without printing anything.

# _gas_account_ids - prints one account id per line; nothing without jq or a
# readable config. config.json is plain data: an id outside the charset that
# gas accepts could hold shell syntax, and is left out.
_gas_account_ids() {
  local config="${HOME:-}/.git-auto-switch/config.json"
  if [[ ! -r "$config" ]] || ! command -v jq >/dev/null 2>&1; then
    return 0
  fi
  jq -r '.accounts[]?.id? | strings
    | select(test("[^a-zA-Z0-9_-]|^[^a-zA-Z]|^$") | not)' "$config" 2>/dev/null || return 0
}

_gas() {
  local cur="${COMP_WORDS[COMP_CWORD]}"
  local commands="init add update remove list apply validate audit current completion help version"
  local command="" argument="" flags="" values="" option="" i candidate
  COMPREPLY=()

  # The first word that is not the global flag is the command; the first
  # non-flag word after it is its argument. `option` is the last word when it is
  # an option that takes a value, and that value is not an argument.
  for ((i = 1; i < COMP_CWORD; i++)); do
    if [[ -z "$command" ]]; then
      if [[ "${COMP_WORDS[i]}" != "--no-color" ]]; then
        command="${COMP_WORDS[i]}"
      fi
    elif [[ -n "$option" ]]; then
      option=""
      # Bash 4+ splits an unquoted value at '@' (COMP_WORDBREAKS): name, @,
      # domain. With the cursor still in that value there is nothing to offer.
      while [[ "${COMP_WORDS[i]}" == "@" || "${COMP_WORDS[i + 1]}" == "@" ]]; do
        i=$((i + 1))
        if ((i == COMP_CWORD)); then
          return 0
        fi
      done
    else
      case "$command ${COMP_WORDS[i]}" in
        "update --name"|"update --git-name"|"update --git-email"|"update --add-workspace"|"update --remove-workspace")
          option="${COMP_WORDS[i]}"
          ;;
        *" -"*) ;;
        *) argument="${COMP_WORDS[i]}" ;;
      esac
    fi
  done

  if [[ -n "$option" ]]; then
    if [[ "$option" == *-workspace ]]; then
      # Bash 3.2 has no compopt; there, a folder gets no trailing slash.
      compopt -o filenames 2>/dev/null || true
      while IFS= read -r candidate; do
        if [[ -n "$candidate" ]]; then
          COMPREPLY+=("$candidate")
        fi
      done <<< "$(compgen -d -- "$cur")"
    fi
    return 0
  fi

  # The flags must match the ones parse_flags accepts (test/completion.bats).
  case "$command" in
    "") flags="--no-color --help --version"; values="$commands" ;;
    init|add|version) flags="--help" ;;
    list|ls|current|whoami) flags="--json --help" ;;
    audit) flags="--fix --json --help" ;;
    validate|check) flags="--check-ssh --yes --no-prompt --json --help" ;;
    apply) flags="--yes --no-prompt --no-passphrase --dry-run --help" ;;
    update) flags="--name --git-name --git-email --add-workspace --remove-workspace --help" ;;
    remove|help|completion) flags="--help" ;;
  esac
  if [[ -z "$argument" ]]; then
    case "$command" in
      update|remove|apply)
        # Asked for only when needed: this one starts jq.
        if [[ "$cur" != -* ]]; then
          values="$(_gas_account_ids)"
        fi
        ;;
      help) values="$commands" ;;
      completion) values="bash zsh fish" ;;
    esac
  fi
  if [[ "$cur" == -* ]]; then
    values="$flags"
  fi

  # Compared as plain text: `compgen -W` would expand $(...) in a value.
  while IFS= read -r candidate; do
    if [[ -n "$candidate" && "$candidate" == "$cur"* ]]; then
      COMPREPLY+=("$candidate")
    fi
  done <<< "${values// /$'\n'}"
}

complete -F _gas gas git-auto-switch
