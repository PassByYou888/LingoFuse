/*
 * lf_shim.c -- Lean 4 FFI shim for the LingoFuse flat C bridge.
 *
 * Compiled with the Lean toolchain's clang (x86_64-w64-windows-gnu), which
 * ships only clang builtin headers plus lean.h, so this file uses lean.h and
 * lf_bridge.h exclusively.  Every function returns a Lean IO result object
 * (lean_io_result_mk_ok) whose payload is boxed according to Lean's scalar
 * conventions: Int32 -> lean_box, Int64/UInt64 -> lean_box_uint64,
 * USize -> lean_box_usize, String -> lean_mk_string.
 *
 * Scalar arguments arrive unboxed from Lean (uint32_t / uint64_t / size_t);
 * String arguments arrive as lean_object*.
 *
 * The polled event lives in one static buffer: the binding drains events
 * strictly from the main thread, one at a time.
 */
#include <lean/lean.h>
#include "lf_bridge.h"

static lfx_event g_ev;
static int g_read_ok = 0;

#define RET_I32(v)   return lean_io_result_mk_ok(lean_box((uint32_t)(v)))
#define RET_I64(v)   return lean_io_result_mk_ok(lean_box_uint64((uint64_t)(int64_t)(v)))
#define RET_U64(v)   return lean_io_result_mk_ok(lean_box_uint64((uint64_t)(v)))
#define RET_USIZE(p) return lean_io_result_mk_ok(lean_box_usize((size_t)(p)))
#define RET_STR(s)   return lean_io_result_mk_ok(lean_mk_string((s) ? (s) : ""))

static const char* cs(lean_object* s) { return lean_string_cstr(s); }

/* ---- runtime ------------------------------------------------------------ */
lean_object* lf_load(lean_object* p)  { RET_I32(lfx_load(cs(p))); }
lean_object* lf_loaded(lean_object* u) { (void)u; RET_I32(lfx_loaded()); }
lean_object* lf_last_error(lean_object* u) { (void)u; RET_STR(lfx_last_error()); }
lean_object* lf_version(lean_object* u) { (void)u; RET_STR(lfx_version()); }
lean_object* lf_unload(lean_object* u) { (void)u; lfx_unload(); RET_I32(0); }
lean_object* lf_now_ms(lean_object* u) { (void)u; RET_I64(lfx_now_ms()); }
lean_object* lf_sleep_ms(uint32_t ms) { lfx_sleep_ms((int32_t)ms); RET_I32(0); }

/* ---- events ------------------------------------------------------------- */
lean_object* lf_poll(uint32_t timeout_ms) { RET_I32(lfx_poll(&g_ev, (int32_t)timeout_ms)); }
lean_object* lf_ev_kind(lean_object* u) { (void)u; RET_I32(g_ev.kind); }
lean_object* lf_ev_handler(lean_object* u) { (void)u; RET_I32(g_ev.handler); }
lean_object* lf_ev_event_id(lean_object* u) { (void)u; RET_I32(g_ev.event_id); }
lean_object* lf_ev_status(lean_object* u) { (void)u; RET_I32(g_ev.status); }
lean_object* lf_ev_input(lean_object* u) { (void)u; RET_USIZE(g_ev.input); }
lean_object* lf_ev_output(lean_object* u) { (void)u; RET_USIZE(g_ev.output); }
lean_object* lf_ev_addr(lean_object* u) { (void)u; RET_STR(g_ev.addr); }
lean_object* lf_event_reply(uint32_t id) { RET_I32(lfx_event_reply((int32_t)id)); }
lean_object* lf_event_release(uint32_t id) { RET_I32(lfx_event_release((int32_t)id)); }

/* ---- data handles ------------------------------------------------------- */
lean_object* lf_data_create(lean_object* m) { RET_USIZE(lfx_data_create(cs(m))); }
lean_object* lf_data_create_permanent(lean_object* m) { RET_USIZE(lfx_data_create_permanent(cs(m))); }
lean_object* lf_data_free(size_t h) { lfx_data_free((void*)h); RET_I32(0); }
lean_object* lf_data_pos(size_t h) { RET_I64(lfx_data_pos((void*)h)); }
lean_object* lf_data_setpos(size_t h, uint64_t p) { lfx_data_setpos((void*)h, (int64_t)p); RET_I32(0); }
lean_object* lf_data_size(size_t h) { RET_I64(lfx_data_size((void*)h)); }
lean_object* lf_data_setsize(size_t h, uint64_t s) { lfx_data_setsize((void*)h, (int64_t)s); RET_I32(0); }

/* ---- writers ------------------------------------------------------------ */
lean_object* lf_write_i8(size_t h, uint32_t v)  { RET_I32(lfx_write_i8((void*)h, (int32_t)(int8_t)v)); }
lean_object* lf_write_u8(size_t h, uint32_t v)  { RET_I32(lfx_write_u8((void*)h, v)); }
lean_object* lf_write_i16(size_t h, uint32_t v) { RET_I32(lfx_write_i16((void*)h, (int32_t)(int16_t)v)); }
lean_object* lf_write_u16(size_t h, uint32_t v) { RET_I32(lfx_write_u16((void*)h, v)); }
lean_object* lf_write_i32(size_t h, uint32_t v) { RET_I32(lfx_write_i32((void*)h, (int32_t)v)); }
lean_object* lf_write_u32(size_t h, uint32_t v) { RET_I32(lfx_write_u32((void*)h, v)); }
lean_object* lf_write_i64(size_t h, uint64_t v) { RET_I32(lfx_write_i64((void*)h, (int64_t)v)); }
lean_object* lf_write_u64(size_t h, uint64_t v) { RET_I32(lfx_write_u64((void*)h, v)); }
lean_object* lf_write_f32_bits(size_t h, uint32_t bits) {
    float f; __builtin_memcpy(&f, &bits, 4);
    RET_I32(lfx_write_f32((void*)h, f));
}
lean_object* lf_write_f64_bits(size_t h, uint64_t bits) {
    double d; __builtin_memcpy(&d, &bits, 8);
    RET_I32(lfx_write_f64((void*)h, d));
}
lean_object* lf_write_string(size_t h, lean_object* s) { RET_I32(lfx_write_string((void*)h, cs(s))); }

/* ---- readers (g_read_ok records the status of the most recent read) ----- */
lean_object* lf_read_i8(size_t h)  { int32_t v = 0; g_read_ok = lfx_read_i8((void*)h, &v); RET_I32(v); }
lean_object* lf_read_u8(size_t h)  { uint32_t v = 0; g_read_ok = lfx_read_u8((void*)h, &v); RET_I32(v); }
lean_object* lf_read_i16(size_t h) { int32_t v = 0; g_read_ok = lfx_read_i16((void*)h, &v); RET_I32(v); }
lean_object* lf_read_u16(size_t h) { uint32_t v = 0; g_read_ok = lfx_read_u16((void*)h, &v); RET_I32(v); }
lean_object* lf_read_i32(size_t h) { int32_t v = 0; g_read_ok = lfx_read_i32((void*)h, &v); RET_I32(v); }
lean_object* lf_read_u32(size_t h) { uint32_t v = 0; g_read_ok = lfx_read_u32((void*)h, &v); RET_I32(v); }
lean_object* lf_read_i64(size_t h) { int64_t v = 0; g_read_ok = lfx_read_i64((void*)h, &v); RET_I64(v); }
lean_object* lf_read_u64(size_t h) { uint64_t v = 0; g_read_ok = lfx_read_u64((void*)h, &v); RET_U64(v); }
lean_object* lf_read_f32_bits(size_t h) { float f = 0; uint32_t bits = 0; g_read_ok = lfx_read_f32((void*)h, &f); __builtin_memcpy(&bits, &f, 4); RET_I32(bits); }
lean_object* lf_read_f64_bits(size_t h) { double d = 0; uint64_t bits = 0; g_read_ok = lfx_read_f64((void*)h, &d); __builtin_memcpy(&bits, &d, 8); RET_U64(bits); }
lean_object* lf_last_read_ok(lean_object* u) { (void)u; RET_I32(g_read_ok); }
lean_object* lf_read_string(size_t h) {
    char* p = lfx_read_string_alloc((void*)h);
    if (!p) { g_read_ok = 0; RET_STR(""); }
    g_read_ok = 1;
    lean_object* r = lean_io_result_mk_ok(lean_mk_string(p));
    lfx_free(p);
    return r;
}

/* ---- application / registration ----------------------------------------- */
lean_object* lf_app_create(lean_object* n, lean_object* d) { RET_USIZE(lfx_app_create(cs(n), cs(d))); }
lean_object* lf_app_free(size_t a) { lfx_app_free((void*)a); RET_I32(0); }
lean_object* lf_app_name(size_t a) {
    char buf[256]; buf[0] = 0;
    lfx_app_name((void*)a, buf, (int32_t)sizeof(buf));
    RET_STR(buf);
}
lean_object* lf_register_call(size_t a, uint32_t id, lean_object* m, lean_object* d) { RET_I32(lfx_register_call((void*)a, (int32_t)id, cs(m), cs(d))); }
lean_object* lf_register_notify(size_t a, uint32_t id, lean_object* m, lean_object* d) { RET_I32(lfx_register_notify((void*)a, (int32_t)id, cs(m), cs(d))); }
lean_object* lf_unregister(size_t a, lean_object* m) { RET_I32(lfx_unregister((void*)a, cs(m))); }
lean_object* lf_register_p2p_call(uint32_t id, lean_object* m, lean_object* d) { RET_I32(lfx_register_p2p_call((int32_t)id, cs(m), cs(d))); }
lean_object* lf_register_p2p_notify(uint32_t id, lean_object* m, lean_object* d) { RET_I32(lfx_register_p2p_notify((int32_t)id, cs(m), cs(d))); }
lean_object* lf_unregister_p2p(lean_object* m) { RET_I32(lfx_unregister_p2p(cs(m))); }

/* ---- framework preparation ---------------------------------------------- */
lean_object* lf_reset_prepare(lean_object* u) { (void)u; lfx_reset_prepare(); RET_I32(0); }
lean_object* lf_prepare_service(lean_object* a, lean_object* b) { RET_I32(lfx_prepare_service(cs(a), cs(b))); }
lean_object* lf_prepare_client(lean_object* a, size_t app) { RET_I32(lfx_prepare_client(cs(a), (void*)app)); }
lean_object* lf_prepare_done(lean_object* u) { (void)u; RET_I32(lfx_prepare_done()); }
lean_object* lf_main_thread_active(lean_object* u) { (void)u; RET_I32(lfx_check_main_thread()); }
lean_object* lf_exit_main_thread(lean_object* u) { (void)u; lfx_exit_main_thread(); RET_I32(0); }
lean_object* lf_shutdown(lean_object* u) { (void)u; lfx_shutdown(); RET_I32(0); }

/* ---- remote invocation --------------------------------------------------- */
lean_object* lf_call(lean_object* app, size_t p, uint64_t t) { RET_USIZE(lfx_call(cs(app), (void*)p, t)); }
lean_object* lf_async_call(lean_object* app, size_t p, uint32_t tag) { RET_I32(lfx_async_call(cs(app), (void*)p, (int32_t)tag)); }
lean_object* lf_async_sequenced_call(lean_object* app, size_t p, uint32_t tag) { RET_I32(lfx_async_sequenced_call(cs(app), (void*)p, (int32_t)tag)); }
lean_object* lf_notify(lean_object* app, size_t p) { lfx_notify(cs(app), (void*)p); RET_I32(0); }
lean_object* lf_sequenced_notify(lean_object* app, size_t p) { lfx_sequenced_notify(cs(app), (void*)p); RET_I32(0); }


/* ---- uid / p2p helpers -------------------------------------------------- */
static int lf_hex_val(char c) {
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    return -1;
}
static void lf_hex_to_uid(lean_object* s, uint8_t out[32]) {
    const char* p = cs(s);
    int i;
    __builtin_memset(out, 0, 32);
    for (i = 0; i < 32; i++) {
        int hi = lf_hex_val(p[2*i]);
        int lo = lf_hex_val(p[2*i+1]);
        if (hi < 0 || lo < 0) { __builtin_memset(out, 0, 32); return; }
        out[i] = (uint8_t)((hi << 4) | lo);
    }
}
static lean_object* lf_uid_to_hex_obj(const uint8_t* u) {
    static const char* hx = "0123456789abcdef";
    char buf[65];
    int i;
    for (i = 0; i < 32; i++) { buf[2*i] = hx[(u[i] >> 4) & 15]; buf[2*i+1] = hx[u[i] & 15]; }
    buf[64] = 0;
    RET_STR(buf);
}
lean_object* lf_data_p2p_uid(size_t h) {
    uint8_t u[32]; __builtin_memset(u, 0, 32);
    lfx_data_p2p_uid((void*)h, u);
    return lf_uid_to_hex_obj(u);
}
lean_object* lf_data_p2p_name(size_t h) {
    char buf[256]; buf[0] = 0;
    lfx_data_p2p_name((void*)h, buf, (int32_t)sizeof(buf));
    RET_STR(buf);
}
lean_object* lf_uid_call(lean_object* uid, size_t p, uint64_t t) {
    uint8_t u[32]; lf_hex_to_uid(uid, u);
    RET_USIZE(lfx_uid_call(u, (void*)p, t));
}
lean_object* lf_uid_async_call(lean_object* uid, size_t p, uint32_t tag) {
    uint8_t u[32]; lf_hex_to_uid(uid, u);
    RET_I32(lfx_uid_async_call(u, (void*)p, (int32_t)tag));
}
lean_object* lf_uid_async_sequenced_call(lean_object* uid, size_t p, uint32_t tag) {
    uint8_t u[32]; lf_hex_to_uid(uid, u);
    RET_I32(lfx_uid_async_sequenced_call(u, (void*)p, (int32_t)tag));
}
lean_object* lf_uid_notify(lean_object* uid, size_t p) {
    uint8_t u[32]; lf_hex_to_uid(uid, u);
    lfx_uid_notify(u, (void*)p); RET_I32(0);
}
lean_object* lf_uid_sequenced_notify(lean_object* uid, size_t p) {
    uint8_t u[32]; lf_hex_to_uid(uid, u);
    lfx_uid_sequenced_notify(u, (void*)p); RET_I32(0);
}
lean_object* lf_p2pname_call(lean_object* n, size_t p, uint64_t t) { RET_USIZE(lfx_p2pname_call(cs(n), (void*)p, t)); }
lean_object* lf_p2pname_async_call(lean_object* n, size_t p, uint32_t tag) { RET_I32(lfx_p2pname_async_call(cs(n), (void*)p, (int32_t)tag)); }
lean_object* lf_p2pname_async_sequenced_call(lean_object* n, size_t p, uint32_t tag) { RET_I32(lfx_p2pname_async_sequenced_call(cs(n), (void*)p, (int32_t)tag)); }
lean_object* lf_p2pname_notify(lean_object* n, size_t p) { lfx_p2pname_notify(cs(n), (void*)p); RET_I32(0); }
lean_object* lf_p2pname_sequenced_notify(lean_object* n, size_t p) { lfx_p2pname_sequenced_notify(cs(n), (void*)p); RET_I32(0); }

/* ---- queries / options / status ----------------------------------------- */
lean_object* lf_check_app(lean_object* a) { RET_I32(lfx_check_app(cs(a))); }
lean_object* lf_check_api(lean_object* a, lean_object* b) { RET_I32(lfx_check_api(cs(a), cs(b))); }
lean_object* lf_set_option(lean_object* k, lean_object* v) { lfx_set_option(cs(k), cs(v)); RET_I32(0); }
lean_object* lf_get_option(lean_object* k) {
    char buf[1024]; buf[0] = 0;
    lfx_get_option(cs(k), buf, (int32_t)sizeof(buf));
    RET_STR(buf);
}
lean_object* lf_post_status(lean_object* s) { lfx_post_status(cs(s)); RET_I32(0); }
lean_object* lf_status_count(lean_object* u) { (void)u; RET_I32(lfx_status_count()); }

