# Frozen legacy backups

Encrypted backups produced by an OLD `store_sensitive_datas` (format of the
original standalone scripts). They contain dummy data only; the passphrase is
`compat-test-passphrase`.

`tests/compat.sh` restores them with the CURRENT `restore_sensitive_datas`.
**Never regenerate these files**: their whole point is to stay byte-for-byte what
an old version wrote. If the test fails, fix the restore script, not the fixture.

| Directory | Content |
|---|---|
| `legacy-full/` | `worker/.dev.vars` + SSH key `id_ed25519_fixture`, with its `.sha256` |
| `legacy-minimal/` | `worker/.dev.vars` only, no `.sha256` (first-generation layout) |
