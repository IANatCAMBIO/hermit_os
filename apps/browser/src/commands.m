/*
 * commands.m — see commands.h.
 */

#import "commands.h"

#include "identity.h"

/* Shorthand for the table's modifier column, as in Tasks' table.           */
enum {
    cmd       = NSEventModifierFlagCommand,
    cmd_shift = NSEventModifierFlagCommand | NSEventModifierFlagShift,
    cmd_opt   = NSEventModifierFlagCommand | NSEventModifierFlagOption,
    cmd_ctrl  = NSEventModifierFlagCommand | NSEventModifierFlagControl,
    app       = SharedCommandScopeApp,
    win       = SharedCommandScopeWindow,
};

/* The table.  Shortcuts follow the Mac browsers' conventions.               */
static const shared_command_t commands[] = {
    /* ── The app delegate's ── */
    { @"about",               @"About " @BROWSER_APP_NAME,  @"",  0,         app, nil, nil },
    { @"settings",            @"Settings…",            @",", cmd,       app, nil, nil },
    { @"help",                @BROWSER_APP_NAME @" Help",   @"?", cmd,       app, nil, nil },
    { @"new-window",          @"New Window",                @"n", cmd,       app, nil, nil },
    { @"new-private-window",  @"New Private Window",        @"n", cmd_shift, app, nil, nil },
    { @"show-library",        @"Show Library",              @"l", cmd_opt,   app, @"book",
      @"Bookmarks and history" },
    { @"show-bookmarks",      @"Show Bookmarks",            @"b", cmd_shift, app, nil, nil },
    { @"toggle-bookmarks-bar", @"Hide Bookmarks Bar",       @"b", cmd_ctrl,  app, nil,
      @"The bar of bookmark buttons under the toolbar" },
    { @"show-history",        @"Show History",              @"y", cmd,       app, nil, nil },
    { @"clear-history",       @"Clear History…",       @"",  0,         app, nil, nil },
    { @"update-filters",      @"Update Filter Lists",       @"",  0,         app, nil, nil },
    { @"reload-plugins",      @"Reload Plugins",            @"",  0,         app, nil, nil },
    { @"open-plugins-folder", @"Open Plugins Folder",       @"",  0,         app, nil, nil },
    { @"import-firefox",      @"Import from Firefox\u2026",  @"",  0,         app, nil, nil },

    /* ── The browser window's ── */
    { @"new-tab",             @"New Tab",                   @"t", cmd,       win, @"plus",
      @"Open a new tab" },
    { @"close-tab",           @"Close Tab",                 @"w", cmd,       win, nil, nil },
    { @"open-location",       @"Open Location…",       @"l", cmd,       win, nil, nil },
    { @"open-file",           @"Open File…",           @"o", cmd,       win, nil, nil },
    { @"save-page",           @"Save Page As…",        @"s", cmd,       win, nil, nil },
    { @"print",               @"Print…",               @"p", cmd,       win, nil, nil },
    { @"back",                @"Back",                      @"[", cmd,       win, @"chevron.left",
      @"Show the previous page" },
    { @"forward",             @"Forward",                   @"]", cmd,       win, @"chevron.right",
      @"Show the next page" },
    { @"reload",              @"Reload Page",               @"r", cmd,       win, @"arrow.clockwise",
      @"Reload this page" },
    { @"stop",                @"Stop",                      @".", cmd,       win, @"xmark",
      @"Stop loading this page" },
    { @"home",                @"Home",                      @"h", cmd_shift, win, @"house",
      @"Go to your home page" },
    { @"bookmark-page",       @"Add Bookmark…",        @"d", cmd,       win, @"bookmark",
      @"Bookmark this page" },
    { @"find",                @"Find…",                @"f", cmd,       win, nil, nil },
    { @"find-next",           @"Find Next",                 @"g", cmd,       win, nil, nil },
    { @"find-previous",       @"Find Previous",             @"g", cmd_shift, win, nil, nil },
    { @"zoom-in",             @"Zoom In",                   @"+", cmd,       win, nil, nil },
    { @"zoom-out",            @"Zoom Out",                  @"-", cmd,       win, nil, nil },
    { @"zoom-actual",         @"Actual Size",               @"0", cmd,       win, nil, nil },
    { @"reader-mode",         @"Show Reader",               @"r", cmd_shift, win, @"doc.plaintext",
      @"Show just the page's main text" },
    { @"toggle-site-adblock", @"Allow Ads on This Site",    @"",  0,         win, @"shield.lefthalf.filled",
      @"Switch the content blocker off for this site" },
    { @"content-blocker",     @"Content Blocker",           @"",  0,         win, @"shield.lefthalf.filled",
      @"What the blocker stopped on this page, grouped by domain, and a switch for its ads" },
    { @"show-downloads",      @"Show Downloads",            @"j", cmd_opt,   win, @"arrow.down.circle",
      @"Recent downloads, each with a link to show it in Files" },
    { @"show-automation",     @"Automation",                @"",  0,         win, @"antenna.radiowaves.left.and.right.slash",
      @"Automation is off: the switch for the control socket, and this session's requests" },
    { @"sort-tabs",           @"Sort Tabs by Domain",       @"",  0,         win, @"arrow.up.arrow.down",
      @"Order this window's tabs A to Z by their sites" },
    { @"view-source",         @"View Page Source",          @"u", cmd_opt,   win, nil, nil },
    { @"copy-url",            @"Copy Page Address",         @"c", cmd_shift, win, nil, nil },
    { @"fill-address",        @"Fill Address",              @"a", cmd_opt,   win, nil,
      @"Fill the form around the focused field with a saved address" },
    { @"fill-card",           @"Fill Payment Card",         @"c", cmd_opt,   win, nil,
      @"Fill the form around the focused field with a saved card" },
    { @"fill-vault",        @"Fill from Vault",           @"p", cmd_opt,   win, nil,
      @"Fill the sign-in form or one-time code field with a Vault entry" },
    { @"next-tab",            @"Show Next Tab",             @"\t", cmd_ctrl, win, nil, nil },
    { @"previous-tab",        @"Show Previous Tab",         @"\t", cmd_ctrl | NSEventModifierFlagShift, win, nil, nil },
    { @"open-url",            @"Open",                      @"",  0,         app, nil, nil },   /* a bookmark or history item: the URL is its parameter */
    { @"delete-item",         @"Delete",                    @"\x08", cmd,    win, @"trash",
      @"Delete the selected bookmarks or history" },
    { @"edit-item",           @"Edit Bookmark…",       @"",  0,         win, @"pencil",
      @"Change the selected bookmark's title, address or folder" },
    { @"new-folder",          @"New Folder…",          @"n", cmd_opt,   win, @"folder.badge.plus",
      @"A new bookmark folder, inside the one shown" },
    { @"fetch-icons",         @"Fetch Missing Icons",       @"",  0,         win, @"photo.badge.arrow.down",
      @"Download the site icons the pages in the list do not have yet" },
};
#define COMMAND_COUNT (sizeof commands / sizeof commands[0])

/* browser_commands_install — see commands.h.                                */
void
browser_commands_install(void)
{
    shared_commands_install(commands, COMMAND_COUNT);
}
