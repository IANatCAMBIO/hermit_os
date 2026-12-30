# Audit

![The findings of a security audit, with Claude's view of each, and one explained below with buttons to fix it or make an exception](docs/images/screenshot.png)

Audit records your Mac's security-related files and settings as its **System
Baseline**, sits in the menu bar, and tells you when something differs from it:
startup items, `sudo` rules, security settings, who signed your apps. It also
does a security audit when you ask for one, explains each finding, and fixes
most at the press of a button.

It is for a Mac that runs with System Integrity Protection (SIP) off, for the
[mods](../../mods/README.md), and it hears from the kernel when a library is put
into a program. It tells you; it does not prevent anything.

## Quickstart

You need:

- macOS 14 or later, on Apple silicon or with a T2 chip (for the Secure Enclave)
- Xcode Command Line Tools: `xcode-select --install`
- SQLite and pkgconf: `sudo port install sqlite3 pkgconf`
  ([Homebrew](../../README.md#prerequisites) works too)
- **System Integrity Protection off**, to be told of events. macOS otherwise
  accepts them only from programs Apple has given an entitlement. With SIP on
  you do not need most of what Audit does.
- Hermit OS Database Manager, started once: Audit keeps the baseline in
  its database
- Optional: [Claude Code](https://claude.com/claude-code), signed in, for advice
  on the baseline, on changes and on what an audit finds

```sh
git clone https://github.com/IANatCAMBIO/hermit_os.git
cd hermit_os/apps/audit
make cert             # once; asks for your login password
make install
make install-helper   # asks for an administrator's password
```

| Command | What it does |
|---|---|
| `make` | build `Audit.app`, and the helper in `build/` |
| `make run` | build and open |
| `make install` | install the app to `~/Applications` |
| `make install-helper` | install the helper, which runs as root |
| `make uninstall-helper` | remove the helper, its log and the key it trusts |
| `make test` | the release checks |
| `make clean` | delete what was built |

[docs/BUILD.md](docs/BUILD.md) has the details.

## First run

**Audit ▸ Check Setup…** lists everything below, and the certificate and the
helper too: what is in place, what is not, and what to do about it.

1. **Give the helper Full Disk Access.** In that list click **Full Disk
   Access…**, then click **+**, press ⇧⌘G and enter
   `/Library/PrivilegedHelperTools/io.camb.hermit.audit.helper`. Without it
   Audit still compares everything once an hour, but is told of nothing as it
   happens.
2. Come back to Audit: the step now has a tick.
3. Click **Show the List**, which brings Audit's window to the front, at
   **Baseline**. Look through it: this is what you are about to vouch for. If
   something is already wrong, a baseline with it in hides it.
4. The list is long, so click **Ask Claude…** to have Claude Code say what each
   item is. Those that deserve a closer look come first, in orange or red;
   select one to read why, and what to do. You are shown what is sent before
   it is ([details](docs/USER_GUIDE.md#asking-claude)).
5. Click **Establish Baseline…** over the list and confirm with Touch ID or your
   password. From then on, **Changes** lists what differs from it.
6. Click **Findings**, then **Run Audit**, for a [security
   audit](docs/USER_GUIDE.md#the-security-audit) of the Mac. macOS asks for an
   administrator's password, to read what only root can.
7. Allow notifications when macOS asks, and turn on **Settings ▸ General ▸
   Start Audit at login**.

The certificate keeps Full Disk Access valid from one build to the next. After
rebuilding the helper, run `make install-helper` again.

## Uninstalling

1. Turn off **Settings ▸ General ▸ Start Audit at login**, and quit Audit.
2. Run `make uninstall-helper` in this folder.
3. Delete the app, its settings and the log of its questions to Claude:

   ```sh
   rm -rf ~/Applications/Audit.app ~/Library/Logs/Audit
   defaults delete io.camb.hermit.audit
   ```

4. Remove the helper under **System Settings ▸ Privacy & Security ▸ Full Disk
   Access**, and the certificate "Audit Dev" in Keychain Access.

By itself Audit changes nothing else on the Mac. What you had it fix stays
fixed, and what that took away stays in `/Library/Application Support/Hermit OS
Audit Set Aside`: look through it before you delete it. Four values stay in the
shared database: `audit_baseline`, `audit_key`, `audit_exceptions` and
`audit_memory`, which lists what the last audit found.

## Features

- **Audits the Mac on demand**: SIP, the firewall, `sudo` rules, scheduled jobs,
  other administrators, the hosts file, startup programs, app signatures, and
  every change since the baseline. Each finding says why it could be a problem and how to fix it.
- **Loses no finding**: the next audit lists the same or more, less only what was
  resolved, and says what that was.
- **Fixes with a button, or lets it be.** Nothing is deleted for good, and what
  you make an exception of stays in the list, at its end.
- **Claude Code explains** what a finding means on your Mac, and looks for what
  the checks missed. It can change nothing.
- **Compares with your own baseline**, not with a list of known threats: files
  by SHA-256, permissions and owner; apps by who signed them; settings by
  value.
- **Only you can establish the baseline.** It is signed in the Secure Enclave
  after Touch ID or your password. A program that alters it is
  noticed.
- **Says who made what.** Select an item to see its signer by name, and whether
  a system file is still Apple's original. Claude Code can go through the whole
  list with you.
- **Tells you of injected code** as it happens: libraries, threads and
  debuggers. Ammonia's own libraries are left out.
- **Watches the places SIP would guard**, and says which program changed them.
- **Notices when a security tool stops running.**
- **Costs next to nothing**: the kernel sends it only what it watches, and
  everything is compared once an hour.

[docs/USER_GUIDE.md](docs/USER_GUIDE.md) is the full reference, including
[what Audit cannot do](docs/USER_GUIDE.md#what-audit-cannot-do).

## License

BSD 3-Clause, with the rest of Hermit OS ([LICENSE](../../LICENSE)).
