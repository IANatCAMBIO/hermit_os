/*
 * identity.h — Audit's names, spelled once for the code and the Makefile,
 * which reads them from here.
 */
#ifndef AUDIT_IDENTITY_H
#define AUDIT_IDENTITY_H

/* The name shown to the user: menus, the window's title, the About panel. */
#define AUDIT_APP_NAME "Audit"

/* The bundle is <AUDIT_BUNDLE_NAME>.app, and so is its executable. */
#define AUDIT_BUNDLE_NAME "Audit"

/* CFBundleIdentifier. */
#define AUDIT_BUNDLE_ID "io.camb.hermit.audit"

/* The helper, which runs as root: its launchd label and signing identifier,
 * and where it is installed.  Every folder on the way belongs to root. */
#define AUDIT_HELPER_ID "io.camb.hermit.audit.helper"
#define AUDIT_HELPER_PATH "/Library/PrivilegedHelperTools/io.camb.hermit.audit.helper"

/* The launchd job that starts it. */
#define AUDIT_HELPER_JOB "/Library/LaunchDaemons/io.camb.hermit.audit.helper.plist"

/* The helper's own folder: the log, and the public key it trusts. */
#define AUDIT_HELPER_DIR "/Library/Application Support/Hermit OS Audit"
#define AUDIT_KEY_FILE "approval_key"
#define AUDIT_LOG_FILE "events.log"

/* Where the app talks to it. */
#define AUDIT_SOCKET "/var/run/io.camb.hermit.audit.sock"

#endif /* AUDIT_IDENTITY_H */
