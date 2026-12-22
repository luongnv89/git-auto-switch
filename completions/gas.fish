# Fish completion for gas (git-auto-switch). Setup: gas completion --help

# __gas_words - the words before the cursor, from the command on: without gas
# itself and the global flag in front.
function __gas_words
    set -l words (commandline -opc)
    set -e words[1]
    while test "$words[1]" = --no-color
        set -e words[1]
    end
    for word in $words
        printf '%s\n' $word
    end
end

function __gas_needs_command
    set -l words (__gas_words)
    test (count $words) -eq 0
end

# __gas_command_is <name>... - the command is one of the names.
function __gas_command_is
    set -l words (__gas_words)
    test (count $words) -gt 0; and contains -- $words[1] $argv
end

# __gas_needs_argument <name>... - the same, and it has no argument yet.
function __gas_needs_argument
    __gas_command_is $argv; or return 1
    set -l words (__gas_words)
    set -e words[1]
    set -l is_value 0
    for word in $words
        if test $is_value -eq 1
            set is_value 0
        else if __gas_command_is update; and contains -- $word --name --git-name --git-email --add-workspace --remove-workspace
            set is_value 1
        else
            string match -q -- '-*' $word; or return 1
        end
    end
end

# __gas_account_ids - one id per line; nothing without jq or a readable
# config. config.json is plain data: an id outside the charset that gas
# accepts could hold shell syntax, and is left out.
function __gas_account_ids
    set -l config "$HOME/.git-auto-switch/config.json"
    test -r "$config"; and type -q jq; or return 0
    jq -r '.accounts[]?.id? | strings
        | select(test("[^a-zA-Z0-9_-]|^[^a-zA-Z]|^$") | not)' "$config" 2>/dev/null
end

function __gas_commands
    printf '%s\t%s\n' \
        init 'First-time setup' \
        add 'Add a new account' \
        update 'Change an account' \
        remove 'Remove an account' \
        list 'List all configured accounts' \
        apply 'Apply the configuration, or one account to this repository' \
        validate 'Check the configuration for issues' \
        audit 'Audit repositories for identity mismatches' \
        current 'Show the active account for this directory' \
        completion 'Print a shell completion script' \
        help 'Show the help, or the help of one command' \
        version 'Show version information'
end

complete -c git-auto-switch -w gas
complete -c gas -f
complete -c gas -s h -l help -d 'Show help'
complete -c gas -n __gas_needs_command -l no-color -d 'Never write color escape codes'
complete -c gas -n __gas_needs_command -s v -l version -d 'Show version information'
complete -c gas -n __gas_needs_command -a '(__gas_commands)'
complete -c gas -n '__gas_needs_argument help' -a '(__gas_commands)'
complete -c gas -n '__gas_needs_argument completion' -a 'bash zsh fish' -d Shell
complete -c gas -n '__gas_needs_argument update remove apply' -a '(__gas_account_ids)' -d 'Account id'

# The flags must match the ones parse_flags accepts (test/completion.bats).
complete -c gas -n '__gas_command_is list ls current whoami validate check audit' -l json -d 'Print one JSON document'
complete -c gas -n '__gas_command_is apply validate check' -s y -l yes -d 'Never pause for confirmation'
complete -c gas -n '__gas_command_is apply validate check' -l no-prompt -d 'Never ask'
complete -c gas -n '__gas_command_is apply' -l no-passphrase -d 'Allow generating an unencrypted SSH key'
complete -c gas -n '__gas_command_is apply' -l dry-run -d 'Preview the changes'
complete -c gas -n '__gas_command_is validate check' -l check-ssh -d 'Test the SSH connections without asking'
complete -c gas -n '__gas_command_is audit' -s f -l fix -d 'Fix the issues found'
complete -c gas -n '__gas_command_is update' -l name -x -d 'Rename the account'
complete -c gas -n '__gas_command_is update' -l git-name -x -d 'Set the Git user.name'
complete -c gas -n '__gas_command_is update' -l git-email -x -d 'Set the Git user.email'
complete -c gas -n '__gas_command_is update' -l add-workspace -x -a '(__fish_complete_directories)' -d 'Add a workspace'
complete -c gas -n '__gas_command_is update' -l remove-workspace -x -a '(__fish_complete_directories)' -d 'Remove a workspace'
