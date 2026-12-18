/*
 * macpass_protocol — what Browser and its MacPass plugin (macpass_plugin/)
 * say to each other.  The plugin, running inside MacPass, listens on a Unix
 * socket only this user can open; Browser connects, writes one JSON object
 * and half-closes, and reads one JSON object back.  One request per
 * connection.
 *
 *   {"op":"list","host":H,"port":P}
 *       → {"ok":true,"locked":L,"entries":[{"id","title","username",
 *          "password":B,"otp":B}…]}
 *       the entries whose URL is that site or a domain it is under, the
 *       closest first; "password" and "otp" say whether the entry has one, never what it is.  "locked" is true when
 *       MacPass has no open, unlocked database.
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

#ifndef BROWSER_MACPASS_PROTOCOL_H
#define BROWSER_MACPASS_PROTOCOL_H

/* The socket, in a folder of its own (mode 0700) under the home folder's
 * Hermit OS data folder (SHARED_DB_DIR_RELATIVE).                          */
#define MACPASS_SOCKET_DIR  "macpass"
#define MACPASS_SOCKET_NAME "fill.sock"

/* Names another socket, absolute, for tests; read by both ends.            */
#define MACPASS_SOCKET_ENV "HERMIT_MACPASS_SOCKET"

/* The largest message either end accepts, in bytes.                        */
#define MACPASS_MESSAGE_MAX (256 * 1024)

/* How long either end waits for the other, in seconds.                     */
#define MACPASS_TIMEOUT_S 3

#endif /* BROWSER_MACPASS_PROTOCOL_H */
