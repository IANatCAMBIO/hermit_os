# Turning off System Integrity Protection

System Integrity Protection (SIP) is the part of macOS that stops programs,
even ones running as root, from changing the system or reaching into its
processes. The tweaks in [mods/](../mods/README.md) work by loading code
into other apps, which SIP prevents, so they need it off.

| | Needs SIP off |
|---|---|
| Every Hermit OS app but Sparrow and Audit | no |
| Sparrow, whose network extension is not signed by Apple | yes |
| Audit, to be told of events as they happen; its audits work without | yes |
| `classic_cursor` and the window-corner settings | no |
| `classic_titlebar`, `firefox_titlebar`, `liquid_glass_off`, `window_corners` | yes |
| Ammonia, the loader those four run under | yes |

## Before you do

**This makes the Mac less safe.** With SIP off, malicious code that gets
root access can change parts of macOS it otherwise could not. Apple advises
turning SIP off only for as long as you need it, and the tweaks need it for
as long as you use them. Ammonia's installer then lowers two more
protections: it turns library validation off for the whole system and allows
the arm64e preview ABI.

Don't do it on a Mac your employer or school manages without asking them, or
if you are not comfortable with the risk. The apps other than Sparrow and
Audit work fully without it.

With SIP off, [Audit](../apps/audit/README.md) can tell you when what SIP would
have guarded is changed, or code is put into a program. It does not prevent it.

You need an administrator's password, and a few minutes with the Mac out of
use. Save your work first.

## Check whether it is on

In Terminal:

```sh
csrutil status
```

`System Integrity Protection status: enabled.` means it is on.

## Turn it off

The tweaks are for Macs with Apple silicon, and so are these steps.

1. Shut the Mac down.
2. Press and hold the power button (Touch ID on a laptop) until "Loading
   startup options" or the Options icon appears, then let go.
3. Click **Options**, then **Continue**. If asked, choose your startup disk,
   then a user, and enter that user's password.
4. In the menu bar, choose **Utilities ▸ Terminal**.
5. Type this, press Return, and answer what it asks:

   ```sh
   csrutil disable
   ```

6. Choose **Restart** from the Apple menu.
7. Back in macOS, run `csrutil status` again. It should say `disabled`.

The setting belongs to one installed macOS: if the Mac has several, each has
its own.

Next, install Ammonia ([mods/ammonia/README.md](../mods/ammonia/README.md)),
then the tweaks ([Installing the mods](../README.md#installing-the-mods)).

## Turn it back on

Remove Ammonia first, while SIP is still off. Its uninstaller also takes
back the two settings its installer changed, and removes the tweaks with it.

1. From the repository's folder, run the uninstaller, and let it restart the
   Mac when it asks:

   ```sh
   sudo sh mods/ammonia/uninstaller.sh
   ```

2. Follow steps 1 to 4 above to open Terminal in Recovery.
3. Run `csrutil enable`, then restart.
4. Check with `csrutil status`: it should say `enabled`.

`classic_cursor` and the window-corner settings go on working.

## Sources

- Apple, [Disabling and Enabling System Integrity Protection](https://developer.apple.com/documentation/security/disabling-and-enabling-system-integrity-protection)
- Apple, [How to start up from macOS Recovery](https://support.apple.com/en-us/102518)
