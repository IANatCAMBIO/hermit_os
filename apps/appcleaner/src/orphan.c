#include "orphan.h"
#include "scan.h"
#include "util.h"

#include <ctype.h>
#include <dirent.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/stat.h>
#include <unistd.h>

#define ORPHAN_MAX_TOOLS   8192 /* executables remembered from the search path */
#define ORPHAN_MAX_PACKAGES 8192 /* packages remembered from the package managers */
#define ORPHAN_PACKAGE_MIN 5    /* shortest package name allowed to claim by sitting inside a name */
#define ORPHAN_MIN_TOKEN   3    /* shorter entry names are too generic to attribute to an app */
/*
 * A reported path has at least this many components, so that whatever goes
 * wrong the scan can never offer a volume root or a top-level directory.
 * Two, not three: /Library/Vendor is a legitimate finding and has only two.
 */
#define ORPHAN_MIN_DEPTH   2
#define ORPHAN_MAX_TOKENS  8    /* match tokens taken from one entry name */
#define ORPHAN_TOOL_PREFIX 5    /* shortest tool name allowed to claim by prefix, not equality */
#define ORPHAN_CLAIM_MIN   4    /* shortest entry token allowed to claim by starting an app's name */
/*
 * Shortest entry token allowed to claim by sitting anywhere inside a bundle
 * identifier.  Longer than ORPHAN_CLAIM_MIN because that match is unanchored
 * and so much likelier to be a coincidence: at four, "code" matched
 * com.apple.dt.Xcode and hid every file Visual Studio Code left behind.  A
 * vendor name is long enough to clear this; a word like "code" or "test" is
 * not.
 */
#define ORPHAN_BUNDLE_MIN  8

/*
 * The directories searched, with what each one implies about its contents.
 *
 *   app_private — only applications write here, so an unclaimed entry is
 *                 reported as ORPHAN_CONFIDENCE_STRONG whatever it is named.
 *   dots_only   — consider only entries whose name starts with a dot.  Used
 *                 for the home directory itself, where everything else is the
 *                 user's own documents.
 *
 * Only the entries directly inside each directory are considered.  Going
 * deeper is tempting — ~/Library/Application Support/Google holds both
 * Chrome's and Drive's data, so one dead app can hide under a live one — but
 * the children of a folder a live app owns are that app's own working data
 * (Caches, Service Worker, Partitions), and offering those for deletion
 * would break the app.  One level, so that what is offered is always the
 * whole of what an app left behind.
 *
 * Paths beginning with ~ are expanded at runtime.
 */
static const struct {
    const char *dir;
    int app_private;
    int dots_only;
    int library_root; /* 1: also skip the standard macOS Library folders */
} ORPHAN_DIRS[] = {
    /*
     * Library itself.  Plenty of applications keep their data in
     * ~/Library/<Name> rather than under Application Support — foobar2000,
     * VirtualBox, Arduino — so skipping this level misses them entirely.  It
     * is mostly macOS's own, which is what ORPHAN_KEEP_LIBRARY is for.
     */
    { "~/Library",                         0, 0, 1 },
    { "/Library",                          0, 0, 1 },
    { "~/Library/Application Support",     0, 0, 0 },
    { "~/Library/Caches",                  0, 0, 0 },
    { "~/Library/Preferences",             1, 0, 0 },
    { "~/Library/Preferences/ByHost",      1, 0, 0 },
    { "~/Library/Containers",              1, 0, 0 },
    { "~/Library/Group Containers",        1, 0, 0 },
    { "~/Library/Application Scripts",     1, 0, 0 },
    { "~/Library/Saved Application State", 1, 0, 0 },
    { "~/Library/HTTPStorages",            1, 0, 0 },
    { "~/Library/WebKit",                  1, 0, 0 },
    { "~/Library/Cookies",                 1, 0, 0 },
    { "~/Library/LaunchAgents",            1, 0, 0 },
    { "~/Library/Internet Plug-Ins",       1, 0, 0 },
    { "~/Library/Logs",                    0, 0, 0 },
    { "/Library/Application Support",      0, 0, 0 },
    { "/Library/Caches",                   0, 0, 0 },
    { "/Library/Preferences",              1, 0, 0 },
    { "/Library/LaunchAgents",             1, 0, 0 },
    { "/Library/LaunchDaemons",            1, 0, 0 },
    { "/Library/PrivilegedHelperTools",    1, 0, 0 },
    { "/Library/Logs",                     0, 0, 0 },
    { "/private/var/db/receipts",          1, 0, 0 },
    { "~",                                 0, 1, 0 },
    { "~/.config",                         0, 0, 0 },
    { "~/.cache",                          0, 0, 0 },
    { "~/.local/share",                    0, 0, 0 },
    { "~/.local/state",                    0, 0, 0 },
};
#define ORPHAN_DIR_COUNT ((int)(sizeof(ORPHAN_DIRS) / sizeof(ORPHAN_DIRS[0])))

/*
 * Directories searched for the command-line programs that are installed, on
 * top of whatever PATH holds.  A launched .app inherits only
 * /usr/bin:/bin:/usr/sbin:/sbin, so PATH alone would miss nearly everything
 * the user installed themselves and report its settings as leftovers.
 */
static const char *const ORPHAN_BIN_DIRS[] = {
    "/usr/bin", "/bin", "/usr/sbin", "/sbin", "/usr/libexec",
    "/usr/local/bin", "/usr/local/sbin",
    "/opt/homebrew/bin", "/opt/homebrew/sbin",
    "/opt/local/bin", "/opt/local/sbin",
    "~/bin", "~/.local/bin", "~/.cargo/bin", "~/go/bin", "~/.bun/bin",
    "~/.deno/bin", "~/.npm-global/bin", "~/.yarn/bin",
    NULL
};

/*
 * The package managers, and where each one records what it has installed.
 *
 * Software installed this way is installed software: it is no more a leftover
 * than an app in /Applications, and its support files must be treated the
 * same.  Neither the search path nor the application folders is enough to see
 * it.  A package's name often differs from the program it installs — MacPorts
 * calls the port that owns /Library/LaunchDaemons/org.macports.*.plist
 * "macports", while the program on the path is "port" — and plenty of
 * packages install no program of their own at all.
 *
 * Each manager keeps one directory per installed package, so a single readdir
 * names everything it has put on this machine, with no subprocess and no
 * dependency on the manager being runnable.  A manager counts as installed
 * when any of its registries can be opened, and its own name is then an
 * identity in its own right: MacPorts and Homebrew both leave files named
 * after themselves, and neither ships a package of that name.
 */
static const struct {
    const char *name;
    const char *registry[3];
} ORPHAN_PACKAGE_MANAGERS[] = {
    { "macports", { "/opt/local/var/macports/software", NULL, NULL } },
    /* Homebrew on Apple silicon, then the Intel prefix. */
    { "homebrew", { "/opt/homebrew/Cellar", "/opt/homebrew/Caskroom", NULL } },
    { "homebrew", { "/usr/local/Cellar", "/usr/local/Caskroom", NULL } },
};
#define ORPHAN_MANAGER_COUNT ((int)(sizeof(ORPHAN_PACKAGE_MANAGERS) / sizeof(ORPHAN_PACKAGE_MANAGERS[0])))

/*
 * Names that belong to macOS, to a hardware driver, or to a developer tool
 * cache rather than to an application, and so are never reported.  They are
 * here because no installed app and no executable on PATH is named after
 * them, which would otherwise leave them looking like leftovers.  Matched
 * case-insensitively against the whole entry name.
 */
static const char *const ORPHAN_KEEP_NAMES[] = {
    /* macOS itself, under Application Support, Preferences, Caches and Logs */
    "Accounts", "AddressBook", "AddressBookPlugIns", "ADPrivacyPrefs", "Apple",
    "AppleMediaServices", "AppleTV", "App Store", "Audio", "ByHost",
    "CallHistoryDB", "CallHistoryTransactions", "CloudDocs", "CloudKit",
    "CoreDuet", "CoreFollowUp", "CrashReporter", "DiagnosticReports",
    "DiskImages", "Dock", "FaceTime", "FeatureFlags", "FileProvider", "Fonts",
    "FrontBoard", "GameKit", "Group Containers", "iCloud", "icdd",
    "Keyboard", "Keychains", "Knowledge", "Logging", "MobileMeAccounts",
    "MobileSync", "OpenDirectory", "PerfPowerServices", "PreferencePanes",
    "Receipts", "SafariSafeBrowsing", "Screen Sharing", "ScreenRecordings",
    "Spotlight", "Suggestions", "SyncServices", "SystemConfiguration",
    "SystemMigration", "SystemProfiler", "TV", "VoiceTrigger",
    "AMSDataMigrator", "AMSDataMigratorTool", "Animoji", "AppAnalytics",
    "appplaceholdersyncd", "ARFileCache", "askpermissiond", "Assistant",
    "AvatarCache", "Avatar Cache Index", "Baseband", "BTServer", "ColorSync",
    "Desktop Pictures", "DifferentialPrivacy", "executorchcoreml",
    "GeoServices", "IdentityService", "iLifeMediaBrowser", "livefsd",
    "LSMImageCache", "PassKit", "PrivacyPreservingMeasurement", "SESStorage",
    "SharedImageCache", "stickersd", "TrickPlay", "tvapp_bag", "WebPush",
    "WindowServer", "Xsan",
    /* Hardware, networking and printing support laid down by macOS */
    "Printers", "Bluetooth", "Sandbox", "Security", "Extensions",
    /* Freedesktop/GTK conventions shared by every port, owned by none */
    "gtk-2.0", "gtk-3.0", "gtk-4.0", "icons", "themes", "fonts", "mime",
    "applications", "recently-used.xbel",
    /* Developer tool caches with no matching program name on PATH */
    "Homebrew", "go-build", "node-gyp", "typescript", "ms-playwright",
    "pre-commit", "virtualenv", "pipenv", "pip", "wheel", "setuptools",
    "JS", "Yarn", "electron", "electron-builder", "esbuild", "puppeteer",
    "selenium", "huggingface", "matplotlib", "fontconfig", "clangd",
    "mesa_shader_cache", "ccache", "sccache", "coursier", "sbt", "gradle",
    "maven", "bazel", "lima", "containerd",
    NULL
};

/*
 * The standard folders of ~/Library and /Library, which belong to macOS
 * rather than to any application.  Only consulted for those two directories,
 * because many of these names — "Developer", "Scripts", "Audio", "Fonts" —
 * are ones an application may perfectly well use one level further down.
 *
 * The folders the scan descends into itself (Application Support, Caches,
 * Preferences and the rest) are here too: they are containers, never
 * candidates.
 */
static const char *const ORPHAN_KEEP_LIBRARY[] = {
    /* Containers this scan walks separately */
    "Application Scripts", "Application Support", "Caches", "Containers",
    "Cookies", "Group Containers", "GroupContainersAlias", "HTTPStorages",
    "Internet Plug-Ins", "LaunchAgents", "LaunchDaemons", "Logs",
    "Preferences", "PrivilegedHelperTools", "Saved Application State",
    "WebKit",
    /* ~/Library, as macOS lays it out */
    "Accessibility", "Accounts", "Apple Scripts", "AppleMediaServices",
    "Assistant", "Assistants", "Audio", "Autosave Information", "Biome",
    "Calendars", "CallServices", "CloudStorage", "ColorPickers", "Colors",
    "ColorSync", "Compositions", "Contacts", "ContainerManager",
    "CoreFollowUp", "Daemon Containers", "DataAccess",
    "DataDeliveryServices", "DES", "Developer", "Dictionaries",
    "DoNotDisturb", "DuetExpertCenter", "Favorites", "Finance",
    "FinanceBackup", "FontCollections", "Fonts", "Fonts (Removed)",
    "FrontBoard", "GameKit", "homeenergyd", "HomeKit", "IdentityServices",
    "Input Methods", "IntelligencePlatform", "Intents", "iTunes", "Keyboard",
    "Keyboard Layouts", "KeyboardServices", "Keychains", "LanguageModeling",
    "LockdownMode", "Mail", "Maps", "MediaAnalysis", "Messages", "Metadata",
    "Mobile Documents", "MobileDevice", "News", "Passes", "PDF Services",
    "PersonalizationPortrait", "Photos", "PPM", "PreferencePanes",
    "Printers", "PrivateCloudCompute", "Python", "PythonWrapper",
    "QuickLook", "Receipts", "Reminders", "ResponseKit", "Safari",
    "SafariSafeBrowsing", "SafariSandboxBroker", "SafariTechnologyPreview",
    "Saved Searches", "Screen Savers", "ScreenRecordings", "Scripts",
    "Services", "Sharing", "Shortcuts", "Sounds", "Speech", "Spelling",
    "Spotlight", "Staging", "StatusKit", "studentd", "Suggestions",
    "SyncedPreferences", "Translation", "Trial", "UnifiedAssetFramework",
    "Weather", "Widgets", "Workflows",
    /* /Library, as macOS lays it out */
    "Apple", "AppStore", "Bluetooth", "Catacomb", "Components",
    "Contextual Menu Items", "CoreAnalytics", "CoreMediaIO",
    "DirectoryServices", "Documentation", "DriverExtensions", "Extensions",
    "Filesystems", "Frameworks", "GPUBundles", "Graphics", "Image Capture",
    "InstallerSandboxes", "Java", "KernelCollections", "Managed Preferences",
    "OpenDirectory", "OSAnalytics", "Perl", "Ruby", "Sandbox",
    "ScriptingAdditions", "Security", "StagedDriverExtensions",
    "StagedExtensions", "StartupItems", "SystemExtensions",
    "SystemMigration", "SystemProfiler", "Tcl", "Updates", "User Pictures",
    "User Template", "Video", "WebServer",
    NULL
};

/*
 * Home-directory dot-entries that are shell configuration, credentials or
 * command history: never an application's leftovers, and painful to lose.
 * Application vendors' dot-directories (.vscode, .android, .ollama and the
 * like) are deliberately absent, since finding those is the point of the
 * scan — an installed app or a program on PATH claims them while it is still
 * there.
 */
static const char *const ORPHAN_KEEP_DOTS[] = {
    ".Trash", ".ssh", ".gnupg", ".aws", ".azure", ".config", ".cache",
    ".local", ".claude", ".claude.json", ".netrc", ".authinfo",
    ".zshrc", ".zshenv", ".zprofile", ".zlogin", ".zlogout", ".zsh_history",
    ".zsh_sessions", ".zcompdump", ".bashrc", ".bash_profile", ".bash_login",
    ".bash_history", ".bash_sessions", ".profile", ".inputrc", ".hushlogin",
    ".gitconfig", ".gitignore", ".gitignore_global", ".git-credentials",
    ".npmrc", ".yarnrc", ".curlrc", ".wgetrc", ".editorconfig",
    ".vimrc", ".vim", ".viminfo", ".emacs", ".emacs.d", ".tmux.conf",
    ".screenrc", ".terminfo", ".lesshst", ".python_history",
    ".node_repl_history", ".sqlite_history", ".psql_history",
    ".mysql_history", ".irb_history", ".lldb", ".subversion", ".cvspass",
    ".CFUserTextEncoding", ".DS_Store", ".localized", ".Xauthority",
    ".kube", ".minikube", ".terraform.d", ".ansible", ".vagrant.d", ".pki",
    ".password-store", ".docker", ".colima",
    ".cargo", ".rustup", ".nvm", ".npm", ".yarn", ".pnpm-store", ".pyenv",
    ".rbenv", ".rvm", ".nodenv", ".jenv", ".sdkman", ".asdf", ".gem",
    ".bundle", ".m2", ".gradle", ".ivy2", ".sbt", ".stack", ".cabal",
    ".opam", ".oh-my-zsh", ".fzf", ".fzf.zsh", ".p10k.zsh",
    NULL
};

/*
 * scan_state_t — everything a location walk needs that does not change
 * during the scan, so the recursion carries one pointer rather than ten
 * arguments.
 */
typedef struct {
    const app_fingerprint_t *fps;
    int fp_count;
    int package_from; /* index in fps where the package-manager entries start */
    char (*tools)[SCAN_TOKEN_MAX];
    int tool_count;
    int sensitivity;
    orphan_progress_fn progress;
    void *ctx;
    orphan_list_t *list;
    int cancelled;
} scan_state_t;

/*
 * in_list — case-insensitive membership test against a NULL-terminated table.
 *
 * Inputs:  name — entry name
 *          list — NULL-terminated array of names
 * Output:  1 if name is in list, 0 otherwise.
 */
static int
in_list(const char *name, const char *const *list)
{
    for (int i = 0; list[i]; i++) {
        if (strcasecmp(name, list[i]) == 0)
            return 1;
    }
    return 0;
}

/*
 * name_is_bundle_id — does the name look like a reverse-DNS bundle
 * identifier ("com.foo.bar", "us.zoom.xos")?  Only an application picks a
 * name of that shape, which is what makes an unclaimed one a strong signal.
 *
 * Inputs:  name — entry name, must not be NULL
 * Output:  1 if the name is bundle-identifier shaped, 0 otherwise.
 */
static int
name_is_bundle_id(const char *name)
{
    const char *dot = strchr(name, '.');
    size_t head;

    if (dot == NULL || strchr(name, ' ') != NULL)
        return 0;
    head = (size_t)(dot - name);
    if (head < 2 || head > 4)
        return 0;
    for (size_t i = 0; i < head; i++) {
        if (name[i] < 'a' || name[i] > 'z')
            return 0;
    }
    return dot[1] != '\0';
}

/*
 * name_is_uuid — is the name nothing but a UUID?
 *
 * macOS keys some per-app sandbox directories by UUID
 * (~/Library/Application Scripts/DE6A53D1-...).  Such a name identifies no
 * application, so the entry can never be grouped under the app that left it
 * and reporting it would only be noise.
 *
 * Inputs:  name — entry name, must not be NULL
 * Output:  1 if the whole name is a UUID, 0 otherwise.
 */
static int
name_is_uuid(const char *name)
{
    static const int lengths[] = { 8, 4, 4, 4, 12 };
    const char *p = name;

    for (int group = 0; group < 5; group++) {
        for (int i = 0; i < lengths[group]; i++, p++) {
            if (!isxdigit((unsigned char)*p))
                return 0;
        }
        if (group < 4 && *p++ != '-')
            return 0;
    }
    return *p == '\0';
}

/*
 * strip_container_prefix — drop the prefixes macOS puts in front of a
 * container directory's name, leaving the app's own identifier: the
 * ten-character code-signing team ID of ~/Library/Group Containers
 * ("ABCDE12345.com.foo.bar") and the "group." of an app-group container.
 * Either one left in place stops the name matching the app it belongs to.
 *
 * Inputs:  name — entry name, must not be NULL
 * Output:  pointer into name, past any prefixes it had.
 */
static const char *
strip_container_prefix(const char *name)
{
    for (;;) {
        const char *dot = strchr(name, '.');
        int is_team_id = dot != NULL && dot - name == 10;

        if (dot == NULL)
            return name;
        if (strncmp(name, "group.", 6) == 0) {
            name += 6;
            continue;
        }
        for (const char *p = name; is_team_id && p < dot; p++) {
            if (!((*p >= 'A' && *p <= 'Z') || (*p >= '0' && *p <= '9')))
                is_team_id = 0;
        }
        if (!is_team_id)
            return name;
        name = dot + 1;
    }
}

/*
 * label_rank — how presentable an entry name is as a group heading:
 *   3 — a display name, with spaces or capitals and no dots ("Sublime Text")
 *   2 — a plain lowercase word ("obsidian")
 *   1 — a bundle identifier or other dotted name ("com.sublimetext.3")
 *
 * Inputs:  name — entry name with any leading dot already removed
 * Output:  the rank.
 */
static int
label_rank(const char *name)
{
    if (strchr(name, '.') != NULL)
        return 1;
    for (const char *p = name; *p; p++) {
        if (*p == ' ' || (*p >= 'A' && *p <= 'Z'))
            return 3;
    }
    return 2;
}

/*
 * path_depth — count the non-empty components of an absolute path, used as a
 * last guard so the scan can never offer to delete a volume root or a
 * top-level directory.
 *
 * Inputs:  path — filesystem path
 * Output:  number of components.
 */
static int
path_depth(const char *path)
{
    int depth = 0;

    for (const char *p = path; *p; p++) {
        if (*p == '/' && p[1] != '\0' && p[1] != '/')
            depth++;
    }
    return depth;
}

/*
 * add_tool_dir — add the names of the entries of one binary directory to the
 * tool table.
 *
 * Inputs:  dir   — directory to read; a leading ~ is expanded
 *          tools — the table being filled
 *          count — current number of names, updated
 *          max   — capacity of tools
 * Output:  none.
 */
static void
add_tool_dir(const char *dir, char (*tools)[SCAN_TOKEN_MAX], int *count, int max)
{
    char expanded[APP_MAX_PATH];
    struct dirent *ent;
    DIR *d;

    path_expand(dir, expanded, sizeof(expanded));
    d = opendir(expanded);
    if (d == NULL)
        return;
    while ((ent = readdir(d)) != NULL && *count < max) {
        if (ent->d_name[0] == '.')
            continue;
        scan_name_token(ent->d_name, tools[*count], SCAN_TOKEN_MAX);
        if (tools[*count][0] != '\0')
            (*count)++;
    }
    closedir(d);
}

/*
 * load_path_tools — collect the names of the command-line programs installed
 * on this machine.
 *
 * Command-line programs keep their settings where applications do
 * (~/.docker, ~/Library/Application Support/gh) and most are installed with
 * no .app bundle at all, so without this every one of them would look like a
 * leftover.  Both the inherited PATH and a fixed list of the usual binary
 * directories are read, because a launched .app inherits only
 * /usr/bin:/bin:/usr/sbin:/sbin — the user's own PATH never reaches it.
 *
 * Names are stored as match tokens; see claimed() for how they are compared.
 *
 * Inputs:  count — set to the number of names collected
 * Output:  heap-allocated array of tokens; caller frees.  NULL on failure,
 *          with count set to 0.
 */
static char (*load_path_tools(int *count))[SCAN_TOKEN_MAX]
{
    char (*tools)[SCAN_TOKEN_MAX] = malloc((size_t)ORPHAN_MAX_TOOLS * SCAN_TOKEN_MAX);
    const char *path_env = getenv("PATH");
    char *copy, *save = NULL;
    int n = 0;

    *count = 0;
    if (tools == NULL)
        return NULL;

    for (int i = 0; ORPHAN_BIN_DIRS[i]; i++)
        add_tool_dir(ORPHAN_BIN_DIRS[i], tools, &n, ORPHAN_MAX_TOOLS);

    if (path_env != NULL && (copy = strdup(path_env)) != NULL) {
        for (char *dir = strtok_r(copy, ":", &save); dir != NULL;
             dir = strtok_r(NULL, ":", &save))
            add_tool_dir(dir, tools, &n, ORPHAN_MAX_TOOLS);
        free(copy);
    }

    *count = n;
    return tools;
}

/*
 * load_packages — everything the package managers have installed, as app
 * identities.
 *
 * These are matched exactly as the installed applications are: a package is
 * installed software, so the same fingerprint and the same comparisons decide
 * what it owns.  See ORPHAN_PACKAGE_MANAGERS for why the search path and the
 * application folders do not already cover them.
 *
 * Inputs:  count — set to the number of records
 * Output:  heap-allocated array of app_info_t carrying only a name; caller
 *          frees. NULL on failure, with count set to 0.
 */
static app_info_t *
load_packages(int *count)
{
    app_info_t *packages = calloc(ORPHAN_MAX_PACKAGES, sizeof(*packages));
    int n = 0;

    *count = 0;
    if (packages == NULL)
        return NULL;

    for (int m = 0; m < ORPHAN_MANAGER_COUNT; m++) {
        int installed = 0;

        for (int r = 0; ORPHAN_PACKAGE_MANAGERS[m].registry[r] != NULL; r++) {
            DIR *d = opendir(ORPHAN_PACKAGE_MANAGERS[m].registry[r]);
            struct dirent *ent;

            if (d == NULL)
                continue;
            installed = 1;
            while ((ent = readdir(d)) != NULL && n < ORPHAN_MAX_PACKAGES) {
                if (ent->d_name[0] == '.')
                    continue;
                snprintf(packages[n].name, sizeof(packages[n].name), "%s", ent->d_name);
                n++;
            }
            closedir(d);
        }
        if (installed && n < ORPHAN_MAX_PACKAGES) {
            snprintf(packages[n].name, sizeof(packages[n].name), "%s",
                     ORPHAN_PACKAGE_MANAGERS[m].name);
            n++;
        }
    }
    *count = n;
    return packages;
}

/*
 * entry_tokens — the match tokens an entry name offers, most specific to the
 * app first.
 *
 * A bundle identifier contributes each of its components after the
 * reverse-DNS prefix, so "org.mozilla.firefox" offers "mozilla" and
 * "firefox" and can therefore be grouped with a plainly named "Firefox"
 * folder.  Every name also offers itself, whole.  Tokens are compared for
 * equality and never by containment: "code" sits inside "opencode",
 * "codex" and "keepcodertelegram", and grouping on that would file
 * unrelated apps' files together under one checkbox.
 *
 * Inputs:  identity — entry name, container prefix and leading dot removed
 *          tokens   — filled with up to max tokens, the first being the one a
 *                     new group is keyed on
 *          max      — capacity of tokens
 * Output:  number of tokens written; 0 if the name is too generic to use.
 */
static int
entry_tokens(const char *identity, char (*tokens)[SCAN_TOKEN_MAX], int max)
{
    char base[APP_MAX_NAME];
    char whole[SCAN_TOKEN_MAX];
    int n = 0;

    scan_name_base(identity, base, sizeof(base));
    scan_name_token(identity, whole, sizeof(whole));

    if (name_is_bundle_id(base)) {
        char split[APP_MAX_NAME];
        char *save = NULL;
        int component = 0;

        snprintf(split, sizeof(split), "%s", base);
        /* max - 1: the last slot is kept for the whole name below. */
        for (char *part = strtok_r(split, ".", &save); part != NULL && n < max - 1;
             part = strtok_r(NULL, ".", &save)) {
            /* Skip the reverse-DNS prefix: "com", "org", "io" name nobody. */
            if (component++ == 0)
                continue;
            scan_name_token(part, tokens[n], SCAN_TOKEN_MAX);
            if (strlen(tokens[n]) >= ORPHAN_MIN_TOKEN)
                n++;
        }
    }

    if (n < max && strlen(whole) >= ORPHAN_MIN_TOKEN) {
        int already = 0;

        for (int i = 0; i < n; i++) {
            if (strcmp(tokens[i], whole) == 0)
                already = 1;
        }
        if (!already)
            snprintf(tokens[n++], SCAN_TOKEN_MAX, "%s", whole);
    }
    return n;
}

/*
 * claimed — is this entry owned by something that is still installed?
 *
 * Inputs:  name        — entry name, container prefix removed
 *          tokens      — the entry's match tokens, most specific first
 *          token_count — how many
 *          state       — the scan state, holding the app and tool tables
 * Output:  1 if an installed app or a program on PATH claims it, 0 if not.
 */
static int
claimed(const char *name, char (*tokens)[SCAN_TOKEN_MAX], int token_count,
        const scan_state_t *state)
{
    /*
     * Only the vendor token and the whole name are tested against the apps'
     * own names.  A middle component of a bundle identifier — "helper",
     * "update", "service" — turns up in too many unrelated app names to be
     * evidence of anything.
     */
    const char *claiming[2] = { tokens[0], tokens[token_count - 1] };
    const char *whole = tokens[token_count - 1];

    for (int i = 0; i < state->fp_count; i++) {
        const app_fingerprint_t *fp = &state->fps[i];

        /*
         * A package manager's inventory runs to hundreds of libraries named
         * "git", "icu", "nss", "popt".  They are installed software and own
         * their files like anything else, but a name that short, looked for
         * inside other names, claims half the disk: "icu" sits inside
         * "ridiculousfish", "nss" inside "NSStatusBarDemo", "git" inside
         * "github-copilot".  A short package name therefore has to be one of
         * the entry's tokens outright; a distinctive one is matched exactly
         * as an application is.  Application names do not need this — there
         * are tens of them, not hundreds, and they are chosen to be
         * recognisable rather than terse.
         */
        if (i >= state->package_from && strlen(fp->normalized_name) < ORPHAN_PACKAGE_MIN) {
            for (int t = 0; t < token_count; t++) {
                if (strcmp(tokens[t], fp->normalized_name) == 0)
                    return 1;
            }
            continue;
        }

        if (scan_name_matches(name, fp, state->sensitivity))
            return 1;
        /*
         * scan_name_matches asks whether the file's name contains the app's,
         * which is how support files are normally named: Netskope Client
         * leaves com.netskope.stagentui.plist behind.  A folder named for the
         * app alone is the other way round — "Netskope" against an app called
         * "Netskope Client" — and would otherwise look unowned, so the
         * containment is tested in both directions.
         *
         * The reverse direction is anchored at the front.  Software is named
         * by extending its own name rightwards, so a folder belonging to an
         * app starts with the app's name; a name that merely turns up
         * somewhere in the middle of a longer one is a coincidence.  Left
         * unanchored this claimed every Microsoft file on the disk, because a
         * MacPorts port happens to be called
         * py313-microsoft-security-utilities-secret-masker.
         */
        for (int t = 0; t < 2; t++) {
            size_t len = strlen(claiming[t]);

            if (len < ORPHAN_CLAIM_MIN)
                continue;
            if (strncmp(fp->normalized_name, claiming[t], len) == 0 ||
                strncmp(fp->letters_only, claiming[t], len) == 0 ||
                strncmp(fp->bundle_tail, claiming[t], len) == 0 ||
                strncmp(fp->full_bundle, claiming[t], len) == 0)
                return 1;
            /*
             * The bundle identifier alone is also searched right through,
             * because its middle holds the vendor: LuLu is
             * com.objective-see.lulu.app, and /Library/Objective-See is its
             * vendor folder.  A bundle identifier is a structured name whose
             * parts are real vendor and product names, so a hit inside one
             * means something — unlike a hit inside free-form text, which is
             * what made the unanchored rule above untenable.  Packages carry
             * no bundle identifier, so they cannot reach this.
             */
            if (len >= ORPHAN_BUNDLE_MIN && fp->full_bundle[0] &&
                strstr(fp->full_bundle, claiming[t]) != NULL)
                return 1;
        }
    }

    /*
     * Command-line programs are matched on the whole name only: their data
     * directory is named after the program ("~/.docker" for docker), never
     * after one component of a bundle identifier.
     */
    for (int i = 0; i < state->tool_count; i++) {
        size_t tool_len = strlen(state->tools[i]);

        if (strcmp(whole, state->tools[i]) == 0)
            return 1;
        /*
         * A tool's own name at the front of a longer name is the usual
         * pattern for its data ("claude" owning "ClaudeCode", "docker"
         * owning "docker-desktop"). Short names are excluded: "code" and
         * "open" are both programs, and either would claim half the disk.
         */
        if (tool_len >= ORPHAN_TOOL_PREFIX && strncmp(whole, state->tools[i], tool_len) == 0)
            return 1;
    }
    return 0;
}

/*
 * group_for — find the group these tokens belong to, creating it if there is
 * none.  A group is keyed on one token and an entry joins it when any of its
 * own tokens is that exact token, which is what puts "Firefox" and
 * "org.mozilla.firefox.plist" under one heading.
 *
 * Inputs:  list        — the list being built
 *          tokens      — the entry's tokens, most specific first
 *          token_count — how many, at least 1
 * Output:  the group, or NULL if it could not be allocated.
 */
static orphan_group_t *
group_for(orphan_list_t *list, char (*tokens)[SCAN_TOKEN_MAX], int token_count)
{
    for (int i = 0; i < list->count; i++) {
        orphan_group_t *group = &list->groups[i];

        for (int t = 0; t < token_count; t++) {
            if (strcmp(group->token, tokens[t]) == 0)
                return group;
        }
    }

    if (list->count >= list->capacity) {
        int capacity = list->capacity ? list->capacity * 2 : 32;
        orphan_group_t *grown = realloc(list->groups, (size_t)capacity * sizeof(*grown));

        if (grown == NULL)
            return NULL;
        list->groups = grown;
        list->capacity = capacity;
    }

    orphan_group_t *group = &list->groups[list->count++];

    memset(group, 0, sizeof(*group));
    snprintf(group->token, sizeof(group->token), "%s", tokens[0]);
    return group;
}

/*
 * group_add — record one leftover item under the group its token belongs to,
 * and keep the group's heading, totals and confidence up to date.
 *
 * Inputs:  list        — the list being built
 *          tokens      — the entry's match tokens, most specific first
 *          token_count — how many
 *          label       — the entry name to offer as the group's heading
 *          path       — full path of the item
 *          size       — bytes it occupies
 *          modified   — its modification time
 *          confidence — ORPHAN_CONFIDENCE_*
 * Output:  none; the item is dropped if memory runs out.
 */
static void
group_add(orphan_list_t *list, char (*tokens)[SCAN_TOKEN_MAX], int token_count,
          const char *label, const char *path, int64_t size, time_t modified,
          int confidence)
{
    orphan_group_t *group = group_for(list, tokens, token_count);
    int rank;

    if (group == NULL)
        return;
    if (group->count >= group->capacity) {
        int capacity = group->capacity ? group->capacity * 2 : 8;
        orphan_item_t *grown = realloc(group->items, (size_t)capacity * sizeof(*grown));

        if (grown == NULL)
            return;
        group->items = grown;
        group->capacity = capacity;
    }

    orphan_item_t *item = &group->items[group->count++];

    snprintf(item->path, sizeof(item->path), "%s", path);
    item->size = size;
    item->modified = modified;
    item->confidence = confidence;

    group->total_size += size;
    if (modified > group->modified)
        group->modified = modified;
    if (confidence > group->confidence)
        group->confidence = confidence;

    /* The clearest name wins; between equals, the shorter one. */
    rank = label_rank(label);
    if (rank > group->label_rank ||
        (rank == group->label_rank && strlen(label) < strlen(group->label))) {
        group->label_rank = rank;
        snprintf(group->label, sizeof(group->label), "%s", label);
    }

    list->item_count++;
    list->total_size += size;
}

/*
 * report_progress — tell the caller where the scan is and ask whether to go
 * on.
 *
 * Inputs:  state — the scan state; its cancelled flag is set on a stop
 *          where — the directory or item being looked at
 * Output:  1 to carry on, 0 to stop.
 */
static int
report_progress(scan_state_t *state, const char *where)
{
    if (state->cancelled)
        return 0;
    if (state->progress != NULL && !state->progress(where, state->ctx))
        state->cancelled = 1;
    return !state->cancelled;
}

/*
 * scan_location — walk one directory, reporting the entries nothing installed
 * claims.
 *
 * Inputs:  state        — the scan state
 *          dir          — directory to walk, already expanded
 *          app_private  — 1 if only applications write here
 *          dots_only    — 1 to consider only entries whose name starts with a dot
 *          library_root — 1 to also skip the standard macOS Library folders
 * Output:  none; findings are added to state->list.
 */
static void
scan_location(scan_state_t *state, const char *dir, int app_private, int dots_only,
              int library_root)
{
    DIR *d = opendir(dir);
    struct dirent *ent;

    if (d == NULL)
        return;

    while ((ent = readdir(d)) != NULL) {
        const char *name = ent->d_name;
        const char *identity;
        char tokens[ORPHAN_MAX_TOKENS][SCAN_TOKEN_MAX];
        char base[APP_MAX_NAME];
        char child[APP_MAX_PATH];
        struct stat st;
        size_t name_len = strlen(name);
        int64_t size;
        int token_count;
        int confidence;

        if (strcmp(name, ".") == 0 || strcmp(name, "..") == 0)
            continue;
        /* Dot-entries belong to the home-directory pass and nowhere else. */
        if (dots_only ? name[0] != '.' : name[0] == '.')
            continue;
        if (strncasecmp(name, "com.apple.", 10) == 0)
            continue;
        /*
         * An application bundle found out here is an installed app, whatever
         * Spotlight thinks, and uninstalling one is the other half of this
         * program.  Never offer it as a leftover file.
         */
        if (name_len > 4 && strcasecmp(name + name_len - 4, ".app") == 0)
            continue;
        if (in_list(name, ORPHAN_KEEP_NAMES) || in_list(name, ORPHAN_KEEP_DOTS))
            continue;
        if (library_root && in_list(name, ORPHAN_KEEP_LIBRARY))
            continue;

        identity = strip_container_prefix(name);
        if (name_is_uuid(identity))
            continue;
        if (identity[0] == '.')
            identity++;
        token_count = entry_tokens(identity, tokens, ORPHAN_MAX_TOKENS);
        if (token_count == 0)
            continue;

        snprintf(child, sizeof(child), "%s/%s", dir, name);
        if (lstat(child, &st) != 0)
            continue;
        if (claimed(identity, tokens, token_count, state))
            continue;
        if (path_depth(child) < ORPHAN_MIN_DEPTH)
            continue;
        if (!report_progress(state, child))
            break;

        size = S_ISDIR(st.st_mode) ? dir_size(child) : (int64_t)st.st_size;
        /*
         * A home-directory dot-entry is always weak: its name is the only
         * evidence there is, and plenty of them belong to tools rather than
         * to applications.
         */
        scan_name_base(identity, base, sizeof(base));
        confidence = !dots_only && (app_private || name_is_bundle_id(base))
                   ? ORPHAN_CONFIDENCE_STRONG : ORPHAN_CONFIDENCE_WEAK;
        group_add(state->list, tokens, token_count, identity, child, size,
                  st.st_mtime, confidence);
    }
    closedir(d);
}

/*
 * by_size — group order for qsort: largest first, then by heading so the list
 * is stable between scans.
 *
 * Inputs:  a, b — orphan_group_t pointers
 * Output:  negative, zero or positive in qsort's convention.
 */
static int
by_size(const void *a, const void *b)
{
    const orphan_group_t *ga = a, *gb = b;

    if (ga->total_size != gb->total_size)
        return ga->total_size < gb->total_size ? 1 : -1;
    return strcasecmp(ga->label, gb->label);
}

/*
 * by_path — item order within a group for qsort.
 *
 * Inputs:  a, b — orphan_item_t pointers
 * Output:  negative, zero or positive in qsort's convention.
 */
static int
by_path(const void *a, const void *b)
{
    const orphan_item_t *ia = a, *ib = b;

    return strcmp(ia->path, ib->path);
}

orphan_list_t *
orphan_scan(const app_info_t *apps, int app_count, int sensitivity,
            orphan_progress_fn progress, void *ctx)
{
    orphan_list_t *list = calloc(1, sizeof(*list));
    int package_count = 0;
    app_info_t *packages = load_packages(&package_count);
    int fp_count = app_count + package_count;
    app_fingerprint_t *fps = fp_count > 0 ? calloc((size_t)fp_count, sizeof(*fps)) : NULL;
    scan_state_t state;

    if (list == NULL || (fp_count > 0 && fps == NULL)) {
        free(list);
        free(fps);
        free(packages);
        return NULL;
    }

    /*
     * Fingerprints are built at ENHANCED even when matching at DEEP: the only
     * token DEEP adds is the code-signing team ID, and reading it means one
     * codesign call per app — minutes for a disk's worth of apps.  Everything
     * else DEEP matches on, the company component included, is derived from
     * the bundle ID and costs nothing.
     */
    for (int i = 0; i < app_count; i++)
        scan_fingerprint(&apps[i], &fps[i], SCAN_SENSITIVITY_ENHANCED);
    for (int i = 0; i < package_count; i++)
        scan_fingerprint(&packages[i], &fps[app_count + i], SCAN_SENSITIVITY_ENHANCED);
    free(packages);

    memset(&state, 0, sizeof(state));
    state.fps = fps;
    state.fp_count = fp_count;
    state.package_from = app_count;
    state.tools = load_path_tools(&state.tool_count);
    state.sensitivity = sensitivity;
    state.progress = progress;
    state.ctx = ctx;
    state.list = list;

    for (int i = 0; i < ORPHAN_DIR_COUNT && !state.cancelled; i++) {
        char expanded[APP_MAX_PATH];

        path_expand(ORPHAN_DIRS[i].dir, expanded, sizeof(expanded));
        if (!report_progress(&state, expanded))
            break;
        scan_location(&state, expanded, ORPHAN_DIRS[i].app_private,
                      ORPHAN_DIRS[i].dots_only, ORPHAN_DIRS[i].library_root);
    }

    list->cancelled = state.cancelled;
    qsort(list->groups, (size_t)list->count, sizeof(*list->groups), by_size);
    for (int i = 0; i < list->count; i++)
        qsort(list->groups[i].items, (size_t)list->groups[i].count,
              sizeof(*list->groups[i].items), by_path);

    free(state.tools);
    free(fps);
    return list;
}

void
orphan_free(orphan_list_t *list)
{
    if (list == NULL)
        return;
    for (int i = 0; i < list->count; i++)
        free(list->groups[i].items);
    free(list->groups);
    free(list);
}
