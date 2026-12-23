/*
 * lf_bridge.c -- implementation of the flat C ABI bridge over LingoFuse.
 * See lf_bridge.h for the contract.
 */
#define _CRT_SECURE_NO_WARNINGS

#include "lf_bridge.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>

#if defined(_WIN32)
#  include <windows.h>
#  define LFX_CDECL __cdecl
typedef HMODULE          lfx_lib_t;
typedef CRITICAL_SECTION lfx_mutex_t;
typedef CONDITION_VARIABLE lfx_cv_t;
#else
#  include <dlfcn.h>
#  include <pthread.h>
#  include <errno.h>
#  include <time.h>
#  define LFX_CDECL
typedef void*            lfx_lib_t;
typedef pthread_mutex_t  lfx_mutex_t;
typedef pthread_cond_t   lfx_cv_t;
#endif

#if defined(_WIN32)
#  define LFX_DLL_NAME "LingoFuse64.dll"
#else
#  define LFX_DLL_NAME "libLingoFuse.so"
#endif

#define LFX_CALLBACK_TIMEOUT_MS 120000

/* ===========================================================================
 * Mutex / condition variable abstraction (relative-time waits)
 * =========================================================================== */

static void lfx_mtx_init(lfx_mutex_t* m) {
#if defined(_WIN32)
    InitializeCriticalSection(m);
#else
    pthread_mutex_init(m, NULL);
#endif
}
static void lfx_mtx_destroy(lfx_mutex_t* m) {
#if defined(_WIN32)
    DeleteCriticalSection(m);
#else
    pthread_mutex_destroy(m);
#endif
}
static void lfx_mtx_lock(lfx_mutex_t* m) {
#if defined(_WIN32)
    EnterCriticalSection(m);
#else
    pthread_mutex_lock(m);
#endif
}
static void lfx_mtx_unlock(lfx_mutex_t* m) {
#if defined(_WIN32)
    LeaveCriticalSection(m);
#else
    pthread_mutex_unlock(m);
#endif
}

static int64_t lfx_clock_ms(void) {
#if defined(_WIN32)
    return (int64_t)GetTickCount64();
#else
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (int64_t)ts.tv_sec * 1000 + ts.tv_nsec / 1000000;
#endif
}

static void lfx_cv_init(lfx_cv_t* c) {
#if defined(_WIN32)
    InitializeConditionVariable(c);
#else
    pthread_condattr_t attr;
    pthread_condattr_init(&attr);
    pthread_condattr_setclock(&attr, CLOCK_MONOTONIC);
    pthread_cond_init(c, &attr);
    pthread_condattr_destroy(&attr);
#endif
}
static void lfx_cv_destroy(lfx_cv_t* c) {
#if defined(_WIN32)
    (void)c;
#else
    pthread_cond_destroy(c);
#endif
}
/* Waits up to timeout_ms (negative = forever). Returns 1 if woken. */
static int lfx_cv_wait_ms(lfx_cv_t* c, lfx_mutex_t* m, int32_t timeout_ms) {
#if defined(_WIN32)
    DWORD ms = (timeout_ms < 0) ? INFINITE : (DWORD)timeout_ms;
    return SleepConditionVariableCS(c, m, ms) ? 1 : 0;
#else
    if (timeout_ms < 0) {
        return pthread_cond_wait(c, m) == 0 ? 1 : 0;
    } else {
        struct timespec ts;
        clock_gettime(CLOCK_MONOTONIC, &ts);
        int64_t total = (int64_t)ts.tv_sec * 1000000000LL + ts.tv_nsec + (int64_t)timeout_ms * 1000000LL;
        ts.tv_sec = (time_t)(total / 1000000000LL);
        ts.tv_nsec = (long)(total % 1000000000LL);
        return pthread_cond_timedwait(c, m, &ts) == 0 ? 1 : 0;
    }
#endif
}
static void lfx_cv_signal(lfx_cv_t* c) {
#if defined(_WIN32)
    WakeConditionVariable(c);
#else
    pthread_cond_signal(c);
#endif
}
static void lfx_cv_broadcast(lfx_cv_t* c) {
#if defined(_WIN32)
    WakeAllConditionVariable(c);
#else
    pthread_cond_broadcast(c);
#endif
}

/* ===========================================================================
 * Runtime function table (59 exports)
 * =========================================================================== */

typedef struct lfx_uid_s { uint8_t bytes[32]; } lfx_uid_t;

typedef void (LFX_CDECL* lfx_call_cb)(void* trigger, void* input, void* output);
typedef void (LFX_CDECL* lfx_notify_cb)(void* trigger, void* input);
typedef void (LFX_CDECL* lfx_network_cb)(const char* addr);
typedef void (LFX_CDECL* lfx_async_cb)(void* data, void* result);

#define LFX_SYMBOLS(X) \
    /* data handles (12) */ \
    X(LF_CreateData,                void*,    (const char*)) \
    X(LF_CreateData_Permanent,      void*,    (const char*)) \
    X(LF_FreeData,                  void,     (void*)) \
    X(LF_GetBuffer,                 void*,    (void*)) \
    X(LF_WriteBuffer,               int64_t,  (void*, const void*, int64_t)) \
    X(LF_ReadBuffer,                int64_t,  (void*, void*, int64_t)) \
    X(LF_GetPos,                    int64_t,  (void*)) \
    X(LF_SetPos,                    void,     (void*, int64_t)) \
    X(LF_GetSize,                   int64_t,  (void*)) \
    X(LF_SetSize,                   void,     (void*, int64_t)) \
    X(LF_Get_P2P_UID,               const lfx_uid_t*, (void*)) \
    X(LF_Get_P2P_Name,              const char*, (void*)) \
    /* application handles (5) */ \
    X(LF_CreateApp,                 void*,    (const char*, const char*)) \
    X(LF_FreeApp,                   void,     (void*)) \
    X(LF_Generate_AppName,          const char*, (void)) \
    X(LF_Get_AppName,               const char*, (void*)) \
    X(LF_BindApp,                   int,      (void*)) \
    /* registration, app bound (3) */ \
    X(LF_RegisterCall,              int,      (void*, const char*, const char*, void*, lfx_call_cb)) \
    X(LF_RegisterNotify,            int,      (void*, const char*, const char*, void*, lfx_notify_cb)) \
    X(LF_Unregister,                int,      (void*, const char*)) \
    /* registration, process P2P (3) */ \
    X(LF_Register_P2P_Call,         int,      (const char*, const char*, void*, lfx_call_cb)) \
    X(LF_Register_P2P_Notify,       int,      (const char*, const char*, void*, lfx_notify_cb)) \
    X(LF_Unregister_P2P,            int,      (const char*)) \
    /* local execution (2) */ \
    X(LF_LocalCall,                 void*,    (void*, void*)) \
    X(LF_LocalNotify,               void,     (void*, void*)) \
    /* preparation (5) */ \
    X(LF_PrepareService,            int,      (const char*, const char*)) \
    X(LF_PrepareClient,             int,      (const char*, void*)) \
    X(LF_ResetPrepare,              void,     (void)) \
    X(LF_PrepareDone,               int,      (void)) \
    X(LF_ExitMainThread,            void,     (void)) \
    /* app-name invocation (5) */ \
    X(LF_Call,                      void*,    (const char*, void*, uint64_t)) \
    X(LF_Async_Call,                int,      (const char*, void*, void*, lfx_async_cb)) \
    X(LF_Async_Sequenced_Call,      int,      (const char*, void*, void*, lfx_async_cb)) \
    X(LF_Notify,                    void,     (const char*, void*)) \
    X(LF_Sequenced_Notify,          void,     (const char*, void*)) \
    /* UID invocation (5) */ \
    X(LF_UID_Call,                  void*,    (lfx_uid_t, void*, uint64_t)) \
    X(LF_UID_Async_Call,            int,      (lfx_uid_t, void*, void*, lfx_async_cb)) \
    X(LF_UID_Async_Sequenced_Call,  int,      (lfx_uid_t, void*, void*, lfx_async_cb)) \
    X(LF_UID_Notify,                void,     (lfx_uid_t, void*)) \
    X(LF_UID_Sequenced_Notify,      void,     (lfx_uid_t, void*)) \
    /* P2P group name invocation (5) */ \
    X(LF_P2PNAME_Call,              void*,    (const char*, void*, uint64_t)) \
    X(LF_P2PNAME_Async_Call,        int,      (const char*, void*, void*, lfx_async_cb)) \
    X(LF_P2PNAME_Async_Sequenced_Call, int,   (const char*, void*, void*, lfx_async_cb)) \
    X(LF_P2PNAME_Notify,            void,     (const char*, void*)) \
    X(LF_P2PNAME_Sequenced_Notify,  void,     (const char*, void*)) \
    /* queries (7) */ \
    X(LF_CheckMainThread,           int,      (void)) \
    X(LF_CheckApp,                  int,      (const char*)) \
    X(LF_CheckApi,                  int,      (const char*, const char*)) \
    X(LF_Check_UID,                 int,      (lfx_uid_t)) \
    X(LF_Check_UID_Api,             int,      (lfx_uid_t, const char*)) \
    X(LF_Check_P2PNAME,             int,      (const char*)) \
    X(LF_Check_P2PNAME_Api,         int,      (const char*, const char*)) \
    /* options (2) */ \
    X(LF_SetOption,                 void,     (const char*, const char*)) \
    X(LF_GetOption,                 const char*, (const char*)) \
    /* status (3) */ \
    X(LF_GetStatusCount,            int,      (void)) \
    X(LF_GetStatus,                 const char*, (void)) \
    X(LF_PostStatus,                void,     (const char*)) \
    /* network events (1) */ \
    X(LF_Set_Network_Event,         void,     (lfx_network_cb, lfx_network_cb)) \
    /* shutdown (1) */ \
    X(LF_Shutdown,                  void,     (void))

typedef struct lfx_api {
#define LFX_FIELD(name, ret, args) ret (LFX_CDECL* name) args;
    LFX_SYMBOLS(LFX_FIELD)
#undef LFX_FIELD
} lfx_api;

static struct {
    lfx_lib_t lib;
    lfx_api   api;
    int       loaded;
    char      err[512];
} g_lf;

static void lfx_set_error(const char* fmt, const char* a) {
    if (a) snprintf(g_lf.err, sizeof(g_lf.err), fmt, a);
    else   snprintf(g_lf.err, sizeof(g_lf.err), "%s", fmt);
}

static lfx_lib_t lfx_open_lib(const char* path) {
#if defined(_WIN32)
    return LoadLibraryExA(path, NULL, LOAD_WITH_ALTERED_SEARCH_PATH);
#else
    return dlopen(path, RTLD_NOW | RTLD_GLOBAL);
#endif
}
static void* lfx_sym(lfx_lib_t lib, const char* name) {
#if defined(_WIN32)
    return (void*)GetProcAddress(lib, name);
#else
    return dlsym(lib, name);
#endif
}
static void lfx_close_lib(lfx_lib_t lib) {
#if defined(_WIN32)
    FreeLibrary(lib);
#else
    dlclose(lib);
#endif
}

int lfx_load(const char* path_or_dir) {
    char candidate[1024] = {0};
    lfx_lib_t lib = NULL;

    if (g_lf.loaded) return 1;

    if (path_or_dir == NULL || path_or_dir[0] == '\0') {
        lib = lfx_open_lib(LFX_DLL_NAME);
    } else {
        const char* last_sep = strrchr(path_or_dir, '\\');
        const char* last_fwd = strrchr(path_or_dir, '/');
        const char* sep = (last_sep > last_fwd) ? last_sep : last_fwd;
        const char* base = sep ? sep + 1 : path_or_dir;
        int looks_like_file = (strchr(base, '.') != NULL) &&
                              ((strstr(base, ".dll") != NULL) ||
                               (strstr(base, ".so") != NULL));
        if (looks_like_file) {
            snprintf(candidate, sizeof(candidate), "%s", path_or_dir);
            lib = lfx_open_lib(candidate);
        } else {
            snprintf(candidate, sizeof(candidate), "%s/%s", path_or_dir, LFX_DLL_NAME);
            lib = lfx_open_lib(candidate);
#if defined(_WIN32)
            if (!lib) {
                snprintf(candidate, sizeof(candidate), "%s\\%s", path_or_dir, LFX_DLL_NAME);
                lib = lfx_open_lib(candidate);
            }
#endif
            if (!lib) {
                /* Also accept a Linux-flavoured file name inside the same dir. */
                snprintf(candidate, sizeof(candidate), "%s/libLingoFuse.so", path_or_dir);
                lib = lfx_open_lib(candidate);
            }
        }
    }
    if (!lib) {
        lfx_set_error("cannot load %s (check the path and bitness)", candidate);
        return 0;
    }

#define LFX_RESOLVE(name, ret, args) \
    *(void**)(&g_lf.api.name) = lfx_sym(lib, #name); \
    if (!g_lf.api.name) { \
        lfx_set_error("missing export: %s", #name); \
        lfx_close_lib(lib); \
        g_lf.lib = NULL; \
        return 0; \
    }
    LFX_SYMBOLS(LFX_RESOLVE)
#undef LFX_RESOLVE

    g_lf.lib = lib;
    g_lf.loaded = 1;
    g_lf.err[0] = 0;
    return 1;
}

int lfx_loaded(void) { return g_lf.loaded; }
const char* lfx_last_error(void) { return g_lf.err; }
const char* lfx_version(void) { return LFX_BRIDGE_VERSION; }
void lfx_free(void* p) { free(p); }
int64_t lfx_now_ms(void) { return lfx_clock_ms(); }
void lfx_sleep_ms(int32_t ms) {
#if defined(_WIN32)
    Sleep((DWORD)(ms > 0 ? ms : 0));
#else
    struct timespec ts;
    if (ms <= 0) return;
    ts.tv_sec = ms / 1000;
    ts.tv_nsec = (long)(ms % 1000) * 1000000L;
    nanosleep(&ts, NULL);
#endif
}

void lfx_unload(void) {
    if (g_lf.lib) {
        lfx_close_lib(g_lf.lib);
        g_lf.lib = NULL;
    }
    g_lf.loaded = 0;
    memset(&g_lf.api, 0, sizeof(g_lf.api));
}

/* ===========================================================================
 * Event queue + callback trampolines
 * =========================================================================== */

typedef struct lfx_node {
    int32_t kind;
    int32_t handler;
    int32_t event_id;
    int32_t status;
    void*   input;        /* TDataHnd  */
    void*   output;       /* TDataHnd  */
    int32_t owns_input;   /* 1 -> free TDataHnd on release */
    int64_t payload_size;
    char    addr[256];
    int     replied;
    struct lfx_node* qnext;
    struct lfx_node* rnext;
    lfx_cv_t reply_cv;
} lfx_node;

static lfx_mutex_t g_q_mtx;
static lfx_cv_t    g_q_cv;
static lfx_node*   g_q_head = NULL;
static lfx_node*   g_q_tail = NULL;
static lfx_node*   g_reg_head = NULL;
static int32_t     g_next_id = 0;
static int         g_sync_ready = 0;

static void lfx_sync_init_once(void) {
    if (g_sync_ready) return;
    lfx_mtx_init(&g_q_mtx);
    lfx_cv_init(&g_q_cv);
    g_sync_ready = 1;
}

/* Caller must hold g_q_mtx. */
static void lfx_reg_add(lfx_node* n) {
    n->rnext = g_reg_head;
    g_reg_head = n;
}
static lfx_node* lfx_reg_find(int32_t id) {
    lfx_node* p = g_reg_head;
    while (p) {
        if (p->event_id == id) return p;
        p = p->rnext;
    }
    return NULL;
}
static void lfx_reg_remove(lfx_node* n) {
    lfx_node** pp = &g_reg_head;
    while (*pp) {
        if (*pp == n) { *pp = n->rnext; return; }
        pp = &(*pp)->rnext;
    }
}
/* Caller must hold g_q_mtx. */
static void lfx_q_push(lfx_node* n) {
    n->qnext = NULL;
    if (g_q_tail) g_q_tail->qnext = n; else g_q_head = n;
    g_q_tail = n;
    lfx_cv_broadcast(&g_q_cv);
}
static void lfx_q_remove(lfx_node* n) {
    lfx_node** pp = &g_q_head;
    lfx_node* prev = NULL;
    while (*pp) {
        if (*pp == n) {
            *pp = n->qnext;
            if (g_q_tail == n) g_q_tail = prev;
            n->qnext = NULL;
            return;
        }
        prev = *pp;
        pp = &(*pp)->qnext;
    }
}

static lfx_node* lfx_node_new(int32_t kind, int32_t handler) {
    lfx_sync_init_once();
    lfx_node* n = (lfx_node*)calloc(1, sizeof(lfx_node));
    if (!n) return NULL;
    n->kind = kind;
    n->handler = handler;
    lfx_cv_init(&n->reply_cv);
    lfx_mtx_lock(&g_q_mtx);
    n->event_id = ++g_next_id;
    lfx_reg_add(n);
    lfx_mtx_unlock(&g_q_mtx);
    return n;
}

/* Copies the full payload of `src` into a fresh TDataHnd at position 0.
 * Returns NULL on failure or empty handle. */
static void* lfx_copy_data_handle(void* src, int64_t* out_size) {
    int64_t sz = 0;
    void* copy;
    const void* buf;

    if (out_size) *out_size = 0;
    if (!src || !g_lf.loaded) return NULL;
    sz = g_lf.api.LF_GetSize(src);
    if (sz < 0) sz = 0;
    copy = g_lf.api.LF_CreateData("");
    if (!copy) return NULL;
    if (sz > 0) {
        buf = g_lf.api.LF_GetBuffer(src);
        if (buf) {
            int64_t w = g_lf.api.LF_WriteBuffer(copy, buf, sz);
            (void)w;
        }
    }
    g_lf.api.LF_SetPos(copy, 0);
    if (out_size) *out_size = sz;
    return copy;
}

/* ---- native callback trampolines (called on C4 worker threads) ---------- */

static void LFX_CDECL lfx_tramp_call(void* trigger, void* input, void* output) {
    int32_t hid = (int32_t)(intptr_t)trigger;
    lfx_node* n = lfx_node_new(LFX_EV_CALL, hid);
    if (!n) return;
    n->input = input;
    n->output = output;
    n->owns_input = 0;

    lfx_mtx_lock(&g_q_mtx);
    lfx_q_push(n);
    while (!n->replied) {
        if (!lfx_cv_wait_ms(&n->reply_cv, &g_q_mtx, LFX_CALLBACK_TIMEOUT_MS)) {
            break; /* timeout: give up, the caller receives an empty output */
        }
    }
    lfx_q_remove(n);
    lfx_reg_remove(n);
    lfx_mtx_unlock(&g_q_mtx);
    lfx_cv_destroy(&n->reply_cv);
    free(n);
}

static void LFX_CDECL lfx_tramp_notify(void* trigger, void* input) {
    int32_t hid = (int32_t)(intptr_t)trigger;
    int64_t sz = 0;
    void* copy = lfx_copy_data_handle(input, &sz);
    lfx_node* n = lfx_node_new(LFX_EV_NOTIFY, hid);
    if (!n) { if (copy) g_lf.api.LF_FreeData(copy); return; }
    n->input = copy;
    n->owns_input = 1;
    n->payload_size = sz;
    lfx_mtx_lock(&g_q_mtx);
    lfx_q_push(n);
    lfx_mtx_unlock(&g_q_mtx);
}

static void LFX_CDECL lfx_tramp_async(void* data, void* result) {
    int32_t tag = (int32_t)(intptr_t)data;
    int64_t sz = 0;
    void* copy = lfx_copy_data_handle(result, &sz);
    lfx_node* n = lfx_node_new(LFX_EV_ASYNC, tag);
    if (!n) { if (copy) g_lf.api.LF_FreeData(copy); return; }
    n->input = copy;
    n->owns_input = 1;
    n->payload_size = sz;
    n->status = (sz > 0) ? 1 : 0;
    lfx_mtx_lock(&g_q_mtx);
    lfx_q_push(n);
    lfx_mtx_unlock(&g_q_mtx);
}

static void lfx_push_network_event(int32_t kind, const char* addr) {
    lfx_node* n = lfx_node_new(kind, 0);
    if (!n) return;
    if (addr) {
        strncpy(n->addr, addr, sizeof(n->addr) - 1);
        n->addr[sizeof(n->addr) - 1] = 0;
    }
    lfx_mtx_lock(&g_q_mtx);
    lfx_q_push(n);
    lfx_mtx_unlock(&g_q_mtx);
}
static void LFX_CDECL lfx_tramp_connect(const char* addr) {
    lfx_push_network_event(LFX_EV_CONNECT, addr);
}
static void LFX_CDECL lfx_tramp_disconnect(const char* addr) {
    lfx_push_network_event(LFX_EV_DISCONNECT, addr);
}

/* ---- poll / reply / release --------------------------------------------- */

int lfx_poll(lfx_event* out, int32_t timeout_ms) {
    lfx_node* n;
    int64_t deadline = (timeout_ms > 0) ? (lfx_clock_ms() + timeout_ms) : 0;

    if (!out) return 0;
    lfx_sync_init_once();
    memset(out, 0, sizeof(*out));
    lfx_mtx_lock(&g_q_mtx);
    while (g_q_head == NULL) {
        int32_t remain;
        if (timeout_ms == 0) { lfx_mtx_unlock(&g_q_mtx); return 0; }
        if (timeout_ms < 0) {
            lfx_cv_wait_ms(&g_q_cv, &g_q_mtx, -1);
        } else {
            remain = (int32_t)(deadline - lfx_clock_ms());
            if (remain <= 0) { lfx_mtx_unlock(&g_q_mtx); return 0; }
            lfx_cv_wait_ms(&g_q_cv, &g_q_mtx, remain);
        }
    }
    n = g_q_head;
    g_q_head = n->qnext;
    if (!g_q_head) g_q_tail = NULL;
    n->qnext = NULL;
    out->kind = n->kind;
    out->handler = n->handler;
    out->event_id = n->event_id;
    out->status = n->status;
    out->input = n->input;
    out->output = n->output;
    out->payload_size = n->payload_size;
    memcpy(out->addr, n->addr, sizeof(out->addr));
    lfx_mtx_unlock(&g_q_mtx);
    return 1;
}

int lfx_event_reply(int32_t event_id) {
    lfx_node* n;
    lfx_sync_init_once();
    lfx_mtx_lock(&g_q_mtx);
    n = lfx_reg_find(event_id);
    if (!n || n->kind != LFX_EV_CALL) {
        lfx_mtx_unlock(&g_q_mtx);
        return 0;
    }
    n->replied = 1;
    lfx_cv_signal(&n->reply_cv);
    lfx_mtx_unlock(&g_q_mtx);
    return 1;
}

int lfx_event_release(int32_t event_id) {
    lfx_node* n;
    lfx_sync_init_once();
    lfx_mtx_lock(&g_q_mtx);
    n = lfx_reg_find(event_id);
    if (!n || n->kind == LFX_EV_CALL) {
        lfx_mtx_unlock(&g_q_mtx);
        return 0;
    }
    lfx_reg_remove(n);
    lfx_q_remove(n);
    lfx_mtx_unlock(&g_q_mtx);
    if (n->owns_input && n->input && g_lf.loaded) {
        g_lf.api.LF_FreeData(n->input);
    }
    lfx_cv_destroy(&n->reply_cv);
    free(n);
    return 1;
}

int lfx_events_clear(void) {
    int dropped = 0;
    lfx_node* n;
    lfx_sync_init_once();
    for (;;) {
        lfx_mtx_lock(&g_q_mtx);
        n = g_q_head;
        if (!n) { lfx_mtx_unlock(&g_q_mtx); break; }
        g_q_head = n->qnext;
        if (!g_q_head) g_q_tail = NULL;
        n->qnext = NULL;
        dropped++;
        if (n->kind == LFX_EV_CALL) {
            /* Wake the blocked trampoline; it removes itself from g_reg_head. */
            n->replied = 1;
            lfx_cv_signal(&n->reply_cv);
            lfx_mtx_unlock(&g_q_mtx);
            continue;
        }
        lfx_reg_remove(n);
        lfx_mtx_unlock(&g_q_mtx);
        if (n->owns_input && n->input && g_lf.loaded) g_lf.api.LF_FreeData(n->input);
        lfx_cv_destroy(&n->reply_cv);
        free(n);
    }
    return dropped;
}

/* ===========================================================================
 * Little-endian helpers
 * =========================================================================== */

static void lfx_put_le16(uint8_t* p, uint16_t v) { p[0] = (uint8_t)(v & 0xFF); p[1] = (uint8_t)((v >> 8) & 0xFF); }
static void lfx_put_le32(uint8_t* p, uint32_t v) { p[0] = (uint8_t)(v & 0xFF); p[1] = (uint8_t)((v >> 8) & 0xFF); p[2] = (uint8_t)((v >> 16) & 0xFF); p[3] = (uint8_t)((v >> 24) & 0xFF); }
static void lfx_put_le64(uint8_t* p, uint64_t v) {
    int i;
    for (i = 0; i < 8; i++) p[i] = (uint8_t)((v >> (8 * i)) & 0xFF);
}
static uint16_t lfx_get_le16(const uint8_t* p) { return (uint16_t)((uint16_t)p[0] | ((uint16_t)p[1] << 8)); }
static uint32_t lfx_get_le32(const uint8_t* p) {
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}
static uint64_t lfx_get_le64(const uint8_t* p) {
    uint64_t v = 0;
    int i;
    for (i = 0; i < 8; i++) v |= ((uint64_t)p[i]) << (8 * i);
    return v;
}

static int lfx_w(void* h, const void* p, int64_t n) {
    if (!g_lf.loaded || !h) return 0;
    return g_lf.api.LF_WriteBuffer(h, p, n) == n;
}
static int lfx_r(void* h, void* p, int64_t n) {
    if (!g_lf.loaded || !h) return 0;
    return g_lf.api.LF_ReadBuffer(h, p, n) == n;
}

/* ===========================================================================
 * Data handles
 * =========================================================================== */

void* lfx_data_create(const char* method_name) {
    if (!g_lf.loaded) return NULL;
    return g_lf.api.LF_CreateData(method_name ? method_name : "");
}
void* lfx_data_create_permanent(const char* method_name) {
    if (!g_lf.loaded) return NULL;
    return g_lf.api.LF_CreateData_Permanent(method_name ? method_name : "");
}
void lfx_data_free(void* hnd) {
    if (g_lf.loaded && hnd) g_lf.api.LF_FreeData(hnd);
}
void* lfx_data_buffer(void* hnd) {
    if (!g_lf.loaded || !hnd) return NULL;
    return g_lf.api.LF_GetBuffer(hnd);
}
int64_t lfx_data_write(void* hnd, const void* buf, int64_t size) {
    if (!g_lf.loaded || !hnd) return 0;
    return g_lf.api.LF_WriteBuffer(hnd, buf, size);
}
int64_t lfx_data_read(void* hnd, void* buf, int64_t size) {
    if (!g_lf.loaded || !hnd) return 0;
    return g_lf.api.LF_ReadBuffer(hnd, buf, size);
}
int64_t lfx_data_pos(void* hnd) {
    if (!g_lf.loaded || !hnd) return 0;
    return g_lf.api.LF_GetPos(hnd);
}
void lfx_data_setpos(void* hnd, int64_t pos) {
    if (g_lf.loaded && hnd) g_lf.api.LF_SetPos(hnd, pos);
}
int64_t lfx_data_size(void* hnd) {
    if (!g_lf.loaded || !hnd) return 0;
    return g_lf.api.LF_GetSize(hnd);
}
void lfx_data_setsize(void* hnd, int64_t size) {
    if (g_lf.loaded && hnd) g_lf.api.LF_SetSize(hnd, size);
}

int lfx_data_p2p_uid(void* hnd, uint8_t* out32) {
    const lfx_uid_t* u;
    if (!g_lf.loaded || !hnd || !out32) return 0;
    u = g_lf.api.LF_Get_P2P_UID(hnd);
    if (!u) { memset(out32, 0, 32); return 0; }
    memcpy(out32, u->bytes, 32);
    return 1;
}
int lfx_data_p2p_name(void* hnd, char* buf, int32_t cap) {
    const char* s;
    int n;
    if (!buf || cap <= 0) return 0;
    buf[0] = 0;
    if (!g_lf.loaded || !hnd) return 0;
    s = g_lf.api.LF_Get_P2P_Name(hnd);
    if (!s) return 0;
    n = (int)strlen(s);
    if (n > cap - 1) n = cap - 1;
    memcpy(buf, s, (size_t)n);
    buf[n] = 0;
    return n;
}

int lfx_write_i8(void* h, int32_t value) { uint8_t b = (uint8_t)(int8_t)value; return lfx_w(h, &b, 1); }
int lfx_write_u8(void* h, uint32_t value) { uint8_t b = (uint8_t)value; return lfx_w(h, &b, 1); }
int lfx_write_i16(void* h, int32_t value) { uint8_t b[2]; lfx_put_le16(b, (uint16_t)(int16_t)value); return lfx_w(h, b, 2); }
int lfx_write_u16(void* h, uint32_t value) { uint8_t b[2]; lfx_put_le16(b, (uint16_t)value); return lfx_w(h, b, 2); }
int lfx_write_i32(void* h, int32_t value) { uint8_t b[4]; lfx_put_le32(b, (uint32_t)value); return lfx_w(h, b, 4); }
int lfx_write_u32(void* h, uint32_t value) { uint8_t b[4]; lfx_put_le32(b, value); return lfx_w(h, b, 4); }
int lfx_write_i64(void* h, int64_t value) { uint8_t b[8]; lfx_put_le64(b, (uint64_t)value); return lfx_w(h, b, 8); }
int lfx_write_u64(void* h, uint64_t value) { uint8_t b[8]; lfx_put_le64(b, value); return lfx_w(h, b, 8); }
int lfx_write_f32(void* h, float value) {
    uint32_t bits;
    uint8_t b[4];
    memcpy(&bits, &value, 4);
    lfx_put_le32(b, bits);
    return lfx_w(h, b, 4);
}
int lfx_write_f64(void* h, double value) {
    uint64_t bits;
    uint8_t b[8];
    memcpy(&bits, &value, 8);
    lfx_put_le64(b, bits);
    return lfx_w(h, b, 8);
}
int lfx_write_string(void* h, const char* value) {
    size_t n = value ? strlen(value) : 0;
    uint8_t zero = 0;
    if (n > 0 && !lfx_w(h, value, (int64_t)n)) return 0;
    return lfx_w(h, &zero, 1);
}
int lfx_write_bytes_z(void* h, const void* data, int32_t len) {
    uint8_t zero = 0;
    if (len > 0 && !lfx_w(h, data, (int64_t)len)) return 0;
    return lfx_w(h, &zero, 1);
}
int lfx_write_uid(void* h, const uint8_t* uid32) {
    if (!uid32) return 0;
    return lfx_w(h, uid32, 32);
}

int lfx_read_i8(void* h, int32_t* out) {
    uint8_t b;
    if (!out || !lfx_r(h, &b, 1)) return 0;
    *out = (int32_t)(int8_t)b;
    return 1;
}
int lfx_read_u8(void* h, uint32_t* out) {
    uint8_t b;
    if (!out || !lfx_r(h, &b, 1)) return 0;
    *out = (uint32_t)b;
    return 1;
}
int lfx_read_i16(void* h, int32_t* out) {
    uint8_t b[2];
    if (!out || !lfx_r(h, b, 2)) return 0;
    *out = (int32_t)(int16_t)lfx_get_le16(b);
    return 1;
}
int lfx_read_u16(void* h, uint32_t* out) {
    uint8_t b[2];
    if (!out || !lfx_r(h, b, 2)) return 0;
    *out = (uint32_t)lfx_get_le16(b);
    return 1;
}
int lfx_read_i32(void* h, int32_t* out) {
    uint8_t b[4];
    if (!out || !lfx_r(h, b, 4)) return 0;
    *out = (int32_t)lfx_get_le32(b);
    return 1;
}
int lfx_read_u32(void* h, uint32_t* out) {
    uint8_t b[4];
    if (!out || !lfx_r(h, b, 4)) return 0;
    *out = lfx_get_le32(b);
    return 1;
}
int lfx_read_i64(void* h, int64_t* out) {
    uint8_t b[8];
    if (!out || !lfx_r(h, b, 8)) return 0;
    *out = (int64_t)lfx_get_le64(b);
    return 1;
}
int lfx_read_u64(void* h, uint64_t* out) {
    uint8_t b[8];
    if (!out || !lfx_r(h, b, 8)) return 0;
    *out = lfx_get_le64(b);
    return 1;
}
int lfx_read_f32(void* h, float* out) {
    uint8_t b[4];
    uint32_t bits;
    if (!out || !lfx_r(h, b, 4)) return 0;
    bits = lfx_get_le32(b);
    memcpy(out, &bits, 4);
    return 1;
}
int lfx_read_f64(void* h, double* out) {
    uint8_t b[8];
    uint64_t bits;
    if (!out || !lfx_r(h, b, 8)) return 0;
    bits = lfx_get_le64(b);
    memcpy(out, &bits, 8);
    return 1;
}

/* Reads one NUL-terminated byte run.  Applies the fault-tolerant contract of
 * Pascal LF_ReadString: if no NUL is found before the end of the buffer, all
 * remaining bytes are returned and the cursor is moved to size + 1.
 * Copies at most `cap` payload bytes into `buf` (may be NULL when cap == 0).
 * Returns the total payload length (may be > cap), or -1 when unloaded. */
static int64_t lfx_read_z_len(void* h, uint8_t* buf, int32_t cap) {
    int64_t payload_len = 0;
    uint8_t chunk[4096];
    if (!g_lf.loaded || !h) return -1;
    for (;;) {
        int64_t startPos = g_lf.api.LF_GetPos(h);
        int64_t total = g_lf.api.LF_GetSize(h);
        int64_t want, got, i;
        if (startPos >= total) break;
        want = total - startPos;
        if (want > (int64_t)sizeof(chunk)) want = (int64_t)sizeof(chunk);
        got = g_lf.api.LF_ReadBuffer(h, chunk, want);
        if (got <= 0) break;
        for (i = 0; i < got; i++) {
            if (chunk[i] == 0) {
                g_lf.api.LF_SetPos(h, startPos + i + 1);
                if (buf) {
                    int64_t room = (int64_t)cap - payload_len;
                    if (room > 0) {
                        int64_t take = i < room ? i : room;
                        if (take > 0) memcpy(buf + payload_len, chunk, (size_t)take);
                    }
                }
                return payload_len + i;
            }
        }
        if (buf) {
            int64_t room = (int64_t)cap - payload_len;
            if (room > 0) {
                int64_t take = got < room ? got : room;
                if (take > 0) memcpy(buf + payload_len, chunk, (size_t)take);
            }
        }
        payload_len += got;
        if (got < want) break;
        if (startPos + got >= total) {
            g_lf.api.LF_SetPos(h, total + 1);
            break;
        }
    }
    return payload_len;
}

int32_t lfx_read_string(void* h, char* buf, int32_t cap) {
    int64_t n;
    if (!buf || cap <= 0) return -1;
    n = lfx_read_z_len(h, (uint8_t*)buf, cap - 1);
    if (n < 0) { buf[0] = 0; return -1; }
    if (n > cap - 1) buf[cap - 1] = 0; else buf[n] = 0;
    return (int32_t)n;
}
int64_t lfx_read_bytes_z(void* h, void* buf, int32_t cap) {
    return lfx_read_z_len(h, (uint8_t*)buf, cap);
}
int lfx_read_uid(void* h, uint8_t* out32) {
    if (!out32) return 0;
    return lfx_r(h, out32, 32);
}
char* lfx_read_string_alloc(void* h) {
    int64_t remaining, n;
    char* buf;
    if (!g_lf.loaded || !h) return NULL;
    remaining = g_lf.api.LF_GetSize(h) - g_lf.api.LF_GetPos(h);
    if (remaining < 0) remaining = 0;
    if (remaining > 64 * 1024 * 1024) remaining = 64 * 1024 * 1024;
    buf = (char*)malloc((size_t)remaining + 1);
    if (!buf) return NULL;
    n = lfx_read_z_len(h, (uint8_t*)buf, (int32_t)remaining);
    if (n < 0) { buf[0] = 0; return buf; }
    buf[n] = 0;
    return buf;
}

/* ===========================================================================
 * Application handles / registration
 * =========================================================================== */

void* lfx_app_create(const char* app_name, const char* desc) {
    if (!g_lf.loaded) return NULL;
    return g_lf.api.LF_CreateApp(app_name ? app_name : "", desc ? desc : "");
}
void lfx_app_free(void* app) {
    if (g_lf.loaded && app) g_lf.api.LF_FreeApp(app);
}
static int32_t lfx_copy_cstr(const char* src, char* buf, int32_t cap) {
    int n;
    if (!buf || cap <= 0) return 0;
    buf[0] = 0;
    if (!src) return 0;
    n = (int)strlen(src);
    if (n > cap - 1) n = cap - 1;
    memcpy(buf, src, (size_t)n);
    buf[n] = 0;
    return n;
}
int32_t lfx_app_name(void* app, char* buf, int32_t cap) {
    if (!g_lf.loaded || !app) return 0;
    return lfx_copy_cstr(g_lf.api.LF_Get_AppName(app), buf, cap);
}
int32_t lfx_generate_app_name(char* buf, int32_t cap) {
    if (!g_lf.loaded) return 0;
    return lfx_copy_cstr(g_lf.api.LF_Generate_AppName(), buf, cap);
}
int lfx_bind_app(void* app) {
    if (!g_lf.loaded || !app) return 0;
    return g_lf.api.LF_BindApp(app);
}
int lfx_register_call(void* app, int32_t handler_id, const char* method, const char* desc) {
    if (!g_lf.loaded || !app) return 0;
    return g_lf.api.LF_RegisterCall(app, method, desc ? desc : "",
                                   (void*)(intptr_t)handler_id, lfx_tramp_call);
}
int lfx_register_notify(void* app, int32_t handler_id, const char* method, const char* desc) {
    if (!g_lf.loaded || !app) return 0;
    return g_lf.api.LF_RegisterNotify(app, method, desc ? desc : "",
                                      (void*)(intptr_t)handler_id, lfx_tramp_notify);
}
int lfx_unregister(void* app, const char* method) {
    if (!g_lf.loaded || !app) return 0;
    return g_lf.api.LF_Unregister(app, method);
}
int lfx_register_p2p_call(int32_t handler_id, const char* method, const char* desc) {
    if (!g_lf.loaded) return 0;
    return g_lf.api.LF_Register_P2P_Call(method, desc ? desc : "",
                                         (void*)(intptr_t)handler_id, lfx_tramp_call);
}
int lfx_register_p2p_notify(int32_t handler_id, const char* method, const char* desc) {
    if (!g_lf.loaded) return 0;
    return g_lf.api.LF_Register_P2P_Notify(method, desc ? desc : "",
                                           (void*)(intptr_t)handler_id, lfx_tramp_notify);
}
int lfx_unregister_p2p(const char* method) {
    if (!g_lf.loaded) return 0;
    return g_lf.api.LF_Unregister_P2P(method);
}

/* ===========================================================================
 * Framework preparation
 * =========================================================================== */

void lfx_reset_prepare(void) {
    if (g_lf.loaded) g_lf.api.LF_ResetPrepare();
}
int lfx_prepare_service(const char* listening_addr, const char* physics_addr) {
    if (!g_lf.loaded) return -1;
    return g_lf.api.LF_PrepareService(listening_addr, physics_addr);
}
int lfx_prepare_client(const char* physics_addr, void* app) {
    if (!g_lf.loaded) return -1;
    return g_lf.api.LF_PrepareClient(physics_addr, app);
}
int lfx_prepare_done(void) {
    if (!g_lf.loaded) return 0;
    return g_lf.api.LF_PrepareDone();
}
void lfx_exit_main_thread(void) {
    if (g_lf.loaded) g_lf.api.LF_ExitMainThread();
}
int lfx_check_main_thread(void) {
    if (!g_lf.loaded) return 0;
    return g_lf.api.LF_CheckMainThread();
}
void lfx_shutdown(void) {
    if (g_lf.loaded) g_lf.api.LF_Shutdown();
}

/* ===========================================================================
 * Remote invocation
 * =========================================================================== */

void* lfx_call(const char* app_name, void* param, uint64_t timeout_ms) {
    if (!g_lf.loaded) return NULL;
    return g_lf.api.LF_Call(app_name, param, timeout_ms);
}
int lfx_async_call(const char* app_name, void* param, int32_t tag) {
    if (!g_lf.loaded) return 0;
    return g_lf.api.LF_Async_Call(app_name, param, (void*)(intptr_t)tag, lfx_tramp_async);
}
int lfx_async_sequenced_call(const char* app_name, void* param, int32_t tag) {
    if (!g_lf.loaded) return 0;
    return g_lf.api.LF_Async_Sequenced_Call(app_name, param, (void*)(intptr_t)tag, lfx_tramp_async);
}
void lfx_notify(const char* app_name, void* param) {
    if (g_lf.loaded) g_lf.api.LF_Notify(app_name, param);
}
void lfx_sequenced_notify(const char* app_name, void* param) {
    if (g_lf.loaded) g_lf.api.LF_Sequenced_Notify(app_name, param);
}

static lfx_uid_t lfx_make_uid(const uint8_t* uid32) {
    lfx_uid_t u;
    memset(&u, 0, sizeof(u));
    if (uid32) memcpy(u.bytes, uid32, 32);
    return u;
}

void* lfx_uid_call(const uint8_t* uid32, void* param, uint64_t timeout_ms) {
    if (!g_lf.loaded) return NULL;
    return g_lf.api.LF_UID_Call(lfx_make_uid(uid32), param, timeout_ms);
}
int lfx_uid_async_call(const uint8_t* uid32, void* param, int32_t tag) {
    if (!g_lf.loaded) return 0;
    return g_lf.api.LF_UID_Async_Call(lfx_make_uid(uid32), param, (void*)(intptr_t)tag, lfx_tramp_async);
}
int lfx_uid_async_sequenced_call(const uint8_t* uid32, void* param, int32_t tag) {
    if (!g_lf.loaded) return 0;
    return g_lf.api.LF_UID_Async_Sequenced_Call(lfx_make_uid(uid32), param, (void*)(intptr_t)tag, lfx_tramp_async);
}
void lfx_uid_notify(const uint8_t* uid32, void* param) {
    if (g_lf.loaded) g_lf.api.LF_UID_Notify(lfx_make_uid(uid32), param);
}
void lfx_uid_sequenced_notify(const uint8_t* uid32, void* param) {
    if (g_lf.loaded) g_lf.api.LF_UID_Sequenced_Notify(lfx_make_uid(uid32), param);
}

void* lfx_p2pname_call(const char* p2p_name, void* param, uint64_t timeout_ms) {
    if (!g_lf.loaded) return NULL;
    return g_lf.api.LF_P2PNAME_Call(p2p_name, param, timeout_ms);
}
int lfx_p2pname_async_call(const char* p2p_name, void* param, int32_t tag) {
    if (!g_lf.loaded) return 0;
    return g_lf.api.LF_P2PNAME_Async_Call(p2p_name, param, (void*)(intptr_t)tag, lfx_tramp_async);
}
int lfx_p2pname_async_sequenced_call(const char* p2p_name, void* param, int32_t tag) {
    if (!g_lf.loaded) return 0;
    return g_lf.api.LF_P2PNAME_Async_Sequenced_Call(p2p_name, param, (void*)(intptr_t)tag, lfx_tramp_async);
}
void lfx_p2pname_notify(const char* p2p_name, void* param) {
    if (g_lf.loaded) g_lf.api.LF_P2PNAME_Notify(p2p_name, param);
}
void lfx_p2pname_sequenced_notify(const char* p2p_name, void* param) {
    if (g_lf.loaded) g_lf.api.LF_P2PNAME_Sequenced_Notify(p2p_name, param);
}

/* ===========================================================================
 * Queries / options / status / network events
 * =========================================================================== */

int lfx_check_app(const char* app_name) {
    if (!g_lf.loaded) return 0;
    return g_lf.api.LF_CheckApp(app_name);
}
int lfx_check_api(const char* app_name, const char* api_name) {
    if (!g_lf.loaded) return 0;
    return g_lf.api.LF_CheckApi(app_name, api_name);
}
int lfx_check_uid(const uint8_t* uid32) {
    if (!g_lf.loaded) return 0;
    return g_lf.api.LF_Check_UID(lfx_make_uid(uid32));
}
int lfx_check_uid_api(const uint8_t* uid32, const char* api_name) {
    if (!g_lf.loaded) return 0;
    return g_lf.api.LF_Check_UID_Api(lfx_make_uid(uid32), api_name);
}
int lfx_check_p2pname(const char* p2p_name) {
    if (!g_lf.loaded) return 0;
    return g_lf.api.LF_Check_P2PNAME(p2p_name);
}
int lfx_check_p2pname_api(const char* p2p_name, const char* api_name) {
    if (!g_lf.loaded) return 0;
    return g_lf.api.LF_Check_P2PNAME_Api(p2p_name, api_name);
}

void lfx_set_option(const char* option, const char* value) {
    if (g_lf.loaded) g_lf.api.LF_SetOption(option, value);
}
int32_t lfx_get_option(const char* option, char* buf, int32_t cap) {
    if (!g_lf.loaded) return 0;
    return lfx_copy_cstr(g_lf.api.LF_GetOption(option), buf, cap);
}

int lfx_status_count(void) {
    if (!g_lf.loaded) return 0;
    return g_lf.api.LF_GetStatusCount();
}
int32_t lfx_get_status(char* buf, int32_t cap) {
    if (!g_lf.loaded) return 0;
    return lfx_copy_cstr(g_lf.api.LF_GetStatus(), buf, cap);
}
void lfx_post_status(const char* status) {
    if (g_lf.loaded) g_lf.api.LF_PostStatus(status);
}

void lfx_set_network_event(int enable) {
    if (!g_lf.loaded) return;
    if (enable) {
        lfx_sync_init_once();
        g_lf.api.LF_Set_Network_Event(lfx_tramp_connect, lfx_tramp_disconnect);
    } else {
        g_lf.api.LF_Set_Network_Event(NULL, NULL);
    }
}