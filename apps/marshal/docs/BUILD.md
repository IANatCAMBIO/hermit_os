# Building Marshal

The goals every Hermit OS app has (building, signing, `install`, `clean`,
`test-build`) come from `lib/make/app.mk`, whose first comment lists what an
app's Makefile can set; this app's own Makefile holds the rest.

## Toolchain

- clang, from the Xcode Command Line Tools (`xcode-select --install`); no Xcode
- macOS 14 or later; Objective-C with ARC
- no external libraries: LuLu's engine is in `vendor/lulu`
  ([what was changed in it](../vendor/README.md))

## Targets

```sh
make cert     # once: the certificate "Marshal Dev", in the login keychain
make          # build Marshal.app, the network extension inside it
make run      # build and open
make install  # to $(INSTALL_DIR) (default /Applications); restarts a running copy
make icon     # draw resources/app_icon.png again (tools/draw_icon.m)
make clean    # remove Marshal.app and build/
make test     # all four below; for a release, never part of a build
make test-build test-unit test-features test-ui
```

The top-level `make install` leaves Marshal out.

## The two programs

`Marshal.app` holds the app and, in `Contents/Library/SystemExtensions`,
`io.camb.hermit.marshal.extension.systemextension`: a network extension that
macOS runs as root. The extension is LuLu's engine: it holds the rules and
decides. The app shows and changes them over XPC.

The Makefile fills in what the two have to agree on, all from
`src/identity.h` and `VERSION`:

- the app group, `io.camb.hermit.marshal`, in both sets of entitlements
- the extension's mach service, `io.camb.hermit.marshal.<version>`, which has
  to start with the group's name. With the version in it an app never talks
  to an older extension that is still running. **Change `VERSION` with every
  release**, or macOS may keep the extension it has.

## Signing

Content filters and system extensions need restricted entitlements. Apple
grants them to paid developer accounts, through a provisioning profile.
Marshal has none, hence:

- **SIP has to be off**, or macOS kills the app at launch or refuses the
  extension.
- **An Apple Development certificate will not do**: macOS kills a program
  that one signed with these entitlements and no profile, even with SIP off.
  So the Makefile sets `SIGN_OWN_ONLY` and signs with "Marshal Dev" or ad hoc.
- **`make install` refuses an ad-hoc build.** The extension answers only a
  program signed with the same certificate as itself
  (`src/peer_requirement.m`), and an ad-hoc signature has none.
- `systemextensionsctl developer on` lets macOS load the extension from
  outside `/Applications` and replace one of the same version.

`make cert` (`lib/make/cert.mk`) makes a self-signed certificate and trusts it
for code signing. Its private key is in your login keychain: whoever can use
it can sign a program the extension obeys.

## Tests

They use a stand-in for the extension and for macOS's filter
(`tests/fake_engine.h`), so they need no certificate and change nothing on
the Mac. Preferences go to a scratch home folder in `dev/test`.

- `test-unit`: a rule's form, the list's kinds, search and order, the file
  format, the texts of rules and questions
- `test-features`: the firewall's states, settings, profiles, uninstalling
- `test-ui`: the windows, built in-process, with light and dark snapshots in
  `dev/snapshots`

Not covered, to be tried by hand on the installed app: activating the
extension, the filter, XPC between the two programs, and real connections.

## Source layout

```
src/
  main.m, app_delegate   launch, menu bar item, menus, first run, uninstalling
  identity.h, look.h     names; sizes
  firewall               the firewall's state, settings and profiles
  engine_client          the calls to the extension, over XPC
  filter_control         macOS's side: the system extension and the filter
  alert_window           the question about a connection
  rules_window           the rules, with rule_sidebar and rule_panels
  rule_list, rule_text   which rules are shown, in what order and words
  rule_form              what is typed for a rule, checked
  rule_files             importing and exporting
  settings_window        Settings
  peer_requirement       in the extension: whom it answers
vendor/lulu/
  Extension/             the engine; only in the extension
  Shared/                rules, signatures and helpers; in both programs
resources/               Info.plist, extension_info.plist, the entitlements, the icon
tests/                   see above
tools/draw_icon.m        draws the icon
```

The app's code is built with `-Wall -Wextra`, LuLu's with `-Wall` less the few
warnings its code raises; the Makefile lists them with the reason.
