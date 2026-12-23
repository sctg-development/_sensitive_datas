# _sensitive_datas

Small shell toolkit to back up the files that must not live in git (`.env`,
`.dev.vars`, SSH/GPG keys, ...) as a single encrypted archive, and to restore
them on another machine.

| Script | Purpose |
|---|---|
| `init_sensitive_keys` | Create your post-quantum key (once) and add it to the project; `--recovery` creates a passphrase-protected spare key |
| `store_sensitive_datas` | Archive the listed files and encrypt them with [age](https://age-encryption.org) into `_sensitive_datas_project/_sensitive_datas.tar.xz.age` |
| `restore_sensitive_datas` | Decrypt, verify, list the archive and restore SSH/GPG keys |
| `git-clone-and-config.sh` | Clone a repository with a given SSH key and configure GPG signing |

## Use it in a project

Install it as a **git submodule** in `_sensitive_datas/`. The project then pins
an exact version (a commit or a tag), updating is one command, and no copy of
the toolkit pollutes the project history. Project data (backup, file list) lives
in `_sensitive_datas_project/`, so the submodule itself stays untouched.

| Protocol | URL |
|---|---|
| **HTTPS** (recommended) | `https://github.com/sctg-development/_sensitive_datas.git` |
| SSH | `git@github.com:sctg-development/_sensitive_datas.git` |

**Use the HTTPS URL in `.gitmodules`.** The repository is public, so no
credentials are needed. This matters for disaster recovery: on a new machine the
SSH key is exactly what `restore_sensitive_datas` brings back, so the scripts
must be fetchable *before* it exists. SSH is fine if you never need that.

```bash
# Add it to a project (pin a released version)
git submodule add https://github.com/sctg-development/_sensitive_datas.git _sensitive_datas
git -C _sensitive_datas checkout v4.0.0
git add .gitmodules _sensitive_datas && git commit -m "chore: add _sensitive_datas toolkit v4.0.0"

# Same thing over SSH
git submodule add git@github.com:sctg-development/_sensitive_datas.git _sensitive_datas
```

```bash
# Clone a project that uses it
git clone --recurse-submodules <project-url>
# ...or, in an existing clone
git submodule update --init

# Which version does this project use?
git submodule status _sensitive_datas
./_sensitive_datas/store_sensitive_datas --version     # compare with CHANGELOG.md

# Update to the latest release, then commit the new pointer
git -C _sensitive_datas fetch --tags
git -C _sensitive_datas checkout v4.0.0                # or: git submodule update --remote
git add _sensitive_datas && git commit -m "chore: update _sensitive_datas to v4.0.0"
```

In CI, check out submodules too (`actions/checkout` with `submodules: true`).

### Automatic update pull requests (optional)

Dependabot can open a pull request in each project when this repository gets a
new commit. Add to the project's `.github/dependabot.yml`:

```yaml
version: 2
updates:
  - package-ecosystem: "gitsubmodule"
    directory: "/"
    schedule:
      interval: "weekly"
```

### Alternative: git subtree

Use a subtree only if a plain `git clone` must contain everything, with no extra
step. It copies the code into the project history, and updates are manual.

```bash
git subtree add  --prefix=_sensitive_datas https://github.com/sctg-development/_sensitive_datas.git main --squash
git subtree pull --prefix=_sensitive_datas https://github.com/sctg-development/_sensitive_datas.git main --squash   # update
```

## Usage

```bash
export PROJECT_ROOT="/path/to/project"
./_sensitive_datas/init_sensitive_keys              # once per person and project
./_sensitive_datas/init_sensitive_keys --recovery   # once per project: spare key
BACKUP_SSH=1 BACKUP_GPG=1 ./_sensitive_datas/store_sensitive_datas   # can be run from any directory
./_sensitive_datas/restore_sensitive_datas
```

- List the files of your project in `_sensitive_datas_project/files_to_backup.txt`
  (start from [files_to_backup.txt.example](files_to_backup.txt.example)). The
  script itself is never edited, so toolkit updates do not conflict with your
  list. Without that file, the list built into the script is used. Format:

  ```text
  ".env"                      # double quotes, with a comment
  '.dev.vars'                 # single quotes
  .wrangler                   # bare entry
  'my notes/secrets.txt'      # quotes allow spaces
  "config/*.local"            # globs work too
  # full-line comments and blank lines are ignored
  ```
- `BACKUP_SSH=1` backs up the key referenced by `core.sshCommand` (`-i <key>`),
  `BACKUP_GPG=1` the key referenced by `user.signingkey`.
- The encrypted archive is written to
  `_sensitive_datas_project/` (override with `BACKUP_DIR`, relative to
  `PROJECT_ROOT` or absolute). Commit that directory to a **private** repository
  only. `_sensitive_datas/` is the toolkit itself (a subtree) and never receives
  project data.

### Keys mode (recommended)

Used as soon as `_sensitive_datas_project/recipients.txt` exists. Keys are
hybrid ML-KEM-768 + X25519: an attacker must break both, so an archive copied
today stays unreadable to a future quantum computer.

| File | Secret? | Where |
|---|---|---|
| `identity.txt` | **yes**, never commit it | `~/.config/sensitive_datas/` (or `$AGE_IDENTITY`) |
| `recipients.txt` | no, commit it | `_sensitive_datas_project/` |
| `recovery_identity.age` | encrypted with a passphrase, commit it | `_sensitive_datas_project/` |

- **Back up `identity.txt`** in a password manager. If every private key is lost,
  so are the backups. The recovery key covers that case: on a new machine,
  `restore_sensitive_datas` asks for its passphrase.
- **Add someone:** they run `init_sensitive_keys` and commit `recipients.txt`; the
  next `store_sensitive_datas` includes them.
- **Remove someone:** delete their line, run `store_sensitive_datas`, and renew the
  secrets themselves: that person can still read the older backups.
- `store_sensitive_datas` stops when `recipients.txt` changed since your last
  backup, until you approve it (`ACCEPT_RECIPIENTS=1` without a terminal).
  Otherwise anyone able to push could add their key unnoticed.
- Only post-quantum keys are accepted: classic `age1...` and SSH keys are refused.

### Passphrase mode

Used when there is no `recipients.txt`. Set the passphrase, then run the same
scripts:

```bash
read -rs CRYPTOKEN && export CRYPTOKEN          # long and random; never commit it
```

There is no public-key cryptography in this mode, so quantum computers are not
the concern: the strength of the passphrase is. A new backup replaces the
previous one, so a throwaway value such as `fake` makes your data unreadable.

### How age is found

The scripts use the `age` in your `PATH` when it is recent enough (1.3 or later,
with `age-plugin-batchpass`). Otherwise they download the official v1.4.0 binary
for Linux, macOS or Windows (Git Bash), amd64 or arm64, into
`~/.cache/sensitive_datas/age/`. The download is used only if it matches the
SHA-256 written in [lib/age.sh](lib/age.sh).

Set `SENSITIVE_DATAS_NO_DOWNLOAD=1` to forbid the download, for example on an
offline machine where you install age yourself.

## Migrating from 3.x

1. Update the toolkit on **every** machine: versions before 4.0.0 cannot read
   `.age` backups.
2. Either keep using `CRYPTOKEN` (nothing to do), or run `init_sensitive_keys`.
3. Run `store_sensitive_datas`, then `restore_sensitive_datas` to check the result.
4. Remove the old files: `git rm _sensitive_datas_project/_sensitive_datas.tar.xz.{enc,sha256}`.
5. Old archives stay in the git history. If their passphrase was weak or shared,
   renew the secrets themselves.

## Migrating from versions before 3.1.0

Older versions wrote the backup inside `_sensitive_datas/`. Nothing breaks:

1. Update the toolkit (`git submodule update --remote`, `git subtree pull ...`, or copy the scripts).
2. `restore_sensitive_datas` finds the old backup in `_sensitive_datas/`
   automatically (it prints a notice).
3. Run `store_sensitive_datas` once: the new backup goes to
   `_sensitive_datas_project/`. The script warns about the old files and tells
   you how to remove them; it never deletes them itself.
4. Commit `_sensitive_datas_project/`, then remove the old
   `_sensitive_datas/_sensitive_datas.tar.xz.{enc,sha256}` (`git rm` if tracked).

Reading the new backup requires toolkit 4.0.0 or later (see above).

## Manual decryption (debug procedure)

`restore_sensitive_datas` never deletes anything: it keeps the decrypted archive
(`_sensitive_datas.tar.xz`, readable by you only) and prints these steps at the
end. They need only `age` (or `openssl` for old backups) and `tar`, so they work
even if the scripts are broken or missing.

Backups made by 4.0.0 or later (`.age`); steps 3 to 5 below then apply:

```bash
cd /path/to/project
# with your key...
age -d -i ~/.config/sensitive_datas/identity.txt \
  -o _sensitive_datas_project/_sensitive_datas.tar.xz _sensitive_datas_project/_sensitive_datas.tar.xz.age
# ...with the recovery key (asks for its passphrase)...
age -d -i _sensitive_datas_project/recovery_identity.age \
  -o _sensitive_datas_project/_sensitive_datas.tar.xz _sensitive_datas_project/_sensitive_datas.tar.xz.age
# ...or for a passphrase backup (asks for CRYPTOKEN)
age -d -o _sensitive_datas_project/_sensitive_datas.tar.xz _sensitive_datas_project/_sensitive_datas.tar.xz.age
```

Older backups (`.enc`: `aes-256-cbc`, PBKDF2, 100000 iterations):

```bash
cd /path/to/project
read -rs CRYPTOKEN && export CRYPTOKEN       # prompt, no shell-history entry

# 1. decrypt
openssl enc -aes-256-cbc -a -d -pbkdf2 -iter 100000 -pass env:CRYPTOKEN \
  -in _sensitive_datas_project/_sensitive_datas.tar.xz.enc \
  -out _sensitive_datas_project/_sensitive_datas.tar.xz

# 2. verify integrity (compare with the .sha256 file when there is one)
cat _sensitive_datas_project/_sensitive_datas.tar.xz.sha256
sha256sum _sensitive_datas_project/_sensitive_datas.tar.xz   # macOS: shasum -a 256

# 3. list, then inspect without touching the project
tar -tvJf _sensitive_datas_project/_sensitive_datas.tar.xz
mkdir -p /tmp/sd_inspect && tar -xvJf _sensitive_datas_project/_sensitive_datas.tar.xz -C /tmp/sd_inspect

# 4. restore the files (overwrites existing files with the same names)
tar -xvJf _sensitive_datas_project/_sensitive_datas.tar.xz

# 5. clean up the clear-text copies yourself: they contain secrets
rm _sensitive_datas_project/_sensitive_datas.tar.xz
rm -rf /tmp/sd_inspect
```

Backups made before 3.1.0 live in `_sensitive_datas/` instead of
`_sensitive_datas_project/`; use that folder in the paths above. In PowerShell
set the passphrase with `$env:CRYPTOKEN = Read-Host`. If decryption fails, check
the passphrase first (typo, trailing newline), then that the `.enc` file is
complete.

## Security notes

- Every file the scripts create (clear-text archive, decrypted archive, encrypted
  archive, staged keys) is readable by you only (`umask 077`).
- The passphrase is passed to `age` or `openssl` through the environment, never on the
  command line, and is never printed.
- `store_sensitive_datas` decrypts its own output and compares it with the
  archive before deleting the clear-text archive; if anything fails the
  clear-text archive is kept (mode 600) and the script tells you what to do.
- `restore_sensitive_datas` deletes nothing. You remove the decrypted archive
  once you are done (step 5 above).
- Key names read from a backup are validated before use; unsafe ones are refused.
- age authenticates the content: a damaged or modified backup is refused. It does
  not prove **who** made it; sign your commits for that.
- In passphrase mode, and for `recovery_identity.age`, the passphrase is the weak
  point if the repository leaks: let age generate it, or use a long random one.
- `identity.txt` is not encrypted, only protected by its permissions (600), like
  an SSH key without a passphrase.
- Do not type `CRYPTOKEN=... ./store_sensitive_datas` on the command line: it
  ends up in your shell history. Use `read -rs CRYPTOKEN && export CRYPTOKEN`.

## Compatibility guarantee

`restore_sensitive_datas` can restore a backup written by **any earlier version**
(historical location `_sensitive_datas/`, with or without `.sha256`, with or
without SSH/GPG keys). CI enforces it with frozen backups in
[tests/fixtures](tests/fixtures). `store_sensitive_datas` may evolve.

## Development

```bash
shellcheck -x -P SCRIPTDIR store_sensitive_datas restore_sensitive_datas init_sensitive_keys git-clone-and-config.sh lib/age.sh tests/*.sh
tests/compat.sh     # old backups, file list, key handling
tests/age.sh        # age download, keys and passphrase modes (needs network)
```

CI runs the same commands and checks that all scripts report the version found
in the latest `CHANGELOG.md` entry.
