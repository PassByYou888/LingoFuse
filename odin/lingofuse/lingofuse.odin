// LingoFuse binding for Odin.
//
// The binding calls the flat C bridge (lf_bridge.lib, compiled from
// lf_bridge.c by build.ps1). All callbacks from LingoFuse arrive on C4 worker
// threads and are queued by the bridge; the Odin side drains that queue from
// its main thread with `pump_once` / `pump_for` (same cooperative model as the
// V, R and Julia bindings).
//
// Handler procs cannot carry Odin closures across the C ABI, so each
// registration takes an explicit `user: rawptr` context pointer.
package lingofuse

import "core:c"
import "core:fmt"
import "core:strings"

foreign import lf "lf_bridge.lib"

LFX_EV_CALL       :: 1
LFX_EV_NOTIFY     :: 2
LFX_EV_ASYNC      :: 3
LFX_EV_CONNECT    :: 4
LFX_EV_DISCONNECT :: 5

Lfx_Event :: struct {
	kind:         i32,
	handler:      i32,
	event_id:     i32,
	status:       i32,
	input:        rawptr,
	output:       rawptr,
	payload_size: i64,
	addr:         [256]u8,
}

foreign lf {
	lfx_load :: proc(path_or_dir: cstring) -> i32 ---
	lfx_loaded :: proc() -> i32 ---
	lfx_last_error :: proc() -> cstring ---
	lfx_version :: proc() -> cstring ---
	lfx_unload :: proc() ---
	lfx_free :: proc(p: rawptr) ---
	lfx_now_ms :: proc() -> i64 ---
	lfx_sleep_ms :: proc(ms: i32) ---

	lfx_poll :: proc(ev: ^Lfx_Event, timeout_ms: i32) -> i32 ---
	lfx_event_reply :: proc(event_id: i32) -> i32 ---
	lfx_event_release :: proc(event_id: i32) -> i32 ---

	lfx_data_create :: proc(method_name: cstring) -> rawptr ---
	lfx_data_create_permanent :: proc(method_name: cstring) -> rawptr ---
	lfx_data_free :: proc(hnd: rawptr) ---
	lfx_data_pos :: proc(hnd: rawptr) -> i64 ---
	lfx_data_setpos :: proc(hnd: rawptr, pos: i64) ---
	lfx_data_size :: proc(hnd: rawptr) -> i64 ---
	lfx_data_setsize :: proc(hnd: rawptr, size: i64) ---
	lfx_data_p2p_uid :: proc(hnd: rawptr, out32: ^u8) -> i32 ---
	lfx_data_p2p_name :: proc(hnd: rawptr, buf: cstring, cap: i32) -> i32 ---

	lfx_write_i8 :: proc(h: rawptr, v: i32) -> i32 ---
	lfx_write_u8 :: proc(h: rawptr, v: u32) -> i32 ---
	lfx_write_i16 :: proc(h: rawptr, v: i32) -> i32 ---
	lfx_write_u16 :: proc(h: rawptr, v: u32) -> i32 ---
	lfx_write_i32 :: proc(h: rawptr, v: i32) -> i32 ---
	lfx_write_u32 :: proc(h: rawptr, v: u32) -> i32 ---
	lfx_write_i64 :: proc(h: rawptr, v: i64) -> i32 ---
	lfx_write_u64 :: proc(h: rawptr, v: u64) -> i32 ---
	lfx_write_f32 :: proc(h: rawptr, v: f32) -> i32 ---
	lfx_write_f64 :: proc(h: rawptr, v: f64) -> i32 ---
	lfx_write_string :: proc(h: rawptr, v: cstring) -> i32 ---
	lfx_write_bytes_z :: proc(h: rawptr, data: rawptr, len: i32) -> i32 ---
	lfx_write_uid :: proc(h: rawptr, uid32: ^u8) -> i32 ---

	lfx_read_i8 :: proc(h: rawptr, out: ^i32) -> i32 ---
	lfx_read_u8 :: proc(h: rawptr, out: ^u32) -> i32 ---
	lfx_read_i16 :: proc(h: rawptr, out: ^i32) -> i32 ---
	lfx_read_u16 :: proc(h: rawptr, out: ^u32) -> i32 ---
	lfx_read_i32 :: proc(h: rawptr, out: ^i32) -> i32 ---
	lfx_read_u32 :: proc(h: rawptr, out: ^u32) -> i32 ---
	lfx_read_i64 :: proc(h: rawptr, out: ^i64) -> i32 ---
	lfx_read_u64 :: proc(h: rawptr, out: ^u64) -> i32 ---
	lfx_read_f32 :: proc(h: rawptr, out: ^f32) -> i32 ---
	lfx_read_f64 :: proc(h: rawptr, out: ^f64) -> i32 ---
	lfx_read_string_alloc :: proc(h: rawptr) -> cstring ---
	lfx_read_uid :: proc(h: rawptr, out32: ^u8) -> i32 ---

	lfx_app_create :: proc(app_name: cstring, desc: cstring) -> rawptr ---
	lfx_app_free :: proc(app: rawptr) ---
	lfx_app_name :: proc(app: rawptr, buf: cstring, cap: i32) -> i32 ---
	lfx_generate_app_name :: proc(buf: cstring, cap: i32) -> i32 ---
	lfx_bind_app :: proc(app: rawptr) -> i32 ---
	lfx_register_call :: proc(app: rawptr, handler_id: i32, method: cstring, desc: cstring) -> i32 ---
	lfx_register_notify :: proc(app: rawptr, handler_id: i32, method: cstring, desc: cstring) -> i32 ---
	lfx_unregister :: proc(app: rawptr, method: cstring) -> i32 ---
	lfx_register_p2p_call :: proc(handler_id: i32, method: cstring, desc: cstring) -> i32 ---
	lfx_register_p2p_notify :: proc(handler_id: i32, method: cstring, desc: cstring) -> i32 ---
	lfx_unregister_p2p :: proc(method: cstring) -> i32 ---

	lfx_reset_prepare :: proc() ---
	lfx_prepare_service :: proc(listening_addr: cstring, physics_addr: cstring) -> i32 ---
	lfx_prepare_client :: proc(physics_addr: cstring, app: rawptr) -> i32 ---
	lfx_prepare_done :: proc() -> i32 ---
	lfx_exit_main_thread :: proc() ---
	lfx_check_main_thread :: proc() -> i32 ---
	lfx_shutdown :: proc() ---

	lfx_call :: proc(app_name: cstring, param: rawptr, timeout_ms: u64) -> rawptr ---
	lfx_async_call :: proc(app_name: cstring, param: rawptr, tag: i32) -> i32 ---
	lfx_async_sequenced_call :: proc(app_name: cstring, param: rawptr, tag: i32) -> i32 ---
	lfx_notify :: proc(app_name: cstring, param: rawptr) ---
	lfx_sequenced_notify :: proc(app_name: cstring, param: rawptr) ---

	lfx_uid_call :: proc(uid32: ^u8, param: rawptr, timeout_ms: u64) -> rawptr ---
	lfx_uid_async_call :: proc(uid32: ^u8, param: rawptr, tag: i32) -> i32 ---
	lfx_uid_async_sequenced_call :: proc(uid32: ^u8, param: rawptr, tag: i32) -> i32 ---
	lfx_uid_notify :: proc(uid32: ^u8, param: rawptr) ---
	lfx_uid_sequenced_notify :: proc(uid32: ^u8, param: rawptr) ---
	lfx_p2pname_call :: proc(p2p_name: cstring, param: rawptr, timeout_ms: u64) -> rawptr ---
	lfx_p2pname_async_call :: proc(p2p_name: cstring, param: rawptr, tag: i32) -> i32 ---
	lfx_p2pname_async_sequenced_call :: proc(p2p_name: cstring, param: rawptr, tag: i32) -> i32 ---
	lfx_p2pname_notify :: proc(p2p_name: cstring, param: rawptr) ---
	lfx_p2pname_sequenced_notify :: proc(p2p_name: cstring, param: rawptr) ---

	lfx_check_app :: proc(app_name: cstring) -> i32 ---
	lfx_check_api :: proc(app_name: cstring, api_name: cstring) -> i32 ---
	lfx_check_uid :: proc(uid32: ^u8) -> i32 ---
	lfx_check_uid_api :: proc(uid32: ^u8, api_name: cstring) -> i32 ---
	lfx_check_p2pname :: proc(p2p_name: cstring) -> i32 ---
	lfx_check_p2pname_api :: proc(p2p_name: cstring, api_name: cstring) -> i32 ---

	lfx_set_option :: proc(option: cstring, value: cstring) ---
	lfx_get_option :: proc(option: cstring, buf: cstring, cap: i32) -> i32 ---
	lfx_status_count :: proc() -> i32 ---
	lfx_get_status :: proc(buf: cstring, cap: i32) -> i32 ---
	lfx_post_status :: proc(status: cstring) ---
	lfx_set_network_event :: proc(enable: i32) ---
}

// DataHandle wraps a native TDataHnd. `api` remembers the request name for
// local dispatch; handles received inside event callbacks carry an empty name.
DataHandle :: struct {
	raw: rawptr,
	api: string,
}

AppHandle :: struct {
	raw: rawptr,
	name: string,
}

// Handler procs. `user` is the context pointer supplied at registration time.
CallProc :: proc(input: DataHandle, output: DataHandle, user: rawptr)
NotifyProc :: proc(input: DataHandle, user: rawptr)
AsyncProc :: proc(tag: int, result: DataHandle, ok: bool, user: rawptr)
NetProc :: proc(addr: string, user: rawptr)

@(private)
Call_Entry :: struct {
	handler: CallProc,
	user:    rawptr,
}
@(private)
Notify_Entry :: struct {
	handler: NotifyProc,
	user:    rawptr,
}
@(private)
Async_Entry :: struct {
	handler: AsyncProc,
	user:    rawptr,
}

Framework :: struct {
	call_handlers:   map[int]Call_Entry,
	call_names:      map[string]int,
	notify_handlers: map[int]Notify_Entry,
	notify_names:    map[string]int,
	async_handlers:  map[int]Async_Entry,
	next_id:         int,
	on_connect:      NetProc,
	connect_user:    rawptr,
	on_disconnect:   NetProc,
	disconnect_user: rawptr,
}

new_framework :: proc() -> Framework {
	f: Framework
	f.call_handlers = make(map[int]Call_Entry)
	f.call_names = make(map[string]int)
	f.notify_handlers = make(map[int]Notify_Entry)
	f.notify_names = make(map[string]int)
	f.async_handlers = make(map[int]Async_Entry)
	f.next_id = 1
	return f
}

// ---- runtime lifecycle ------------------------------------------------------

load_runtime :: proc(path_or_dir: string) -> bool {
	c := strings.clone_to_cstring(path_or_dir)
	defer delete(c)
	if len(path_or_dir) == 0 {
		return lfx_load(nil) == 1
	}
	return lfx_load(c) == 1
}

is_loaded :: proc() -> bool { return lfx_loaded() == 1 }

last_error :: proc() -> string {
	return string(lfx_last_error())
}

bridge_version :: proc() -> string {
	return string(lfx_version())
}

unload_runtime :: proc() { lfx_unload() }

now_ms :: proc() -> i64 { return lfx_now_ms() }
sleep_ms :: proc(ms: i32) { lfx_sleep_ms(ms) }

// ---- data handles -----------------------------------------------------------

new_data :: proc(method: string) -> DataHandle {
	c := strings.clone_to_cstring(method)
	defer delete(c)
	return DataHandle{raw = lfx_data_create(c), api = method}
}

new_data_permanent :: proc(method: string) -> DataHandle {
	c := strings.clone_to_cstring(method)
	defer delete(c)
	return DataHandle{raw = lfx_data_create_permanent(c), api = method}
}

destroy :: proc(h: DataHandle) {
	if h.raw != nil { lfx_data_free(h.raw) }
}

pos :: proc(h: DataHandle) -> i64 { return lfx_data_pos(h.raw) }
set_pos :: proc(h: DataHandle, p: i64) { lfx_data_setpos(h.raw, p) }
size :: proc(h: DataHandle) -> i64 { return lfx_data_size(h.raw) }
set_size :: proc(h: DataHandle, s: i64) { lfx_data_setsize(h.raw, s) }

// ---- typed writers ----------------------------------------------------------

write_i8 :: proc(h: DataHandle, v: i8) -> bool { return lfx_write_i8(h.raw, i32(v)) == 1 }
write_u8 :: proc(h: DataHandle, v: u8) -> bool { return lfx_write_u8(h.raw, u32(v)) == 1 }
write_i16 :: proc(h: DataHandle, v: i16) -> bool { return lfx_write_i16(h.raw, i32(v)) == 1 }
write_u16 :: proc(h: DataHandle, v: u16) -> bool { return lfx_write_u16(h.raw, u32(v)) == 1 }
write_i32 :: proc(h: DataHandle, v: i32) -> bool { return lfx_write_i32(h.raw, v) == 1 }
write_u32 :: proc(h: DataHandle, v: u32) -> bool { return lfx_write_u32(h.raw, v) == 1 }
write_i64 :: proc(h: DataHandle, v: i64) -> bool { return lfx_write_i64(h.raw, v) == 1 }
write_u64 :: proc(h: DataHandle, v: u64) -> bool { return lfx_write_u64(h.raw, v) == 1 }
write_f32 :: proc(h: DataHandle, v: f32) -> bool { return lfx_write_f32(h.raw, v) == 1 }
write_f64 :: proc(h: DataHandle, v: f64) -> bool { return lfx_write_f64(h.raw, v) == 1 }

write_string :: proc(h: DataHandle, v: string) -> bool {
	c := strings.clone_to_cstring(v)
	defer delete(c)
	return lfx_write_string(h.raw, c) == 1
}

write_bytes_z :: proc(h: DataHandle, data: []u8) -> bool {
	if len(data) == 0 { return lfx_write_bytes_z(h.raw, nil, 0) == 1 }
	return lfx_write_bytes_z(h.raw, raw_data(data), i32(len(data))) == 1
}

write_uid :: proc(h: DataHandle, uid: []u8) -> bool {
	if len(uid) < 32 { return false }
	return lfx_write_uid(h.raw, &uid[0]) == 1
}

// ---- typed readers ----------------------------------------------------------

read_i8 :: proc(h: DataHandle) -> (i8, bool)  { v: i32; ok := lfx_read_i8(h.raw, &v) == 1; return i8(v), ok }
read_u8 :: proc(h: DataHandle) -> (u8, bool)  { v: u32; ok := lfx_read_u8(h.raw, &v) == 1; return u8(v), ok }
read_i16 :: proc(h: DataHandle) -> (i16, bool) { v: i32; ok := lfx_read_i16(h.raw, &v) == 1; return i16(v), ok }
read_u16 :: proc(h: DataHandle) -> (u16, bool) { v: u32; ok := lfx_read_u16(h.raw, &v) == 1; return u16(v), ok }
read_i32 :: proc(h: DataHandle) -> (i32, bool) { v: i32; ok := lfx_read_i32(h.raw, &v) == 1; return v, ok }
read_u32 :: proc(h: DataHandle) -> (u32, bool) { v: u32; ok := lfx_read_u32(h.raw, &v) == 1; return v, ok }
read_i64 :: proc(h: DataHandle) -> (i64, bool) { v: i64; ok := lfx_read_i64(h.raw, &v) == 1; return v, ok }
read_u64 :: proc(h: DataHandle) -> (u64, bool) { v: u64; ok := lfx_read_u64(h.raw, &v) == 1; return v, ok }
read_f32 :: proc(h: DataHandle) -> (f32, bool) { v: f32; ok := lfx_read_f32(h.raw, &v) == 1; return v, ok }
read_f64 :: proc(h: DataHandle) -> (f64, bool) { v: f64; ok := lfx_read_f64(h.raw, &v) == 1; return v, ok }

read_string :: proc(h: DataHandle) -> string {
	p := lfx_read_string_alloc(h.raw)
	if p == nil { return "" }
	defer lfx_free(rawptr(p))
	return strings.clone(string(p))
}

read_uid :: proc(h: DataHandle) -> (uid: [32]u8, ok: bool) {
	ok = lfx_read_uid(h.raw, &uid[0]) == 1
	return uid, ok
}

p2p_uid :: proc(h: DataHandle) -> (uid: [32]u8) {
	_ = lfx_data_p2p_uid(h.raw, &uid[0])
	return uid
}

p2p_name :: proc(h: DataHandle) -> string {
	buf: [256]u8
	_ = lfx_data_p2p_name(h.raw, cstring(&buf[0]), i32(len(buf)))
	return strings.clone(string(cstring(&buf[0])))
}

// ---- application + registration --------------------------------------------

new_app :: proc(f: ^Framework, name: string, desc: string) -> AppHandle {
	_ = f
	cn := strings.clone_to_cstring(name)
	defer delete(cn)
	cd := strings.clone_to_cstring(desc)
	defer delete(cd)
	return AppHandle{raw = lfx_app_create(cn, cd), name = name}
}

close_app :: proc(a: AppHandle) {
	if a.raw != nil { lfx_app_free(a.raw) }
}

// app_name reads the application name back from the native handle.
app_name :: proc(a: AppHandle) -> string {
	buf: [256]u8
	_ = lfx_app_name(a.raw, cstring(&buf[0]), i32(len(buf)))
	return strings.clone(string(cstring(&buf[0])))
}

unregister :: proc(app: AppHandle, method: string) -> bool {
	c := strings.clone_to_cstring(method); defer delete(c)
	return lfx_unregister(app.raw, c) == 1
}

unregister_p2p :: proc(method: string) -> bool {
	c := strings.clone_to_cstring(method); defer delete(c)
	return lfx_unregister_p2p(c) == 1
}

@(private)
alloc_id :: proc(f: ^Framework) -> int {
	id := f.next_id
	f.next_id += 1
	return id
}

register_call :: proc(f: ^Framework, app: AppHandle, method: string, desc: string, handler: CallProc, user: rawptr = nil) -> bool {
	id := alloc_id(f)
	cm := strings.clone_to_cstring(method)
	defer delete(cm)
	cd := strings.clone_to_cstring(desc)
	defer delete(cd)
	if lfx_register_call(app.raw, i32(id), cm, cd) != 1 { return false }
	f.call_handlers[id] = Call_Entry{handler = handler, user = user}
	f.call_names[strings.to_lower(method)] = id
	return true
}

register_notify :: proc(f: ^Framework, app: AppHandle, method: string, desc: string, handler: NotifyProc, user: rawptr = nil) -> bool {
	id := alloc_id(f)
	cm := strings.clone_to_cstring(method)
	defer delete(cm)
	cd := strings.clone_to_cstring(desc)
	defer delete(cd)
	if lfx_register_notify(app.raw, i32(id), cm, cd) != 1 { return false }
	f.notify_handlers[id] = Notify_Entry{handler = handler, user = user}
	f.notify_names[strings.to_lower(method)] = id
	return true
}

register_p2p_call :: proc(f: ^Framework, method: string, desc: string, handler: CallProc, user: rawptr = nil) -> bool {
	id := alloc_id(f)
	cm := strings.clone_to_cstring(method)
	defer delete(cm)
	cd := strings.clone_to_cstring(desc)
	defer delete(cd)
	if lfx_register_p2p_call(i32(id), cm, cd) != 1 { return false }
	f.call_handlers[id] = Call_Entry{handler = handler, user = user}
	return true
}

register_p2p_notify :: proc(f: ^Framework, method: string, desc: string, handler: NotifyProc, user: rawptr = nil) -> bool {
	id := alloc_id(f)
	cm := strings.clone_to_cstring(method)
	defer delete(cm)
	cd := strings.clone_to_cstring(desc)
	defer delete(cd)
	if lfx_register_p2p_notify(i32(id), cm, cd) != 1 { return false }
	f.notify_handlers[id] = Notify_Entry{handler = handler, user = user}
	return true
}

// ---- local dispatch ---------------------------------------------------------

// local_call dispatches to the in-process handler table and returns the output
// handle rewound to position 0. Mirrors the R / Julia / V bindings.
local_call :: proc(f: ^Framework, param: DataHandle) -> DataHandle {
	key := strings.to_lower(param.api)
	defer delete(key)
	out := new_data(param.api)
	if id, ok := f.call_names[key]; ok {
		if e, has := f.call_handlers[id]; has && e.handler != nil {
			e.handler(param, DataHandle{raw = out.raw, api = param.api}, e.user)
			set_pos(out, 0)
		}
	}
	return out
}

local_notify :: proc(f: ^Framework, param: DataHandle) {
	key := strings.to_lower(param.api)
	defer delete(key)
	if id, ok := f.notify_names[key]; ok {
		if e, has := f.notify_handlers[id]; has && e.handler != nil {
			e.handler(param, e.user)
		}
	}
}

// ---- event pump -------------------------------------------------------------

pump_once :: proc(f: ^Framework, timeout_ms: int) -> bool {
	ev: Lfx_Event
	if lfx_poll(&ev, i32(timeout_ms)) != 1 { return false }
	switch ev.kind {
	case LFX_EV_CALL:
		if e, ok := f.call_handlers[int(ev.handler)]; ok && e.handler != nil {
			e.handler(DataHandle{raw = ev.input}, DataHandle{raw = ev.output}, e.user)
		}
		lfx_event_reply(ev.event_id)
	case LFX_EV_NOTIFY:
		if e, ok := f.notify_handlers[int(ev.handler)]; ok && e.handler != nil {
			e.handler(DataHandle{raw = ev.input}, e.user)
		}
		lfx_event_release(ev.event_id)
	case LFX_EV_ASYNC:
		tag := int(ev.handler)
		if e, ok := f.async_handlers[tag]; ok && e.handler != nil {
			res: DataHandle
			if ev.status != 0 { res = DataHandle{raw = ev.input} }
			e.handler(tag, res, ev.status != 0, e.user)
		}
		lfx_event_release(ev.event_id)
	case LFX_EV_CONNECT:
		addr := string(cstring(&ev.addr[0]))
		if f.on_connect != nil { f.on_connect(addr, f.connect_user) }
		lfx_event_release(ev.event_id)
	case LFX_EV_DISCONNECT:
		addr := string(cstring(&ev.addr[0]))
		if f.on_disconnect != nil { f.on_disconnect(addr, f.disconnect_user) }
		lfx_event_release(ev.event_id)
	case:
		lfx_event_release(ev.event_id)
	}
	return true
}

pump_for :: proc(f: ^Framework, seconds: f64) {
	end := now_ms() + i64(seconds * 1000.0)
	for {
		_ = pump_once(f, 50)
		if now_ms() >= end { break }
	}
}

set_network_handlers :: proc(f: ^Framework, on_connect: NetProc, connect_user: rawptr, on_disconnect: NetProc, disconnect_user: rawptr) {
	f.on_connect = on_connect
	f.connect_user = connect_user
	f.on_disconnect = on_disconnect
	f.disconnect_user = disconnect_user
	lfx_set_network_event(1)
}

// ---- remote invocation ------------------------------------------------------

call :: proc(app_name: string, param: DataHandle, timeout_ms: u64) -> DataHandle {
	ca := strings.clone_to_cstring(app_name)
	defer delete(ca)
	return DataHandle{raw = lfx_call(ca, param.raw, timeout_ms), api = param.api}
}

notify :: proc(app_name: string, param: DataHandle) {
	ca := strings.clone_to_cstring(app_name)
	defer delete(ca)
	lfx_notify(ca, param.raw)
}

sequenced_notify :: proc(app_name: string, param: DataHandle) {
	ca := strings.clone_to_cstring(app_name)
	defer delete(ca)
	lfx_sequenced_notify(ca, param.raw)
}

async_call :: proc(f: ^Framework, app_name: string, param: DataHandle, tag: int, handler: AsyncProc, user: rawptr = nil) -> bool {
	ca := strings.clone_to_cstring(app_name)
	defer delete(ca)
	f.async_handlers[tag] = Async_Entry{handler = handler, user = user}
	return lfx_async_call(ca, param.raw, i32(tag)) == 1
}

async_sequenced_call :: proc(f: ^Framework, app_name: string, param: DataHandle, tag: int, handler: AsyncProc, user: rawptr = nil) -> bool {
	ca := strings.clone_to_cstring(app_name)
	defer delete(ca)
	f.async_handlers[tag] = Async_Entry{handler = handler, user = user}
	return lfx_async_sequenced_call(ca, param.raw, i32(tag)) == 1
}

uid_call :: proc(uid: []u8, param: DataHandle, timeout_ms: u64) -> DataHandle {
	if len(uid) < 32 { return DataHandle{} }
	return DataHandle{raw = lfx_uid_call(&uid[0], param.raw, timeout_ms), api = param.api}
}

p2pname_call :: proc(p2p_name: string, param: DataHandle, timeout_ms: u64) -> DataHandle {
	c := strings.clone_to_cstring(p2p_name)
	defer delete(c)
	return DataHandle{raw = lfx_p2pname_call(c, param.raw, timeout_ms), api = param.api}
}

uid_notify :: proc(uid: []u8, param: DataHandle) {
	if len(uid) < 32 { return }
	lfx_uid_notify(&uid[0], param.raw)
}

uid_sequenced_notify :: proc(uid: []u8, param: DataHandle) {
	if len(uid) < 32 { return }
	lfx_uid_sequenced_notify(&uid[0], param.raw)
}

p2pname_notify :: proc(p2p_name: string, param: DataHandle) {
	c := strings.clone_to_cstring(p2p_name)
	defer delete(c)
	lfx_p2pname_notify(c, param.raw)
}

p2pname_sequenced_notify :: proc(p2p_name: string, param: DataHandle) {
	c := strings.clone_to_cstring(p2p_name)
	defer delete(c)
	lfx_p2pname_sequenced_notify(c, param.raw)
}

uid_async_call :: proc(f: ^Framework, uid: []u8, param: DataHandle, tag: int, handler: AsyncProc, user: rawptr = nil) -> bool {
	if len(uid) < 32 { return false }
	f.async_handlers[tag] = Async_Entry{handler = handler, user = user}
	return lfx_uid_async_call(&uid[0], param.raw, i32(tag)) == 1
}

uid_async_sequenced_call :: proc(f: ^Framework, uid: []u8, param: DataHandle, tag: int, handler: AsyncProc, user: rawptr = nil) -> bool {
	if len(uid) < 32 { return false }
	f.async_handlers[tag] = Async_Entry{handler = handler, user = user}
	return lfx_uid_async_sequenced_call(&uid[0], param.raw, i32(tag)) == 1
}

p2pname_async_call :: proc(f: ^Framework, p2p_name: string, param: DataHandle, tag: int, handler: AsyncProc, user: rawptr = nil) -> bool {
	c := strings.clone_to_cstring(p2p_name)
	defer delete(c)
	f.async_handlers[tag] = Async_Entry{handler = handler, user = user}
	return lfx_p2pname_async_call(c, param.raw, i32(tag)) == 1
}

p2pname_async_sequenced_call :: proc(f: ^Framework, p2p_name: string, param: DataHandle, tag: int, handler: AsyncProc, user: rawptr = nil) -> bool {
	c := strings.clone_to_cstring(p2p_name)
	defer delete(c)
	f.async_handlers[tag] = Async_Entry{handler = handler, user = user}
	return lfx_p2pname_async_sequenced_call(c, param.raw, i32(tag)) == 1
}

// ---- queries / options / status --------------------------------------------

check_app :: proc(app_name: string) -> bool {
	c := strings.clone_to_cstring(app_name); defer delete(c)
	return lfx_check_app(c) == 1
}

check_api :: proc(app_name: string, api_name: string) -> bool {
	ca := strings.clone_to_cstring(app_name); defer delete(ca)
	cb := strings.clone_to_cstring(api_name); defer delete(cb)
	return lfx_check_api(ca, cb) == 1
}

wait_for_api :: proc(app_name: string, api_name: string, timeout_ms: int) -> bool {
	end := now_ms() + i64(timeout_ms)
	for {
		if check_api(app_name, api_name) { return true }
		if now_ms() >= end { return false }
		sleep_ms(50)
	}
}

set_option :: proc(name: string, value: string) {
	cn := strings.clone_to_cstring(name); defer delete(cn)
	cv := strings.clone_to_cstring(value); defer delete(cv)
	lfx_set_option(cn, cv)
}

set_bool_option :: proc(name: string, v: bool) {
	set_option(name, v ? "1" : "0")
}

get_option :: proc(name: string) -> string {
	cn := strings.clone_to_cstring(name); defer delete(cn)
	buf := make([]u8, 1024)
	defer delete(buf)
	_ = lfx_get_option(cn, cstring(&buf[0]), i32(len(buf)))
	return strings.clone(string(cstring(&buf[0])))
}

set_quiet :: proc(v: bool) { set_bool_option("Quiet", v) }
set_overlap_connection :: proc(v: bool) { set_bool_option("Overlap_Connection", v) }
set_wait_connection_ready_ok :: proc(v: bool) { set_bool_option("Wait_Connection_ReadyOk", v) }
set_p2p_name :: proc(v: string) { set_option("LF_P2P_name", v) }

get_bool_option :: proc(name: string) -> bool {
	v := get_option(name)
	defer delete(v)
	return len(v) > 0 && v != "0" && strings.to_lower(v) != "false"
}

check_uid :: proc(uid: []u8) -> bool {
	if len(uid) < 32 { return true } // an absent UID can never be online
	return lfx_check_uid(&uid[0]) == 1
}

check_uid_api :: proc(uid: []u8, api_name: string) -> bool {
	if len(uid) < 32 { return false }
	c := strings.clone_to_cstring(api_name); defer delete(c)
	return lfx_check_uid_api(&uid[0], c) == 1
}

check_p2pname :: proc(name: string) -> bool {
	c := strings.clone_to_cstring(name); defer delete(c)
	return lfx_check_p2pname(c) == 1
}

set_wait_connection_timeout :: proc(ms: u64) {
	buf: [32]u8
	s := fmt.bprintf(buf[:], "%d", ms)
	set_option("Wait_Connection_Timeout", s)
}

post_status :: proc(msg: string) {
	c := strings.clone_to_cstring(msg); defer delete(c)
	lfx_post_status(c)
}

// ---- framework preparation --------------------------------------------------

reset_prepare :: proc() { lfx_reset_prepare() }

prepare_service :: proc(listening_addr: string, physics_addr: string) -> i32 {
	ca := strings.clone_to_cstring(listening_addr); defer delete(ca)
	cb := strings.clone_to_cstring(physics_addr); defer delete(cb)
	return lfx_prepare_service(ca, cb)
}

prepare_client :: proc(physics_addr: string, app: AppHandle) -> i32 {
	ca := strings.clone_to_cstring(physics_addr); defer delete(ca)
	return lfx_prepare_client(ca, app.raw)
}

// prepare_client_no_app connects as a pure consumer (no application attached).
prepare_client_no_app :: proc(physics_addr: string) -> i32 {
	ca := strings.clone_to_cstring(physics_addr); defer delete(ca)
	return lfx_prepare_client(ca, nil)
}

prepare_done :: proc() -> bool { return lfx_prepare_done() == 1 }
main_thread_active :: proc() -> bool { return lfx_check_main_thread() == 1 }
exit_main_thread :: proc() { lfx_exit_main_thread() }
shutdown :: proc() { lfx_shutdown() }