# Research record: libopener env inheritance into children of injected apps

**Status:** investigated and documented, **deferred — no code change made.**
**Date of investigation:** 2026-11-05.
**Scope:** validating that the ammonia whitelist is effective (tweaks inject
only into listed apps), which uncovered a loader-level inheritance behaviour
worth fixing later.

This file is the evidence + decision record so the work can be picked up cold.
The distilled version lives in `WHITELISTS.md` (section *The loader leaks into
children of injected apps* and its *Stripping the loader…* subsection); this
file keeps the raw findings and the exact commands behind them.

---

## 1. Bottom line

- **The whitelist is effective for its stated purpose.** No *tweak* dylib is
  ever mapped into a process outside that tweak's `.whitelist`. Confirmed in
  source and live.
- **But the loader spreads wider than the lists.** `libopener.dylib` + its
  frida-gum runtime (`fridagum.dylib`) get into children of injected GUI apps
  by plain `DYLD_INSERT_LIBRARIES` inheritance. Those children load the loader
  but **no tweak** (Layer 2 denies them). This is footprint/attack-surface, not
  a tweak leak.
- **Deferred decision:** whether to strip the loader from inherited
  environments, and how to do it without breaking the injection chain.

---

## 2. Source model (confirmed)

Two independent gating layers; a tweak runs only if it passes both.

- **Layer 1** — `build_spawn_env` in `libinfect/libinfect.m:214`-`227`. With
  `ammonia.allowlist` present, inject `libopener` **only** into executables on
  the list, regardless of darwin role (strict default-deny). `xpcproxy` branch
  injects `liblibinfect` into itself; `loginwindow` is special-cased.
- **Layer 2** — `Open()` in `opener/opener.m:59`-`107`. Per tweak:
  `.whitelist` → load only into listed exes; else `.blacklist`; else **skip
  entirely** (`opener/opener.m:103`). Whitelist wins over blacklist.
- **Matching** — `ammonia_name_matches` in `ammonia.h:31`: exact `strcmp` on
  full path or basename. No substring matching.

---

## 3. Live state at investigation (strict mode)

- `/private/var/ammonia/core/ammonia.allowlist` present (`root:wheel`, `0644`),
  **byte-identical** to the repo copy. → strict Layer-1 mode active. (This was
  a change from the 2026-11-02 check, which was role-based with no installed
  allowlist.)
- Allowlist covers the union of all three per-tweak whitelists exactly; only
  extra entry is `loginwindow` (expected).
- Three tweaks installed: `ClassicTitlebar.dylib`, `firefox_titlebar.dylib`,
  `liquid_glass_off.dylib`. Each has a `.dylib.whitelist`, no `.dylib.blacklist`.
- All whitelist files clean: no leading/trailing whitespace, no `#` lines, no
  CRLF (no silent dead entries).

---

## 4. Evidence

PIDs are from this one session — treat them as a snapshot; the *pattern* (which
apps and which helper classes) is the durable part.

### 4a. Tweak injection — exactly the intended targets, zero over-injection

`lsof` on each tweak dylib → PID → `ps` exe path → check against that tweak's
whitelist. Every hit was whitelisted:

| PID  | Executable                                             | Tweaks mapped                         |
|------|--------------------------------------------------------|---------------------------------------|
| 844  | Finder                                                 | ClassicTitlebar, liquid_glass_off     |
| 985  | ~/Applications/Files.app …/Files                       | ClassicTitlebar, liquid_glass_off     |
| 1092 | /Applications/Claude.app …/Claude                      | ClassicTitlebar, liquid_glass_off     |
| 1872 | /System/Applications/Mail.app …/Mail                   | ClassicTitlebar, liquid_glass_off     |
| 1889 | Calendar                                               | ClassicTitlebar, liquid_glass_off     |
| 1913 | /Applications/Slack.app …/Slack                        | ClassicTitlebar, liquid_glass_off     |
| 1941 | …/AppTranslocation/<uuid>/d/MacPass.app …/MacPass      | ClassicTitlebar, liquid_glass_off     |
| 2129 | Terminal                                               | ClassicTitlebar, liquid_glass_off     |

`firefox` was not running, so `firefox_titlebar` had no live process.
`MacPass` matched by **basename** against its app-translocated path, as
designed.

### 4b. The env is loader-only in injected apps

`ps eww -p <pid>` on every injected GUI app showed the **same** value — just
the loader, never `liblibinfect`:

```
DYLD_INSERT_LIBRARIES=/private/var/ammonia/core/libopener.dylib
```

Verified on Slack (1913), Claude (1092), Mail (1872), Terminal (2129), and on
Slack/Claude helper children (1920, 1924, 1114).

**Why loader-only:** `xpcproxy` sanitises its own environment before exec'ing
the app, so `liblibinfect` (injected into `xpcproxy`) does not carry through;
Layer 1 adds only `libopener` for the allowlisted app. Consequence: the app
has **no `posix_spawn` hook of its own** — that hook lives in `liblibinfect`,
which is not present in the app.

### 4c. Images: parent has tweaks, direct children have only loader+frida

`lsof -p <pid>` filtered to `ammonia/core/*.dylib`:

| PID  | Process                 | fridagum | libopener | tweaks        |
|------|-------------------------|:--------:|:---------:|---------------|
| 1913 | Slack (parent)          | ✓        | ✓         | both tweaks   |
| 1920 | Slack Helper            | ✓        | ✓         | — none        |
| 1092 | Claude (parent)         | ✓        | ✓         | both tweaks   |
| 1114 | Claude Helper           | ✓        | ✓         | — none        |
| 2129 | Terminal (parent)       | ✓        | ✓         | both tweaks   |

Direct children inherit `DYLD_INSERT_LIBRARIES=…libopener` verbatim; the app
has no hook to rebuild/strip it, so `libopener` + frida load. `libopener` then
reads the per-tweak whitelists, finds the child listed nowhere, and loads **no
tweak** — Layer 2 working as intended.

### 4d. Contrast that proves the mechanism: launchd-path children are gated clean

Mail's XPC agents are spawned by launchd through `xpcproxy` (the
`liblibinfect` gating path), not by Mail directly. They are not allowlisted and
came up with **nothing**:

| PID  | Process          | ammonia images | DYLD var |
|------|------------------|:--------------:|:--------:|
| 863  | maild            | 0              | absent   |
| 1880 | icloudmailagent  | 0              | absent   |

So: **launchd-spawned** non-allowlisted children → gated clean. **Children
spawned directly by an injected GUI app** → inherit the loader. That split is
the whole story.

### 4e. Breadth of the leak

| Metric                                            | Count |
|---------------------------------------------------|:-----:|
| processes with `libopener` loaded                 | 19    |
| processes with an actual tweak loaded (intended)  | 8     |
| processes carrying loader+frida but **no tweak**  | 11    |

The 11: Slack Helper ×4 (incl. Renderer), Claude Helper ×4 (incl. Renderer),
`chrome_crashpad_handler` ×2. The crashpad handlers now show `ppid=launchd`
(crashpad re-parents), but carry the loader consistent with inheriting it at
spawn from the Electron app that started them.

**Terminal is the sharp edge:** it is allowlisted, so it hands `libopener` +
frida to every shell and every command launched from it. None of those were
running at the snapshot, but the inheritance applies to all of them.

---

## 5. Deferred decision: strip the loader from inherited environments?

**Not changed yet — this is the pick-up-here section.**

### Where the fix must live
Not in `libinfect`'s `build_spawn_env`: that hook is not present in the injected
GUI app (see 4b), so it never runs for the app's own child spawns. The only
process able to stop the inheritance is the leaker itself → scrub in
**`libopener`'s constructor**: remove its own entry from `environ` so children
do not inherit it. The current process is unaffected (dyld loaded `libopener`
and its tweaks before the constructor runs; `unsetenv` only changes what
children inherit).

### Hazard 1 — never blank the whole variable
In the strict-mode GUI env observed, `DYLD_INSERT_LIBRARIES` holds *only*
`libopener`, so a blanket `unsetenv` is harmless **there**. But it is not safe
in general: `build_spawn_env`'s append path can produce
`liblibinfect:libopener`, and blanking the variable would drop `liblibinfect`,
**severing the injection-propagation chain** — GUI apps launched from that
subtree would no longer be hooked or gated at all. → Remove **only** the
`libopener.dylib` element; do colon-list surgery that preserves every other
entry (handle only / first / middle / last position; avoid partial-string
matches).

### Hazard 2 — thread safety
Do the `unsetenv` in the earliest possible constructor, before the ObjC runtime
and frida spin up threads, to avoid racing a `getenv` on another thread.

### What a correct (opener-only, in-constructor) strip changes
- **Win:** app helpers and everything a listed app spawns (incl. all CLI from
  Terminal) stop loading `libopener` + frida. None were getting a tweak, so
  nothing visible is lost.
- **Unaffected:** normal app launches go through launchd/`xpcproxy`, which
  re-adds `libopener` for allowlisted targets independently of inheritance.

### Check before shipping
1. **loginwindow logout fix** — `loginwindow` carries `libopener`; if the fix
   relies on a *child* of loginwindow inheriting the loader (rather than acting
   in loginwindow itself), the strip breaks it. Verify against the tweak that
   implements the fix first.
2. **Self-re-exec'ing apps** (updaters/relaunch) lose the loader on re-exec and
   come up untweaked until launchd relaunches them. Minor, self-healing,
   one-launch gap.

### Alternative (heavier)
Inject `liblibinfect` into GUI apps too, so their spawns get gated like
launchd's. That puts frida's `posix_spawn` interceptor inside every GUI app —
more invasive and riskier than the loader-only design currently accepts, which
is why the constructor scrub is the lighter option.

---

## 6. How to re-verify / pick up

Re-run these to refresh the snapshot (no sudo needed for your own processes;
the allowlist and whitelist files are world-readable):

```sh
# Layer-1 mode
ls -l /private/var/ammonia/core/ammonia.allowlist && echo strict || echo role-based

# Allowlist == repo copy, and covers the union of tweak whitelists
diff /private/var/ammonia/core/ammonia.allowlist <repo>/ammonia.allowlist

# Tweak over-injection check: every PID mapping a tweak must be whitelisted
for t in ClassicTitlebar firefox_titlebar liquid_glass_off; do
  d=/private/var/ammonia/core/tweaks/$t.dylib
  for p in $(lsof -t "$d" 2>/dev/null | sort -un); do
    exe=$(ps -p "$p" -o comm=); base=${exe##*/}
    grep -qxF "$base" "$d.whitelist" || grep -qxF "$exe" "$d.whitelist" \
      && echo "OK  $t  $base" || echo "LEAK $t  $base"
  done
done

# Loader breadth: libopener count vs tweak count (gap = inheritance leak)
lsof -t /private/var/ammonia/core/libopener.dylib | sort -u | wc -l

# Env of an injected app and one of its helpers (expect loader-only, inherited)
ps eww -p <app_pid>    -o command= | tr ' ' '\n' | grep DYLD_INSERT
ps eww -p <helper_pid> -o command= | tr ' ' '\n' | grep DYLD_INSERT
```

Working scripts from the investigation were left in the session scratchpad
(`audit.sh`, `neg2.sh`) but are trivially reproduced from the above.
