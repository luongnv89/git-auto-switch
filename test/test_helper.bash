#!/usr/bin/env bash

# run_gas uses `run --separate-stderr`.
bats_require_minimum_version 1.5.0

# Set up test environment
setup() {
  # Create temporary directory for each test. Use its physical path: on macOS
  # mktemp answers below /var, a symlink, and Git matches includeIf against the
  # physical path.
  TEST_TEMP_DIR="$(cd "$(mktemp -d)" && pwd -P)"
  export HOME="$TEST_TEMP_DIR/home"
  mkdir -p "$HOME/.ssh"
  mkdir -p "$HOME/workspace"
  mkdir -p "$HOME/.git-auto-switch"

  # The remote access probe (issue #74) shells out to ssh; bats runs offline,
  # so it is disabled here. Tests that exercise the probe enable it
  # explicitly with a stubbed git/ssh (see remotes.bats).
  export GAS_REMOTE_ACCESS_CHECK=false

  # Flag globals (issue #110): reset per test so an explicit set in one test
  # never leaks into the next — constants.sh defaults apply only when unset.
  GAS_NO_PROMPT=false
  GAS_NO_PASSPHRASE=false
  GAS_DRY_RUN=false
  GAS_NO_COLOR=false
  GAS_JSON=false
  # Style inputs (issue #213): a FORCE_COLOR/NO_COLOR set in the CI
  # environment must not color, or strip, the output tests assert on.
  unset FORCE_COLOR NO_COLOR

  # Source the project
  PROJECT_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  export PROJECT_ROOT

  # Source core modules
  source "$PROJECT_ROOT/lib/core/constants.sh"
  source "$PROJECT_ROOT/lib/core/style.sh"
  source "$PROJECT_ROOT/lib/core/render_text.sh"
  source "$PROJECT_ROOT/lib/core/render.sh"
  source "$PROJECT_ROOT/lib/core/logger.sh"
  source "$PROJECT_ROOT/lib/core/utils.sh"

  # Source state modules
  source "$PROJECT_ROOT/lib/state/state.sh"
  source "$PROJECT_ROOT/lib/state/account.sh"
  source "$PROJECT_ROOT/lib/state/account_prompt.sh"
  source "$PROJECT_ROOT/lib/state/account_fix_menu.sh"

  # Source generators
  source "$PROJECT_ROOT/lib/generators/ssh_config.sh"
  source "$PROJECT_ROOT/lib/generators/git_config.sh"
  source "$PROJECT_ROOT/lib/generators/hooks.sh"

  # Source applicators
  source "$PROJECT_ROOT/lib/applicators/ssh.sh"
  source "$PROJECT_ROOT/lib/applicators/git.sh"
  source "$PROJECT_ROOT/lib/applicators/hooks.sh"
  source "$PROJECT_ROOT/lib/applicators/remotes.sh"
}

teardown() {
  # Clean up temp directory
  if [[ -n "$TEST_TEMP_DIR" && -d "$TEST_TEMP_DIR" ]]; then
    rm -rf "$TEST_TEMP_DIR"
  fi
}

# run_gas [ARGS...] — run the real CLI (its own set -euo pipefail) with stdin
# at /dev/null. Sets $status, $output (stdout only) and $stderr. The CPU limit
# ends a command that loops on the empty stdin, as the init/add wizard did
# (issue #226), so a regression fails the test instead of hanging the suite.
run_gas() {
  run_gas_input "" "$@"
}

# run_gas_input INPUT [ARGS...] — run_gas with INPUT, a printf format, on stdin.
run_gas_input() {
  local input="$1"
  shift
  # shellcheck disable=SC2059 # INPUT is the format
  run --separate-stderr bash -c 'ulimit -t 5; exec bash "$0" "$@"' \
    "$PROJECT_ROOT/git-auto-switch" "$@" < <(printf "$input")
}

# assert_usage_error <command> <message> — the last run_gas exited 2 with the
# message and the command's hint on stderr, and nothing on stdout.
assert_usage_error() {
  [ "$status" -eq 2 ] &&
    [ -z "$output" ] &&
    [[ "$stderr" == *"error: $2"* ]] &&
    [[ "$stderr" == *"hint: run 'gas $1 --help' for usage"* ]]
}

# Portable file-mode query: GNU stat (-c, Linux) first, BSD stat (-f,
# macOS) fallback. Order matters: on GNU, `-f` means --file-system, so
# `stat -f '%Lp' file` treats the format as an operand and dumps a
# multi-line filesystem report to stdout before the fallback ever runs.
file_mode() {
  stat -c '%a' "$1" 2>/dev/null || stat -f '%Lp' "$1"
}

# Name-bound account-object builder for add_account fixtures (issue #109):
# every value is bound to its field name at the call site, so a fixture can
# never silently misorder positional parameters, and a field left unbound is
# a jq compile error that fails the fixture loudly instead of writing a wrong
# field. Usage: account_json --arg id "work" --arg name "Work" ...
account_json() {
  jq -nc "$@" '{
    id: $id,
    name: $name,
    ssh_alias: $ssh_alias,
    ssh_key_path: $ssh_key_path,
    workspaces: $workspaces,
    git_name: $git_name,
    git_email: $git_email
  }'
}

# Helper to create a test state
create_test_state() {
  init_state
  add_account "$(account_json \
    --arg id "personal" --arg name "Personal" --arg ssh_alias "gh-personal" \
    --arg ssh_key_path "$HOME/.ssh/id_personal" \
    --argjson workspaces '["'"$HOME"'/workspace/personal"]' \
    --arg git_name "John Doe" --arg git_email "john@personal.com")"
}

# Instrument find(1) via a PATH stub that logs every invocation before
# delegating to the real binary — the instrumented walk count used by the
# F-PERF-002 repository-scan cache tests.
setup_find_stub() {
  STUB_BIN="$TEST_TEMP_DIR/stubbin"
  FIND_CALLS_LOG="$TEST_TEMP_DIR/find-calls.log"
  mkdir -p "$STUB_BIN"
  local real_find
  real_find="$(command -v find)"
  cat > "$STUB_BIN/find" <<EOF
#!/usr/bin/env bash
echo "find \$@" >> "$FIND_CALLS_LOG"
exec "$real_find" "\$@"
EOF
  chmod +x "$STUB_BIN/find"
}

find_call_count() {
  if [[ -f "$FIND_CALLS_LOG" ]]; then
    wc -l < "$FIND_CALLS_LOG" | tr -d ' '
  else
    echo 0
  fi
}

# Instrument jq(1) via a PATH stub that logs every invocation and marks the
# shared account projection before delegating to the real binary. The log path
# is baked into the stub at creation time (unescaped in the heredoc, the same
# pattern as setup_find_stub), so the stub logs even when the caller never
# exports JQ_CALLS_LOG or passes it through env (issue #150).
setup_jq_stub() {
  STUB_BIN="$TEST_TEMP_DIR/stubbin"
  JQ_CALLS_LOG="$TEST_TEMP_DIR/jq-calls.log"
  mkdir -p "$STUB_BIN"
  local real_jq
  real_jq="$(command -v jq)"
  cat > "$STUB_BIN/jq" <<EOF
#!/usr/bin/env bash
{
  printf 'call'
  for arg in "\$@"; do
    case "\$arg" in
      *'.id, .name, .ssh_alias, .ssh_key_path, .git_name, .git_email'*)
        printf ' projection'
        break
        ;;
    esac
  done
  printf '\n'
} >> "$JQ_CALLS_LOG"
exec "$real_jq" "\$@"
EOF
  chmod +x "$STUB_BIN/jq"
}

jq_call_count() {
  if [[ -f "$JQ_CALLS_LOG" ]]; then
    wc -l < "$JQ_CALLS_LOG" | tr -d ' '
  else
    echo 0
  fi
}

jq_projection_count() {
  if [[ -f "$JQ_CALLS_LOG" ]]; then
    grep -c ' projection$' "$JQ_CALLS_LOG" || true
  else
    echo 0
  fi
}

# Stub git so `ls-remote` is answered by the stub (offline) while every other
# git call delegates to the real binary. GIT_STUB_LS_REMOTE_RC controls the exit
# code, GIT_STUB_LS_REMOTE_ERR the captured stderr (used to classify the
# probe outcome); GIT_STUB_LOG records the invocation incl. GIT_SSH_COMMAND.
setup_git_ls_remote_stub() {
  GIT_STUB_BIN="$TEST_TEMP_DIR/gitstub"
  GIT_STUB_LOG="$TEST_TEMP_DIR/git-stub.log"
  mkdir -p "$GIT_STUB_BIN"
  touch "$GIT_STUB_LOG"
  local real_git
  real_git="$(command -v git)"
  cat > "$GIT_STUB_BIN/git" <<STUBEOF
#!/usr/bin/env bash
if [[ "\$1" == "ls-remote" ]]; then
  echo "ls-remote url=\$2 GIT_SSH_COMMAND=\$GIT_SSH_COMMAND" >> "$GIT_STUB_LOG"
  if [[ -n "\${GIT_STUB_LS_REMOTE_ERR:-}" ]]; then
    echo "\$GIT_STUB_LS_REMOTE_ERR" >&2
  fi
  exit "\${GIT_STUB_LS_REMOTE_RC:-0}"
fi
exec "$real_git" "\$@"
STUBEOF
  chmod +x "$GIT_STUB_BIN/git"
}

# Variant of setup_git_ls_remote_stub with a configurable delay (simulated
# RTT, GIT_STUB_SLEEP) and an optional per-URL denial rule (GIT_STUB_FAIL_URL:
# matching ls-remote URLs exit 128 with 'Repository not found').
setup_git_ls_remote_sleep_stub() {
  setup_git_ls_remote_stub
  local real_git
  real_git="$(command -v git)"
  cat > "$GIT_STUB_BIN/git" <<STUBEOF
#!/usr/bin/env bash
if [[ "\$1" == "ls-remote" ]]; then
  echo "ls-remote url=\$2" >> "$GIT_STUB_LOG"
  sleep "\${GIT_STUB_SLEEP:-0}"
  if [[ -n "\${GIT_STUB_FAIL_URL:-}" && "\$2" == *"\${GIT_STUB_FAIL_URL}"* ]]; then
    echo "remote: Repository not found." >&2
    exit 128
  fi
  exit "\${GIT_STUB_LS_REMOTE_RC:-0}"
fi
exec "$real_git" "\$@"
STUBEOF
  chmod +x "$GIT_STUB_BIN/git"
}

ls_remote_call_count() {
  if [[ -f "$GIT_STUB_LOG" ]]; then
    grep -c '^ls-remote ' "$GIT_STUB_LOG" || true
  else
    echo 0
  fi
}

# Pre-seed known_hosts with a pinned github.com entry so the probe does not
# shell out to ssh-keyscan.
seed_known_hosts() {
  printf 'github.com ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFakePinnedKeyForTests\n' \
    > "$HOME/.ssh/known_hosts"
}

# assert_completes_within SECONDS CMD [ARGS...]
# Runs CMD with whatever stdin the caller redirected, and fails (rc 1) if it
# is still running after SECONDS — the regression guard for prompts that
# block on a non-TTY stdin. The command's own exit code is ignored; pair it
# with an output/status assertion elsewhere if that matters.
assert_completes_within() {
  local limit="$1"
  shift
  local donef="$TEST_TEMP_DIR/assert_done.$RANDOM$RANDOM"
  ( "$@" >/dev/null 2>&1; : > "$donef" ) &
  local pid=$!
  local waited=0
  local max=$((limit * 10))
  while [[ ! -f "$donef" ]]; do
    if ((waited >= max)); then
      kill "$pid" 2>/dev/null
      wait "$pid" 2>/dev/null
      rm -f "$donef"
      return 1
    fi
    sleep 0.1
    ((waited++))
  done
  wait "$pid" 2>/dev/null
  rm -f "$donef"
  return 0
}

# run_pty INPUT_FILE CMD [ARGS...] — run CMD under a real pseudo-terminal
# with INPUT_FILE fed to its stdin, so TTY-guarded prompts (-t 0) fire.
# Prints the child's combined output (CR stripped) on stdout and returns the
# child's exit status; returns 127 when no PTY driver is available so the
# caller can skip (issue #166 — the managed-block confirms are unreachable
# from plain bats fixtures, which never have a TTY).
#
# The driver is python3's stdlib pty module: identical on the macOS and Linux
# CI legs (both set up python3), unlike script(1), whose flags differ between
# BSD and util-linux. The input is written up front — the tty line discipline
# buffers it until the child's read — and the read loop drains output so the
# child never blocks on a full pty buffer.
run_pty() {
  local input_file="$1"
  shift
  command -v python3 >/dev/null 2>&1 || return 127
  python3 - "$input_file" "$@" <<'PTY_EOF'
import os, pty, select, signal, sys, termios

input_path = sys.argv[1]
cmd = sys.argv[2:]
with open(input_path, "rb") as f:
    data = f.read()

pid, fd = pty.fork()
if pid == 0:
    os.execvp(cmd[0], cmd)

# A prompt without an answer waits forever: a terminal has no end of input.
signal.alarm(60)
os.set_blocking(fd, False)
# In line mode macOS drops all input after 1024 bytes. Hold longer input until
# the program (zsh) turns line mode off, and read its output while writing.
hold = len(data) > 1000
out = b""
while True:
    if hold:
        hold = bool(termios.tcgetattr(fd)[3] & termios.ICANON)
    readable, writable, _ = select.select(
        [fd], [fd] if data and not hold else [], [], 0.05 if hold else None)
    if writable:
        try:
            data = data[os.write(fd, data[:512]):]
        except BlockingIOError:
            pass
        except OSError:
            data = b""
    if not readable:
        continue
    try:
        chunk = os.read(fd, 4096)
    except BlockingIOError:
        continue
    except OSError:
        # Linux raises EIO once the child exits and the slave side closes.
        break
    if not chunk:
        break
    out += chunk
_, status = os.waitpid(pid, 0)
sys.stdout.buffer.write(out.replace(b"\r\n", b"\n").replace(b"\r", b"\n"))
if os.WIFEXITED(status):
    sys.exit(os.WEXITSTATUS(status))
sys.exit(128 + os.WTERMSIG(status))
PTY_EOF
}
