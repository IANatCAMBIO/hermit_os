/*
 * certificate_test — the certificate module on a self-signed certificate
 * made with openssl: the chain, the name, the details, the PEM export and
 * its round trip, the verdict, and the panel's controls.
 */

#import "certificate_panel.h"
#import "look.h"

#include "check.h"

/*
 * make_certificate — a self-signed certificate in DER, via openssl.
 *
 * Inputs:
 *   dir — the scratch folder
 *
 * Output:
 *   the DER bytes, or nil when openssl is missing.
 */
static NSData *
make_certificate(NSString *dir)
{
    NSString *der = [dir stringByAppendingPathComponent:@"cert.der"];
    for (NSString *openssl in @[@"/usr/bin/openssl", @"/opt/local/bin/openssl"]) {
        if (![NSFileManager.defaultManager isExecutableFileAtPath:openssl]) {
            continue;
        }
        NSTask *task = [[NSTask alloc] init];
        task.executableURL = [NSURL fileURLWithPath:openssl];
        task.arguments = @[@"req", @"-x509", @"-newkey", @"ec", @"-pkeyopt", @"ec_paramgen_curve:P-256", @"-pkeyopt", @"ec_param_enc:named_curve", @"-nodes",
                           @"-keyout", [dir stringByAppendingPathComponent:@"key.pem"], @"-out", der, @"-outform", @"DER",
                           @"-days", @"30", @"-subj", @"/CN=test.example/O=Example Ltd/C=GB",
                           @"-addext", @"subjectAltName=DNS:test.example,DNS:www.test.example"];
        task.standardError  = NSFileHandle.fileHandleWithNullDevice;
        task.standardOutput = NSFileHandle.fileHandleWithNullDevice;
        if ([task launchAndReturnError:NULL]) {
            [task waitUntilExit];
            if (task.terminationStatus == 0) {
                return [NSData dataWithContentsOfFile:der];
            }
        }
    }
    return nil;
}

/*
 * find_view — the first subview of a class, depth first.
 */
static id
find_view(NSView *root, Class cls)
{
    if ([root isKindOfClass:cls]) {
        return root;
    }
    for (NSView *sub in root.subviews) {
        id found = find_view(sub, cls);
        if (found != nil) {
            return found;
        }
    }
    return nil;
}

int
main(void)
{
    @autoreleasepool {
        [NSApplication sharedApplication];
        char scratch[1024];
        check_scratch_dir(scratch, sizeof scratch);
        NSData *der = make_certificate(@(scratch));
        check(der.length > 0, "openssl: a self-signed certificate was made");
        if (der.length == 0) {
            return check_result();
        }
        SecCertificateRef cert = SecCertificateCreateWithData(NULL, (__bridge CFDataRef)der);
        check(cert != NULL, "security: the DER parses");
        SecPolicyRef policy = SecPolicyCreateSSL(true, CFSTR("test.example"));
        SecTrustRef trust = NULL;
        check(SecTrustCreateWithCertificates(cert, policy, &trust) == errSecSuccess && trust != NULL, "security: a trust over it");

        check(browser_certificate_chain(NULL).count == 0, "chain: none for NULL");
        NSArray *chain = browser_certificate_chain(trust);
        check(chain.count == 1, "chain: the one certificate");
        check([browser_certificate_name(cert) isEqualToString:@"test.example"], "name: the common name");

        NSString *details = browser_certificate_details(cert);
        check([details hasPrefix:@"Subject\n"] && [details containsString:@"\n    Organization: Example Ltd\n"]
              && [details containsString:@"\n    Common Name: test.example\n"],
              "details: a Subject section, its attributes indented one per line");
        check([details containsString:@"Issuer"] && [details containsString:@"Valid from"] && [details containsString:@"Valid until"],
              "details: issuer and validity");
        check([details containsString:@"\nNames\n"] && [details containsString:@"www.test.example\n"], "details: a Names section with the alternative names");
        check([details containsString:@"\nCertificate\n    Serial: "], "details: the Certificate section, serial first");
        check([details containsString:@"Elliptic curve, 256 bits"], "details: the public key");
        check([details containsString:@"ECDSA with SHA-256"], "details: the signature algorithm by name");
        check([details containsString:@"SHA-256"] && [details rangeOfString:@"SHA-256: ([0-9A-F]{2} ){31}[0-9A-F]{2}\n" options:NSRegularExpressionSearch].location != NSNotFound,
              "details: the fingerprint as 32 hex pairs");
        if (![details containsString:@"Elliptic curve, 256 bits"]) printf("%s", details.UTF8String);

        NSString *pem = browser_certificate_pem(chain);
        check([pem hasPrefix:@"-----BEGIN CERTIFICATE-----\n"] && [pem hasSuffix:@"-----END CERTIFICATE-----\n"], "pem: one block");
        NSString *body = [[pem stringByReplacingOccurrencesOfString:@"-----BEGIN CERTIFICATE-----\n" withString:@""]
                          stringByReplacingOccurrencesOfString:@"\n-----END CERTIFICATE-----\n" withString:@""];
        NSData *back = [[NSData alloc] initWithBase64EncodedString:body options:NSDataBase64DecodingIgnoreUnknownCharacters];
        check([back isEqualToData:der], "pem: decodes back to the same DER");
        check([browser_certificate_pem(@[(__bridge id)cert, (__bridge id)cert]) componentsSeparatedByString:@"BEGIN CERTIFICATE"].count == 3,
              "pem: a chain gives one block per certificate");

        __block NSString *verdict = nil;
        browser_trust_verdict(trust, ^(NSString *line) { verdict = line; });
        check([verdict isEqualToString:@"Self-signed"], "verdict: a self-signed certificate, answered at once");
        browser_trust_verdict(NULL, ^(NSString *line) { verdict = line; });
        check([verdict isEqualToString:@"None"], "verdict: none without a certificate");

        /* The probe: a closed port answers "none" at once. */
        __block NSString *version = nil;
        browser_tls_probe(@"127.0.0.1", 1, ^(NSString *v) { version = v; });
        NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:3];
        while (version == nil && [deadline timeIntervalSinceNow] > 0) {
            check_spin(0.05);
        }
        check([version isEqualToString:@"none"], "probe: no handshake is \"none\"");

        SharedToolPanel *panel = browser_certificate_panel(trust, [NSURL URLWithString:@"https://test.example/"], nil);
        check_spin(0.2);
        NSView *root = panel.window.contentView;
        NSOutlineView *tree = find_view(root, NSOutlineView.class);
        NSTextView *text = find_view(root, NSTextView.class);
        check(tree.numberOfRows == 1 && [[tree itemAtRow:0] isEqual:@0] && tree.selectedRow == 0,
              "panel: the chain tree holds the one certificate, selected");
        check([text.string containsString:@"    Organization: Example Ltd"] && !text.editable, "panel: the details shown, read-only");
        check([panel.window.title isEqualToString:@"Connection Info"], "panel: titled Connection Info");
        check(find_view(root, NSImageView.class) == nil && tree.rowHeight == browser_look_conn_row_h
              && NSMinY([tree.enclosingScrollView convertRect:tree.enclosingScrollView.bounds toView:root])
                 >= NSMaxY([text.enclosingScrollView convertRect:text.enclosingScrollView.bounds toView:root]),
              "panel: no glyph; the chain tree, with short rows, above the details");
        NSTextField *host_label = nil, *tls_label = nil;
        NSMutableArray<NSView *> *fields = [NSMutableArray arrayWithObject:root];
        while (fields.count > 0) {
            NSView *v = fields.lastObject;
            [fields removeLastObject];
            if ([v isKindOfClass:NSTextField.class] && [((NSTextField *)v).stringValue isEqualToString:@"test.example"]) {
                host_label = (NSTextField *)v;
            }
            if ([v isKindOfClass:NSTextField.class] && [((NSTextField *)v).stringValue hasPrefix:@"TLS: "]) {
                tls_label = (NSTextField *)v;
            }
            [fields addObjectsFromArray:v.subviews];
        }
        /* A label's frame carries a 2 pt inset left of its text: compare alignment rects. */
        CGFloat tree_left = NSMinX([tree.enclosingScrollView convertRect:tree.enclosingScrollView.bounds toView:root]);
        check(host_label != nil && (host_label.font.fontDescriptor.symbolicTraits & NSFontDescriptorTraitBold)
              && NSMinX([host_label alignmentRectForFrame:[host_label convertRect:host_label.bounds toView:root]]) == tree_left,
              "panel: the host in bold, flush left with the tree");
        check(NSMinX([tls_label alignmentRectForFrame:[tls_label convertRect:tls_label.bounds toView:root]]) == tree_left,
              "panel: the key: value lines flush left with the tree");
        deadline = [NSDate dateWithTimeIntervalSinceNow:browser_look_tls_probe_s + 1];
        while (![tls_label.stringValue isEqualToString:@"TLS: none"] && [deadline timeIntervalSinceNow] > 0) {
            check_spin(0.1);
        }
        check([tls_label.stringValue isEqualToString:@"TLS: none"]
              && NSMinY([tls_label convertRect:tls_label.bounds toView:root]) < NSMinY([host_label convertRect:host_label.bounds toView:root]),
              "panel: TLS: none under the host (no server to shake hands with)");
        BOOL trust_line = NO, content_line = NO;
        fields = [NSMutableArray arrayWithObject:root];
        while (fields.count > 0) {
            NSView *v = fields.lastObject;
            [fields removeLastObject];
            if ([v isKindOfClass:NSTextField.class]) {
                trust_line   |= [((NSTextField *)v).stringValue isEqualToString:@"Trust: Self-signed"];
                content_line |= [((NSTextField *)v).stringValue hasPrefix:@"Content:"];
            }
            [fields addObjectsFromArray:v.subviews];
        }
        check(trust_line && !content_line, "panel: Trust: Self-signed, and no Content line");
        BOOL export_found = NO;
        NSMutableArray<NSView *> *stack = [NSMutableArray arrayWithObject:root];
        while (stack.count > 0 && !export_found) {
            NSView *v = stack.lastObject;
            [stack removeLastObject];
            if ([v isKindOfClass:NSButton.class] && [((NSButton *)v).title isEqualToString:@"Export…"]) {
                export_found = ((NSButton *)v).enabled;
            }
            [stack addObjectsFromArray:v.subviews];
        }
        check(export_found, "panel: Export… offered");
        [panel.window close];
        check_spin(0.1);

        CFRelease(trust);
        CFRelease(policy);
        CFRelease(cert);
    }
    return check_result();
}
