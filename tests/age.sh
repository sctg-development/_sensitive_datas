#!/bin/bash
#
# Tests for the age format: finding or downloading age, key mode, passphrase
# mode, recovery and the frozen 4.0.0 backups.
#
# Usage: tests/age.sh        (exit code 0 = all tests passed)
# Needs network access: the pinned age release is really downloaded once, since
# a wrong URL or checksum would only show up there.

set -u

# shellcheck source=helpers.sh
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"
# shellcheck source=../lib/age.sh
source "$REPO/lib/age.sh"

BACKUP=_sensitive_datas_project/_sensitive_datas.tar.xz.age

# run_init [args...]: run init_sensitive_keys for $PROJECT. Sets OUT and RC.
run_init() {
    OUT="$(PROJECT_ROOT="$PROJECT" "$PROJECT/_sensitive_datas/init_sensitive_keys" "$@" 2>&1 </dev/null)"
    RC=$?
}

# The real machine only exercises one platform, so the mapping is tested with the
# "uname" values reported by each system. A wrong name would only be noticed by a
# user of that platform, as a failed download.
echo "== platform detection: the six supported targets"
# "<uname -s>|<uname -m>|<expected release name>"
for row in "Linux|x86_64|linux-amd64" "Linux|aarch64|linux-arm64" \
           "Darwin|x86_64|darwin-amd64" "Darwin|arm64|darwin-arm64" \
           "MINGW64_NT-10.0-22631|x86_64|windows-amd64" "MSYS_NT-10.0-26100|aarch64|windows-arm64" \
           "MINGW64_NT-10.0-26100-ARM64|x86_64|windows-arm64"; do
    IFS='|' read -r sys machine expected <<<"$row"
    check "$sys $machine -> $expected"        test "$(age_platform "$sys" "$machine")" = "$expected"
    check "$expected has a pinned SHA-256"    grep -qE '^[0-9a-f]{64}$' <<<"$(age_checksum "$expected")"
done
check "unsupported system is refused"         test -z "$(age_platform FreeBSD x86_64)"
check "unsupported processor is refused"      test -z "$(age_platform Linux i686)"

# The download is the most sensitive part of the toolkit: it runs a program from
# the network on a machine that holds secrets. These tests prove that a modified
# file is refused BEFORE anything is installed, that the download can be turned
# off, and that it happens only once.
echo "== age missing or too old: download"
# An age without post-quantum support, first in PATH, forces the download even
# on a machine where a recent age is installed.
mkdir -p "$WORK/old-age" "$WORK/bad-curl"
for tool in age age-keygen age-plugin-batchpass; do
    printf '#!/bin/bash\necho "age 1.2.0, classic keys only"\n' > "$WORK/old-age/$tool"
done
# Pretends to download, but writes something else (compromised server).
cat > "$WORK/bad-curl/curl" <<'STUB'
#!/bin/bash
while [ $# -gt 0 ]; do [ "$1" = -o ] && echo tampered > "$2"; shift; done
STUB
chmod +x "$WORK"/old-age/* "$WORK/bad-curl/curl"
OLD_PATH="$PATH"

new_project download
echo "A=1" > "$PROJECT/worker/.dev.vars"
PATH="$WORK/bad-curl:$WORK/old-age:$OLD_PATH"
run_store CRYPTOKEN="$PASSPHRASE"
check "wrong checksum: store fails"           test "$RC" -ne 0
check "wrong checksum: explained"             grep -q "checksum mismatch" <<<"$STORE_OUT"
check "wrong checksum: nothing installed"     test -z "$(ls -A "$XDG_CACHE_HOME/sensitive_datas/age/$AGE_VERSION" 2>/dev/null)"

PATH="$WORK/old-age:$OLD_PATH"
run_store CRYPTOKEN="$PASSPHRASE" SENSITIVE_DATAS_NO_DOWNLOAD=1
check "download can be forbidden"             grep -q "forbids downloading" <<<"$STORE_OUT"
run_store CRYPTOKEN="$PASSPHRASE"
check "store succeeds with the downloaded age" test "$RC" -eq 0
check "download verified and announced"       grep -q "verified and installed" <<<"$STORE_OUT"
run_store CRYPTOKEN="$PASSPHRASE"
check "second run uses the cache"             test "$RC" -eq 0
absent "second run does not download"         "$STORE_OUT" "downloading"
run_restore
check "restore works with the downloaded age" test "$RC" -eq 0
PATH="$OLD_PATH"
# For the direct calls to age below; adds the cached copy to PATH if needed.
ensure_age || exit 1

# Projects that used 3.x with CRYPTOKEN must keep working without any new setup.
# The backup of the previous section is reused: scrypt is slow on purpose, so
# fewer backups keep the tests short.
echo "== passphrase mode"
check "file is passphrase-encrypted"          sd_is_passphrase_file "$PROJECT/$BACKUP"
check "no .sha256 is published"               test ! -e "$PROJECT/_sensitive_datas_project/_sensitive_datas.tar.xz.sha256"
absent "passphrase never printed"             "$STORE_OUT$OUT" "$PASSPHRASE"
run_restore "not-the-passphrase"
check "wrong passphrase is refused"           test "$RC" -ne 0

# Normal life of a project: no key yet, then init, store and restore.
# The private key must survive a second init: replacing it would make every
# existing backup unreadable.
echo "== key mode"
new_project keys
echo "A=1" > "$PROJECT/worker/.dev.vars"
run_store
check "no key and no passphrase: refused"     grep -q "no encryption key" <<<"$STORE_OUT"
run_init --label "alice"
check "init succeeds"                         test "$RC" -eq 0
ALICE="$HOME/.config/sensitive_datas/identity.txt"
check_mode600 "private key mode is 600"       "$ALICE"
check "missing recovery key is reported"      grep -q "No recovery key" <<<"$OUT"
absent "private key never printed"            "$OUT" "AGE-SECRET-KEY"
cp "$ALICE" "$WORK/alice-before"
run_init
check "second init keeps the private key"     cmp "$ALICE" "$WORK/alice-before"
check "second init does not duplicate"        test "$(grep -c '^age1pq1' "$PROJECT/_sensitive_datas_project/recipients.txt")" -eq 1

run_store
check "store needs no passphrase"             test "$RC" -eq 0
check "backup is post-quantum"                grep -aq "^-> mlkem768x25519 " "$PROJECT/$BACKUP"
# Otherwise git on Windows may convert "line endings" inside the encrypted data.
check "git never converts the backup"         grep -q "text: unset" <<<"$(git -C "$PROJECT" check-attr text -- "$BACKUP")"
run_restore ""
check "restore needs no passphrase"           test "$RC" -eq 0
check "content is listed"                     grep -q "worker/.dev.vars" <<<"$OUT"
rm "$PROJECT/_sensitive_datas_project/_sensitive_datas.tar.xz"

# The old format only printed a warning when the hash differed. A modified backup
# must now stop the restore, and must not leave a truncated clear-text archive
# that could be mistaken for a complete one.
echo "== key mode: a modified backup is refused"
cp "$PROJECT/$BACKUP" "$WORK/good.age"
printf 'x' >> "$PROJECT/$BACKUP"
run_restore ""
check "restore fails"                         test "$RC" -ne 0
check "no partial clear-text file left"       test ! -e "$PROJECT/_sensitive_datas_project/_sensitive_datas.tar.xz" -a ! -e "$PROJECT/_sensitive_datas_project/_sensitive_datas.tar.xz.partial"
cp "$WORK/good.age" "$PROJECT/$BACKUP"

# Attack covered here: someone who can push adds a key to recipients.txt and waits
# for the next backup to be readable with it. Without a terminal there is nobody
# to ask, so the script has to stop and leave the previous backup alone.
echo "== key mode: changes of recipients.txt"
RECIPIENTS="$PROJECT/_sensitive_datas_project/recipients.txt"
age-keygen -pq -o "$WORK/bob.txt" 2>/dev/null
age-keygen -y "$WORK/bob.txt" >> "$RECIPIENTS"
run_store
check "unapproved new key stops the backup"   test "$RC" -ne 0
check "change is explained"                   grep -q "CHANGED since your last backup" <<<"$STORE_OUT"
check "previous backup untouched"             cmp "$WORK/good.age" "$PROJECT/$BACKUP"
run_store ACCEPT_RECIPIENTS=1
check "approved change is accepted"           test "$RC" -eq 0
run_store
check "approval is remembered"                test "$RC" -eq 0
OUT="$(echo x | PROJECT_ROOT="$PROJECT" AGE_IDENTITY="$WORK/bob.txt" "$PROJECT/_sensitive_datas/restore_sensitive_datas" 2>&1)"; RC=$?
check "the second person can restore"         test "$RC" -eq 0

# The user would believe the backup is fine and find out on the day it is needed.
# The test decryption must catch it, without losing the previous good backup.
echo "== key mode: a key that cannot read the backup is detected at store time"
age-keygen -pq -o "$WORK/stranger.txt" 2>/dev/null
cp "$PROJECT/$BACKUP" "$WORK/good.age"
run_store AGE_IDENTITY="$WORK/stranger.txt"
check "store fails"                           test "$RC" -ne 0
check "previous backup untouched"             cmp "$WORK/good.age" "$PROJECT/$BACKUP"
check "clear-text archive kept"               grep -q "CLEAR-TEXT archive was KEPT" <<<"$STORE_OUT"

# age accepts a list made only of classic keys and merely prints a warning. The
# toolkit must refuse it, or the post-quantum protection would silently vanish.
echo "== key mode: keys that are not post-quantum are refused"
for key in "age1lvyvwawkr0mcnnnncaghunadrqkmuf9e6507x9y920xxpp866cnql7dp2z" "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIA"; do
    echo "$key" > "$RECIPIENTS"
    run_store
    check "refused: ${key:0:12}..."           grep -q "not a post-quantum age key" <<<"$STORE_OUT"
done

# After the first 4.0.0 backup both formats are present until the user cleans up.
# Restoring the old one by mistake would silently bring back outdated secrets.
echo "== migration: old .enc next to the new .age"
new_project migration
mkdir -p "$PROJECT/_sensitive_datas_project"
cp "$FIXTURES"/legacy-full/_sensitive_datas.tar.xz.* "$PROJECT/_sensitive_datas_project/"
echo "NEW=1" > "$PROJECT/worker/.dev.vars"
run_store CRYPTOKEN="$PASSPHRASE"
check "old backup is kept"                    test -s "$PROJECT/_sensitive_datas_project/_sensitive_datas.tar.xz.enc"
check "user is told to remove it"             grep -q "legacy backup still exists" <<<"$STORE_OUT"
run_restore
check "the new backup is used"                grep -q "authenticated by age" <<<"$OUT"
absent "the old .sha256 is ignored"           "$OUT" "integrity check FAILED"

# Same guarantee as in compat.sh for the new format: these files never change, so
# a failure means that existing users could no longer read their backups.
echo "== frozen 4.0.0 backups"
for kind in passphrase identity; do
    new_project "frozen-$kind"
    mkdir -p "$PROJECT/_sensitive_datas_project"
    cp "$FIXTURES/age-$kind/_sensitive_datas.tar.xz.age" "$PROJECT/_sensitive_datas_project/"
    export AGE_IDENTITY="$FIXTURES/age-$kind/identity.txt"      # absent for "passphrase"
    run_restore
    unset AGE_IDENTITY
    check "[$kind] restore succeeds"          test "$RC" -eq 0
    check "[$kind] content is listed"         grep -q "worker/.dev.vars" <<<"$OUT"
done

# Disaster scenario: the computer and its private key are lost, only the
# repository and the recovery passphrase remain.
echo "== recovery key (interactive prompts)"
# age only reads these passphrases from a terminal, so Python provides one.
if [ "$IS_WINDOWS" -eq 1 ] || ! command -v python3 >/dev/null 2>&1; then
    skip "recovery key" "needs python3 and a Unix pseudo-terminal"
else
    new_project recovery
    echo "A=1" > "$PROJECT/worker/.dev.vars"
    run_init
    OUT="$(PROJECT_ROOT="$PROJECT" python3 "$REPO/tests/with_tty.py" "$PASSPHRASE" "$PROJECT/_sensitive_datas/init_sensitive_keys" --recovery 2>&1)"
    check "recovery key created"              test -s "$PROJECT/_sensitive_datas_project/recovery_identity.age"
    absent "recovery private key not printed" "$OUT" "AGE-SECRET-KEY"
    run_store
    check "store succeeds with two keys"      test "$RC" -eq 0
    absent "no single-key warning"            "$STORE_OUT" "Only one key can read"
    rm "$HOME/.config/sensitive_datas/identity.txt"      # brand new machine
    OUT="$(PROJECT_ROOT="$PROJECT" python3 "$REPO/tests/with_tty.py" "$PASSPHRASE" "$PROJECT/_sensitive_datas/restore_sensitive_datas" 2>&1)"
    check "restore without the private key"   grep -q "Decryption successful" <<<"$OUT"
fi

finish
