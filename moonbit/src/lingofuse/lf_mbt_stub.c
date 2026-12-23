/*
 * lf_mbt_stub.c -- MoonBit-facing adapter around lf_bridge.c.
 *
 * MoonBit's C FFI only passes scalars and MoonBit objects (String / Bytes)
 * reliably, while LingoFuse works with opaque handles, C strings and 32-byte
 * UIDs.  This file converts between the two worlds:
 *   - MoonBit String <-> NUL-terminated UTF-8 C strings,
 *   - MoonBit Bytes <-> raw buffers / 32-byte UIDs,
 *   - heap-allocated lfx_event snapshots exposed as Int64 pointers so the
 *     MoonBit side never has to mirror the C struct layout,
 *   - a "last read ok" flag replacing pointer out-parameters.
 *
 * No LingoFuse logic lives here; every function forwards to lf_bridge.h.
 */
#define _CRT_SECURE_NO_WARNINGS

#include <moonbit.h>
#include "lf_bridge.h"

#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#if defined(_WIN32)
#  include <windows.h>
#endif

/* ---------------------------------------------------------------------------
 * UTF-8 <-> MoonBit String helpers
 * ------------------------------------------------------------------------- */

static char* mbt_to_utf8(moonbit_string_t s) {
    int32_t len = s ? Moonbit_array_length(s) : 0;
    if (len <= 0) {
        char* empty = (char*)malloc(1);
        if (empty) empty[0] = 0;
        return empty;
    }
#if defined(_WIN32)
    {
        int need = WideCharToMultiByte(CP_UTF8, 0, (const wchar_t*)s, (int)len,
                                       NULL, 0, NULL, NULL);
        char* out;
        if (need < 0) need = 0;
        out = (char*)malloc((size_t)need + 1);
        if (!out) return NULL;
        if (need > 0) {
            WideCharToMultiByte(CP_UTF8, 0, (const wchar_t*)s, (int)len,
                                out, need, NULL, NULL);
        }
        out[need] = 0;
        return out;
    }
#else
    {
        /* Plain ASCII fallback for non-Windows hosts. */
        char* out = (char*)malloc((size_t)len + 1);
        int32_t i;
        if (!out) return NULL;
        for (i = 0; i < len; i++) out[i] = (char)(s[i] & 0xFF);
        out[len] = 0;
        return out;
    }
#endif
}

static moonbit_string_t mbt_from_utf8(const char* s) {
    if (!s) s = "";
#if defined(_WIN32)
    {
        int len = MultiByteToWideChar(CP_UTF8, 0, s, (int)strlen(s), NULL, 0);
        moonbit_string_t out;
        if (len < 0) len = 0;
        out = moonbit_make_string_raw(len);
        if (len > 0) {
            MultiByteToWideChar(CP_UTF8, 0, s, (int)strlen(s),
                                (wchar_t*)out, len);
        }
        return out;
    }
#else
    {
        int len = (int)strlen(s);
        moonbit_string_t out = moonbit_make_string_raw(len);
        int i;
        for (i = 0; i < len; i++) out[i] = (uint16_t)(unsigned char)s[i];
        return out;
    }
#endif
}

static int32_t mbt_bytes_len(moonbit_bytes_t b) {
    return b ? Moonbit_array_length(b) : 0;
}

static moonbit_bytes_t mbt_bytes_from(const void* src, int32_t len) {
    moonbit_bytes_t out;
    if (len < 0) len = 0;
    out = moonbit_make_bytes_raw(len);
    if (len > 0 && src) memcpy(out, src, (size_t)len);
    return out;
}

/* ---------------------------------------------------------------------------
 * Library lifecycle and helpers
 * ------------------------------------------------------------------------- */

MOONBIT_FFI_EXPORT moonbit_string_t lf_mbt_bridge_version(void) {
    return mbt_from_utf8(LFX_BRIDGE_VERSION);
}

MOONBIT_FFI_EXPORT int32_t lf_mbt_load(moonbit_string_t path) {
    char* u = mbt_to_utf8(path);
    int rc;
    if (!u) return 0;
    rc = lfx_load(u);
    free(u);
    return rc;
}

MOONBIT_FFI_EXPORT int32_t lf_mbt_loaded(void) {
    return lfx_loaded();
}

MOONBIT_FFI_EXPORT moonbit_string_t lf_mbt_last_error(void) {
    return mbt_from_utf8(lfx_last_error());
}

MOONBIT_FFI_EXPORT moonbit_string_t lf_mbt_version(void) {
    return mbt_from_utf8(lfx_version());
}

MOONBIT_FFI_EXPORT void lf_mbt_unload(void) {
    lfx_unload();
}

MOONBIT_FFI_EXPORT int64_t lf_mbt_now_ms(void) {
    return lfx_now_ms();
}

MOONBIT_FFI_EXPORT void lf_mbt_sleep_ms(int32_t ms) {
    lfx_sleep_ms(ms);
}

/* ---------------------------------------------------------------------------
 * Event queue
 * ------------------------------------------------------------------------- */

MOONBIT_FFI_EXPORT int64_t lf_mbt_poll(int32_t timeout_ms) {
    lfx_event* ev = (lfx_event*)malloc(sizeof(lfx_event));
    if (!ev) return 0;
    memset(ev, 0, sizeof(*ev));
    if (!lfx_poll(ev, timeout_ms)) {
        free(ev);
        return 0;
    }
    return (int64_t)(intptr_t)ev;
}

static lfx_event* mbt_ev(int64_t p) {
    return (lfx_event*)(intptr_t)p;
}

MOONBIT_FFI_EXPORT int32_t lf_mbt_ev_kind(int64_t p) {
    lfx_event* e = mbt_ev(p);
    return e ? (int32_t)e->kind : 0;
}

MOONBIT_FFI_EXPORT int32_t lf_mbt_ev_handler(int64_t p) {
    lfx_event* e = mbt_ev(p);
    return e ? (int32_t)e->handler : 0;
}

MOONBIT_FFI_EXPORT int32_t lf_mbt_ev_id(int64_t p) {
    lfx_event* e = mbt_ev(p);
    return e ? e->event_id : 0;
}

MOONBIT_FFI_EXPORT int32_t lf_mbt_ev_status(int64_t p) {
    lfx_event* e = mbt_ev(p);
    return e ? e->status : 0;
}

MOONBIT_FFI_EXPORT int64_t lf_mbt_ev_input(int64_t p) {
    lfx_event* e = mbt_ev(p);
    return e ? (int64_t)(intptr_t)e->input : 0;
}

MOONBIT_FFI_EXPORT int64_t lf_mbt_ev_output(int64_t p) {
    lfx_event* e = mbt_ev(p);
    return e ? (int64_t)(intptr_t)e->output : 0;
}

MOONBIT_FFI_EXPORT int64_t lf_mbt_ev_payload_size(int64_t p) {
    lfx_event* e = mbt_ev(p);
    return e ? e->payload_size : 0;
}

MOONBIT_FFI_EXPORT moonbit_string_t lf_mbt_ev_addr(int64_t p) {
    lfx_event* e = mbt_ev(p);
    if (!e) return mbt_from_utf8("");
    return mbt_from_utf8(e->addr);
}

MOONBIT_FFI_EXPORT void lf_mbt_ev_free(int64_t p) {
    lfx_event* e = mbt_ev(p);
    if (e) free(e);
}

MOONBIT_FFI_EXPORT int32_t lf_mbt_event_reply(int32_t event_id) {
    return lfx_event_reply(event_id);
}

MOONBIT_FFI_EXPORT int32_t lf_mbt_event_release(int32_t event_id) {
    return lfx_event_release(event_id);
}

MOONBIT_FFI_EXPORT int32_t lf_mbt_events_clear(void) {
    return lfx_events_clear();
}

/* ---------------------------------------------------------------------------
 * Data handles
 * ------------------------------------------------------------------------- */

static void* mbt_h(int64_t h) {
    return (void*)(intptr_t)h;
}

MOONBIT_FFI_EXPORT int64_t lf_mbt_data_create(moonbit_string_t method) {
    char* u = mbt_to_utf8(method);
    void* h;
    if (!u) return 0;
    h = lfx_data_create(u);
    free(u);
    return (int64_t)(intptr_t)h;
}

MOONBIT_FFI_EXPORT int64_t lf_mbt_data_create_permanent(moonbit_string_t method) {
    char* u = mbt_to_utf8(method);
    void* h;
    if (!u) return 0;
    h = lfx_data_create_permanent(u);
    free(u);
    return (int64_t)(intptr_t)h;
}

MOONBIT_FFI_EXPORT void lf_mbt_data_free(int64_t h) {
    lfx_data_free(mbt_h(h));
}

MOONBIT_FFI_EXPORT int64_t lf_mbt_data_buffer(int64_t h) {
    return (int64_t)(intptr_t)lfx_data_buffer(mbt_h(h));
}

MOONBIT_FFI_EXPORT int64_t lf_mbt_data_write(int64_t h, moonbit_bytes_t data) {
    int32_t len = mbt_bytes_len(data);
    return lfx_data_write(mbt_h(h), data, (int64_t)len);
}

MOONBIT_FFI_EXPORT moonbit_bytes_t lf_mbt_data_read(int64_t h, int32_t size) {
    if (size < 0) size = 0;
    if (size == 0) return mbt_bytes_from(NULL, 0);
    {
        uint8_t* tmp = (uint8_t*)malloc((size_t)size);
        int64_t n;
        moonbit_bytes_t out;
        if (!tmp) return mbt_bytes_from(NULL, 0);
        n = lfx_data_read(mbt_h(h), tmp, (int64_t)size);
        if (n < 0) n = 0;
        if (n > size) n = size;
        out = mbt_bytes_from(tmp, (int32_t)n);
        free(tmp);
        return out;
    }
}

MOONBIT_FFI_EXPORT int64_t lf_mbt_data_pos(int64_t h) {
    return lfx_data_pos(mbt_h(h));
}

MOONBIT_FFI_EXPORT void lf_mbt_data_setpos(int64_t h, int64_t pos) {
    lfx_data_setpos(mbt_h(h), pos);
}

MOONBIT_FFI_EXPORT int64_t lf_mbt_data_size(int64_t h) {
    return lfx_data_size(mbt_h(h));
}

MOONBIT_FFI_EXPORT void lf_mbt_data_setsize(int64_t h, int64_t size) {
    lfx_data_setsize(mbt_h(h), size);
}

MOONBIT_FFI_EXPORT moonbit_bytes_t lf_mbt_data_p2p_uid(int64_t h) {
    uint8_t uid[32];
    memset(uid, 0, sizeof(uid));
    if (!lfx_data_p2p_uid(mbt_h(h), uid)) return mbt_bytes_from(NULL, 0);
    return mbt_bytes_from(uid, 32);
}

MOONBIT_FFI_EXPORT moonbit_string_t lf_mbt_data_p2p_name(int64_t h) {
    char buf[256];
    buf[0] = 0;
    lfx_data_p2p_name(mbt_h(h), buf, (int32_t)sizeof(buf));
    return mbt_from_utf8(buf);
}

/* --- typed writers -------------------------------------------------------- */

MOONBIT_FFI_EXPORT int32_t lf_mbt_write_i8(int64_t h, int32_t v) {
    return lfx_write_i8(mbt_h(h), v) == 1;
}
MOONBIT_FFI_EXPORT int32_t lf_mbt_write_u8(int64_t h, int32_t v) {
    return lfx_write_u8(mbt_h(h), (uint32_t)v) == 1;
}
MOONBIT_FFI_EXPORT int32_t lf_mbt_write_i16(int64_t h, int32_t v) {
    return lfx_write_i16(mbt_h(h), v) == 1;
}
MOONBIT_FFI_EXPORT int32_t lf_mbt_write_u16(int64_t h, int32_t v) {
    return lfx_write_u16(mbt_h(h), (uint32_t)v) == 1;
}
MOONBIT_FFI_EXPORT int32_t lf_mbt_write_i32(int64_t h, int32_t v) {
    return lfx_write_i32(mbt_h(h), v) == 1;
}
MOONBIT_FFI_EXPORT int32_t lf_mbt_write_u32(int64_t h, int32_t v) {
    return lfx_write_u32(mbt_h(h), (uint32_t)v) == 1;
}
MOONBIT_FFI_EXPORT int32_t lf_mbt_write_i64(int64_t h, int64_t v) {
    return lfx_write_i64(mbt_h(h), v) == 1;
}
MOONBIT_FFI_EXPORT int32_t lf_mbt_write_u64(int64_t h, int64_t v) {
    return lfx_write_u64(mbt_h(h), (uint64_t)v) == 1;
}
MOONBIT_FFI_EXPORT int32_t lf_mbt_write_f32(int64_t h, double v) {
    return lfx_write_f32(mbt_h(h), (float)v) == 1;
}
MOONBIT_FFI_EXPORT int32_t lf_mbt_write_f64(int64_t h, double v) {
    return lfx_write_f64(mbt_h(h), v) == 1;
}
MOONBIT_FFI_EXPORT int32_t lf_mbt_write_string(int64_t h, moonbit_string_t v) {
    char* u = mbt_to_utf8(v);
    int rc;
    if (!u) return 0;
    rc = lfx_write_string(mbt_h(h), u) == 1;
    free(u);
    return rc;
}
MOONBIT_FFI_EXPORT int32_t lf_mbt_write_bytes_z(int64_t h, moonbit_bytes_t data) {
    return lfx_write_bytes_z(mbt_h(h), data, mbt_bytes_len(data)) == 1;
}
MOONBIT_FFI_EXPORT int32_t lf_mbt_write_uid(int64_t h, moonbit_bytes_t uid) {
    if (mbt_bytes_len(uid) != 32) return 0;
    return lfx_write_uid(mbt_h(h), uid) == 1;
}

/* --- typed readers -------------------------------------------------------- */

static int32_t g_mbt_read_ok = 1;

MOONBIT_FFI_EXPORT int32_t lf_mbt_last_read_ok(void) {
    return g_mbt_read_ok;
}

MOONBIT_FFI_EXPORT int32_t lf_mbt_read_i8(int64_t h) {
    int32_t v = 0;
    g_mbt_read_ok = lfx_read_i8(mbt_h(h), &v) == 1;
    return v;
}
MOONBIT_FFI_EXPORT int32_t lf_mbt_read_u8(int64_t h) {
    uint32_t v = 0;
    g_mbt_read_ok = lfx_read_u8(mbt_h(h), &v) == 1;
    return (int32_t)v;
}
MOONBIT_FFI_EXPORT int32_t lf_mbt_read_i16(int64_t h) {
    int32_t v = 0;
    g_mbt_read_ok = lfx_read_i16(mbt_h(h), &v) == 1;
    return v;
}
MOONBIT_FFI_EXPORT int32_t lf_mbt_read_u16(int64_t h) {
    uint32_t v = 0;
    g_mbt_read_ok = lfx_read_u16(mbt_h(h), &v) == 1;
    return (int32_t)v;
}
MOONBIT_FFI_EXPORT int32_t lf_mbt_read_i32(int64_t h) {
    int32_t v = 0;
    g_mbt_read_ok = lfx_read_i32(mbt_h(h), &v) == 1;
    return v;
}
MOONBIT_FFI_EXPORT int32_t lf_mbt_read_u32(int64_t h) {
    uint32_t v = 0;
    g_mbt_read_ok = lfx_read_u32(mbt_h(h), &v) == 1;
    return (int32_t)v;
}
MOONBIT_FFI_EXPORT int64_t lf_mbt_read_i64(int64_t h) {
    int64_t v = 0;
    g_mbt_read_ok = lfx_read_i64(mbt_h(h), &v) == 1;
    return v;
}
MOONBIT_FFI_EXPORT int64_t lf_mbt_read_u64(int64_t h) {
    uint64_t v = 0;
    g_mbt_read_ok = lfx_read_u64(mbt_h(h), &v) == 1;
    return (int64_t)v;
}
MOONBIT_FFI_EXPORT double lf_mbt_read_f32(int64_t h) {
    float v = 0.0f;
    g_mbt_read_ok = lfx_read_f32(mbt_h(h), &v) == 1;
    return (double)v;
}
MOONBIT_FFI_EXPORT double lf_mbt_read_f64(int64_t h) {
    double v = 0.0;
    g_mbt_read_ok = lfx_read_f64(mbt_h(h), &v) == 1;
    return v;
}
MOONBIT_FFI_EXPORT moonbit_string_t lf_mbt_read_string(int64_t h) {
    char* s = lfx_read_string_alloc(mbt_h(h));
    moonbit_string_t out;
    if (!s) {
        g_mbt_read_ok = 0;
        return mbt_from_utf8("");
    }
    g_mbt_read_ok = 1;
    out = mbt_from_utf8(s);
    lfx_free(s);
    return out;
}
MOONBIT_FFI_EXPORT moonbit_bytes_t lf_mbt_read_bytes_z(int64_t h) {
    void* raw = mbt_h(h);
    int64_t remaining = lfx_data_size(raw) - lfx_data_pos(raw);
    uint8_t* tmp;
    int64_t n;
    moonbit_bytes_t out;
    if (remaining < 0) remaining = 0;
    if (remaining > 64 * 1024 * 1024) remaining = 64 * 1024 * 1024;
    tmp = (uint8_t*)malloc((size_t)remaining + 1);
    if (!tmp) {
        g_mbt_read_ok = 0;
        return mbt_bytes_from(NULL, 0);
    }
    n = lfx_read_bytes_z(raw, tmp, (int32_t)remaining);
    if (n < 0) {
        g_mbt_read_ok = 0;
        free(tmp);
        return mbt_bytes_from(NULL, 0);
    }
    g_mbt_read_ok = 1;
    if (n > remaining) n = remaining;
    out = mbt_bytes_from(tmp, (int32_t)n);
    free(tmp);
    return out;
}
MOONBIT_FFI_EXPORT moonbit_bytes_t lf_mbt_read_uid(int64_t h) {
    uint8_t uid[32];
    if (!lfx_read_uid(mbt_h(h), uid)) {
        g_mbt_read_ok = 0;
        return mbt_bytes_from(NULL, 0);
    }
    g_mbt_read_ok = 1;
    return mbt_bytes_from(uid, 32);
}

/* ---------------------------------------------------------------------------
 * Application handles, registration and preparation
 * ------------------------------------------------------------------------- */

MOONBIT_FFI_EXPORT int64_t lf_mbt_app_create(moonbit_string_t name,
                                             moonbit_string_t desc) {
    char* n = mbt_to_utf8(name);
    char* d = mbt_to_utf8(desc);
    void* a;
    if (!n || !d) {
        free(n);
        free(d);
        return 0;
    }
    a = lfx_app_create(n, d);
    free(n);
    free(d);
    return (int64_t)(intptr_t)a;
}

MOONBIT_FFI_EXPORT void lf_mbt_app_free(int64_t app) {
    lfx_app_free(mbt_h(app));
}

MOONBIT_FFI_EXPORT moonbit_string_t lf_mbt_app_name(int64_t app) {
    char buf[512];
    buf[0] = 0;
    lfx_app_name(mbt_h(app), buf, (int32_t)sizeof(buf));
    return mbt_from_utf8(buf);
}

MOONBIT_FFI_EXPORT moonbit_string_t lf_mbt_generate_app_name(void) {
    char buf[512];
    buf[0] = 0;
    lfx_generate_app_name(buf, (int32_t)sizeof(buf));
    return mbt_from_utf8(buf);
}

MOONBIT_FFI_EXPORT int32_t lf_mbt_bind_app(int64_t app) {
    return lfx_bind_app(mbt_h(app));
}

MOONBIT_FFI_EXPORT int32_t lf_mbt_register_call(int64_t app, int32_t handler_id,
                                                moonbit_string_t method,
                                                moonbit_string_t desc) {
    char* m = mbt_to_utf8(method);
    char* d = mbt_to_utf8(desc);
    int rc;
    if (!m || !d) {
        free(m);
        free(d);
        return 0;
    }
    rc = lfx_register_call(mbt_h(app), handler_id, m, d);
    free(m);
    free(d);
    return rc;
}

MOONBIT_FFI_EXPORT int32_t lf_mbt_register_notify(int64_t app,
                                                  int32_t handler_id,
                                                  moonbit_string_t method,
                                                  moonbit_string_t desc) {
    char* m = mbt_to_utf8(method);
    char* d = mbt_to_utf8(desc);
    int rc;
    if (!m || !d) {
        free(m);
        free(d);
        return 0;
    }
    rc = lfx_register_notify(mbt_h(app), handler_id, m, d);
    free(m);
    free(d);
    return rc;
}

MOONBIT_FFI_EXPORT int32_t lf_mbt_unregister(int64_t app,
                                             moonbit_string_t method) {
    char* m = mbt_to_utf8(method);
    int rc;
    if (!m) return 0;
    rc = lfx_unregister(mbt_h(app), m);
    free(m);
    return rc;
}

MOONBIT_FFI_EXPORT int32_t lf_mbt_register_p2p_call(int32_t handler_id,
                                                    moonbit_string_t method,
                                                    moonbit_string_t desc) {
    char* m = mbt_to_utf8(method);
    char* d = mbt_to_utf8(desc);
    int rc;
    if (!m || !d) {
        free(m);
        free(d);
        return 0;
    }
    rc = lfx_register_p2p_call(handler_id, m, d);
    free(m);
    free(d);
    return rc;
}

MOONBIT_FFI_EXPORT int32_t lf_mbt_register_p2p_notify(int32_t handler_id,
                                                      moonbit_string_t method,
                                                      moonbit_string_t desc) {
    char* m = mbt_to_utf8(method);
    char* d = mbt_to_utf8(desc);
    int rc;
    if (!m || !d) {
        free(m);
        free(d);
        return 0;
    }
    rc = lfx_register_p2p_notify(handler_id, m, d);
    free(m);
    free(d);
    return rc;
}

MOONBIT_FFI_EXPORT int32_t lf_mbt_unregister_p2p(moonbit_string_t method) {
    char* m = mbt_to_utf8(method);
    int rc;
    if (!m) return 0;
    rc = lfx_unregister_p2p(m);
    free(m);
    return rc;
}

MOONBIT_FFI_EXPORT void lf_mbt_reset_prepare(void) {
    lfx_reset_prepare();
}

MOONBIT_FFI_EXPORT int32_t lf_mbt_prepare_service(moonbit_string_t listening,
                                                  moonbit_string_t physics) {
    char* l = mbt_to_utf8(listening);
    char* p = mbt_to_utf8(physics);
    int rc;
    if (!l || !p) {
        free(l);
        free(p);
        return -1;
    }
    rc = lfx_prepare_service(l, p);
    free(l);
    free(p);
    return rc;
}

MOONBIT_FFI_EXPORT int32_t lf_mbt_prepare_client(moonbit_string_t physics,
                                                 int64_t app) {
    char* p = mbt_to_utf8(physics);
    int rc;
    if (!p) return -1;
    rc = lfx_prepare_client(p, mbt_h(app));
    free(p);
    return rc;
}

MOONBIT_FFI_EXPORT int32_t lf_mbt_prepare_done(void) {
    return lfx_prepare_done();
}

MOONBIT_FFI_EXPORT void lf_mbt_exit_main_thread(void) {
    lfx_exit_main_thread();
}

MOONBIT_FFI_EXPORT int32_t lf_mbt_check_main_thread(void) {
    return lfx_check_main_thread();
}

MOONBIT_FFI_EXPORT void lf_mbt_shutdown(void) {
    lfx_shutdown();
}

/* ---------------------------------------------------------------------------
 * Remote invocation -- application name / UID / P2P name
 * ------------------------------------------------------------------------- */

MOONBIT_FFI_EXPORT int64_t lf_mbt_call(moonbit_string_t app_name, int64_t param,
                                       int64_t timeout_ms) {
    char* a = mbt_to_utf8(app_name);
    void* r;
    if (!a) return 0;
    r = lfx_call(a, mbt_h(param), (uint64_t)timeout_ms);
    free(a);
    return (int64_t)(intptr_t)r;
}

MOONBIT_FFI_EXPORT int32_t lf_mbt_async_call(moonbit_string_t app_name,
                                             int64_t param, int32_t tag) {
    char* a = mbt_to_utf8(app_name);
    int rc;
    if (!a) return 0;
    rc = lfx_async_call(a, mbt_h(param), tag);
    free(a);
    return rc;
}

MOONBIT_FFI_EXPORT int32_t lf_mbt_async_sequenced_call(moonbit_string_t app_name,
                                                       int64_t param,
                                                       int32_t tag) {
    char* a = mbt_to_utf8(app_name);
    int rc;
    if (!a) return 0;
    rc = lfx_async_sequenced_call(a, mbt_h(param), tag);
    free(a);
    return rc;
}

MOONBIT_FFI_EXPORT void lf_mbt_notify(moonbit_string_t app_name, int64_t param) {
    char* a = mbt_to_utf8(app_name);
    if (!a) return;
    lfx_notify(a, mbt_h(param));
    free(a);
}

MOONBIT_FFI_EXPORT void lf_mbt_sequenced_notify(moonbit_string_t app_name,
                                                int64_t param) {
    char* a = mbt_to_utf8(app_name);
    if (!a) return;
    lfx_sequenced_notify(a, mbt_h(param));
    free(a);
}

MOONBIT_FFI_EXPORT int64_t lf_mbt_uid_call(moonbit_bytes_t uid, int64_t param,
                                           int64_t timeout_ms) {
    if (mbt_bytes_len(uid) != 32) return 0;
    return (int64_t)(intptr_t)lfx_uid_call(uid, mbt_h(param),
                                           (uint64_t)timeout_ms);
}

MOONBIT_FFI_EXPORT int32_t lf_mbt_uid_async_call(moonbit_bytes_t uid,
                                                 int64_t param, int32_t tag) {
    if (mbt_bytes_len(uid) != 32) return 0;
    return lfx_uid_async_call(uid, mbt_h(param), tag);
}

MOONBIT_FFI_EXPORT int32_t lf_mbt_uid_async_sequenced_call(moonbit_bytes_t uid,
                                                           int64_t param,
                                                           int32_t tag) {
    if (mbt_bytes_len(uid) != 32) return 0;
    return lfx_uid_async_sequenced_call(uid, mbt_h(param), tag);
}

MOONBIT_FFI_EXPORT void lf_mbt_uid_notify(moonbit_bytes_t uid, int64_t param) {
    if (mbt_bytes_len(uid) != 32) return;
    lfx_uid_notify(uid, mbt_h(param));
}

MOONBIT_FFI_EXPORT void lf_mbt_uid_sequenced_notify(moonbit_bytes_t uid,
                                                    int64_t param) {
    if (mbt_bytes_len(uid) != 32) return;
    lfx_uid_sequenced_notify(uid, mbt_h(param));
}

MOONBIT_FFI_EXPORT int64_t lf_mbt_p2pname_call(moonbit_string_t name,
                                               int64_t param,
                                               int64_t timeout_ms) {
    char* n = mbt_to_utf8(name);
    void* r;
    if (!n) return 0;
    r = lfx_p2pname_call(n, mbt_h(param), (uint64_t)timeout_ms);
    free(n);
    return (int64_t)(intptr_t)r;
}

MOONBIT_FFI_EXPORT int32_t lf_mbt_p2pname_async_call(moonbit_string_t name,
                                                     int64_t param,
                                                     int32_t tag) {
    char* n = mbt_to_utf8(name);
    int rc;
    if (!n) return 0;
    rc = lfx_p2pname_async_call(n, mbt_h(param), tag);
    free(n);
    return rc;
}

MOONBIT_FFI_EXPORT int32_t lf_mbt_p2pname_async_sequenced_call(
    moonbit_string_t name, int64_t param, int32_t tag) {
    char* n = mbt_to_utf8(name);
    int rc;
    if (!n) return 0;
    rc = lfx_p2pname_async_sequenced_call(n, mbt_h(param), tag);
    free(n);
    return rc;
}

MOONBIT_FFI_EXPORT void lf_mbt_p2pname_notify(moonbit_string_t name,
                                              int64_t param) {
    char* n = mbt_to_utf8(name);
    if (!n) return;
    lfx_p2pname_notify(n, mbt_h(param));
    free(n);
}

MOONBIT_FFI_EXPORT void lf_mbt_p2pname_sequenced_notify(moonbit_string_t name,
                                                        int64_t param) {
    char* n = mbt_to_utf8(name);
    if (!n) return;
    lfx_p2pname_sequenced_notify(n, mbt_h(param));
    free(n);
}

/* ---------------------------------------------------------------------------
 * Queries, options, status, network events
 * ------------------------------------------------------------------------- */

MOONBIT_FFI_EXPORT int32_t lf_mbt_check_app(moonbit_string_t name) {
    char* s = mbt_to_utf8(name);
    int rc;
    if (!s) return 0;
    rc = lfx_check_app(s);
    free(s);
    return rc;
}

MOONBIT_FFI_EXPORT int32_t lf_mbt_check_api(moonbit_string_t app,
                                            moonbit_string_t api) {
    char* a = mbt_to_utf8(app);
    char* b = mbt_to_utf8(api);
    int rc;
    if (!a || !b) {
        free(a);
        free(b);
        return 0;
    }
    rc = lfx_check_api(a, b);
    free(a);
    free(b);
    return rc;
}

MOONBIT_FFI_EXPORT int32_t lf_mbt_check_uid(moonbit_bytes_t uid) {
    if (mbt_bytes_len(uid) != 32) return 0;
    return lfx_check_uid(uid);
}

MOONBIT_FFI_EXPORT int32_t lf_mbt_check_uid_api(moonbit_bytes_t uid,
                                                moonbit_string_t api) {
    char* s = mbt_to_utf8(api);
    int rc;
    if (!s || mbt_bytes_len(uid) != 32) {
        free(s);
        return 0;
    }
    rc = lfx_check_uid_api(uid, s);
    free(s);
    return rc;
}

MOONBIT_FFI_EXPORT int32_t lf_mbt_check_p2pname(moonbit_string_t name) {
    char* s = mbt_to_utf8(name);
    int rc;
    if (!s) return 0;
    rc = lfx_check_p2pname(s);
    free(s);
    return rc;
}

MOONBIT_FFI_EXPORT int32_t lf_mbt_check_p2pname_api(moonbit_string_t name,
                                                    moonbit_string_t api) {
    char* a = mbt_to_utf8(name);
    char* b = mbt_to_utf8(api);
    int rc;
    if (!a || !b) {
        free(a);
        free(b);
        return 0;
    }
    rc = lfx_check_p2pname_api(a, b);
    free(a);
    free(b);
    return rc;
}

MOONBIT_FFI_EXPORT void lf_mbt_set_option(moonbit_string_t option,
                                          moonbit_string_t value) {
    char* o = mbt_to_utf8(option);
    char* v = mbt_to_utf8(value);
    if (!o || !v) {
        free(o);
        free(v);
        return;
    }
    lfx_set_option(o, v);
    free(o);
    free(v);
}

MOONBIT_FFI_EXPORT moonbit_string_t lf_mbt_get_option(moonbit_string_t option) {
    char* o = mbt_to_utf8(option);
    char buf[4096];
    moonbit_string_t out;
    if (!o) return mbt_from_utf8("");
    buf[0] = 0;
    lfx_get_option(o, buf, (int32_t)sizeof(buf));
    free(o);
    out = mbt_from_utf8(buf);
    return out;
}

MOONBIT_FFI_EXPORT int32_t lf_mbt_status_count(void) {
    return lfx_status_count();
}

MOONBIT_FFI_EXPORT moonbit_string_t lf_mbt_get_status(void) {
    char buf[4096];
    buf[0] = 0;
    lfx_get_status(buf, (int32_t)sizeof(buf));
    return mbt_from_utf8(buf);
}

MOONBIT_FFI_EXPORT void lf_mbt_post_status(moonbit_string_t msg) {
    char* m = mbt_to_utf8(msg);
    if (!m) return;
    lfx_post_status(m);
    free(m);
}

MOONBIT_FFI_EXPORT void lf_mbt_set_network_event(int32_t enable) {
    lfx_set_network_event(enable ? 1 : 0);
}