/*
 * lf_nif.c -- Erlang NIF module `lf_nif` exposing the flat LingoFuse bridge
 *             to Gleam (Erlang target) and plain Erlang callers.
 *
 * DESIGN
 *   The NIF module owns no state and no threads.  Every function is a thin,
 *   allocation-safe wrapper around lf_bridge.c, which in turn loads
 *   LingoFuse64.dll dynamically at runtime.  Pointer handles are exchanged
 *   with the VM as Erlang integers (unsigned 64-bit); all strings cross the
 *   boundary as Erlang binaries (UTF-8), all UIDs as 32-byte binaries.
 *
 *   Blocking bridge calls (loading, polling, synchronous calls, prepare_done,
 *   shutdown, sleep) are registered as dirty IO NIFs so they never occupy a
 *   normal scheduler thread while waiting on IO or on another node.
 *
 * ERROR CONVENTIONS
 *   - Writers/registration/query helpers return booleans (true / false).
 *   - Creators and readers return {ok, Value} or {error, nil}.
 *   - Getters that return buffers always return a binary (empty on failure).
 *   - Bad argument types raise badarg, exactly like a built-in NIF.
 */
#include "erl_nif.h"
#include "lf_bridge.h"

#include <stdint.h>
#include <string.h>

/* ---------------------------------------------------------------------------
 * Term helpers
 * ------------------------------------------------------------------------- */

static ERL_NIF_TERM make_nil(ErlNifEnv* env)   { return enif_make_atom(env, "nil"); }
static ERL_NIF_TERM make_ok(ErlNifEnv* env, ERL_NIF_TERM v) { return enif_make_tuple2(env, enif_make_atom(env, "ok"), v); }
static ERL_NIF_TERM make_error(ErlNifEnv* env) { return enif_make_tuple2(env, enif_make_atom(env, "error"), enif_make_atom(env, "nil")); }
static ERL_NIF_TERM make_bool(ErlNifEnv* env, int b) { return enif_make_atom(env, b ? "true" : "false"); }

static ERL_NIF_TERM make_ptr(ErlNifEnv* env, void* p)
{
    return enif_make_uint64(env, (ErlNifUInt64)(uintptr_t)p);
}

static ERL_NIF_TERM make_ok_ptr(ErlNifEnv* env, void* p)
{
    if (p == NULL) return make_error(env);
    return make_ok(env, make_ptr(env, p));
}

static ERL_NIF_TERM make_bin(ErlNifEnv* env, const void* data, size_t len)
{
    ERL_NIF_TERM term;
    unsigned char* dst = enif_make_new_binary(env, len, &term);
    if (len > 0 && data != NULL && dst != NULL) {
        memcpy(dst, data, len);
    }
    return term;
}

static ERL_NIF_TERM make_cstr(ErlNifEnv* env, const char* s)
{
    if (s == NULL) s = "";
    return make_bin(env, s, strlen(s));
}

/* ---------------------------------------------------------------------------
 * Argument extraction
 * ------------------------------------------------------------------------- */

static int get_i64(ErlNifEnv* env, ERL_NIF_TERM t, int64_t* out)
{
    ErlNifSInt64 s = 0;
    if (enif_get_int64(env, t, &s)) { *out = (int64_t)s; return 1; }
    ErlNifUInt64 u = 0;
    if (enif_get_uint64(env, t, &u)) { *out = (int64_t)u; return 1; }
    return 0;
}

static int get_u64(ErlNifEnv* env, ERL_NIF_TERM t, uint64_t* out)
{
    ErlNifUInt64 u = 0;
    if (enif_get_uint64(env, t, &u)) { *out = (uint64_t)u; return 1; }
    ErlNifSInt64 s = 0;
    if (enif_get_int64(env, t, &s) && s >= 0) { *out = (uint64_t)s; return 1; }
    return 0;
}

static int get_ptr(ErlNifEnv* env, ERL_NIF_TERM t, void** out)
{
    uint64_t u = 0;
    if (!get_u64(env, t, &u)) return 0;
    *out = (void*)(uintptr_t)u;
    return 1;
}

/* Copies a binary argument into a freshly allocated NUL-terminated C string.
 * The caller must release it with enif_free(). */
static int inspect_cstr(ErlNifEnv* env, ERL_NIF_TERM t, char** out)
{
    ErlNifBinary bin;
    if (!enif_inspect_binary(env, t, &bin)) return 0;
    char* s = (char*)enif_alloc(bin.size + 1);
    if (s == NULL) return 0;
    if (bin.size > 0) memcpy(s, bin.data, bin.size);
    s[bin.size] = 0;
    *out = s;
    return 1;
}

/* Returns a borrowed pointer to binary data and its length.  The binary term
 * must stay alive for the duration of the call (it is an argv entry). */
static int inspect_bin(ErlNifEnv* env, ERL_NIF_TERM t, const uint8_t** data, size_t* len)
{
    ErlNifBinary bin;
    if (!enif_inspect_binary(env, t, &bin)) return 0;
    *data = bin.data;
    *len = bin.size;
    return 1;
}

#define GET_PTR(var, idx) \
    void* var = NULL; \
    if (!get_ptr(env, argv[idx], &var)) return enif_make_badarg(env)

/* ---------------------------------------------------------------------------
 * Lifecycle
 * ------------------------------------------------------------------------- */

static ERL_NIF_TERM nif_lfx_load(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    ErlNifBinary bin;
    if (!enif_inspect_binary(env, argv[0], &bin)) return enif_make_badarg(env);
    int rc;
    if (bin.size == 0) {
        rc = lfx_load(NULL);
    } else {
        char* s = (char*)enif_alloc(bin.size + 1);
        if (s == NULL) return enif_make_badarg(env);
        memcpy(s, bin.data, bin.size);
        s[bin.size] = 0;
        rc = lfx_load(s);
        enif_free(s);
    }
    return make_bool(env, rc == 1);
}

static ERL_NIF_TERM nif_lfx_loaded(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc; (void)argv;
    return make_bool(env, lfx_loaded() == 1);
}

static ERL_NIF_TERM nif_lfx_last_error(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc; (void)argv;
    return make_cstr(env, lfx_last_error());
}

static ERL_NIF_TERM nif_lfx_version(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc; (void)argv;
    return make_cstr(env, lfx_version());
}

static ERL_NIF_TERM nif_lfx_unload(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc; (void)argv;
    lfx_unload();
    return make_nil(env);
}

static ERL_NIF_TERM nif_lfx_now_ms(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc; (void)argv;
    return enif_make_int64(env, lfx_now_ms());
}

static ERL_NIF_TERM nif_lfx_sleep_ms(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    int64_t ms = 0;
    if (!get_i64(env, argv[0], &ms)) return enif_make_badarg(env);
    lfx_sleep_ms((int32_t)ms);
    return make_nil(env);
}

/* ---------------------------------------------------------------------------
 * Event queue
 * ------------------------------------------------------------------------- */

static ERL_NIF_TERM nif_lfx_poll(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    int64_t timeout_ms = 0;
    if (!get_i64(env, argv[0], &timeout_ms)) return enif_make_badarg(env);
    lfx_event ev;
    memset(&ev, 0, sizeof(ev));
    if (lfx_poll(&ev, (int32_t)timeout_ms) != 1) {
        return enif_make_atom(env, "timeout");
    }
    size_t alen = 0;
    while (alen < sizeof(ev.addr) && ev.addr[alen] != 0) alen++;
    ERL_NIF_TERM arr[9];
    arr[0] = enif_make_atom(env, "event");
    arr[1] = enif_make_int(env, ev.kind);
    arr[2] = enif_make_int(env, ev.handler);
    arr[3] = enif_make_int(env, ev.event_id);
    arr[4] = enif_make_int(env, ev.status);
    arr[5] = make_ptr(env, ev.input);
    arr[6] = make_ptr(env, ev.output);
    arr[7] = enif_make_int64(env, ev.payload_size);
    arr[8] = make_bin(env, ev.addr, alen);
    return enif_make_tuple_from_array(env, arr, 9);
}

static ERL_NIF_TERM nif_lfx_event_reply(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    int64_t id = 0;
    if (!get_i64(env, argv[0], &id)) return enif_make_badarg(env);
    return make_bool(env, lfx_event_reply((int32_t)id) == 1);
}

static ERL_NIF_TERM nif_lfx_event_release(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    int64_t id = 0;
    if (!get_i64(env, argv[0], &id)) return enif_make_badarg(env);
    return make_bool(env, lfx_event_release((int32_t)id) == 1);
}

static ERL_NIF_TERM nif_lfx_events_clear(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc; (void)argv;
    return enif_make_int(env, lfx_events_clear());
}

/* ---------------------------------------------------------------------------
 * Data handles
 * ------------------------------------------------------------------------- */

static ERL_NIF_TERM nif_lfx_data_create(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    char* method = NULL;
    if (!inspect_cstr(env, argv[0], &method)) return enif_make_badarg(env);
    void* p = lfx_data_create(method);
    enif_free(method);
    return make_ok_ptr(env, p);
}

static ERL_NIF_TERM nif_lfx_data_create_permanent(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    char* method = NULL;
    if (!inspect_cstr(env, argv[0], &method)) return enif_make_badarg(env);
    void* p = lfx_data_create_permanent(method);
    enif_free(method);
    return make_ok_ptr(env, p);
}

static ERL_NIF_TERM nif_lfx_data_free(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    GET_PTR(h, 0);
    lfx_data_free(h);
    return make_nil(env);
}

static ERL_NIF_TERM nif_lfx_data_write(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    GET_PTR(h, 0);
    const uint8_t* data = NULL;
    size_t len = 0;
    if (!inspect_bin(env, argv[1], &data, &len)) return enif_make_badarg(env);
    int64_t n = lfx_data_write(h, data, (int64_t)len);
    return enif_make_int64(env, n);
}

static ERL_NIF_TERM nif_lfx_data_read(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    GET_PTR(h, 0);
    int64_t size = 0;
    if (!get_i64(env, argv[1], &size)) return enif_make_badarg(env);
    if (size < 0 || size > (64LL << 20)) return make_error(env);
    if (size == 0) return make_ok(env, make_bin(env, NULL, 0));
    uint8_t* buf = (uint8_t*)enif_alloc((size_t)size);
    if (buf == NULL) return make_error(env);
    int64_t n = lfx_data_read(h, buf, size);
    ERL_NIF_TERM result;
    if (n < 0) {
        result = make_error(env);
    } else {
        result = make_ok(env, make_bin(env, buf, (size_t)n));
    }
    enif_free(buf);
    return result;
}

static ERL_NIF_TERM nif_lfx_data_pos(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    GET_PTR(h, 0);
    return enif_make_int64(env, lfx_data_pos(h));
}

static ERL_NIF_TERM nif_lfx_data_setpos(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    GET_PTR(h, 0);
    int64_t pos = 0;
    if (!get_i64(env, argv[1], &pos)) return enif_make_badarg(env);
    lfx_data_setpos(h, pos);
    return make_nil(env);
}

static ERL_NIF_TERM nif_lfx_data_size(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    GET_PTR(h, 0);
    return enif_make_int64(env, lfx_data_size(h));
}

static ERL_NIF_TERM nif_lfx_data_setsize(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    GET_PTR(h, 0);
    int64_t size = 0;
    if (!get_i64(env, argv[1], &size)) return enif_make_badarg(env);
    lfx_data_setsize(h, size);
    return make_nil(env);
}

static ERL_NIF_TERM nif_lfx_data_p2p_uid(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    GET_PTR(h, 0);
    uint8_t uid[32];
    memset(uid, 0, sizeof(uid));
    if (lfx_data_p2p_uid(h, uid) != 1) return make_bin(env, uid, sizeof(uid));
    return make_bin(env, uid, sizeof(uid));
}

static ERL_NIF_TERM nif_lfx_data_p2p_name(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    GET_PTR(h, 0);
    char buf[512];
    memset(buf, 0, sizeof(buf));
    lfx_data_p2p_name(h, buf, (int32_t)sizeof(buf));
    buf[sizeof(buf) - 1] = 0;
    return make_cstr(env, buf);
}

/* ---- typed writers -------------------------------------------------------- */

static ERL_NIF_TERM nif_lfx_write_i8(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    GET_PTR(h, 0);
    int64_t v = 0;
    if (!get_i64(env, argv[1], &v)) return enif_make_badarg(env);
    return make_bool(env, lfx_write_i8(h, (int32_t)(int8_t)v) == 1);
}

static ERL_NIF_TERM nif_lfx_write_u8(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    GET_PTR(h, 0);
    int64_t v = 0;
    if (!get_i64(env, argv[1], &v)) return enif_make_badarg(env);
    return make_bool(env, lfx_write_u8(h, (uint32_t)(uint8_t)v) == 1);
}

static ERL_NIF_TERM nif_lfx_write_i16(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    GET_PTR(h, 0);
    int64_t v = 0;
    if (!get_i64(env, argv[1], &v)) return enif_make_badarg(env);
    return make_bool(env, lfx_write_i16(h, (int32_t)(int16_t)v) == 1);
}

static ERL_NIF_TERM nif_lfx_write_u16(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    GET_PTR(h, 0);
    int64_t v = 0;
    if (!get_i64(env, argv[1], &v)) return enif_make_badarg(env);
    return make_bool(env, lfx_write_u16(h, (uint32_t)(uint16_t)v) == 1);
}

static ERL_NIF_TERM nif_lfx_write_i32(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    GET_PTR(h, 0);
    int64_t v = 0;
    if (!get_i64(env, argv[1], &v)) return enif_make_badarg(env);
    return make_bool(env, lfx_write_i32(h, (int32_t)v) == 1);
}

static ERL_NIF_TERM nif_lfx_write_u32(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    GET_PTR(h, 0);
    int64_t v = 0;
    if (!get_i64(env, argv[1], &v)) return enif_make_badarg(env);
    return make_bool(env, lfx_write_u32(h, (uint32_t)v) == 1);
}

static ERL_NIF_TERM nif_lfx_write_i64(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    GET_PTR(h, 0);
    int64_t v = 0;
    if (!get_i64(env, argv[1], &v)) return enif_make_badarg(env);
    return make_bool(env, lfx_write_i64(h, v) == 1);
}

static ERL_NIF_TERM nif_lfx_write_u64(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    GET_PTR(h, 0);
    uint64_t v = 0;
    if (!get_u64(env, argv[1], &v)) return enif_make_badarg(env);
    return make_bool(env, lfx_write_u64(h, v) == 1);
}

static ERL_NIF_TERM nif_lfx_write_f32(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    GET_PTR(h, 0);
    double v = 0.0;
    if (!enif_get_double(env, argv[1], &v)) return enif_make_badarg(env);
    return make_bool(env, lfx_write_f32(h, (float)v) == 1);
}

static ERL_NIF_TERM nif_lfx_write_f64(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    GET_PTR(h, 0);
    double v = 0.0;
    if (!enif_get_double(env, argv[1], &v)) return enif_make_badarg(env);
    return make_bool(env, lfx_write_f64(h, v) == 1);
}

static ERL_NIF_TERM nif_lfx_write_string(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    GET_PTR(h, 0);
    char* s = NULL;
    if (!inspect_cstr(env, argv[1], &s)) return enif_make_badarg(env);
    int rc = lfx_write_string(h, s);
    enif_free(s);
    return make_bool(env, rc == 1);
}

static ERL_NIF_TERM nif_lfx_write_bytes_z(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    GET_PTR(h, 0);
    const uint8_t* data = NULL;
    size_t len = 0;
    if (!inspect_bin(env, argv[1], &data, &len)) return enif_make_badarg(env);
    if (len > (size_t)0x7FFFFFFF) return make_bool(env, 0);
    return make_bool(env, lfx_write_bytes_z(h, data, (int32_t)len) == 1);
}

static ERL_NIF_TERM nif_lfx_write_uid(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    GET_PTR(h, 0);
    const uint8_t* data = NULL;
    size_t len = 0;
    if (!inspect_bin(env, argv[1], &data, &len)) return enif_make_badarg(env);
    if (len != 32) return make_bool(env, 0);
    return make_bool(env, lfx_write_uid(h, data) == 1);
}

/* ---- typed readers -------------------------------------------------------- */

static ERL_NIF_TERM nif_lfx_read_i8(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    GET_PTR(h, 0);
    int32_t v = 0;
    if (lfx_read_i8(h, &v) != 1) return make_error(env);
    return make_ok(env, enif_make_int(env, (int8_t)v));
}

static ERL_NIF_TERM nif_lfx_read_u8(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    GET_PTR(h, 0);
    uint32_t v = 0;
    if (lfx_read_u8(h, &v) != 1) return make_error(env);
    return make_ok(env, enif_make_int(env, (uint8_t)v));
}

static ERL_NIF_TERM nif_lfx_read_i16(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    GET_PTR(h, 0);
    int32_t v = 0;
    if (lfx_read_i16(h, &v) != 1) return make_error(env);
    return make_ok(env, enif_make_int(env, (int16_t)v));
}

static ERL_NIF_TERM nif_lfx_read_u16(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    GET_PTR(h, 0);
    uint32_t v = 0;
    if (lfx_read_u16(h, &v) != 1) return make_error(env);
    return make_ok(env, enif_make_int(env, (uint16_t)v));
}

static ERL_NIF_TERM nif_lfx_read_i32(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    GET_PTR(h, 0);
    int32_t v = 0;
    if (lfx_read_i32(h, &v) != 1) return make_error(env);
    return make_ok(env, enif_make_int(env, v));
}

static ERL_NIF_TERM nif_lfx_read_u32(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    GET_PTR(h, 0);
    uint32_t v = 0;
    if (lfx_read_u32(h, &v) != 1) return make_error(env);
    return make_ok(env, enif_make_uint(env, v));
}

static ERL_NIF_TERM nif_lfx_read_i64(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    GET_PTR(h, 0);
    int64_t v = 0;
    if (lfx_read_i64(h, &v) != 1) return make_error(env);
    return make_ok(env, enif_make_int64(env, v));
}

static ERL_NIF_TERM nif_lfx_read_u64(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    GET_PTR(h, 0);
    uint64_t v = 0;
    if (lfx_read_u64(h, &v) != 1) return make_error(env);
    return make_ok(env, enif_make_uint64(env, v));
}

static ERL_NIF_TERM nif_lfx_read_f32(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    GET_PTR(h, 0);
    float v = 0.0f;
    if (lfx_read_f32(h, &v) != 1) return make_error(env);
    return make_ok(env, enif_make_double(env, (double)v));
}

static ERL_NIF_TERM nif_lfx_read_f64(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    GET_PTR(h, 0);
    double v = 0.0;
    if (lfx_read_f64(h, &v) != 1) return make_error(env);
    return make_ok(env, enif_make_double(env, v));
}

static ERL_NIF_TERM nif_lfx_read_string(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    GET_PTR(h, 0);
    char* s = lfx_read_string_alloc(h);
    if (s == NULL) return make_error(env);
    ERL_NIF_TERM result = make_ok(env, make_cstr(env, s));
    lfx_free(s);
    return result;
}

static ERL_NIF_TERM nif_lfx_read_bytes_z(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    GET_PTR(h, 0);
    int64_t cap = 0;
    if (!get_i64(env, argv[1], &cap)) return enif_make_badarg(env);
    if (cap < 0 || cap > (64LL << 20)) return make_error(env);
    if (cap == 0) return make_ok(env, make_bin(env, NULL, 0));
    uint8_t* buf = (uint8_t*)enif_alloc((size_t)cap);
    if (buf == NULL) return make_error(env);
    int64_t total = lfx_read_bytes_z(h, buf, (int32_t)cap);
    ERL_NIF_TERM result;
    if (total < 0) {
        result = make_error(env);
    } else {
        size_t n = (total < cap) ? (size_t)total : (size_t)cap;
        result = make_ok(env, make_bin(env, buf, n));
    }
    enif_free(buf);
    return result;
}

static ERL_NIF_TERM nif_lfx_read_uid(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    GET_PTR(h, 0);
    uint8_t uid[32];
    if (lfx_read_uid(h, uid) != 1) return make_error(env);
    return make_ok(env, make_bin(env, uid, sizeof(uid)));
}

/* ---------------------------------------------------------------------------
 * Application handles and registration
 * ------------------------------------------------------------------------- */

static ERL_NIF_TERM nif_lfx_app_create(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    char* name = NULL;
    char* desc = NULL;
    if (!inspect_cstr(env, argv[0], &name)) return enif_make_badarg(env);
    if (!inspect_cstr(env, argv[1], &desc)) { enif_free(name); return enif_make_badarg(env); }
    void* p = lfx_app_create(name, desc);
    enif_free(name);
    enif_free(desc);
    return make_ok_ptr(env, p);
}

static ERL_NIF_TERM nif_lfx_app_free(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    GET_PTR(app, 0);
    lfx_app_free(app);
    return make_nil(env);
}

static ERL_NIF_TERM nif_lfx_app_name(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    GET_PTR(app, 0);
    char buf[512];
    memset(buf, 0, sizeof(buf));
    lfx_app_name(app, buf, (int32_t)sizeof(buf));
    buf[sizeof(buf) - 1] = 0;
    return make_cstr(env, buf);
}

static ERL_NIF_TERM nif_lfx_generate_app_name(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc; (void)argv;
    char buf[512];
    memset(buf, 0, sizeof(buf));
    lfx_generate_app_name(buf, (int32_t)sizeof(buf));
    buf[sizeof(buf) - 1] = 0;
    return make_cstr(env, buf);
}

static ERL_NIF_TERM nif_lfx_bind_app(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    GET_PTR(app, 0);
    return enif_make_int(env, lfx_bind_app(app));
}

static ERL_NIF_TERM nif_lfx_register_call(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    GET_PTR(app, 0);
    int64_t id = 0;
    if (!get_i64(env, argv[1], &id)) return enif_make_badarg(env);
    char* method = NULL;
    char* desc = NULL;
    if (!inspect_cstr(env, argv[2], &method)) return enif_make_badarg(env);
    if (!inspect_cstr(env, argv[3], &desc)) { enif_free(method); return enif_make_badarg(env); }
    int rc = lfx_register_call(app, (int32_t)id, method, desc);
    enif_free(method);
    enif_free(desc);
    return make_bool(env, rc == 1);
}

static ERL_NIF_TERM nif_lfx_register_notify(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    GET_PTR(app, 0);
    int64_t id = 0;
    if (!get_i64(env, argv[1], &id)) return enif_make_badarg(env);
    char* method = NULL;
    char* desc = NULL;
    if (!inspect_cstr(env, argv[2], &method)) return enif_make_badarg(env);
    if (!inspect_cstr(env, argv[3], &desc)) { enif_free(method); return enif_make_badarg(env); }
    int rc = lfx_register_notify(app, (int32_t)id, method, desc);
    enif_free(method);
    enif_free(desc);
    return make_bool(env, rc == 1);
}

static ERL_NIF_TERM nif_lfx_unregister(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    GET_PTR(app, 0);
    char* method = NULL;
    if (!inspect_cstr(env, argv[1], &method)) return enif_make_badarg(env);
    int rc = lfx_unregister(app, method);
    enif_free(method);
    return make_bool(env, rc == 1);
}

static ERL_NIF_TERM nif_lfx_register_p2p_call(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    int64_t id = 0;
    if (!get_i64(env, argv[0], &id)) return enif_make_badarg(env);
    char* method = NULL;
    char* desc = NULL;
    if (!inspect_cstr(env, argv[1], &method)) return enif_make_badarg(env);
    if (!inspect_cstr(env, argv[2], &desc)) { enif_free(method); return enif_make_badarg(env); }
    int rc = lfx_register_p2p_call((int32_t)id, method, desc);
    enif_free(method);
    enif_free(desc);
    return make_bool(env, rc == 1);
}

static ERL_NIF_TERM nif_lfx_register_p2p_notify(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    int64_t id = 0;
    if (!get_i64(env, argv[0], &id)) return enif_make_badarg(env);
    char* method = NULL;
    char* desc = NULL;
    if (!inspect_cstr(env, argv[1], &method)) return enif_make_badarg(env);
    if (!inspect_cstr(env, argv[2], &desc)) { enif_free(method); return enif_make_badarg(env); }
    int rc = lfx_register_p2p_notify((int32_t)id, method, desc);
    enif_free(method);
    enif_free(desc);
    return make_bool(env, rc == 1);
}

static ERL_NIF_TERM nif_lfx_unregister_p2p(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    char* method = NULL;
    if (!inspect_cstr(env, argv[0], &method)) return enif_make_badarg(env);
    int rc = lfx_unregister_p2p(method);
    enif_free(method);
    return make_bool(env, rc == 1);
}

/* ---------------------------------------------------------------------------
 * Framework preparation
 * ------------------------------------------------------------------------- */

static ERL_NIF_TERM nif_lfx_reset_prepare(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc; (void)argv;
    lfx_reset_prepare();
    return make_nil(env);
}

static ERL_NIF_TERM nif_lfx_prepare_service(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    char* listen = NULL;
    char* phys = NULL;
    if (!inspect_cstr(env, argv[0], &listen)) return enif_make_badarg(env);
    if (!inspect_cstr(env, argv[1], &phys)) { enif_free(listen); return enif_make_badarg(env); }
    int rc = lfx_prepare_service(listen, phys);
    enif_free(listen);
    enif_free(phys);
    return enif_make_int(env, rc);
}

static ERL_NIF_TERM nif_lfx_prepare_client(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    char* phys = NULL;
    if (!inspect_cstr(env, argv[0], &phys)) return enif_make_badarg(env);
    GET_PTR(app, 1);
    int rc = lfx_prepare_client(phys, app);
    enif_free(phys);
    return enif_make_int(env, rc);
}

static ERL_NIF_TERM nif_lfx_prepare_done(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc; (void)argv;
    return make_bool(env, lfx_prepare_done() == 1);
}

static ERL_NIF_TERM nif_lfx_exit_main_thread(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc; (void)argv;
    lfx_exit_main_thread();
    return make_nil(env);
}

static ERL_NIF_TERM nif_lfx_check_main_thread(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc; (void)argv;
    return make_bool(env, lfx_check_main_thread() == 1);
}

static ERL_NIF_TERM nif_lfx_shutdown(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc; (void)argv;
    lfx_shutdown();
    return make_nil(env);
}

/* ---------------------------------------------------------------------------
 * Remote invocation -- app name
 * ------------------------------------------------------------------------- */

static ERL_NIF_TERM nif_lfx_call(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    char* app = NULL;
    if (!inspect_cstr(env, argv[0], &app)) return enif_make_badarg(env);
    GET_PTR(param, 1);
    uint64_t timeout_ms = 0;
    if (!get_u64(env, argv[2], &timeout_ms)) { enif_free(app); return enif_make_badarg(env); }
    void* out = lfx_call(app, param, timeout_ms);
    enif_free(app);
    return make_ptr(env, out);
}

static ERL_NIF_TERM nif_lfx_async_call(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    char* app = NULL;
    if (!inspect_cstr(env, argv[0], &app)) return enif_make_badarg(env);
    GET_PTR(param, 1);
    int64_t tag = 0;
    if (!get_i64(env, argv[2], &tag)) { enif_free(app); return enif_make_badarg(env); }
    int rc = lfx_async_call(app, param, (int32_t)tag);
    enif_free(app);
    return make_bool(env, rc == 1);
}

static ERL_NIF_TERM nif_lfx_async_sequenced_call(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    char* app = NULL;
    if (!inspect_cstr(env, argv[0], &app)) return enif_make_badarg(env);
    GET_PTR(param, 1);
    int64_t tag = 0;
    if (!get_i64(env, argv[2], &tag)) { enif_free(app); return enif_make_badarg(env); }
    int rc = lfx_async_sequenced_call(app, param, (int32_t)tag);
    enif_free(app);
    return make_bool(env, rc == 1);
}

static ERL_NIF_TERM nif_lfx_notify(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    char* app = NULL;
    if (!inspect_cstr(env, argv[0], &app)) return enif_make_badarg(env);
    GET_PTR(param, 1);
    lfx_notify(app, param);
    enif_free(app);
    return make_nil(env);
}

static ERL_NIF_TERM nif_lfx_sequenced_notify(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    char* app = NULL;
    if (!inspect_cstr(env, argv[0], &app)) return enif_make_badarg(env);
    GET_PTR(param, 1);
    lfx_sequenced_notify(app, param);
    enif_free(app);
    return make_nil(env);
}

/* ---------------------------------------------------------------------------
 * Remote invocation -- 32-byte UID
 * ------------------------------------------------------------------------- */

static ERL_NIF_TERM nif_lfx_uid_call(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    const uint8_t* uid = NULL;
    size_t ulen = 0;
    if (!inspect_bin(env, argv[0], &uid, &ulen) || ulen != 32) return enif_make_badarg(env);
    GET_PTR(param, 1);
    uint64_t timeout_ms = 0;
    if (!get_u64(env, argv[2], &timeout_ms)) return enif_make_badarg(env);
    return make_ptr(env, lfx_uid_call(uid, param, timeout_ms));
}

static ERL_NIF_TERM nif_lfx_uid_async_call(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    const uint8_t* uid = NULL;
    size_t ulen = 0;
    if (!inspect_bin(env, argv[0], &uid, &ulen) || ulen != 32) return enif_make_badarg(env);
    GET_PTR(param, 1);
    int64_t tag = 0;
    if (!get_i64(env, argv[2], &tag)) return enif_make_badarg(env);
    return make_bool(env, lfx_uid_async_call(uid, param, (int32_t)tag) == 1);
}

static ERL_NIF_TERM nif_lfx_uid_async_sequenced_call(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    const uint8_t* uid = NULL;
    size_t ulen = 0;
    if (!inspect_bin(env, argv[0], &uid, &ulen) || ulen != 32) return enif_make_badarg(env);
    GET_PTR(param, 1);
    int64_t tag = 0;
    if (!get_i64(env, argv[2], &tag)) return enif_make_badarg(env);
    return make_bool(env, lfx_uid_async_sequenced_call(uid, param, (int32_t)tag) == 1);
}

static ERL_NIF_TERM nif_lfx_uid_notify(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    const uint8_t* uid = NULL;
    size_t ulen = 0;
    if (!inspect_bin(env, argv[0], &uid, &ulen) || ulen != 32) return enif_make_badarg(env);
    GET_PTR(param, 1);
    lfx_uid_notify(uid, param);
    return make_nil(env);
}

static ERL_NIF_TERM nif_lfx_uid_sequenced_notify(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    const uint8_t* uid = NULL;
    size_t ulen = 0;
    if (!inspect_bin(env, argv[0], &uid, &ulen) || ulen != 32) return enif_make_badarg(env);
    GET_PTR(param, 1);
    lfx_uid_sequenced_notify(uid, param);
    return make_nil(env);
}

/* ---------------------------------------------------------------------------
 * Remote invocation -- P2P group name
 * ------------------------------------------------------------------------- */

static ERL_NIF_TERM nif_lfx_p2pname_call(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    char* name = NULL;
    if (!inspect_cstr(env, argv[0], &name)) return enif_make_badarg(env);
    GET_PTR(param, 1);
    uint64_t timeout_ms = 0;
    if (!get_u64(env, argv[2], &timeout_ms)) { enif_free(name); return enif_make_badarg(env); }
    void* out = lfx_p2pname_call(name, param, timeout_ms);
    enif_free(name);
    return make_ptr(env, out);
}

static ERL_NIF_TERM nif_lfx_p2pname_async_call(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    char* name = NULL;
    if (!inspect_cstr(env, argv[0], &name)) return enif_make_badarg(env);
    GET_PTR(param, 1);
    int64_t tag = 0;
    if (!get_i64(env, argv[2], &tag)) { enif_free(name); return enif_make_badarg(env); }
    int rc = lfx_p2pname_async_call(name, param, (int32_t)tag);
    enif_free(name);
    return make_bool(env, rc == 1);
}

static ERL_NIF_TERM nif_lfx_p2pname_async_sequenced_call(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    char* name = NULL;
    if (!inspect_cstr(env, argv[0], &name)) return enif_make_badarg(env);
    GET_PTR(param, 1);
    int64_t tag = 0;
    if (!get_i64(env, argv[2], &tag)) { enif_free(name); return enif_make_badarg(env); }
    int rc = lfx_p2pname_async_sequenced_call(name, param, (int32_t)tag);
    enif_free(name);
    return make_bool(env, rc == 1);
}

static ERL_NIF_TERM nif_lfx_p2pname_notify(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    char* name = NULL;
    if (!inspect_cstr(env, argv[0], &name)) return enif_make_badarg(env);
    GET_PTR(param, 1);
    lfx_p2pname_notify(name, param);
    enif_free(name);
    return make_nil(env);
}

static ERL_NIF_TERM nif_lfx_p2pname_sequenced_notify(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    char* name = NULL;
    if (!inspect_cstr(env, argv[0], &name)) return enif_make_badarg(env);
    GET_PTR(param, 1);
    lfx_p2pname_sequenced_notify(name, param);
    enif_free(name);
    return make_nil(env);
}

/* ---------------------------------------------------------------------------
 * Queries, options, status, network events
 * ------------------------------------------------------------------------- */

static ERL_NIF_TERM nif_lfx_check_app(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    char* name = NULL;
    if (!inspect_cstr(env, argv[0], &name)) return enif_make_badarg(env);
    int rc = lfx_check_app(name);
    enif_free(name);
    return make_bool(env, rc == 1);
}

static ERL_NIF_TERM nif_lfx_check_api(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    char* app = NULL;
    char* api = NULL;
    if (!inspect_cstr(env, argv[0], &app)) return enif_make_badarg(env);
    if (!inspect_cstr(env, argv[1], &api)) { enif_free(app); return enif_make_badarg(env); }
    int rc = lfx_check_api(app, api);
    enif_free(app);
    enif_free(api);
    return make_bool(env, rc == 1);
}

static ERL_NIF_TERM nif_lfx_check_uid(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    const uint8_t* uid = NULL;
    size_t ulen = 0;
    if (!inspect_bin(env, argv[0], &uid, &ulen)) return enif_make_badarg(env);
    if (ulen != 32) return make_bool(env, 0);
    return make_bool(env, lfx_check_uid(uid) == 1);
}

static ERL_NIF_TERM nif_lfx_check_uid_api(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    const uint8_t* uid = NULL;
    size_t ulen = 0;
    if (!inspect_bin(env, argv[0], &uid, &ulen)) return enif_make_badarg(env);
    char* api = NULL;
    if (!inspect_cstr(env, argv[1], &api)) return enif_make_badarg(env);
    int rc = 0;
    if (ulen == 32) rc = lfx_check_uid_api(uid, api);
    enif_free(api);
    return make_bool(env, rc == 1);
}

static ERL_NIF_TERM nif_lfx_check_p2pname(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    char* name = NULL;
    if (!inspect_cstr(env, argv[0], &name)) return enif_make_badarg(env);
    int rc = lfx_check_p2pname(name);
    enif_free(name);
    return make_bool(env, rc == 1);
}

static ERL_NIF_TERM nif_lfx_check_p2pname_api(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    char* name = NULL;
    char* api = NULL;
    if (!inspect_cstr(env, argv[0], &name)) return enif_make_badarg(env);
    if (!inspect_cstr(env, argv[1], &api)) { enif_free(name); return enif_make_badarg(env); }
    int rc = lfx_check_p2pname_api(name, api);
    enif_free(name);
    enif_free(api);
    return make_bool(env, rc == 1);
}

static ERL_NIF_TERM nif_lfx_set_option(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    char* opt = NULL;
    char* val = NULL;
    if (!inspect_cstr(env, argv[0], &opt)) return enif_make_badarg(env);
    if (!inspect_cstr(env, argv[1], &val)) { enif_free(opt); return enif_make_badarg(env); }
    lfx_set_option(opt, val);
    enif_free(opt);
    enif_free(val);
    return make_nil(env);
}

static ERL_NIF_TERM nif_lfx_get_option(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    char* opt = NULL;
    if (!inspect_cstr(env, argv[0], &opt)) return enif_make_badarg(env);
    char buf[2048];
    memset(buf, 0, sizeof(buf));
    lfx_get_option(opt, buf, (int32_t)sizeof(buf));
    enif_free(opt);
    buf[sizeof(buf) - 1] = 0;
    return make_cstr(env, buf);
}

static ERL_NIF_TERM nif_lfx_status_count(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc; (void)argv;
    return enif_make_int(env, lfx_status_count());
}

static ERL_NIF_TERM nif_lfx_get_status(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc; (void)argv;
    char buf[2048];
    memset(buf, 0, sizeof(buf));
    lfx_get_status(buf, (int32_t)sizeof(buf));
    buf[sizeof(buf) - 1] = 0;
    return make_cstr(env, buf);
}

static ERL_NIF_TERM nif_lfx_post_status(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    char* msg = NULL;
    if (!inspect_cstr(env, argv[0], &msg)) return enif_make_badarg(env);
    lfx_post_status(msg);
    enif_free(msg);
    return make_nil(env);
}

static ERL_NIF_TERM nif_lfx_set_network_event(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[])
{
    (void)argc;
    int64_t enable = 0;
    if (!get_i64(env, argv[0], &enable)) return enif_make_badarg(env);
    lfx_set_network_event((int)enable);
    return make_nil(env);
}

/* ---------------------------------------------------------------------------
 * NIF registration table
 * ------------------------------------------------------------------------- */

#define DIRTY_IO ERL_NIF_DIRTY_JOB_IO_BOUND

static ErlNifFunc nif_funcs[] = {
    /* lifecycle */
    {"lfx_load", 1, nif_lfx_load, DIRTY_IO},
    {"lfx_loaded", 0, nif_lfx_loaded, 0},
    {"lfx_last_error", 0, nif_lfx_last_error, 0},
    {"lfx_version", 0, nif_lfx_version, 0},
    {"lfx_unload", 0, nif_lfx_unload, DIRTY_IO},
    {"lfx_now_ms", 0, nif_lfx_now_ms, 0},
    {"lfx_sleep_ms", 1, nif_lfx_sleep_ms, DIRTY_IO},

    /* event queue */
    {"lfx_poll", 1, nif_lfx_poll, DIRTY_IO},
    {"lfx_event_reply", 1, nif_lfx_event_reply, 0},
    {"lfx_event_release", 1, nif_lfx_event_release, 0},
    {"lfx_events_clear", 0, nif_lfx_events_clear, 0},

    /* data handles */
    {"lfx_data_create", 1, nif_lfx_data_create, 0},
    {"lfx_data_create_permanent", 1, nif_lfx_data_create_permanent, 0},
    {"lfx_data_free", 1, nif_lfx_data_free, 0},
    {"lfx_data_write", 2, nif_lfx_data_write, 0},
    {"lfx_data_read", 2, nif_lfx_data_read, 0},
    {"lfx_data_pos", 1, nif_lfx_data_pos, 0},
    {"lfx_data_setpos", 2, nif_lfx_data_setpos, 0},
    {"lfx_data_size", 1, nif_lfx_data_size, 0},
    {"lfx_data_setsize", 2, nif_lfx_data_setsize, 0},
    {"lfx_data_p2p_uid", 1, nif_lfx_data_p2p_uid, 0},
    {"lfx_data_p2p_name", 1, nif_lfx_data_p2p_name, 0},

    /* typed writers */
    {"lfx_write_i8", 2, nif_lfx_write_i8, 0},
    {"lfx_write_u8", 2, nif_lfx_write_u8, 0},
    {"lfx_write_i16", 2, nif_lfx_write_i16, 0},
    {"lfx_write_u16", 2, nif_lfx_write_u16, 0},
    {"lfx_write_i32", 2, nif_lfx_write_i32, 0},
    {"lfx_write_u32", 2, nif_lfx_write_u32, 0},
    {"lfx_write_i64", 2, nif_lfx_write_i64, 0},
    {"lfx_write_u64", 2, nif_lfx_write_u64, 0},
    {"lfx_write_f32", 2, nif_lfx_write_f32, 0},
    {"lfx_write_f64", 2, nif_lfx_write_f64, 0},
    {"lfx_write_string", 2, nif_lfx_write_string, 0},
    {"lfx_write_bytes_z", 2, nif_lfx_write_bytes_z, 0},
    {"lfx_write_uid", 2, nif_lfx_write_uid, 0},

    /* typed readers */
    {"lfx_read_i8", 1, nif_lfx_read_i8, 0},
    {"lfx_read_u8", 1, nif_lfx_read_u8, 0},
    {"lfx_read_i16", 1, nif_lfx_read_i16, 0},
    {"lfx_read_u16", 1, nif_lfx_read_u16, 0},
    {"lfx_read_i32", 1, nif_lfx_read_i32, 0},
    {"lfx_read_u32", 1, nif_lfx_read_u32, 0},
    {"lfx_read_i64", 1, nif_lfx_read_i64, 0},
    {"lfx_read_u64", 1, nif_lfx_read_u64, 0},
    {"lfx_read_f32", 1, nif_lfx_read_f32, 0},
    {"lfx_read_f64", 1, nif_lfx_read_f64, 0},
    {"lfx_read_string", 1, nif_lfx_read_string, 0},
    {"lfx_read_bytes_z", 2, nif_lfx_read_bytes_z, 0},
    {"lfx_read_uid", 1, nif_lfx_read_uid, 0},

    /* app handles and registration */
    {"lfx_app_create", 2, nif_lfx_app_create, 0},
    {"lfx_app_free", 1, nif_lfx_app_free, 0},
    {"lfx_app_name", 1, nif_lfx_app_name, 0},
    {"lfx_generate_app_name", 0, nif_lfx_generate_app_name, 0},
    {"lfx_bind_app", 1, nif_lfx_bind_app, 0},
    {"lfx_register_call", 4, nif_lfx_register_call, 0},
    {"lfx_register_notify", 4, nif_lfx_register_notify, 0},
    {"lfx_unregister", 2, nif_lfx_unregister, 0},
    {"lfx_register_p2p_call", 3, nif_lfx_register_p2p_call, 0},
    {"lfx_register_p2p_notify", 3, nif_lfx_register_p2p_notify, 0},
    {"lfx_unregister_p2p", 1, nif_lfx_unregister_p2p, 0},

    /* framework preparation */
    {"lfx_reset_prepare", 0, nif_lfx_reset_prepare, 0},
    {"lfx_prepare_service", 2, nif_lfx_prepare_service, DIRTY_IO},
    {"lfx_prepare_client", 2, nif_lfx_prepare_client, DIRTY_IO},
    {"lfx_prepare_done", 0, nif_lfx_prepare_done, DIRTY_IO},
    {"lfx_exit_main_thread", 0, nif_lfx_exit_main_thread, 0},
    {"lfx_check_main_thread", 0, nif_lfx_check_main_thread, 0},
    {"lfx_shutdown", 0, nif_lfx_shutdown, DIRTY_IO},

    /* remote calls -- app name */
    {"lfx_call", 3, nif_lfx_call, DIRTY_IO},
    {"lfx_async_call", 3, nif_lfx_async_call, 0},
    {"lfx_async_sequenced_call", 3, nif_lfx_async_sequenced_call, 0},
    {"lfx_notify", 2, nif_lfx_notify, 0},
    {"lfx_sequenced_notify", 2, nif_lfx_sequenced_notify, 0},

    /* remote calls -- UID */
    {"lfx_uid_call", 3, nif_lfx_uid_call, DIRTY_IO},
    {"lfx_uid_async_call", 3, nif_lfx_uid_async_call, 0},
    {"lfx_uid_async_sequenced_call", 3, nif_lfx_uid_async_sequenced_call, 0},
    {"lfx_uid_notify", 2, nif_lfx_uid_notify, 0},
    {"lfx_uid_sequenced_notify", 2, nif_lfx_uid_sequenced_notify, 0},

    /* remote calls -- P2P name */
    {"lfx_p2pname_call", 3, nif_lfx_p2pname_call, DIRTY_IO},
    {"lfx_p2pname_async_call", 3, nif_lfx_p2pname_async_call, 0},
    {"lfx_p2pname_async_sequenced_call", 3, nif_lfx_p2pname_async_sequenced_call, 0},
    {"lfx_p2pname_notify", 2, nif_lfx_p2pname_notify, 0},
    {"lfx_p2pname_sequenced_notify", 2, nif_lfx_p2pname_sequenced_notify, 0},

    /* queries, options, status */
    {"lfx_check_app", 1, nif_lfx_check_app, 0},
    {"lfx_check_api", 2, nif_lfx_check_api, 0},
    {"lfx_check_uid", 1, nif_lfx_check_uid, 0},
    {"lfx_check_uid_api", 2, nif_lfx_check_uid_api, 0},
    {"lfx_check_p2pname", 1, nif_lfx_check_p2pname, 0},
    {"lfx_check_p2pname_api", 2, nif_lfx_check_p2pname_api, 0},
    {"lfx_set_option", 2, nif_lfx_set_option, 0},
    {"lfx_get_option", 1, nif_lfx_get_option, 0},
    {"lfx_status_count", 0, nif_lfx_status_count, 0},
    {"lfx_get_status", 0, nif_lfx_get_status, 0},
    {"lfx_post_status", 1, nif_lfx_post_status, 0},
    {"lfx_set_network_event", 1, nif_lfx_set_network_event, 0}
};

static int lf_nif_load(ErlNifEnv* env, void** priv_data, ERL_NIF_TERM load_info)
{
    (void)env; (void)load_info;
    *priv_data = NULL;
    return 0;
}

ERL_NIF_INIT(lf_nif, nif_funcs, lf_nif_load, NULL, NULL, NULL)