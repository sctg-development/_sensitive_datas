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
export CRYPTOKEN="a-long-random-passphrase"   # never commit it
BACKUP_SSH=1 BACKUP_GPG=1 ./_sensitive_datas/store_sensitive_datas
./_sensitive_datas/restore_sensitive_datas
```

- List the files of your project in `_sensitive_datas_project/files_to_backup.txt`
  (one path or glob per line, `#` for comments; start from
  [files_to_backup.txt.example](files_to_backup.txt.example)). The script itself
  is never edited, so toolkit updates do not conflict with your list. Without
  that file, the list built into the script is used.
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
