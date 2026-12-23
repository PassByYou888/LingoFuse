module lingofuse

// -----------------------------------------------------------------------------
// lingofuse.v -- V binding for LingoFuse.
//
// The binding talks to LingoFuse64.dll through the bundled flat C bridge
// (`lf_bridge.c`, compiled inline into the generated C by `#include`).  That
// keeps the V side free of an import library and free of absolute paths: the
// shared library is loaded at runtime from a directory supplied by the caller.
//
// CONCEPTS
//   DataHandle  -- owns or borrows a TDataHnd; typed little-endian I/O helpers
//                  reproduce the LingoFuse wire contract byte for byte.
//   AppHandle   -- wraps a TAppHnd (an application namespace).
//   Framework   -- owns the C-level event queue and the handler table.  Call
//                  `pump_once` / `pump_for` from your main loop; native
//                  callbacks arrive on C4 worker threads and are queued by the
//                  bridge until you pump them.
//
// IMPORTANT
//   Handlers run while you are inside `pump_once` on your own thread.  Do NOT
//   call blocking framework functions (call/notify/prepare_done/shutdown) from
//   inside a handler: they are not reentrant.  Use `local_call` / `local_notify`
//   for in-process self tests (they dispatch straight to the handler table).
// -----------------------------------------------------------------------------

#flag -I @VMODROOT
#include "lf_bridge.c"

pub const (
	ev_call       = i32(1)
	ev_notify     = i32(2)
	ev_async      = i32(3)
	ev_connect    = i32(4)
	ev_disconnect = i32(5)
)

[typedef]
pub struct C.lfx_event {
	kind         i32
	handler      i32
	event_id     i32
	status       i32
	input        voidptr
	output       voidptr
	payload_size i64
	addr         [256]u8
}

// ---- raw C bridge declarations ----------------------------------------------
fn C.lfx_load(path &u8) int
fn C.lfx_loaded() int
fn C.lfx_last_error() &u8
fn C.lfx_version() &u8
fn C.lfx_free(p voidptr)
fn C.lfx_unload()
fn C.lfx_now_ms() i64
fn C.lfx_sleep_ms(ms i32)
fn C.lfx_poll(ev &C.lfx_event, timeout_ms i32) int
fn C.lfx_event_reply(event_id i32) int
fn C.lfx_event_release(event_id i32) int
fn C.lfx_events_clear() int

fn C.lfx_data_create(name &u8) voidptr
fn C.lfx_data_create_permanent(name &u8) voidptr
fn C.lfx_data_free(h voidptr)
fn C.lfx_data_buffer(h voidptr) voidptr
fn C.lfx_data_write(h voidptr, buf voidptr, size i64) i64
fn C.lfx_data_read(h voidptr, buf voidptr, size i64) i64
fn C.lfx_data_pos(h voidptr) i64
fn C.lfx_data_setpos(h voidptr, pos i64)
fn C.lfx_data_size(h voidptr) i64
fn C.lfx_data_setsize(h voidptr, size i64)
fn C.lfx_data_p2p_uid(h voidptr, out &u8) int
fn C.lfx_data_p2p_name(h voidptr, buf &u8, cap i32) int

fn C.lfx_write_i8(h voidptr, v i32) int
fn C.lfx_write_u8(h voidptr, v u32) int
fn C.lfx_write_i16(h voidptr, v i32) int
fn C.lfx_write_u16(h voidptr, v u32) int
fn C.lfx_write_i32(h voidptr, v i32) int
fn C.lfx_write_u32(h voidptr, v u32) int
fn C.lfx_write_i64(h voidptr, v i64) int
fn C.lfx_write_u64(h voidptr, v u64) int
fn C.lfx_write_f32(h voidptr, v f32) int
fn C.lfx_write_f64(h voidptr, v f64) int
fn C.lfx_write_string(h voidptr, v &u8) int
fn C.lfx_write_bytes_z(h voidptr, data voidptr, len i32) int
fn C.lfx_write_uid(h voidptr, uid &u8) int

fn C.lfx_read_i8(h voidptr, out &i32) int
fn C.lfx_read_u8(h voidptr, out &u32) int
fn C.lfx_read_i16(h voidptr, out &i32) int
fn C.lfx_read_u16(h voidptr, out &u32) int
fn C.lfx_read_i32(h voidptr, out &i32) int
fn C.lfx_read_u32(h voidptr, out &u32) int
fn C.lfx_read_i64(h voidptr, out &i64) int
fn C.lfx_read_u64(h voidptr, out &u64) int
fn C.lfx_read_f32(h voidptr, out &f32) int
fn C.lfx_read_f64(h voidptr, out &f64) int
fn C.lfx_read_string_alloc(h voidptr) &u8
fn C.lfx_read_bytes_z(h voidptr, buf voidptr, cap i32) i64
fn C.lfx_read_uid(h voidptr, out &u8) int

fn C.lfx_app_create(name &u8, desc &u8) voidptr
fn C.lfx_app_free(app voidptr)
fn C.lfx_app_name(app voidptr, buf &u8, cap i32) i32
fn C.lfx_generate_app_name(buf &u8, cap i32) i32
fn C.lfx_bind_app(app voidptr) int
fn C.lfx_register_call(app voidptr, handler_id i32, method &u8, desc &u8) int
fn C.lfx_register_notify(app voidptr, handler_id i32, method &u8, desc &u8) int
fn C.lfx_unregister(app voidptr, method &u8) int
fn C.lfx_register_p2p_call(handler_id i32, method &u8, desc &u8) int
fn C.lfx_register_p2p_notify(handler_id i32, method &u8, desc &u8) int
fn C.lfx_unregister_p2p(method &u8) int

fn C.lfx_reset_prepare()
fn C.lfx_prepare_service(listen &u8, physics &u8) int
fn C.lfx_prepare_client(physics &u8, app voidptr) int
fn C.lfx_prepare_done() int
fn C.lfx_exit_main_thread()
fn C.lfx_check_main_thread() int
fn C.lfx_shutdown()

fn C.lfx_call(app &u8, param voidptr, timeout_ms u64) voidptr
fn C.lfx_async_call(app &u8, param voidptr, tag i32) int
fn C.lfx_async_sequenced_call(app &u8, param voidptr, tag i32) int
fn C.lfx_notify(app &u8, param voidptr)
fn C.lfx_sequenced_notify(app &u8, param voidptr)

fn C.lfx_uid_call(uid &u8, param voidptr, timeout_ms u64) voidptr
fn C.lfx_uid_async_call(uid &u8, param voidptr, tag i32) int
fn C.lfx_uid_async_sequenced_call(uid &u8, param voidptr, tag i32) int
fn C.lfx_uid_notify(uid &u8, param voidptr)
fn C.lfx_uid_sequenced_notify(uid &u8, param voidptr)

fn C.lfx_p2pname_call(name &u8, param voidptr, timeout_ms u64) voidptr
fn C.lfx_p2pname_async_call(name &u8, param voidptr, tag i32) int
fn C.lfx_p2pname_async_sequenced_call(name &u8, param voidptr, tag i32) int
fn C.lfx_p2pname_notify(name &u8, param voidptr)
fn C.lfx_p2pname_sequenced_notify(name &u8, param voidptr)

fn C.lfx_check_app(name &u8) int
fn C.lfx_check_api(app &u8, api &u8) int
fn C.lfx_check_uid(uid &u8) int
fn C.lfx_check_uid_api(uid &u8, api &u8) int
fn C.lfx_check_p2pname(name &u8) int
fn C.lfx_check_p2pname_api(name &u8, api &u8) int

fn C.lfx_set_option(option &u8, value &u8)
fn C.lfx_get_option(option &u8, buf &u8, cap i32) i32
fn C.lfx_status_count() int
fn C.lfx_get_status(buf &u8, cap i32) i32
fn C.lfx_post_status(status &u8)
fn C.lfx_set_network_event(enable int)

// ---- small string helpers ---------------------------------------------------

fn cptr_to_string(p &u8) string {
	if p == 0 {
		return ''
	}
	return unsafe { p.vstring() }
}

fn buf_to_string(buf []u8) string {
	return unsafe { (&u8(buf.data)).vstring() }
}

pub fn bridge_version() string {
	return cptr_to_string(C.lfx_version())
}

pub fn last_error() string {
	return cptr_to_string(C.lfx_last_error())
}

// load_runtime loads LingoFuse64.dll.  `path_or_dir` may be a directory that
// contains the DLL (with z_ipc_64.dll / mimalloc64.dll next to it), a full path
// to the DLL itself, or an empty string to search PATH.
pub fn load_runtime(path_or_dir string) bool {
	p := if path_or_dir.len == 0 { &u8(unsafe { nil }) } else { path_or_dir.str }
	return C.lfx_load(p) == 1
}

pub fn is_loaded() bool {
	return C.lfx_loaded() == 1
}

pub fn unload_runtime() {
	C.lfx_events_clear()
	C.lfx_unload()
}

// ---- options ----------------------------------------------------------------

pub fn set_option(name string, value string) {
	C.lfx_set_option(name.str, value.str)
}

pub fn get_option(name string) string {
	mut buf := []u8{len: 1024}
	C.lfx_get_option(name.str, buf.data, buf.len)
	return buf_to_string(buf)
}

pub fn set_bool_option(name string, value bool) {
	C.lfx_set_option(name.str, if value { '1'.str } else { '0'.str })
}

pub fn get_bool_option(name string) bool {
	v := get_option(name)
	return v.len > 0 && v != '0' && v.to_lower() != 'false'
}

pub fn set_password(v string) { set_option('password', v) }
pub fn set_quiet(v bool) { set_bool_option('Quiet', v) }
pub fn set_overlap_connection(v bool) { set_bool_option('Overlap_Connection', v) }
pub fn set_wait_connection_ready_ok(v bool) { set_bool_option('Wait_Connection_ReadyOk', v) }
pub fn set_wait_connection_timeout(ms u64) { set_option('Wait_Connection_Timeout', ms.str()) }
pub fn set_p2p_name(v string) { set_option('LF_P2P_name', v) }

// apply_standard_client_profile reproduces the option set every first-party
// binding uses before connecting as a client.
pub fn apply_standard_client_profile(wait_ready bool, timeout_ms u64) {
	set_quiet(true)
	set_overlap_connection(true)
	set_wait_connection_ready_ok(wait_ready)
	set_wait_connection_timeout(timeout_ms)
}

// ---- DataHandle -------------------------------------------------------------

pub struct DataHandle {
pub mut:
	raw     voidptr
	api     string
	owned   bool
}

pub fn new_data_handle(api string) DataHandle {
	return DataHandle{
		raw: C.lfx_data_create(api.str)
		api: api
		owned: true
	}
}

pub fn new_data_handle_permanent(api string) DataHandle {
	return DataHandle{
		raw: C.lfx_data_create_permanent(api.str)
		api: api
		owned: true
	}
}

// wrap_borrowed wraps a handle owned by the framework (callback input/output).
pub fn wrap_borrowed(raw voidptr, api string) DataHandle {
	return DataHandle{
		raw: raw
		api: api
		owned: false
	}
}

pub fn (h DataHandle) is_nil() bool {
	return h.raw == 0
}

pub fn (h DataHandle) size() int {
	return int(C.lfx_data_size(h.raw))
}

pub fn (h DataHandle) pos() int {
	return int(C.lfx_data_pos(h.raw))
}

pub fn (h DataHandle) set_pos(pos int) {
	C.lfx_data_setpos(h.raw, i64(pos))
}

pub fn (h DataHandle) set_size(n int) {
	C.lfx_data_setsize(h.raw, i64(n))
}

pub fn (h DataHandle) rewind() {
	h.set_pos(0)
}

pub fn (h DataHandle) buffer() voidptr {
	return C.lfx_data_buffer(h.raw)
}

pub fn (h DataHandle) close() {
	if h.owned && h.raw != 0 {
		C.lfx_data_free(h.raw)
	}
}

// Typed writers ---------------------------------------------------------------

pub fn (h DataHandle) write_i8(v i8) bool { return C.lfx_write_i8(h.raw, i32(v)) == 1 }
pub fn (h DataHandle) write_u8(v u8) bool { return C.lfx_write_u8(h.raw, u32(v)) == 1 }
pub fn (h DataHandle) write_i16(v i16) bool { return C.lfx_write_i16(h.raw, i32(v)) == 1 }
pub fn (h DataHandle) write_u16(v u16) bool { return C.lfx_write_u16(h.raw, u32(v)) == 1 }
pub fn (h DataHandle) write_i32(v i32) bool { return C.lfx_write_i32(h.raw, v) == 1 }
pub fn (h DataHandle) write_u32(v u32) bool { return C.lfx_write_u32(h.raw, v) == 1 }
pub fn (h DataHandle) write_i64(v i64) bool { return C.lfx_write_i64(h.raw, v) == 1 }
pub fn (h DataHandle) write_u64(v u64) bool { return C.lfx_write_u64(h.raw, v) == 1 }
pub fn (h DataHandle) write_f32(v f32) bool { return C.lfx_write_f32(h.raw, v) == 1 }
pub fn (h DataHandle) write_f64(v f64) bool { return C.lfx_write_f64(h.raw, v) == 1 }
pub fn (h DataHandle) write_string(v string) bool { return C.lfx_write_string(h.raw, v.str) == 1 }

pub fn (h DataHandle) write_bytes_z(data []u8) bool {
	return C.lfx_write_bytes_z(h.raw, data.data, i32(data.len)) == 1
}

pub fn (h DataHandle) write_uid(uid []u8) bool {
	return C.lfx_write_uid(h.raw, uid.data) == 1
}

// Typed readers ---------------------------------------------------------------

pub fn (h DataHandle) read_i8() i8 {
	mut v := i32(0)
	C.lfx_read_i8(h.raw, &v)
	return i8(v)
}

pub fn (h DataHandle) read_u8() u8 {
	mut v := u32(0)
	C.lfx_read_u8(h.raw, &v)
	return u8(v)
}

pub fn (h DataHandle) read_i16() i16 {
	mut v := i32(0)
	C.lfx_read_i16(h.raw, &v)
	return i16(v)
}

pub fn (h DataHandle) read_u16() u16 {
	mut v := u32(0)
	C.lfx_read_u16(h.raw, &v)
	return u16(v)
}

pub fn (h DataHandle) read_i32() i32 {
	mut v := i32(0)
	C.lfx_read_i32(h.raw, &v)
	return v
}

pub fn (h DataHandle) read_u32() u32 {
	mut v := u32(0)
	C.lfx_read_u32(h.raw, &v)
	return v
}

pub fn (h DataHandle) read_i64() i64 {
	mut v := i64(0)
	C.lfx_read_i64(h.raw, &v)
	return v
}

pub fn (h DataHandle) read_u64() u64 {
	mut v := u64(0)
	C.lfx_read_u64(h.raw, &v)
	return v
}

pub fn (h DataHandle) read_f32() f32 {
	mut v := f32(0)
	C.lfx_read_f32(h.raw, &v)
	return v
}

pub fn (h DataHandle) read_f64() f64 {
	mut v := f64(0)
	C.lfx_read_f64(h.raw, &v)
	return v
}

pub fn (h DataHandle) read_string() string {
	p := C.lfx_read_string_alloc(h.raw)
	if p == 0 {
		return ''
	}
	s := unsafe { p.vstring() }
	C.lfx_free(voidptr(p))
	return s
}

pub fn (h DataHandle) read_bytes_z() []u8 {
	rem := h.size() - h.pos()
	if rem <= 0 {
		return []u8{}
	}
	mut buf := []u8{len: rem}
	n := int(C.lfx_read_bytes_z(h.raw, buf.data, i32(rem)))
	if n <= 0 {
		return []u8{}
	}
	return buf[..n]
}

pub fn (h DataHandle) read_uid() []u8 {
	mut u := []u8{len: 32}
	C.lfx_read_uid(h.raw, u.data)
	return u
}

pub fn (h DataHandle) p2p_uid() []u8 {
	mut u := []u8{len: 32}
	C.lfx_data_p2p_uid(h.raw, u.data)
	return u
}

pub fn (h DataHandle) p2p_name() string {
	mut buf := []u8{len: 512}
	C.lfx_data_p2p_name(h.raw, buf.data, buf.len)
	return buf_to_string(buf)
}

// ---- AppHandle --------------------------------------------------------------

pub struct AppHandle {
pub mut:
	raw  voidptr
	name string
}

pub fn (a AppHandle) close() {
	if a.raw != 0 {
		C.lfx_app_free(a.raw)
	}
}

pub fn (a AppHandle) name_from_lib() string {
	mut buf := []u8{len: 512}
	C.lfx_app_name(a.raw, buf.data, buf.len)
	return buf_to_string(buf)
}

pub fn (a AppHandle) bind_to_clients() int {
	return C.lfx_bind_app(a.raw)
}

// ---- Framework, handlers and the event pump --------------------------------

pub type CallHandler = fn (input DataHandle, output DataHandle)
pub type NotifyHandler = fn (input DataHandle)
pub type AsyncHandler = fn (tag int, result DataHandle)
pub type NetworkHandler = fn (addr string)

pub struct Framework {
pub mut:
	call_handlers     map[int]CallHandler
	notify_handlers   map[int]NotifyHandler
	async_handlers    map[int]AsyncHandler
	call_by_name      map[string]int
	notify_by_name    map[string]int
	p2p_call_by_name  map[string]int
	p2p_notify_by_name map[string]int
	on_connect        ?NetworkHandler
	on_disconnect     ?NetworkHandler
	callback_errors   int
	last_error_msg    string
mut:
	next_handler_id int = 1
}

pub fn new_framework() Framework {
	mut f := Framework{}
	return f
}

pub fn (mut f Framework) alloc_handler_id(method string) int {
	id := f.next_handler_id
	f.next_handler_id++
	_ = method
	return id
}

// new_app creates an application handle.
pub fn (mut f Framework) new_app(name string, desc string) AppHandle {
	raw := C.lfx_app_create(name.str, desc.str)
	return AppHandle{
		raw: raw
		name: name
	}
}

// register_call registers a request/response API on `app`.
pub fn (mut f Framework) register_call(app AppHandle, method string, desc string, handler CallHandler) bool {
	id := f.alloc_handler_id(method)
	if C.lfx_register_call(app.raw, i32(id), method.str, desc.str) != 1 {
		return false
	}
	f.call_handlers[id] = handler
	f.call_by_name[method.to_lower()] = id
	return true
}

// register_notify registers a one-way API on `app`.
pub fn (mut f Framework) register_notify(app AppHandle, method string, desc string, handler NotifyHandler) bool {
	id := f.alloc_handler_id(method)
	if C.lfx_register_notify(app.raw, i32(id), method.str, desc.str) != 1 {
		return false
	}
	f.notify_handlers[id] = handler
	f.notify_by_name[method.to_lower()] = id
	return true
}

pub fn (mut f Framework) register_p2p_call(method string, desc string, handler CallHandler) bool {
	id := f.alloc_handler_id(method)
	if C.lfx_register_p2p_call(i32(id), method.str, desc.str) != 1 {
		return false
	}
	f.call_handlers[id] = handler
	f.p2p_call_by_name[method.to_lower()] = id
	return true
}

pub fn (mut f Framework) register_p2p_notify(method string, desc string, handler NotifyHandler) bool {
	id := f.alloc_handler_id(method)
	if C.lfx_register_p2p_notify(i32(id), method.str, desc.str) != 1 {
		return false
	}
	f.notify_handlers[id] = handler
	f.p2p_notify_by_name[method.to_lower()] = id
	return true
}

pub fn (f Framework) unregister(app AppHandle, method string) bool {
	return C.lfx_unregister(app.raw, method.str) == 1
}

pub fn (f Framework) unregister_p2p(method string) bool {
	return C.lfx_unregister_p2p(method.str) == 1
}

pub fn (mut f Framework) set_network_handlers(on_connect ?NetworkHandler, on_disconnect ?NetworkHandler) {
	f.on_connect = on_connect
	f.on_disconnect = on_disconnect
	C.lfx_set_network_event(1)
}

// local_call dispatches a registered Call handler in-process without touching
// the network.  Returns the handler's output handle (owned by the caller).
pub fn (mut f Framework) local_call(app AppHandle, param DataHandle) DataHandle {
	_ = app
	key := param.api.to_lower()
	out := new_data_handle(param.api)
	if id := f.call_by_name[key] {
		if h := f.call_handlers[id] {
			h(param, wrap_borrowed(out.raw, param.api))
			out.set_pos(0) // rewind so the caller can read the reply from byte 0
		}
	}
	return out
}

pub fn (mut f Framework) local_notify(app AppHandle, param DataHandle) {
	_ = app
	key := param.api.to_lower()
	if id := f.notify_by_name[key] {
		if h := f.notify_handlers[id] {
			h(param)
		}
	}
}

// pump_once waits up to `timeout_ms` for one native event and dispatches it.
pub fn (mut f Framework) pump_once(timeout_ms int) bool {
	mut ev := C.lfx_event{}
	if C.lfx_poll(&ev, i32(timeout_ms)) != 1 {
		return false
	}
	match ev.kind {
		ev_call {
			api := ''
			if h := f.call_handlers[int(ev.handler)] {
				h(wrap_borrowed(ev.input, api), wrap_borrowed(ev.output, api))
			}
			C.lfx_event_reply(ev.event_id)
		}
		ev_notify {
			api := ''
			if h := f.notify_handlers[int(ev.handler)] {
				h(wrap_borrowed(ev.input, api))
			}
			C.lfx_event_release(ev.event_id)
		}
		ev_async {
			tag := int(ev.handler)
			if h := f.async_handlers[tag] {
				with_result := if ev.status != 0 { wrap_borrowed(ev.input, '') } else { wrap_borrowed(0, '') }
				h(tag, with_result)
			}
			C.lfx_event_release(ev.event_id)

		}
		ev_connect {
			addr := unsafe { (&u8(&ev.addr[0])).vstring() }
			if h := f.on_connect {
				h(addr)
			}
			C.lfx_event_release(ev.event_id)
		}
		ev_disconnect {
			addr := unsafe { (&u8(&ev.addr[0])).vstring() }
			if h := f.on_disconnect {
				h(addr)
			}
			C.lfx_event_release(ev.event_id)
		}
		else {
			C.lfx_event_release(ev.event_id)
		}
	}
	return true
}

// pump_for pumps events for `seconds` seconds (fractional allowed).
pub fn (mut f Framework) pump_for(seconds f64) {
	end := now_ms() + i64(seconds * 1000.0)
	for {
		_ = f.pump_once(50)
		if now_ms() >= end {
			break
		}
	}
}

// pump_until pumps until `pred` returns true or the timeout expires.  The
// closure is evaluated after every event or idle timeout.
pub fn (mut f Framework) pump_until(timeout_ms i64, pred fn () bool) bool {
	end := now_ms() + timeout_ms
	for {
		if pred() {
			return true
		}
		_ = f.pump_once(50)
		if now_ms() >= end {
			return pred()
		}
	}
}

pub fn (mut f Framework) send_async(app_name string, param DataHandle, tag int, handler AsyncHandler) int {
	f.async_handlers[tag] = handler
	return C.lfx_async_call(app_name.str, param.raw, i32(tag))
}

pub fn (mut f Framework) send_async_sequenced(app_name string, param DataHandle, tag int, handler AsyncHandler) int {
	f.async_handlers[tag] = handler
	return C.lfx_async_sequenced_call(app_name.str, param.raw, i32(tag))
}

pub fn (mut f Framework) send_uid_async(uid []u8, param DataHandle, tag int, handler AsyncHandler) int {
	if uid.len < 32 { return 0 }
	f.async_handlers[tag] = handler
	return C.lfx_uid_async_call(uid.data, param.raw, i32(tag))
}

pub fn (mut f Framework) send_uid_async_sequenced(uid []u8, param DataHandle, tag int, handler AsyncHandler) int {
	if uid.len < 32 { return 0 }
	f.async_handlers[tag] = handler
	return C.lfx_uid_async_sequenced_call(uid.data, param.raw, i32(tag))
}

pub fn (mut f Framework) send_p2pname_async(name string, param DataHandle, tag int, handler AsyncHandler) int {
	f.async_handlers[tag] = handler
	return C.lfx_p2pname_async_call(name.str, param.raw, i32(tag))
}

pub fn (mut f Framework) send_p2pname_async_sequenced(name string, param DataHandle, tag int, handler AsyncHandler) int {
	f.async_handlers[tag] = handler
	return C.lfx_p2pname_async_sequenced_call(name.str, param.raw, i32(tag))
}

// ---- framework-level operations --------------------------------------------

pub fn reset_prepare() { C.lfx_reset_prepare() }

pub fn prepare_service(listening_addr string, physics_addr string) int {
	return C.lfx_prepare_service(listening_addr.str, physics_addr.str)
}

pub fn prepare_client(physics_addr string, app AppHandle) int {
	return C.lfx_prepare_client(physics_addr.str, app.raw)
}

pub fn prepare_client_no_app(physics_addr string) int {
	return C.lfx_prepare_client(physics_addr.str, voidptr(0))
}

pub fn prepare_done() bool { return C.lfx_prepare_done() == 1 }
pub fn main_thread_active() bool { return C.lfx_check_main_thread() == 1 }
pub fn exit_main_thread() { C.lfx_exit_main_thread() }
pub fn shutdown() { C.lfx_shutdown() }

pub fn generate_app_name() string {
	mut buf := []u8{len: 512}
	C.lfx_generate_app_name(buf.data, buf.len)
	return buf_to_string(buf)
}

pub fn check_app(name string) bool { return C.lfx_check_app(name.str) == 1 }
pub fn check_api(app string, api string) bool { return C.lfx_check_api(app.str, api.str) == 1 }
pub fn check_uid(uid []u8) bool { return C.lfx_check_uid(uid.data) == 1 }
pub fn check_uid_api(uid []u8, api string) bool { return C.lfx_check_uid_api(uid.data, api.str) == 1 }
pub fn check_p2pname(name string) bool { return C.lfx_check_p2pname(name.str) == 1 }
pub fn check_p2pname_api(name string, api string) bool {
	return C.lfx_check_p2pname_api(name.str, api.str) == 1
}

pub fn wait_for_api(app string, api string, timeout_ms int) bool {
	end := now_ms() + i64(timeout_ms)
	for {
		if check_api(app, api) {
			return true
		}
		if now_ms() >= end {
			return false
		}
		sleep_ms(100)
	}
}

pub fn call(app_name string, param DataHandle, timeout_ms u64) DataHandle {
	raw := C.lfx_call(app_name.str, param.raw, timeout_ms)
	return DataHandle{
		raw: raw
		api: param.api
		owned: true
	}
}

pub fn notify(app_name string, param DataHandle) {
	C.lfx_notify(app_name.str, param.raw)
}

pub fn sequenced_notify(app_name string, param DataHandle) {
	C.lfx_sequenced_notify(app_name.str, param.raw)
}

pub fn uid_call(uid []u8, param DataHandle, timeout_ms u64) DataHandle {
	raw := C.lfx_uid_call(uid.data, param.raw, timeout_ms)
	return DataHandle{
		raw: raw
		api: param.api
		owned: true
	}
}

pub fn uid_notify(uid []u8, param DataHandle) {
	C.lfx_uid_notify(uid.data, param.raw)
}
pub fn uid_sequenced_notify(uid []u8, param DataHandle) {
	if uid.len < 32 { return }
	C.lfx_uid_sequenced_notify(uid.data, param.raw)
}

pub fn p2pname_sequenced_notify(name string, param DataHandle) {
	C.lfx_p2pname_sequenced_notify(name.str, param.raw)
}


pub fn p2pname_call(name string, param DataHandle, timeout_ms u64) DataHandle {
	raw := C.lfx_p2pname_call(name.str, param.raw, timeout_ms)
	return DataHandle{
		raw: raw
		api: param.api
		owned: true
	}
}

pub fn p2pname_notify(name string, param DataHandle) {
	C.lfx_p2pname_notify(name.str, param.raw)
}

pub fn status_count() int { return C.lfx_status_count() }
pub fn post_status(msg string) { C.lfx_post_status(msg.str) }

pub fn get_status() string {
	mut buf := []u8{len: 1024}
	C.lfx_get_status(buf.data, buf.len)
	return buf_to_string(buf)
}

// ---- tiny platform helpers (avoid importing os/time in the module) ---------

pub fn now_ms() i64 {
	return C.lfx_now_ms()
}

pub fn sleep_ms(ms int) {
	C.lfx_sleep_ms(i32(ms))
}