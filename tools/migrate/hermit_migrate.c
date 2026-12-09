/*
 * hermit_migrate.c — the two steps of the camb.io → Hermit OS migration a
 * shell script cannot do safely: copying Browser's card numbers to the new
 * Keychain service (without putting a card number on a command line), and
 * pointing the default-app choices at the new bundle identifiers.
 *
 * Run by migrate_from_cambio.sh; see that script for the whole migration.
 *
 *   hermit_migrate keychain   copy every com.cambio.browser.card item to
 *                             io.camb.hermit.browser.card (old items kept)
 *   hermit_migrate handlers   re-point the defaults that name an old id
 *                             (web browser, HTML, Markdown) at the new id
 *
 * Exit status: 0 on success (including "nothing to do"), 1 on any failure,
 * 2 on a usage error.
 */

#include <CoreFoundation/CoreFoundation.h>
#include <CoreServices/CoreServices.h>
#include <Security/Security.h>
#include <stdio.h>
#include <string.h>

#define OLD_CARD_SERVICE CFSTR("com.cambio.browser.card")
#define NEW_CARD_SERVICE CFSTR("io.camb.hermit.browser.card")

/*
 * print_cf — print a CFString to stdout, followed by a newline.
 *
 * Inputs:
 *   prefix — text printed before the string, must not be NULL
 *   s      — the string; NULL prints "(none)"
 *
 * Output: none.
 */
static void
print_cf(const char *prefix, CFStringRef s)
{
    char buf[512] = "(none)";

    if (s != NULL) {
        CFStringGetCString(s, buf, sizeof buf, kCFStringEncodingUTF8);
    }
    printf("%s%s\n", prefix, buf);
}

/*
 * card_query — a generic-password query for one Keychain service.
 *
 * Inputs:
 *   service — the Keychain service name
 *   account — the account (card row id), or NULL for every account
 *
 * Output: a new mutable dictionary the caller releases.
 */
static CFMutableDictionaryRef
card_query(CFStringRef service, CFStringRef account)
{
    CFMutableDictionaryRef q = CFDictionaryCreateMutable(NULL, 0,
        &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);

    CFDictionarySetValue(q, kSecClass, kSecClassGenericPassword);
    CFDictionarySetValue(q, kSecAttrService, service);
    if (account != NULL) {
        CFDictionarySetValue(q, kSecAttrAccount, account);
    }
    return q;
}

/*
 * copy_card — copy one card's item from the old service to the new one,
 * keeping its account, label and accessibility as Browser writes them.
 *
 * Inputs:
 *   attrs — the old item's attributes (from SecItemCopyMatching)
 *
 * Output: 0 when copied or already present under the new service, -1 on
 * failure (a message is printed).
 */
static int
copy_card(CFDictionaryRef attrs)
{
    CFStringRef account = CFDictionaryGetValue(attrs, kSecAttrAccount);
    CFStringRef label = CFDictionaryGetValue(attrs, kSecAttrLabel);
    CFMutableDictionaryRef q;
    CFTypeRef data = NULL;
    OSStatus st;

    if (account == NULL) {
        printf("keychain: an item without an account was skipped\n");
        return -1;
    }

    q = card_query(OLD_CARD_SERVICE, account);
    CFDictionarySetValue(q, kSecReturnData, kCFBooleanTrue);
    CFDictionarySetValue(q, kSecMatchLimit, kSecMatchLimitOne);
    st = SecItemCopyMatching(q, &data);
    CFRelease(q);
    if (st != errSecSuccess || data == NULL) {
        print_cf("keychain: could not read the card for account ", account);
        return -1;
    }

    q = card_query(NEW_CARD_SERVICE, account);
    CFDictionarySetValue(q, kSecValueData, data);
    CFDictionarySetValue(q, kSecAttrAccessible, kSecAttrAccessibleWhenUnlockedThisDeviceOnly);
    if (label != NULL) {
        CFDictionarySetValue(q, kSecAttrLabel, label);
    }
    st = SecItemAdd(q, NULL);
    CFRelease(q);
    CFRelease(data);

    if (st == errSecDuplicateItem) {
        print_cf("keychain: already copied, account ", account);
        return 0;
    }
    if (st != errSecSuccess) {
        print_cf("keychain: could not add the card for account ", account);
        return -1;
    }
    print_cf("keychain: copied the card for account ", account);
    return 0;
}

/*
 * migrate_keychain — copy every old card item to the new service.
 *
 * Inputs: none.
 *
 * Output: 0 on success or when there is nothing to copy, -1 when any item
 * failed.
 */
static int
migrate_keychain(void)
{
    CFMutableDictionaryRef q = card_query(OLD_CARD_SERVICE, NULL);
    CFTypeRef found = NULL;
    OSStatus st;
    int rc = 0;

    CFDictionarySetValue(q, kSecReturnAttributes, kCFBooleanTrue);
    CFDictionarySetValue(q, kSecMatchLimit, kSecMatchLimitAll);
    st = SecItemCopyMatching(q, &found);
    CFRelease(q);

    if (st == errSecItemNotFound) {
        printf("keychain: no cards under the old service\n");
        return 0;
    }
    if (st != errSecSuccess || found == NULL || CFGetTypeID(found) != CFArrayGetTypeID()) {
        printf("keychain: could not list the old card items (status %d)\n", (int)st);
        if (found != NULL) {
            CFRelease(found);
        }
        return -1;
    }

    for (CFIndex i = 0; i < CFArrayGetCount(found); i++) {
        if (copy_card(CFArrayGetValueAtIndex(found, i)) != 0) {
            rc = -1;
        }
    }
    CFRelease(found);
    return rc;
}

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"

/*
 * repoint_scheme — make new_id the handler for a URL scheme when old_id is.
 *
 * Inputs:
 *   scheme — the URL scheme, e.g. "http"
 *   old_id — the bundle id to replace
 *   new_id — the bundle id to set
 *
 * Output: 0 when unchanged or re-pointed, -1 on failure.  macOS asks the
 * user to confirm a new default web browser.
 */
static int
repoint_scheme(CFStringRef scheme, CFStringRef old_id, CFStringRef new_id)
{
    CFStringRef cur = LSCopyDefaultHandlerForURLScheme(scheme);
    int rc = 0;

    if (cur != NULL && CFStringCompare(cur, old_id, kCFCompareCaseInsensitive) == kCFCompareEqualTo) {
        if (LSSetDefaultHandlerForURLScheme(scheme, new_id) == noErr) {
            print_cf("handlers: re-pointed scheme ", scheme);
        } else {
            print_cf("handlers: could not re-point scheme ", scheme);
            rc = -1;
        }
    }
    if (cur != NULL) {
        CFRelease(cur);
    }
    return rc;
}

/*
 * repoint_type — make new_id the handler (all roles) for a content type
 * when old_id is.
 *
 * Inputs:
 *   uti    — the content type, e.g. "public.html"
 *   old_id — the bundle id to replace
 *   new_id — the bundle id to set
 *
 * Output: 0 when unchanged or re-pointed, -1 on failure.
 */
static int
repoint_type(CFStringRef uti, CFStringRef old_id, CFStringRef new_id)
{
    CFStringRef cur = LSCopyDefaultRoleHandlerForContentType(uti, kLSRolesAll);
    int rc = 0;

    if (cur != NULL && CFStringCompare(cur, old_id, kCFCompareCaseInsensitive) == kCFCompareEqualTo) {
        if (LSSetDefaultRoleHandlerForContentType(uti, kLSRolesAll, new_id) == noErr) {
            print_cf("handlers: re-pointed type ", uti);
        } else {
            print_cf("handlers: could not re-point type ", uti);
            rc = -1;
        }
    }
    if (cur != NULL) {
        CFRelease(cur);
    }
    return rc;
}

#pragma clang diagnostic pop

/*
 * migrate_handlers — re-point every default-app choice that names an old
 * Hermit OS bundle id.  The new apps must already be installed, so Launch
 * Services knows their ids.
 *
 * Inputs: none.
 *
 * Output: 0 on success, -1 when any choice could not be changed.
 */
static int
migrate_handlers(void)
{
    CFStringRef old_browser = CFSTR("com.cambio.browser");
    CFStringRef new_browser = CFSTR("io.camb.hermit.browser");
    int rc = 0;

    rc |= repoint_scheme(CFSTR("http"), old_browser, new_browser);
    rc |= repoint_scheme(CFSTR("https"), old_browser, new_browser);
    rc |= repoint_type(CFSTR("public.html"), old_browser, new_browser);
    rc |= repoint_type(CFSTR("net.daringfireball.markdown"),
                       CFSTR("com.cambio.markdown_preview"),
                       CFSTR("io.camb.hermit.markdown_preview"));
    return rc == 0 ? 0 : -1;
}

/*
 * main — dispatch the one subcommand.
 *
 * Inputs:
 *   argc, argv — "keychain" or "handlers"
 *
 * Output: 0 on success, 1 on failure, 2 on a usage error.
 */
int
main(int argc, char **argv)
{
    if (argc == 2 && strcmp(argv[1], "keychain") == 0) {
        return migrate_keychain() == 0 ? 0 : 1;
    }
    if (argc == 2 && strcmp(argv[1], "handlers") == 0) {
        return migrate_handlers() == 0 ? 0 : 1;
    }
    fprintf(stderr, "usage: hermit_migrate keychain|handlers\n");
    return 2;
}
