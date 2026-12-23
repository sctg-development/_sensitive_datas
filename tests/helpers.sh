#!/bin/bash
#
# Helpers shared by the test files (sourced, never executed directly).
# Everything runs in throw-away directories with a sandboxed HOME: the real
# ~/.ssh, git config, age keys and GPG keyring are never touched.
#
# shellcheck disable=SC2034 # the variables are read by the files that source it

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FIXTURES="$REPO/tests/fixtures"
PASSPHRASE="compat-test-passphrase"   # the fixtures were encrypted with it
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# One download of age (about 20 MB) for the whole run, although every test
# project has its own HOME. The other variables could leak the real user's keys
# or settings into the tests, so they are cleared.
export XDG_CACHE_HOME="$WORK/cache"
unset XDG_CONFIG_HOME AGE_IDENTITY ACCEPT_RECIPIENTS SENSITIVE_DATAS_NO_DOWNLOAD BACKUP_DIR CRYPTOKEN PROJECT_ROOT

FAILED=0
pass() { echo "  ok   - $1"; }
skip() { echo "  skip - $1 ($2)"; }

# Windows (Git Bash) has no POSIX permissions and no real symlinks: the checks
# that depend on them are skipped there, everything else still runs.
case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*) IS_WINDOWS=1 ;;
    *) IS_WINDOWS=0 ;;
esac
fail() { echo "  FAIL - $1"; FAILED=$((FAILED + 1)); }

# check "<description>" <command...>: passes when the command succeeds.
check() {
    local label="$1"; shift
    if "$@" >/dev/null 2>&1; then pass "$label"; else fail "$label"; fi
}

# absent "<description>" "<text>" "<fixed string>": passes when the text does
# NOT contain the string.
absent() {
    if grep -qF -- "$3" <<<"$2"; then fail "$1"; else pass "$1"; fi
}

# mode_of <file>: octal permissions (GNU stat first, BSD/macOS stat second).
mode_of() {
    stat -c %a "$1" 2>/dev/null || stat -f %Lp "$1"
}

# check_mode600 "<description>" <file>: passes when the file is readable and
# writable by its owner only. Skipped on Windows.
check_mode600() {
    if [ "$IS_WINDOWS" -eq 1 ]; then skip "$1" "no POSIX permissions on Windows"
    elif [ "$(mode_of "$2")" = 600 ]; then pass "$1"
    else fail "$1"; fi
}

# new_project <name>: create a project with the toolkit scripts in
# _sensitive_datas/ (as a subtree would) and a sandboxed HOME. Sets PROJECT/HOME.
new_project() {
    PROJECT="$WORK/$1"
    HOME="$WORK/$1-home"
    mkdir -p "$PROJECT/_sensitive_datas" "$PROJECT/worker" "$HOME"
    cp "$REPO"/store_sensitive_datas "$REPO"/restore_sensitive_datas "$REPO"/init_sensitive_keys "$PROJECT/_sensitive_datas/"
    cp -R "$REPO/lib" "$PROJECT/_sensitive_datas/"
    git -C "$PROJECT" init -q
    export HOME PROJECT
}

# run_restore [passphrase]: run the CURRENT restore script against $PROJECT,
# output in $OUT, exit code in $RC. "" really means "no passphrase".
run_restore() {
    OUT="$(echo x | PROJECT_ROOT="$PROJECT" CRYPTOKEN="${1-$PASSPHRASE}" \
        "$PROJECT/_sensitive_datas/restore_sensitive_datas" 2>&1)"
    RC=$?
}

# run_store [VAR=value...]: run the CURRENT store script against $PROJECT with
# extra environment variables, without a terminal. Sets STORE_OUT and RC.
run_store() {
    STORE_OUT="$(cd "$PROJECT" && env PROJECT_ROOT="$PROJECT" "$@" \
        ./_sensitive_datas/store_sensitive_datas 2>&1 </dev/null)"
    RC=$?
}

# finish: print the summary and exit with the number of failures.
finish() {
    echo
    if [ "$FAILED" -eq 0 ]; then echo "All tests passed: $(basename "$0")"; else echo "$FAILED test(s) FAILED: $(basename "$0")"; fi
    exit "$FAILED"
}
