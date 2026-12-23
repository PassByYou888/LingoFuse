/*
 * lf_bridge.h -- flat C ABI bridge over the LingoFuse dynamic library.
 *
 * PURPOSE
 *   LingoFuse64.dll exports 59 cdecl functions, four callback prototypes and a
 *   by-value 32-byte UID struct.  Many modern languages (Lean 4, Unison, Hylo,
 *   Gleam, MoonBit, ...) have a C FFI that is either callback-hostile or that
 *   cannot reliably express a 32-byte struct passed by value.  This bridge is
 *   compiled once into a small static library per language binding and exposes
 *   a uniform, polling-based surface that any basic C FFI can call:
 *
 *     - runtime loading of LingoFuse64.dll / libLingoFuse.so through an
 *       explicit path (with LOAD_WITH_ALTERED_SEARCH_PATH on Windows so the
 *       sibling z_ipc / mimalloc DLLs resolve from the runtime directory),
 *     - all UID arguments passed as `const uint8_t*` (32 bytes),
 *     - callbacks (Call / Notify / Async / Network) are converted into a
 *       thread-safe event queue; the language polls `lfx_poll()` and answers
 *       with `lfx_event_reply()` / `lfx_event_release()`,
 *     - little-endian typed read/write helpers that reproduce the wire format
 *       contract of LingoFuse.h byte for byte.
 *
 * WIRE FORMAT CONTRACT (identical to every other LingoFuse binding)
 *   int8/uint8   : 1 byte
 *   int16/uint16 : 2 bytes, little-endian
 *   int32/uint32 : 4 bytes, little-endian
 *   int64/uint64 : 8 bytes, little-endian
 *   float32/64   : IEEE-754 little-endian
 *   string       : UTF-8 bytes followed by exactly one NUL (0x00)
 *   uid          : 32 raw bytes, no terminator
 *
 * EVENT MODEL
 *   lfx_event.kind     handler      input / output        needed action
 *   LFX_EV_CALL        handler id   TDataHnd / TDataHnd   read input, write
 *                                                          output, lfx_event_reply
 *   LFX_EV_NOTIFY      handler id   copied TDataHnd        read input,
 *                                                          lfx_event_release
 *   LFX_EV_ASYNC       async tag    copied TDataHnd        read input,
 *                                                          lfx_event_release
 *   LFX_EV_CONNECT     -           addr[]                lfx_event_release
 *   LFX_EV_DISCONNECT  -           addr[]                lfx_event_release
 *
 *   For NOTIFY / ASYNC the framework releases the original handle right after
 *   the native callback returns, so the bridge copies the payload into a fresh
 *   TDataHnd before enqueueing.  The copy is freed by lfx_event_release().
 *
 *   For CALL the native trampoline blocks the C4 worker thread until the
 *   language calls lfx_event_reply(); the input/output handles therefore stay
 *   valid for the whole time the event is queued.
 *
 * LOCAL CALL
 *   LF_LocalCall invokes a registered handler synchronously on the calling
 *   thread.  A cooperative polling bridge cannot service that from the same
 *   thread, so language bindings implementing localCall()/localNotify()
 *   dispatch directly to their own handler table (same approach as the R and
 *   Julia bindings; see their notes about LF_Call not being reentrant).
 */
#ifndef LF_BRIDGE_H_INCLUDED
#define LF_BRIDGE_H_INCLUDED

#include <stdint.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

#define LFX_BRIDGE_VERSION "1.0.0"

/* Event kinds delivered by lfx_poll(). */
#define LFX_EV_CALL        1
#define LFX_EV_NOTIFY      2
#define LFX_EV_ASYNC       3
#define LFX_EV_CONNECT     4
#define LFX_EV_DISCONNECT  5

/* Layout is fixed and plain-old-data so every FFI can mirror it. */
typedef struct lfx_event {
    int32_t  kind;          /* LFX_EV_* */
    int32_t  handler;       /* registered handler id, or async tag */
    int32_t  event_id;      /* pass to lfx_event_reply / lfx_event_release */
    int32_t  status;        /* 1 when an async result payload is present */
    void*    input;         /* TDataHnd: request payload (valid until release/reply) */
    void*    output;        /* TDataHnd: response buffer, CALL only */
    int64_t  payload_size;  /* size of the copied payload (NOTIFY / ASYNC) */
    char     addr[256];     /* NUL-terminated endpoint (CONNECT / DISCONNECT) */
} lfx_event;

/* ---------------------------------------------------------------------------
 * Library lifecycle
 * ------------------------------------------------------------------------- */
/* Loads the runtime.  path_or_dir may be a full path to the shared library,
 * a directory containing it, or NULL to search PATH / the default name.
 * Returns 1 on success, 0 on failure (see lfx_last_error). */
int         lfx_load(const char* path_or_dir);
int         lfx_loaded(void);
const char* lfx_last_error(void);
const char* lfx_version(void);
void        lfx_unload(void);
void        lfx_free(void* p);
/* Portable helpers so bindings do not need their own clock/sleep FFI. */
int64_t     lfx_now_ms(void);
void        lfx_sleep_ms(int32_t ms);

/* ---------------------------------------------------------------------------
 * Event queue
 * ------------------------------------------------------------------------- */
/* Pops one event.  timeout_ms: 0 = poll, <0 = wait forever, >0 = wait at most.
 * Returns 1 when an event was popped, 0 on timeout. */
int  lfx_poll(lfx_event* out, int32_t timeout_ms);
/* Completes a CALL event after output has been filled.  Wakes the trampoline. */
int  lfx_event_reply(int32_t event_id);
/* Releases a NOTIFY / ASYNC / CONNECT / DISCONNECT event (frees the copy). */
int  lfx_event_release(int32_t event_id);
/* Drops every queued event; used at process teardown. Returns drop count. */
int  lfx_events_clear(void);

/* ---------------------------------------------------------------------------
 * Data handles
 * ------------------------------------------------------------------------- */
void*   lfx_data_create(const char* method_name);
void*   lfx_data_create_permanent(const char* method_name);
void    lfx_data_free(void* hnd);
void*   lfx_data_buffer(void* hnd);
int64_t lfx_data_write(void* hnd, const void* buf, int64_t size);
int64_t lfx_data_read(void* hnd, void* buf, int64_t size);
int64_t lfx_data_pos(void* hnd);
void    lfx_data_setpos(void* hnd, int64_t pos);
int64_t lfx_data_size(void* hnd);
void    lfx_data_setsize(void* hnd, int64_t size);
/* Reads sender side-data (valid only for input handles of callbacks). */
int     lfx_data_p2p_uid(void* hnd, uint8_t* out32);
int     lfx_data_p2p_name(void* hnd, char* buf, int32_t cap);

/* Typed writers: return 1 on success, 0 on short write. */
int lfx_write_i8(void* h, int32_t value);
int lfx_write_u8(void* h, uint32_t value);
int lfx_write_i16(void* h, int32_t value);
int lfx_write_u16(void* h, uint32_t value);
int lfx_write_i32(void* h, int32_t value);
int lfx_write_u32(void* h, uint32_t value);
int lfx_write_i64(void* h, int64_t value);
int lfx_write_u64(void* h, uint64_t value);
int lfx_write_f32(void* h, float value);
int lfx_write_f64(void* h, double value);
int lfx_write_string(void* h, const char* value);
int lfx_write_bytes_z(void* h, const void* data, int32_t len);
int lfx_write_uid(void* h, const uint8_t* uid32);

/* Typed readers: return 1 on success, 0 on short read (out untouched on 0). */
int lfx_read_i8(void* h, int32_t* out);
int lfx_read_u8(void* h, uint32_t* out);
int lfx_read_i16(void* h, int32_t* out);
int lfx_read_u16(void* h, uint32_t* out);
int lfx_read_i32(void* h, int32_t* out);
int lfx_read_u32(void* h, uint32_t* out);
int lfx_read_i64(void* h, int64_t* out);
int lfx_read_u64(void* h, uint64_t* out);
int lfx_read_f32(void* h, float* out);
int lfx_read_f64(void* h, double* out);
/* Reads up to the first NUL, advances past it.  Copies at most cap-1 bytes and
 * NUL-terminates.  Returns the number of payload bytes read (may exceed cap-1
 * when truncated) or -1 if the handle is NULL. */
int32_t lfx_read_string(void* h, char* buf, int32_t cap);
/* Binary-safe variant: reads up to the first NUL, copies at most cap bytes.
 * Returns the total payload length; the first min(ret, cap) bytes are in buf. */
int64_t lfx_read_bytes_z(void* h, void* buf, int32_t cap);
int     lfx_read_uid(void* h, uint8_t* out32);
/* Convenience: reads one NUL-terminated string into a freshly malloc'd buffer
 * (NUL-terminated).  Free the result with lfx_free().  NULL on failure. */
char*   lfx_read_string_alloc(void* h);

/* ---------------------------------------------------------------------------
 * Application handles and registration
 * ------------------------------------------------------------------------- */
void* lfx_app_create(const char* app_name, const char* desc);
void  lfx_app_free(void* app);
int32_t lfx_app_name(void* app, char* buf, int32_t cap);
int32_t lfx_generate_app_name(char* buf, int32_t cap);
int   lfx_bind_app(void* app);

int lfx_register_call(void* app, int32_t handler_id, const char* method, const char* desc);
int lfx_register_notify(void* app, int32_t handler_id, const char* method, const char* desc);
int lfx_unregister(void* app, const char* method);
int lfx_register_p2p_call(int32_t handler_id, const char* method, const char* desc);
int lfx_register_p2p_notify(int32_t handler_id, const char* method, const char* desc);
int lfx_unregister_p2p(const char* method);

/* ---------------------------------------------------------------------------
 * Framework preparation
 * ------------------------------------------------------------------------- */
void lfx_reset_prepare(void);
int  lfx_prepare_service(const char* listening_addr, const char* physics_addr);
int  lfx_prepare_client(const char* physics_addr, void* app);
int  lfx_prepare_done(void);
void lfx_exit_main_thread(void);
int  lfx_check_main_thread(void);
void lfx_shutdown(void);

/* ---------------------------------------------------------------------------
 * Remote invocation -- app name
 * ------------------------------------------------------------------------- */
void* lfx_call(const char* app_name, void* param, uint64_t timeout_ms);
int   lfx_async_call(const char* app_name, void* param, int32_t tag);
int   lfx_async_sequenced_call(const char* app_name, void* param, int32_t tag);
void  lfx_notify(const char* app_name, void* param);
void  lfx_sequenced_notify(const char* app_name, void* param);

/* ---------------------------------------------------------------------------
 * Remote invocation -- 32-byte UID (pass pointer, never by value)
 * ------------------------------------------------------------------------- */
void* lfx_uid_call(const uint8_t* uid32, void* param, uint64_t timeout_ms);
int   lfx_uid_async_call(const uint8_t* uid32, void* param, int32_t tag);
int   lfx_uid_async_sequenced_call(const uint8_t* uid32, void* param, int32_t tag);
void  lfx_uid_notify(const uint8_t* uid32, void* param);
void  lfx_uid_sequenced_notify(const uint8_t* uid32, void* param);

/* ---------------------------------------------------------------------------
 * Remote invocation -- P2P group name
 * ------------------------------------------------------------------------- */
void* lfx_p2pname_call(const char* p2p_name, void* param, uint64_t timeout_ms);
int   lfx_p2pname_async_call(const char* p2p_name, void* param, int32_t tag);
int   lfx_p2pname_async_sequenced_call(const char* p2p_name, void* param, int32_t tag);
void  lfx_p2pname_notify(const char* p2p_name, void* param);
void  lfx_p2pname_sequenced_notify(const char* p2p_name, void* param);

/* ---------------------------------------------------------------------------
 * Queries / options / status / network events
 * ------------------------------------------------------------------------- */
int lfx_check_app(const char* app_name);
int lfx_check_api(const char* app_name, const char* api_name);
int lfx_check_uid(const uint8_t* uid32);
int lfx_check_uid_api(const uint8_t* uid32, const char* api_name);
int lfx_check_p2pname(const char* p2p_name);
int lfx_check_p2pname_api(const char* p2p_name, const char* api_name);

void    lfx_set_option(const char* option, const char* value);
int32_t lfx_get_option(const char* option, char* buf, int32_t cap);

int     lfx_status_count(void);
int32_t lfx_get_status(char* buf, int32_t cap);
void    lfx_post_status(const char* status);

void lfx_set_network_event(int enable);

#ifdef __cplusplus
}
#endif

#endif /* LF_BRIDGE_H_INCLUDED */