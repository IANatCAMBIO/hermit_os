/*
 * vault_protocol — what Browser and its Vault plugin (vault_plugin/)
 * say to each other.  The plugin, running inside Vault, listens on a Unix
 * socket only this user can open; Browser connects, writes one JSON object
 * and half-closes, and reads one JSON object back.  One request per
 * connection.
 *
 *   {"op":"list","host":H,"port":P}
 *       → {"ok":true,"locked":L,"entries":[{"id","title","username",
 *          "password":B,"otp":B}…]}
 *       the entries whose URL is that site or a domain it is under, the
 *       closest first; "password" and "otp" say whether the entry has one, never what it is.  "locked" is true when
 *       Vault has no open, unlocked database.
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

#ifndef BROWSER_VAULT_PROTOCOL_H
#define BROWSER_VAULT_PROTOCOL_H

/* The socket, in a folder of its own (mode 0700) under the home folder's
 * Hermit OS data folder (SHARED_DB_DIR_RELATIVE).                          */
#define VAULT_SOCKET_DIR  "vault"
#define VAULT_SOCKET_NAME "fill.sock"

/* Names another socket, absolute, for tests; read by both ends.            */
#define VAULT_SOCKET_ENV "HERMIT_VAULT_SOCKET"

/* The largest message either end accepts, in bytes.                        */
#define VAULT_MESSAGE_MAX (256 * 1024)

/* How long either end waits for the other, in seconds.                     */
#define VAULT_TIMEOUT_S 3

#endif /* BROWSER_VAULT_PROTOCOL_H */
