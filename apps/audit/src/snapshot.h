/*
 * snapshot.h — the Mac as it is now, a record for each thing looked at:
 *
 *   file     <path>       <SHA-256, mode and owner; or why not>
 *   app      <path>       <who signed it, and as what>
 *   program  <extension>  running
 *   setting  <name>       <value>
 */
#ifndef AUDIT_SNAPSHOT_H
#define AUDIT_SNAPSHOT_H

#include "record_text.h"

/*
 * snapshot_take — look at everything.  The first call checks the signature
 * of every app, which takes seconds; later ones only of those that changed
 * or whose check failed.
 * Not for two threads at once.
 *
 * Inputs:
 *   text — the records are added to it
 */
void snapshot_take(record_text *text);

#endif /* AUDIT_SNAPSHOT_H */
