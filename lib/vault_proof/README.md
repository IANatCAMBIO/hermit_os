# vault_proof — what Vault proved about its database

Hermit OS Database Manager checks and backs up the Vault database without
its password, so damage inside the encrypted data is out of its sight.
Vault has the key. This directory holds the one header both include, so
the two ends cannot drift apart:

- `src/vault_proof.h` — the record (one value, `vault_proofs`, in the shared
  database's `shared_settings`; a line per proof: SHA-256, time, `sound` or
  `damaged`, path) and the calls to add to it and search it.

The two ends:

- **Vault** (`apps/vault/src/contents_proof.[hm]`) writes it: after an
  unlock, and after a save, for which it reads the file back.
- **The Database Manager** (`apps/hermit_db/src/vault_file.c`) reads it: a
  file or backup with a recorded SHA-256 is the bytes Vault checked.

No password, key or content is recorded. Only KDBX 4 files are: the older
formats' checksums prove too little.

The header is plain C and header-only. It includes `shared_db.h`
(`../shared_data/src`) and calls it, so an app puts both folders on its
include path and compiles `shared_db.c` in.
