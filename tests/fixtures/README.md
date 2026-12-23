# Frozen legacy backups

Encrypted backups produced by past versions of `store_sensitive_datas`. They contain dummy data only; the passphrase is
`compat-test-passphrase`.

`tests/compat.sh` and `tests/age.sh` restore them with the CURRENT `restore_sensitive_datas`.
**Never regenerate these files**: their whole point is to stay byte-for-byte what
an old version wrote. If the test fails, fix the restore script, not the fixture.

| Directory | Content |
|---|---|
| `legacy-full/` | `worker/.dev.vars` + SSH key `id_ed25519_fixture`, with its `.sha256` |
| `legacy-minimal/` | `worker/.dev.vars` only, no `.sha256` (first-generation layout) |
| `age-passphrase/` | `worker/.dev.vars`, 4.0.0 passphrase mode |
| `age-identity/` | `worker/.dev.vars`, 4.0.0 keys mode. `identity.txt` is a private key made for this test only: it protects nothing |
