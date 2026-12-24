/*
 * peer_requirement.h — how the extension tells Marshal from another program.
 *
 * LuLu names its developer's certificate.  Marshal is built and signed by
 * whoever runs it, so the extension asks for the certificate it was signed
 * with itself: the two are always built and signed together.
 */
#import <Foundation/Foundation.h>

/*
 * peer_requirement — the code signing requirement met by a program with the
 * given identifier, signed with this process's own certificate.
 *
 * Inputs:
 *   identifier — the program's bundle identifier
 *
 * Output:
 *   the requirement's source text; nil when this process has no certificate
 *   (an ad-hoc signature), because then nothing tells it from a copy.
 */
NSString *peer_requirement(NSString *identifier);
