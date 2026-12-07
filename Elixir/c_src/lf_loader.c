/* ============================================================================
 * lf_loader.c - Run time loader for the LingoFuse native library.
 *
 * See lf_loader.h for the search order. The implementation intentionally
 * mirrors the loader used by the other LingoFuse bindings (Erlang, Go,
 * Rust, ...) so that every language behaves identically when the library
 * is missing or partially deployed:
 *
 *   - the status is sticky (a failed load is not retried on every call),
 *   - the diagnostic string is kept until the next successful load,
 *   - every required symbol is verified before the table is published,
 *   - optional symbols (LF_Get_Self_UID) degrade gracefully to NULL.
 * ========================================================================= */

#define _CRT_SECURE_NO_WARNINGS

#include "lf_loader.h"

#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#if defined(_WIN32)
#  include <windows.h>
#  define LF_MUTEX_TYPE        SRWLOCK
#  define LF_MUTEX_STATIC      SRWLOCK_INIT
#  define LF_MUTEX_LOCK(m)     AcquireSRWLockExclusive(m)
#  define LF_MUTEX_UNLOCK(m)   ReleaseSRWLockExclusive(m)
#  define LF_LIB_HANDLE        HMODULE
#  define LF_LIB_OPEN(name)    LoadLibraryA(name)
#  define LF_LIB_CLOSE(h)      FreeLibrary(h)
#  define LF_LIB_SYM(h, n)     ((void*)GetProcAddress((HMODULE)(h), (n)))
#  define LF_PATH_SEPARATOR    "\\"
#else
#  include <dlfcn.h>
#  include <pthread.h>
#  include <unistd.h>
#  define LF_MUTEX_TYPE        pthread_mutex_t
#  define LF_MUTEX_STATIC      PTHREAD_MUTEX_INITIALIZER
#  define LF_MUTEX_LOCK(m)     pthread_mutex_lock(m)
#  define LF_MUTEX_UNLOCK(m)   pthread_mutex_unlock(m)
#  define LF_LIB_HANDLE        void*
#  define LF_LIB_OPEN(name)    dlopen(name, RTLD_NOW | RTLD_GLOBAL)
#  define LF_LIB_CLOSE(h)      dlclose(h)
#  define LF_LIB_SYM(h, n)     dlsym((h), (n))
#  define LF_PATH_SEPARATOR    "/"
#endif

#define LF_PATH_MAX 1024

static LF_Bindings   g_bindings;
static LF_LIB_HANDLE g_lib_handle  = NULL;
static int           g_loaded      = 0;   /* 0 = never tried, 1 = ok, -1 = failed */
static LF_LoadStatus g_status      = LF_LOAD_NOT_LOADED;
static char          g_error[512];
static char          g_platform[64];
static char          g_loaded_path[LF_PATH_MAX];
static char          g_module_dir[LF_PATH_MAX];
static LF_MUTEX_TYPE g_mutex = LF_MUTEX_STATIC;

static const char* detect_platform(void) {
#if defined(_WIN32) && defined(_WIN64)
    return "Windows 64-bit";
#elif defined(_WIN32)
    return "Windows 32-bit";
#elif defined(__APPLE__)
    return "macOS";
#elif defined(__linux__) && defined(__x86_64__)
    return "Linux x86_64";
#elif defined(__linux__) && defined(__aarch64__)
    return "Linux aarch64";
#elif defined(__linux__)
    return "Linux";
#elif defined(__FreeBSD__)
    return "FreeBSD";
#else
    return "Unknown";
#endif
}

static const char* platform_library_name(void) {
#if defined(_WIN32) && defined(_WIN64)
    return "LingoFuse64.dll";
#elif defined(_WIN32)
    return "LingoFuse32.dll";
#elif defined(__APPLE__)
    return "liblingofuse.dylib";
#else
    return "liblingofuse.so";
#endif
}

/* Resolve one REQUIRED export. On failure it records the diagnostic and
 * returns 0 so that resolve_all_symbols() can abort the whole load. */
#define LF_RESOLVE(field, c_name)                                            \
    do {                                                                     \
        void* p_ = LF_LIB_SYM(g_lib_handle, c_name);                         \
        if (p_ == NULL) {                                                    \
            snprintf(g_error, sizeof(g_error),                               \
                     "required symbol not found: %s", c_name);               \
            g_status = LF_LOAD_SYM_MISSING;                                  \
            return 0;                                                        \
        }                                                                    \
        memcpy(&g_bindings.field, &p_, sizeof(p_));                          \
    } while (0)

/* Resolve an OPTIONAL export. Absent symbols stay NULL and callers must
 * feature-test the function pointer before using it. */
#define LF_RESOLVE_OPTIONAL(field, c_name)                                   \
    do {                                                                     \
        void* p_ = LF_LIB_SYM(g_lib_handle, c_name);                         \
        if (p_ != NULL) {                                                    \
            memcpy(&g_bindings.field, &p_, sizeof(p_));                      \
        }                                                                    \
    } while (0)

static int resolve_all_symbols(void) {
    memset(&g_bindings, 0, sizeof(g_bindings));

    LF_RESOLVE(LF_CreateData,             "LF_CreateData");
    LF_RESOLVE(LF_CreateData_Permanent,   "LF_CreateData_Permanent");
    LF_RESOLVE(LF_FreeData,               "LF_FreeData");
    LF_RESOLVE(LF_GetBuffer,              "LF_GetBuffer");
    LF_RESOLVE(LF_WriteBuffer,            "LF_WriteBuffer");
    LF_RESOLVE(LF_ReadBuffer,             "LF_ReadBuffer");
    LF_RESOLVE(LF_GetPos,                 "LF_GetPos");
    LF_RESOLVE(LF_SetPos,                 "LF_SetPos");
    LF_RESOLVE(LF_GetSize,                "LF_GetSize");
    LF_RESOLVE(LF_SetSize,                "LF_SetSize");
    LF_RESOLVE(LF_Get_P2P_UID,            "LF_Get_P2P_UID");
    LF_RESOLVE(LF_Get_P2P_Name,           "LF_Get_P2P_Name");

    LF_RESOLVE(LF_CreateApp,              "LF_CreateApp");
    LF_RESOLVE(LF_FreeApp,                "LF_FreeApp");
    LF_RESOLVE(LF_Generate_AppName,       "LF_Generate_AppName");
    LF_RESOLVE(LF_Get_AppName,            "LF_Get_AppName");
    LF_RESOLVE(LF_BindApp,                "LF_BindApp");

    LF_RESOLVE(LF_RegisterCall,           "LF_RegisterCall");
    LF_RESOLVE(LF_RegisterNotify,         "LF_RegisterNotify");
    LF_RESOLVE(LF_Unregister,             "LF_Unregister");

    LF_RESOLVE(LF_Register_P2P_Call,      "LF_Register_P2P_Call");
    LF_RESOLVE(LF_Register_P2P_Notify,    "LF_Register_P2P_Notify");
    LF_RESOLVE(LF_Unregister_P2P,         "LF_Unregister_P2P");

    LF_RESOLVE(LF_LocalCall,              "LF_LocalCall");
    LF_RESOLVE(LF_LocalNotify,            "LF_LocalNotify");

    LF_RESOLVE(LF_ResetPrepare,           "LF_ResetPrepare");
    LF_RESOLVE(LF_PrepareService,         "LF_PrepareService");
    LF_RESOLVE(LF_PrepareClient,          "LF_PrepareClient");
    LF_RESOLVE(LF_PrepareDone,            "LF_PrepareDone");
    LF_RESOLVE(LF_ExitMainThread,         "LF_ExitMainThread");

    LF_RESOLVE(LF_Call,                   "LF_Call");
    LF_RESOLVE(LF_Async_Call,             "LF_Async_Call");
    LF_RESOLVE(LF_Async_Sequenced_Call,   "LF_Async_Sequenced_Call");
    LF_RESOLVE(LF_Notify,                 "LF_Notify");
    LF_RESOLVE(LF_Sequenced_Notify,       "LF_Sequenced_Notify");

    LF_RESOLVE(LF_UID_Call,               "LF_UID_Call");
    LF_RESOLVE(LF_UID_Async_Call,         "LF_UID_Async_Call");
    LF_RESOLVE(LF_UID_Async_Sequenced_Call, "LF_UID_Async_Sequenced_Call");
    LF_RESOLVE(LF_UID_Notify,             "LF_UID_Notify");
    LF_RESOLVE(LF_UID_Sequenced_Notify,   "LF_UID_Sequenced_Notify");

    LF_RESOLVE(LF_P2PNAME_Call,           "LF_P2PNAME_Call");
    LF_RESOLVE(LF_P2PNAME_Async_Call,     "LF_P2PNAME_Async_Call");
    LF_RESOLVE(LF_P2PNAME_Async_Sequenced_Call, "LF_P2PNAME_Async_Sequenced_Call");
    LF_RESOLVE(LF_P2PNAME_Notify,         "LF_P2PNAME_Notify");
    LF_RESOLVE(LF_P2PNAME_Sequenced_Notify, "LF_P2PNAME_Sequenced_Notify");

    LF_RESOLVE(LF_CheckMainThread,        "LF_CheckMainThread");
    LF_RESOLVE(LF_CheckApp,               "LF_CheckApp");
    LF_RESOLVE(LF_CheckApi,               "LF_CheckApi");
    LF_RESOLVE(LF_Check_UID,              "LF_Check_UID");
    LF_RESOLVE(LF_Check_UID_Api,          "LF_Check_UID_Api");
    LF_RESOLVE(LF_Check_P2PNAME,          "LF_Check_P2PNAME");
    LF_RESOLVE(LF_Check_P2PNAME_Api,      "LF_Check_P2PNAME_Api");

    LF_RESOLVE(LF_SetOption,              "LF_SetOption");
    LF_RESOLVE(LF_GetOption,              "LF_GetOption");

    LF_RESOLVE(LF_GetStatusCount,         "LF_GetStatusCount");
    LF_RESOLVE(LF_GetStatus,              "LF_GetStatus");
    LF_RESOLVE(LF_PostStatus,             "LF_PostStatus");

    LF_RESOLVE(LF_Set_Network_Event,      "LF_Set_Network_Event");

    LF_RESOLVE(LF_Shutdown,               "LF_Shutdown");

    LF_RESOLVE_OPTIONAL(LF_Get_Self_UID,  "LF_Get_Self_UID");

    return 1;
}

#undef LF_RESOLVE
#undef LF_RESOLVE_OPTIONAL

/* Copies "dir" + separator + "name" into out. Returns 0 on overflow. */
static int join_path(char* out, size_t out_size, const char* dir, const char* name) {
    size_t d = strlen(dir);
    size_t s = strlen(LF_PATH_SEPARATOR);
    size_t n = strlen(name);
    if (d + s + n + 1 > out_size) {
        return 0;
    }
    memcpy(out, dir, d);
    memcpy(out + d, LF_PATH_SEPARATOR, s);
    memcpy(out + d + s, name, n + 1);
    return 1;
}

/* Records the absolute file name of the module we just opened.
 *
 * LoadLibrary/dlopen accept a bare file name (resolved through PATH or the
 * loader path), so the string we passed in does not necessarily identify the
 * file that actually got mapped. Reporting the bare name would make
 * diagnostics useless ("which LingoFuse64.dll is this process using?"), so we
 * ask the operating system for the module file name and fall back to the
 * caller supplied string only when the query fails. */
static void resolve_loaded_path(const char* requested) {
#if defined(_WIN32)
    char full[LF_PATH_MAX];
    DWORD n = GetModuleFileNameA(g_lib_handle, full, (DWORD)sizeof(full));
    if (n > 0 && n < (DWORD)sizeof(full)) {
        snprintf(g_loaded_path, sizeof(g_loaded_path), "%s", full);
        return;
    }
#else
    char resolved[LF_PATH_MAX];
    if (realpath(requested, resolved) != NULL) {
        snprintf(g_loaded_path, sizeof(g_loaded_path), "%s", resolved);
        return;
    }
#endif
    snprintf(g_loaded_path, sizeof(g_loaded_path), "%s", requested);
}

static int try_path(const char* path) {
    g_lib_handle = LF_LIB_OPEN(path);
    if (g_lib_handle != NULL) {
        resolve_loaded_path(path);
        return 1;
    }
    return 0;
}

static void current_dir(char* out, size_t out_size) {
    out[0] = '\0';
#if defined(_WIN32)
    {
        DWORD n = GetCurrentDirectoryA((DWORD)out_size, out);
        if (n == 0 || n >= (DWORD)out_size) {
            out[0] = '\0';
        }
    }
#else
    if (getcwd(out, out_size) == NULL) {
        out[0] = '\0';
    }
#endif
}

static int try_open_library(void) {
    const char* name = platform_library_name();
    char buf[LF_PATH_MAX];
    const char* env;

    /* 1. explicit full path */
    env = getenv("LINGOFUSE_LIB");
    if (env != NULL && env[0] != '\0') {
        if (try_path(env)) {
            return 1;
        }
    }

    /* 2. explicit directory */
    env = getenv("LINGOFUSE_LIB_DIR");
    if (env != NULL && env[0] != '\0') {
        if (join_path(buf, sizeof(buf), env, name) && try_path(buf)) {
            return 1;
        }
    }

    /* 3. directory that contains this NIF image (normally priv/) */
    if (g_module_dir[0] != '\0') {
        if (join_path(buf, sizeof(buf), g_module_dir, name) && try_path(buf)) {
            return 1;
        }
    }

    /* 4. current working directory */
    current_dir(buf, sizeof(buf));
    if (buf[0] != '\0') {
        char full[LF_PATH_MAX];
        if (join_path(full, sizeof(full), buf, name) && try_path(full)) {
            return 1;
        }
    }

    /* 5. platform search path */
    if (try_path(name)) {
        return 1;
    }

#if defined(_WIN32)
    snprintf(g_error, sizeof(g_error),
             "cannot load '%s' (searched LINGOFUSE_LIB, LINGOFUSE_LIB_DIR, "
             "the NIF directory, the current directory and PATH; "
             "GetLastError=%lu)",
             name, (unsigned long)GetLastError());
#else
    snprintf(g_error, sizeof(g_error),
             "cannot load '%s' (searched LINGOFUSE_LIB, LINGOFUSE_LIB_DIR, "
             "the NIF directory, the current directory and the loader path; "
             "%s)",
             name, dlerror());
#endif
    g_status = LF_LOAD_LIB_MISSING;
    return 0;
}

/* Determines the directory of the loaded NIF image, used as search hint. */
static void discover_module_dir(void) {
    if (g_module_dir[0] != '\0') {
        return;
    }
#if defined(_WIN32)
    {
        HMODULE mod = NULL;
        char path[LF_PATH_MAX];
        DWORD n;
        if (!GetModuleHandleExA(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS |
                                GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
                                (LPCSTR)(const void*)&discover_module_dir,
                                &mod)) {
            return;
        }
        n = GetModuleFileNameA(mod, path, (DWORD)sizeof(path));
        if (n == 0 || n >= (DWORD)sizeof(path)) {
            return;
        }
        while (n > 0 && path[n - 1] != '\\' && path[n - 1] != '/') {
            --n;
        }
        if (n > 0) {
            path[n - 1] = '\0';
            snprintf(g_module_dir, sizeof(g_module_dir), "%s", path);
        }
    }
#else
    {
        Dl_info info;
        if (dladdr((const void*)&discover_module_dir, &info) != 0 &&
            info.dli_fname != NULL) {
            char path[LF_PATH_MAX];
            snprintf(path, sizeof(path), "%s", info.dli_fname);
            char* slash = strrchr(path, '/');
            if (slash != NULL) {
                *slash = '\0';
                snprintf(g_module_dir, sizeof(g_module_dir), "%s", path);
            }
        }
    }
#endif
}

void lf_loader_set_module_dir(const char* dir) {
    if (dir == NULL) {
        return;
    }
    LF_MUTEX_LOCK(&g_mutex);
    snprintf(g_module_dir, sizeof(g_module_dir), "%s", dir);
    LF_MUTEX_UNLOCK(&g_mutex);
}

LF_LoadStatus lf_loader_ensure_loaded(void) {
    LF_LoadStatus result;

    if (g_loaded == 1) {
        return LF_LOAD_OK;
    }
    if (g_loaded == -1) {
        return g_status;
    }

    LF_MUTEX_LOCK(&g_mutex);

    if (g_loaded == 1) {
        LF_MUTEX_UNLOCK(&g_mutex);
        return LF_LOAD_OK;
    }
    if (g_loaded == -1) {
        result = g_status;
        LF_MUTEX_UNLOCK(&g_mutex);
        return result;
    }

    if (g_platform[0] == '\0') {
        snprintf(g_platform, sizeof(g_platform), "%s", detect_platform());
    }

    discover_module_dir();

    if (!try_open_library()) {
        g_loaded = -1;
        result = g_status;
        LF_MUTEX_UNLOCK(&g_mutex);
        return result;
    }

    if (!resolve_all_symbols()) {
        LF_LIB_CLOSE(g_lib_handle);
        g_lib_handle = NULL;
        g_loaded_path[0] = '\0';
        g_loaded = -1;
        result = g_status;
        LF_MUTEX_UNLOCK(&g_mutex);
        return result;
    }

    g_loaded = 1;
    g_status = LF_LOAD_OK;
    g_error[0] = '\0';
    LF_MUTEX_UNLOCK(&g_mutex);
    return LF_LOAD_OK;
}

const LF_Bindings* lf_loader_get(void) {
    if (g_loaded != 1) {
        return NULL;
    }
    return &g_bindings;
}

const char* lf_loader_last_error(void) {
    return g_error;
}

const char* lf_loader_platform(void) {
    if (g_platform[0] == '\0') {
        return detect_platform();
    }
    return g_platform;
}

const char* lf_loader_expected_file_name(void) {
    return platform_library_name();
}

const char* lf_loader_loaded_path(void) {
    return g_loaded_path;
}
