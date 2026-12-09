/*
 * reader_mode — the page's main text alone.  A user script, installed in
 * every tab at document start, puts `window.__browser_reader` in the main
 * frame: toggle() lays the text over the page (or takes it away again),
 * on() says which, text() gives the words shown.  The text's container
 * is found as a reader would: every paragraph credits its parent with its
 * length and its grandparent with half, less each candidate's share of
 * link text, and the best total wins (the paragraphs' own container, not
 * an ancestor full of tickers and teasers; the body only when there are
 * no paragraphs).  It is cleaned of navigation, forms, media, scripts and
 * anything named like an advert, sidebar or comment thread, stripped of
 * attributes and links, and shown in a shadow root of its own (the
 * page's styles cannot reach it; the host's geometry is inline and
 * !important so the page's rules cannot fade or hide it) in a measured
 * column with the system font, light or dark with the system.  The page
 * itself stays loaded beneath, so leaving reader mode is instant and the
 * address, history and scroll position are untouched.
 */

#import <WebKit/WebKit.h>

/*
 * browser_reader_user_script — the script to add to a tab's content
 * controller.
 *
 * Output:
 *   the script (main frame, document start).
 */
WKUserScript *browser_reader_user_script(void);

/* What the window evaluates to switch reader mode; the result is a bool:
 * reader mode is on after the call.                                        */
extern NSString *const browser_reader_toggle_js;

/* The words reader mode shows ('' when it is off), for the tests.           */
extern NSString *const browser_reader_text_js;

/* The page's main text as reader mode would show it, without showing it:
 * the title, then the cleaned text with a blank line between blocks (for
 * automation, control.h).  The result is a string.                          */
extern NSString *const browser_reader_extract_js;
