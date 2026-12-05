# _sensitive_datas

Small shell toolkit to back up the files that must not live in git (`.env`,
`.dev.vars`, SSH/GPG keys, ...) as a single encrypted archive, and to restore
them on another machine.

| Script | Purpose |
|---|---|
| `store_sensitive_datas` | Archive the listed files and encrypt them (AES-256-CBC, PBKDF2) into `_sensitive_datas_project/_sensitive_datas.tar.xz.enc`, with a SHA256 file |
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
git -C _sensitive_datas checkout v3.2.0
git add .gitmodules _sensitive_datas && git commit -m "chore: add _sensitive_datas toolkit v3.2.0"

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
git -C _sensitive_datas checkout v3.3.0                # or: git submodule update --remote
git add _sensitive_datas && git commit -m "chore: update _sensitive_datas to v3.3.0"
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
read -rs CRYPTOKEN && export CRYPTOKEN          # a long random passphrase; never commit it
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
- The encrypted archive and its `.sha256` are written to
  `_sensitive_datas_project/` (override with `BACKUP_DIR`, relative to
  `PROJECT_ROOT` or absolute). Commit that directory to a **private** repository
  only. `_sensitive_datas/` is the toolkit itself (a subtree) and never receives
  project data.
- Use a real passphrase: the script overwrites the previous archive, so a
  throwaway value such as `fake` silently makes the old backup unreadable.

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

The archive format did not change. To open a new backup with an older
`restore_sensitive_datas`, copy the two files into `_sensitive_datas/`.

## Manual decryption (debug procedure)

`restore_sensitive_datas` never deletes anything: it keeps the decrypted archive
(`_sensitive_datas.tar.xz`, readable by you only) and prints these steps at the
end. They need only `openssl` and `tar`, so they work even if the scripts are
broken or missing. Parameters are the same for every version so far
(`aes-256-cbc`, PBKDF2, 100000 iterations).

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
- The passphrase is passed to `openssl` through the environment, never on the
  command line, and is never printed.
- `store_sensitive_datas` decrypts its own output and compares it with the
  archive before deleting the clear-text archive; if anything fails the
  clear-text archive is kept (mode 600) and the script tells you what to do.
- `restore_sensitive_datas` deletes nothing. You remove the decrypted archive
  once you are done (step 5 above).
- Key names read from a backup are validated before use; unsafe ones are refused.
- The passphrase is the weak point if the encrypted archive leaks (PBKDF2 with
  100000 iterations): use a long random one and a private repository.
- Do not type `CRYPTOKEN=... ./store_sensitive_datas` on the command line: it
  ends up in your shell history. Use `read -rs CRYPTOKEN && export CRYPTOKEN`.

## Compatibility guarantee

`restore_sensitive_datas` can restore a backup written by **any earlier version**
(historical location `_sensitive_datas/`, with or without `.sha256`, with or
without SSH/GPG keys). CI enforces it with frozen backups in
[tests/fixtures](tests/fixtures). `store_sensitive_datas` may evolve.

## Development

```bash
shellcheck store_sensitive_datas restore_sensitive_datas git-clone-and-config.sh tests/compat.sh
tests/compat.sh
```

CI runs the same commands and checks that all scripts report the version found
in the latest `CHANGELOG.md` entry.
