---
name: hermit-browser
description: Drive the Hermit OS Browser app on this Mac from the shell — open tabs, read pages as an outline or main text, click, type and fill forms by reference, run JavaScript, take screenshots, fetch images and files with the page's cookies, and read or change cookies, history and bookmarks — over its control socket with curl. Use whenever a task needs a real browser session on this machine (sites that need the user's logins, pages that need JavaScript, checking how a page renders, pulling data behind a login, filling a form for the user), or whenever the user mentions Browser, "my browser", the control socket, or asks to browse, open, read or screenshot a web page. Not for Claude in Chrome or the built-in browser pane, which have their own skills.
---

# Driving Browser

Browser (the Hermit OS WebKit browser) answers plain HTTP on a Unix socket while
Settings ▸ General ▸ "Allow automation over the control socket" is on. The
only client needed is `curl --unix-socket`. Every answer is JSON unless the
route says otherwise; errors are `{"error": "…"}` with a 4xx or 5xx status.

## Setup

```sh
SOCK="$HOME/Library/Application Support/Hermit OS/run/browser.sock"
AGENT="Claude Code ${CLAUDE_CODE_SESSION_ID:0:8}"       # the name the user sees on the tab
b() { curl -s --unix-socket "$SOCK" -H "X-Agent: $AGENT" "$@"; }   # the whole client
b http://browser/                                      # {"app":"Browser","tabs":N,…}
```

- **No socket or connection refused:** Browser is not running or the switch is
  off. Ask the user to open Browser and turn automation on (the switch at
  the top of Tools ▸ Automation or the toolbar's antenna, or ⌘, ▸ General).
  Every request you make is listed in that popover and in the session log
  the user can export.
  Never try to start the app or flip the setting yourself.
- A development copy started with `make run` listens at
  `<repo>/apps/browser/dev/data/browser/browser.sock` instead (in `$TMPDIR`
  when that path is over 103 bytes); the switch is per database.
- The host in the URL (`browser`) is ignored; only the path matters.
- Every request goes through `b`, so it carries the `X-Agent` header: each
  tab you act on (any `/tabs/ID/…` route, or a tab you open) shows the user
  a red banner above the page, "This tab is being controlled by
  automation: Claude Code 1a2b3c4d (claude, pid N)", until they switch
  automation off. Tabs you never touch stay unmarked, so act only on the
  tabs the task needs. Routes outside a tab (cookies, history, bookmarks,
  the tab list) flash a passing status message naming you instead. Keep the header honest; `b http://browser/`
  answers with the identity shown, under `agent`.
- JSON bodies: `-H 'Content-Type: application/json' -d '{…}'`. Query
  parameters work too, except for the page actions (click, type, select,
  press, scroll) and answering a dialog: send those a JSON body. In a query
  an action gets numbers and flags as strings, so `clear=false` or
  `count=2` does nothing there, and `/dialog` reads only the body.

## The working loop

1. **List or open a tab.** `b http://browser/tabs` shows every tab with its
   `id`; `b -X POST http://browser/tabs -d '{"url":"https://…"}'` opens a
   new window and answers when the page has loaded. Add `"private": true`
   for a throwaway session with no history and its own cookies, or
   `"beside": <id>` to open next to an existing tab. Prefer reusing the
   user's tabs when the task is about what they are looking at.
2. **Outline the page.** `b http://browser/tabs/ID/outline` is a text
   outline: headings, text, links, images and controls, each control with a
   reference `@N`. `?interactive=1` lists only what can be acted on;
   `?selector=main` roots it at an element; `?format=json` gives nodes.
3. **Act by reference** (`"ref": 12`) or CSS selector (`"selector": "#q"`):
   click, type, select, press, scroll. Refs stay valid for the life of the
   page; after a navigation take a new outline.
4. **Read the result:** `/text` for the main text, `/outline` again, `/eval`
   for anything specific, `/screenshot` when layout matters.
5. **Stop and ask the user** before anything that spends money, sends a
   message, deletes data or agrees to terms on their behalf.

## Routes

| Method, path | Body / query | Answer |
|---|---|---|
| `GET /` | | app, version, pid, tab count, socket path, `agent` (who you are taken to be) |
| `GET /tabs` | | every tab: id, url, title, loading, private, reader, group (its window), key, can_go_back, can_go_forward, dialog |
| `POST /tabs` | `url` or `input` (as typed in the address field), `private`, `beside`, `front`, `wait` | the new tab, after its load. `front` counts only with `beside`, which also takes the neighbour's privacy, not `private`; without `beside` a new window opens in front |
| `GET /tabs/ID` · `DELETE /tabs/ID` | | one tab · closes it |
| `POST /tabs/ID/activate` | | brings the tab and the app to the front |
| `POST /tabs/ID/go` | `url` or `input`, `wait` (default true) | the tab after the load (`loaded`, `timed_out`) |
| `POST /tabs/ID/back` · `/forward` · `/reload` · `/stop` | `wait` | the tab |
| `GET /tabs/ID/wait` | | answers when the pending load ends (30 s at most) |
| `GET /tabs/ID/text` | `full=1` for everything shown | text/plain: the main text as Reader mode finds it |
| `GET /tabs/ID/html` | | text/html: the live document |
| `GET /tabs/ID/outline` | `selector`, `interactive=1`, `format=json` | the outline (text, or JSON nodes) |
| `POST /tabs/ID/click` | `ref` or `selector`, `count` (2 for double), `wait` | `{ok, name}`; with `wait`, the tab after any load it started |
| `POST /tabs/ID/type` | `ref`/`selector`, `text`, `clear` (default true), `submit` (press Enter after), `wait` | `{ok, value}` |
| `POST /tabs/ID/select` | `ref`/`selector`, `value` or `label` | `{ok, value, label}` |
| `POST /tabs/ID/press` | `key` (Enter, Tab, Escape, ArrowDown, a…), optional `ref`/`selector` | `{ok, default_prevented}` |
| `POST /tabs/ID/scroll` | `ref`/`selector` (into view), or `to: "top"/"bottom"`, or `x`, `y` (default: most of a screen down) | `{ok, x, y, height, viewport}` |
| `POST /tabs/ID/eval` | `js`: the body of an async function; `return` a value, `await` allowed | `{value}`; a thrown error is 400 with its message |
| `GET /tabs/ID/screenshot` | `ref` or `selector` for one element, `scale` (1; above 0, at most 4) | image/png of the visible page or the element |
| `GET /tabs/ID/fetch?url=` | | the resource's bytes with its Content-Type, fetched by the page with its cookies |
| `GET /tabs/ID/console` | `clear=1` | the page's console lines and errors since its load (main frame only; lines written before automation was switched on are not there) |
| `GET /tabs/ID/dialog` · `POST /tabs/ID/dialog` | `accept` (say `true`: a body without it refuses), `text` (prompt), `user`, `password` (HTTP auth), `remember` (permission, redirect) | the pending alert/confirm/prompt/auth/permission (camera, microphone, screen)/redirect (the page would leave for the site `to`) · answers it |
| `GET /cookies` | `domain`, `name` | cookies of the default store (`/tabs/ID/cookies`: the tab's store, which differs for private windows) |
| `POST /cookies` | `name`, `value`, `domain`, `path`, `expires` (unix s), `secure`, `http_only`, `same_site` | the cookie set |
| `DELETE /cookies` | `domain` and/or `name` (one required) | `{deleted: n}` |
| `GET /history` | `q`, `limit` (100) | pages, newest first: id, url, title, visits, first_visit, last_visit |
| `DELETE /history/ID` · `DELETE /history` | `since` (unix s, 0 = all) | forgets a page · pages since |
| `GET /bookmarks` | `q` | bookmarks and folders in outline order, each with `folder` (its path) |
| `POST /bookmarks` | `url`, `title`, `folder` ("Work / Clients", made when missing) | `{id, folder_id}` |
| `DELETE /bookmarks/ID` | | removes a bookmark, or a folder with its contents |
| `GET /downloads` | | recent downloads that still exist: path, time |

Statuses: 400 bad parameters or a failed action (the error says what), 404 no
such tab or route, 405 wrong method, 409 nothing to do (no dialog pending,
nothing to go back to, the tab closed, or no outline, text or screenshot to
be had, as when a selector matches nothing), 413 a body over 16 MB, 502 a
fetch the site refused.

## Examples

```sh
T=$(b -X POST http://browser/tabs -d '{"url":"https://example.org/login"}' | jq .id)
b "http://browser/tabs/$T/outline?interactive=1"
#  - textbox @3 "Email" type="email" value=""
#  - textbox @4 "Password" type="password" value=""
#  - button @5 "Sign in"
b -X POST "http://browser/tabs/$T/type"  -d '{"ref":3,"text":"ada@example.org"}'
b -X POST "http://browser/tabs/$T/type"  -d '{"ref":4,"text":"…"}'
b -X POST "http://browser/tabs/$T/click" -d '{"ref":5,"wait":true}'     # answers after the page that follows loads
b "http://browser/tabs/$T/text" | head -40
b "http://browser/tabs/$T/screenshot" -o /tmp/page.png                   # then Read the PNG
b "http://browser/tabs/$T/fetch?url=https://example.org/chart.png" -o /tmp/chart.png
b -X POST "http://browser/tabs/$T/eval" -d '{"js":"return [...document.querySelectorAll(\"table tr\")].map(r => r.innerText)"}'
b "http://browser/cookies?domain=example.org" | jq '.[].name'
b "http://browser/history?q=invoice&limit=20" | jq -r '.[] | "\(.last_visit)\t\(.url)"'
```

## Things to know

- **Dialogs block the action that opened them.** A click that makes the page
  call `alert()`, `confirm()` or `prompt()`, or a load that asks for HTTP
  authentication, does not answer until the dialog is answered. Run such a
  request with `-m 5` (curl's timeout) or in the background, then
  `GET /tabs/ID/dialog` and `POST /tabs/ID/dialog`. The user sees the same
  dialog and can answer it too.
- **Waits.** Navigation routes answer when the load ends, up to 30 s
  (`timed_out: true` after). Single-page apps that change without a load
  are read with a fresh outline or `/eval`; `scroll` loads more of an
  endless page.
- **The outline is capped** at about 200 000 characters; a cut outline says
  so. Narrow it with `selector=` or `interactive=1`.
- **Screenshots** are of the visible viewport (or one element, scrolled into
  view), not the whole page; scroll and take another for more.
- **Typing** sets the field's value and fires the input and change events
  frameworks listen for; `press` sends key events. For a search box, `type`
  with `"submit": true`.
- **Privacy.** Everything in the user's browser is reachable: their logins,
  cookies and history. Read what the task needs, nothing more; never copy
  cookie values, passwords or personal data into files, messages or other
  services unless the user asks for exactly that. Say what you are about to
  do on a site before you do it when it changes anything there.
- **A tab's status bar** shows each request made of it, so the user can see
  automation at work. `POST /tabs/ID/activate` brings a tab forward when
  they should look.
