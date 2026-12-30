/*
 * watch_events.h — hearing from the kernel, through Endpoint Security, when
 * something Audit looks after changes and when code is put into a program.
 */
#ifndef AUDIT_WATCH_EVENTS_H
#define AUDIT_WATCH_EVENTS_H

/* The kinds of event. */
#define EVENT_CHANGE "change"           /* a watched file: a snapshot will tell    */
#define EVENT_GUARDED "protected"       /* a place SIP would have kept for macOS   */
#define EVENT_INJECT "inject"           /* started with a library put into it      */
#define EVENT_THREAD "thread"           /* a thread started in another program     */
#define EVENT_TRACE "debug"             /* a debugger attached                     */
#define EVENT_LAUNCH_ITEM "startup"     /* something new starts by itself          */
#define EVENT_PERMISSION "permission"   /* a privacy permission changed            */
#define EVENT_OVERRIDE "gatekeeper"     /* the user opened what macOS had refused  */
#define EVENT_PROFILE "profile"         /* a configuration profile was added       */
#define EVENT_KEXT "kernel"             /* a kernel extension was loaded           */
#define EVENT_MALWARE "malware"         /* XProtect found some                     */
#define EVENT_MISSED "missed"           /* the kernel dropped events               */

/* What watching has come to. */
#define WATCH_ON "watching"
#define WATCH_NOT_PERMITTED "not-permitted"     /* no Full Disk Access                */
#define WATCH_NOT_ENTITLED "not-entitled"       /* macOS does not accept the signature */
#define WATCH_FAILED "failed"

/*
 * watch_events_start — start watching.  Once it has started, later calls do
 * nothing.
 *
 * Inputs:
 *   heard — called for each event, on one of two other threads, with its
 *           kind, the program that did it and what it did; the text is gone
 *           when it returns
 *
 * Output: one of the WATCH_ texts.
 */
const char *watch_events_start(void (^heard)(const char *kind, const char *program, const char *detail));

#endif /* AUDIT_WATCH_EVENTS_H */
