# vault_fill — how Browser fills from Vault

Browser fills sign-in forms and one-time codes from the open, unlocked
Vault database. Vault serves the entries on a local Unix socket and
Browser asks for them. This directory holds the one header both apps
include, so the two ends cannot drift apart:

- `src/vault_protocol.h` — the messages (one JSON request, one JSON
  answer per connection), the socket's location and the
  `HERMIT_VAULT_SOCKET` override the tests use (`vault_socket_path`),
  the size and time limits, and `vault_is_shared_suffix`, the line both
  ends draw between one site and another.

The two ends:

- **Vault** (`apps/vault/src/browser_fill.[hm]`) listens while it runs. It
  answers only a process signed with Browser's bundle identifier, the same
  certificate as Vault and the hardened runtime (which `make` gives
  Browser), so build and install both apps with the same
  `CODESIGN_IDENTITY`. Signed ad hoc, it serves no one.
- **Browser** (`apps/browser/src/vault.[hm]`) connects when the user clicks
  a fill button or chooses Edit ▸ Fill from Vault.

The header is plain C and header-only: nothing here is compiled on its
own. It includes `shared_db.h` (`../shared_data/src`) for the Hermit OS
data folder, so an app puts both folders on its include path.
