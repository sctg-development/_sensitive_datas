#!/bin/bash
#
# Compatibility and regression tests for the toolkit.
#
# MAIN GUARANTEE: restore_sensitive_datas must always be able to restore a
# backup written by an older store_sensitive_datas (frozen in tests/fixtures/).
# The remaining tests cover the project-side file list of the current store.
#
# Usage: tests/compat.sh        (exit code 0 = all tests passed)
# Everything runs in throw-away directories with a sandboxed HOME: the real
# ~/.ssh, git config and GPG keyring are never touched.

set -u

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FIXTURES="$REPO/tests/fixtures"
PASSPHRASE="compat-test-passphrase"   # the fixtures were encrypted with it
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

FAILED=0
pass() { echo "  ok   - $1"; }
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

# new_project <name>: create a project with the toolkit scripts in
# _sensitive_datas/ (as a subtree would) and a sandboxed HOME. Sets PROJECT/HOME.
new_project() {
    PROJECT="$WORK/$1"
    HOME="$WORK/$1-home"
    mkdir -p "$PROJECT/_sensitive_datas" "$PROJECT/worker" "$HOME"
    cp "$REPO"/store_sensitive_datas "$REPO"/restore_sensitive_datas "$PROJECT/_sensitive_datas/"
    git -C "$PROJECT" init -q
    export HOME PROJECT
}

# run_restore: run the CURRENT restore script against $PROJECT, output in $OUT.
run_restore() {
    OUT="$(echo x | PROJECT_ROOT="$PROJECT" CRYPTOKEN="${1:-$PASSPHRASE}" \
        "$PROJECT/_sensitive_datas/restore_sensitive_datas" 2>&1)"
    RC=$?
}

echo "== restore: old backup in the historical location (_sensitive_datas/)"
new_project legacy-full
cp "$FIXTURES"/legacy-full/_sensitive_datas.tar.xz.* "$PROJECT/_sensitive_datas/"
run_restore
check "restore exits successfully"            test "$RC" -eq 0
check "integrity hash verified"               grep -q "Archive integrity verified" <<<"$OUT"
check "archive content listed"                grep -q "worker/.dev.vars" <<<"$OUT"
check "SSH private key restored"              grep -q "BEGIN OPENSSH PRIVATE KEY" "$HOME/.ssh/id_ed25519_fixture"
check "SSH public key restored"               test -s "$HOME/.ssh/id_ed25519_fixture.pub"
check "SSH private key mode is 600"           test "$(stat -c %a "$HOME/.ssh/id_ed25519_fixture" 2>/dev/null || stat -f %Lp "$HOME/.ssh/id_ed25519_fixture")" = 600
check "git core.sshCommand configured"        grep -q "id_ed25519_fixture" <<<"$(git -C "$PROJECT" config --local core.sshCommand)"

echo "== restore: old backup without .sha256 and without keys (first generation)"
new_project legacy-minimal
cp "$FIXTURES"/legacy-minimal/_sensitive_datas.tar.xz.enc "$PROJECT/_sensitive_datas/"
run_restore
check "restore exits successfully"            test "$RC" -eq 0
check "missing hash is only a warning"        grep -q "No integrity hash file found" <<<"$OUT"
check "archive content listed"                grep -q "worker/.dev.vars" <<<"$OUT"
check "no SSH key announced"                  grep -q "No SSH keys found in backup" <<<"$OUT"

echo "== restore: same backup moved to _sensitive_datas_project/"
new_project moved
mkdir -p "$PROJECT/_sensitive_datas_project"
cp "$FIXTURES"/legacy-full/_sensitive_datas.tar.xz.* "$PROJECT/_sensitive_datas_project/"
run_restore
check "restore exits successfully"            test "$RC" -eq 0
check "new location used"                     grep -q "Using archive directory: .*/_sensitive_datas_project" <<<"$OUT"
check "integrity hash verified"               grep -q "Archive integrity verified" <<<"$OUT"

echo "== restore: failures are reported"
new_project wrongkey
cp "$FIXTURES"/legacy-full/_sensitive_datas.tar.xz.* "$PROJECT/_sensitive_datas/"
run_restore "not-the-passphrase"
check "wrong passphrase exits non-zero"       test "$RC" -ne 0
check "wrong passphrase explained"            grep -q "Decryption failed" <<<"$OUT"
absent "passphrase never printed"             "$OUT" "not-the-passphrase"

echo "== store + restore round trip with files_to_backup.txt"
new_project roundtrip
echo "A=1" > "$PROJECT/worker/.dev.vars"          # built-in default entry: must be ignored
echo "B=2" > "$PROJECT/custom.env"
echo "C=3" > "$PROJECT/other.env"
mkdir -p "$PROJECT/_sensitive_datas_project"
printf '# list\r\n\r\n  custom.env  \r\nother.env\r\n' > "$PROJECT/_sensitive_datas_project/files_to_backup.txt"
STORE_OUT="$(cd "$PROJECT" && PROJECT_ROOT="$PROJECT" CRYPTOKEN="$PASSPHRASE" ./_sensitive_datas/store_sensitive_datas 2>&1)"
check "store succeeds"                        test -s "$PROJECT/_sensitive_datas_project/_sensitive_datas.tar.xz.enc"
check "store reports the project list"        grep -q "Using the file list from" <<<"$STORE_OUT"
check "toolkit directory stays clean"         test ! -e "$PROJECT/_sensitive_datas/_sensitive_datas.tar.xz.enc"
absent "passphrase never printed by store"    "$STORE_OUT" "$PASSPHRASE"
run_restore
check "restore of the new backup succeeds"    test "$RC" -eq 0
check "listed file is in the backup"          grep -q "custom.env" <<<"$OUT"
check "second listed file is in the backup"   grep -q "other.env" <<<"$OUT"
absent "unlisted default entry is NOT in it"  "$OUT" "worker/.dev.vars"

echo "== store: built-in list is still the fallback without files_to_backup.txt"
new_project fallback
echo "A=1" > "$PROJECT/worker/.dev.vars"
(cd "$PROJECT" && PROJECT_ROOT="$PROJECT" CRYPTOKEN="$PASSPHRASE" ./_sensitive_datas/store_sensitive_datas >/dev/null 2>&1)
run_restore
check "built-in entry is backed up"           grep -q "worker/.dev.vars" <<<"$OUT"

echo
if [ "$FAILED" -eq 0 ]; then echo "All compatibility tests passed."; else echo "$FAILED test(s) FAILED."; fi
exit "$FAILED"
