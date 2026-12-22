/*
 * certificate_panel — Connection Info, behind the lock button in the
 * toolbar: the site, the TLS version its server negotiates, whether macOS
 * trusts what WebKit was shown for the page (web_view.serverTrust), the
 * chain as a tree (the root at its top, the site's certificate at its
 * tip), each certificate's particulars as sections of key: value lines,
 * and Export… to a PEM file (the certificate alone or with the chain
 * above it).
 *
 * The plain functions are what the panel shows and what the tests check;
 * the panel itself is a SharedToolPanel.  Main thread only.
 */

#import <Cocoa/Cocoa.h>
#import <Security/Security.h>

#import "shared_tool_panel.h"

/*
 * browser_certificate_chain — the certificates the trust was built from,
 * the site's first and its issuers after it, up to the root when the
 * evaluation found one.
 *
 * Inputs:
 *   trust — the trust, or NULL
 *
 * Output:
 *   the SecCertificateRefs as an array (empty for NULL).
 */
NSArray *browser_certificate_chain(SecTrustRef trust);

/*
 * browser_certificate_name — the name a certificate is known by: its
 * common name, else its summary.
 *
 * Inputs:
 *   cert — the certificate
 *
 * Output:
 *   the name, never empty.
 */
NSString *browser_certificate_name(SecCertificateRef cert);

/*
 * browser_certificate_details — a certificate's particulars as sections:
 * a header line (Subject, Issuer, Validity, Names, Certificate), each
 * followed by its "Key: value" lines indented by
 * browser_certificate_indent: the subject's and issuer's attributes one
 * per line, the validity dates, the names it covers, its serial number,
 * public key, signature algorithm and SHA-256 fingerprint.  A section
 * with nothing to say is left out.
 *
 * Inputs:
 *   cert — the certificate
 *
 * Output:
 *   the text.
 */
NSString *browser_certificate_details(SecCertificateRef cert);

/* The spaces before a key: value line of browser_certificate_details.     */
extern NSString *const browser_certificate_indent;

/*
 * browser_tls_probe — the TLS version a server negotiates: a bare
 * handshake with it (nothing is sent after it, and its certificate is not
 * judged: the version is known once the handshake is done, whatever the
 * chain), as WebKit's own version is not exposed.
 *
 * Inputs:
 *   host — the server
 *   port — its port
 *   done — called once on the main thread with "v1.2", "v1.3" (and so
 *          on), or "none" when no handshake was made within
 *          browser_look_tls_probe_s
 */
void browser_tls_probe(NSString *host, uint16_t port, void (^done)(NSString *version));

/*
 * browser_certificate_pem — certificates as a PEM file: one
 * "-----BEGIN CERTIFICATE-----" block each, in order.
 *
 * Inputs:
 *   certs — SecCertificateRefs
 *
 * Output:
 *   the file's text.
 */
NSString *browser_certificate_pem(NSArray *certs);

/*
 * browser_trust_verdict — who stands behind the site's certificate:
 * "None" (no certificate), "Self-signed" (its issuer is itself),
 * "Publicly signed" (macOS trusts the chain up to a root it ships),
 * "Signed by a root installed on this Mac" (trusted, but the root was
 * added: a company's, or a proxy that reads the traffic), else
 * "Signed by an untrusted issuer: " and the reason (a private CA, an
 * expired certificate).  The first two are answered at once; the rest
 * need the chain evaluated, which can ask the network (revocation), so it
 * runs off the main thread and answers later.
 *
 * Inputs:
 *   trust — the trust, or NULL
 *   done  — takes the line, on the main thread, once or never twice
 */
void browser_trust_verdict(SecTrustRef trust, void (^done)(NSString *verdict));

/*
 * browser_certificate_panel — show Connection Info for a page's trust:
 * the host in bold and under it "TLS: <version>", all flush left,
 * (filled in when the probe answers) and "Trust: <verdict>"; below, the
 * chain as a tree, the chosen certificate's details under that; Export…
 * and Done.
 *
 * Inputs:
 *   trust — the page's trust, not NULL
 *   url   — the page's URL (its host and port)
 *   over  — the window to centre on
 *
 * Output:
 *   the panel, shown.
 */
SharedToolPanel *browser_certificate_panel(SecTrustRef trust, NSURL *url, NSWindow *over);
