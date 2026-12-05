# _sensitive_datas

Small shell toolkit to back up the files that must not live in git (`.env`,
`.dev.vars`, SSH/GPG keys, ...) as a single encrypted archive, and to restore
them on another machine.

| Script | Purpose |
|---|---|
| `store_sensitive_datas` | Archive the listed files and encrypt them (AES-256-CBC, PBKDF2) into `_sensitive_datas.tar.xz.enc`, with a SHA256 file |
| `restore_sensitive_datas` | Decrypt, verify, list the archive and restore SSH/GPG keys |
| `git-clone-and-config.sh` | Clone a repository with a given SSH key and configure GPG signing |

## Use it in a project

Install it as a **git subtree** so each project records exactly which version it
uses and stays self-contained after a clone:

```bash
git subtree add  --prefix=_sensitive_datas https://github.com/sctg-development/_sensitive_datas.git main --squash
git subtree pull --prefix=_sensitive_datas https://github.com/sctg-development/_sensitive_datas.git main --squash   # update
```

Check which version a project uses (compare with [CHANGELOG.md](CHANGELOG.md)):

```bash
./_sensitive_datas/store_sensitive_datas --version
```

## Usage

```bash
export PROJECT_ROOT="/path/to/project"
export CRYPTOKEN="a-long-random-passphrase"   # never commit it
BACKUP_SSH=1 BACKUP_GPG=1 ./_sensitive_datas/store_sensitive_datas
./_sensitive_datas/restore_sensitive_datas
```

- Edit the `FILES_TO_BACKUP` list at the top of `store_sensitive_datas` for the
  files of your project.
- `BACKUP_SSH=1` backs up the key referenced by `core.sshCommand` (`-i <key>`),
  `BACKUP_GPG=1` the key referenced by `user.signingkey`.
- The encrypted archive can be committed to a **private** repository only.
  `*.enc` and `*.sha256` are git-ignored by default.
- Use a real passphrase: the script overwrites the previous archive, so a
  throwaway value such as `fake` silently makes the old backup unreadable.

## Development

```bash
shellcheck store_sensitive_datas restore_sensitive_datas git-clone-and-config.sh
```

CI runs the same command and checks that all scripts report the version found
in the latest `CHANGELOG.md` entry.
