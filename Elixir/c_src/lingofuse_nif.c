/* ============================================================================
 * lingofuse_nif.c - Erlang/Elixir NIF bridge for the LingoFuse C ABI.
 *
 * Design
 * ------
 * LingoFuse calls its registered Call / Notify handlers on its own worker
 * threads. A NIF must never touch BEAM terms from such a thread without an
 * environment, and it must never block a normal scheduler. Therefore:
 *
 *   - every inbound request is converted to a plain binary ("payload") and
 *     handed to a BEAM process with enif_send/3,
 *   - a synchronous Call additionally registers a 64 bit ticket and blocks
 *     the LingoFuse worker thread until the BEAM side answers with
 *     reply/2, which copies the response bytes into the pending ticket,
 *   - the ticket payload is then written into the framework-owned output
 *     handle, exactly once, still on the LingoFuse worker thread.
 *
 * Consequences that the Elixir layer relies on:
 *
 *   - Handlers must run in a process that is NOT blocked inside a NIF call;
 *     the Elixir side uses a dedicated dispatcher for this reason.
 *   - A handler that never answers costs a LingoFuse worker thread until the
 *     sync timeout expires (default 30 s, tunable via set_sync_timeout/1).
 *   - After shutdown/0 all tickets are cancelled so blocked callers return
 *     immediately instead of waiting for the timeout.
 *
 * Handle ownership
 * ----------------
 * Data and App handles are wrapped in NIF resources. The destructor frees
 * the native handle with LF_FreeData / LF_FreeApp when the BEAM term becomes
 * garbage, and explicit free/1 closes the native handle immediately while
 * keeping the resource alive (double free is a no-op).
 *
 * All blocking NIFs (call, prepare_done, local_call, ...) are registered as
 * ERL_NIF_DIRTY_JOB_IO_BOUND so they can never starve a normal scheduler.
 *
 * Set LINGOFUSE_NIF_DEBUG=1 to trace dispatch decisions on stderr.
 * ========================================================================= */

#define _CRT_SECURE_NO_WARNINGS

#include <erl_nif.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#if defined(_WIN32)
#  include <windows.h>
#  define LF_SLEEP_MS(ms) Sleep((DWORD)(ms))
#else
#  include <errno.h>
#  include <time.h>
static void lf_sleep_ms(unsigned int ms)
{
    struct timespec ts;
    ts.tv_sec  = (time_t)(ms / 1000U);
    ts.tv_nsec = (long)(ms % 1000U) * 1000000L;
    while (nanosleep(&ts, &ts) == -1 && errno == EINTR) {
    }
}
#  define LF_SLEEP_MS(ms) lf_sleep_ms((unsigned int)(ms))
#endif

#include "lf_loader.h"
#include "lf_bindings.h"

#define LF_SYNC_DEFAULT_TIMEOUT_MS 30000
#define LF_SYNC_POLL_MS            2
#define LF_ASYNC_OP_IDLE_MS        (10 * 60 * 1000)
#define LF_MAX_TEXT                1024

static int g_debug = 0;

static void debug_log(const char* fmt, const char* arg)
{
    if (!g_debug) {
        return;
    }
    fprintf(stderr, "[lf_nif] ");
    fprintf(stderr, fmt, arg != NULL ? arg : "");
    fprintf(stderr, "\n");
    fflush(stderr);
}

/* Returns the export table, loading the library on first use.
 * Every entry point funnels through this so that a caller can never reach
 * the binding with an unresolved table (the fast path is a single branch). */
static const LF_Bindings* bindings(void)
{
    if (lf_loader_ensure_loaded() != LF_LOAD_OK) {
        return NULL;
    }
    return lf_loader_get();
}

/* ---- Atoms --------------------------------------------------------------- */
static ERL_NIF_TERM A_OK;
static ERL_NIF_TERM A_ERROR;
static ERL_NIF_TERM A_TRUE;
static ERL_NIF_TERM A_FALSE;
static ERL_NIF_TERM A_UNDEFINED;
static ERL_NIF_TERM A_ENOMEM;
static ERL_NIF_TERM A_REGISTRATION_FAILED;
static ERL_NIF_TERM A_CREATE_FAILED;
static ERL_NIF_TERM A_UNKNOWN_REF;
static ERL_NIF_TERM A_NO_RESULT;
static ERL_NIF_TERM A_SHORT_READ;
static ERL_NIF_TERM A_LF_CALL;
static ERL_NIF_TERM A_LF_P2P_CALL;
static ERL_NIF_TERM A_LF_NOTIFY;
static ERL_NIF_TERM A_LF_P2P_NOTIFY;
static ERL_NIF_TERM A_LF_ASYNC_RESULT;
static ERL_NIF_TERM A_LF_CONNECT;
static ERL_NIF_TERM A_LF_DISCONNECT;
static ERL_NIF_TERM A_UID;
static ERL_NIF_TERM A_P2P_NAME;

/* ---- Resource types ------------------------------------------------------ */
/*
 * Every resource carries the generation it was created in.
 *
 * LF_ExitMainThread flushes the native handle pool - including permanent
 * handles - and LF_Shutdown invalidates whatever is left. The resources
 * themselves stay alive until the BEAM garbage collects them, so without a
 * stamp their destructors would call LF_FreeData / LF_FreeApp on pointers
 * the framework already released (a double free), and a stale handle used
 * after a restart would touch freed memory.
 *
 * Bumping the generation on exit/shutdown turns every existing resource into
 * a stale one: get_data/get_app reject it, and the destructor skips the
 * native free. Handles created after the restart are stamped with the new
 * generation and work normally.
 */
typedef struct DataHandleRes {
    TDataHnd handle;      /* NULL once explicitly freed */
    uint32_t gen;         /* generation this resource belongs to */
} DataHandleRes;

typedef struct AppHandleRes {
    TAppHnd handle;       /* NULL once explicitly freed */
    uint32_t gen;         /* generation this resource belongs to */
} AppHandleRes;

static ErlNifResourceType* g_data_res_type = NULL;
static ErlNifResourceType* g_app_res_type  = NULL;
static ErlNifMutex*        g_handle_mutex  = NULL;
static volatile uint32_t   g_handle_gen    = 1;

/* Invalidates every handle handed out so far. Called before the native pool
 * is flushed so that no new access can start on a doomed handle. */
static void handle_gen_bump(void)
{
    if (g_handle_mutex != NULL) {
        enif_mutex_lock(g_handle_mutex);
        g_handle_gen = g_handle_gen + 1;
        enif_mutex_unlock(g_handle_mutex);
    } else {
        g_handle_gen = g_handle_gen + 1;
    }
}

static int handle_gen_current(uint32_t gen)
{
    return gen == g_handle_gen;
}

static void data_res_dtor(ErlNifEnv* env, void* obj)
{
    DataHandleRes* r = (DataHandleRes*)obj;
    (void)env;
    if (r->handle != NULL) {
        /* A stale resource points into a pool the framework already flushed;
         * freeing it here would corrupt the pool. */
        if (handle_gen_current(r->gen)) {
            const LF_Bindings* b = bindings();
            if (b != NULL && b->LF_FreeData != NULL) {
                b->LF_FreeData(r->handle);
            }
        }
        r->handle = NULL;
    }
}

static void app_res_dtor(ErlNifEnv* env, void* obj)
{
    AppHandleRes* r = (AppHandleRes*)obj;
    (void)env;
    if (r->handle != NULL) {
        if (handle_gen_current(r->gen)) {
            const LF_Bindings* b = bindings();
            if (b != NULL && b->LF_FreeApp != NULL) {
                b->LF_FreeApp(r->handle);
            }
        }
        r->handle = NULL;
    }
}

/* ---- Pending synchronous calls ------------------------------------------- */
typedef struct PendingSync {
    uint64_t            ref;
    int                 has_result;
    int                 cancelled;
    void*               data;
    int64_t             size;
    struct PendingSync* next;
} PendingSync;

static PendingSync* g_pending       = NULL;
static ErlNifMutex* g_pending_mutex = NULL;
static uint64_t     g_next_ref      = 1;
static ErlNifTime   g_sync_timeout  = LF_SYNC_DEFAULT_TIMEOUT_MS;

static uint64_t pending_add(PendingSync* p)
{
    enif_mutex_lock(g_pending_mutex);
    p->ref        = g_next_ref++;
    p->has_result = 0;
    p->cancelled  = 0;
    p->data       = NULL;
    p->size       = 0;
    p->next       = g_pending;
    g_pending     = p;
    enif_mutex_unlock(g_pending_mutex);
    return p->ref;
}

static void pending_remove(PendingSync* p)
{
    PendingSync** pp;
    if (p == NULL) {
        return;
    }
    enif_mutex_lock(g_pending_mutex);
    pp = &g_pending;
    while (*pp != NULL) {
        if (*pp == p) {
            *pp = p->next;
            p->next = NULL;
            break;
        }
        pp = &(*pp)->next;
    }
    enif_mutex_unlock(g_pending_mutex);
}

/* Blocks the LingoFuse worker thread until reply/2 arrives or the deadline
 * expires. Polling (2 ms) is used because enif_cond has no timed wait. */
static int pending_wait(PendingSync* p)
{
    ErlNifTime deadline = enif_monotonic_time(ERL_NIF_MSEC) + g_sync_timeout;

    for (;;) {
        int done;
        int cancelled;

        enif_mutex_lock(g_pending_mutex);
        done      = p->has_result;
        cancelled = p->cancelled;
        enif_mutex_unlock(g_pending_mutex);

        if (done) {
            return 1;
        }
        if (cancelled) {
            return 0;
        }
        if (enif_monotonic_time(ERL_NIF_MSEC) >= deadline) {
            return 0;
        }
        LF_SLEEP_MS(LF_SYNC_POLL_MS);
    }
}

static int pending_deliver(uint64_t ref, const void* data, int64_t size)
{
    int found = 0;

    enif_mutex_lock(g_pending_mutex);
    {
        PendingSync* p = g_pending;
        for (; p != NULL; p = p->next) {
            if (p->ref == ref && !p->has_result && !p->cancelled) {
                if (size > 0 && data != NULL) {
                    p->data = malloc((size_t)size);
                    if (p->data != NULL) {
                        memcpy(p->data, data, (size_t)size);
                        p->size = size;
                    } else {
                        p->size = 0;
                    }
                }
                p->has_result = 1;
                found = 1;
                break;
            }
        }
    }
    enif_mutex_unlock(g_pending_mutex);
    return found;
}

static void pending_cancel_all(void)
{
    enif_mutex_lock(g_pending_mutex);
    {
        PendingSync* p = g_pending;
        for (; p != NULL; p = p->next) {
            p->cancelled = 1;
        }
    }
    enif_mutex_unlock(g_pending_mutex);
}

/* ---- Registered callbacks ------------------------------------------------ */
typedef struct CallbackEntry {
    char*                 name;
    ErlNifPid             pid;
    int                   is_notify;
    int                   is_sync;
    int                   is_p2p;
    int                   with_identity;
    volatile int          dead;
    struct CallbackEntry* next;
} CallbackEntry;

static CallbackEntry* g_callbacks       = NULL;
static ErlNifMutex*   g_callbacks_mutex = NULL;

static CallbackEntry* callback_new(const char* name,
                                   const ErlNifPid* pid,
                                   int is_notify,
                                   int is_sync,
                                   int is_p2p,
                                   int with_identity)
{
    CallbackEntry* e;
    size_t len;

    e = (CallbackEntry*)calloc(1, sizeof(CallbackEntry));
    if (e == NULL) {
        return NULL;
    }
    len = strlen(name);
    e->name = (char*)malloc(len + 1);
    if (e->name == NULL) {
        free(e);
        return NULL;
    }
    memcpy(e->name, name, len + 1);
    e->pid           = *pid;
    e->is_notify     = is_notify;
    e->is_sync       = is_sync;
    e->is_p2p        = is_p2p;
    e->with_identity = with_identity;
    e->dead          = 0;

    enif_mutex_lock(g_callbacks_mutex);
    e->next     = g_callbacks;
    g_callbacks = e;
    enif_mutex_unlock(g_callbacks_mutex);
    return e;
}

static void callback_drop(CallbackEntry* e)
{
    /* The entry is kept in the registry (the framework may still hold the
     * trigger pointer) but is marked dead so late events are ignored. */
    if (e != NULL) {
        e->dead = 1;
    }
}

static void callback_kill_by_name(const char* name, int is_p2p)
{
    CallbackEntry* e;
    enif_mutex_lock(g_callbacks_mutex);
    for (e = g_callbacks; e != NULL; e = e->next) {
        if (e->name != NULL && e->is_p2p == is_p2p &&
            strcmp(e->name, name) == 0) {
            e->dead = 1;
        }
    }
    enif_mutex_unlock(g_callbacks_mutex);
}

static void callback_kill_all(void)
{
    CallbackEntry* e;
    if (g_callbacks_mutex == NULL) {
        return;
    }
    enif_mutex_lock(g_callbacks_mutex);
    for (e = g_callbacks; e != NULL; e = e->next) {
        e->dead = 1;
    }
    enif_mutex_unlock(g_callbacks_mutex);
}

static void callback_free_all(void)
{
    CallbackEntry* e;
    if (g_callbacks_mutex == NULL) {
        return;
    }
    enif_mutex_lock(g_callbacks_mutex);
    e = g_callbacks;
    g_callbacks = NULL;
    enif_mutex_unlock(g_callbacks_mutex);

    while (e != NULL) {
        CallbackEntry* next = e->next;
        free(e->name);
        free(e);
        e = next;
    }
}

/* ---- Async operations ---------------------------------------------------- */
typedef struct AsyncOp {
    uint64_t        ref;
    ErlNifPid       pid;
    ErlNifTime      born;
    struct AsyncOp* next;
} AsyncOp;

static AsyncOp*     g_async       = NULL;
static ErlNifMutex* g_async_mutex = NULL;
static uint64_t     g_next_async  = 1;

static uint64_t async_add(const ErlNifPid* pid, AsyncOp** out)
{
    AsyncOp* op = (AsyncOp*)calloc(1, sizeof(AsyncOp));
    if (op == NULL) {
        return 0;
    }
    op->pid  = *pid;
    op->born = enif_monotonic_time(ERL_NIF_MSEC);

    enif_mutex_lock(g_async_mutex);
    op->ref  = g_next_async++;
    op->next = g_async;
    g_async  = op;
    enif_mutex_unlock(g_async_mutex);

    *out = op;
    return op->ref;
}

static AsyncOp* async_take(uint64_t ref)
{
    AsyncOp* found = NULL;
    AsyncOp** pp;

    enif_mutex_lock(g_async_mutex);
    pp = &g_async;
    while (*pp != NULL) {
        if ((*pp)->ref == ref) {
            found = *pp;
            *pp   = found->next;
            found->next = NULL;
            break;
        }
        pp = &(*pp)->next;
    }
    enif_mutex_unlock(g_async_mutex);
    return found;
}

/* Drops entries whose result callback never fired (framework timeout). */
static void async_purge_stale(void)
{
    ErlNifTime now = enif_monotonic_time(ERL_NIF_MSEC);
    AsyncOp* dead = NULL;

    enif_mutex_lock(g_async_mutex);
    {
        AsyncOp** pp = &g_async;
        while (*pp != NULL) {
            AsyncOp* cur = *pp;
            if (now - cur->born > (ErlNifTime)LF_ASYNC_OP_IDLE_MS) {
                *pp = cur->next;
                cur->next = dead;
                dead = cur;
            } else {
                pp = &cur->next;
            }
        }
    }
    enif_mutex_unlock(g_async_mutex);

    while (dead != NULL) {
        AsyncOp* next = dead->next;
        free(dead);
        dead = next;
    }
}

/* ---- Small helpers ------------------------------------------------------- */
static ERL_NIF_TERM mk_error(ErlNifEnv* env, ERL_NIF_TERM reason)
{
    return enif_make_tuple2(env, A_ERROR, reason);
}

static ERL_NIF_TERM mk_bin(ErlNifEnv* env, const void* data, size_t size)
{
    ErlNifBinary bin;
    if (!enif_alloc_binary(size, &bin)) {
        return A_ENOMEM;
    }
    if (size > 0 && data != NULL) {
        memcpy(bin.data, data, size);
    }
    return enif_make_binary(env, &bin);
}

static ERL_NIF_TERM mk_cstr(ErlNifEnv* env, const char* s)
{
    return mk_bin(env, s, s != NULL ? strlen(s) : 0);
}

/* Duplicates a binary into a NUL terminated C string (caller frees). */
static char* dup_cstr(ErlNifEnv* env, ERL_NIF_TERM term)
{
    ErlNifBinary bin;
    char* buf;

    if (!enif_inspect_binary(env, term, &bin)) {
        return NULL;
    }
    buf = (char*)malloc(bin.size + 1);
    if (buf == NULL) {
        return NULL;
    }
    if (bin.size > 0) {
        memcpy(buf, bin.data, bin.size);
    }
    buf[bin.size] = '\0';
    return buf;
}

static DataHandleRes* get_data(ErlNifEnv* env, ERL_NIF_TERM term)
{
    DataHandleRes* r = NULL;
    if (!enif_get_resource(env, term, g_data_res_type, (void**)&r)) {
        return NULL;
    }
    if (r == NULL || r->handle == NULL) {
        return NULL;
    }
    /* Reject handles that belong to a flushed pool (see handle_gen_bump). */
    if (!handle_gen_current(r->gen)) {
        return NULL;
    }
    return r;
}

static AppHandleRes* get_app(ErlNifEnv* env, ERL_NIF_TERM term)
{
    AppHandleRes* r = NULL;
    if (!enif_get_resource(env, term, g_app_res_type, (void**)&r)) {
        return NULL;
    }
    if (r == NULL || r->handle == NULL) {
        return NULL;
    }
    if (!handle_gen_current(r->gen)) {
        return NULL;
    }
    return r;
}

static int get_uid(ErlNifEnv* env, ERL_NIF_TERM term, TP2P_UID* out)
{
    ErlNifBinary bin;
    if (!enif_inspect_binary(env, term, &bin)) {
        return 0;
    }
    if (bin.size != 32) {
        return 0;
    }
    memcpy(out->bytes, bin.data, 32);
    return 1;
}

static int get_bool(ErlNifEnv* env, ERL_NIF_TERM term, int* out)
{
    int v;
    if (enif_is_identical(term, A_TRUE)) {
        *out = 1;
        return 1;
    }
    if (enif_is_identical(term, A_FALSE)) {
        *out = 0;
        return 1;
    }
    if (enif_get_int(env, term, &v)) {
        *out = (v != 0);
        return 1;
    }
    return 0;
}

/* Reads the whole payload of a data handle without disturbing its position. */
static ERL_NIF_TERM read_payload(ErlNifEnv* env, TDataHnd hnd)
{
    const LF_Bindings* b = bindings();
    int64_t size;
    int64_t saved;
    int64_t got;
    ErlNifBinary bin;

    if (b == NULL || hnd == NULL) {
        return mk_bin(env, NULL, 0);
    }

    size = b->LF_GetSize(hnd);
    if (size <= 0) {
        return mk_bin(env, NULL, 0);
    }

    saved = b->LF_GetPos(hnd);
    b->LF_SetPos(hnd, 0);

    if (!enif_alloc_binary((size_t)size, &bin)) {
        b->LF_SetPos(hnd, saved);
        return A_ENOMEM;
    }

    got = b->LF_ReadBuffer(hnd, bin.data, size);
    b->LF_SetPos(hnd, saved);

    if (got != size) {
        enif_release_binary(&bin);
        return mk_bin(env, NULL, 0);
    }
    return enif_make_binary(env, &bin);
}

/* Overwrites a framework owned output handle with the response bytes. */
static int write_response(TDataHnd output, const void* data, int64_t size)
{
    const LF_Bindings* b = bindings();
    int64_t written;

    if (b == NULL || output == NULL) {
        return 0;
    }
    b->LF_SetPos(output, 0);
    b->LF_SetSize(output, 0);
    if (size <= 0) {
        return 1;
    }
    written = b->LF_WriteBuffer(output, data, size);
    return (written == size) ? 1 : 0;
}

/* ---- Callback dispatch --------------------------------------------------- */
static ERL_NIF_TERM make_identity_map(ErlNifEnv* env, TDataHnd input)
{
    const LF_Bindings* b = bindings();
    ERL_NIF_TERM keys[2];
    ERL_NIF_TERM values[2];
    ERL_NIF_TERM map;

    keys[0] = A_UID;
    keys[1] = A_P2P_NAME;

    values[0] = mk_bin(env, NULL, 32);
    {
        const TP2P_UID* uid = (b != NULL) ? b->LF_Get_P2P_UID(input) : NULL;
        if (uid != NULL) {
            values[0] = mk_bin(env, uid->bytes, 32);
        }
    }
    {
        const char* name = (b != NULL) ? b->LF_Get_P2P_Name(input) : NULL;
        values[1] = mk_cstr(env, name);
    }

    if (!enif_make_map_from_arrays(env, keys, values, 2, &map)) {
        return A_ENOMEM;
    }
    return map;
}

/* Thread local storage for the response produced by a synchronous handler.
 * The LingoFuse worker thread enters dispatch(), waits, then picks the bytes
 * up here and writes them into the output handle it received. */
#if defined(_MSC_VER)
#  define LF_TLS __declspec(thread)
#elif defined(__GNUC__) || defined(__clang__)
#  define LF_TLS __thread
#else
#  define LF_TLS _Thread_local
#endif

typedef struct SyncStash {
    void*   data;
    int64_t size;
} SyncStash;

static LF_TLS SyncStash g_stash = { NULL, 0 };

static void dispatch(CallbackEntry* e, TDataHnd input, int is_call)
{
    ErlNifEnv* msg_env;
    ERL_NIF_TERM payload;
    ERL_NIF_TERM api;
    ERL_NIF_TERM msg;
    ERL_NIF_TERM call_tag;
    ERL_NIF_TERM notify_tag;
    int use_id;

    if (e == NULL || e->dead) {
        return;
    }

    msg_env = enif_alloc_env();
    if (msg_env == NULL) {
        return;
    }

    payload    = read_payload(msg_env, input);
    api        = mk_cstr(msg_env, e->name);
    use_id     = e->with_identity;
    /* The tag carries the namespace so a single dispatcher can serve both
     * the app-bound and the process wide P2P registries. */
    call_tag   = e->is_p2p ? A_LF_P2P_CALL : A_LF_CALL;
    notify_tag = e->is_p2p ? A_LF_P2P_NOTIFY : A_LF_NOTIFY;

    if (is_call) {
        if (e->is_sync) {
            PendingSync pending;
            uint64_t ref;

            memset(&pending, 0, sizeof(pending));
            ref = pending_add(&pending);

            if (use_id) {
                /* identity map is appended as the 5th element */
                msg = enif_make_tuple5(msg_env, call_tag,
                                       enif_make_uint64(msg_env, ref),
                                       api, payload,
                                       make_identity_map(msg_env, input));
            } else {
                msg = enif_make_tuple4(msg_env, call_tag,
                                       enif_make_uint64(msg_env, ref),
                                       api, payload);
            }

            if (!enif_send(NULL, &e->pid, msg_env, msg)) {
                pending_remove(&pending);
                enif_free_env(msg_env);
                debug_log("sync dispatch failed for %s", e->name);
                return;
            }

            if (pending_wait(&pending) && pending.data != NULL) {
                g_stash.data = pending.data;
                g_stash.size = pending.size;
                pending.data = NULL;
            } else if (pending.data != NULL) {
                free(pending.data);
                pending.data = NULL;
            }
            pending_remove(&pending);
            enif_free_env(msg_env);
            return;
        }

        if (use_id) {
            /* ref 0 marks a fire-and-forget Call: nothing is awaited */
            msg = enif_make_tuple5(msg_env, call_tag, enif_make_uint64(msg_env, 0),
                                   api, payload, make_identity_map(msg_env, input));
        } else {
            msg = enif_make_tuple4(msg_env, call_tag, enif_make_uint64(msg_env, 0),
                                   api, payload);
        }
        (void)enif_send(NULL, &e->pid, msg_env, msg);
        enif_free_env(msg_env);
        return;
    }

    if (use_id) {
        msg = enif_make_tuple4(msg_env, notify_tag, api, payload,
                               make_identity_map(msg_env, input));
    } else {
        msg = enif_make_tuple3(msg_env, notify_tag, api, payload);
    }
    (void)enif_send(NULL, &e->pid, msg_env, msg);
    enif_free_env(msg_env);
}

static void LF_CDECL on_call(void* trigger, TDataHnd input, TDataHnd output)
{
    CallbackEntry* e = (CallbackEntry*)trigger;
    SyncStash stash;

    dispatch(e, input, 1);

    if (e != NULL && e->is_sync) {
        stash = g_stash;
        g_stash.data = NULL;
        g_stash.size = 0;
        if (stash.data != NULL) {
            if (stash.size > 0) {
                (void)write_response(output, stash.data, stash.size);
            }
            free(stash.data);
        }
    }
}

static void LF_CDECL on_notify(void* trigger, TDataHnd input)
{
    dispatch((CallbackEntry*)trigger, input, 0);
}

static void LF_CDECL on_async_result(void* data, TDataHnd result)
{
    uint64_t ref = (uint64_t)(uintptr_t)data;
    AsyncOp* op = async_take(ref);
    ErlNifEnv* msg_env;
    ERL_NIF_TERM inner;
    ERL_NIF_TERM msg;

    if (op == NULL) {
        return;
    }
    msg_env = enif_alloc_env();
    if (msg_env == NULL) {
        free(op);
        return;
    }

    if (result != NULL) {
        ERL_NIF_TERM payload = read_payload(msg_env, result);
        inner = enif_make_tuple2(msg_env, A_OK, payload);
    } else {
        inner = enif_make_tuple2(msg_env, A_ERROR, A_NO_RESULT);
    }

    msg = enif_make_tuple3(msg_env, A_LF_ASYNC_RESULT,
                           enif_make_uint64(msg_env, ref), inner);
    (void)enif_send(NULL, &op->pid, msg_env, msg);
    enif_free_env(msg_env);
    free(op);
}

static ErlNifPid g_connect_pid;
static ErlNifPid g_disconnect_pid;
static int       g_connect_set    = 0;
static int       g_disconnect_set = 0;

static void send_network_event(ErlNifPid* pid, ERL_NIF_TERM tag, const char* addr)
{
    ErlNifEnv* msg_env = enif_alloc_env();
    ERL_NIF_TERM msg;

    if (msg_env == NULL) {
        return;
    }
    msg = enif_make_tuple2(msg_env, tag, mk_cstr(msg_env, addr));
    (void)enif_send(NULL, pid, msg_env, msg);
    enif_free_env(msg_env);
}

static void LF_CDECL on_connect(const char* addr)
{
    if (g_connect_set) {
        send_network_event(&g_connect_pid, A_LF_CONNECT, addr);
    }
}

static void LF_CDECL on_disconnect(const char* addr)
{
    if (g_disconnect_set) {
        send_network_event(&g_disconnect_pid, A_LF_DISCONNECT, addr);
    }
}

/* ==========================================================================
 * NIF entry points
 * ======================================================================== */

static ERL_NIF_TERM nif_info(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    ERL_NIF_TERM keys[4];
    ERL_NIF_TERM vals[4];
    ERL_NIF_TERM map;
    const LF_Bindings* b;
    LF_LoadStatus st;
    (void)argc; (void)argv;

    st = lf_loader_ensure_loaded();
    b  = bindings();

    keys[0] = enif_make_atom(env, "status");
    keys[1] = enif_make_atom(env, "platform");
    keys[2] = enif_make_atom(env, "expected_file");
    keys[3] = enif_make_atom(env, "loaded_path");

    vals[0] = enif_make_atom(env, st == LF_LOAD_OK ? "ok" : "error");
    vals[1] = mk_cstr(env, lf_loader_platform());
    vals[2] = mk_cstr(env, lf_loader_expected_file_name());
    vals[3] = mk_cstr(env, lf_loader_loaded_path());

    if (!enif_make_map_from_arrays(env, keys, vals, 4, &map)) {
        return A_ENOMEM;
    }
    if (b == NULL) {
        return enif_make_tuple2(env, A_ERROR, map);
    }
    return enif_make_tuple2(env, A_OK, map);
}

static ERL_NIF_TERM nif_last_error(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc; (void)argv;
    return mk_cstr(env, lf_loader_last_error());
}

static ERL_NIF_TERM nif_create_data(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    const LF_Bindings* b = bindings();
    char* name;
    TDataHnd hnd;
    DataHandleRes* r;
    ERL_NIF_TERM term;

    if (b == NULL || argc != 1) {
        return enif_make_badarg(env);
    }
    name = dup_cstr(env, argv[0]);
    if (name == NULL) {
        return enif_make_badarg(env);
    }
    hnd = b->LF_CreateData(name);
    free(name);
    if (hnd == NULL) {
        return mk_error(env, A_CREATE_FAILED);
    }

    r = (DataHandleRes*)enif_alloc_resource(g_data_res_type, sizeof(DataHandleRes));
    if (r == NULL) {
        b->LF_FreeData(hnd);
        return A_ENOMEM;
    }
    r->handle = hnd;
    r->gen = g_handle_gen;
    term = enif_make_resource(env, r);
    enif_release_resource(r);
    return term;
}

static ERL_NIF_TERM nif_create_data_permanent(ErlNifEnv* env, int argc,
                                              const ERL_NIF_TERM argv[])
{
    const LF_Bindings* b = bindings();
    char* name;
    TDataHnd hnd;
    DataHandleRes* r;
    ERL_NIF_TERM term;

    if (b == NULL || argc != 1) {
        return enif_make_badarg(env);
    }
    name = dup_cstr(env, argv[0]);
    if (name == NULL) {
        return enif_make_badarg(env);
    }
    hnd = b->LF_CreateData_Permanent(name);
    free(name);
    if (hnd == NULL) {
        return mk_error(env, A_CREATE_FAILED);
    }

    r = (DataHandleRes*)enif_alloc_resource(g_data_res_type, sizeof(DataHandleRes));
    if (r == NULL) {
        b->LF_FreeData(hnd);
        return A_ENOMEM;
    }
    r->handle = hnd;
    r->gen = g_handle_gen;
    term = enif_make_resource(env, r);
    enif_release_resource(r);
    return term;
}

static ERL_NIF_TERM nif_free_data(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    const LF_Bindings* b = bindings();
    DataHandleRes* r;

    if (b == NULL || argc != 1) {
        return enif_make_badarg(env);
    }
    if (!enif_get_resource(env, argv[0], g_data_res_type, (void**)&r)) {
        return enif_make_badarg(env);
    }
    if (r->handle != NULL) {
        /* A stale resource (previous generation) was already released by the
         * framework; touching it would be a double free. */
        if (handle_gen_current(r->gen)) {
            b->LF_FreeData(r->handle);
        }
        r->handle = NULL;
    }
    return A_OK;
}

static ERL_NIF_TERM nif_get_size(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    const LF_Bindings* b = bindings();
    DataHandleRes* r;
    (void)argc;

    if (b == NULL || (r = get_data(env, argv[0])) == NULL) {
        return enif_make_badarg(env);
    }
    return enif_make_int64(env, b->LF_GetSize(r->handle));
}

static ERL_NIF_TERM nif_set_size(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    const LF_Bindings* b = bindings();
    DataHandleRes* r;
    ErlNifSInt64 size;
    (void)argc;

    if (b == NULL || (r = get_data(env, argv[0])) == NULL ||
        !enif_get_int64(env, argv[1], &size)) {
        return enif_make_badarg(env);
    }
    b->LF_SetSize(r->handle, (int64_t)size);
    return A_OK;
}

static ERL_NIF_TERM nif_get_pos(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    const LF_Bindings* b = bindings();
    DataHandleRes* r;
    (void)argc;

    if (b == NULL || (r = get_data(env, argv[0])) == NULL) {
        return enif_make_badarg(env);
    }
    return enif_make_int64(env, b->LF_GetPos(r->handle));
}

static ERL_NIF_TERM nif_set_pos(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    const LF_Bindings* b = bindings();
    DataHandleRes* r;
    ErlNifSInt64 pos;
    (void)argc;

    if (b == NULL || (r = get_data(env, argv[0])) == NULL ||
        !enif_get_int64(env, argv[1], &pos)) {
        return enif_make_badarg(env);
    }
    b->LF_SetPos(r->handle, (int64_t)pos);
    return A_OK;
}

static ERL_NIF_TERM nif_write_buffer(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    const LF_Bindings* b = bindings();
    DataHandleRes* r;
    ErlNifBinary bin;
    int64_t written;
    (void)argc;

    if (b == NULL || (r = get_data(env, argv[0])) == NULL ||
        !enif_inspect_binary(env, argv[1], &bin)) {
        return enif_make_badarg(env);
    }
    written = b->LF_WriteBuffer(r->handle, bin.data, (int64_t)bin.size);
    return enif_make_int64(env, written);
}

static ERL_NIF_TERM nif_read_buffer(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    const LF_Bindings* b = bindings();
    DataHandleRes* r;
    int64_t count;
    int64_t got;
    ErlNifBinary bin;
    (void)argc;

    if (b == NULL || (r = get_data(env, argv[0])) == NULL ||
        !enif_get_int64(env, argv[1], &count)) {
        return enif_make_badarg(env);
    }
    if (count < 0) {
        return enif_make_badarg(env);
    }
    if (count == 0) {
        return enif_make_tuple2(env, A_OK, mk_bin(env, NULL, 0));
    }
    if (!enif_alloc_binary((size_t)count, &bin)) {
        return A_ENOMEM;
    }
    got = b->LF_ReadBuffer(r->handle, bin.data, count);
    if (got < 0) {
        enif_release_binary(&bin);
        return mk_error(env, A_SHORT_READ);
    }
    if (got != count) {
        /* Shrink the binary to the bytes actually read. */
        enif_realloc_binary(&bin, (size_t)got);
    }
    return enif_make_tuple2(env, A_OK, enif_make_binary(env, &bin));
}

static ERL_NIF_TERM nif_get_buffer(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    const LF_Bindings* b = bindings();
    DataHandleRes* r;
    void* ptr;
    (void)argc;

    if (b == NULL || (r = get_data(env, argv[0])) == NULL) {
        return enif_make_badarg(env);
    }
    ptr = b->LF_GetBuffer(r->handle);
    if (ptr == NULL) {
        return A_UNDEFINED;
    }
    return enif_make_uint64(env, (uint64_t)(uintptr_t)ptr);
}

static ERL_NIF_TERM nif_to_binary(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    const LF_Bindings* b = bindings();
    DataHandleRes* r;
    (void)argc;

    if (b == NULL || (r = get_data(env, argv[0])) == NULL) {
        return enif_make_badarg(env);
    }
    return read_payload(env, r->handle);
}

static ERL_NIF_TERM nif_from_binary(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    const LF_Bindings* b = bindings();
    DataHandleRes* r;
    ErlNifBinary bin;
    (void)argc;

    if (b == NULL || (r = get_data(env, argv[0])) == NULL ||
        !enif_inspect_binary(env, argv[1], &bin)) {
        return enif_make_badarg(env);
    }
    b->LF_SetPos(r->handle, 0);
    b->LF_SetSize(r->handle, 0);
    if (bin.size > 0 &&
        b->LF_WriteBuffer(r->handle, bin.data, (int64_t)bin.size) != (int64_t)bin.size) {
        return mk_error(env, A_CREATE_FAILED);
    }
    /* Writing advances the cursor to the end. A handle that was just filled
     * in is almost always about to be read (or sent), so rewind it: this is
     * what the Python binding does before reading a payload, and it keeps
     * "fill then read" working without an explicit set_pos/2 call. */
    b->LF_SetPos(r->handle, 0);
    return A_OK;
}

static ERL_NIF_TERM nif_get_p2p_uid(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    const LF_Bindings* b = bindings();
    DataHandleRes* r;
    const TP2P_UID* uid;
    (void)argc;

    if (b == NULL || (r = get_data(env, argv[0])) == NULL) {
        return enif_make_badarg(env);
    }
    uid = b->LF_Get_P2P_UID(r->handle);
    if (uid == NULL) {
        return enif_make_tuple2(env, A_OK, mk_bin(env, NULL, 32));
    }
    return enif_make_tuple2(env, A_OK, mk_bin(env, uid->bytes, 32));
}

static ERL_NIF_TERM nif_get_p2p_name(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    const LF_Bindings* b = bindings();
    DataHandleRes* r;
    const char* name;
    (void)argc;

    if (b == NULL || (r = get_data(env, argv[0])) == NULL) {
        return enif_make_badarg(env);
    }
    name = b->LF_Get_P2P_Name(r->handle);
    return enif_make_tuple2(env, A_OK, mk_cstr(env, name));
}

static ERL_NIF_TERM nif_create_app(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    const LF_Bindings* b = bindings();
    char* name;
    char* desc;
    TAppHnd hnd;
    AppHandleRes* r;
    ERL_NIF_TERM term;

    if (b == NULL || argc != 2) {
        return enif_make_badarg(env);
    }
    name = dup_cstr(env, argv[0]);
    desc = dup_cstr(env, argv[1]);
    if (name == NULL || desc == NULL) {
        free(name);
        free(desc);
        return enif_make_badarg(env);
    }
    hnd = b->LF_CreateApp(name, desc);
    free(name);
    free(desc);
    if (hnd == NULL) {
        return mk_error(env, A_CREATE_FAILED);
    }

    r = (AppHandleRes*)enif_alloc_resource(g_app_res_type, sizeof(AppHandleRes));
    if (r == NULL) {
        b->LF_FreeApp(hnd);
        return A_ENOMEM;
    }
    r->handle = hnd;
    r->gen = g_handle_gen;
    term = enif_make_resource(env, r);
    enif_release_resource(r);
    return term;
}

static ERL_NIF_TERM nif_free_app(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    const LF_Bindings* b = bindings();
    AppHandleRes* r;
    (void)argc;

    if (b == NULL) {
        return enif_make_badarg(env);
    }
    if (!enif_get_resource(env, argv[0], g_app_res_type, (void**)&r)) {
        return enif_make_badarg(env);
    }
    if (r->handle != NULL) {
        /* See nif_free_data: never release a pointer that belonged to a
         * flushed generation. */
        if (handle_gen_current(r->gen)) {
            b->LF_FreeApp(r->handle);
        }
        r->handle = NULL;
    }
    return A_OK;
}

static ERL_NIF_TERM nif_generate_app_name(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    const LF_Bindings* b = bindings();
    (void)argc; (void)argv;

    if (b == NULL) {
        return enif_make_badarg(env);
    }
    return mk_cstr(env, b->LF_Generate_AppName());
}

static ERL_NIF_TERM nif_app_name(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    const LF_Bindings* b = bindings();
    AppHandleRes* r;
    (void)argc;

    if (b == NULL || (r = get_app(env, argv[0])) == NULL) {
        return enif_make_badarg(env);
    }
    return mk_cstr(env, b->LF_Get_AppName(r->handle));
}

static ERL_NIF_TERM nif_bind_app(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    const LF_Bindings* b = bindings();
    AppHandleRes* r;
    (void)argc;

    if (b == NULL || (r = get_app(env, argv[0])) == NULL) {
        return enif_make_badarg(env);
    }
    return b->LF_BindApp(r->handle) ? A_TRUE : A_FALSE;
}

/* Generic registration helper.
 *   app_term : app resource or :undefined for the process wide P2P namespace
 *   name, desc : binaries
 *   pid_term : destination process
 *   sync/identity : booleans
 */
static ERL_NIF_TERM do_register(ErlNifEnv* env, int is_notify, int is_p2p,
                                ERL_NIF_TERM app_term, ERL_NIF_TERM name_term,
                                ERL_NIF_TERM desc_term, ERL_NIF_TERM pid_term,
                                ERL_NIF_TERM sync_term, ERL_NIF_TERM id_term)
{
    const LF_Bindings* b = bindings();
    char* name;
    char* desc;
    ErlNifPid pid;
    int is_sync = 1;
    int with_id = 0;
    CallbackEntry* e;
    int rc;
    TAppHnd app = NULL;

    if (b == NULL) {
        return enif_make_badarg(env);
    }
    if (!is_p2p) {
        AppHandleRes* ar = get_app(env, app_term);
        if (ar == NULL) {
            return enif_make_badarg(env);
        }
        app = ar->handle;
    }
    name = dup_cstr(env, name_term);
    desc = dup_cstr(env, desc_term);
    if (name == NULL || desc == NULL) {
        free(name);
        free(desc);
        return enif_make_badarg(env);
    }
    if (!enif_get_local_pid(env, pid_term, &pid)) {
        free(name);
        free(desc);
        return enif_make_badarg(env);
    }
    if (!is_notify) {
        if (!get_bool(env, sync_term, &is_sync)) {
            free(name);
            free(desc);
            return enif_make_badarg(env);
        }
    }
    if (!get_bool(env, id_term, &with_id)) {
        free(name);
        free(desc);
        return enif_make_badarg(env);
    }

    e = callback_new(name, &pid, is_notify, is_sync, is_p2p, with_id);
    if (e == NULL) {
        free(name);
        free(desc);
        return A_ENOMEM;
    }

    if (is_p2p) {
        rc = is_notify
             ? b->LF_Register_P2P_Notify(name, desc, e, on_notify)
             : b->LF_Register_P2P_Call(name, desc, e, on_call);
    } else {
        rc = is_notify
             ? b->LF_RegisterNotify(app, name, desc, e, on_notify)
             : b->LF_RegisterCall(app, name, desc, e, on_call);
    }

    debug_log(is_notify ? "registered notify %s" : "registered call %s", name);

    free(name);
    free(desc);

    if (!rc) {
        callback_drop(e);
        return mk_error(env, A_REGISTRATION_FAILED);
    }
    return A_OK;
}

static ERL_NIF_TERM nif_register_call(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    return do_register(env, 0, 0, argv[0], argv[1], argv[2], argv[3],
                       argv[4], argv[5]);
}

static ERL_NIF_TERM nif_register_notify(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    return do_register(env, 1, 0, argv[0], argv[1], argv[2], argv[3],
                       A_TRUE, argv[4]);
}

static ERL_NIF_TERM nif_register_p2p_call(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    return do_register(env, 0, 1, A_UNDEFINED, argv[0], argv[1], argv[2],
                       argv[3], argv[4]);
}

static ERL_NIF_TERM nif_register_p2p_notify(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    return do_register(env, 1, 1, A_UNDEFINED, argv[0], argv[1], argv[2],
                       A_TRUE, argv[3]);
}

static ERL_NIF_TERM nif_unregister(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    const LF_Bindings* b = bindings();
    AppHandleRes* ar;
    char* name;
    int rc;
    (void)argc;

    if (b == NULL || (ar = get_app(env, argv[0])) == NULL) {
        return enif_make_badarg(env);
    }
    name = dup_cstr(env, argv[1]);
    if (name == NULL) {
        return enif_make_badarg(env);
    }
    rc = b->LF_Unregister(ar->handle, name);
    callback_kill_by_name(name, 0);
    free(name);
    return rc ? A_TRUE : A_FALSE;
}

static ERL_NIF_TERM nif_unregister_p2p(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    const LF_Bindings* b = bindings();
    char* name;
    int rc;
    (void)argc;

    if (b == NULL) {
        return enif_make_badarg(env);
    }
    name = dup_cstr(env, argv[0]);
    if (name == NULL) {
        return enif_make_badarg(env);
    }
    rc = b->LF_Unregister_P2P(name);
    callback_kill_by_name(name, 1);
    free(name);
    return rc ? A_TRUE : A_FALSE;
}

static ERL_NIF_TERM nif_reply(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    ErlNifUInt64 ref;
    ErlNifBinary bin;
    (void)argc;

    if (!enif_get_uint64(env, argv[0], &ref)) {
        return enif_make_badarg(env);
    }
    if (!enif_inspect_iolist_as_binary(env, argv[1], &bin)) {
        return enif_make_badarg(env);
    }
    if (!pending_deliver((uint64_t)ref, bin.data, (int64_t)bin.size)) {
        return mk_error(env, A_UNKNOWN_REF);
    }
    return A_OK;
}

static ERL_NIF_TERM nif_set_sync_timeout(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    ErlNifUInt64 ms;
    (void)argc;

    if (!enif_get_uint64(env, argv[0], &ms)) {
        return enif_make_badarg(env);
    }
    g_sync_timeout = (ErlNifTime)ms;
    return A_OK;
}

static ERL_NIF_TERM nif_get_sync_timeout(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc; (void)argv;
    return enif_make_int64(env, (ErlNifSInt64)g_sync_timeout);
}

static ERL_NIF_TERM nif_local_call(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    const LF_Bindings* b = bindings();
    AppHandleRes* ar;
    DataHandleRes* dr;
    TDataHnd hnd;
    DataHandleRes* r;
    ERL_NIF_TERM term;
    (void)argc;

    if (b == NULL || (ar = get_app(env, argv[0])) == NULL ||
        (dr = get_data(env, argv[1])) == NULL) {
        return enif_make_badarg(env);
    }
    hnd = b->LF_LocalCall(ar->handle, dr->handle);
    if (hnd == NULL) {
        return A_UNDEFINED;
    }
    r = (DataHandleRes*)enif_alloc_resource(g_data_res_type, sizeof(DataHandleRes));
    if (r == NULL) {
        b->LF_FreeData(hnd);
        return A_ENOMEM;
    }
    r->handle = hnd;
    r->gen = g_handle_gen;
    term = enif_make_resource(env, r);
    enif_release_resource(r);
    return term;
}

static ERL_NIF_TERM nif_local_notify(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    const LF_Bindings* b = bindings();
    AppHandleRes* ar;
    DataHandleRes* dr;
    (void)argc;

    if (b == NULL || (ar = get_app(env, argv[0])) == NULL ||
        (dr = get_data(env, argv[1])) == NULL) {
        return enif_make_badarg(env);
    }
    b->LF_LocalNotify(ar->handle, dr->handle);
    return A_OK;
}

static ERL_NIF_TERM nif_reset_prepare(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    const LF_Bindings* b = bindings();
    (void)argc; (void)argv;

    if (b == NULL) {
        return enif_make_badarg(env);
    }
    b->LF_ResetPrepare();
    return A_OK;
}

static ERL_NIF_TERM nif_prepare_service(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    const LF_Bindings* b = bindings();
    char* listen_addr;
    char* physics_addr;
    int tag;
    (void)argc;

    if (b == NULL || argc != 2) {
        return enif_make_badarg(env);
    }
    listen_addr  = dup_cstr(env, argv[0]);
    physics_addr = dup_cstr(env, argv[1]);
    if (listen_addr == NULL || physics_addr == NULL) {
        free(listen_addr);
        free(physics_addr);
        return enif_make_badarg(env);
    }
    tag = b->LF_PrepareService(listen_addr, physics_addr);
    free(listen_addr);
    free(physics_addr);
    return enif_make_int(env, tag);
}

static ERL_NIF_TERM nif_prepare_client(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    const LF_Bindings* b = bindings();
    char* addr;
    TAppHnd app = NULL;
    int tag;
    (void)argc;

    if (b == NULL || argc != 2) {
        return enif_make_badarg(env);
    }
    addr = dup_cstr(env, argv[0]);
    if (addr == NULL) {
        return enif_make_badarg(env);
    }
    if (!enif_is_identical(argv[1], A_UNDEFINED) && !enif_is_atom(env, argv[1])) {
        AppHandleRes* ar = get_app(env, argv[1]);
        if (ar == NULL) {
            free(addr);
            return enif_make_badarg(env);
        }
        app = ar->handle;
    }
    tag = b->LF_PrepareClient(addr, app);
    free(addr);
    return enif_make_int(env, tag);
}

static ERL_NIF_TERM nif_prepare_done(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    const LF_Bindings* b = bindings();
    (void)argc; (void)argv;

    if (b == NULL) {
        return enif_make_badarg(env);
    }
    return b->LF_PrepareDone() ? A_TRUE : A_FALSE;
}

static ERL_NIF_TERM nif_exit_main_thread(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    const LF_Bindings* b = bindings();
    (void)argc; (void)argv;

    if (b == NULL) {
        return enif_make_badarg(env);
    }
    /* Invalidate first: the flush below releases every native handle. */
    handle_gen_bump();
    b->LF_ExitMainThread();
    return A_OK;
}

/* Wraps a native TDataHnd result into a resource, or :undefined. */
static ERL_NIF_TERM wrap_result(ErlNifEnv* env, TDataHnd hnd)
{
    const LF_Bindings* b = bindings();
    DataHandleRes* r;
    ERL_NIF_TERM term;

    if (hnd == NULL) {
        return A_UNDEFINED;
    }
    r = (DataHandleRes*)enif_alloc_resource(g_data_res_type, sizeof(DataHandleRes));
    if (r == NULL) {
        b->LF_FreeData(hnd);
        return A_ENOMEM;
    }
    r->handle = hnd;
    r->gen = g_handle_gen;
    term = enif_make_resource(env, r);
    enif_release_resource(r);
    return term;
}

/* Call variants: app name / UID / P2P name share the same shape. */
static ERL_NIF_TERM do_call(ErlNifEnv* env, int mode, int argc, const ERL_NIF_TERM argv[])
{
    const LF_Bindings* b = bindings();
    DataHandleRes* dr;
    ErlNifUInt64 timeout;
    TDataHnd out = NULL;
    (void)argc;

    if (b == NULL || (dr = get_data(env, argv[1])) == NULL ||
        !enif_get_uint64(env, argv[2], &timeout)) {
        return enif_make_badarg(env);
    }

    if (mode == 0) {
        char* name = dup_cstr(env, argv[0]);
        if (name == NULL) {
            return enif_make_badarg(env);
        }
        out = b->LF_Call(name, dr->handle, (uint64_t)timeout);
        free(name);
    } else if (mode == 1) {
        TP2P_UID uid;
        if (!get_uid(env, argv[0], &uid)) {
            return enif_make_badarg(env);
        }
        out = b->LF_UID_Call(uid, dr->handle, (uint64_t)timeout);
    } else {
        char* name = dup_cstr(env, argv[0]);
        if (name == NULL) {
            return enif_make_badarg(env);
        }
        out = b->LF_P2PNAME_Call(name, dr->handle, (uint64_t)timeout);
        free(name);
    }
    return wrap_result(env, out);
}

static ERL_NIF_TERM nif_call(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    return do_call(env, 0, argc, argv);
}

static ERL_NIF_TERM nif_uid_call(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    return do_call(env, 1, argc, argv);
}

static ERL_NIF_TERM nif_p2pname_call(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    return do_call(env, 2, argc, argv);
}

/* Notify variants (plain and sequenced). */
static ERL_NIF_TERM do_notify(ErlNifEnv* env, int mode, int sequenced,
                              int argc, const ERL_NIF_TERM argv[])
{
    const LF_Bindings* b = bindings();
    DataHandleRes* dr;
    (void)argc;

    if (b == NULL || (dr = get_data(env, argv[1])) == NULL) {
        return enif_make_badarg(env);
    }

    if (mode == 0) {
        char* name = dup_cstr(env, argv[0]);
        if (name == NULL) {
            return enif_make_badarg(env);
        }
        if (sequenced) {
            b->LF_Sequenced_Notify(name, dr->handle);
        } else {
            b->LF_Notify(name, dr->handle);
        }
        free(name);
    } else if (mode == 1) {
        TP2P_UID uid;
        if (!get_uid(env, argv[0], &uid)) {
            return enif_make_badarg(env);
        }
        if (sequenced) {
            b->LF_UID_Sequenced_Notify(uid, dr->handle);
        } else {
            b->LF_UID_Notify(uid, dr->handle);
        }
    } else {
        char* name = dup_cstr(env, argv[0]);
        if (name == NULL) {
            return enif_make_badarg(env);
        }
        if (sequenced) {
            b->LF_P2PNAME_Sequenced_Notify(name, dr->handle);
        } else {
            b->LF_P2PNAME_Notify(name, dr->handle);
        }
        free(name);
    }
    return A_OK;
}

static ERL_NIF_TERM nif_notify(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    return do_notify(env, 0, 0, argc, argv);
}

static ERL_NIF_TERM nif_sequenced_notify(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    return do_notify(env, 0, 1, argc, argv);
}

static ERL_NIF_TERM nif_uid_notify(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    return do_notify(env, 1, 0, argc, argv);
}

static ERL_NIF_TERM nif_uid_sequenced_notify(ErlNifEnv* env, int argc,
                                             const ERL_NIF_TERM argv[])
{
    return do_notify(env, 1, 1, argc, argv);
}

static ERL_NIF_TERM nif_p2pname_notify(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    return do_notify(env, 2, 0, argc, argv);
}

static ERL_NIF_TERM nif_p2pname_sequenced_notify(ErlNifEnv* env, int argc,
                                                 const ERL_NIF_TERM argv[])
{
    return do_notify(env, 2, 1, argc, argv);
}

/* Async call: argv = [target, param, pid, sequenced] */
static ERL_NIF_TERM do_async_call(ErlNifEnv* env, int mode, int argc,
                                  const ERL_NIF_TERM argv[])
{
    const LF_Bindings* b = bindings();
    DataHandleRes* dr;
    ErlNifPid pid;
    int sequenced = 0;
    AsyncOp* op = NULL;
    uint64_t ref;
    int rc = 0;
    (void)argc;

    if (b == NULL || (dr = get_data(env, argv[1])) == NULL) {
        return enif_make_badarg(env);
    }
    if (!enif_get_local_pid(env, argv[2], &pid)) {
        return enif_make_badarg(env);
    }
    if (!get_bool(env, argv[3], &sequenced)) {
        return enif_make_badarg(env);
    }

    async_purge_stale();
    ref = async_add(&pid, &op);
    if (ref == 0) {
        return A_ENOMEM;
    }

    if (mode == 0) {
        char* name = dup_cstr(env, argv[0]);
        if (name == NULL) {
            (void)async_take(ref);
            return enif_make_badarg(env);
        }
        rc = sequenced
             ? b->LF_Async_Sequenced_Call(name, dr->handle, (void*)(uintptr_t)ref,
                                          on_async_result)
             : b->LF_Async_Call(name, dr->handle, (void*)(uintptr_t)ref,
                                on_async_result);
        free(name);
    } else if (mode == 1) {
        TP2P_UID uid;
        if (!get_uid(env, argv[0], &uid)) {
            (void)async_take(ref);
            return enif_make_badarg(env);
        }
        rc = sequenced
             ? b->LF_UID_Async_Sequenced_Call(uid, dr->handle,
                                              (void*)(uintptr_t)ref, on_async_result)
             : b->LF_UID_Async_Call(uid, dr->handle, (void*)(uintptr_t)ref,
                                    on_async_result);
    } else {
        char* name = dup_cstr(env, argv[0]);
        if (name == NULL) {
            (void)async_take(ref);
            return enif_make_badarg(env);
        }
        rc = sequenced
             ? b->LF_P2PNAME_Async_Sequenced_Call(name, dr->handle,
                                                  (void*)(uintptr_t)ref, on_async_result)
             : b->LF_P2PNAME_Async_Call(name, dr->handle, (void*)(uintptr_t)ref,
                                        on_async_result);
        free(name);
    }

    if (!rc) {
        (void)async_take(ref);
        return mk_error(env, A_NO_RESULT);
    }
    return enif_make_tuple2(env, A_OK, enif_make_uint64(env, ref));
}

static ERL_NIF_TERM nif_async_call(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    return do_async_call(env, 0, argc, argv);
}

static ERL_NIF_TERM nif_uid_async_call(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    return do_async_call(env, 1, argc, argv);
}

static ERL_NIF_TERM nif_p2pname_async_call(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    return do_async_call(env, 2, argc, argv);
}

/* ---- Queries -------------------------------------------------------------- */
static ERL_NIF_TERM nif_check_main_thread(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    const LF_Bindings* b = bindings();
    (void)env; (void)argc; (void)argv;

    if (b == NULL) {
        return A_FALSE;
    }
    return b->LF_CheckMainThread() ? A_TRUE : A_FALSE;
}

static ERL_NIF_TERM nif_check_app(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    const LF_Bindings* b = bindings();
    char* name;
    int rc;
    (void)argc;

    if (b == NULL) {
        return A_FALSE;
    }
    name = dup_cstr(env, argv[0]);
    if (name == NULL) {
        return enif_make_badarg(env);
    }
    rc = b->LF_CheckApp(name);
    free(name);
    return rc ? A_TRUE : A_FALSE;
}

static ERL_NIF_TERM nif_check_api(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    const LF_Bindings* b = bindings();
    char* app;
    char* api;
    int rc;
    (void)argc;

    if (b == NULL) {
        return A_FALSE;
    }
    app = dup_cstr(env, argv[0]);
    api = dup_cstr(env, argv[1]);
    if (app == NULL || api == NULL) {
        free(app);
        free(api);
        return enif_make_badarg(env);
    }
    rc = b->LF_CheckApi(app, api);
    free(app);
    free(api);
    return rc ? A_TRUE : A_FALSE;
}

static ERL_NIF_TERM nif_check_uid(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    const LF_Bindings* b = bindings();
    TP2P_UID uid;
    (void)argc;

    if (b == NULL || !get_uid(env, argv[0], &uid)) {
        return A_FALSE;
    }
    return b->LF_Check_UID(uid) ? A_TRUE : A_FALSE;
}

static ERL_NIF_TERM nif_check_uid_api(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    const LF_Bindings* b = bindings();
    TP2P_UID uid;
    char* api;
    int rc;
    (void)argc;

    if (b == NULL || !get_uid(env, argv[0], &uid)) {
        return A_FALSE;
    }
    api = dup_cstr(env, argv[1]);
    if (api == NULL) {
        return enif_make_badarg(env);
    }
    rc = b->LF_Check_UID_Api(uid, api);
    free(api);
    return rc ? A_TRUE : A_FALSE;
}

static ERL_NIF_TERM nif_check_p2pname(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    const LF_Bindings* b = bindings();
    char* name;
    int rc;
    (void)argc;

    if (b == NULL) {
        return A_FALSE;
    }
    name = dup_cstr(env, argv[0]);
    if (name == NULL) {
        return enif_make_badarg(env);
    }
    rc = b->LF_Check_P2PNAME(name);
    free(name);
    return rc ? A_TRUE : A_FALSE;
}

static ERL_NIF_TERM nif_check_p2pname_api(ErlNifEnv* env, int argc,
                                          const ERL_NIF_TERM argv[])
{
    const LF_Bindings* b = bindings();
    char* name;
    char* api;
    int rc;
    (void)argc;

    if (b == NULL) {
        return A_FALSE;
    }
    name = dup_cstr(env, argv[0]);
    api  = dup_cstr(env, argv[1]);
    if (name == NULL || api == NULL) {
        free(name);
        free(api);
        return enif_make_badarg(env);
    }
    rc = b->LF_Check_P2PNAME_Api(name, api);
    free(name);
    free(api);
    return rc ? A_TRUE : A_FALSE;
}

/* ---- Options / status ----------------------------------------------------- */
static ERL_NIF_TERM nif_set_option(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    const LF_Bindings* b = bindings();
    char* key;
    char* val;
    (void)argc;

    if (b == NULL) {
        return enif_make_badarg(env);
    }
    key = dup_cstr(env, argv[0]);
    val = dup_cstr(env, argv[1]);
    if (key == NULL || val == NULL) {
        free(key);
        free(val);
        return enif_make_badarg(env);
    }
    b->LF_SetOption(key, val);
    free(key);
    free(val);
    return A_OK;
}

static ERL_NIF_TERM nif_get_option(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    const LF_Bindings* b = bindings();
    char* key;
    const char* val;
    ERL_NIF_TERM term;
    (void)argc;

    if (b == NULL) {
        return enif_make_badarg(env);
    }
    key = dup_cstr(env, argv[0]);
    if (key == NULL) {
        return enif_make_badarg(env);
    }
    val = b->LF_GetOption(key);
    /* The returned pointer is library owned and short lived: copy now. */
    term = mk_cstr(env, val);
    free(key);
    return term;
}

static ERL_NIF_TERM nif_status_count(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    const LF_Bindings* b = bindings();
    (void)argc; (void)argv;

    if (b == NULL) {
        return enif_make_int(env, 0);
    }
    return enif_make_int(env, b->LF_GetStatusCount());
}

static ERL_NIF_TERM nif_get_status(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    const LF_Bindings* b = bindings();
    (void)argc; (void)argv;

    if (b == NULL) {
        return mk_bin(env, NULL, 0);
    }
    return mk_cstr(env, b->LF_GetStatus());
}

static ERL_NIF_TERM nif_post_status(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    const LF_Bindings* b = bindings();
    char* text;
    (void)argc;

    if (b == NULL) {
        return enif_make_badarg(env);
    }
    text = dup_cstr(env, argv[0]);
    if (text == NULL) {
        return enif_make_badarg(env);
    }
    b->LF_PostStatus(text);
    free(text);
    return A_OK;
}

static ERL_NIF_TERM nif_set_network_event(ErlNifEnv* env, int argc,
                                          const ERL_NIF_TERM argv[])
{
    const LF_Bindings* b = bindings();
    (void)argc;

    if (b == NULL) {
        return enif_make_badarg(env);
    }

    if (enif_is_identical(argv[0], A_UNDEFINED) || enif_is_atom(env, argv[0])) {
        g_connect_set = 0;
    } else if (enif_get_local_pid(env, argv[0], &g_connect_pid)) {
        g_connect_set = 1;
    } else {
        return enif_make_badarg(env);
    }

    if (enif_is_identical(argv[1], A_UNDEFINED) || enif_is_atom(env, argv[1])) {
        g_disconnect_set = 0;
    } else if (enif_get_local_pid(env, argv[1], &g_disconnect_pid)) {
        g_disconnect_set = 1;
    } else {
        return enif_make_badarg(env);
    }

    b->LF_Set_Network_Event(g_connect_set ? on_connect : NULL,
                            g_disconnect_set ? on_disconnect : NULL);
    return A_OK;
}

static ERL_NIF_TERM nif_shutdown(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    const LF_Bindings* b = bindings();
    (void)env; (void)argc; (void)argv;

    if (b == NULL) {
        return A_OK;
    }
    /* No callback may be dispatched after this point. */
    callback_kill_all();
    g_connect_set = 0;
    g_disconnect_set = 0;
    /* Release blocked callers instead of letting them wait for the timeout. */
    pending_cancel_all();
    /* Everything handed out so far dies with the framework. */
    handle_gen_bump();
    b->LF_Shutdown();
    return A_OK;
}

static ERL_NIF_TERM nif_self_uid(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    const LF_Bindings* b = bindings();
    const TP2P_UID* uid;
    (void)argc; (void)argv;

    if (b == NULL || b->LF_Get_Self_UID == NULL) {
        return A_UNDEFINED;
    }
    uid = b->LF_Get_Self_UID();
    if (uid == NULL) {
        return A_UNDEFINED;
    }
    return mk_bin(env, uid->bytes, 32);
}

/* ==========================================================================
 * Module definition
 * ======================================================================== */

static int nif_load(ErlNifEnv* env, void** priv_data, ERL_NIF_TERM load_info)
{
    const char* dbg;
    (void)priv_data;
    (void)load_info;

    dbg = getenv("LINGOFUSE_NIF_DEBUG");
    if (dbg != NULL && dbg[0] != '\0' && dbg[0] != '0') {
        g_debug = 1;
    }

    A_OK                  = enif_make_atom(env, "ok");
    A_ERROR               = enif_make_atom(env, "error");
    A_TRUE                = enif_make_atom(env, "true");
    A_FALSE               = enif_make_atom(env, "false");
    A_UNDEFINED           = enif_make_atom(env, "undefined");
    A_ENOMEM              = enif_make_atom(env, "enomem");
    A_REGISTRATION_FAILED = enif_make_atom(env, "registration_failed");
    A_CREATE_FAILED       = enif_make_atom(env, "create_failed");
    A_UNKNOWN_REF         = enif_make_atom(env, "unknown_ref");
    A_NO_RESULT           = enif_make_atom(env, "no_result");
    A_SHORT_READ          = enif_make_atom(env, "short_read");
    A_LF_CALL             = enif_make_atom(env, "lf_call");
    A_LF_P2P_CALL         = enif_make_atom(env, "lf_p2p_call");
    A_LF_NOTIFY           = enif_make_atom(env, "lf_notify");
    A_LF_P2P_NOTIFY       = enif_make_atom(env, "lf_p2p_notify");
    A_LF_ASYNC_RESULT     = enif_make_atom(env, "lf_async_result");
    A_LF_CONNECT          = enif_make_atom(env, "lf_connect");
    A_LF_DISCONNECT       = enif_make_atom(env, "lf_disconnect");
    A_UID                 = enif_make_atom(env, "uid");
    A_P2P_NAME            = enif_make_atom(env, "p2p_name");

    g_data_res_type = enif_open_resource_type(
        env, NULL, "lingofuse_data_handle", data_res_dtor,
        ERL_NIF_RT_CREATE | ERL_NIF_RT_TAKEOVER, NULL);
    g_app_res_type = enif_open_resource_type(
        env, NULL, "lingofuse_app_handle", app_res_dtor,
        ERL_NIF_RT_CREATE | ERL_NIF_RT_TAKEOVER, NULL);
    if (g_data_res_type == NULL || g_app_res_type == NULL) {
        return 1;
    }

    if (g_pending_mutex == NULL) {
        g_pending_mutex = enif_mutex_create("lf_pending");
        if (g_pending_mutex == NULL) {
            return 1;
        }
    }
    if (g_callbacks_mutex == NULL) {
        g_callbacks_mutex = enif_mutex_create("lf_callbacks");
        if (g_callbacks_mutex == NULL) {
            return 1;
        }
    }
    if (g_async_mutex == NULL) {
        g_async_mutex = enif_mutex_create("lf_async");
        if (g_async_mutex == NULL) {
            return 1;
        }
    }
    if (g_handle_mutex == NULL) {
        g_handle_mutex = enif_mutex_create("lf_handle_gen");
        if (g_handle_mutex == NULL) {
            return 1;
        }
    }
    return 0;
}

static void nif_unload(ErlNifEnv* env, void* priv_data)
{
    (void)env;
    (void)priv_data;
    callback_kill_all();
    callback_free_all();
    pending_cancel_all();
    async_purge_stale();

    /* A VM may exit while a mesh is still running (no shutdown call, a crash
     * in the host, `System.halt`). The native library owns OS threads and
     * would keep touching memory that the process teardown already released,
     * which is observed as an access violation with no Erlang crash dump.
     * Stopping it here is the last chance to do so in an orderly way. */
    {
        const LF_Bindings* b = bindings();
        if (b != NULL) {
            handle_gen_bump();
            if (b->LF_ExitMainThread != NULL) {
                b->LF_ExitMainThread();
            }
            if (b->LF_Shutdown != NULL) {
                b->LF_Shutdown();
            }
        }
    }
}

static ErlNifFunc nif_funcs[] = {
    {"nif_info",                 0, nif_info,                 0},
    {"nif_last_error",           0, nif_last_error,           0},

    {"create_data",              1, nif_create_data,          0},
    {"create_data_permanent",    1, nif_create_data_permanent, 0},
    {"free_data",                1, nif_free_data,            0},
    {"get_size",                 1, nif_get_size,             0},
    {"set_size",                 2, nif_set_size,             0},
    {"get_pos",                  1, nif_get_pos,              0},
    {"set_pos",                  2, nif_set_pos,              0},
    {"write_buffer",             2, nif_write_buffer,         0},
    {"read_buffer",              2, nif_read_buffer,          0},
    {"get_buffer",               1, nif_get_buffer,           0},
    {"to_binary",                1, nif_to_binary,            0},
    {"from_binary",              2, nif_from_binary,          0},
    {"get_p2p_uid",              1, nif_get_p2p_uid,          0},
    {"get_p2p_name",             1, nif_get_p2p_name,         0},

    {"create_app",               2, nif_create_app,           0},
    {"free_app",                 1, nif_free_app,             0},
    {"generate_app_name",        0, nif_generate_app_name,    0},
    {"app_name",                 1, nif_app_name,             0},
    {"bind_app",                 1, nif_bind_app,             0},

    {"register_call",            6, nif_register_call,        0},
    {"register_notify",          5, nif_register_notify,      0},
    {"register_p2p_call",        5, nif_register_p2p_call,    0},
    {"register_p2p_notify",      4, nif_register_p2p_notify,  0},
    {"unregister",               2, nif_unregister,           0},
    {"unregister_p2p",           1, nif_unregister_p2p,       0},
    {"reply",                    2, nif_reply,                0},
    {"set_sync_timeout",         1, nif_set_sync_timeout,     0},
    {"get_sync_timeout",         0, nif_get_sync_timeout,     0},

    {"local_call",               2, nif_local_call,           ERL_NIF_DIRTY_JOB_IO_BOUND},
    {"local_notify",             2, nif_local_notify,         ERL_NIF_DIRTY_JOB_IO_BOUND},

    {"reset_prepare",            0, nif_reset_prepare,        0},
    {"prepare_service",          2, nif_prepare_service,      0},
    {"prepare_client",           2, nif_prepare_client,       0},
    {"prepare_done",             0, nif_prepare_done,         ERL_NIF_DIRTY_JOB_IO_BOUND},
    {"exit_main_thread",         0, nif_exit_main_thread,     ERL_NIF_DIRTY_JOB_IO_BOUND},

    {"call",                     3, nif_call,                 ERL_NIF_DIRTY_JOB_IO_BOUND},
    {"uid_call",                 3, nif_uid_call,             ERL_NIF_DIRTY_JOB_IO_BOUND},
    {"p2pname_call",             3, nif_p2pname_call,         ERL_NIF_DIRTY_JOB_IO_BOUND},

    {"notify",                   2, nif_notify,               0},
    {"sequenced_notify",         2, nif_sequenced_notify,     0},
    {"uid_notify",               2, nif_uid_notify,           0},
    {"uid_sequenced_notify",     2, nif_uid_sequenced_notify, 0},
    {"p2pname_notify",           2, nif_p2pname_notify,       0},
    {"p2pname_sequenced_notify", 2, nif_p2pname_sequenced_notify, 0},

    {"async_call",               4, nif_async_call,           0},
    {"uid_async_call",           4, nif_uid_async_call,       0},
    {"p2pname_async_call",       4, nif_p2pname_async_call,   0},

    {"check_main_thread",        0, nif_check_main_thread,    0},
    {"check_app",                1, nif_check_app,            0},
    {"check_api",                2, nif_check_api,            0},
    {"check_uid",                1, nif_check_uid,            0},
    {"check_uid_api",            2, nif_check_uid_api,        0},
    {"check_p2pname",            1, nif_check_p2pname,        0},
    {"check_p2pname_api",        2, nif_check_p2pname_api,    0},

    {"set_option",               2, nif_set_option,           0},
    {"get_option",               1, nif_get_option,           0},
    {"status_count",             0, nif_status_count,         0},
    {"get_status",               0, nif_get_status,           0},
    {"post_status",              1, nif_post_status,          0},
    {"set_network_event",        2, nif_set_network_event,    0},
    {"shutdown",                 0, nif_shutdown,             0},
    {"self_uid",                 0, nif_self_uid,             0}
};

ERL_NIF_INIT(Elixir.LingoFuse.Native, nif_funcs, nif_load, nif_load, NULL, nif_unload)
