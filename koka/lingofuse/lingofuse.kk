module lingofuse

// Thin flat C ABI binding over LingoFuse64.dll for Koka.
// Generated code uses lfhandle = intptr_t and these functions directly.
import std/core/undiv
import std/num/int32
import std/num/int64
import std/num/float64

extern import
  c file "lf_koka_all.c"
  c file "lf_koka_shim.h"

pub alias lfhandle = intptr_t

extern lf_load_raw(s : string) : int32
  c inline "kk_lfx_load(kk_string_cbuf_borrow(#1, NULL, kk_context()))"
pub fun load(path : string) : int
  lf_load_raw(path).int
pub extern loaded() : int
  c inline "kk_i32_to_int(kk_lfx_loaded())"
pub extern last_error() : string
  c inline "kk_lfx_cstr_to_string(lfx_last_error(), kk_context())"
pub extern bridge_version() : string
  c inline "kk_lfx_cstr_to_string(lfx_version(), kk_context())"
pub extern unload() : int
  c inline "kk_i32_to_int(kk_lfx_unload())"
pub fun free_handle(h : lfhandle) : int
  0

pub extern now_ms() : int
  c inline "kk_i32_to_int(kk_lfx_now_ms())"
pub extern sleep_ms(ms : int) : int
  c inline "kk_i32_to_int(kk_lfx_sleep_ms(kk_integer_clamp32(#1, kk_context())))"

// ---- event polling ----
pub extern poll(timeout_ms : int) : int
  c inline "kk_i32_to_int(kk_lfx_poll(kk_integer_clamp32(#1, kk_context())))"
pub extern ev_kind() : int
  c inline "kk_i32_to_int(kk_lfx_ev_kind())"
pub extern ev_handler() : int
  c inline "kk_i32_to_int(kk_lfx_ev_handler())"
pub extern ev_event_id() : int
  c inline "kk_i32_to_int(kk_lfx_ev_event_id())"
pub extern ev_status() : int
  c inline "kk_i32_to_int(kk_lfx_ev_status())"
pub extern ev_input() : lfhandle
  c inline "kk_lfx_ev_input()"
pub extern ev_output() : lfhandle
  c inline "kk_lfx_ev_output()"
pub extern ev_reply(event_id : int) : int
  c inline "kk_i32_to_int(kk_lfx_ev_reply(kk_integer_clamp32(#1, kk_context())))"
pub extern ev_release(event_id : int) : int
  c inline "kk_i32_to_int(kk_lfx_ev_release(kk_integer_clamp32(#1, kk_context())))"

// ---- data lfhandles ----
extern lf_data_create_raw(s : string) : lfhandle
  c inline "kk_lfx_data_create(kk_string_cbuf_borrow(#1, NULL, kk_context()))"
pub fun data_create(name : string) : lfhandle
  lf_data_create_raw(name)
pub extern data_free(h : lfhandle) : int
  c inline "kk_i32_to_int(kk_lfx_data_free((intptr_t)#1))"
pub extern data_pos(h : lfhandle) : int
  c inline "kk_i32_to_int(kk_lfx_data_pos((intptr_t)#1))"
pub extern data_size(h : lfhandle) : int
  c inline "kk_i32_to_int(kk_lfx_data_size((intptr_t)#1))"
pub extern data_setpos(h : lfhandle, p : int) : int
  c inline "kk_i32_to_int(kk_lfx_data_setpos((intptr_t)#1, kk_integer_clamp32(#2, kk_context())))"
pub extern data_setsize(h : lfhandle, n : int) : int
  c inline "kk_i32_to_int(kk_lfx_data_setsize((intptr_t)#1, kk_integer_clamp32(#2, kk_context())))"

pub extern write_i32(h : lfhandle, v : int) : int
  c inline "kk_i32_to_int(kk_lfx_write_i32((intptr_t)#1, kk_integer_clamp32(#2, kk_context())))"
pub extern write_u32(h : lfhandle, v : int) : int
  c inline "kk_i32_to_int(kk_lfx_write_u32((intptr_t)#1, (uint32_t)kk_integer_clamp32(#2, kk_context())))"
pub extern write_i64(h : lfhandle, v : int) : int
  c inline "kk_i32_to_int(kk_lfx_write_i64((intptr_t)#1, kk_integer_clamp64(#2, kk_context())))"
pub extern write_u64(h : lfhandle, v : int) : int
  c inline "kk_i32_to_int(kk_lfx_write_u64((intptr_t)#1, (uint64_t)kk_integer_clamp64(#2, kk_context())))"
pub extern write_i16(h : lfhandle, v : int) : int
  c inline "kk_i32_to_int(kk_lfx_write_i16((intptr_t)#1, kk_integer_clamp32(#2, kk_context())))"
pub extern write_u16(h : lfhandle, v : int) : int
  c inline "kk_i32_to_int(kk_lfx_write_u16((intptr_t)#1, (uint32_t)kk_integer_clamp32(#2, kk_context())))"
pub extern write_i8(h : lfhandle, v : int) : int
  c inline "kk_i32_to_int(kk_lfx_write_i8((intptr_t)#1, kk_integer_clamp32(#2, kk_context())))"
pub extern write_u8(h : lfhandle, v : int) : int
  c inline "kk_i32_to_int(kk_lfx_write_u8((intptr_t)#1, (uint32_t)kk_integer_clamp32(#2, kk_context())))"
pub extern write_f64(h : lfhandle, v : float64) : int
  c inline "kk_i32_to_int(kk_lfx_write_f64((intptr_t)#1, (double)#2))"
pub extern write_f32(h : lfhandle, v : float64) : int
  c inline "kk_i32_to_int(kk_lfx_write_f32((intptr_t)#1, (float)#2))"
extern lf_write_string_raw(h : lfhandle, s : string) : int32
  c inline "kk_lfx_write_string((intptr_t)#1, kk_string_cbuf_borrow(#2, NULL, kk_context()))"
pub fun write_string(h : lfhandle, s : string) : int
  lf_write_string_raw(h, s).int
pub extern write_bytes_hex(h : lfhandle, hex : string) : int
  c inline "kk_i32_to_int(kk_lfx_write_bytes_hex((intptr_t)#1, kk_string_cbuf_borrow(#2, NULL, kk_context())))"

pub extern read_i32(h : lfhandle) : int
  c inline "kk_i32_to_int(kk_lfx_read_i32((intptr_t)#1))"
pub extern read_u32(h : lfhandle) : int
  c inline "kk_i32_to_int((int32_t)kk_lfx_read_u32((intptr_t)#1))"
pub extern read_i64(h : lfhandle) : int
  c inline "kk_i64_to_int(kk_lfx_read_i64((intptr_t)#1))"
pub extern read_u64(h : lfhandle) : int
  c inline "kk_i64_to_int((int64_t)kk_lfx_read_u64((intptr_t)#1))"
pub extern read_i16(h : lfhandle) : int
  c inline "kk_i32_to_int(kk_lfx_read_i16((intptr_t)#1))"
pub extern read_u16(h : lfhandle) : int
  c inline "kk_i32_to_int((int32_t)kk_lfx_read_u16((intptr_t)#1))"
pub extern read_i8(h : lfhandle) : int
  c inline "kk_i32_to_int(kk_lfx_read_i8((intptr_t)#1))"
pub extern read_u8(h : lfhandle) : int
  c inline "kk_i32_to_int((int32_t)kk_lfx_read_u8((intptr_t)#1))"
pub extern read_f64(h : lfhandle) : float64
  c inline "kk_lfx_read_f64((intptr_t)#1)"
pub extern read_f32(h : lfhandle) : float64
  c inline "(double)kk_lfx_read_f32((intptr_t)#1)"
pub extern read_string(h : lfhandle) : string
  c inline "kk_lfx_read_string((intptr_t)#1, kk_context())"
pub extern read_bytes_hex(h : lfhandle, n : int) : string
  c inline "kk_lfx_read_bytes_hex((intptr_t)#1, kk_integer_clamp32(#2, kk_context()), kk_context())"
pub extern p2p_uid(h : lfhandle) : string
  c inline "kk_lfx_p2p_uid((intptr_t)#1, kk_context())"
pub extern p2p_name(h : lfhandle) : string
  c inline "kk_lfx_p2p_name((intptr_t)#1, kk_context())"

// ---- apps and framework ----
extern lf_app_create_raw(name : string, desc : string) : lfhandle
  c inline "kk_lfx_app_create(kk_string_cbuf_borrow(#1, NULL, kk_context()), kk_string_cbuf_borrow(#2, NULL, kk_context()))"
pub fun app_create(name : string, desc : string) : lfhandle
  lf_app_create_raw(name, desc)
pub extern app_free(app : lfhandle) : int
  c inline "kk_i32_to_int(kk_lfx_app_free((intptr_t)#1))"
extern lf_register_call_raw(app : lfhandle, hid : int, method : string, desc : string) : int32
  c inline "kk_lfx_register_call((intptr_t)#1, kk_integer_clamp32(#2, kk_context()), kk_string_cbuf_borrow(#3, NULL, kk_context()), kk_string_cbuf_borrow(#4, NULL, kk_context()))"
pub fun register_call(app : lfhandle, hid : int, method : string, desc : string) : int
  lf_register_call_raw(app, hid, method, desc).int
extern lf_register_notify_raw(app : lfhandle, hid : int, method : string, desc : string) : int32
  c inline "kk_lfx_register_notify((intptr_t)#1, kk_integer_clamp32(#2, kk_context()), kk_string_cbuf_borrow(#3, NULL, kk_context()), kk_string_cbuf_borrow(#4, NULL, kk_context()))"
pub fun register_notify(app : lfhandle, hid : int, method : string, desc : string) : int
  lf_register_notify_raw(app, hid, method, desc).int
extern lf_register_p2p_call_raw(hid : int, method : string, desc : string) : int32
  c inline "kk_lfx_register_p2p_call(kk_integer_clamp32(#1, kk_context()), kk_string_cbuf_borrow(#2, NULL, kk_context()), kk_string_cbuf_borrow(#3, NULL, kk_context()))"
pub fun register_p2p_call(hid : int, method : string, desc : string) : int
  lf_register_p2p_call_raw(hid, method, desc).int
extern lf_register_p2p_notify_raw(hid : int, method : string, desc : string) : int32
  c inline "kk_lfx_register_p2p_notify(kk_integer_clamp32(#1, kk_context()), kk_string_cbuf_borrow(#2, NULL, kk_context()), kk_string_cbuf_borrow(#3, NULL, kk_context()))"
pub fun register_p2p_notify(hid : int, method : string, desc : string) : int
  lf_register_p2p_notify_raw(hid, method, desc).int

pub extern reset_prepare() : int
  c inline "kk_i32_to_int(kk_lfx_reset_prepare())"
extern lf_prepare_service_raw(listen_addr : string, physics_addr : string) : int32
  c inline "kk_lfx_prepare_service(kk_string_cbuf_borrow(#1, NULL, kk_context()), kk_string_cbuf_borrow(#2, NULL, kk_context()))"
pub fun prepare_service(listen_addr : string, physics_addr : string) : int
  lf_prepare_service_raw(listen_addr, physics_addr).int
extern lf_prepare_client_raw(physics_addr : string, app : lfhandle) : int32
  c inline "kk_lfx_prepare_client(kk_string_cbuf_borrow(#1, NULL, kk_context()), (intptr_t)#2)"
pub fun prepare_client(physics_addr : string, app : lfhandle) : int
  lf_prepare_client_raw(physics_addr, app).int
pub extern prepare_done() : int
  c inline "kk_i32_to_int(kk_lfx_prepare_done())"
pub extern exit_main_thread() : int
  c inline "kk_i32_to_int(kk_lfx_exit_main_thread())"
pub extern shutdown() : int
  c inline "kk_i32_to_int(kk_lfx_shutdown())"

extern lf_call_raw(app : string, param : lfhandle, timeout_ms : int) : lfhandle
  c inline "kk_lfx_call(kk_string_cbuf_borrow(#1, NULL, kk_context()), (intptr_t)#2, kk_integer_clamp64(#3, kk_context()))"
pub fun call(app : string, param : lfhandle, timeout_ms : int) : lfhandle
  lf_call_raw(app, param, timeout_ms)
extern lf_async_call_raw(app : string, param : lfhandle, tag : int) : int32
  c inline "kk_lfx_async_call(kk_string_cbuf_borrow(#1, NULL, kk_context()), (intptr_t)#2, kk_integer_clamp32(#3, kk_context()))"
pub fun async_call(app : string, param : lfhandle, tag : int) : int
  lf_async_call_raw(app, param, tag).int
extern lf_notify_raw(app : string, param : lfhandle) : int32
  c inline "kk_lfx_notify(kk_string_cbuf_borrow(#1, NULL, kk_context()), (intptr_t)#2)"
pub fun notify(app : string, param : lfhandle) : int
  lf_notify_raw(app, param).int
extern lf_uid_call_raw(uid : string, param : lfhandle, timeout_ms : int) : lfhandle
  c inline "kk_lfx_uid_call(kk_string_cbuf_borrow(#1, NULL, kk_context()), (intptr_t)#2, kk_integer_clamp64(#3, kk_context()))"
pub fun uid_call(uid : string, param : lfhandle, timeout_ms : int) : lfhandle
  lf_uid_call_raw(uid, param, timeout_ms)
extern lf_uid_async_call_raw(uid : string, param : lfhandle, tag : int) : int32
  c inline "kk_lfx_uid_async_call(kk_string_cbuf_borrow(#1, NULL, kk_context()), (intptr_t)#2, kk_integer_clamp32(#3, kk_context()))"
pub fun uid_async_call(uid : string, param : lfhandle, tag : int) : int
  lf_uid_async_call_raw(uid, param, tag).int
extern lf_uid_notify_raw(uid : string, param : lfhandle) : int32
  c inline "kk_lfx_uid_notify(kk_string_cbuf_borrow(#1, NULL, kk_context()), (intptr_t)#2)"
pub fun uid_notify(uid : string, param : lfhandle) : int
  lf_uid_notify_raw(uid, param).int
extern lf_p2pname_call_raw(name : string, param : lfhandle, timeout_ms : int) : lfhandle
  c inline "kk_lfx_p2pname_call(kk_string_cbuf_borrow(#1, NULL, kk_context()), (intptr_t)#2, kk_integer_clamp64(#3, kk_context()))"
pub fun p2pname_call(name : string, param : lfhandle, timeout_ms : int) : lfhandle
  lf_p2pname_call_raw(name, param, timeout_ms)
extern lf_p2pname_async_call_raw(name : string, param : lfhandle, tag : int) : int32
  c inline "kk_lfx_p2pname_async_call(kk_string_cbuf_borrow(#1, NULL, kk_context()), (intptr_t)#2, kk_integer_clamp32(#3, kk_context()))"
pub fun p2pname_async_call(name : string, param : lfhandle, tag : int) : int
  lf_p2pname_async_call_raw(name, param, tag).int
extern lf_p2pname_notify_raw(name : string, param : lfhandle) : int32
  c inline "kk_lfx_p2pname_notify(kk_string_cbuf_borrow(#1, NULL, kk_context()), (intptr_t)#2)"
pub fun p2pname_notify(name : string, param : lfhandle) : int
  lf_p2pname_notify_raw(name, param).int

extern lf_check_app_raw(app : string) : int32
  c inline "kk_lfx_check_app(kk_string_cbuf_borrow(#1, NULL, kk_context()))"
pub fun check_app(app : string) : int
  lf_check_app_raw(app).int
extern lf_check_api_raw(app : string, api : string) : int32
  c inline "kk_lfx_check_api(kk_string_cbuf_borrow(#1, NULL, kk_context()), kk_string_cbuf_borrow(#2, NULL, kk_context()))"
pub fun check_api(app : string, api : string) : int
  lf_check_api_raw(app, api).int
extern lf_set_option_raw(opt : string, value : string) : int32
  c inline "kk_lfx_set_option(kk_string_cbuf_borrow(#1, NULL, kk_context()), kk_string_cbuf_borrow(#2, NULL, kk_context()))"
pub fun set_option(opt : string, value : string) : int
  lf_set_option_raw(opt, value).int








pub extern flush() : int
  c inline "kk_i32_to_int(kk_lfx_flush())"



extern lf_getenv_raw(name : string) : string
  c inline "kk_lfx_getenv(kk_string_cbuf_borrow(#1, NULL, kk_context()), kk_context())"
pub fun getenv(name : string) : string
  lf_getenv_raw(name)
extern lf_getenv_int_raw(name : string, def : int) : int32
  c inline "kk_lfx_getenv_int(kk_string_cbuf_borrow(#1, NULL, kk_context()), kk_integer_clamp32(#2, kk_context()))"
pub fun getenv_int(name : string, def : int) : int
  lf_getenv_int_raw(name, def).int

// ---- minimal JSON request helpers (used by generated MCP providers) ----
pub extern json_is_object(s : string) : int
  c inline "kk_i32_to_int(kk_lfx_json_is_object(kk_string_cbuf_borrow(#1, NULL, kk_context())))"
pub extern json_get_i64(s : string, key : string) : int
  c inline "kk_i64_to_int(kk_lfx_json_get_i64(kk_string_cbuf_borrow(#1, NULL, kk_context()), kk_string_cbuf_borrow(#2, NULL, kk_context())))"
pub extern json_get_f64(s : string, key : string) : float64
  c inline "kk_lfx_json_get_f64(kk_string_cbuf_borrow(#1, NULL, kk_context()), kk_string_cbuf_borrow(#2, NULL, kk_context()))"
pub extern json_get_str(s : string, key : string) : string
  c inline "kk_lfx_json_get_str(kk_string_cbuf_borrow(#1, NULL, kk_context()), kk_string_cbuf_borrow(#2, NULL, kk_context()), kk_context())"
pub extern json_escape(s : string) : string
  c inline "kk_lfx_json_escape(kk_string_cbuf_borrow(#1, NULL, kk_context()), kk_context())"
pub extern str_contains(s : string, sub : string) : int
  c inline "kk_i32_to_int(kk_lfx_str_contains(kk_string_cbuf_borrow(#1, NULL, kk_context()), kk_string_cbuf_borrow(#2, NULL, kk_context())))"


extern lf_write_uid_hex_raw2(h : lfhandle, hex : string) : int32
  c inline "kk_lfx_write_uid_hex((intptr_t)#1, kk_string_cbuf_borrow(#2, NULL, kk_context()))"
pub fun write_uid_hex(h : lfhandle, hex : string) : int
  lf_write_uid_hex_raw2(h, hex).int

extern lf_read_uid_hex_raw(h : lfhandle) : string
  c inline "kk_lfx_read_uid_hex((intptr_t)#1, kk_context())"
pub fun read_uid_hex(h : lfhandle) : string
  lf_read_uid_hex_raw(h)

extern lf_is_null_raw(h : lfhandle) : int32
  c inline "((intptr_t)(#1) == 0 ? 1 : 0)"
pub fun is_null(h : lfhandle) : int
  lf_is_null_raw(h).int
