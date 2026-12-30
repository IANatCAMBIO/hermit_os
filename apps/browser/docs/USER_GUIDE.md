# Browser User Guide

The full reference for Browser once it is installed. For installation see
[README.md](../README.md); for building, [BUILD.md](BUILD.md).

- [Windows and tabs](#windows-and-tabs)
- [The address field](#the-address-field)
- [Reader mode](#reader-mode)
- [Bookmarks and history](#bookmarks-and-history)
- [Importing from Firefox](#importing-from-firefox)
- [Autofill](#autofill)
- [Vault](#vault)
- [Content blocking](#content-blocking)
- [Plugins](#plugins)
- [Settings](#settings)
- [Automation: the control socket](#automation-the-control-socket)
- [Downloads, saving and printing](#downloads-saving-and-printing)
- [Keyboard shortcuts](#keyboard-shortcuts)
- [Data and configuration](#data-and-configuration)
- [Standards and Acid3](#standards-and-acid3)
- [Why things are the way they are](#why-things-are-the-way-they-are)

## Windows and tabs

Every tab is a macOS window tab: ⌘T opens one beside the current tab,
⌘W closes it, ⌃⌘Tab and ⌃⇧⌘Tab cycle, and tabs can be dragged out into
windows of their own or merged back with the Window menu. A link opened
with ⌘-click opens behind the current tab; ⇧⌘-click opens in front.
A link's right-click menu has **Open Link in New Tab**, which opens it
behind the current tab as ⌘-click does, and Open Link in New Window,
which gives it a window of its own; Open Image, Open Frame and Open Video
in New Window do the same. On selected text, **Search with …** searches
for it, word for word, in a new tab in front, with the engine chosen in
Settings ▸ General (the item is named for it). Pages that open their own
windows (`window.open`, `target="_blank"`) get a new tab.

**Links to other apps** (`mailto:`, `tel:`, `zoommtg:`, `msteams:` and
any other address an app on the Mac handles) go to that app. A link you
click, or a button whose script you set off with your click (a meeting
page's Launch Meeting), opens the app at once. A page that asks on its
own, as Zoom's and Teams' join pages do as they load, gets a question
first, naming the page and the app: Open, or Cancel. A frame or an ad
cannot open an app without you. An address no app handles is ignored.

**Private windows** (⇧⌘N) use a separate, non-persistent WebKit data
store: no history is recorded, nothing is written to disk, and cookies and
caches are gone when the last private tab closes. Its zoom levels are not
remembered and its downloads are not listed; the files stay. Private tabs group with
private windows only. Bookmarks still work in them.

The toolbar holds Back, Forward, Reload (Stop while loading), the
address field with the certificate button inside its left end (a closed
lock on a secure page, an open one otherwise) and its bookmark button at
the right end, and, at the toolbar's right, the content blocker's
**shield** (see [Content blocking](#content-blocking)), the Downloads,
Library and [Automation](#the-automation-popover) buttons, and
the **⋯ menu** with the rest: Show Reader, Show Downloads, Show Library
and Sort Tabs by Domain, which is greyed out while the window has a
single tab. New tabs come from ⌘T or the tab bar's own + button.

**Your tabs come back at the next launch.** While Browser runs it keeps
a note of every ordinary window and tab (`session.json` in the data
directory, rewritten within a second of a change, and only when
something changed). The next launch reopens every window where it was,
with its tabs in order and the same tab selected. Back and Forward still
work in them. This happens whether Browser was quit (⌘Q, logging out,
`make install`) or ended without quitting (a crash, Force Quit, a power
cut), which loses at most the last second. Only the tab that was
selected in each window loads straight away. The others show their
titles and load when you first click them, so a window of many tabs
doesn't load them all at once. To start fresh, close the windows before
quitting: a session with no windows opens a single start page. Private
windows are never written down and never come back.

**New tabs and windows** open on a plain local start page, not the home
page: nothing is fetched and nothing goes into history. The keyboard is
already in the address field, ready for an address or search words. Home
(⇧⌘H) still goes to the home page set in Settings ▸ General.
Settings ▸ Toolbar changes which buttons the toolbar shows: Back,
Forward, Reload, the shield, Downloads, Library and Automation can be
taken out, and Reader and Sort Tabs can each get a button of their own. The address
field and the ⋯ menu are always there.

**Back and Forward lists.** Press and hold Back (or Forward) to drop a
menu of the pages the tab can go back (or forward) to, the nearest first,
up to 20, each with its site's icon and title; hover one for its
address. Choosing a page jumps straight there, as that many clicks of
Back would. A plain click still goes back or forward one page. The list
is the tab's own, so it works the same in private windows.

**Sort Tabs** (⋯ ▸ Sort Tabs by Domain, or Window ▸ Sort Tabs by Domain)
puts the window's tabs in A to Z order of their sites: the page's host
with any leading `www.` ignored, so `www.apple.com` and `apple.com`
sort together; tabs on the same site keep together, ordered by address;
a tab with no page or a local file comes first. The tab you are looking
at stays selected. Dragging a tab afterwards reorders as usual.

Under the toolbar, above the tab bar, sits the bookmarks bar, as in Files. It shows one folder, **Bookmarks Toolbar**,
which is always there at the top level of your bookmarks (made again on
the next launch if it is deleted): a button per bookmark in it, with the
site's icon, and a button per folder inside it that drops its contents
down, folders within as submenus. More buttons than fit (a Firefox
import can bring hundreds) run off the right edge with no scroll bar: a
› arrow there says so, the mouse wheel or the trackpad scrolls the bar
sideways in either direction, and a click on the arrow scrolls a bar's
width. The arrow goes away at the end. A click on a bookmark, on the
bar or in a folder's menu, opens it in the current tab; ⌘-click opens it
in a new tab, as ⌘-click does a link in a page.
Bookmarks anywhere else are reached from the Bookmarks menu and the
Library. View ▸ Hide Bookmarks Bar (⌃⌘B) hides it in every window and
remembers.

Tabs, the bookmarks bar, the Library and the bookmark menus show each
site's icon (its favicon). The icon is fetched once per site after a page
loads, from the page's icon links or `/favicon.ico`, and kept in the data
folder; until a site's icon is known a grey globe stands in. A private
window fetches icons too but keeps none on disk. The Library's **Fetch
Missing Icons** button gets the icons of bookmarks you have not visited
since (see below). The address field is the
same as Files' path field: the certificate lock sits inside its left end,
before the address, and a bookmark glyph sits inside its right end,
filled when the page is bookmarked and an outline when it is not; a click
adds or removes the bookmark. (Files and the other Hermit OS apps mark
favorites with a star; Browser keeps bookmarks, so it uses the bookmark
glyph instead.) The pointer becomes the hand over either glyph, the sign
that it can be clicked.
A thin progress bar at the right of the status bar fills as a page loads,
and the status bar shows the link under the pointer (links inside a
page's embedded frames are not shown).

The certificate button shows a closed lock on an HTTPS page whose
certificate was accepted and whose every resource came over HTTPS, and
an open lock otherwise, with the detail in its tooltip; it is enabled on
an HTTPS page. Clicking it opens Connection Info: the host in bold at
the top left and, under it, the TLS version (`TLS: v1.3`, say; `none` when no
handshake could be made) and who stands behind the certificate:
`Trust: Publicly signed` when macOS trusts the chain up to a root it
ships, `Signed by a root installed on this Mac` when the trusted root was
added (a company's, or a proxy that can read the traffic), `Self-signed` when the certificate's issuer is itself, `None`
without a certificate, and otherwise `Signed by an untrusted issuer`
with the reason (a private CA, an expired certificate). Whether every
resource came encrypted stays on the lock and its tooltip. The TLS
version is measured by a fresh
handshake with the same server and port, since WebKit does not report
the one it negotiated. Below, the chain is a collapsible tree with the
root at the top and the site's certificate at the tip, and the chosen
certificate's details sit under it as sections (Subject, Issuer,
Validity, Names, Certificate) of indented key: value lines: the subject's
and issuer's attributes one per line, the validity dates, the names it
covers, its serial number, public key, signature algorithm and SHA-256
fingerprint, selectable for copying. Export… saves the chosen certificate
as a PEM file, with a checkbox to include the certificates above it so
the whole chain goes into one file.
On an unencrypted or local page the glyph is disabled and its tooltip
says why.

**Zoom** (⌘+, ⌘−, ⌘0) is remembered per site. **Find** (⌘F) opens a bar
under the toolbar; ⌘G and ⇧⌘G step through matches, Escape closes it.

## The address field

⌘L focuses it, and so does a click into it; either way the whole address
is selected, so typing replaces it. A click while you are already editing
places the caret as in any field. What you type is taken as

- an address when it has a scheme (`https://…`, `file://…`) or looks like a
  host (`example.com`, `localhost:8080`, an IP address), in which case a
  missing scheme becomes `https://`, or `http://` for localhost and IP
  addresses. When no HTTPS server answers within ten seconds, `http://` is
  tried; a site whose certificate is bad is not gone around that way;
- otherwise a search, sent to the engine chosen in Settings (DuckDuckGo
  by default, or a search URL of your own).

As you type, the field completes from history: the most visited address
beginning with what you typed is shown selected after it, so Return
accepts it and typing on replaces it. Escape restores the page's address.

## Reader mode

The Reader button (or View ▸ Show Reader, ⇧⌘R) lays the page's main text
over the page: the heading and the body text, in a measured column of the
system font, light or dark with the system, and nothing else. No
navigation, sidebars, forms, images, video, adverts or comment threads;
links are kept as plain text. The text is found the way a reader would
find it: every paragraph credits the element around it, and the element
whose paragraphs add up to the most, less whatever share of its text is
links, is the article; a news page's tickers and teasers never add up to
that. The page stays loaded beneath, so the button (now Hide
Reader) brings it back at once with its scroll position, and a new page
starts without reader mode. A page with no real article, a search form
say, shows whatever text it has.

## Bookmarks and history

⌘D, or the bookmark at the end of the address field, bookmarks the page (a
panel asks for a title, an address and a folder, the folder starting at the top
level, Bookmarks; the address is read as the address field reads it, so
`example.com` becomes `https://example.com`, and words that are not an
address are refused) and, on a bookmarked page, removes the bookmark. Bookmarks form a tree: a folder is a bookmark with no
address that holds other bookmarks and folders, to any depth. Where a
folder is written as text, in the panel, it is its path with " / " between the levels, so "Work / Clients"
is Clients inside Work, and typing a path that does not exist yet creates
it. The panel's folder list always offers Bookmarks Toolbar, the one
folder the bookmarks bar shows. The Bookmarks menu lists every bookmark,
folders as submenus within submenus; the History menu lists the most
recent pages. An item from either opens in the current tab, or in a new
tab with ⌘ held.

The **Library** (⌥⌘L, or ⇧⌘B for bookmarks and ⌘Y for history) is one
window with a sidebar of Bookmarks, the folder tree beneath it, and
History. A folder with folders inside has a triangle before it that
folds them away and unfolds them again; every folder starts folded when
the Library opens, and a folder opened from the list unfolds its way. The list shows the chosen folder's contents, folders with a
folder icon and bookmarks with their sites'; a search shows every match. Double-click a bookmark (or press Return) to open it in
a new tab of the front window, or a folder to step into it. Click a title
to rename it in place. **Edit Bookmark…** in the list's context menu or
the Bookmarks menu, with one bookmark selected, opens the same panel as ⌘D filled with its title,
address and folder: change any of them and Save. Picking another folder
moves the bookmark to the end of that one.
Select several rows (⇧-click, ⌘-click) and drag them onto a folder, in
the sidebar or in the list, to file them there; dropping on Bookmarks
moves them to the top level. Drag rows up or down within the list, or
onto a bookmark, to reorder the folder shown: the Bookmarks Toolbar
folder's order is the bar's order, and a folder's order is its menu's. New Folder (⌥⌘N, the toolbar's folder
button, or the context menu) makes a folder inside the one shown. ⌘⌫
deletes the selected rows after a confirmation, a folder with everything
in it; the sidebar's context menu deletes a folder too. **Fetch Missing
Icons** (the toolbar's picture-with-arrow button) downloads the icons of
the sites in the list that have none yet: the folder shown and every
folder inside it (all bookmarks, at the top level), a search's matches,
or the History rows. For each such site it reads the bookmarked page's
HTML for its icon links, else tries `/favicon.ico`, and keeps the icon as
a page load would; up to six sites are fetched at once, each download
given 10 seconds. The status bar counts the sites while it runs, then
says how many icons came and how many sites have none. A site that adds
its icon from script, or that wants a login, can show none here and
still get its icon the next time you open it. The search field
filters by title or address. The list's context menu offers Open, Copy
Address, Edit Bookmark…, New Folder and Delete.

History records a visit for every page loaded in a non-private tab, with
its visit count and last visit; the address-field completion and the
History menu rank by them. History ▸ Clear History… forgets everything;
the Library deletes single pages.

## Importing from Firefox

File ▸ Import from Firefox… brings bookmarks, history, cookies and saved
addresses over from a Firefox profile. The panel lists every profile under
`~/Library/Application Support/Firefox` that has bookmarks or history,
the default profile first, and a checkbox for each kind of data. Firefox
can stay open: the importer reads copies of the profile's `places.sqlite`
and `cookies.sqlite`, so Firefox's lock on the files does not matter and
nothing of Firefox's is changed.

- **Bookmarks** keep their folders: the folders below Firefox's roots
  (Bookmarks Menu, Other Bookmarks, Mobile Bookmarks) are made here,
  nested as they were, so a bookmark in Work ▸ Clients lands in Clients
  inside Work. Firefox's toolbar becomes the Bookmarks Toolbar folder
  here, folders and all, so what was on Firefox's bar is on this one.
  Firefox's "date added" is kept. Tags, separators, smart folders
  and `about:` pages are left out, as is any page already bookmarked here,
  so running the import twice adds nothing.
- **History** merges every visited page with its visit count and first and
  last visit. A page already in Browser's history gets the visits added and
  its date range widened; its title is filled in if Browser had none.
- **Cookies** go into WebKit's persistent cookie store, so sites you were
  signed in to in Firefox are signed in here. Every cookie that has not
  expired comes over with its domain, path, Secure, HttpOnly and SameSite
  flags. Cookies that Firefox keeps in a container tab or partitioned for a
  third-party site are left out, as are session cookies, which Firefox
  itself drops when it quits.
- **Addresses** from Firefox's form autofill (`autofill-profiles.json`)
  become Browser autofill addresses, see [Autofill](#autofill). An
  address already saved here (same name, street and postal code) is skipped,
  so a second import adds nothing.

Bookmarks and history are written in one transaction in the background;
if anything fails there, nothing is written. The panel reports every count
when done. Passwords, open tabs and extensions are not imported, and
neither are Firefox's saved payment cards: Firefox encrypts their numbers
with a key only it holds, so add cards in Settings instead.

## Autofill

Browser fills address and payment-card forms from data you save in
Settings ▸ Autofill. Passwords are not part of it: use your password
manager, which can be [Vault](#vault).

- **Offering to fill.** When a field of an address form or a card form
  takes focus and the switch "Offer to fill forms when a field takes
  focus" is on (the default), a menu drops down under the field listing
  the saved addresses or cards. Choosing one fills every field of that form
  Browser recognises and you can see: a field the page hides stays empty.
  On a page without encryption the menu warns before the cards. The menu appears once per form; click elsewhere or
  press Escape to dismiss it. Forms inside frames do not pop the menu up on
  their own.
- **Filling on demand.** Edit ▸ Fill Address (⌥⌘A) and Edit ▸ Fill Payment
  Card (⌥⌘C) open the same menu for the form around the focused field, or
  the first matching form on the page when no field has focus. They work
  with the switch off and inside frames.
- **What is recognised.** Fields are matched by their HTML `autocomplete`
  token first (`given-name`, `street-address`, `cc-number` and so on), then
  by `type` (email, tel) and by the words in their name, id, placeholder,
  label and `aria-label` in English, German, French, Spanish and Dutch.
  Password, search and hidden fields are never filled, and neither is a
  card's security code: it is not stored. A `<select>` is set by matching
  the option's value or its text, so a country menu takes "GB" or "United
  Kingdom" and a year menu with two-digit options takes "31" for 2031.
  Filling fires the input and change events the page's scripts expect.
- **Addresses** hold first and last name, organisation, street (several
  lines are fine), city, state or region, postal code, country, email and
  phone. Fields you leave empty are not filled. Add Address…, Edit… and
  Remove in Settings manage them; double-click a row to edit it.
- **Cards** hold the name on the card, the number and the expiry. Only the
  number is sensitive, and it is kept in your macOS Keychain (service
  `io.camb.hermit.browser.card`, this device only, available when unlocked),
  never in the shared database, which keeps the name, the last four digits
  and the expiry. The number is checked with the Luhn formula when you add
  it and read from the Keychain only at the moment you choose the card from
  the menu. Removing a card removes its Keychain item. Because the Keychain
  item belongs to this Mac, a card record that reaches another Mac through
  the shared database fills everything but the number there.

## Vault

Browser can fill sign-in forms and one-time codes from Vault, the Hermit OS
password manager (`apps/vault`, a fork of
[MacPass](https://macpass.github.io)). The values go from Vault into the
page's fields directly, with no simulated typing. It is off until you turn
it on; off, Browser never contacts Vault, and Edit ▸ Fill from Vault is
not shown.

**Setting it up.**

1. Run `make install` in `apps/browser` and in `apps/vault`, both signed
   with the same certificate (see [BUILD.md](BUILD.md)).
2. Open Vault and unlock your database.
3. Tick Settings ▸ Autofill ▸ "Fill sign-in forms and one-time codes from
   Vault".

**Using it.** Each user name, password and one-time code field has a small
chest button, Vault's menu bar icon, to its right (inside its right end when
there is no room beside it). Click it to fill that field. If the site has several entries in Vault,
a menu asks which; if it has none, or Vault is locked or not running, the
menu says so. Nothing appears when you just click in a field, and Vault is
not asked anything until you click a button. Edit ▸ Fill from Vault (⌥⌘P)
offers the entries in a menu and fills the user name and password together.
You press Sign In yourself: Browser never submits the form.

Only a real click works the button: a script in the page cannot press it.

- **Which entries.** Those whose URL in Vault has the page's host, or a
  domain the page is under, and the same port. On
  `https://login.example.com`, that is `https://login.example.com/anything`,
  `login.example.com` and `example.com`, the closest match first; not
  `www.example.com`. An entry for `example.com` is offered on every site
  under it, so where a company gives each customer a name of their own
  (`yours.example.com`), the full host is the safer URL. Endings anyone can
  register under, such as `co.uk`, match nothing but themselves. Entries in
  the trash and templates are left out.
- **One-time codes** are those Vault itself shows for the entry (TOTP and
  Steam). Only entries that have one are offered for a code field. A code
  split over several boxes has one button, after the last, and is filled a
  digit to a box.
- **Two-page sign-ins** (the user name first, the password on the next page)
  take one click on each page.
- **Sign-in forms in frames.** Many sites put the form in a frame served
  from another host of their own: `client.schwab.com` shows one from
  `sws-gateway-nr.schwab.com`. Such a frame is filled as part of the page:
  the entries offered are those for the page's address, the one in the
  address field. A frame counts as the page's own when both hosts are under
  one domain nobody else can register names in (`schwab.com`, but not
  `github.io` or `co.uk`). A frame from any other site, such as an
  advertisement or a widget, is never filled: its button only says so.
- **No button:** pages without HTTPS, sign-up and change-password forms.

**What protects it.** Vault answers only a program signed as Browser
and with the same certificate as Vault, over a socket only your
account can open, and only while the database is unlocked. Browser asks for
a password only when you choose its entry, and keeps it nowhere. Once
filled, a value is in the page like one you typed: the page, Browser's own
plugins and, while automation is on, programs using the control socket can
read it.

## Content blocking

Browser's blocker runs uBlock Origin's filter lists, converted to WebKit
content rules and compiled by WebKit. The rules are matched in WebKit's
network process as each request is made, so blocked requests never leave
the machine and the page's scripts are not involved. Cosmetic filters
(hiding the elements that would have held ads) are applied as
`css-display-none` rules.

**The shield.** The toolbar's shield opens a small dashboard for the
current page (also Tools ▸ Content Blocker). From the top:

- *Block ads on \<host\>*: the site's on/off switch, at the right. Off, the filter
  lists are off on the site (see Per site, below).
- How many items the blocker stopped on the page, and from how many
  domains, just above the list.
- Every blocked item, grouped under a header per domain, each with a
  ticked checkbox (see Allowing an item, below).
- The **Eraser** and **Restore Hidden** (see Hiding elements, below).

The figures follow the page while the popover is open and start again
with each page. The shield's glyph is whole while the blocker covers the
page and struck through while the blocker is off or the site is
allowed. On macOS 26 a red badge on it counts the items blocked on the
page; on earlier systems the count is in its tooltip.

An item is a blocked load's address without its query string. It is
listed under its domain by its whole path, wrapped over more lines when
long (the full address is in the row's tooltip). Two
loads of one script or image with different queries, as ads add to
dodge caches, are one item.

**Allowing an item.** Unticking an item lets it load on this site from
then on, with any query; the filter lists still decide everything else,
including other items from the same domain. The row then says "allowed
by you" and stays in the list on every page of the site, loaded or not,
so the choice can always be taken back: ticking it again hands the item
back to the lists. The page reloads once the change is in force, which
takes up to about a minute with the default lists, and the popover says
so while it waits: the enabled lists are compiled together into one set
of rules with your allows at the end, and changing an allow recompiles
that set. The rules already in force keep blocking meanwhile. Ticking the
item again before the recompile is done cancels it at once: the rules in
force stay, and nothing more is compiled.

**Hiding elements.** The Eraser closes the popover and outlines the
element under the mouse, as the Web Inspector does, with the selector
that would hide it. A click hides it on this page at once and on every
page of the site from then on; Esc stops without hiding anything. The
selector is the element's id, else its tag and class names, else its
`name` attribute, else its place under the nearest ancestor that has one
of those. The page itself and its body cannot be picked. **Restore
Hidden** (with the count, such as Restore Hidden (3)) shows every
element hidden on the site again and reloads the page. Hidden elements stay hidden while the
site's ads are allowed; only the blocker's global switch shows them.

**Per site.** The shield's top switch, or Tools ▸ Allow Ads on This
Site, allows ads on the current site; the menu item reads Block Ads on
This Site while they are allowed, and Content Blocker Is Off while the
blocker is off. The choice is remembered for the host. The page is
reloaded with the lists removed from that tab.

The allowed items and hidden elements are kept in the shared database's
settings, as `browser_site_allowed` and `browser_site_hidden`.

**Pages that leave by themselves.** Advertising code written into a page
can send the tab to another site, and no filter list can stop that. When a
page the blocker stopped something on tries it without a click, Browser
asks: Go, or Stay Here, which holds until the page is left. "Remember for
<site>" keeps the answer; Forget Remembered Sites, in Settings ▸ Content
Blocking, drops them all, and "Ask before a page with ads sends you to
another site" there turns the question off. Moves within a site, a
server's own redirects, submitted forms and anything your click started
are never asked about.

**Lists.** Settings ▸ Content Blocking lists the available filter lists,
with uBlock's default set on:

| List | Default |
|---|---|
| uBlock filters – Ads, Badware risks, Privacy, Unbreak, Quick fixes | on |
| EasyList, EasyPrivacy | on |
| Peter Lowe's Ad and tracking server list | on |
| Online Malicious URL Blocklist (URLhaus) | off (see below) |
| AdGuard – Ads, AdGuard – Mobile Ads | off |
| Block Outsider Intrusion into LAN | off |
| Phishing URL Blocklist | off |

Add List… takes any URL serving a list in Adblock Plus / uBlock syntax or
a hosts file. Each list's status column says whether it is downloaded,
compiling, ready (with its rule count, and how many of its rules were
already in a list above it) or refused. The compiled rules are kept on
disk, so a restart needs no recompilation.

**Updates.** Tools ▸ Update Filter Lists, or Update Now in Settings,
downloads every enabled list again at once. Besides that, two settings
under the table decide what happens when Browser opens:

| Setting | Default | What it does |
|---|---|---|
| Check for newer filter lists when Browser opens | on | Downloads each enabled list and compares it with the copy on disk. |
| Update them without asking | off | Installs the newer lists straight away instead of asking. Only applies while the check is on. |

When the check finds newer lists and Browser is to ask, the changed
lists' status reads "update available" and a panel names them. **Update**
installs them and recompiles the blocker in the background (about a
minute, the current rules blocking meanwhile). **Later**, or closing the
panel, leaves the lists as they are until the next launch's check. With
the check off, lists change only when you ask. A list with no text yet
(the first launch, a list just switched on or added) is always
downloaded, since without it there is nothing to block with. The
settings are kept as `browser_lists_check` and `browser_lists_auto`.

The lists are downloaded and shown one by one, but compiled together into
a single set of rules, a rule found in more than one list written once.
That way an exception in one list (uBlock's Unbreak list exists to undo
EasyList rules that break sites) reaches the rules of every other, which
WebKit allows only within one set, and WebKit checks each request against
one set rather than one per list, which makes pages load faster. The
cost: any change (a list switched on or off, a list's new text, an
allowed item) recompiles the whole set, about a minute in the
background, while the rules in force keep blocking. When several lists
are refreshed at once, the set is compiled once they are all in.

URLhaus is on in uBlock but off here: its hundreds of thousands of
full-URL rules compile to about 150 MB of WebKit rule bytecode that the
network process maps for every request. Turn it on if you want it.

**What is skipped.** WebKit's rule language is narrower than uBlock's, so
the converter leaves out what it cannot express and counts it as skipped:
scriptlet injections (`##+js(...)`), procedural cosmetic filters (`:has`,
`:has-text`, `:xpath`, `:matches-css`...), cosmetic exceptions (`#@#`),
HTML filters (`##^`), CSP, redirect-to-resource, `removeparam` and other
response-modifying options, and regular-expression rules using
alternation, lookahead, back-references, `\d`-style classes or counted
quantifiers (WebKit's regex dialect has none of these). A rule that would
match every request is skipped too, and so is a hiding rule for every site
that ends in `~ *`, which slows down pages with long lists. Roughly 98 % of EasyList survives; the
ad and tracker requests themselves are what the surviving rules block.

## Plugins

A plugin is a folder in the plugins folder (Tools ▸ Open Plugins Folder,
`~/Library/Application Support/Hermit OS/browser/plugins`) holding a
`plugin.ini`:

```ini
name        = Link Marker          # required; also the plugin's identity
version     = 1.0
description = Marks links that leave the current site
match       = https://*            # repeatable; a URL glob, * matches anything;
match       = http://*             # none means every page
run_at      = document-end         # or document-start
all_frames  = false                # true: also in frames
script      = content.js           # JavaScript run in matching pages
style       = style.css            # CSS added to matching pages
native      = libmine.dylib        # a C library (below)
```

Scripts run in the page's own JavaScript world after (or, with
`document-start`, before) the document loads, for every tab, and have the
page's `console`. `plugins/example` in the source repository is a complete
script plugin. Settings ▸ Plugins lists the plugins found with their
status, and switches each on and off; Tools ▸ Reload Plugins re-reads the
folder. A manifest naming a missing file shows the reason in its status.

**Native plugins** are dynamic libraries built against
`src/plugin_api.h`, which documents the whole interface:

```sh
clang -dynamiclib -o libmine.dylib mine.c -I /path/to/hermit_os/apps/browser/src
```

The library exports `browser_plugin_entry`, returning a table of four
optional hooks: `start` (given a host with `log`, `setting` and
`set_setting`), `stop`, `navigate` (every page and frame load, answering
allow, block, or redirect to a URL it writes), and `page_loaded`. Hooks
run on the main thread. The ABI is versioned; a library built for another
version is not started and Settings says why. A plugin's settings are kept
in the shared database under `browser_plugin.<name>.<key>`.

Native plugins run inside Browser with its privileges: install only ones
you built or trust.

## Settings

⌘, opens Settings. A row of icons under the title, as in Mail's
settings, picks a section; the window takes the section's height and its
title names it. Drag its edges to make it bigger: it can always be made
wider, and taller on the sections with tables (Toolbar, Content Blocking,
Plugins, Autofill, Websites, Cookies), whose tables take the extra room,
shared equally where there are two. Each of those sections keeps the
height you gave it until Browser quits:

- **General** — the home page (⇧⌘H; new tabs and windows open on the
  start page instead, and an empty home page shows the start page too),
  the search engine for words typed in the address field (DuckDuckGo,
  Google, Bing, Kagi, Startpage, Wikipedia, or Custom…: type any search
  URL in "Search URL" with `{query}` where the words go, such as
  `https://search.example/?q={query}`; the words are percent-encoded and
  every `{query}` replaced, and until the URL has one searches go to
  DuckDuckGo), and "Show the page's
  address after its title in the title bar", which titles every window
  and tab `Title — URL` instead of `Title`; off by default, it applies
  to open windows at once. "Appear as" picks the identity sites see:
  the browser's own (WebKit's User-Agent string with the Safari tokens and
  `Browser/1.0`), Safari (Safari's own string, without `Browser/1.0`),
  Chrome, Firefox or Edge (that browser's current Mac string), or Custom,
  which sends the "User agent" field as typed. The browser's own and
  Safari's carry the version of the Safari installed on this Mac, which
  the Safari entry shows (read at launch). Some
  sites turn away a browser they do not know; the change applies to the
  next page load in every window. "Allow automation over the control
  socket" opens the socket described under [Automation](#automation-the-control-socket);
  off by default, and the note under it names the socket's path.
- **Loading** — what is kept or fetched to make pages open sooner.
  "Keep the previous page in memory so Back is instant", on by default,
  lets each tab hold the page it left, with its own web content process;
  off, a tab holds only its current page and Back loads the previous
  address again, which saves memory with many tabs open. The other three
  are off by default and never used in a private window. "Connect to a
  link's site while the mouse rests on it" opens the connection to another
  site once the pointer has stayed on a link for a tenth of a second, from
  the next page load on; that site sees the connection even if you do not
  click. "Fetch the pages and files a site asks to have ready" honours
  `<link rel="prefetch">`, and "Follow sites' speculation rules" the newer
  way of asking for the same, for `https` links within the same site only (WebKit fetches those
  pages ahead but does not run them ahead, as Chrome can). Both use more
  data, and only help on sites that ask for it.
- **Toolbar** — the buttons every window's toolbar shows, a checkbox
  each, in the order they stand: Back, Forward and Reload before the
  address field; Content Blocker (the shield), Reader, Downloads, Library,
  Sort Tabs and Automation (the antenna, which opens the
  [Automation popover](#the-automation-popover)) after it. Back, Forward, Reload, Content Blocker,
  Downloads, Library and Automation are ticked by default. Reader and Sort Tabs are the ⋯ menu's commands, which stay in
  the menu whether or not they have a button too, and Show Downloads
  drops from its own button when it has one. The address field and the ⋯
  menu cannot be removed. Restore Default goes back to the default set;
  a change applies to every open window at once.
- **Content Blocking** — the on/off switch, the question about
  [pages that leave by themselves](#content-blocking), the list table with its
  checkboxes, Add List…, Remove (custom lists only), Update Now, and the
  two [update settings](#content-blocking) (check when Browser opens;
  update without asking).
- **Plugins** — the plugin table, Open Plugins Folder, Reload.
- **Autofill** — the [Vault](#vault) switch, the "Offer to fill forms" switch, the address table and
  the card table, each with Add…, Edit… and Remove.
- **Websites** — what each site may use, as in Safari. "Show" picks
  Camera, Microphone, Screen Sharing, Pop-up Windows, Page Zoom or
  Content Blocker; the table lists every site with a choice of its own,
  a menu beside each to change it (Ask, Allow or Deny; pop-ups are Allow
  or Block, since a pop-up cannot wait for an answer). Remove and Remove
  All put sites back on the default, and "When visiting other websites"
  sets that default: Ask for the camera, microphone and screen, Block
  for pop-ups. A site gets a row when you answer its request with
  "Remember for …" ticked, zoom its pages, or allow its ads from the
  shield.
- **Cookies** — every cookie the browser keeps, with its site, name,
  value and expiry, and a search across all three. Hover a value for all
  of it, or double-click a row for the cookie in full (path, flags,
  SameSite) with Copy Value and Remove; Remove and Remove All Shown
  delete the selection or every cookie the search matches. A private
  window's cookies are its own and are not listed.

Settings take effect at once; a changed home page or engine applies to the
next navigation, a list change when it has compiled.

### Camera, microphone, screen sharing and pop-ups

When a page asks for the camera or microphone (a video call, say),
Browser asks first, naming the site, with Allow and Don't Allow and
"Remember for <site>" ticked; remembered answers are listed in Settings ▸
Websites. A screen-sharing request is asked the same way, and allowed,
macOS's picker chooses the screen or window. The first time any site
uses the camera, microphone or screen, macOS also asks whether Browser
itself may (System Settings ▸ Privacy & Security). A private window asks
every time and remembers nothing.

A window a page opens without a click (a pop-up) is blocked unless the
site is allowed pop-ups in Settings ▸ Websites; the status bar says when
one was blocked. Links and buttons you click open their windows as
always.

## Automation: the control socket

Browser can be driven by programs on the same Mac, Claude Code first among
them. Settings ▸ General ▸ "Allow automation over the control socket"
makes Browser listen on a Unix socket,
`~/Library/Application Support/Hermit OS/run/browser.sock`, created so
that only your user account can open it. The switch is off by default;
while it is on, everything you can see or do in the browser is reachable
through the socket, cookies and history included, so turn it on when you
mean to be driven and off when you do not. The
[Automation popover](#the-automation-popover) has the same switch at its
top: keep it off in ordinary use, switch it on while an agent helps you,
and off again when it is done.

### The Automation popover

Tools ▸ Automation opens it, as does the toolbar's antenna (struck
through while the socket is closed; Settings ▸ Toolbar can take it out). From the top:

- **Allow automation** — the master switch, the same setting as Settings
  ▸ General's, with a line saying what its state means.
- **The log** — this session's requests, newest first: what was asked
  ("GET /tabs/3/outline"), then when and by whom (the agent's name and
  process, as the banner gives them). A request that failed shows its
  status in red. The list follows new requests while the popover is
  open, scrolls past a screenful and shows the newest 200.
- **Export Log…** — asks where to save, suggesting
  `browser-automation-<date>-<time>.log`, and writes every request since
  Browser was started, one line each, oldest first:
  `2026-12-22T09:48:06.123-05:00 Claude Code 1a2b3c4d (claude, pid 47526):
  GET /tabs/3/outline -> 200 (tab 3)`.
- **Clear** — empties the list in the popover. It does not touch the
  session's record: Export still writes everything, cleared rows
  included.

The log is kept in memory only: quitting Browser forgets it, so export
before you quit when you want a record.

Automation is never invisible. Each request a tab receives is shown in
that tab's status bar ("Automation: GET /tabs/3/outline"), and from the
first one on, a red banner across the top of the tab, above the page,
reads "‼️ This tab is being controlled by automation: Claude Code
1a2b3c4d (claude, pid 47526) ‼️" until automation is switched off. Only
the tabs an agent has acted on carry it: switching automation on marks
nothing, and listing the tabs (`GET /tabs`) or reading cookies, history
or bookmarks acts on no tab. Those requests show instead as a passing
message in the front window's status bar ("Automation: GET /cookies —
Claude Code 1a2b3c4d (claude, pid 47526)"), which fades after a few
seconds. The banner is Browser's own, drawn outside
the page, so a site can neither hide nor imitate it, and the page an
agent reads or pictures does not include it. The banner names the agent
twice over. The first part is what the program says it is, in an
`X-Agent` request header (the skill sends "Claude Code" and the first
characters of its session id); a program can claim any name there. The
part in brackets is not its word: Browser asks the system which process
is at the other end of the socket, looks past `curl` and the shells that
ran it, and names the program that started them with its process id,
which you can check in Activity Monitor or with `ps -p 47526`. A program
that sends no header is named by its process alone. `GET /` answers with
the same identity under `agent`. While the switch is off, pages carry none
of automation's scripts, so ordinary browsing pays nothing for them;
turning it on gives the open pages their scripts at once. The console a
tab reports is its main frame's: lines written inside embedded frames are
not kept.

The protocol is plain HTTP over the socket, one request per connection,
JSON in and out, so `curl --unix-socket` is the whole client:

```sh
SOCK="$HOME/Library/Application Support/Hermit OS/run/browser.sock"
curl -s --unix-socket "$SOCK" -H 'X-Agent: My Script' http://browser/tabs
curl -s --unix-socket "$SOCK" -X POST http://browser/tabs -d '{"url":"https://example.org/"}'
curl -s --unix-socket "$SOCK" http://browser/tabs/1/outline
curl -s --unix-socket "$SOCK" -X POST http://browser/tabs/1/click -d '{"ref":4}'
curl -s --unix-socket "$SOCK" http://browser/tabs/1/screenshot -o page.png
```

Every tab has a number, listed by `GET /tabs`. A page is read as an
**outline**, a text listing of its headings, text, links, images and
controls in order, each control with a reference such as `@4`, and acted
on by that reference or a CSS selector; or as its **main text**, found the
way Reader mode finds it. The routes:

| Route | What it does |
|---|---|
| `GET /` | the app, version, process id, tab count, socket path, and `agent`: who Browser takes the caller to be |
| `GET /tabs`, `POST /tabs`, `GET /tabs/N`, `DELETE /tabs/N` | list, open (`url` or `input`, `private`, `beside` a tab, and with it `front`), describe, close |
| `POST /tabs/N/go`, `/back`, `/forward`, `/reload`, `/stop`, `/activate`; `GET /tabs/N/wait` | navigation; the answer comes when the load ends (`wait: false` to answer at once) |
| `GET /tabs/N/outline` (`selector`, `interactive`, `format=json`), `/text` (`full`), `/html` | reading the page |
| `POST /tabs/N/click`, `/type`, `/select`, `/press`, `/scroll` | acting on it, by `ref` or `selector`; `wait` to answer after the load an action starts |
| `POST /tabs/N/eval` | JavaScript in the page, as the body of an async function returning a value |
| `GET /tabs/N/screenshot` (`ref`, `selector`, `scale`), `/fetch?url=`, `/console` | a PNG of the visible page or one element; a resource fetched with the page's cookies; the page's console |
| `GET`/`POST /tabs/N/dialog` | an alert, confirm, prompt or sign-in panel the page has up, read and answered |
| `GET`/`POST`/`DELETE /cookies`, and `/tabs/N/cookies` for a tab's own store | cookies by `domain` and `name` |
| `GET /history`, `DELETE /history/N`, `DELETE /history` | history, searched with `q`; forgetting a page or everything `since` a time |
| `GET /bookmarks`, `POST /bookmarks`, `DELETE /bookmarks/N` | bookmarks with their folder paths; adding into a folder path; removing |
| `GET /downloads` | the recent downloads |

A dialog the page opens (an `alert()`, a sign-in) is shown to you as
always; the request that caused it waits until the dialog is answered, by
you in the panel or by the program through `/dialog`.

`make install` also installs the Claude Code skill (`skill/SKILL.md`, to
`~/.claude/skills/hermit-browser`), which teaches Claude the routes and
the working pattern: outline, act, read. The skill is the user-facing
reference for the protocol; the handlers in `src/control.m` are the source.

## Downloads, saving and printing

A link WebKit cannot display, a page served as an attachment, or an image
or link saved with the right-click menu's **Download Image** or
**Download Linked File** is downloaded to `~/Downloads` under a name that does not collide, and the
status bar reports its progress and completion. ⋯ ▸ **Show Downloads**
(⌥⌘J, or Tools ▸ Show Downloads) drops down the last 20
downloads, newest first, each with its name over when it finished and
its size, then a magnifying glass (**Show in Files**) that opens the
Files app with the file selected in its folder and a play button
(**Open**) that opens the file in its app; **Open Downloads Folder** at
the bottom shows the whole folder in Files. When Files is not installed
Show in Files and Open Downloads Folder fall back to the Finder. **Clear**, at the bottom right, empties the list; the files stay
in the folder. When the toolbar shows the Downloads button (Settings ▸
Toolbar), on macOS 26 a red badge on it counts the downloads finished
since Show Downloads was last opened, in any window; opening it clears
the badge, and the next download starts the count again. On earlier
systems the count is in the button's tooltip. A download whose file has since been moved or deleted is left
off the list. The list is kept in `downloads.txt` in the data directory
(see Data and configuration); a private window's downloads are not listed.
A downloaded file is marked as such, so macOS checks a program before it
first runs.
File ▸ Save Page As… writes a Safari-compatible `.webarchive` of the whole
page. ⌘P prints through the system print panel. ⌥⌘U shows the page's
source in a new tab; ⇧⌘C copies the page's address. File ▸ Open File…
opens a local HTML, XHTML, SVG or web archive file, as does dropping one on
the Dock icon.

Pages that ask (`alert`, `confirm`, `prompt`, HTTP authentication, file
uploads) do so through the Hermit OS tool panels or the system file picker.

## Keyboard shortcuts

| Keys | Action |
|---|---|
| ⌘L | Focus the address field |
| ⌘T / ⌘W | New tab / close tab |
| ⇧⌘W | Close window |
| ⇧⌘\ | Show all tabs |
| ⌃⌘Tab / ⌃⇧⌘Tab | Next / previous tab |
| ⌘N / ⇧⌘N | New window / new private window |
| ⌘[ / ⌘] | Back / forward |
| ⌘R / ⌘. | Reload / stop |
| ⇧⌘H | Home |
| ⌘D | Add or remove bookmark |
| ⌥⌘L / ⇧⌘B / ⌘Y | Library / bookmarks / history |
| ⌘⌫ | Delete the selected Library rows |
| ⌘F / ⌘G / ⇧⌘G | Find / next / previous |
| ⌘+ / ⌘− / ⌘0 | Zoom in / out / actual size |
| ⇧⌘R | Reader mode on / off |
| ⌘O / ⌘S / ⌘P | Open file / save page / print |
| ⌥⌘U / ⇧⌘C | View source / copy address |
| ⌥⌘A / ⌥⌘C | Fill the form around the focused field with an address / a card |
| ⌥⌘P | Fill the sign-in form or code field from Vault (while that is on) |
| ⌥⌘N | New bookmark folder (in the Library) |
| ⌃⌘B | Show or hide the bookmarks bar |
| ⌥⌘J | Show the recent downloads |
| ⌘, / ⌘? | Settings / help |

Import from Firefox…, Clear History…, Update Filter Lists, Reload
Plugins, Open Plugins Folder and Sort Tabs by Domain have no shortcut;
they are in the File, History, Tools and Window menus.

## Data and configuration

| What | Where |
|---|---|
| Bookmarks, history, per-site choices (ads allowed, zoom, camera, microphone, screen sharing, pop-ups) | `browser_bookmark`, `browser_history`, `browser_site` tables in `~/Library/Application Support/Hermit OS/shared_data.db` |
| Autofill addresses; cards without their numbers (name, last four digits, expiry) | `browser_address`, `browser_card` in the same database |
| Card numbers | the login Keychain, service `io.camb.hermit.browser.card`, one item per card (Keychain Access shows them) |
| Settings (home page, engine and custom search URL, blocker switch, enabled lists, custom lists, disabled plugins, autofill switch, Vault switch, bookmarks bar, address in title, user agent, toolbar buttons, the Loading switches, filter-list checks, the question about pages that leave and its remembered sites, items allowed and elements hidden per site, automation switch, the permissions' defaults for every site, window size, plugin settings) | `shared_settings` in the same database, keys `browser_*` |
| The control socket (while automation is on) | `~/Library/Application Support/Hermit OS/run/browser.sock`, mode 0600 |
| Vault's socket, while Vault runs | `~/Library/Application Support/Hermit OS/run/vault.sock`, mode 0600 |
| The Claude Code skill | `~/.claude/skills/hermit-browser/SKILL.md` (from `make install`) |
| Downloaded filter lists and the compiled set's stamp (`merged.stamp`) | `~/Library/Application Support/Hermit OS/browser/filters` |
| Compiled WebKit rules | `~/Library/Application Support/Hermit OS/browser/rules` |
| Plugins | `~/Library/Application Support/Hermit OS/browser/plugins` |
| The recent downloads list | `~/Library/Application Support/Hermit OS/browser/downloads.txt` (a line per download: time, path) |
| The open tabs, reopened at the next launch: each window's frame, its tabs' addresses, titles and Back/Forward lists (never private tabs) | `~/Library/Application Support/Hermit OS/browser/session.json` |
| Site icons (favicons), one PNG per host | `~/Library/Application Support/Hermit OS/browser/favicons` |
| Cookies, caches, local storage | WebKit's default persistent data store for the app (`~/Library/WebKit/io.camb.hermit.browser` and `~/Library/Caches`) |
| Downloads | `~/Downloads` |

Two environment variables move the data for development and tests:
`HERMIT_SHARED_DB` names the database file and `BROWSER_DATA_DIR` the
folder for everything else under `Hermit OS/browser` and for the control
socket. `make run` points both into `apps/browser/dev/data`, so a
development build never touches the real database.

The database is shared and polled: a change made by another Hermit OS app
(or another Browser window) shows in menus and the Library within a
second.

**Why the open tabs are in a file, not the database.** The session
changes on every page load. Any write to the shared database counts as a
change for every Hermit OS app that polls it, so keeping the session
there would make Notes, Tasks and Database Manager reload whenever you
followed a link. Nothing else needs to read it, so it is kept beside the
filter lists and the downloads list instead, written atomically (a
temporary file renamed over the old one) off the main thread.

## Standards and Acid3

The engine is the system's WebKit framework, the one Safari uses, so
standards support is Safari's for the installed macOS. `make test-acid3`
loads the Acid3 test and prints the page's own report; the score is 97/100
with tests 23, 25 and 35 failing, as in Safari, Chrome and Firefox: those
tests expect the exception `createElementNS` threw under DOM Level 3 and a
root element that does not match `:first-child`, and the DOM and Selectors
specifications have since gone the other way.

## Why things are the way they are

- **WebKit through Objective-C, not a C library.** On macOS WebKit has no
  C API; the only public interface is the Objective-C `WKWebView`, and it
  is what Safari uses. Browser keeps everything that is not a view in
  plain C (the store, the URL parser, the filter-list converter) and uses
  Objective-C where AppKit and WebKit require objects.
- **Blocking with content rules, not request callbacks.** WebKit offers no
  per-request hook in the app process; content rule lists are the way its
  network process blocks, and they are compiled once rather than evaluated
  by script. The cost is the narrower rule language described under
  Content blocking. The lists compile together as one set, so exceptions
  reach every list and each request is checked once; one set compiles at
  a time because WebKit compiles in the app's own process and the default
  set takes about 700 MB while it does.
- **No database creation.** Hermit OS Database Manager owns the shared
  file, its backups and its migrations, so Browser (like Tasks) refuses to
  run without it rather than make a second copy.
- **Native window tabs.** They give tab dragging, the tab overview and the
  Window menu for free and look like every other app's, at the price of
  one WebKit view per window rather than a tab strip of Browser's own.
