/*
 * port_names.h — what a port is commonly used for.  Main thread only, as it
 * may read the system's list of services.
 */
#ifndef SPARROW_PORT_NAMES_H
#define SPARROW_PORT_NAMES_H

#include <stdbool.h>
#include <stddef.h>

/*
 * port_describe — a port's service and its use.
 *
 * Inputs:
 *   port     — the port
 *   protocol — "TCP" or "UDP"
 *   name     — receives the service's short name; the port's number when it
 *              has none
 *   name_len — its size
 *   note     — receives a sentence on its use
 *   note_len — its size
 *
 * Output:
 *   whether the port has a known service.
 */
bool port_describe(int port, const char *protocol, char *name, size_t name_len, char *note, size_t note_len);

#endif /* SPARROW_PORT_NAMES_H */
