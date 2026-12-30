/*
 * watch_events.c — hearing from the kernel.
 *
 * Two clients.  The first hears of changes to files, and only of those on
 * the watch list: its muting is inverted, so the kernel itself drops the
 * rest and a busy disk costs nothing.  The second hears of the rare events
 * that have no file to select by, and of every program started, for what is
 * in its environment.  Neither can hold a program up: they are told, not
 * asked.
 */
#include "watch_events.h"

#include "watch_list.h"

#include <Block.h>
#include <EndpointSecurity/EndpointSecurity.h>
#include <bsm/libbsm.h>
#include <limits.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

static void (^sink)(const char *kind, const char *program, const char *detail);

/* A string token, for "%.*s". */
#define TOKEN(token) (int)(token).length, (token).length > 0 ? (token).data : ""

/*
 * report — pass an event on.
 *
 * Inputs:
 *   kind    — an EVENT_ text
 *   process — who did it, or NULL
 *   detail  — what
 */
static void
report(const char *kind, const es_process_t *process, const char *detail)
{
    char program[PATH_MAX + 128] = "";

    if (process != NULL) {
        const char *signer = process->is_platform_binary ? "Apple" : "no team ID";

        if (!process->is_platform_binary && process->team_id.length > 0) {
            signer = process->team_id.data;         /* a token's text ends with a NUL */
        }
        snprintf(program, sizeof program, "%.*s (%s)", TOKEN(process->executable->path), signer);
    }
    sink(kind, program, detail);
}

/*
 * note_missed — tell if the kernel dropped events for want of room.
 *
 * Inputs:
 *   message — an event
 *   last    — the client's last sequence number; updated
 */
static void
note_missed(const es_message_t *message, uint64_t *last)
{
    if (*last != 0 && message->global_seq_num > *last + 1) {
        char detail[64];

        snprintf(detail, sizeof detail, "%llu events were dropped", message->global_seq_num - *last - 1);
        report(EVENT_MISSED, NULL, detail);
    }
    *last = message->global_seq_num;
}

/* ── Files ──────────────────────────────────────────────────────────────── */

/*
 * join — a folder and a name in it as a path.
 *
 * Inputs:
 *   out    — receives the path
 *   folder — the folder
 *   name   — the name
 */
static void
join(char out[PATH_MAX], const es_file_t *folder, es_string_token_t name)
{
    snprintf(out, PATH_MAX, "%.*s/%.*s", TOKEN(folder->path), TOKEN(name));
}

/*
 * changed_paths — which files an event changed, and how.
 *
 * Inputs:
 *   message — the event
 *   path    — receives the file, and for a rename where it was; empty for none
 *   from    — receives where it was
 *
 * Output: the verb, or NULL for an event that changed nothing.
 */
static const char *
changed_paths(const es_message_t *message, char path[PATH_MAX], char from[PATH_MAX])
{
    const es_events_t *event = &message->event;
    const es_file_t *file = NULL;
    const char *verb = NULL;

    path[0] = from[0] = '\0';
    switch (message->event_type) {
    case ES_EVENT_TYPE_NOTIFY_CLOSE:
        if (event->close.modified || (message->version >= 6 && event->close.was_mapped_writable)) {
            file = event->close.target;
            verb = "wrote";
        }
        break;
    case ES_EVENT_TYPE_NOTIFY_CREATE:
        verb = "created";
        if (event->create.destination_type == ES_DESTINATION_TYPE_EXISTING_FILE) {
            file = event->create.destination.existing_file;
        } else {
            join(path, event->create.destination.new_path.dir, event->create.destination.new_path.filename);
        }
        break;
    case ES_EVENT_TYPE_NOTIFY_RENAME:
        verb = "moved";
        snprintf(from, PATH_MAX, "%.*s", TOKEN(event->rename.source->path));
        if (event->rename.destination_type == ES_DESTINATION_TYPE_EXISTING_FILE) {
            file = event->rename.destination.existing_file;
        } else {
            join(path, event->rename.destination.new_path.dir, event->rename.destination.new_path.filename);
        }
        break;
    case ES_EVENT_TYPE_NOTIFY_UNLINK:
        verb = "deleted";
        file = event->unlink.target;
        break;
    case ES_EVENT_TYPE_NOTIFY_CLONE:
        verb = "copied to";
        join(path, event->clone.target_dir, event->clone.target_name);
        break;
    case ES_EVENT_TYPE_NOTIFY_COPYFILE:
        verb = "copied to";
        join(path, event->copyfile.target_dir, event->copyfile.target_name);
        break;
    case ES_EVENT_TYPE_NOTIFY_LINK:
        verb = "linked";
        join(path, event->link.target_dir, event->link.target_filename);
        break;
    case ES_EVENT_TYPE_NOTIFY_TRUNCATE:
        verb = "cut short";
        file = event->truncate.target;
        break;
    case ES_EVENT_TYPE_NOTIFY_SETMODE:
        verb = "changed the permissions of";
        file = event->setmode.target;
        break;
    case ES_EVENT_TYPE_NOTIFY_SETOWNER:
        verb = "changed the owner of";
        file = event->setowner.target;
        break;
    default:
        break;
    }
    if (file != NULL) {
        snprintf(path, PATH_MAX, "%.*s", TOKEN(file->path));
    }
    return verb;
}

/*
 * is_macos — whether a program is part of macOS that changes protected files
 * as its work.  Its commands (/bin/cp, /usr/bin/sed) are not: anything can
 * run those.
 *
 * Inputs:
 *   process — the program
 *
 * Output: true if so.
 */
static bool
is_macos(const es_process_t *process)
{
    es_string_token_t path = process->executable->path;

    return process->is_platform_binary && path.length > 13 &&
           (strncmp(path.data, "/System/", 8) == 0 || strncmp(path.data, "/usr/libexec/", 13) == 0);
}

/*
 * file_event — a file on the list was, perhaps, changed.
 *
 * Inputs:
 *   message — the event
 */
static void
file_event(const es_message_t *message)
{
    static uint64_t last;
    char paths[2][PATH_MAX];
    const char *verb = changed_paths(message, paths[0], paths[1]);

    note_missed(message, &last);
    if (verb == NULL || audit_token_to_pid(message->process->audit_token) == getpid()) {
        return;
    }
    for (int i = 0; i < 2; i++) {
        watch_kind kind = paths[i][0] != '\0' ? watch_kind_of(paths[i]) : watch_none;
        char detail[PATH_MAX + 64];

        if (kind == watch_none || (kind == watch_guarded && is_macos(message->process))) {
            continue;
        }
        snprintf(detail, sizeof detail, "%s %s", i == 0 ? verb : "moved away", paths[i]);
        report(kind == watch_guarded ? EVENT_GUARDED : EVENT_CHANGE, message->process, detail);
    }
}

/* ── Everything else ────────────────────────────────────────────────────── */

/*
 * check_environment — tell if a program was started with a library put into
 * it, other than by Ammonia.
 *
 * Inputs:
 *   message — the start
 */
static void
check_environment(const es_message_t *message)
{
    static const char name[] = "DYLD_INSERT_LIBRARIES=";
    static const size_t length = sizeof name - 1;
    const es_event_exec_t *exec = &message->event.exec;
    uint32_t count = es_exec_env_count(exec);

    for (uint32_t i = 0; i < count; i++) {
        es_string_token_t entry = es_exec_env(exec, i);

        if (entry.length > length && memcmp(entry.data, name, length) == 0 &&
            !watch_is_loader(entry.data + length, entry.length - length)) {
            char detail[2 * PATH_MAX];

            snprintf(detail, sizeof detail, "put %.*s into %.*s", (int)(entry.length - length), entry.data + length,
                     TOKEN(exec->target->executable->path));
            report(EVENT_INJECT, message->process, detail);
        }
    }
}

/*
 * system_event — a program was started, or something rare happened.
 *
 * Inputs:
 *   message — the event
 */
static void
system_event(const es_message_t *message)
{
    static uint64_t last;
    const es_events_t *event = &message->event;
    char detail[2 * PATH_MAX];

    note_missed(message, &last);
    switch (message->event_type) {
    case ES_EVENT_TYPE_NOTIFY_EXEC:
        check_environment(message);
        return;
    case ES_EVENT_TYPE_NOTIFY_REMOTE_THREAD_CREATE:
        snprintf(detail, sizeof detail, "started a thread in %.*s",
                 TOKEN(event->remote_thread_create.target->executable->path));
        report(EVENT_THREAD, message->process, detail);
        return;
    case ES_EVENT_TYPE_NOTIFY_TRACE:
        snprintf(detail, sizeof detail, "attached to %.*s", TOKEN(event->trace.target->executable->path));
        report(EVENT_TRACE, message->process, detail);
        return;
    case ES_EVENT_TYPE_NOTIFY_BTM_LAUNCH_ITEM_ADD: {
        const es_event_btm_launch_item_add_t *added = event->btm_launch_item_add;

        snprintf(detail, sizeof detail, "added %.*s, which runs %.*s", TOKEN(added->item->item_url),
                 TOKEN(added->executable_path));
        report(EVENT_LAUNCH_ITEM, added->instigator != NULL ? added->instigator : message->process, detail);
        return;
    }
    case ES_EVENT_TYPE_NOTIFY_PROFILE_ADD: {
        const es_event_profile_add_t *added = event->profile_add;

        snprintf(detail, sizeof detail, "%s the profile %.*s (%.*s)", added->is_update ? "updated" : "installed",
                 TOKEN(added->profile->display_name), TOKEN(added->profile->identifier));
        report(EVENT_PROFILE, added->instigator != NULL ? added->instigator : message->process, detail);
        return;
    }
    case ES_EVENT_TYPE_NOTIFY_KEXTLOAD:
        snprintf(detail, sizeof detail, "loaded %.*s", TOKEN(event->kextload.identifier));
        report(EVENT_KEXT, message->process, detail);
        return;
    case ES_EVENT_TYPE_NOTIFY_XP_MALWARE_DETECTED:
        snprintf(detail, sizeof detail, "found %.*s in %.*s", TOKEN(event->xp_malware_detected->malware_identifier),
                 TOKEN(event->xp_malware_detected->detected_path));
        report(EVENT_MALWARE, message->process, detail);
        return;
    default:
        break;
    }
    if (__builtin_available(macOS 15.0, *)) {
        if (message->event_type == ES_EVENT_TYPE_NOTIFY_GATEKEEPER_USER_OVERRIDE) {
            const es_event_gatekeeper_user_override_t *opened = event->gatekeeper_user_override;
            es_string_token_t path = opened->file_type == ES_GATEKEEPER_USER_OVERRIDE_FILE_TYPE_FILE
                ? opened->file.file->path : opened->file.file_path;

            snprintf(detail, sizeof detail, "opened %.*s although macOS had refused to", TOKEN(path));
            report(EVENT_OVERRIDE, message->process, detail);
        }
    }
    if (__builtin_available(macOS 15.4, *)) {
        if (message->event_type == ES_EVENT_TYPE_NOTIFY_TCC_MODIFY) {
            const es_event_tcc_modify_t *changed = event->tcc_modify;

            snprintf(detail, sizeof detail, "%s %.*s for %.*s",
                     changed->right == ES_TCC_AUTHORIZATION_RIGHT_DENIED ? "denied" : "changed",
                     TOKEN(changed->service), TOKEN(changed->identity));
            report(EVENT_PERMISSION, changed->instigator != NULL ? changed->instigator : message->process, detail);
        }
    }
}

/* ── Starting ───────────────────────────────────────────────────────────── */

/*
 * start_files — start the client that hears of files.
 *
 * Inputs:
 *   client — receives it
 *
 * Output: es_new_client's answer; ES_NEW_CLIENT_RESULT_ERR_INTERNAL too if
 *         it could not be set up, with no client left.
 */
static es_new_client_result_t
start_files(es_client_t **client)
{
    static const es_event_type_t wanted[] = {
        ES_EVENT_TYPE_NOTIFY_CLOSE,    ES_EVENT_TYPE_NOTIFY_CREATE,   ES_EVENT_TYPE_NOTIFY_RENAME,
        ES_EVENT_TYPE_NOTIFY_UNLINK,   ES_EVENT_TYPE_NOTIFY_CLONE,    ES_EVENT_TYPE_NOTIFY_COPYFILE,
        ES_EVENT_TYPE_NOTIFY_LINK,     ES_EVENT_TYPE_NOTIFY_TRUNCATE, ES_EVENT_TYPE_NOTIFY_SETMODE,
        ES_EVENT_TYPE_NOTIFY_SETOWNER,
    };
    size_t count;
    const watch_t *watched = watch_list(&count);
    es_new_client_result_t result = es_new_client(client, ^(es_client_t *from, const es_message_t *message) {
        (void)from;
        file_event(message);
    });
    bool ok;

    if (result != ES_NEW_CLIENT_RESULT_SUCCESS) {
        return result;
    }
    /* Unmuted before it is inverted, or macOS's own list of muted paths would
     * be selected.  Inverted before it subscribes, so that nothing else is
     * ever sent. */
    ok = es_unmute_all_target_paths(*client) == ES_RETURN_SUCCESS &&
         es_invert_muting(*client, ES_MUTE_INVERSION_TYPE_TARGET_PATH) == ES_RETURN_SUCCESS;
    for (size_t i = 0; ok && i < count; i++) {
        char inside[PATH_MAX];

        ok = es_mute_path(*client, watched[i].path, ES_MUTE_PATH_TYPE_TARGET_LITERAL) == ES_RETURN_SUCCESS;
        if (ok && watched[i].kind != watch_file) {
            snprintf(inside, sizeof inside, "%s/", watched[i].path);
            ok = es_mute_path(*client, inside, ES_MUTE_PATH_TYPE_TARGET_PREFIX) == ES_RETURN_SUCCESS;
        }
    }
    if (ok && es_subscribe(*client, wanted, sizeof wanted / sizeof wanted[0]) == ES_RETURN_SUCCESS) {
        return result;
    }
    es_delete_client(*client);
    *client = NULL;
    return ES_NEW_CLIENT_RESULT_ERR_INTERNAL;
}

/*
 * start_system — start the client that hears of the rest.
 *
 * Inputs:
 *   client — receives it
 *
 * Output: start_files'.
 */
static es_new_client_result_t
start_system(es_client_t **client)
{
    es_event_type_t wanted[9] = {
        ES_EVENT_TYPE_NOTIFY_EXEC,        ES_EVENT_TYPE_NOTIFY_REMOTE_THREAD_CREATE,
        ES_EVENT_TYPE_NOTIFY_TRACE,       ES_EVENT_TYPE_NOTIFY_BTM_LAUNCH_ITEM_ADD,
        ES_EVENT_TYPE_NOTIFY_PROFILE_ADD, ES_EVENT_TYPE_NOTIFY_KEXTLOAD,
        ES_EVENT_TYPE_NOTIFY_XP_MALWARE_DETECTED,
    };
    uint32_t count = 7;
    es_new_client_result_t result = es_new_client(client, ^(es_client_t *from, const es_message_t *message) {
        (void)from;
        system_event(message);
    });

    if (result != ES_NEW_CLIENT_RESULT_SUCCESS) {
        return result;
    }
    if (__builtin_available(macOS 15.0, *)) {
        wanted[count++] = ES_EVENT_TYPE_NOTIFY_GATEKEEPER_USER_OVERRIDE;
    }
    if (__builtin_available(macOS 15.4, *)) {
        wanted[count++] = ES_EVENT_TYPE_NOTIFY_TCC_MODIFY;
    }
    if (es_subscribe(*client, wanted, count) == ES_RETURN_SUCCESS) {
        return result;
    }
    es_delete_client(*client);
    *client = NULL;
    return ES_NEW_CLIENT_RESULT_ERR_INTERNAL;
}

/*
 * watch_events_start — see watch_events.h.
 */
const char *
watch_events_start(void (^heard)(const char *kind, const char *program, const char *detail))
{
    static es_client_t *files, *others;
    es_new_client_result_t result = ES_NEW_CLIENT_RESULT_SUCCESS;

    if (sink == NULL) {
        sink = Block_copy(heard);
    }
    if (files == NULL) {
        result = start_files(&files);
    }
    if (result == ES_NEW_CLIENT_RESULT_SUCCESS && others == NULL) {
        result = start_system(&others);
    }
    switch (result) {
    case ES_NEW_CLIENT_RESULT_SUCCESS:
        return WATCH_ON;
    case ES_NEW_CLIENT_RESULT_ERR_NOT_PERMITTED:
        return WATCH_NOT_PERMITTED;
    case ES_NEW_CLIENT_RESULT_ERR_NOT_ENTITLED:
        return WATCH_NOT_ENTITLED;
    default:
        return WATCH_FAILED;
    }
}
