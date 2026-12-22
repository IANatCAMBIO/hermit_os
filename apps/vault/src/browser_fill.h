/*
 * browser_fill — Vault serves Hermit OS Browser's sign-in forms and
 * one-time codes from the open, unlocked database.
 *
 * Vault listens on the socket lib/vault_fill/src/vault_protocol.h
 * describes and answers only Browser: a process signed with Browser's
 * bundle identifier (BROWSER_FILL_CLIENT_ID, which the Makefile reads from
 * apps/browser/src/identity.h) and the same certificate as Vault. Signed
 * ad hoc, Vault serves no one, since anyone can claim an identifier.
 *
 * It hands out an entry only for the site asked about, never writes to the
 * database and never logs a value. Vault's objects are used on the main
 * thread only; the socket is read and written off it.
 */

#import <Foundation/Foundation.h>
#import "KeePassKit/KeePassKit.h"

/*
 * browser_fill_start — start serving Browser. Call once, when the app has
 * finished launching.
 *
 * Output: none; when Vault is not signed with a certificate or the socket
 * cannot be made, it stays idle with the reason in the log.
 */
void browser_fill_start(void);

/*
 * browser_fill_match — how closely an entry's URL fits a site. Its host
 * must be the page's or a domain the page's is under ("example.com" for
 * "login.example.com", never the reverse, a lookalike or a shared suffix),
 * and its port the same; a URL written without a scheme
 * ("example.com/login") counts as HTTPS.
 *
 * Inputs:
 *   entry — the entry
 *   host  — the page's host
 *   port  — the page's port
 *
 * Output: the length of the host that matched, so the closest is the
 * greatest; 0 when the entry is not for the site.
 */
NSUInteger browser_fill_match(KPKEntry *entry, NSString *host, NSInteger port);

/*
 * browser_fill_answer — what to say to one request (vault_protocol.h),
 * from the documents open in Vault. Main thread only.
 *
 * Inputs:
 *   request — the decoded JSON, of any shape
 *
 * Output: the answer, ready for JSON.
 */
NSDictionary *browser_fill_answer(id request);
