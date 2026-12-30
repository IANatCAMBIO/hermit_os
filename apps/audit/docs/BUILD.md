# Building Audit

The goals every Hermit OS app has (building, signing, `install`, `clean`,
`test-build`) come from `lib/make/app.mk`, whose first comment lists what an
app's Makefile can set; this app's own Makefile holds the rest.

## Toolchain

- clang, from the Xcode Command Line Tools (`xcode-select --install`); no Xcode
- macOS 14 or later; C11 and Objective-C with ARC
- SQLite and pkgconf: `sudo port install sqlite3 pkgconf`. SQLite is linked in
  whole, and must be the one the other apps use ([BUILD.md](../../../BUILD.md))

## Targets

```sh
make cert              # once: the certificate "Audit Dev", in the login keychain
make                   # build Audit.app, and build/audit_helper
make run               # build and open
make install           # the app, to $(INSTALL_DIR) (default ~/Applications); restarts a running copy
make install-helper    # the helper, with sudo; restarts it
make uninstall-helper  # remove it, its log and the key it trusts
make forget-key        # have the helper trust the next key it is given
make clean             # remove Audit.app and build/
make test              # all four below; for a release, never part of a build
make test-build test-unit test-features test-ui
```

The top-level `make install` installs the app, not the helper.

## The two programs

- **`Audit.app`**, Objective-C, runs as you. It compares, shows, asks for
  Touch ID and signs.
- **`audit_helper`**, plain C, runs as root under launchd. It reads and hashes,
  hears events from Endpoint Security, and keeps the log. It writes only to its
  own folder.

They talk in lines of text over `/var/run/io.camb.hermit.audit.sock`, which
only root and administrators can open. The first comment in `src/helper.c`
lists all that can be said.

The helper is not inside the app. `~/Applications` can be written by anything
you run, and whatever could replace a program that runs as root would be root.

## Signing

Endpoint Security needs the entitlement
`com.apple.developer.endpoint-security.client`, which Apple grants to
developers on request. Audit has no such grant, hence:

- **SIP has to be off** for macOS to accept it.
- **An Apple Development certificate will not do**: macOS kills a program that
  one signed with this entitlement and no provisioning profile. So the Makefile
  sets `SIGN_OWN_ONLY` and signs with "Audit Dev" or ad hoc.
- **`make install-helper` refuses an ad-hoc build**: Full Disk Access is given
  to a signature, and an ad-hoc one is new with every build.

The Keychain keeps Secure Enclave keys only for apps with a provisioning
profile. `src/approver.m` therefore keeps the key's wrapped form itself, under
the attribute `toid`. That name is in Apple's published Security sources, not
in the SDK: check establishing a baseline after a major macOS update.

`src/snapshot.c` calls `csr_get_active_config`, which is in libSystem but has
no header in the SDK. Its bits are those of xnu's `bsd/sys/csr.h`.

The build writes the helper's code hash into the app's Info.plist, as
`AuditHelperHash`. That is how Settings ▸ Setup knows that the helper installed
is of the same build.

## Tests

None is root, asks for Touch ID, or touches the installed helper or your
database.

- `test-unit`: comparing, changes as findings, what is kept of an audit, events in words, the setup checklist, which paths are
  watched, escaping
- `test-features`: the real helper, as an ordinary user on a folder of its own
  (this reads your apps' signatures, and takes some seconds); the baseline,
  notifications and tampering, on a scratch database; a security audit, its
  exceptions and fixes, and that nothing unresolved goes, with stand-ins for the tools and for the administrator;
  what Claude Code is told, with a stand-in for its command
- `test-ui`: the windows, built in-process, with light and dark snapshots in
  `dev/snapshots`

Not covered, to be tried by hand on the installed app: Endpoint Security, which
needs root; Touch ID; launchd starting the helper again; what Claude really
answers; the administrator's password, and the fixes themselves, which change the
Mac. For the first, with the window on Activity:

```sh
DYLD_INSERT_LIBRARIES=/usr/lib/libz.1.dylib /usr/bin/true   # "Library injected"
sudo touch /Library/LaunchDaemons/audit_try.plist           # "File changed", then a new file in Changes
sudo rm /Library/LaunchDaemons/audit_try.plist              # and it goes away
```

## Source layout

```
src/
  the helper (every .c)
    helper           the socket, the log, the key it trusts
    snapshot         the Mac as it is now
    watch_list       which files and folders
    watch_events     Endpoint Security
    record_text      records as text
  the app (every .m)
    main, app_delegate   launch, menus, the menu bar item
    monitor          what is known; when to look; establishing the baseline
    baseline         the System Baseline: stored, checked, compared ("approved" in code)
    approver         the Secure Enclave key
    helper_client    the connection to the helper
    audit_event      an event in words
    evidence         a finding's signer, original and startup command
    advisor          the question to Claude Code, and its answer
    security_audit   an audit: the issues, exceptions, fixing
    audit_memory     what the audits before found, so that nothing is lost unresolved
    checks           what an audit looks for, and what it says about it
    changes          what differs from the baseline, as findings of an audit
    issue, remedy    something found; what its button does (all there are)
    audit_view, audit_pane   the audit in the window; its list
    main_window, finding_pane, event_pane, settings_window
    setup, setup_row     the setup checklist: what is in place; a line of it
    notice, app_prefs
  identity.h, look.h     names; sizes and timings
resources/               Info.plist, the icon, the menu bar's (the same,
                         cropped to its edges, 128 px), the helper's entitlement and launchd job
tests/                   see above
```
