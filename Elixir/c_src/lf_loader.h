/* ============================================================================
 * lf_loader.h - Run time loader for the LingoFuse native library.
 *
 * The Elixir binding never links against LingoFuse at build time. Instead
 * the NIF resolves the 59 required exports (plus LF_Get_Self_UID when the
 * build provides it) with LoadLibrary/GetProcAddress or dlopen/dlsym.
 *
 * Search order (first hit wins):
 *   1. LINGOFUSE_LIB          - explicit full path to the library file
 *   2. LINGOFUSE_LIB_DIR      - directory that contains the library file
 *   3. the directory of this NIF itself (normally <app>/priv)
 *   4. the current working directory
 *   5. the platform search path (PATH / LD_LIBRARY_PATH / DYLD_*)
 *
 * This keeps the binding relocatable: copy the whole project anywhere and
 * it still finds the library that sits next to it.
 * ========================================================================= */

#ifndef LF_LOADER_H
#define LF_LOADER_H

#include "lf_bindings.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef enum LF_LoadStatus {
    LF_LOAD_NOT_LOADED = 0,
    LF_LOAD_OK         = 1,
    LF_LOAD_LIB_MISSING = 2,
    LF_LOAD_SYM_MISSING = 3
} LF_LoadStatus;

/*
 * Loads the library and resolves every symbol exactly once.
 * Thread safe; repeated calls are cheap. On failure the returned status is
 * sticky and lf_loader_last_error() explains what went wrong.
 */
LF_LoadStatus lf_loader_ensure_loaded(void);

/* Table of resolved exports, or NULL when the library is not loaded. */
const LF_Bindings* lf_loader_get(void);

/* Human readable diagnostic of the last failure (never NULL). */
const char* lf_loader_last_error(void);

/* Platform label, e.g. "Windows 64-bit". */
const char* lf_loader_platform(void);

/* File name the loader looks for on this platform. */
const char* lf_loader_expected_file_name(void);

/*
 * Absolute path of the library that was actually loaded, or "" when the
 * library comes from the platform search path. Used by the Elixir layer
 * for diagnostics only.
 */
const char* lf_loader_loaded_path(void);

/*
 * Registers the absolute directory that contains this NIF image so the
 * loader can look for the library next to it. Must be called from the
 * NIF load callback, before the first lf_loader_ensure_loaded() call.
 */
void lf_loader_set_module_dir(const char* dir);

#ifdef __cplusplus
}
#endif

#endif /* LF_LOADER_H */
