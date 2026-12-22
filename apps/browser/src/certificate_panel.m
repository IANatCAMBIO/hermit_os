/*
 * certificate_panel.m — see certificate_panel.h.
 */

#import "certificate_panel.h"
#import "look.h"
#import "shared_ui.h"
#import "ui_util.h"

#import <Network/Network.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

#include <CommonCrypto/CommonDigest.h>

/* Name attributes by OID, for when Security gives no localized label.      */
static NSDictionary<NSString *, NSString *> *
attribute_names(void)
{
    return @{
        @"2.5.4.3":  @"Common Name",
        @"2.5.4.6":  @"Country",
        @"2.5.4.7":  @"Locality",
        @"2.5.4.8":  @"State",
        @"2.5.4.10": @"Organization",
        @"2.5.4.11": @"Organizational Unit",
        @"2.5.4.5":  @"Serial Number",
        @"1.2.840.113549.1.9.1": @"Email",
    };
}

/* Signature algorithms by OID, the ones in use on the web.                */
static NSDictionary<NSString *, NSString *> *
signature_names(void)
{
    return @{
        @"1.2.840.113549.1.1.11": @"SHA-256 with RSA",
        @"1.2.840.113549.1.1.12": @"SHA-384 with RSA",
        @"1.2.840.113549.1.1.13": @"SHA-512 with RSA",
        @"1.2.840.113549.1.1.5":  @"SHA-1 with RSA",
        @"1.2.840.113549.1.1.10": @"RSA-PSS",
        @"1.2.840.10045.4.3.2":   @"ECDSA with SHA-256",
        @"1.2.840.10045.4.3.3":   @"ECDSA with SHA-384",
        @"1.2.840.10045.4.3.4":   @"ECDSA with SHA-512",
        @"1.3.101.112":           @"Ed25519",
    };
}

/*
 * browser_certificate_chain — see certificate_panel.h.
 */
NSArray *
browser_certificate_chain(SecTrustRef trust)
{
    if (trust == NULL) {
        return @[];
    }
    CFArrayRef chain = SecTrustCopyCertificateChain(trust);
    NSArray *certs = chain != NULL ? CFBridgingRelease(chain) : @[];
    return certs;
}

/*
 * property_value — the value of one of SecCertificateCopyValues' entries,
 * which is a string, a number (a date) or an array of labelled entries.
 *
 * Inputs:
 *   values — the certificate's values
 *   oid    — the entry's key
 *
 * Output:
 *   the value, or nil.
 */
static id
property_value(NSDictionary *values, CFStringRef oid)
{
    NSDictionary *entry = values[(__bridge id)oid];
    return [entry isKindOfClass:NSDictionary.class] ? entry[(__bridge id)kSecPropertyKeyValue] : nil;
}

/*
 * entry_label — what an entry of a name or extension is called: Security's
 * localized label, else the attribute's name for its OID, else the label
 * as it is (the OID).
 *
 * Inputs:
 *   item — the entry
 *
 * Output:
 *   the label, "" for none.
 */
static NSString *
entry_label(NSDictionary *item)
{
    id localized = item[(__bridge id)kSecPropertyKeyLocalizedLabel];
    id label     = item[(__bridge id)kSecPropertyKeyLabel];
    if ([localized isKindOfClass:NSString.class] && [localized length] > 0 && ![localized isEqual:label]) {
        return localized;
    }
    if (![label isKindOfClass:NSString.class]) {
        return @"";
    }
    return attribute_names()[label] ?: label;
}

/*
 * labelled_rows — a name (subject, issuer) or an extension as key: value
 * rows: one per entry, labelled; a plain string as one unlabelled row.
 * An extension's "Critical" flag is not part of its content and is left
 * out.
 *
 * Inputs:
 *   value — the entry's value
 *
 * Output:
 *   the rows, each @[label, value] (label "" for none); empty for nothing.
 */
static NSArray<NSArray<NSString *> *> *
labelled_rows(id value)
{
    if ([value isKindOfClass:NSString.class]) {
        return @[@[@"", value]];
    }
    if (![value isKindOfClass:NSArray.class]) {
        return @[];
    }
    NSMutableArray<NSArray<NSString *> *> *rows = [NSMutableArray array];
    for (NSDictionary *item in (NSArray *)value) {
        if (![item isKindOfClass:NSDictionary.class]) {
            continue;
        }
        NSString *label = entry_label(item);
        id v = item[(__bridge id)kSecPropertyKeyValue];
        if ([v isKindOfClass:NSString.class] && ![label isEqualToString:@"Critical"]) {
            [rows addObject:@[label, v]];
        }
    }
    return rows;
}

/*
 * labelled_line — labelled_rows as one line, "label: value" entries
 * comma-separated, for matching an algorithm's OID in.
 *
 * Inputs:
 *   value — the entry's value
 *
 * Output:
 *   the line, "" for nothing.
 */
static NSString *
labelled_line(id value)
{
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    for (NSArray<NSString *> *row in labelled_rows(value)) {
        [parts addObject:row[0].length > 0 ? [NSString stringWithFormat:@"%@: %@", row[0], row[1]] : row[1]];
    }
    return [parts componentsJoinedByString:@", "];
}

/*
 * name_part — one attribute of a distinguished name.
 *
 * Inputs:
 *   value — the name's value (an array of labelled entries)
 *   oid   — the attribute's OID, e.g. "2.5.4.3" for the common name
 *
 * Output:
 *   its value, or nil.
 */
static NSString *
name_part(id value, NSString *oid)
{
    if (![value isKindOfClass:NSArray.class]) {
        return nil;
    }
    for (NSDictionary *item in (NSArray *)value) {
        if ([item isKindOfClass:NSDictionary.class] && [item[(__bridge id)kSecPropertyKeyLabel] isEqual:oid]
            && [item[(__bridge id)kSecPropertyKeyValue] isKindOfClass:NSString.class]) {
            return item[(__bridge id)kSecPropertyKeyValue];
        }
    }
    return nil;
}

/*
 * certificate_values — SecCertificateCopyValues as a dictionary.
 *
 * Inputs:
 *   cert — the certificate
 *
 * Output:
 *   the values (empty when the certificate cannot be parsed).
 */
static NSDictionary *
certificate_values(SecCertificateRef cert)
{
    CFDictionaryRef values = SecCertificateCopyValues(cert, NULL, NULL);
    return values != NULL ? CFBridgingRelease(values) : @{};
}

/*
 * browser_certificate_name — see certificate_panel.h.
 */
NSString *
browser_certificate_name(SecCertificateRef cert)
{
    NSString *cn = name_part(property_value(certificate_values(cert), kSecOIDX509V1SubjectName), @"2.5.4.3");
    if (cn.length > 0) {
        return cn;
    }
    CFStringRef summary = SecCertificateCopySubjectSummary(cert);
    NSString *name = summary != NULL ? CFBridgingRelease(summary) : @"";
    return name.length > 0 ? name : @"(unnamed certificate)";
}

/*
 * date_line — a validity date, which SecCertificateCopyValues gives as
 * seconds since 2001.
 *
 * Inputs:
 *   value — the entry's value
 *
 * Output:
 *   the date in the apps' list format, "" when missing.
 */
static NSString *
date_line(id value)
{
    if (![value isKindOfClass:NSNumber.class]) {
        return @"";
    }
    NSDate *date = [NSDate dateWithTimeIntervalSinceReferenceDate:[value doubleValue]];
    return shared_ui_format_date((int64_t)date.timeIntervalSince1970, shared_ui_date_list);
}

/*
 * key_line — the public key's kind and size.  When Security cannot build
 * the key (explicit curve parameters, an algorithm it does not know) the
 * kind alone comes from the certificate's algorithm OID.
 *
 * Inputs:
 *   cert   — the certificate
 *   values — its values
 *
 * Output:
 *   e.g. "RSA, 2048 bits", "" when unreadable.
 */
static NSString *
key_line(SecCertificateRef cert, NSDictionary *values)
{
    SecKeyRef key = SecCertificateCopyKey(cert);
    if (key == NULL) {
        NSString *algorithm = labelled_line(property_value(values, kSecOIDX509V1SubjectPublicKeyAlgorithm));
        return [algorithm containsString:@"1.2.840.113549.1.1.1"] ? @"RSA"
             : [algorithm containsString:@"1.2.840.10045.2.1"]    ? @"Elliptic curve"
             : @"";
    }
    NSDictionary *attrs = CFBridgingRelease(SecKeyCopyAttributes(key));
    CFRelease(key);
    id type = attrs[(__bridge id)kSecAttrKeyType];
    NSString *kind = [type isEqual:(__bridge id)kSecAttrKeyTypeRSA] ? @"RSA"
                   : [type isEqual:(__bridge id)kSecAttrKeyTypeECSECPrimeRandom] ? @"Elliptic curve"
                   : @"Key";
    NSNumber *bits = attrs[(__bridge id)kSecAttrKeySizeInBits];
    return bits != nil ? [NSString stringWithFormat:@"%@, %@ bits", kind, bits] : kind;
}

/*
 * fingerprint_line — the SHA-256 digest of the certificate's DER bytes, as
 * hex pairs.
 *
 * Inputs:
 *   cert — the certificate
 *
 * Output:
 *   the digest.
 */
static NSString *
fingerprint_line(SecCertificateRef cert)
{
    NSData *der = CFBridgingRelease(SecCertificateCopyData(cert));
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(der.bytes, (CC_LONG)der.length, digest);
    NSMutableString *hex = [NSMutableString stringWithCapacity:3 * CC_SHA256_DIGEST_LENGTH];
    for (size_t i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) {
        [hex appendFormat:i == 0 ? @"%02X" : @" %02X", digest[i]];
    }
    return hex;
}

NSString *const browser_certificate_indent = @"    ";

/*
 * append_section — one section of browser_certificate_details: the header
 * line, then each row indented as "Key: value" (a row without a key as
 * the value alone); nothing when there are no rows.
 *
 * Inputs:
 *   text   — the text so far
 *   header — the section's name
 *   rows   — its @[key, value] rows; rows with an empty value are skipped
 */
static void
append_section(NSMutableString *text, NSString *header, NSArray<NSArray<NSString *> *> *rows)
{
    NSMutableString *body = [NSMutableString string];
    for (NSArray<NSString *> *row in rows) {
        if (row[1].length > 0) {
            [body appendFormat:@"%@%@%@%@\n", browser_certificate_indent, row[0], row[0].length > 0 ? @": " : @"", row[1]];
        }
    }
    if (body.length > 0) {
        [text appendFormat:@"%@\n%@", header, body];
    }
}

/*
 * browser_certificate_details — see certificate_panel.h.
 */
NSString *
browser_certificate_details(SecCertificateRef cert)
{
    NSDictionary *values = certificate_values(cert);
    NSString *signature = labelled_line(property_value(values, kSecOIDX509V1SignatureAlgorithm));
    for (NSString *oid in signature_names()) {
        if ([signature containsString:oid]) {
            signature = signature_names()[oid];
            break;
        }
    }
    NSMutableString *text = [NSMutableString string];
    append_section(text, @"Subject", labelled_rows(property_value(values, kSecOIDX509V1SubjectName)));
    append_section(text, @"Issuer", labelled_rows(property_value(values, kSecOIDX509V1IssuerName)));
    append_section(text, @"Validity", @[
        @[@"Valid from",  date_line(property_value(values, kSecOIDX509V1ValidityNotBefore))],
        @[@"Valid until", date_line(property_value(values, kSecOIDX509V1ValidityNotAfter))],
    ]);
    append_section(text, @"Names", labelled_rows(property_value(values, kSecOIDSubjectAltName)));
    append_section(text, @"Certificate", @[
        @[@"Serial",     labelled_line(property_value(values, kSecOIDX509V1SerialNumber))],
        @[@"Public key", key_line(cert, values)],
        @[@"Signature",  signature],
        @[@"SHA-256",    fingerprint_line(cert)],
    ]);
    return text;
}

/*
 * browser_certificate_pem — see certificate_panel.h.
 */
NSString *
browser_certificate_pem(NSArray *certs)
{
    NSMutableString *pem = [NSMutableString string];
    for (id cert in certs) {
        NSData *der = CFBridgingRelease(SecCertificateCopyData((__bridge SecCertificateRef)cert));
        [pem appendString:@"-----BEGIN CERTIFICATE-----\n"];
        [pem appendString:[der base64EncodedStringWithOptions:NSDataBase64Encoding64CharacterLineLength
                                                               | NSDataBase64EncodingEndLineWithLineFeed]];
        [pem appendString:@"\n-----END CERTIFICATE-----\n"];
    }
    return pem;
}

/*
 * comes_with_macos — is a chain's root one that macOS ships, rather than
 * one a person, a company or a proxy has put on this Mac?
 *
 * Inputs:
 *   trust — the evaluated, trusted chain
 *
 * Output:
 *   YES when Apple ships it.
 */
static BOOL
comes_with_macos(SecTrustRef trust)
{
    CFArrayRef shipped = NULL;
    if (SecTrustSettingsCopyCertificates(kSecTrustSettingsDomainSystem, &shipped) != errSecSuccess) {
        return NO;
    }
    return [(__bridge_transfer NSArray *)shipped containsObject:browser_certificate_chain(trust).lastObject];
}

/*
 * browser_trust_verdict — see certificate_panel.h.
 */
void
browser_trust_verdict(SecTrustRef trust, void (^done)(NSString *verdict))
{
    NSArray *chain = browser_certificate_chain(trust);
    if (chain.count == 0) {
        done(@"None");
        return;
    }
    SecCertificateRef site = (__bridge SecCertificateRef)chain[0];
    NSData *subject = CFBridgingRelease(SecCertificateCopyNormalizedSubjectSequence(site));
    NSData *issuer  = CFBridgingRelease(SecCertificateCopyNormalizedIssuerSequence(site));
    if (subject != nil && [subject isEqualToData:issuer]) {
        done(@"Self-signed");
        return;
    }
    OSStatus started = SecTrustEvaluateAsyncWithError(trust, dispatch_get_main_queue(),
        ^(SecTrustRef evaluated, bool trusted, CFErrorRef error) {
            NSError *why = (__bridge NSError *)error;         /* the callback's, not ours to release */
            done(trusted ? (comes_with_macos(evaluated) ? @"Publicly signed" : @"Signed by a root installed on this Mac")
                         : [NSString stringWithFormat:@"Signed by an untrusted issuer: %@",
                            why.localizedDescription ?: @"the chain could not be verified"]);
        });
    if (started != errSecSuccess) {
        done(@"Signed by an untrusted issuer: the chain could not be verified");
    }
}

/*
 * browser_tls_probe — see certificate_panel.h.
 */
void
browser_tls_probe(NSString *host, uint16_t port, void (^done)(NSString *version))
{
    nw_parameters_t parameters = nw_parameters_create_secure_tcp(^(nw_protocol_options_t tls) {
        sec_protocol_options_set_verify_block(nw_tls_copy_sec_protocol_options(tls),
            ^(sec_protocol_metadata_t metadata, sec_trust_t trust, sec_protocol_verify_complete_t complete) {
                complete(true);   /* the version is wanted, not the server's word: nothing follows the handshake */
            }, dispatch_get_main_queue());
    }, NW_PARAMETERS_DEFAULT_CONFIGURATION);
    nw_endpoint_t endpoint = nw_endpoint_create_host(host.UTF8String, [NSString stringWithFormat:@"%u", port].UTF8String);
    nw_connection_t connection = nw_connection_create(endpoint, parameters);
    __block BOOL answered = NO;
    void (^answer)(NSString *) = ^(NSString *version) {
        if (!answered) {
            answered = YES;
            nw_connection_cancel(connection);
            done(version);
        }
    };
    nw_connection_set_queue(connection, dispatch_get_main_queue());
    nw_connection_set_state_changed_handler(connection, ^(nw_connection_state_t state, nw_error_t error) {
        if (state == nw_connection_state_ready) {
            nw_protocol_metadata_t metadata = nw_connection_copy_protocol_metadata(connection, nw_protocol_copy_tls_definition());
            tls_protocol_version_t v = metadata != NULL
                ? sec_protocol_metadata_get_negotiated_tls_protocol_version(nw_tls_copy_sec_protocol_metadata(metadata)) : 0;
            /* 0x0301 and 0x0302 are TLS 1.0 and 1.1, whose names the SDK
             * has deprecated; an old server may still answer with one. */
            answer(v == tls_protocol_version_TLSv13 ? @"v1.3" : v == tls_protocol_version_TLSv12 ? @"v1.2"
                 : v == 0x0302 ? @"v1.1" : v == 0x0301 ? @"v1.0" : @"none");
        } else if (state == nw_connection_state_failed || state == nw_connection_state_waiting) {
            answer(@"none");
        }
    });
    nw_connection_start(connection);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(browser_look_tls_probe_s * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        answer(@"none");
    });
}

/*
 * browser_chain_outline — the chain tree: an NSOutlineView that selects
 * on mouse-down, as every list of the apps does.
 */
@interface browser_chain_outline : NSOutlineView
@end

@implementation browser_chain_outline

/*
 * mouseDown: — select the row under a plain click at once, then the
 * usual handling.
 *
 * Inputs:
 *   event — the mouse-down event
 */
- (void)
mouseDown:(NSEvent *)event
{
    shared_ui_select_on_mouse_down(self, event);
    [super mouseDown:event];
}

@end

/* The panel's state: the chain and the controls over it.  The tree's items
 * are the chain's indices as NSNumbers: the root certificate (the last)
 * at the top level, each certificate's child the one it signed, down to
 * the site's (index 0).                                                   */
@interface browser_certificate_view : NSObject <NSOutlineViewDataSource, NSOutlineViewDelegate>
@property (nonatomic, strong) NSArray        *chain;
@property (nonatomic, strong) NSOutlineView  *tree;
@property (nonatomic, strong) NSTextView     *text;
@property (nonatomic, strong) NSTextField    *tls_label;
@property (nonatomic, weak)   NSWindow       *panel_window;
@end

@implementation browser_certificate_view

/*
 * selected_index — the chosen certificate's index in the chain.
 *
 * Output:
 *   the index; 0 (the site's) with no selection.
 */
- (NSUInteger)
selected_index
{
    NSNumber *item = [self.tree itemAtRow:self.tree.selectedRow];
    return item != nil ? item.unsignedIntegerValue : 0;
}

/*
 * outlineView:numberOfChildrenOfItem: — the root certificate at the top,
 * then one child per certificate: the one it signed.
 */
- (NSInteger)
outlineView:(NSOutlineView *)outline numberOfChildrenOfItem:(id)item
{
    if (item == nil) {
        return self.chain.count > 0 ? 1 : 0;
    }
    return [item unsignedIntegerValue] > 0 ? 1 : 0;
}

/*
 * outlineView:child:ofItem: — the item's one child (see above).
 */
- (id)
outlineView:(NSOutlineView *)outline child:(NSInteger)index ofItem:(id)item
{
    return item == nil ? @(self.chain.count - 1) : @([item unsignedIntegerValue] - 1);
}

/*
 * outlineView:isItemExpandable: — every certificate but the site's.
 */
- (BOOL)
outlineView:(NSOutlineView *)outline isItemExpandable:(id)item
{
    return [item unsignedIntegerValue] > 0;
}

/*
 * outlineView:viewForTableColumn:item: — the certificate's name, in the
 * apps' text size.
 */
- (NSView *)
outlineView:(NSOutlineView *)outline viewForTableColumn:(NSTableColumn *)column item:(id)item
{
    NSTextField *label = [outline makeViewWithIdentifier:@"name" owner:nil];
    if (label == nil) {
        label = [NSTextField labelWithString:@""];
        label.identifier    = @"name";
        label.font          = [NSFont systemFontOfSize:shared_look_ui_font];
        label.lineBreakMode = NSLineBreakByTruncatingTail;
    }
    label.stringValue = browser_certificate_name((__bridge SecCertificateRef)self.chain[[item unsignedIntegerValue]]);
    return label;
}

/*
 * outlineViewSelectionDidChange: — show the chosen certificate's details.
 */
- (void)
outlineViewSelectionDidChange:(NSNotification *)note
{
    if (self.chain.count > 0) {
        [self show_details:browser_certificate_details((__bridge SecCertificateRef)self.chain[self.selected_index])];
    }
}

/*
 * show_details: — the details text in the text view: section headers in
 * bold, their indented key: value lines in the regular weight.
 *
 * Inputs:
 *   details — browser_certificate_details' text
 */
- (void)
show_details:(NSString *)details
{
    NSFont *regular = [NSFont systemFontOfSize:shared_look_ui_font];
    NSFont *bold    = [NSFont boldSystemFontOfSize:shared_look_ui_font];
    NSMutableAttributedString *styled = [[NSMutableAttributedString alloc] init];
    for (NSString *line in [details componentsSeparatedByString:@"\n"]) {
        BOOL header = line.length > 0 && ![line hasPrefix:browser_certificate_indent];
        [styled appendAttributedString:[[NSAttributedString alloc] initWithString:[line stringByAppendingString:@"\n"]
            attributes:@{ NSFontAttributeName: header ? bold : regular, NSForegroundColorAttributeName: NSColor.labelColor }]];
    }
    [self.text.textStorage setAttributedString:styled];
}

/*
 * export: — Export…: a save panel for the chosen certificate as PEM, with
 * a checkbox to include the certificates above it.
 *
 * Inputs:
 *   sender — the button
 */
- (void)
export:(id)sender
{
    NSUInteger i = self.selected_index;
    if (i >= self.chain.count) {
        return;
    }
    NSSavePanel *save = [NSSavePanel savePanel];
    save.title = @"Export Certificate";
    save.nameFieldStringValue = [NSString stringWithFormat:@"%@.pem",
        [browser_certificate_name((__bridge SecCertificateRef)self.chain[i]) stringByReplacingOccurrencesOfString:@"/" withString:@"-"]];
    UTType *pem = [UTType typeWithFilenameExtension:@"pem"];
    save.allowedContentTypes = pem != nil ? @[pem] : @[UTTypeData];
    NSButton *whole = [NSButton checkboxWithTitle:@"Include the certificates above it (the whole chain)" target:nil action:NULL];
    whole.state = i + 1 < self.chain.count ? NSControlStateValueOn : NSControlStateValueOff;
    whole.enabled = i + 1 < self.chain.count;
    [whole sizeToFit];
    save.accessoryView = whole;
    NSArray *chain = self.chain;
    [save beginSheetModalForWindow:self.panel_window completionHandler:^(NSModalResponse response) {
        if (response != NSModalResponseOK || save.URL == nil) {
            return;
        }
        NSArray *certs = whole.state == NSControlStateValueOn
            ? [chain subarrayWithRange:NSMakeRange(i, chain.count - i)]
            : @[chain[i]];
        NSError *error = nil;
        if (![browser_certificate_pem(certs) writeToURL:save.URL atomically:YES encoding:NSUTF8StringEncoding error:&error]) {
            shared_ui_notice(self.panel_window, @"Could not export the certificate", error.localizedDescription, nil);
        }
    }];
}

@end

/*
 * key_value_label — one "Key: value" line of the header, the key in the
 * secondary colour.
 *
 * Inputs:
 *   key   — the key
 *   value — the value
 *
 * Output:
 *   the label.
 */
static NSTextField *
key_value_label(NSString *key, NSString *value)
{
    NSTextField *label = [NSTextField labelWithString:@""];
    label.font = [NSFont systemFontOfSize:shared_look_ui_font];
    NSMutableAttributedString *line = [[NSMutableAttributedString alloc]
        initWithString:[NSString stringWithFormat:@"%@: ", key]
            attributes:@{ NSFontAttributeName: label.font, NSForegroundColorAttributeName: NSColor.secondaryLabelColor }];
    [line appendAttributedString:[[NSAttributedString alloc] initWithString:value
        attributes:@{ NSFontAttributeName: label.font, NSForegroundColorAttributeName: NSColor.labelColor }]];
    label.attributedStringValue = line;
    return label;
}

/*
 * browser_certificate_panel — see certificate_panel.h.
 */
SharedToolPanel *
browser_certificate_panel(SecTrustRef trust, NSURL *url, NSWindow *over)
{
    browser_certificate_view *view = [[browser_certificate_view alloc] init];
    view.chain = browser_certificate_chain(trust);
    NSString *host = url.host ?: @"";

    /* The header: the host, then the key: value lines, all flush left. */
    NSTextField *host_label = [NSTextField labelWithString:host];
    host_label.font = [NSFont boldSystemFontOfSize:browser_look_conn_host_font];
    view.tls_label = key_value_label(@"TLS", @"…");
    NSTextField *trust_label = key_value_label(@"Trust", @"…");
    NSStackView *lines = shared_ui_vstack(@[view.tls_label, trust_label], browser_look_conn_line_gap);
    browser_tls_probe(host, (uint16_t)(url.port.unsignedIntValue ?: 443), ^(NSString *version) {
        view.tls_label.attributedStringValue = key_value_label(@"TLS", version).attributedStringValue;
    });
    browser_trust_verdict(trust, ^(NSString *verdict) {
        trust_label.attributedStringValue = key_value_label(@"Trust", verdict).attributedStringValue;
    });

    /* The chain tree, then the chosen certificate's details under it. */
    view.tree = [[browser_chain_outline alloc] initWithFrame:NSZeroRect];
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"name"];
    [view.tree addTableColumn:column];
    view.tree.outlineTableColumn = column;
    view.tree.headerView = nil;
    view.tree.rowHeight  = browser_look_conn_row_h;
    view.tree.dataSource = view;
    view.tree.delegate   = view;
    NSScrollView *tree_scroll = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    tree_scroll.documentView = view.tree;
    tree_scroll.hasVerticalScroller = YES;
    tree_scroll.borderType = NSBezelBorder;
    tree_scroll.translatesAutoresizingMaskIntoConstraints = NO;

    NSScrollView *scroll = [NSTextView scrollableTextView];
    view.text = scroll.documentView;
    view.text.editable = NO;
    view.text.textContainerInset = NSMakeSize(4, 4);
    scroll.borderType = NSBezelBorder;
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    [NSLayoutConstraint activateConstraints:@[
        [tree_scroll.widthAnchor constraintEqualToConstant:browser_look_cert_w],
        [tree_scroll.heightAnchor constraintEqualToConstant:browser_look_conn_tree_h],
        [scroll.widthAnchor constraintEqualToConstant:browser_look_cert_w],
        [scroll.heightAnchor constraintEqualToConstant:browser_look_cert_h],
    ]];
    [view.tree reloadData];
    [view.tree expandItem:nil expandChildren:YES];
    [view.tree selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)MAX(view.tree.numberOfRows - 1, 0)] byExtendingSelection:NO];

    NSButton *export_button = [NSButton buttonWithTitle:@"Export…" target:view action:@selector(export:)];
    export_button.controlSize = NSControlSizeSmall;
    export_button.font        = [NSFont systemFontOfSize:shared_look_ui_font];
    export_button.enabled     = view.chain.count > 0;

    NSStackView *content = shared_ui_vstack(@[host_label, lines, tree_scroll, scroll, export_button], shared_look_settings_row_gap);

    SharedToolPanel *panel = [SharedToolPanel panel_with_title:@"Connection Info" headline:@"" subtitle:nil
                                                        symbol:nil content:content
                                                       buttons:@[@"Done"] destructive:-1
                                                       handler:^NSString *(NSInteger index) {
        (void)view;   /* kept alive, with the chain, until the panel closes */
        return nil;
    }];
    view.panel_window = panel.window;
    [panel show_over:over];
    return panel;
}
