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

# shellcheck source=helpers.sh
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"

# Oldest supported layout, with keys: the full restore path must keep working,
# because these backups may be the only copy of the data.
echo "== restore: old backup in the historical location (_sensitive_datas/)"
new_project legacy-full
cp "$FIXTURES"/legacy-full/_sensitive_datas.tar.xz.* "$PROJECT/_sensitive_datas/"
run_restore
check "restore exits successfully"            test "$RC" -eq 0
check "integrity hash verified"               grep -q "Archive integrity verified" <<<"$OUT"
check "archive content listed"                grep -q "worker/.dev.vars" <<<"$OUT"
check "SSH private key restored"              grep -q "BEGIN OPENSSH PRIVATE KEY" "$HOME/.ssh/id_ed25519_fixture"
check "SSH public key restored"               test -s "$HOME/.ssh/id_ed25519_fixture.pub"
check_mode600 "SSH private key mode is 600" "$HOME/.ssh/id_ed25519_fixture"
check "git core.sshCommand configured"        grep -q "id_ed25519_fixture" <<<"$(git -C "$PROJECT" config --local core.sshCommand)"
check "decrypted archive is KEPT (no auto-clean)" test -f "$PROJECT/_sensitive_datas/_sensitive_datas.tar.xz"
check_mode600 "decrypted archive mode is 600" "$PROJECT/_sensitive_datas/_sensitive_datas.tar.xz"
check "manual decryption procedure printed"   grep -q "openssl enc -aes-256-cbc -a -d -pbkdf2 -iter 100000 -pass env:CRYPTOKEN" <<<"$OUT"
absent "passphrase never printed by restore"  "$OUT" "$PASSPHRASE"

# The first versions wrote no hash. Its absence cannot be an error.
echo "== restore: old backup without .sha256 and without keys (first generation)"
new_project legacy-minimal
cp "$FIXTURES"/legacy-minimal/_sensitive_datas.tar.xz.enc "$PROJECT/_sensitive_datas/"
run_restore
check "restore exits successfully"            test "$RC" -eq 0
check "missing hash is only a warning"        grep -q "No integrity hash file found" <<<"$OUT"
check "archive content listed"                grep -q "worker/.dev.vars" <<<"$OUT"
check "no SSH key announced"                  grep -q "No SSH keys found in backup" <<<"$OUT"

# Users who move an old backup by hand to the new directory must find it there.
echo "== restore: same backup moved to _sensitive_datas_project/"
new_project moved
mkdir -p "$PROJECT/_sensitive_datas_project"
cp "$FIXTURES"/legacy-full/_sensitive_datas.tar.xz.* "$PROJECT/_sensitive_datas_project/"
run_restore
check "restore exits successfully"            test "$RC" -eq 0
check "new location used"                     grep -q "Using archive directory: .*/_sensitive_datas_project" <<<"$OUT"
check "integrity hash verified"               grep -q "Archive integrity verified" <<<"$OUT"

# A failed decryption must stop the script: going on would try to restore keys
# from garbage. The passphrase must not end up in terminal or CI logs either.
echo "== restore: failures are reported"
new_project wrongkey
cp "$FIXTURES"/legacy-full/_sensitive_datas.tar.xz.* "$PROJECT/_sensitive_datas/"
run_restore "not-the-passphrase"
check "wrong passphrase exits non-zero"       test "$RC" -ne 0
check "wrong passphrase explained"            grep -q "Decryption failed" <<<"$OUT"
absent "passphrase never printed"             "$OUT" "not-the-passphrase"

# The project list replaces the built-in one. Windows line endings and blank
# lines are included because the file is often edited on several systems.
echo "== store + restore round trip with files_to_backup.txt"
new_project roundtrip
echo "A=1" > "$PROJECT/worker/.dev.vars"          # built-in default entry: must be ignored
echo "B=2" > "$PROJECT/custom.env"
echo "C=3" > "$PROJECT/other.env"
mkdir -p "$PROJECT/_sensitive_datas_project"
printf '# list\r\n\r\n  custom.env  \r\nother.env\r\n' > "$PROJECT/_sensitive_datas_project/files_to_backup.txt"
STORE_OUT="$(cd "$PROJECT" && PROJECT_ROOT="$PROJECT" CRYPTOKEN="$PASSPHRASE" ./_sensitive_datas/store_sensitive_datas 2>&1)"
check "store succeeds"                        test -s "$PROJECT/_sensitive_datas_project/_sensitive_datas.tar.xz.age"
check "store reports the project list"        grep -q "Using the file list from" <<<"$STORE_OUT"
check "toolkit directory stays clean"         test ! -e "$PROJECT/_sensitive_datas/_sensitive_datas.tar.xz.enc"
absent "passphrase never printed by store"    "$STORE_OUT" "$PASSPHRASE"
run_restore
check "restore of the new backup succeeds"    test "$RC" -eq 0
check "listed file is in the backup"          grep -q "custom.env" <<<"$OUT"
check "second listed file is in the backup"   grep -q "other.env" <<<"$OUT"
absent "unlisted default entry is NOT in it"  "$OUT" "worker/.dev.vars"

# Projects created before files_to_backup.txt existed do not have the file.
echo "== store: built-in list is still the fallback without files_to_backup.txt"
new_project fallback
echo "A=1" > "$PROJECT/worker/.dev.vars"
(cd "$PROJECT" && PROJECT_ROOT="$PROJECT" CRYPTOKEN="$PASSPHRASE" ./_sensitive_datas/store_sensitive_datas >/dev/null 2>&1)
run_restore
check "built-in entry is backed up"           grep -q "worker/.dev.vars" <<<"$OUT"

# The list is written by hand, so every documented notation is tested, as well as
# the usual mistakes. A mistake must be reported but must not cancel the backup
# of the other files: an incomplete backup is better than none, provided the user
# is told what is missing.
# The names were picked to break naive parsing: a leading dot, spaces (word
# splitting) and a "#" that belongs to the name instead of starting a comment.
echo "== files_to_backup.txt: quotes, comments, spaces, globs"
new_project quoted
mkdir -p "$PROJECT/sub" "$PROJECT/_sensitive_datas_project"
for f in .env "my file.txt" "hash # name.txt" plain.txt sub/a.cfg sub/b.cfg; do echo x > "$PROJECT/$f"; done
cat > "$PROJECT/_sensitive_datas_project/files_to_backup.txt" <<'LIST'
".env"                          # Environment variables
'my file.txt'                   # single quotes, with a space
"hash # name.txt"  # a "#" inside quotes is part of the name
plain.txt   # unquoted with a comment
"sub/*.cfg"                     # globs still work inside quotes
"missing.txt"                   # not present: reported, not fatal
"unterminated
# full-line comment
LIST
STORE_OUT="$(cd "$PROJECT" && PROJECT_ROOT="$PROJECT" CRYPTOKEN="$PASSPHRASE" ./_sensitive_datas/store_sensitive_datas 2>&1)"
run_restore
check "store succeeds"                        test "$RC" -eq 0
for name in ".env" "my file.txt" "hash # name.txt" "plain.txt" "sub/a.cfg" "sub/b.cfg"; do
    check "backed up: $name"                  grep -qF -- "$name" <<<"$OUT"
done
check "missing entry is reported"             grep -q "(not found, skipped) missing.txt" <<<"$STORE_OUT"
check "unterminated quote is reported"        grep -q "unterminated quote" <<<"$STORE_OUT"
absent "comment text is not an entry"         "$STORE_OUT" "Environment variables"

# Relative paths once made BACKUP_SSH work only from the project root. The staged
# copies of the private key must also disappear once the backup is done.
echo "== store: independent of the current directory, keys staged then cleaned"
new_project cwd
ssh-keygen -q -t ed25519 -N "" -f "$HOME/id_ed25519_cwd" -C test
git -C "$PROJECT" config core.sshCommand "ssh -i ~/id_ed25519_cwd"
echo "A=1" > "$PROJECT/worker/.dev.vars"
STORE_OUT="$(cd / && PROJECT_ROOT="$PROJECT" CRYPTOKEN="$PASSPHRASE" BACKUP_SSH=1 "$PROJECT/_sensitive_datas/store_sensitive_datas" 2>&1)"
check "SSH key found from another directory"  grep -q "SSH key configured for backup" <<<"$STORE_OUT"
check "no staged key left behind"             test -z "$(ls "$PROJECT"/_sensitive_datas/ssh_* 2>/dev/null)"
check_mode600 "encrypted backup mode is 600" "$PROJECT/_sensitive_datas_project/_sensitive_datas.tar.xz.age"
check "clear-text archive removed after verification" test ! -e "$PROJECT/_sensitive_datas_project/_sensitive_datas.tar.xz"
rm -f "$HOME/id_ed25519_cwd"
run_restore
check "restore brings the key back"           grep -q "SSH key restored successfully as id_ed25519_cwd" <<<"$OUT"

# Regression: /tmp and /var are symlinks on macOS, which once produced archives
# with absolute paths that could not be restored elsewhere.
echo "== store: PROJECT_ROOT reached through a symlink keeps relative archive paths"
new_project symlink
echo "A=1" > "$PROJECT/worker/.dev.vars"
ln -s "$PROJECT" "$WORK/project-link"
(cd "$WORK" && PROJECT_ROOT="$WORK/project-link" CRYPTOKEN="$PASSPHRASE" "$PROJECT/_sensitive_datas/store_sensitive_datas" >/dev/null 2>&1)
run_restore
if [ "$IS_WINDOWS" -eq 1 ]; then
    skip "archive path is relative" "no real symlinks on Windows"
else
    check "archive path is relative"          grep -qE "[[:space:]]worker/\.dev\.vars$" <<<"$OUT"
fi

# Regression: the script used to copy the private key before checking the
# directory, and left the copy behind when it then failed. The key is declared
# in the global git config here, because the project directory does not exist.
echo "== store: invalid PROJECT_ROOT fails before copying any key"
new_project badroot
ssh-keygen -q -t ed25519 -N "" -f "$HOME/id_ed25519_bad" -C test
git config --global core.sshCommand "ssh -i ~/id_ed25519_bad" 2>/dev/null
(cd "$PROJECT" && PROJECT_ROOT="$PROJECT/does-not-exist" CRYPTOKEN="$PASSPHRASE" BACKUP_SSH=1 ./_sensitive_datas/store_sensitive_datas >/dev/null 2>&1)
check "exits non-zero"                        test $? -ne 0
check "no key copied"                         test -z "$(ls "$PROJECT"/_sensitive_datas/ssh_* 2>/dev/null)"
git config --global --unset core.sshCommand 2>/dev/null

# At this point the clear-text archive may be the only copy of the data, so it
# must survive, and no unverified file may be presented as a backup.
echo "== store: failed or corrupt encryption keeps the clear-text archive"
# The stub directory needs a complete age: the toolkit ignores one without its
# companion programs. Real files are copied, then only "age" is replaced.
AGE_REAL_DIR="$(source "$REPO/lib/age.sh"; ensure_age >/dev/null && echo "$AGE_DIR")"
mkdir -p "$WORK/stub"
cp "$AGE_REAL_DIR"/age-keygen* "$AGE_REAL_DIR"/age-plugin-batchpass* "$WORK/stub/"
cat > "$WORK/stub/age" <<STUB
#!/bin/bash
# Test double: STUB_MODE=fail -> every call fails;
# STUB_MODE=corrupt -> encryption is real, decryption prints garbage.
[ "\${STUB_MODE:-}" = fail ] && exit 1
if [ "\${STUB_MODE:-}" = corrupt ]; then
    for a in "\$@"; do [ "\$a" = "-d" ] && { echo corrupt; exit 0; }; done
fi
exec "$AGE_REAL_DIR/age" "\$@"
STUB
chmod +x "$WORK/stub/age"
# "fail" covers a crash of age (disk full, killed process). "corrupt" covers the
# worse case where age reports success but the result cannot be read back: only
# the test decryption can notice it.
for mode in fail corrupt; do
    new_project "stub-$mode"
    echo "A=1" > "$PROJECT/worker/.dev.vars"
    # shellcheck disable=SC2031 # PATH is only meant to change for this command
    STORE_OUT="$(cd "$PROJECT" && PATH="$WORK/stub:$PATH" STUB_MODE=$mode PROJECT_ROOT="$PROJECT" CRYPTOKEN="$PASSPHRASE" ./_sensitive_datas/store_sensitive_datas 2>&1)"
    RC=$?
    check "[$mode] store exits non-zero"       test "$RC" -ne 0
    check "[$mode] clear-text archive kept"    test -s "$PROJECT/_sensitive_datas_project/_sensitive_datas.tar.xz"
    check_mode600 "[$mode] kept archive is mode 600" "$PROJECT/_sensitive_datas_project/_sensitive_datas.tar.xz"
    check "[$mode] no unverified backup left"  test ! -e "$PROJECT/_sensitive_datas_project/_sensitive_datas.tar.xz.age"
    check "[$mode] user is told what to do"    grep -q "CLEAR-TEXT archive was KEPT" <<<"$STORE_OUT"
done

# The key name comes from the archive and ends up in a path and in a git setting
# run by a shell: a crafted backup must not write elsewhere or run commands.
echo "== restore: unsafe key names from the archive are refused"
# One value per risk: shell command injection, directory traversal, a name taken
# for an ssh option, and word splitting. The archive is built by hand because
# store never produces such names. It uses the old .enc format on purpose: that
# format is not authenticated, so it is the easiest one to forge.
for evil in 'x; touch PWNED' '../evil' '-oProxyCommand=touch PWNED' 'a b'; do
    new_project evil
    CRAFT="$WORK/craft"; rm -rf "$CRAFT"; mkdir -p "$CRAFT/_sensitive_datas"
    echo "PRIVATE" > "$CRAFT/_sensitive_datas/ssh_private.key"
    echo "PUBLIC"  > "$CRAFT/_sensitive_datas/ssh_public.key"
    printf '%s\n' "$evil" > "$CRAFT/_sensitive_datas/ssh_key_filename.txt"
    mkdir -p "$PROJECT/_sensitive_datas_project"
    (cd "$CRAFT" && tar -cJf "$WORK/craft.tar.xz" _sensitive_datas)
    CRYPTOKEN="$PASSPHRASE" openssl enc -aes-256-cbc -a -pbkdf2 -iter 100000 -salt -pass env:CRYPTOKEN \
        -in "$WORK/craft.tar.xz" -out "$PROJECT/_sensitive_datas_project/_sensitive_datas.tar.xz.enc"
    run_restore
    check "[$evil] refused with a warning"     grep -q "unsafe file name" <<<"$OUT"
    check "[$evil] nothing written in ~/.ssh"  test -z "$(ls -A "$HOME/.ssh" 2>/dev/null)"
    check "[$evil] no traversal or injection"  test ! -e "$HOME/evil" -a ! -e "$HOME/PWNED" -a ! -e "$PROJECT/PWNED" -a ! -e "PWNED"
    check "[$evil] git config untouched"       test -z "$(git -C "$PROJECT" config --local core.sshCommand)"
done

finish
