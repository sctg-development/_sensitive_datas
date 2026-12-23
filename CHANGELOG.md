# Changelog

All notable changes to this project are documented here.
The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and
the project uses [Semantic Versioning](https://semver.org/).

Bump `VERSION` in **all four scripts** and add an entry here for every release
(CI fails if they disagree).

## [4.0.0] - 2026-12-23

Backups are now encrypted with [age](https://age-encryption.org), with
post-quantum keys. **Breaking:** versions before 4.0.0 cannot read the new
`.age` backups. `restore_sensitive_datas` still restores every older backup.

### Added
- `init_sensitive_keys` creates a hybrid ML-KEM-768 + X25519 key per person and
  lists it in `_sensitive_datas_project/recipients.txt`. No more shared secret.
  `--recovery` adds a passphrase-protected spare key, stored in the project.
- age is detected, and downloaded when missing or too old: Linux, macOS and
  Windows, amd64 and arm64. The SHA-256 of each archive is pinned in
  `lib/age.sh`. `SENSITIVE_DATAS_NO_DOWNLOAD=1` forbids the download.
- `store_sensitive_datas` lists the keys able to read the backup and asks for
  approval when the list changed since the last backup on this machine.

### Changed
- Without `recipients.txt`, `CRYPTOKEN` still works, now with scrypt and
  authenticated encryption instead of PBKDF2 and AES-CBC.
- The backup is `_sensitive_datas.tar.xz.age`. No `.sha256` is written: age detects
  any modification, and `restore_sensitive_datas` then stops instead of warning.
- `store_sensitive_datas` declares the backup as binary in
  `_sensitive_datas_project/.gitattributes` (commit it too), so that git on
  Windows never alters it.
- The previous backup is replaced only once the new one is proven readable.
- The scripts need `lib/age.sh`: install the whole toolkit, not single files.

## [3.3.0] - 2026-12-05

Security hardening. `restore_sensitive_datas` still restores every backup written
by earlier versions (CI keeps checking it against frozen legacy backups).

### Security
- **Restricted permissions:** both scripts run with `umask 077`. The clear-text
  archive, the decrypted archive, the encrypted archive and the staged key
  copies are readable by the current user only (they used to be `644`).
- **The passphrase no longer appears in the process list:** `openssl` receives
  it with `-pass env:CRYPTOKEN` instead of `-pass pass:...` (supported by
  OpenSSL and LibreSSL on Linux, macOS and Git Bash). The derivation is the same,
  so old and new backups are interchangeable.
- `restore_sensitive_datas` extracts keys into a private `mktemp -d` directory
  instead of the predictable `/tmp/restore_ssh` and `/tmp/restore_gpg`, which
  another local user could pre-create to capture a private key.
- **Key names read from the archive are validated.** The SSH key file name must
  be a plain file name (it is used in a path and in `core.sshCommand`, which git
  runs through a shell); the GPG key id may not start with `-` or contain control
  characters. Unsafe values are refused with a warning, nothing is written.

### Changed
- **Nothing is deleted automatically by `restore_sensitive_datas`.** The
  decrypted archive is kept (mode 600) and the script now prints a complete
  manual procedure (decrypt with `openssl`, verify the hash, list, inspect,
  restore, clean up) that works without the script. The same procedure is in the
  README.
- `store_sensitive_datas` checks that the encrypted file decrypts to the original
  archive **before** deleting the clear-text archive. If encryption or that
  check fails, the clear-text archive is kept (mode 600) and the script explains
  how to finish by hand. Staged key copies (they are only copies) are removed
  on any exit, including errors and Ctrl-C.
- `files_to_backup.txt` accepts `'single'` and `"double"` quoted entries, so
  names with spaces work, and trailing `# comments`. Entries that match nothing
  are reported. Entries are no longer split on spaces.
- `sha256sum` is no longer required: `shasum -a 256` is used when it is missing
  (stock macOS).

### Fixed
- `store_sensitive_datas` produced archives with absolute paths (for example
  `private/var/.../ssh_private.key`) when `PROJECT_ROOT` went through a symlink,
  such as `/tmp` or `/var` on macOS. Keys in such a backup were not restored
  automatically. `PROJECT_ROOT` is now resolved to its physical path.
- `BACKUP_SSH=1` / `BACKUP_GPG=1` only worked when the script was started from
  the project root, and left key copies behind when `PROJECT_ROOT` was invalid.
  The script now moves to `PROJECT_ROOT` before staging anything.

## [3.2.0] - 2026-12-05

### Added
- **The list of files to back up now lives in the project**, in
  `_sensitive_datas_project/files_to_backup.txt` (one path or glob per line,
  `#` comments allowed, see `files_to_backup.txt.example`). The script no longer
  has to be edited, so updating the toolkit never conflicts with a project's
  own list. SSH/GPG keys (`BACKUP_SSH` / `BACKUP_GPG`) are still added
  automatically.
- `tests/compat.sh` and frozen legacy backups in `tests/fixtures/`: CI restores
  backups made by an old `store_sensitive_datas` with the current
  `restore_sensitive_datas`.

### Changed
- Without `files_to_backup.txt`, the list built into `store_sensitive_datas`
  is still used, so existing projects keep working unchanged.

### Compatibility
- **Policy:** `restore_sensitive_datas` must always be able to restore a backup
  written by any earlier version. `store_sensitive_datas` may evolve.

## [3.1.0] - 2026-12-05

### Changed
- **Backups are now written to `_sensitive_datas_project/`** instead of
  `_sensitive_datas/`. When the toolkit is installed as a git subtree,
  `_sensitive_datas/` belongs to the toolkit repository and must not receive
  project artifacts. The location can be changed with `BACKUP_DIR` (relative to
  `PROJECT_ROOT`, or absolute).
- `_sensitive_datas_project/.gitignore` only ignores the clear-text
  `_sensitive_datas.tar.xz`: the encrypted archive and its `.sha256` are meant
  to be committed in the (private) project repository.
- `store_sensitive_datas` no longer edits the toolkit's own `.gitignore`
  unless a pattern for the staged `ssh_*.key` / `gpg_*.key` files is missing.

### Compatibility
- **Archive format is unchanged** (same encryption, same internal paths), so
  archives are interchangeable between 3.0.0 and 3.1.0 and with earlier
  versions.
- `restore_sensitive_datas` reads `_sensitive_datas_project/` first and falls
  back to the legacy `_sensitive_datas/` location, so existing backups keep
  working during the migration.
- To read a new backup with an older `restore_sensitive_datas`, copy
  `_sensitive_datas.tar.xz.enc` and `.sha256` into `_sensitive_datas/`.

### Added
- `store_sensitive_datas` warns when a stale backup remains in the legacy
  location and prints the command to remove it. It never deletes it itself.

### Notes
- `git-clone-and-config.sh` has no functional change; its version is only
  aligned with the rest of the toolkit.

## [3.0.0] - 2026-12-05

First release of the standalone repository. Earlier script versions were
`store_sensitive_datas` 2.8, `restore_sensitive_datas` 2.6 and
`git-clone-and-config.sh` 2.5; the toolkit now shares a single version.

### Added
- `VERSION` constant and `--version` / `-v` flag in every script, so a copy
  used in a project can be compared with the latest release.
- ShellCheck configuration (`.shellcheckrc`) and a GitHub Actions workflow that
  lints the scripts and checks version consistency.
- `*.enc`, `*.sha256` and `.env` are now git-ignored, and the `.gitignore`
  generated by `store_sensitive_datas` also excludes them.

### Fixed
- `store_sensitive_datas`: SSH key detection failed when `core.sshCommand`
  used `~` or `$HOME` (for example `ssh -i ~/.ssh/id_ed25519_x`), reporting a
  valid key as "not found". Quoted key paths and extra ssh options are now
  handled too.
- `store_sensitive_datas`: the archive existence check was a no-op
  (`[ -z <literal> ]` is always false); it now fails on a missing or empty
  archive.
- `store_sensitive_datas`: `cd "$PROJECT_ROOT"` failing no longer lets `tar`
  and `rm` run in the wrong directory.
- `store_sensitive_datas`: `exit -1` replaced by `exit 1` (valid exit codes
  are 0-255).
- Unquoted variables and unchecked `cd` calls in all scripts (ShellCheck
  SC2086, SC2164, ...).

### Security
- `store_sensitive_datas` and `restore_sensitive_datas` no longer print the
  encryption passphrase (`CRYPTOKEN`) in their output. It could previously end
  up in terminal scrollback and CI logs. Rotate any passphrase that was used
  with an earlier version if those logs were shared.
