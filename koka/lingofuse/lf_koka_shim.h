#ifndef LF_KOKA_SHIM_H
#define LF_KOKA_SHIM_H

#include <stdint.h>
#include <string.h>
#include <stdlib.h>
#include "lf_bridge.h"
#define kk_i32_to_int(v) kk_integer_from_int32((v), kk_context())
#define kk_i64_to_int(v) kk_integer_from_int64((v), kk_context())

static lfx_event g_kk_ev;

static inline int32_t kk_lfx_load(const char* path) { return (int32_t)lfx_load(path); }
static inline int32_t kk_lfx_loaded(void) { return (int32_t)lfx_loaded(); }
static inline int32_t kk_lfx_unload(void) { lfx_unload(); return 1; }
static inline int32_t kk_lfx_poll(int32_t timeout_ms) { return (int32_t)lfx_poll(&g_kk_ev, timeout_ms); }
static inline int32_t kk_lfx_ev_kind(void) { return g_kk_ev.kind; }
static inline int32_t kk_lfx_ev_handler(void) { return g_kk_ev.handler; }
static inline int32_t kk_lfx_ev_event_id(void) { return g_kk_ev.event_id; }
static inline int32_t kk_lfx_ev_status(void) { return g_kk_ev.status; }
static inline intptr_t kk_lfx_ev_input(void) { return (intptr_t)g_kk_ev.input; }
static inline intptr_t kk_lfx_ev_output(void) { return (intptr_t)g_kk_ev.output; }
static inline int32_t kk_lfx_ev_reply(int32_t event_id) { return (int32_t)lfx_event_reply(event_id); }
static inline int32_t kk_lfx_ev_release(int32_t event_id) { return (int32_t)lfx_event_release(event_id); }

static inline intptr_t kk_lfx_data_create(const char* name) { return (intptr_t)lfx_data_create(name); }
static inline int32_t kk_lfx_data_free(intptr_t h) { lfx_data_free((void*)h); return 1; }
static inline int32_t kk_lfx_data_pos(intptr_t h) { return (int32_t)lfx_data_pos((void*)h); }
static inline int32_t kk_lfx_data_size(intptr_t h) { return (int32_t)lfx_data_size((void*)h); }
static inline int32_t kk_lfx_data_setpos(intptr_t h, int32_t p) { lfx_data_setpos((void*)h, p); return 1; }
static inline int32_t kk_lfx_data_setsize(intptr_t h, int32_t n) { lfx_data_setsize((void*)h, n); return 1; }
static inline int32_t kk_lfx_write_i32(intptr_t h, int32_t v) { return lfx_write_i32((void*)h, v); }
static inline int32_t kk_lfx_write_u32(intptr_t h, uint32_t v) { return lfx_write_u32((void*)h, v); }
static inline int32_t kk_lfx_write_i64(intptr_t h, int64_t v) { return lfx_write_i64((void*)h, v); }
static inline int32_t kk_lfx_write_u64(intptr_t h, uint64_t v) { return lfx_write_u64((void*)h, v); }
static inline int32_t kk_lfx_write_i16(intptr_t h, int32_t v) { return lfx_write_i16((void*)h, v); }
static inline int32_t kk_lfx_write_u16(intptr_t h, uint32_t v) { return lfx_write_u16((void*)h, v); }
static inline int32_t kk_lfx_write_i8(intptr_t h, int32_t v) { return lfx_write_i8((void*)h, v); }
static inline int32_t kk_lfx_write_u8(intptr_t h, uint32_t v) { return lfx_write_u8((void*)h, v); }
static inline int32_t kk_lfx_write_f32(intptr_t h, float v) { return lfx_write_f32((void*)h, v); }
static inline int32_t kk_lfx_write_f64(intptr_t h, double v) { return lfx_write_f64((void*)h, v); }
static inline int32_t kk_lfx_write_string(intptr_t h, const char* s) { return lfx_write_string((void*)h, s); }
static inline int32_t kk_lfx_write_bytes(intptr_t h, const void* p, int32_t n) { return (int32_t)lfx_data_write((void*)h, p, n); }
static inline int64_t kk_lfx_data_write(intptr_t h, const void* p, int64_t n) { return lfx_data_write((void*)h, p, n); }

static inline int32_t kk_lfx_read_i32(intptr_t h) { int32_t v = 0; lfx_read_i32((void*)h, &v); return v; }
static inline uint32_t kk_lfx_read_u32(intptr_t h) { uint32_t v = 0; lfx_read_u32((void*)h, &v); return v; }
static inline int64_t kk_lfx_read_i64(intptr_t h) { int64_t v = 0; lfx_read_i64((void*)h, &v); return v; }
static inline uint64_t kk_lfx_read_u64(intptr_t h) { uint64_t v = 0; lfx_read_u64((void*)h, &v); return v; }
static inline int32_t kk_lfx_read_i16(intptr_t h) { int32_t v = 0; lfx_read_i16((void*)h, &v); return v; }
static inline uint32_t kk_lfx_read_u16(intptr_t h) { uint32_t v = 0; lfx_read_u16((void*)h, &v); return v; }
static inline int32_t kk_lfx_read_i8(intptr_t h) { int32_t v = 0; lfx_read_i8((void*)h, &v); return v; }
static inline uint32_t kk_lfx_read_u8(intptr_t h) { uint32_t v = 0; lfx_read_u8((void*)h, &v); return v; }
static inline float kk_lfx_read_f32(intptr_t h) { float v = 0; lfx_read_f32((void*)h, &v); return v; }
static inline double kk_lfx_read_f64(intptr_t h) { double v = 0; lfx_read_f64((void*)h, &v); return v; }

static inline kk_string_t kk_lfx_read_string(intptr_t h, kk_context_t* ctx) {
  char* p = lfx_read_string_alloc((void*)h);
  if (p == NULL) return kk_string_alloc_from_utf8n(0, "", ctx);
  kk_string_t s = kk_string_alloc_dup_valid_utf8(p, ctx);
  lfx_free(p);
  return s;
}

static inline kk_string_t kk_lfx_cstr_to_string(const char* p, kk_context_t* ctx) {
  if (p == NULL) return kk_string_alloc_from_utf8n(0, "", ctx);
  return kk_string_alloc_dup_valid_utf8(p, ctx);
}

static inline kk_string_t kk_lfx_read_bytes_hex(intptr_t h, int32_t n, kk_context_t* ctx) {
  if (n < 0 || n > 64 * 1024 * 1024) return kk_string_alloc_from_utf8n(0, "", ctx);
  char* buf = (char*)malloc((size_t)n * 2 + 1);
  if (buf == NULL) return kk_string_alloc_from_utf8n(0, "", ctx);
  static const char* hx = "0123456789abcdef";
  int32_t i;
  for (i = 0; i < n; i++) {
    uint8_t b = 0;
    if (!lfx_read_u8((void*)h, (uint32_t*)&b)) { b = 0; }
    buf[i * 2] = hx[(b >> 4) & 15];
    buf[i * 2 + 1] = hx[b & 15];
  }
  buf[n * 2] = 0;
  kk_string_t s = kk_string_alloc_dup_valid_utf8(buf, ctx);
  free(buf);
  return s;
}

static inline int32_t kk_lfx_write_bytes_hex(intptr_t h, const char* hex) {
  size_t len = (hex == NULL) ? 0 : strlen(hex);
  size_t i;
  for (i = 0; i + 1 < len; i += 2) {
    uint32_t v = 0;
    char c = hex[i];
    if (c >= '0' && c <= '9') v = (uint32_t)(c - '0');
    else if (c >= 'a' && c <= 'f') v = (uint32_t)(c - 'a' + 10);
    else if (c >= 'A' && c <= 'F') v = (uint32_t)(c - 'A' + 10);
    v <<= 4;
    c = hex[i + 1];
    if (c >= '0' && c <= '9') v |= (uint32_t)(c - '0');
    else if (c >= 'a' && c <= 'f') v |= (uint32_t)(c - 'a' + 10);
    else if (c >= 'A' && c <= 'F') v |= (uint32_t)(c - 'A' + 10);
    if (!lfx_write_u8((void*)h, v)) return 0;
  }
  return 1;
}

static inline int32_t kk_lfx_p2p_uid_hex(intptr_t h, int32_t which, char* out) {
  uint8_t u[32];
  int ok;
  memset(u, 0, sizeof(u));
  if (which == 0) ok = lfx_data_p2p_uid((void*)h, u);
  else {
    uint8_t namebuf[256];
    if (!lfx_data_p2p_name((void*)h, (char*)namebuf, 256)) return 0;
    ok = lfx_data_p2p_uid((void*)h, u);
  }
  if (!ok) return 0;
  static const char* hx = "0123456789abcdef";
  for (int i = 0; i < 32; i++) {
    out[i * 2] = hx[(u[i] >> 4) & 15];
    out[i * 2 + 1] = hx[u[i] & 15];
  }
  out[64] = 0;
  return 1;
}

static inline int kk_lfx_hex32(const char* hex, uint8_t* out);
static inline int32_t kk_lfx_write_uid_hex(intptr_t h, const char* hex) { uint8_t u[32]; if (!kk_lfx_hex32(hex, u)) return 0; return lfx_write_uid((void*)h, u); }
static inline kk_string_t kk_lfx_getenv(const char* name, kk_context_t* ctx) { const char* v = getenv(name); if (!v) return kk_string_alloc_from_utf8n(0, "", ctx); return kk_string_alloc_dup_valid_utf8(v, ctx); }
static inline kk_string_t kk_lfx_read_uid_hex(intptr_t h, kk_context_t* ctx) {
  uint8_t u[32];
  char out[65];
  int i;
  static const char* hx = "0123456789abcdef";
  if (!lfx_read_uid((void*)h, u)) return kk_string_alloc_from_utf8n(0, "", ctx);
  for (i = 0; i < 32; i++) { out[i*2] = hx[(u[i] >> 4) & 15]; out[i*2+1] = hx[u[i] & 15]; }
  out[64] = 0;
  return kk_string_alloc_dup_valid_utf8(out, ctx);
}
static inline kk_string_t kk_lfx_p2p_uid(intptr_t h, kk_context_t* ctx) {
  char buf[65];
  if (!kk_lfx_p2p_uid_hex(h, 0, buf)) return kk_string_alloc_from_utf8n(0, "", ctx);
  return kk_string_alloc_dup_valid_utf8(buf, ctx);
}

static inline kk_string_t kk_lfx_p2p_name(intptr_t h, kk_context_t* ctx) {
  char buf[256];
  memset(buf, 0, sizeof(buf));
  if (!lfx_data_p2p_name((void*)h, buf, 256)) return kk_string_alloc_from_utf8n(0, "", ctx);
  return kk_string_alloc_dup_valid_utf8(buf, ctx);
}

static inline intptr_t kk_lfx_app_create(const char* name, const char* desc) { return (intptr_t)lfx_app_create(name, desc); }
static inline int32_t kk_lfx_app_free(intptr_t app) { lfx_app_free((void*)app); return 1; }
static inline int32_t kk_lfx_register_call(intptr_t app, int32_t hid, const char* method, const char* desc) { return lfx_register_call((void*)app, hid, method, desc); }
static inline int32_t kk_lfx_register_notify(intptr_t app, int32_t hid, const char* method, const char* desc) { return lfx_register_notify((void*)app, hid, method, desc); }
static inline int32_t kk_lfx_register_p2p_call(int32_t hid, const char* method, const char* desc) { return lfx_register_p2p_call(hid, method, desc); }
static inline int32_t kk_lfx_register_p2p_notify(int32_t hid, const char* method, const char* desc) { return lfx_register_p2p_notify(hid, method, desc); }
static inline int32_t kk_lfx_reset_prepare(void) { lfx_reset_prepare(); return 1; }
static inline int32_t kk_lfx_prepare_service(const char* listen_addr, const char* physics_addr) { return lfx_prepare_service(listen_addr, physics_addr); }
static inline int32_t kk_lfx_prepare_client(const char* physics_addr, intptr_t app) { return lfx_prepare_client(physics_addr, (void*)app); }
static inline int32_t kk_lfx_prepare_done(void) { return lfx_prepare_done(); }
static inline int32_t kk_lfx_exit_main_thread(void) { lfx_exit_main_thread(); return 1; }
static inline int32_t kk_lfx_shutdown(void) { lfx_shutdown(); return 1; }
static inline intptr_t kk_lfx_call(const char* app, intptr_t param, int64_t timeout_ms) { return (intptr_t)lfx_call(app, (void*)param, (uint64_t)timeout_ms); }
static inline int32_t kk_lfx_async_call(const char* app, intptr_t param, int32_t tag) { return lfx_async_call(app, (void*)param, tag); }
static inline int32_t kk_lfx_notify(const char* app, intptr_t param) { lfx_notify(app, (void*)param); return 1; }
static inline int kk_lfx_hex32(const char* hex, uint8_t* out) {
  int i;
  if (!hex || !out) return 0;
  for (i = 0; i < 32; i++) {
    int hi = 0, lo = 0, j;
    for (j = 0; j < 2; j++) {
      char ch = hex[i * 2 + j];
      int v = -1;
      if (ch >= '0' && ch <= '9') v = ch - '0';
      else if (ch >= 'a' && ch <= 'f') v = ch - 'a' + 10;
      else if (ch >= 'A' && ch <= 'F') v = ch - 'A' + 10;
      if (v < 0) return 0;
      if (j == 0) hi = v; else lo = v;
    }
    out[i] = (uint8_t)((hi << 4) | lo);
  }
  return 1;
}
static inline intptr_t kk_lfx_uid_call(const char* uid, intptr_t param, int64_t timeout_ms) { uint8_t u[32]; if (!kk_lfx_hex32(uid, u)) return 0; return (intptr_t)lfx_uid_call(u, (void*)param, (uint64_t)timeout_ms); }
static inline int32_t kk_lfx_uid_async_call(const char* uid, intptr_t param, int32_t tag) { uint8_t u[32]; if (!kk_lfx_hex32(uid, u)) return 0; return lfx_uid_async_call(u, (void*)param, tag); }
static inline int32_t kk_lfx_uid_notify(const char* uid, intptr_t param) { uint8_t u[32]; if (!kk_lfx_hex32(uid, u)) return 0; lfx_uid_notify(u, (void*)param); return 1; }
static inline intptr_t kk_lfx_p2pname_call(const char* name, intptr_t param, int64_t timeout_ms) { return (intptr_t)lfx_p2pname_call(name, (void*)param, (uint64_t)timeout_ms); }
static inline int32_t kk_lfx_p2pname_async_call(const char* name, intptr_t param, int32_t tag) { return lfx_p2pname_async_call(name, (void*)param, tag); }
static inline int32_t kk_lfx_p2pname_notify(const char* name, intptr_t param) { lfx_p2pname_notify(name, (void*)param); return 1; }
static inline int32_t kk_lfx_check_app(const char* app) { return lfx_check_app(app); }
static inline int32_t kk_lfx_check_api(const char* app, const char* api) { return lfx_check_api(app, api); }
static inline int32_t kk_lfx_now_ms(void) { return (int32_t)lfx_now_ms(); }
static inline int32_t kk_lfx_sleep_ms(int32_t ms) { lfx_sleep_ms(ms); return 1; }
static inline int32_t kk_lfx_set_option(const char* opt, const char* val) { lfx_set_option(opt, val); return 1; }

static inline int32_t kk_lfx_flush(void) { fflush(NULL); return 1; }
static inline int32_t kk_lfx_getenv_int(const char* name, int32_t def) { const char* v = getenv(name); if (!v || !*v) return def; return (int32_t)atoi(v); }

/* ---- minimal JSON request helpers for generated MCP providers ---- */
static inline const char* kk_lfx_json_skip_ws(const char* p) {
  while (p && (*p == ' ' || *p == '\t' || *p == '\r' || *p == '\n')) p++;
  return p;
}
static inline const char* kk_lfx_json_find_value(const char* json, const char* key) {
  char pat[256];
  size_t i, kl;
  const char* p;
  if (!json || !key) return NULL;
  kl = strlen(key);
  if (kl + 3 >= sizeof(pat)) return NULL;
  pat[0] = '"';
  memcpy(pat + 1, key, kl);
  pat[kl + 1] = '"';
  pat[kl + 2] = 0;
  p = json;
  while ((p = strstr(p, pat)) != NULL) {
    const char* q = kk_lfx_json_skip_ws(p + kl + 2);
    if (*q == ':') {
      q = kk_lfx_json_skip_ws(q + 1);
      return q;
    }
    p += kl + 2;
  }
  return NULL;
}
static inline int32_t kk_lfx_json_is_object(const char* json) {
  const char* p;
  const char* e;
  if (!json) return 0;
  p = kk_lfx_json_skip_ws(json);
  if (*p != '{') return 0;
  e = json + strlen(json);
  while (e > p && (e[-1] == ' ' || e[-1] == '\t' || e[-1] == '\r' || e[-1] == '\n')) e--;
  return (e > p && e[-1] == '}') ? 1 : 0;
}
static inline int64_t kk_lfx_json_get_i64(const char* json, const char* key) {
  const char* v = kk_lfx_json_find_value(json, key);
  if (!v) return 0;
  if (*v == '"') v++;
  return (int64_t)strtoll(v, NULL, 10);
}
static inline double kk_lfx_json_get_f64(const char* json, const char* key) {
  const char* v = kk_lfx_json_find_value(json, key);
  if (!v) return 0.0;
  if (*v == '"') v++;
  return strtod(v, NULL);
}
static inline kk_string_t kk_lfx_json_get_str(const char* json, const char* key, kk_context_t* ctx) {
  const char* v = kk_lfx_json_find_value(json, key);
  char* buf;
  size_t cap = 0, n = 0;
  if (!v) return kk_string_alloc_from_utf8n(0, "", ctx);
  if (*v != '"') {
    const char* e = v;
    while (*e && *e != ',' && *e != '}' && *e != ' ' && *e != '\r' && *e != '\n' && *e != '\t') e++;
    return kk_string_alloc_dup_valid_utf8((char*)v, ctx);
  }
  v++;
  cap = strlen(v) + 1;
  buf = (char*)malloc(cap);
  if (!buf) return kk_string_alloc_from_utf8n(0, "", ctx);
  while (*v && *v != '"') {
    if (*v == '\\' && v[1]) {
      v++;
      switch (*v) {
        case 'n': buf[n++] = '\n'; break;
        case 'r': buf[n++] = '\r'; break;
        case 't': buf[n++] = '\t'; break;
        default: buf[n++] = *v; break;
      }
      v++;
    } else {
      buf[n++] = *v++;
    }
  }
  buf[n] = 0;
  kk_string_t s = kk_string_alloc_dup_valid_utf8(buf, ctx);
  free(buf);
  return s;
}
static inline kk_string_t kk_lfx_json_escape(const char* src, kk_context_t* ctx) {
  size_t len, i, n = 0;
  char* out;
  if (!src) return kk_string_alloc_from_utf8n(0, "", ctx);
  len = strlen(src);
  out = (char*)malloc(len * 6 + 1);
  if (!out) return kk_string_alloc_from_utf8n(0, "", ctx);
  for (i = 0; i < len; i++) {
    unsigned char c = (unsigned char)src[i];
    if (c == '"' || c == '\\') { out[n++] = '\\'; out[n++] = (char)c; }
    else if (c == '\n') { out[n++] = '\\'; out[n++] = 'n'; }
    else if (c == '\r') { out[n++] = '\\'; out[n++] = 'r'; }
    else if (c == '\t') { out[n++] = '\\'; out[n++] = 't'; }
    else out[n++] = (char)c;
  }
  out[n] = 0;
  kk_string_t s = kk_string_alloc_dup_valid_utf8(out, ctx);
  free(out);
  return s;
}
static inline int32_t kk_lfx_str_contains(const char* s, const char* sub) { return (s && sub && strstr(s, sub)) ? 1 : 0; }
#endif







