#!/usr/bin/env bash
# GitHub host-key trust anchors and known_hosts verification (issue #175
# split from lib/applicators/ssh.sh, F-CLEAN-004). Sourced by ssh.sh.

# GitHub's published SSH host-key fingerprints.
# Source: https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/githubs-ssh-key-fingerprints
# These constants are the trust anchor for ensure_github_known_hosts — they
# are never fetched over the network, so a MITM cannot feed us its own keys.
GAS_GITHUB_FINGERPRINT_RSA="SHA256:uNiVztksCsDhcc0u9e8BujQXVUpKZIDTMczCvj3tD2s"
GAS_GITHUB_FINGERPRINT_ECDSA="SHA256:p2QAMXNIC1TJYWeIOttrVc98/R1BUFWu3/LiyKgUfQM"
GAS_GITHUB_FINGERPRINT_ED25519="SHA256:+DiY3wvvV6TuJJhbpZisF/zLDA0zPMSvHdkr4UvCOqU"

# Known-good github.com host-key lines (same docs page as above).
gas_github_known_host_keys() {
  cat <<'EOF'
github.com ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl
github.com ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlzdHAyNTYAAABBBEmKSENjQEezOmxkZMy7opKgwFB9nkt5YRrYMjNuG5N87uRgg6CLrbo5wAdT/y6v0mKV0U2w0WZ2YB/++Tpockg=
github.com ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABgQCj7ndNxQowgcQnjshcLrqPEiiphnt+VTTvDP6mHBL9j1aNUkY4Ue1gvwnGLVlOhGeYrnZaMgRK6+PKCUXaDbC7qtbW8gIkhL7aGCsOr/C56SJMy/BCZfxd1nWzAOxSDPgVsmerOBYfNqltV9/hWCqBywINIR+5dIg6JTJ72pcEpEjcYgXkE2YEFXV1JHnsKgbLWNlhScqb2UmyRkQyytRLtL+38TGxkxCflmO+5Z8CSSNY7GidjMIZ7Q4zMjA2n1nGrlTDkzwDCsw+wqFPGQA179cnfGWOWRVruj16z6XyvxvjJwbz0wQZ75XK5tKSb7FNyeIEs4TT4jk+S4dhPeAUC5y+bDYirYgM4GC7uEnztnZyaVWQ7B381AK4Qdrwt51ZqExKbQpTUNn+EjqoTwvqNj4kqx5QUCI0ThS/YkOxJCXmPUWZbhjpCg56i+2aB6CmK2JGhn57K5mj0MNdBXA4/WnwH6XoPWJzK5Nyu2zB3nAZp+S5hpQs+p1vN1/wsjk=
EOF
}

# github_host_key_is_pinned <known_hosts_file> — is one of the published key
# lines above in the file verbatim? A hostname-only match without a published
# key does not count.
github_host_key_is_pinned() {
  local pin_entry
  while IFS= read -r pin_entry; do
    [[ -z "$pin_entry" ]] && continue
    if grep -qFx "$pin_entry" "$1" 2>/dev/null; then
      return 0
    fi
  done <<< "$(gas_github_known_host_keys)"
  return 1
}

# Verify github.com host keys against the published fingerprints above and
# record the verified keys in known_hosts. Aborts (non-zero) on mismatch.
# Never prompts — safe to call headless in CI. Honors GAS_SSH_KNOWN_HOSTS
# to override the known_hosts path (test hook).
ensure_github_known_hosts() {
  local known_hosts_file="${GAS_SSH_KNOWN_HOSTS:-$HOME/.ssh/known_hosts}"

  # Issue #127 (F-PERF-006): return early when any published key line is
  # already pinned verbatim, including after a partial verified scan. A
  # hostname-only match without a published key still needs verification.
  if github_host_key_is_pinned "$known_hosts_file"; then
    return 0
  fi
  local allowed
  allowed=$(gas_github_known_host_keys)

  local scan_output
  if ! scan_output=$(ssh-keyscan -t rsa,ecdsa,ed25519 github.com 2>/dev/null); then
    log_error "Could not retrieve github.com host keys (ssh-keyscan failed). Refusing to trust host keys blindly — aborting."
    return 1
  fi
  if [[ -z "$scan_output" ]]; then
    log_error "Empty ssh-keyscan result for github.com. Refusing to trust host keys blindly — aborting."
    return 1
  fi

  # Issue #127 (F-PERF-006): one awk pass over the scan output instead of two
  # awk + one grep fork per scanned line. The allowed keyblobs load once in
  # BEGIN and arrive as data (ENVIRON), never interpolated into the program
  # text. ENVIRON also preserves newlines on BSD awk, unlike a -v assignment.
  # Emits the same "github.com <keytype> <keyblob>" lines the old loop built.
  # ssh-keyscan format: <host> <keytype> <base64> [comment]
  local verified
  verified=$(GAS_GITHUB_ALLOWED_KEYS="$allowed" awk '
    BEGIN {
      n = split(ENVIRON["GAS_GITHUB_ALLOWED_KEYS"], rows, "\n")
      for (i = 1; i <= n; i++) {
        if (split(rows[i], f, " ") >= 3) good[f[3]] = 1
      }
    }
    /^[[:space:]]*#/ { next }   # comment line
    NF < 3 { next }             # blank or malformed line
    ($3 in good) { print "github.com " $2 " " $3 }
  ' <<< "$scan_output")

  if [[ -z "$verified" ]]; then
    log_error "github.com host key fingerprint mismatch! None of the scanned keys match GitHub's published fingerprints."
    log_error "Expected (https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/githubs-ssh-key-fingerprints):"
    log_error "  RSA:     $GAS_GITHUB_FINGERPRINT_RSA"
    log_error "  ECDSA:   $GAS_GITHUB_FINGERPRINT_ECDSA"
    log_error "  Ed25519: $GAS_GITHUB_FINGERPRINT_ED25519"
    log_error "Aborting — refusing to trust unverified host keys."
    return 1
  fi

  mkdir -p "$(dirname "$known_hosts_file")"
  touch "$known_hosts_file"
  chmod 600 "$known_hosts_file"

  local entry
  while IFS= read -r entry; do
    [[ -z "$entry" ]] && continue
    if ! grep -qF "$entry" "$known_hosts_file" 2>/dev/null; then
      echo "$entry" >> "$known_hosts_file"
    fi
  done <<< "$verified"

  log_success "Verified github.com host keys against published fingerprints"
}
