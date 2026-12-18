/*
 * vault_protocol — what Browser and its Vault plugin (vault_plugin/)
 * say to each other.  The plugin, running inside Vault, listens on a Unix
 * socket only this user can open; Browser connects, writes one JSON object
 * and half-closes, and reads one JSON object back.  One request per
 * connection.
 *
 *   {"op":"list","host":H,"port":P}
 *       → {"ok":true,"locked":L,"entries":[{"id","title","username",
 *          "password":B,"otp":B}…]}
 *       the entries whose URL is that site or a domain it is under, the
 *       closest first; "password" and "otp" say whether the entry has one, never what it is.  "locked" is true when
 *       Vault has no open, unlocked database.
 *   {"op":"get","host":H,"port":P,"id":ID,"want":"login"}
 *       → {"ok":true,"username":S,"password":S}
 *   {"op":"get","host":H,"port":P,"id":ID,"want":"otp"}
 *       → {"ok":true,"otp":S}
 *       one entry's values, checked against the site again.
 *   anything refused → {"ok":false,"error":S}
 *
 * The plugin answers only a process signed as Browser is: the same bundle
 * identifier and the same signing certificate as the plugin itself.
 */

#ifndef BROWSER_VAULT_PROTOCOL_H
#define BROWSER_VAULT_PROTOCOL_H

/* The socket, in a folder of its own (mode 0700) under the home folder's
 * Hermit OS data folder (SHARED_DB_DIR_RELATIVE).                          */
#define VAULT_SOCKET_DIR  "vault"
#define VAULT_SOCKET_NAME "fill.sock"

/* Names another socket, absolute, for tests; read by both ends.            */
#define VAULT_SOCKET_ENV "HERMIT_VAULT_SOCKET"

/* The largest message either end accepts, in bytes.                        */
#define VAULT_MESSAGE_MAX (256 * 1024)

/* How long either end waits for the other, in seconds.                     */
#define VAULT_TIMEOUT_S 3

#include <CoreFoundation/CoreFoundation.h>
#include <dlfcn.h>
#include <string.h>

/*
 * vault_is_shared_suffix — may anyone register names under a domain ("com",
 * "co.uk", "github.io")?  Asks the public suffix list macOS keeps for its
 * cookies, through the call WebKit uses; it is not in a public header, so
 * it is looked up, and without it every domain counts as shared.  Both ends
 * draw the line between one site and another with it: the plugin when an
 * entry's domain may stand for a host under it, Browser when a frame is
 * part of the page's own site.
 *
 * Inputs:
 *   domain — the domain, in lower case, UTF-8
 *
 * Output:
 *   1 when it is shared, or nobody can say; 0 when it is one owner's.
 */
static inline int
vault_is_shared_suffix(const char *domain)
{
    Boolean (*top_level)(CFStringRef) = (Boolean (*)(CFStringRef))dlsym(RTLD_DEFAULT, "_CFHostIsDomainTopLevel");
    if (top_level == NULL || domain == NULL || strchr(domain, '.') == NULL) {
        return 1;
    }
    CFStringRef name   = CFStringCreateWithCString(NULL, domain, kCFStringEncodingUTF8);
    int         shared = name == NULL || top_level(name);
    if (name != NULL) {
        CFRelease(name);
    }
    return shared;
}

#endif /* BROWSER_VAULT_PROTOCOL_H */
