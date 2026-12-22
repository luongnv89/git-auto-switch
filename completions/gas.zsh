#compdef gas git-auto-switch
# Zsh completion for gas (git-auto-switch). Setup: gas completion --help
# Works as an autoloaded function (a file named _gas in $fpath) and through
# eval "$(gas completion zsh)" after compinit.

# _gas_accounts - offers the account ids; nothing without jq or a readable
# config. config.json is plain data: an id outside the charset that gas
# accepts could hold shell syntax, and is left out.
_gas_accounts() {
  local config="$HOME/.git-auto-switch/config.json"
  local -a ids expl
  [[ -r "$config" ]] && (( $+commands[jq] )) || return 1
  ids=(${(f)"$(jq -r '.accounts[]?.id? | strings
    | select(test("[^a-zA-Z0-9_-]|^[^a-zA-Z]|^$") | not)' "$config" 2>/dev/null)"})
  _wanted accounts expl 'account id' compadd -a ids
}

_gas_commands() {
  local -a commands
  commands=(
    'init:First-time setup'
    'add:Add a new account'
    'update:Change an account'
    'remove:Remove an account'
    'list:List all configured accounts'
    'apply:Apply the configuration, or one account to this repository'
    'validate:Check the configuration for issues'
    'audit:Audit repositories for identity mismatches'
    'current:Show the active account for this directory'
    'completion:Print a shell completion script'
    'help:Show the help, or the help of one command'
    'version:Show version information'
  )
  _describe -t commands 'gas command' commands
}

_gas() {
  local curcontext="$curcontext" state
  local -a line help
  typeset -A opt_args
  help=('(- *)'{-h,--help}'[Show help]')

  _arguments -C $help \
    '(- *)'{-v,--version}'[Show version information]' \
    '--no-color[Never write color escape codes]' \
    '(-): :_gas_commands' \
    '(-)*:: :->arguments' && return 0
  [[ "$state" == arguments ]] || return 1

  # The flags must match the ones parse_flags accepts (test/completion.bats).
  case "$words[1]" in
    init|add|version)
      _arguments $help
      ;;
    remove)
      _arguments $help '1: :_gas_accounts'
      ;;
    update)
      _arguments $help \
        '--name[Rename the account]:name:' \
        '--git-name[Set the Git user.name]:Git user.name:' \
        '--git-email[Set the Git user.email]:Git user.email:' \
        '*--add-workspace[Add a workspace]:folder:_files -/' \
        '*--remove-workspace[Remove a workspace]:folder:_files -/' \
        '1: :_gas_accounts'
      ;;
    list|ls|current|whoami)
      _arguments $help '--json[Print one JSON document]'
      ;;
    apply)
      _arguments $help \
        '(-y --yes)'{-y,--yes}'[Never pause for confirmation]' \
        '--no-prompt[Same as --yes]' \
        '--no-passphrase[Allow generating an unencrypted SSH key]' \
        '--dry-run[Preview the changes]' \
        '1: :_gas_accounts'
      ;;
    validate|check)
      _arguments $help \
        '--check-ssh[Test the SSH connections without asking]' \
        '(-y --yes)'{-y,--yes}'[Answer yes to optional questions]' \
        '--no-prompt[Skip the optional checks]' \
        '--json[Print one JSON document]'
      ;;
    audit)
      _arguments $help \
        '(-f --fix)'{-f,--fix}'[Fix the issues found]' \
        '--json[Print one JSON document]'
      ;;
    completion)
      _arguments $help '1:shell:(bash zsh fish)'
      ;;
    help)
      _arguments $help '1: :_gas_commands'
      ;;
  esac
}

if [[ "${funcstack[1]}" == _gas ]]; then
  _gas "$@"
elif (( $+functions[compdef] )); then
  compdef _gas gas git-auto-switch
fi
