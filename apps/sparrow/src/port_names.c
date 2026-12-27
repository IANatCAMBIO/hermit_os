/*
 * port_names.c — see port_names.h.
 */
#include "port_names.h"

#include <arpa/inet.h>
#include <netdb.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

typedef struct {
    int         port;
    const char *protocol;   /* "TCP", "UDP" or "*" for both */
    const char *name;
    const char *note;
} port_entry;

static const port_entry known_ports[] = {
    { 20,    "TCP", "FTP data",             "File Transfer Protocol data channel; unencrypted." },
    { 21,    "TCP", "FTP",                  "File Transfer Protocol control channel; unencrypted." },
    { 22,    "TCP", "SSH",                  "Secure Shell: remote login, scp/sftp and git over SSH." },
    { 23,    "TCP", "Telnet",               "Unencrypted remote login; rarely legitimate today." },
    { 25,    "TCP", "SMTP",                 "Mail transfer between servers." },
    { 53,    "*",   "DNS",                  "Domain name lookups." },
    { 67,    "UDP", "DHCP server",          "Hands out IP addresses on the local network." },
    { 68,    "UDP", "DHCP client",          "Requests an IP address from the local network." },
    { 80,    "TCP", "HTTP",                 "Unencrypted web traffic and many API calls." },
    { 110,   "TCP", "POP3",                 "Mail retrieval; unencrypted." },
    { 123,   "UDP", "NTP",                  "Network time synchronisation." },
    { 137,   "UDP", "NetBIOS name",         "Windows/SMB name service on the local network." },
    { 138,   "UDP", "NetBIOS datagram",     "Windows/SMB browsing on the local network." },
    { 143,   "TCP", "IMAP",                 "Mail retrieval; usually upgraded with STARTTLS." },
    { 161,   "UDP", "SNMP",                 "Network device monitoring and management." },
    { 389,   "TCP", "LDAP",                 "Directory lookups, often Active Directory." },
    { 443,   "TCP", "HTTPS",                "Encrypted web traffic and most modern APIs." },
    { 443,   "UDP", "QUIC / HTTP/3",        "Encrypted web traffic over QUIC (Chrome, Safari, many CDNs)." },
    { 445,   "TCP", "SMB",                  "Windows/macOS file sharing." },
    { 465,   "TCP", "SMTPS",                "Mail submission over TLS." },
    { 514,   "UDP", "Syslog",               "Log forwarding." },
    { 548,   "TCP", "AFP",                  "Apple Filing Protocol file sharing." },
    { 587,   "TCP", "SMTP submission",      "Mail submission, usually with STARTTLS." },
    { 636,   "TCP", "LDAPS",                "Directory lookups over TLS." },
    { 853,   "TCP", "DNS over TLS",         "Encrypted DNS lookups." },
    { 993,   "TCP", "IMAPS",                "Mail retrieval over TLS." },
    { 995,   "TCP", "POP3S",                "Mail retrieval over TLS." },
    { 1194,  "*",   "OpenVPN",              "VPN tunnel." },
    { 1433,  "TCP", "SQL Server",           "Microsoft SQL Server database." },
    { 1701,  "UDP", "L2TP",                 "VPN tunnel (often with IPsec)." },
    { 1723,  "TCP", "PPTP",                 "Legacy VPN tunnel." },
    { 1883,  "TCP", "MQTT",                 "IoT messaging; unencrypted." },
    { 3306,  "TCP", "MySQL",                "MySQL/MariaDB database." },
    { 3389,  "TCP", "RDP",                  "Windows Remote Desktop." },
    { 3478,  "UDP", "STUN/TURN",            "NAT traversal for video calls and WebRTC." },
    { 4500,  "UDP", "IPsec NAT-T",          "IPsec VPN through NAT." },
    { 5060,  "*",   "SIP",                  "VoIP call signalling." },
    { 5222,  "TCP", "XMPP",                 "Chat protocol client connections." },
    { 5223,  "TCP", "Apple Push (APNs)",    "Apple Push Notification service; also XMPP over TLS." },
    { 5228,  "TCP", "Google Play/FCM",      "Google Mobile Services and Firebase push messaging." },
    { 5353,  "UDP", "mDNS / Bonjour",       "Local network service discovery." },
    { 5432,  "TCP", "PostgreSQL",           "PostgreSQL database." },
    { 5671,  "TCP", "AMQPS",                "Message queue (RabbitMQ) over TLS." },
    { 5900,  "TCP", "VNC / Screen Sharing", "Remote screen sharing." },
    { 6379,  "TCP", "Redis",                "Redis cache or database." },
    { 8080,  "TCP", "HTTP alternate",       "Alternate web port: proxies, dev servers, admin consoles." },
    { 8443,  "TCP", "HTTPS alternate",      "Alternate TLS web port: admin consoles, APIs." },
    { 9418,  "TCP", "Git",                  "Git protocol; unencrypted." },
    { 27017, "TCP", "MongoDB",              "MongoDB database." },
};

/*
 * port_describe — see port_names.h.
 */
bool
port_describe(int port, const char *protocol, char *name, size_t name_len, char *note, size_t note_len)
{
    struct servent *service;
    char lower[4] = "tcp";

    for (size_t i = 0; i < sizeof(known_ports) / sizeof(known_ports[0]); i++) {
        const port_entry *e = &known_ports[i];

        if (e->port == port && (strcmp(e->protocol, "*") == 0 || strcmp(e->protocol, protocol) == 0)) {
            snprintf(name, name_len, "%s", e->name);
            snprintf(note, note_len, "%s", e->note);
            return true;
        }
    }

    if (strcmp(protocol, "UDP") == 0) {
        strcpy(lower, "udp");
    }
    service = getservbyport(htons((uint16_t)port), lower);
    if (service != NULL) {
        snprintf(name, name_len, "%s", service->s_name);
        snprintf(note, note_len, "Registered as \"%s\" in the system services list.", service->s_name);
        return true;
    }

    snprintf(name, name_len, "%d", port);
    if (port >= 49152) {
        snprintf(note, note_len, "Dynamic/ephemeral range; usually a client-side port or a private service.");
    } else if (port >= 1024) {
        snprintf(note, note_len, "Registered range with no well-known service; likely an application-specific port.");
    } else {
        snprintf(note, note_len, "Well-known range with no common use on record.");
    }

    return false;
}
