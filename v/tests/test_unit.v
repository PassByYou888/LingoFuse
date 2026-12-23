module main

// -----------------------------------------------------------------------------
// test_unit.v -- in-process unit tests for the V LingoFuse binding.
//
// No network is started: remote dispatch is exercised in test_e2e.v.  Local
// API dispatch uses Framework.local_call / local_notify, which call the
// registered handler table directly (same semantics as the R / Julia bindings).
// -----------------------------------------------------------------------------

import os
import lingofuse

struct Reporter {
mut:
	passed int
	failed int
}

fn (mut r Reporter) check(cond bool, name string) {
	if cond {
		println('[PASS] ${name}')
		r.passed++
	} else {
		println('[FAIL] ${name}')
		r.failed++
	}
}

fn main() {
	runtime := os.getenv('LF_RUNTIME')
	println('=== LingoFuse V binding -- unit tests ===')
	mut rep := Reporter{}

	rep.check(lingofuse.load_runtime(runtime), 'runtime loads (${lingofuse.last_error()})')
	rep.check(lingofuse.bridge_version().len > 0, 'bridge version reported')
	rep.check(lingofuse.is_loaded(), 'is_loaded is true')

	// --- typed data handle round trip ----------------------------------------
	{
		h := lingofuse.new_data_handle('types')
		rep.check(h.write_i8(-8), 'write i8')
		rep.check(h.write_u8(0xFE), 'write u8')
		rep.check(h.write_i16(-12345), 'write i16')
		rep.check(h.write_u16(0xABCD), 'write u16')
		rep.check(h.write_i32(-123456789), 'write i32')
		rep.check(h.write_u32(0xDEADBEEF), 'write u32')
		rep.check(h.write_i64(-123456789012345), 'write i64')
		rep.check(h.write_u64(0x0123456789ABCDEF), 'write u64')
		rep.check(h.write_f32(f32(2.75)), 'write f32')
		rep.check(h.write_f64(3.141592653589793), 'write f64')
		text := 'hello-中文-lf'
		rep.check(h.write_string(text), 'write string')
		uid := []u8{len: 32, init: u8(index + 1)}
		rep.check(h.write_uid(uid), 'write uid')

		expected := 1 + 1 + 2 + 2 + 4 + 4 + 8 + 8 + 4 + 8 + text.len + 1 + 32
		rep.check(h.size() == expected, 'payload size is exactly ${expected} bytes (got ${h.size()})')
		rep.check(h.pos() == expected, 'position advanced to the end')

		h.set_pos(0)
		rep.check(h.read_i8() == i8(-8), 'read i8')
		rep.check(h.read_u8() == u8(0xFE), 'read u8')
		rep.check(h.read_i16() == i16(-12345), 'read i16')
		rep.check(h.read_u16() == u16(0xABCD), 'read u16')
		rep.check(h.read_i32() == i32(-123456789), 'read i32')
		rep.check(h.read_u32() == u32(0xDEADBEEF), 'read u32')
		rep.check(h.read_i64() == i64(-123456789012345), 'read i64')
		rep.check(h.read_u64() == u64(0x0123456789ABCDEF), 'read u64')
		rep.check(h.read_f32() == f32(2.75), 'read f32')
		rep.check(h.read_f64() == 3.141592653589793, 'read f64')
		rep.check(h.read_string() == text, 'read string (UTF-8 preserved)')
		back := h.read_uid()
		mut uid_ok := back.len == 32
		for i in 0 .. 32 {
			if back[i] != u8(i + 1) {
				uid_ok = false
			}
		}
		rep.check(uid_ok, 'read uid')
		rep.check(h.pos() == expected, 'cursor at the end after reads')
		h.close()
	}

	// --- wire format corner cases --------------------------------------------
	{
		h := lingofuse.new_data_handle('empty')
		rep.check(h.write_string(''), 'write empty string')
		rep.check(h.size() == 1, 'empty string is a single NUL byte')
		h.set_pos(0)
		rep.check(h.read_string() == '', 'read empty string')
		h.close()
	}
	{
		// No NUL terminator: the reader must return all remaining bytes and move
		// the cursor to size + 1 (fault tolerant contract shared with Pascal).
		h := lingofuse.new_data_handle('nul')
		raw := [u8(0x4A), 0x53, 0x4F, 0x4E]
		_ = h.write_bytes_z(raw)
		h.set_size(4)
		h.set_pos(0)
		s := h.read_string()
		rep.check(s == 'JSON', 'fault tolerant read without NUL returns remaining bytes (${s})')
		rep.check(h.pos() == 5, 'cursor moved to size + 1 (got ${h.pos()})')
		h.close()
	}
	{
		// Two consecutive strings: the cursor must stop right after the first NUL.
		h := lingofuse.new_data_handle('seq')
		h.write_string('first')
		h.write_string('second')
		h.set_pos(0)
		rep.check(h.read_string() == 'first', 'first of two strings')
		rep.check(h.read_string() == 'second', 'second of two strings')
		h.close()
	}
	{
		h := lingofuse.new_data_handle_permanent('perm')
		h.write_i32(42)
		h.set_pos(0)
		rep.check(h.read_i32() == 42, 'permanent handle round trip')
		h.close()
	}

	// --- side data on a self-created handle is the documented zero value ------
	{
		h := lingofuse.new_data_handle('side')
		uid := h.p2p_uid()
		mut all_zero := true
		for b in uid {
			if b != 0 {
				all_zero = false
			}
		}
		rep.check(all_zero, 'p2p_uid on a non-input handle is zero-filled')
		rep.check(h.p2p_name() == '', 'p2p_name on a non-input handle is empty')
		h.close()
	}

	// --- app handle, registration, local dispatch -----------------------------
	mut fw := lingofuse.new_framework()
	app := fw.new_app('v_unit_app', 'V unit test app')
	rep.check(app.raw != voidptr(0), 'app handle created')
	rep.check(app.name_from_lib() == 'v_unit_app', 'app name read back')

	rep.check(fw.register_call(app, 'add', 'a+b', fn (inp lingofuse.DataHandle, out lingofuse.DataHandle) {
		a := inp.read_i32()
		b := inp.read_i32()
		out.write_i32(a + b)
	}), 'register call add')
	rep.check(!fw.register_call(app, 'add', 'duplicate', fn (inp lingofuse.DataHandle, out lingofuse.DataHandle) {
		_ = inp
		_ = out
	}), 'duplicate registration rejected')

	mut notify_state := &NotifyState{}
	rep.check(fw.register_notify(app, 'ping', 'one-way', fn [mut notify_state] (inp lingofuse.DataHandle) {
		notify_state.value = inp.read_i32()
	}), 'register notify ping')

	p := lingofuse.new_data_handle('add')
	p.write_i32(5)
	p.write_i32(7)
	p.set_pos(0)
	r := fw.local_call(app, p)
	rep.check(r.size() == 4 && r.read_i32() == 12, 'local_call add(5, 7) == 12')
	r.close()
	p.close()

	n := lingofuse.new_data_handle('ping')
	n.write_i32(99)
	n.set_pos(0)
	fw.local_notify(app, n)
	rep.check(notify_state.value == 99, 'local_notify delivered value 99')
	n.close()

	// Case-insensitive API name lookup in the local dispatcher.
	p2 := lingofuse.new_data_handle('ADD')
	p2.write_i32(1)
	p2.write_i32(2)
	p2.set_pos(0)
	r2 := fw.local_call(app, p2)
	rep.check(r2.read_i32() == 3, 'local_call is case-insensitive on API name')
	r2.close()
	p2.close()

	rep.check(fw.unregister(app, 'ping'), 'unregister ping succeeds')
	rep.check(fw.register_p2p_call('v_p2p_probe', 'p2p probe', fn (inp lingofuse.DataHandle, out lingofuse.DataHandle) {
		_ = inp
		out.write_i32(7)
	}), 'register_p2p_call accepted')
	rep.check(fw.unregister_p2p('v_p2p_probe'), 'unregister_p2p succeeds')

	// --- options ---------------------------------------------------------------
	lingofuse.set_quiet(true)
	rep.check(lingofuse.get_bool_option('Quiet'), 'Quiet option round trip (true)')
	lingofuse.set_overlap_connection(true)
	rep.check(lingofuse.get_bool_option('Overlap_Connection'), 'Overlap_Connection option round trip')
	lingofuse.set_wait_connection_timeout(12345)
	rep.check(lingofuse.get_option('Wait_Connection_Timeout') == '12345', 'Wait_Connection_Timeout option round trip')
	lingofuse.set_p2p_name('v-unit-p2p')
	rep.check(lingofuse.get_option('LF_P2P_name') == 'v-unit-p2p', 'LF_P2P_name option round trip')

	// --- queries on an unprepared process --------------------------------------
	rep.check(!lingofuse.check_app('definitely_not_there'), 'check_app false for unknown app')
	rep.check(!lingofuse.wait_for_api('definitely_not_there', 'add', 300), 'wait_for_api times out on unknown app')
	rep.check(!lingofuse.check_uid([]u8{len: 32}), 'check_uid false for null uid')

	app.close()
	lingofuse.shutdown()

	println('[RESULT] passed=${rep.passed} failed=${rep.failed}')
	if rep.failed > 0 {
		exit(1)
	}
}

struct NotifyState {
mut:
	value i32
}